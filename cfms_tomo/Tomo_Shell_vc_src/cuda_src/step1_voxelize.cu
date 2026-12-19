#include "step1_voxelize.cuh"
#include <iostream>
#include <stdio.h>
#include "atomicWrite.cuh"
#include "../Tomo_bedContact.h"//★ NEW (this work)

using namespace Tomo;

__device__  __inline__ bool  cu_getBaryCoord2D(
	/*inputs*/ CU_FLOAT32* p, CU_FLOAT32* triA, CU_FLOAT32* triB, CU_FLOAT32* triC,
	/*output*/ CU_FLOAT32& u, CU_FLOAT32& v, CU_FLOAT32& w)
{//https://ceng2.ktu.edu.tr/~cakir/files/grafikler/Texture_Mapping.pdf
	CU_FLOAT32 v0[2] = { triB[0] - triA[0], triB[1] - triA[1] };
	CU_FLOAT32 v1[2] = { triC[0] - triA[0], triC[1] - triA[1] };
	CU_FLOAT32 v2[2] = { p[0] - triA[0], p[1] - triA[1] };

	CU_FLOAT32 d00 = cu_dot2D(v0, v0);
	CU_FLOAT32 d01 = cu_dot2D(v0, v1);
	CU_FLOAT32 d11 = cu_dot2D(v1, v1);
	CU_FLOAT32 d20 = cu_dot2D(v2, v0);
	CU_FLOAT32 d21 = cu_dot2D(v2, v1);

	CU_FLOAT32 denom = d00 * d11 - d01 * d01;

	if ( abs(denom) <cu_fMARGIN) return false;

	v = (d11 * d20 - d01 * d21) / denom;
	w = (d00 * d21 - d01 * d20) / denom;
	u = 1.0 - v - w;

	return  (u >= -cu_fMARGIN && v >= -cu_fMARGIN && v <= 1.f + cu_fMARGIN && u + v <= 1.f + cu_fMARGIN);

}

__device__  __inline__ CU_SLOT_BUFFER_TYPE  cu_getBaryCoordZ(
	/*inputs*/ CU_FLOAT32 p_x,CU_FLOAT32 p_y, 
	CU_FLOAT32* triA, CU_FLOAT32* triB, CU_FLOAT32* triC)
{
	CU_FLOAT32 v0[2] = { triB[0] - triA[0], triB[1] - triA[1] };
	CU_FLOAT32 v1[2] = { triC[0] - triA[0], triC[1] - triA[1] };
	CU_FLOAT32 v2[2] = { p_x - triA[0], p_y - triA[1] };

	CU_FLOAT32 d00 = cu_dot2D(v0, v0);
	CU_FLOAT32 d01 = cu_dot2D(v0, v1);
	CU_FLOAT32 d11 = cu_dot2D(v1, v1);
	CU_FLOAT32 d20 = cu_dot2D(v2, v0);
	CU_FLOAT32 d21 = cu_dot2D(v2, v1);

	CU_FLOAT32 denom = d00 * d11 - d01 * d01;

	if ( abs(denom) > cu_fMARGIN)
	{
		CU_FLOAT32 v = (d11 * d20 - d01 * d21) / denom;
		CU_FLOAT32 w = (d00 * d21 - d01 * d20) / denom;
		CU_FLOAT32 u = 1.0 - v - w;
		if(u >= -cu_fMARGIN && v >= -cu_fMARGIN && v <= 1. + cu_fMARGIN && u + v <= 1. + cu_fMARGIN)
		{
			return int(u * triA[2] + v * triB[2] + w * triC[2]);
		}
	}
	return -1;
}
// ★ NEW (this work): slot-key helpers shared by cu_insertSlotPixel_SetBit and cu_repairOverflowSlots.
__device__ __forceinline__ int cu_clampSlotNz(int nZ) { return max(-2047, min(2047, nZ)); }
__device__ __forceinline__ int cu_packSlotKey(int z, int nZc) { return ((z + 8) << 12) | (nZc + 2048); }

__device__ __inline__ void cu_insertSlotPixel_SetBit(
	CU_SLOT_BUFFER_TYPE* memNPxl,
	CU_SLOT_BUFFER_TYPE* cu_pKey,
	CU_SLOT_BUFFER_TYPE* cu_pTri,
	CU_SLOT_BUFFER_TYPE* cu_pType,
	CU_SLOT_BUFFER_TYPE* cu_pZcrd,
	CU_SLOT_BUFFER_TYPE* cu_pZnrm,
	int slot_ID,
	int triID,
	int z,
	int nZ,
	CU_SLOT_BUFFER_TYPE type,
	int* cu_dropCount = nullptr,
	int* cu_dropLog = nullptr)
{
	//Lock-free de-duplicating insert (linear probing within the slot's row).
	//(z,nZ) is packed into one nonzero key so an entry is claimed with a single
	//atomicCAS; 0 = empty. Keys are write-once (0 -> key, never mutated), so a
	//stale plain read can only show 0 and the CAS re-checks against L2 truth.
	//The surviving pixel SET is order-independent -> results are deterministic
	//(the old spin-lock version dropped schedule-dependent pixels once a slot
	//filled, which made vss nondeterministic and could zero it entirely).
	//cu_pTri keeps the smallest inserting (parent) triangle ID per entry; the
	//truncate pass uses it to emulate the CPU's sequential-insertion capacity.
	//z >= -8 (shell offset can push a few voxels below 0), |nZ| <= ~1000.
	// ★ NEW (this work): nZ is clamped to [-2047, 2047] and offset by 2048 (was: no clamp, + 1024).
	//   With nZ < -1024 the old (nZ + 1024) was a negative int, the OR wiped the z bits, and pixels with the same nZ
	//   but different z merged into whichever thread claimed the entry first -> Mss changed from run to run.
	//   Non-unit normals (e.g. a Fortran-ordered normal array read as xyz) reach |nZ| ~1732.
	//   Unit normals give |nZ| <= 1000: no clamp, same key order (no carry into the z field) -> unchanged results.
	nZ = cu_clampSlotNz(nZ);
	const CU_SLOT_BUFFER_TYPE key = cu_packSlotKey(z, nZ);//nonzero for every nZ after the clamp
	const CU_ULInt row0 = (CU_ULInt)slot_ID * CU_SLOT_CAPACITY_16;
	for (int p = 0; p < CU_SLOT_CAPACITY_16; p++)
	{
		const CU_ULInt id = row0 + p;
		CU_SLOT_BUFFER_TYPE k = cu_pKey[id];
		if (k == 0) { k = atomicCAS((int*)cu_pKey + id, 0, key); }
		if (k == 0)//claimed a fresh entry: this thread is its only writer
		{
			cu_pZcrd[id] = z;
			cu_pZnrm[id] = nZ;
			atomicOr((int*)cu_pType + id, (int)type);
			atomicMin((int*)cu_pTri + id, triID);
			atomicAdd((int*)memNPxl, 1);//count == number of stored unique pixels
			return;
		}
		if (k == key)//duplicate (z,nZ): merge type bits only
		{
			atomicOr((int*)cu_pType + id, (int)type);
			atomicMin((int*)cu_pTri + id, triID);
			return;
		}
	}
	//slot full of other keys: pixel dropped (capacity overflow; shows up as sat/maxLen in the slot-input debug counters)
	// ★ NEW (this work): log the drop (slot, triangle, key) for cu_repairOverflowSlots. The log is three arrays of
	//   CU_DROPLOG_CAPACITY ints; drops past the capacity are only counted (the repair then rescans instead).
	if (cu_dropCount != nullptr)
	{
		const int i = atomicAdd(cu_dropCount, 1);
		if (i < CU_DROPLOG_CAPACITY)
		{
			cu_dropLog[i] = slot_ID;
			cu_dropLog[CU_DROPLOG_CAPACITY + i] = triID;
			cu_dropLog[2 * CU_DROPLOG_CAPACITY + i] = key;
		}
	}
}

__device__ __inline__ CU_SLOT_BUFFER_TYPE cu_typeFromNz_CPUThreshold(int nZ)
{
	if (nZ > 0) return cu_typeAl;
	if (nZ < 0) return cu_typeBe;
	return 0;
}





#ifdef _CUDA_USE_ROTATE_AND_PIXELIZE_IN_ONE_STEP

	__global__ void cu_rotVoxel_16x16(
		int nFlatTri, int nYPR, int nVoxelX, int yprID_to_start,
		float* cu_m4x3,	float* cu_flattri0,	
		CU_SLOT_BUFFER_TYPE* cu_nPixel, 
		CU_SLOT_BUFFER_TYPE* cu_pType, 
		CU_SLOT_BUFFER_TYPE* cu_pZcrd, 
		CU_SLOT_BUFFER_TYPE* cu_pZnrm)
	{

		//Note: blockIdx = ( nFlatTri * _nYPRInBatch, 1)
		int triID	= blockIdx.x;//triangle ID within a same block(orientation).
		int wrkID	= blockIdx.y;//ypr data ID within a batch.

		const int thID	= threadIdx.y * blockDim.x + threadIdx.x;//this block is (16,16,1) size.
		int yprID = yprID_to_start  + wrkID;//Caution: m4x3_ID == 0 ~ nYPR-1.
		if (triID >= nFlatTri ||yprID >= nYPR) return;
	
		__shared__ float ftri[CU_FLATTRI_SIZE_16], m4x3[CU_MATRIX_SIZE_12];

		//per-BLOCK operation +++++++++++++++
		if (thID < CU_FLATTRI_SIZE_16)	{//copy tri coord data to shared memory.
			ftri[thID]	= cu_flattri0[triID * CU_FLATTRI_SIZE_16 + thID];
		}
		else if ((thID-CU_FLATTRI_SIZE_16) >=0 && (thID-CU_FLATTRI_SIZE_16) <  + CU_MATRIX_SIZE_12)	{//copy matrix data to shared memory
			m4x3[(thID - CU_FLATTRI_SIZE_16)]	= cu_m4x3[ yprID * CU_MATRIX_SIZE_12 + (thID - CU_FLATTRI_SIZE_16)];
		}
		__syncthreads();

		//matrix operation(YPR rotation + translation of AABB corner to origin)
		if(thID<=3) {
			cu_matrixOp(m4x3, ftri + thID * 3);
		}
		__syncthreads();

		if(thID<=1) {
			ftri[12 + thID] = min(min(ftri[0 + thID], ftri[3+ thID]), ftri[6 + thID]);//global_AABB_x0, _y0
		}
		__syncthreads();

		if(thID<=2) {
			ftri[9+thID] -= m4x3[4*thID+3];//eliminate translation from normal vector
		}
		__syncthreads();
		//+++++++++++++++++++++++++++++++++++


		//per-THREAD operation ------------------------------------
		//  (16,16)�������� ���� �ȼ���ǥ�� (threadIdx.x, threadIdx.y)
		//  global ��ǥ��� (AABB_x0 + threadIdx.x, AABB_y0 + threadIdx.y)��.
		//AABB of current triangle
		const register int& global_AABB_x0 = ftri[12];
		const register int& global_AABB_y0 = ftri[13];
		register float vxl_global_cnt[2] = { //global ��ǥ�迡���� ���� ������ ��ġ.
						(global_AABB_x0 + threadIdx.x) + cu_fMARGIN + cu_HALF_VOXEL_SIZE,
						(global_AABB_y0 + threadIdx.y) + cu_fMARGIN + cu_HALF_VOXEL_SIZE };
		if (vxl_global_cnt[0] >= nVoxelX || vxl_global_cnt[1] >= nVoxelX) return;

		float u,v,w;
		if( cu_getBaryCoord2D(vxl_global_cnt, ftri + 0, ftri + 3, ftri + 6, u, v, w))
		{
			register int  new_z  = int(u * ftri[2] + v * ftri[5] + w * ftri[8]);
			register int  new_nZ = int(ftri[11] * cu_fNORMALFACTOR);//use the same normal vector.

			//write back data to global memory
			const int nSlot			= nVoxelX * nVoxelX;
			const int nSlotData = nSlot * CU_SLOT_CAPACITY_16;
			const int slot_ID		= (global_AABB_y0 + threadIdx.y) * nVoxelX + (global_AABB_x0 + threadIdx.x);//target slot ID.

			//memory index. do not change this order.
			CU_SLOT_BUFFER_TYPE*	memNPxl	= cu_nPixel + wrkID * nSlot		+ slot_ID;
			CU_SLOT_BUFFER_TYPE		n_pixel		= *memNPxl;//current number of pxls in the slot
			if(n_pixel < CU_SLOT_CAPACITY_16-1)
			{ 
				const CU_ULInt	slotdata_ID		= slot_ID * CU_SLOT_CAPACITY_16 + n_pixel;//pxl ID inside the target slot
				CU_ULInt	uliSlotDataIdx			= wrkID * nSlotData + slotdata_ID;
				CU_SLOT_BUFFER_TYPE*	memType	= cu_pType + uliSlotDataIdx;
				CU_SLOT_BUFFER_TYPE*	memZcrd	= cu_pZcrd + uliSlotDataIdx;
				CU_SLOT_BUFFER_TYPE*	memZnrm	= cu_pZnrm + uliSlotDataIdx;

				cu_Add(	 memNPxl, 1);//increase target slot's current # of pxls
				cu_Exch( memZcrd, new_z);
				cu_Exch( memZnrm, new_nZ);
				#ifdef _CUDA_USE_SPLIT_AL_BE_IN_VOXELIZE_STEP
				cu_Exch( memType, cu_typeFromNz_CPUThreshold(new_nZ));// = splitAlBe()
				#endif
			}
		}
		//end of per-THREAD operation ------------------------------
	}
	#else

	#endif


//**********************************************************************************************
//
// concurrent stream version
// 
// 
//**********************************************************************************************

	__global__ void cu_rotVoxel_Streamed_16x16(
		int nVoxelX, int nYPR, int nFlatTri, 	int yprID, int triID_to_start,
		float* cu_m4x3,	float* cu_flattri0,
		int* cu_parentHit,
		CU_SLOT_BUFFER_TYPE* cu_nPixel,
		CU_SLOT_BUFFER_TYPE* cu_pKey,
		CU_SLOT_BUFFER_TYPE* cu_pTri,
		CU_SLOT_BUFFER_TYPE* cu_pType,
		CU_SLOT_BUFFER_TYPE* cu_pZcrd,
		CU_SLOT_BUFFER_TYPE* cu_pZnrm,
		bool bShellMesh,
		int shell_z_offset)
	{
#if 0
		//Note: blockDim  = ( nTriToWork, 1, 1) x (16,16,1)
		int wrkID = blockIdx.x;//[nTriToWork]
		int triID	= triID_to_start + wrkID;//triangle ID to work in this stream.
		const int thID	= threadIdx.y * blockDim.x + threadIdx.x;//this block is (16,16,1) size.
#else
	//Note: blockDim  = ( nWorksPerBlocks, 1, 1) x (maxD,	maxD, CU_TRI_PER_WORK)
		int triID0	= triID_to_start + blockIdx.x * blockDim.z;//global tri ID
		const int thID	= threadIdx.y * blockDim.x + threadIdx.x;
		const int thIDz = threadIdx.z;//local tri ID, [CU_TRI_PER_WORK]
#endif

		if (yprID >= nYPR) return;
		const bool triValid = (triID0 + thIDz < nFlatTri);

		__shared__ float ftri[CU_TRI_PER_WORK][CU_FLATTRI_SIZE_16], m4x3[CU_MATRIX_SIZE_12];

		//per-BLOCK operation +++++++++++++++
		if (thIDz==0 && thID <  CU_MATRIX_SIZE_12) {	//copy matrix data to shared memory.
				m4x3[thID]	= cu_m4x3[yprID * CU_MATRIX_SIZE_12 + thID];
		}
		__syncthreads();

		//grid-stride copy: CU_FLATTRI_SIZE_16(=20) can exceed the 16 (4x4) xy-threads
		for (int _i = thID; triValid && _i < CU_FLATTRI_SIZE_16; _i += blockDim.x * blockDim.y) {
			ftri[thIDz][_i]	= cu_flattri0[(triID0 + thIDz) * CU_FLATTRI_SIZE_16 + _i];
		}
		__syncthreads();

		const int parentID = triValid ? int(ftri[thIDz][18]) : -1;

		//rotate ONLY the 3 vertices. The 3 per-vertex normals (ftri[9..17]) stay raw; their
		//rotated z is interpolated per pixel below (matches the CPU vertex-normal path).
		if (triValid && thID <= 2) {			cu_matrixOp(m4x3, &ftri[thIDz][thID * 3]); ftri[thIDz][thID * 3 + 0] += cu_fMARGIN; ftri[thIDz][thID * 3 + 1] += cu_fMARGIN; ftri[thIDz][thID * 3 + 2] += cu_fMARGIN;		}
		__syncthreads();

		if (triValid && thID <= 1) {//global_AABB_x0, _y0 from the rotated vertices
			ftri[thIDz][18 + thID] = min(min(ftri[thIDz][0 + thID], ftri[thIDz][3 + thID]), ftri[thIDz][6 + thID]);
		}
		__syncthreads();

		const int global_AABB_x0 = triValid ? int(ftri[thIDz][18]) : 0;
		const int global_AABB_y0 = triValid ? int(ftri[thIDz][19]) : 0;
		float vxl_global_crd[2] = {
						(global_AABB_x0 + threadIdx.x) + cu_fMARGIN + cu_HALF_VOXEL_SIZE,
						(global_AABB_y0 + threadIdx.y) + cu_fMARGIN + cu_HALF_VOXEL_SIZE };
		const bool slotInBounds = triValid &&
			vxl_global_crd[0] >= 0 && vxl_global_crd[1] >= 0 &&
			vxl_global_crd[0] < nVoxelX && vxl_global_crd[1] < nVoxelX;
		const int slot_ID		= (global_AABB_y0 + threadIdx.y) * nVoxelX + (global_AABB_x0 + threadIdx.x);//target slot ID.
		float u = -1.f, v = -1.f, w = -1.f;//barycentric coord.
		bool baryHit = slotInBounds && cu_getBaryCoord2D(vxl_global_crd,
				&ftri[thIDz][0], &ftri[thIDz][3], &ftri[thIDz][6],
				u, v, w);//point-in-triangle test

		float _rnz0 = m4x3[8]*ftri[thIDz][9]  + m4x3[9]*ftri[thIDz][10] + m4x3[10]*ftri[thIDz][11];
		float _rnz1 = m4x3[8]*ftri[thIDz][12] + m4x3[9]*ftri[thIDz][13] + m4x3[10]*ftri[thIDz][14];
		float _rnz2 = m4x3[8]*ftri[thIDz][15] + m4x3[9]*ftri[thIDz][16] + m4x3[10]*ftri[thIDz][17];

		if (baryHit)
		{
			if (parentID >= 0) { atomicExch(cu_parentHit + parentID, 1); }
			CU_SLOT_BUFFER_TYPE*	memNPxl	= cu_nPixel + slot_ID;
			int new_z  = int(u * ftri[thIDz][2] + v * ftri[thIDz][5] + w * ftri[thIDz][8]);
			int new_nZ = int((u * _rnz0 + v * _rnz1 + w * _rnz2) * cu_fNORMALFACTOR);
			const int orderID = (parentID >= 0) ? parentID : (triID0 + thIDz);
			cu_insertSlotPixel_SetBit(
				memNPxl, cu_pKey, cu_pTri, cu_pType, cu_pZcrd, cu_pZnrm, slot_ID, orderID,
				new_z, new_nZ, cu_typeFromNz_CPUThreshold(new_nZ));
			if (bShellMesh && shell_z_offset > 0)//subsidiary opposite-normal pixel for thin/zero-thickness shell
			{
				cu_insertSlotPixel_SetBit(
					memNPxl, cu_pKey, cu_pTri, cu_pType, cu_pZcrd, cu_pZnrm, slot_ID, orderID,
					(new_nZ >= 0) ? new_z - shell_z_offset : new_z + shell_z_offset,
					new_nZ * -1,
					cu_typeFromNz_CPUThreshold(new_nZ * -1));
			}
		}

		//+++++++++++++++++++++++++++++++++++
	}

	__global__ void cu_rotVoxelOriginal_Streamed_16x16(
		int nVoxelX, int nYPR, int nTri, int yprID,
		float* cu_m4x3, int* cu_tri0, float* cu_vtx0, float* cu_vtxNrm0,
		int* cu_triHitCount,
		CU_SLOT_BUFFER_TYPE* cu_nPixel,
		CU_SLOT_BUFFER_TYPE* cu_pKey,
		CU_SLOT_BUFFER_TYPE* cu_pTri,
		CU_SLOT_BUFFER_TYPE* cu_pType,
		CU_SLOT_BUFFER_TYPE* cu_pZcrd,
		CU_SLOT_BUFFER_TYPE* cu_pZnrm,
		bool bShellMesh,
		int shell_z_offset)
	{
		int triID = blockIdx.x;
		if (triID >= nTri || yprID >= nYPR) return;
		const int thx = threadIdx.x;
		const int thy = threadIdx.y;
		const int thID = thy * blockDim.x + thx;

		__shared__ float tri[9];
		__shared__ float nrm[9];
		__shared__ float m4x3[CU_MATRIX_SIZE_12];

		if (thID < CU_MATRIX_SIZE_12) { m4x3[thID] = cu_m4x3[yprID * CU_MATRIX_SIZE_12 + thID]; }
		if (thID < 3)
		{
			int vid = cu_tri0[triID * 3 + thID];
			tri[thID * 3 + 0] = cu_vtx0[vid * 3 + 0];
			tri[thID * 3 + 1] = cu_vtx0[vid * 3 + 1];
			tri[thID * 3 + 2] = cu_vtx0[vid * 3 + 2];
			nrm[thID * 3 + 0] = cu_vtxNrm0[vid * 3 + 0];
			nrm[thID * 3 + 1] = cu_vtxNrm0[vid * 3 + 1];
			nrm[thID * 3 + 2] = cu_vtxNrm0[vid * 3 + 2];
		}
		__syncthreads();

		if (thID < 3)
		{
			cu_matrixOp(m4x3, &tri[thID * 3]);
			tri[thID * 3 + 0] += cu_fMARGIN;
			tri[thID * 3 + 1] += cu_fMARGIN;
			tri[thID * 3 + 2] += cu_fMARGIN;
		}
		__syncthreads();

		float minx = min(min(tri[0], tri[3]), tri[6]);
		float miny = min(min(tri[1], tri[4]), tri[7]);
		float maxx = max(max(tri[0], tri[3]), tri[6]);
		float maxy = max(max(tri[1], tri[4]), tri[7]);
		int x0 = int(minx);
		int y0 = int(miny);
		int x1 = int(maxx);
		int y1 = int(maxy);

		float rnz0 = m4x3[8] * nrm[0] + m4x3[9] * nrm[1] + m4x3[10] * nrm[2];
		float rnz1 = m4x3[8] * nrm[3] + m4x3[9] * nrm[4] + m4x3[10] * nrm[5];
		float rnz2 = m4x3[8] * nrm[6] + m4x3[9] * nrm[7] + m4x3[10] * nrm[8];

		int nHits = 0;
		for (int x = x0 + thx; x <= x1; x += blockDim.x)
		{
			for (int y = y0 + thy; y <= y1; y += blockDim.y)
			{
				float vxl_global_crd[2] = { x + cu_fMARGIN + cu_HALF_VOXEL_SIZE, y + cu_fMARGIN + cu_HALF_VOXEL_SIZE };
				if (vxl_global_crd[0] < 0 || vxl_global_crd[1] < 0 || vxl_global_crd[0] >= nVoxelX || vxl_global_crd[1] >= nVoxelX) continue;
				float u = -1.f, v = -1.f, w = -1.f;
				if (cu_getBaryCoord2D(vxl_global_crd, &tri[0], &tri[3], &tri[6], u, v, w))
				{
					int slot_ID = y * nVoxelX + x;
					int new_z = int(u * tri[2] + v * tri[5] + w * tri[8]);
					int new_nZ = int((u * rnz0 + v * rnz1 + w * rnz2) * cu_fNORMALFACTOR);
					CU_SLOT_BUFFER_TYPE* memNPxl = cu_nPixel + slot_ID;
					cu_insertSlotPixel_SetBit(memNPxl, cu_pKey, cu_pTri, cu_pType, cu_pZcrd, cu_pZnrm, slot_ID, triID,
						new_z, new_nZ, cu_typeFromNz_CPUThreshold(new_nZ));
					if (bShellMesh && shell_z_offset > 0)
					{
						cu_insertSlotPixel_SetBit(memNPxl, cu_pKey, cu_pTri, cu_pType, cu_pZcrd, cu_pZnrm, slot_ID, triID,
							(new_nZ >= 0) ? new_z - shell_z_offset : new_z + shell_z_offset,
							new_nZ * -1, cu_typeFromNz_CPUThreshold(new_nZ * -1));
					}
					nHits++;
				}
			}
		}

		__shared__ int hitCount;
		if (thID == 0) hitCount = 0;
		__syncthreads();
		if (nHits > 0) atomicAdd(&hitCount, nHits);
		__syncthreads();
		if (thID == 0 && cu_triHitCount != nullptr) cu_triHitCount[triID] = hitCount;
		if (hitCount == 0 && thID == 0)
		{
			float cx = (tri[0] + tri[3] + tri[6]) * 0.333333f;
			float cy = (tri[1] + tri[4] + tri[7]) * 0.333333f;
			float cz = (tri[2] + tri[5] + tri[8]) * 0.333333f;
			int ix = int(cx);
			int iy = int(cy);
			if (ix >= 0 && iy >= 0 && ix < nVoxelX && iy < nVoxelX)
			{
				int slot_ID = iy * nVoxelX + ix;
				int new_z = int(cz);
				int new_nZ = int(rnz0 * cu_fNORMALFACTOR);
				CU_SLOT_BUFFER_TYPE* memNPxl = cu_nPixel + slot_ID;
				cu_insertSlotPixel_SetBit(memNPxl, cu_pKey, cu_pTri, cu_pType, cu_pZcrd, cu_pZnrm, slot_ID, triID,
					new_z, new_nZ, cu_typeFromNz_CPUThreshold(new_nZ));
				if (bShellMesh && shell_z_offset > 0)
				{
					cu_insertSlotPixel_SetBit(memNPxl, cu_pKey, cu_pTri, cu_pType, cu_pZcrd, cu_pZnrm, slot_ID, triID,
						(new_nZ >= 0) ? new_z - shell_z_offset : new_z + shell_z_offset,
						new_nZ * -1, cu_typeFromNz_CPUThreshold(new_nZ * -1));
				}
			}
		}
	}
	//warp-per-triangle version of cu_rotVoxelOriginal_Streamed_16x16. ~10^6-face meshes
	//average well under 1 pixel per triangle, so a 256-thread block per triangle leaves
	//>99% of threads idle and pays 10^6 block launches per orientation. One 32-lane warp
	//per triangle (8 triangles per 256-thread block) covers the same AABB with a strided
	//loop; the per-pixel arithmetic is kept expression-identical so results do not change.
	// ★ NEW (this work): per-triangle setup, per-pixel test and small-triangle centroid of cu_rotVoxelOriginal_WarpPerTri,
	//   moved out of the kernel unchanged so that cu_repairOverflowSlots makes exactly the same float decisions.
	struct cu_WptTri { float tri[9]; float rnz0, rnz1, rnz2; int x0, y0, x1, y1; };

	__device__ __forceinline__ void cu_wptSetupTri(float* m4x3, int triID, int* cu_tri0, float* cu_vtx0, float* cu_vtxNrm0, cu_WptTri& T)
	{
		float nrm[9];
		#pragma unroll
		for (int k = 0; k < 3; k++)
		{
			const int vid = cu_tri0[triID * 3 + k];
			T.tri[k * 3 + 0] = cu_vtx0[vid * 3 + 0];
			T.tri[k * 3 + 1] = cu_vtx0[vid * 3 + 1];
			T.tri[k * 3 + 2] = cu_vtx0[vid * 3 + 2];
			nrm[k * 3 + 0] = cu_vtxNrm0[vid * 3 + 0];
			nrm[k * 3 + 1] = cu_vtxNrm0[vid * 3 + 1];
			nrm[k * 3 + 2] = cu_vtxNrm0[vid * 3 + 2];
		}
		#pragma unroll
		for (int k = 0; k < 3; k++)
		{
			cu_matrixOp(m4x3, &T.tri[k * 3]);
			T.tri[k * 3 + 0] += cu_fMARGIN;
			T.tri[k * 3 + 1] += cu_fMARGIN;
			T.tri[k * 3 + 2] += cu_fMARGIN;
		}

		float minx = min(min(T.tri[0], T.tri[3]), T.tri[6]);
		float miny = min(min(T.tri[1], T.tri[4]), T.tri[7]);
		float maxx = max(max(T.tri[0], T.tri[3]), T.tri[6]);
		float maxy = max(max(T.tri[1], T.tri[4]), T.tri[7]);
		T.x0 = int(minx);
		T.y0 = int(miny);
		T.x1 = int(maxx);
		T.y1 = int(maxy);

		T.rnz0 = m4x3[8] * nrm[0] + m4x3[9] * nrm[1] + m4x3[10] * nrm[2];
		T.rnz1 = m4x3[8] * nrm[3] + m4x3[9] * nrm[4] + m4x3[10] * nrm[5];
		T.rnz2 = m4x3[8] * nrm[6] + m4x3[9] * nrm[7] + m4x3[10] * nrm[8];
	}

	//pixel (x, y) of the triangle's AABB: inside the voxel grid and the triangle -> its z and nZ
	__device__ __forceinline__ bool cu_wptPixelHit(cu_WptTri& T, int x, int y, int nVoxelX, int& new_z, int& new_nZ)
	{
		float vxl_global_crd[2] = { x + cu_fMARGIN + cu_HALF_VOXEL_SIZE, y + cu_fMARGIN + cu_HALF_VOXEL_SIZE };
		if (vxl_global_crd[0] < 0 || vxl_global_crd[1] < 0 || vxl_global_crd[0] >= nVoxelX || vxl_global_crd[1] >= nVoxelX) return false;
		float u = -1.f, v = -1.f, w = -1.f;
		if (!cu_getBaryCoord2D(vxl_global_crd, &T.tri[0], &T.tri[3], &T.tri[6], u, v, w)) return false;
		new_z = int(u * T.tri[2] + v * T.tri[5] + w * T.tri[8]);
		new_nZ = int((u * T.rnz0 + v * T.rnz1 + w * T.rnz2) * cu_fNORMALFACTOR);
		return true;
	}

	//a triangle that hit no pixel centre puts one pixel at its centroid (same as the block version / CPU triVoxel)
	__device__ __forceinline__ bool cu_wptCentroid(cu_WptTri& T, int nVoxelX, int& slot_ID, int& new_z, int& new_nZ)
	{
		float cx = (T.tri[0] + T.tri[3] + T.tri[6]) * 0.333333f;
		float cy = (T.tri[1] + T.tri[4] + T.tri[7]) * 0.333333f;
		float cz = (T.tri[2] + T.tri[5] + T.tri[8]) * 0.333333f;
		int ix = int(cx);
		int iy = int(cy);
		if (!(ix >= 0 && iy >= 0 && ix < nVoxelX && iy < nVoxelX)) return false;
		slot_ID = iy * nVoxelX + ix;
		new_z = int(cz);
		new_nZ = int(T.rnz0 * cu_fNORMALFACTOR);
		return true;
	}

	__global__ void cu_rotVoxelOriginal_WarpPerTri(
		int nVoxelX, int nYPR, int nTri, int yprID,
		float* cu_m4x3, int* cu_tri0, float* cu_vtx0, float* cu_vtxNrm0,
		int* cu_triHitCount,
		CU_SLOT_BUFFER_TYPE* cu_nPixel,
		CU_SLOT_BUFFER_TYPE* cu_pKey,
		CU_SLOT_BUFFER_TYPE* cu_pTri,
		CU_SLOT_BUFFER_TYPE* cu_pType,
		CU_SLOT_BUFFER_TYPE* cu_pZcrd,
		CU_SLOT_BUFFER_TYPE* cu_pZnrm,
		bool bShellMesh,
		int shell_z_offset,
		int* cu_dropCount,
		int* cu_dropLog)
	{
		const int triID = blockIdx.x * (blockDim.x >> 5) + (threadIdx.x >> 5);
		const int lane = threadIdx.x & 31;
		if (triID >= nTri || yprID >= nYPR) return;//warp-uniform exit

		float m4x3[CU_MATRIX_SIZE_12];
		#pragma unroll
		for (int i = 0; i < CU_MATRIX_SIZE_12; i++) { m4x3[i] = cu_m4x3[yprID * CU_MATRIX_SIZE_12 + i]; }

		cu_WptTri T;//all lanes hold the (redundant) triangle: broadcast loads, no shared mem / syncs
		cu_wptSetupTri(m4x3, triID, cu_tri0, cu_vtx0, cu_vtxNrm0, T);

		int nHits = 0;
		const int aabbW = T.x1 - T.x0 + 1;
		const int nPix = aabbW * (T.y1 - T.y0 + 1);
		for (int i = lane; i < nPix; i += 32)
		{
			const int x = T.x0 + i % aabbW;
			const int y = T.y0 + i / aabbW;
			int new_z, new_nZ;
			if (cu_wptPixelHit(T, x, y, nVoxelX, new_z, new_nZ))
			{
				int slot_ID = y * nVoxelX + x;
				CU_SLOT_BUFFER_TYPE* memNPxl = cu_nPixel + slot_ID;
				cu_insertSlotPixel_SetBit(memNPxl, cu_pKey, cu_pTri, cu_pType, cu_pZcrd, cu_pZnrm, slot_ID, triID,
					new_z, new_nZ, cu_typeFromNz_CPUThreshold(new_nZ), cu_dropCount, cu_dropLog);
				if (bShellMesh && shell_z_offset > 0)
				{
					cu_insertSlotPixel_SetBit(memNPxl, cu_pKey, cu_pTri, cu_pType, cu_pZcrd, cu_pZnrm, slot_ID, triID,
						(new_nZ >= 0) ? new_z - shell_z_offset : new_z + shell_z_offset,
						new_nZ * -1, cu_typeFromNz_CPUThreshold(new_nZ * -1), cu_dropCount, cu_dropLog);
				}
				nHits++;
			}
		}

		for (int off = 16; off > 0; off >>= 1) { nHits += __shfl_down_sync(0xffffffff, nHits, off); }
		if (lane == 0)
		{
			if (cu_triHitCount != nullptr) cu_triHitCount[triID] = nHits;
			if (nHits == 0)//very small triangle: force its centroid pixel (same as the block version / CPU triVoxel)
			{
				int slot_ID, new_z, new_nZ;
				if (cu_wptCentroid(T, nVoxelX, slot_ID, new_z, new_nZ))
				{
					CU_SLOT_BUFFER_TYPE* memNPxl = cu_nPixel + slot_ID;
					cu_insertSlotPixel_SetBit(memNPxl, cu_pKey, cu_pTri, cu_pType, cu_pZcrd, cu_pZnrm, slot_ID, triID,
						new_z, new_nZ, cu_typeFromNz_CPUThreshold(new_nZ), cu_dropCount, cu_dropLog);
					if (bShellMesh && shell_z_offset > 0)
					{
						cu_insertSlotPixel_SetBit(memNPxl, cu_pKey, cu_pTri, cu_pType, cu_pZcrd, cu_pZnrm, slot_ID, triID,
							(new_nZ >= 0) ? new_z - shell_z_offset : new_z + shell_z_offset,
							new_nZ * -1, cu_typeFromNz_CPUThreshold(new_nZ * -1), cu_dropCount, cu_dropLog);
					}
				}
			}
		}
	}

	// ★ NEW (this work): geometric bed contact cells (rule and reasons in ../Tomo_bedContact.h; CPU: STomoSh_INT3::GenerateBed).
	//   One warp per triangle. The triangle setup is the rasterizer's (cu_wptSetupTri), so the coordinates are the GPU
	//   rasterizer's. Writes 1 into cu_bedGeo[y * nVoxelX + x] for every cell covered by the xy projection of the
	//   triangle part below z' = TOMO_BED_CONTACT_Z. cu_genBed keeps a cell only if no row-based contact cell is within one cell.
	__global__ void cu_bedGeomContact(
		int nVoxelX, int nVoxelY, int nYPR, int nTri, int yprID,
		float* cu_m4x3, int* cu_tri0, float* cu_vtx0, float* cu_vtxNrm0,
		CU_SLOT_BUFFER_TYPE* cu_bedGeo)
	{
		const int triID = blockIdx.x * (blockDim.x >> 5) + (threadIdx.x >> 5);
		const int lane = threadIdx.x & 31;
		if (triID >= nTri || yprID >= nYPR) return;//warp-uniform exit

		float m4x3[CU_MATRIX_SIZE_12];
		#pragma unroll
		for (int i = 0; i < CU_MATRIX_SIZE_12; i++) { m4x3[i] = cu_m4x3[yprID * CU_MATRIX_SIZE_12 + i]; }
		cu_WptTri T;
		cu_wptSetupTri(m4x3, triID, cu_tri0, cu_vtx0, cu_vtxNrm0, T);
		if (T.tri[2] >= TOMO_BED_CONTACT_Z && T.tri[5] >= TOMO_BED_CONTACT_Z && T.tri[8] >= TOMO_BED_CONTACT_Z) return;
		TomoBedContactPoly P;
		if (tomoBedContactSetup(&T.tri[0], &T.tri[3], &T.tri[6], P) == 0) return;
		const int x0 = max(P.cx0, 0), x1 = min(P.cx1, nVoxelX - 1);
		const int y0 = max(P.cy0, 0), y1 = min(P.cy1, nVoxelY - 1);
		if (x1 < x0 || y1 < y0) return;
		const int W = x1 - x0 + 1;
		const int nCell = W * (y1 - y0 + 1);
		for (int i = lane; i < nCell; i += 32)
		{
			const int x = x0 + i % W;
			const int y = y0 + i / W;
			if (tomoBedContactCell(P, x, y)) cu_bedGeo[y * nVoxelX + x] = 1;//same value from every writer
		}
	}

	// ★ NEW (this work): rebuild one slot by visiting every triangle in ascending ID (one warp; fallback of
	//   cu_repairOverflowSlots when the drop log is incomplete). Uses the rasterizer's own float code
	//   (cu_wptSetupTri / cu_wptPixelHit / cu_wptCentroid; cu_triHitCount from the rasterizer decides the centroid case),
	//   takes each triangle's key(s) in ascending key order, skips keys already kept and stops at keepN: the first keepN
	//   distinct keys in (triangle, key) order = what truncation keeps had nothing been dropped. Returns the number kept;
	//   the keys and triangles are in sKey/sTri (shared, length >= keepN, keepN <= 64).
	__device__ int cu_repairSlotByRescan(
		int slotID, int nVoxelX, int nTri, int keepN, float* m4x3,
		int* cu_tri0, float* cu_vtx0, float* cu_vtxNrm0, int* cu_triHitCount,
		bool bShellMesh, int shell_z_offset,
		int* sKey, int* sTri)
	{
		const unsigned FULL = 0xffffffffu;
		const int lane = threadIdx.x & 31;
		const int sx = slotID % nVoxelX;
		const int sy = slotID / nVoxelX;
		int n = 0;//keys kept so far (warp-uniform)
		for (int base = 0; base < nTri && n < keepN; base += 32)
		{
			const int t = base + lane;
			bool hit = false;
			int z0 = 0, nz0 = 0;
			if (t < nTri)
			{
				cu_WptTri T;
				cu_wptSetupTri(m4x3, t, cu_tri0, cu_vtx0, cu_vtxNrm0, T);
				if (cu_triHitCount[t] > 0)
					hit = (sx >= T.x0 && sx <= T.x1 && sy >= T.y0 && sy <= T.y1) && cu_wptPixelHit(T, sx, sy, nVoxelX, z0, nz0);
				else
				{
					int cslot = -1;
					hit = cu_wptCentroid(T, nVoxelX, cslot, z0, nz0) && (cslot == slotID);
				}
			}
			unsigned mask = __ballot_sync(FULL, hit);
			while (mask != 0u && n < keepN)//hitting triangles in ascending ID (lane order)
			{
				const int src = __ffs(mask) - 1;
				mask &= mask - 1u;
				const int z = __shfl_sync(FULL, z0, src);
				const int nzRaw = __shfl_sync(FULL, nz0, src);
				int ck[2], nc = 1;
				ck[0] = cu_packSlotKey(z, cu_clampSlotNz(nzRaw));
				if (bShellMesh && shell_z_offset > 0)
				{
					ck[1] = cu_packSlotKey((nzRaw >= 0) ? z - shell_z_offset : z + shell_z_offset, cu_clampSlotNz(nzRaw * -1));
					nc = 2;
					if ((unsigned)ck[1] < (unsigned)ck[0]) { const int tk = ck[0]; ck[0] = ck[1]; ck[1] = tk; }//truncation order
				}
				for (int c = 0; c < nc && n < keepN; c++)
				{
					const bool dup = (lane < n && sKey[lane] == ck[c]) || (lane + 32 < n && sKey[lane + 32] == ck[c]);
					if (__any_sync(FULL, dup)) continue;//key already kept by a lower triangle ID
					if (lane == 0) { sKey[n] = ck[c]; sTri[n] = base + src; }
					__syncwarp();
					n++;
				}
			}
		}
		return n;
	}

	// ★ NEW (this work): deterministic rebuild of slots that overflowed CU_SLOT_CAPACITY_16.
	//   cu_insertSlotPixel_SetBit drops a pixel once its slot is full, and which pixels come last depends on thread
	//   scheduling, so on meshes whose columns cross many triangles the truncated slot - and Mo/Mss - changed from run
	//   to run (E8: ~2000 of 5329 directions). Truncation keeps the keepN smallest (min triangle ID, key) per slot.
	//   The default rasterizer logs every dropped (slot, triangle, key); cu_truncateSlots lists the slots that reached
	//   repairFrom entries instead of cutting them; this kernel (one block per listed slot, grid-stride over the list)
	//   takes the keepN smallest (triangle, key) among the slot's stored entries and its logged drops, one per key:
	//   what truncation would keep had nothing been dropped. A dropped key is never in the row (keys are write-once and
	//   the probe saw all CU_SLOT_CAPACITY_16 entries), so stored and logged keys do not overlap.
	//   Filter: T = the keepN-th smallest stored priority. The result's threshold is <= T, and a dropped key is kept
	//   only if its smallest logged entry is below it, so only drops with priority < T are candidates (E8 logs ~1850
	//   drops per overflowed slot; without the filter most slots overflowed the candidate buffer).
	//   If the log overflowed, a slot has more than CU_REPAIR_MAX_CAND candidates, or bForceRescan (check knob), the
	//   slot is rebuilt by cu_repairSlotByRescan instead. Assumes z in [-8, 1015] (key < 2^22), as truncation does.
	//   cu_ovfCount: [0] listed slots, [1] dropped pixels (may exceed the log capacity). The log arrays are 16-byte
	//   aligned (read as int4).
	__global__ void __launch_bounds__(CU_REPAIR_THREADS) cu_repairOverflowSlots(
		int nVoxelX, int nYPR, int nTri, int yprID, int keepN, int bForceRescan,
		int* cu_ovfCount, int* cu_repairList, int* cu_dropLog,
		float* cu_m4x3, int* cu_tri0, float* cu_vtx0, float* cu_vtxNrm0,
		int* cu_triHitCount,
		CU_SLOT_BUFFER_TYPE* cu_nPixel,
		CU_SLOT_BUFFER_TYPE* cu_pKey,
		CU_SLOT_BUFFER_TYPE* cu_pTri,
		CU_SLOT_BUFFER_TYPE* cu_pType,
		CU_SLOT_BUFFER_TYPE* cu_pZcrd,
		CU_SLOT_BUFFER_TYPE* cu_pZnrm,
		bool bShellMesh,
		int shell_z_offset)
	{
		__shared__ unsigned long long sCand[CU_REPAIR_MAX_CAND];//(triangle << 32) | key
		__shared__ unsigned long long sTop[CU_REPAIR_MAX_KEEP];
		__shared__ unsigned long long sThresh;
		__shared__ int sKey[CU_REPAIR_MAX_KEEP];
		__shared__ int sTri[CU_REPAIR_MAX_KEEP];
		__shared__ int sNCand;
		const unsigned FULL = 0xffffffffu;
		const int lane = threadIdx.x & 31;
		const int warp = threadIdx.x >> 5;
		if (yprID >= nYPR) return;//block-uniform
		if (keepN > CU_REPAIR_MAX_KEEP) keepN = CU_REPAIR_MAX_KEEP;
		const int nList = cu_ovfCount[0];
		const int nDrop = cu_ovfCount[1];
		const int nLog = min(nDrop, CU_DROPLOG_CAPACITY);
		const bool logComplete = (bForceRescan == 0) && (nDrop <= CU_DROPLOG_CAPACITY);
		const int* logSlot = cu_dropLog;
		const int* logTri = cu_dropLog + CU_DROPLOG_CAPACITY;
		const int* logKey = cu_dropLog + 2 * CU_DROPLOG_CAPACITY;

		float m4x3[CU_MATRIX_SIZE_12];
		#pragma unroll
		for (int i = 0; i < CU_MATRIX_SIZE_12; i++) { m4x3[i] = cu_m4x3[yprID * CU_MATRIX_SIZE_12 + i]; }

		for (int li = blockIdx.x; li < nList; li += gridDim.x)
		{
			const int slotID = cu_repairList[li];
			const CU_ULInt row0 = (CU_ULInt)slotID * CU_SLOT_CAPACITY_16;
			const int n0 = min((int)cu_nPixel[slotID], CU_SLOT_CAPACITY_16);
			bool useLog = logComplete;//block-uniform
			if (useLog)
			{
				//(1) the keepN smallest stored priorities (stored keys are unique) and the filter threshold T
				for (int r = threadIdx.x; r < n0; r += blockDim.x)
					sCand[r] = ((unsigned long long)(unsigned)cu_pTri[row0 + r] << 32) | (unsigned)cu_pKey[row0 + r];
				__syncthreads();
				if (warp == 0)
				{
					unsigned long long last = 0ull;
					int k = 0;
					for (; k < keepN && k < n0; k++)
					{
						unsigned long long best = ~0ull;
						for (int i = lane; i < n0; i += 32)
						{
							const unsigned long long v = sCand[i];
							if ((k == 0 || v > last) && v < best) best = v;
						}
						for (int off = 16; off > 0; off >>= 1)
						{
							const unsigned long long o = __shfl_xor_sync(FULL, best, off);
							if (o < best) best = o;
						}
						last = best;
						if (lane == 0) sTop[k] = best;
					}
					if (lane == 0) { sNCand = k; sThresh = (k == keepN) ? last : ~0ull; }
				}
				__syncthreads();
				for (int i = threadIdx.x; i < sNCand; i += blockDim.x) sCand[i] = sTop[i];
				const unsigned long long T = sThresh;
				__syncthreads();
				//(2) this slot's logged drops below T (int4 scan of the slot array, scalar tail)
				const int nLog4 = nLog >> 2;
				const int4* logSlot4 = reinterpret_cast<const int4*>(logSlot);
				for (int j = threadIdx.x; j < nLog4; j += blockDim.x)
				{
					const int4 s4 = logSlot4[j];
					const int sv[4] = { s4.x, s4.y, s4.z, s4.w };
					#pragma unroll
					for (int q = 0; q < 4; q++)
					{
						if (sv[q] != slotID) continue;
						const int i = 4 * j + q;
						const unsigned long long p = ((unsigned long long)(unsigned)logTri[i] << 32) | (unsigned)logKey[i];
						if (p >= T) continue;
						const int c = atomicAdd(&sNCand, 1);
						if (c < CU_REPAIR_MAX_CAND) sCand[c] = p;
					}
				}
				for (int i = 4 * nLog4 + threadIdx.x; i < nLog; i += blockDim.x)
				{
					if (logSlot[i] != slotID) continue;
					const unsigned long long p = ((unsigned long long)(unsigned)logTri[i] << 32) | (unsigned)logKey[i];
					if (p >= T) continue;
					const int c = atomicAdd(&sNCand, 1);
					if (c < CU_REPAIR_MAX_CAND) sCand[c] = p;
				}
				__syncthreads();
				useLog = (sNCand <= CU_REPAIR_MAX_CAND);
			}
			if (warp == 0)
			{
				int n = 0;
				if (useLog)
				{
					//(3) selection in ascending (triangle, key): each pick is the smallest candidate above the last one
					//(candidates are distinct); a key met again (dropped by several triangles) keeps its first, lowest ID
					const int nC = sNCand;
					unsigned long long last = 0ull;
					bool started = false;
					while (n < keepN)
					{
						unsigned long long best = ~0ull;
						for (int i = lane; i < nC; i += 32)
						{
							const unsigned long long v = sCand[i];
							if ((!started || v > last) && v < best) best = v;
						}
						for (int off = 16; off > 0; off >>= 1)
						{
							const unsigned long long o = __shfl_xor_sync(FULL, best, off);
							if (o < best) best = o;
						}
						if (best == ~0ull) break;//warp-uniform
						last = best;
						started = true;
						const int key = (int)(unsigned)(best & 0xffffffffull);
						const bool dup = (lane < n && sKey[lane] == key) || (lane + 32 < n && sKey[lane + 32] == key);
						if (__any_sync(FULL, dup)) continue;
						if (lane == 0) { sKey[n] = key; sTri[n] = (int)(best >> 32); }
						__syncwarp();
						n++;
					}
				}
				else
				{
					n = cu_repairSlotByRescan(slotID, nVoxelX, nTri, keepN, m4x3, cu_tri0, cu_vtx0, cu_vtxNrm0, cu_triHitCount,
						bShellMesh, shell_z_offset, sKey, sTri);
				}
				__syncwarp();
				for (int i = lane; i < n; i += 32)//(z, nZ) decoded from the key = the values the insert stored
				{
					const int key = sKey[i];
					const int nZc = (key & 0xFFF) - 2048;
					cu_pKey[row0 + i]  = key;
					cu_pTri[row0 + i]  = sTri[i];
					cu_pType[row0 + i] = cu_typeFromNz_CPUThreshold(nZc);
					cu_pZcrd[row0 + i] = (key >> 12) - 8;
					cu_pZnrm[row0 + i] = nZc;
				}
				if (lane == 0) cu_nPixel[slotID] = n;
			}
			__syncthreads();//shared arrays are reused by the next listed slot
		}
	}

	__global__ void cu_rotVoxelFallback_Streamed_1d(
		int nVoxelX, int nYPR, int nTri, int yprID,
		float* cu_m4x3, float* cu_parentFallbackTri,
		int* cu_parentHit,
		CU_SLOT_BUFFER_TYPE* cu_nPixel,
		CU_SLOT_BUFFER_TYPE* cu_pKey,
		CU_SLOT_BUFFER_TYPE* cu_pTri,
		CU_SLOT_BUFFER_TYPE* cu_pType,
		CU_SLOT_BUFFER_TYPE* cu_pZcrd,
		CU_SLOT_BUFFER_TYPE* cu_pZnrm,
		bool bShellMesh,
		int shell_z_offset)
	{
		int parentID = blockIdx.x * blockDim.x + threadIdx.x;
		if (parentID >= nTri || yprID >= nYPR) return;
		if (atomicCAS(cu_parentHit + parentID, 0, 1) != 0) return;

		float m4x3[CU_MATRIX_SIZE_12];
		for (int i = 0; i < CU_MATRIX_SIZE_12; i++) {
			m4x3[i] = cu_m4x3[yprID * CU_MATRIX_SIZE_12 + i];
		}

		float* pf = cu_parentFallbackTri + parentID * 6;
		float center[3] = { pf[0], pf[1], pf[2] };
		cu_matrixOp(m4x3, center);
		center[0] += cu_fMARGIN; center[1] += cu_fMARGIN; center[2] += cu_fMARGIN;

		int cx = int(center[0]);
		int cy = int(center[1]);
		if (cx < 0 || cy < 0 || cx >= nVoxelX || cy >= nVoxelX) return;

		float rnz = m4x3[8] * pf[3] + m4x3[9] * pf[4] + m4x3[10] * pf[5];
		int new_z = int(center[2]);
		int new_nZ = int(rnz * cu_fNORMALFACTOR);
		int slot_ID = cy * nVoxelX + cx;
		CU_SLOT_BUFFER_TYPE* memNPxl = cu_nPixel + slot_ID;
		cu_insertSlotPixel_SetBit(
			memNPxl, cu_pKey, cu_pTri, cu_pType, cu_pZcrd, cu_pZnrm, slot_ID, parentID,
			new_z, new_nZ, cu_typeFromNz_CPUThreshold(new_nZ));
		if (bShellMesh && shell_z_offset > 0)
		{
			cu_insertSlotPixel_SetBit(
				memNPxl, cu_pKey, cu_pTri, cu_pType, cu_pZcrd, cu_pZnrm, slot_ID, parentID,
				(new_nZ >= 0) ? new_z - shell_z_offset : new_z + shell_z_offset,
				new_nZ * -1,
				cu_typeFromNz_CPUThreshold(new_nZ * -1));
		}
	}

	//After voxelize collected ALL unique pixels, deterministically keep only the
	//CU_SLOT_TRUNCATE_TO pixels whose inserting (parent) triangle comes FIRST in the
	//mesh order, ties broken by the (z,nZ) key. This emulates the CPU pipeline, which
	//iterates triangles sequentially and stops accepting pixels once a slot holds 63
	//(STomoVoxelSpaceInfo::SetBit). A z-based selection is deterministic too, but it
	//biases which part of a column survives and shifted vss ~ -25% vs the CPU; the
	//triangle-order rule keeps the kept SET spatially unbiased like the CPU's.
	__global__ void cu_truncateSlots(
		int nSlot, int keepN,
		CU_SLOT_BUFFER_TYPE* cu_nPixel,
		CU_SLOT_BUFFER_TYPE* cu_pKey,
		CU_SLOT_BUFFER_TYPE* cu_pTri,
		CU_SLOT_BUFFER_TYPE* cu_pType,
		CU_SLOT_BUFFER_TYPE* cu_pZcrd,
		CU_SLOT_BUFFER_TYPE* cu_pZnrm,
		int repairFrom,
		int* cu_repairCount,
		int* cu_repairList)
	{
		const int slotID = blockIdx.x * blockDim.x + threadIdx.x;
		if (slotID >= nSlot || keepN >= CU_SLOT_CAPACITY_16) return;
		int count = cu_nPixel[slotID];
		if (count <= keepN) return;
		// ★ NEW (this work): slots that may have dropped pixels go to cu_repairOverflowSlots instead (list order is irrelevant).
		if (cu_repairList != nullptr && count >= repairFrom)
		{
			cu_repairList[atomicAdd(cu_repairCount, 1)] = slotID;
			return;
		}
		if (count > CU_SLOT_CAPACITY_16) count = CU_SLOT_CAPACITY_16;
		const CU_ULInt row0 = (CU_ULInt)slotID * CU_SLOT_CAPACITY_16;

		//priority = (minTriID << 22) | key : unique per entry (keys unique, 22 bits)
		#define CU_TRUNC_PRIO(r) ( ((unsigned long long)(unsigned int)cu_pTri[row0 + (r)] << 22) \
		                         |  (unsigned long long)(unsigned int)cu_pKey[row0 + (r)] )

		//max-heap of the keepN smallest priorities
		unsigned long long heap[CU_SLOT_TRUNCATE_TO];
		for (int i = 0; i < keepN; i++) { heap[i] = CU_TRUNC_PRIO(i); }
		for (int i = keepN / 2 - 1; i >= 0; i--)
		{
			int p = i;
			while (true)
			{
				int c = 2 * p + 1;
				if (c >= keepN) break;
				if (c + 1 < keepN && heap[c + 1] > heap[c]) c++;
				if (heap[c] <= heap[p]) break;
				unsigned long long t = heap[c]; heap[c] = heap[p]; heap[p] = t;
				p = c;
			}
		}
		for (int r = keepN; r < count; r++)
		{
			unsigned long long k = CU_TRUNC_PRIO(r);
			if (k >= heap[0]) continue;
			heap[0] = k;
			int p = 0;
			while (true)
			{
				int c = 2 * p + 1;
				if (c >= keepN) break;
				if (c + 1 < keepN && heap[c + 1] > heap[c]) c++;
				if (heap[c] <= heap[p]) break;
				unsigned long long t = heap[c]; heap[c] = heap[p]; heap[p] = t;
				p = c;
			}
		}
		const unsigned long long thresh = heap[0];//keepN-th smallest priority

		//stable in-place compaction of entries with priority <= thresh (exactly keepN of them)
		int w = 0;
		for (int r = 0; r < count && w < keepN; r++)
		{
			if (CU_TRUNC_PRIO(r) > thresh) continue;
			if (w != r)
			{
				const CU_ULInt src = row0 + r;
				const CU_ULInt dst = row0 + w;
				cu_pKey[dst]	= cu_pKey[src];
				cu_pTri[dst]	= cu_pTri[src];
				cu_pType[dst] = cu_pType[src];
				cu_pZcrd[dst] = cu_pZcrd[src];
				cu_pZnrm[dst] = cu_pZnrm[src];
			}
			w++;
		}
		cu_nPixel[slotID] = w;
		#undef CU_TRUNC_PRIO
	}