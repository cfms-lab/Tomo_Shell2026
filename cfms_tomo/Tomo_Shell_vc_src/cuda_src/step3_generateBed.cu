#include "step3_generateBed.cuh"
#include "atomicWrite.cuh"

using namespace Tomo;

// ★ NEW (this work): rewritten. One bed (raft/brim/skirt) rule for the CPU and CUDA paths
//   (STomoSh_INT3::GenerateBed in cpu_src/STomoSh_INT3.cpp has the same rule and comments).
//   (1) contact cell: cu_bedSrc[slot] != 0, set by the step2 pairing kernel (top/bottom surface row at the plate,
//       z <= 0 and nZ != 0, or an explicit support pair still open at the bottom of the slot), or cu_bedGeo[slot] != 0
//       (cu_bedGeomContact: covered by a triangle part below z' = 1, ../Tomo_bedContact.h) with no cu_bedSrc cell within
//       one cell (a face lying on the plate is represented by its sampled centres; this keeps its boundary ring out).
//   (2) d2 = min dx^2+dy^2 over contact cells with |dx|,|dy| <= R (symmetric window).
//       raft: d2 <= O2.  brim: 0 < d2 <= O2.  skirt: I2 < d2 <= O2.
//   (3) the kernel counts bed cells into *cu_nBed; Step4 sets Vbed = count x BedThickness (VolToMass: Mbed).
//       Bed pixels (z = 1, nZ = 0) are appended only when the slots are written back for rendering.
//   Before: each cell with a bed was added to Vss as 1 (BedThickness ignored; in explicit mode it went through the
//   sphere approximation of Vss), contact was a type mask of rows at z == 0 (support bottom rows are not written back
//   in sweeps, so single-direction and sweep results differed), the window was [X-R, X+R), and only the first
//   2048 x 256 slots were processed (no grid-stride loop).
__device__ __forceinline__ bool cu_bedCellByRule(int bedtype, int d2, int O2, int I2)
{
	if (d2 > O2) return false;
	if (bedtype == (int)enumBedType::ebtRaft)  return true;
	if (bedtype == (int)enumBedType::ebtBrim)  return d2 > 0;
	if (bedtype == (int)enumBedType::ebtSkirt) return d2 > I2;
	return false;
}

__device__ __forceinline__ bool cu_bedSrcNear(const CU_SLOT_BUFFER_TYPE* cu_bedSrc, int X, int Y, int nVoxelX, int nVoxelY)
{
	for (int j = max(Y - 1, 0); j <= min(Y + 1, nVoxelY - 1); j++)
		for (int i = max(X - 1, 0); i <= min(X + 1, nVoxelX - 1); i++)
			if (cu_bedSrc[j * nVoxelX + i] != 0) return true;
	return false;
}

__global__ void cu_genBed(
	int nVoxelX, int nSlot, //constants
	int bedtype, int R, int O2, int I2, //bed rule (S3DPrinterInfo::BedWindowR/BedOuterD2/BedInnerD2)
	const CU_SLOT_BUFFER_TYPE* cu_bedSrc, //[nSlot] contact flags from step2
	const CU_SLOT_BUFFER_TYPE* cu_bedGeo, //[nSlot] ★ NEW (this work): geometric contact candidates (cu_bedGeomContact)
	CU_SLOT_BUFFER_TYPE* cu_nPixl, //slot data, written only if bWriteBack
	CU_SLOT_BUFFER_TYPE* cu_pType,
	CU_SLOT_BUFFER_TYPE* cu_pZcrd,
	CU_SLOT_BUFFER_TYPE* cu_pZnrm,
	CU_SLOT_BUFFER_TYPE* cu_nBed, //[1] bed cell count (zeroed by SlotData::SetZero)
	bool bWriteBack)
{
	const int nVoxelY = nSlot / nVoxelX;
	const int stride = blockDim.x * gridDim.x;
	const int nIter = (nSlot + stride - 1) / stride;//same trip count for every lane, so the whole warp reaches the ballot
	for (int it = 0; it < nIter; it++)
	{
		const int slotID = it * stride + blockIdx.x * blockDim.x + threadIdx.x;
		bool bBed = false;
		if (slotID < nSlot)
		{
			const int X = slotID % nVoxelX;
			const int Y = slotID / nVoxelX;
			const int I0 = max(X - R, 0), I1 = min(X + R, nVoxelX - 1);
			const int J0 = max(Y - R, 0), J1 = min(Y + R, nVoxelY - 1);
			int best = 0x7fffffff;
			for (int j = J0; j <= J1; j++)
			{
				for (int i = I0; i <= I1; i++)
				{
					const int n = j * nVoxelX + i;
					bool bContact = cu_bedSrc[n] != 0;
					if (!bContact && cu_bedGeo[n] != 0) bContact = !cu_bedSrcNear(cu_bedSrc, i, j, nVoxelX, nVoxelY);
					if (bContact)
					{
						const int d2 = (i - X) * (i - X) + (j - Y) * (j - Y);
						if (d2 < best) best = d2;
					}
				}
			}
			bBed = cu_bedCellByRule(bedtype, best, O2, I2);
			if (bBed && bWriteBack)
			{//only this thread touches this slot; cu_bedSrc is never written here, so neighbours see no bed pixel
				const int row = cu_nPixl[slotID];
				if (row >= 0 && row < CU_SLOT_CAPACITY_16)
				{
					const CU_ULInt idx = CU_ULInt(slotID) * CU_SLOT_CAPACITY_16 + row;
					cu_pType[idx] = cu_typeBed;
					cu_pZcrd[idx] = 1;
					cu_pZnrm[idx] = 0;
					cu_nPixl[slotID] = row + 1;
				}
			}
		}
		const unsigned int mask = __ballot_sync(0xffffffffu, bBed);
		if ((threadIdx.x & 31) == 0 && mask != 0) atomicAdd(cu_nBed, __popc(mask));
	}
}
