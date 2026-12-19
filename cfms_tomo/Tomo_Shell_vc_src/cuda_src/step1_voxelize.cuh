#pragma once
#include "CUDA_types.cuh" 


//ToDo1: SLOT_CAPACITY->16
//ToDo2: int32 -> uchar8   https://stackoverflow.com/questions/5447570/cuda-atomic-operations-on-unsigned-chars


__global__ void cu_rotVoxel_16x16(
	int nTri, int nYPR, int nVoxelX, int yprID_to_start,
	float* dev_m4m,  float* dev_tri0,  
	CU_SLOT_BUFFER_TYPE* dev_nPixel, 
	CU_SLOT_BUFFER_TYPE* dev_pType, 
	CU_SLOT_BUFFER_TYPE* dev_pZcrd, 
	CU_SLOT_BUFFER_TYPE* dev_pZnrm);


__global__ void cu_rotVoxel_Streamed_16x16(
	int nVoxelX, int nYPR, int nFlatTri, int yprID, int triID_to_start,
	float* cu_m4x3, float* cu_flattri0,
	int* cu_parentHit,
	CU_SLOT_BUFFER_TYPE* cu_nPixel,
	CU_SLOT_BUFFER_TYPE* cu_pKey,
	CU_SLOT_BUFFER_TYPE* cu_pTri,
	CU_SLOT_BUFFER_TYPE* cu_pType,
	CU_SLOT_BUFFER_TYPE* cu_pZcrd,
	CU_SLOT_BUFFER_TYPE* cu_pZnrm,
	bool bShellMesh,
	int shell_z_offset);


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
	int shell_z_offset);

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
	int shell_z_offset);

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
	int* cu_dropCount,//★ NEW (this work): drop log (nullptr = off)
	int* cu_dropLog);

// ★ NEW (this work): geometric bed contact cells of one direction (rule in ../Tomo_bedContact.h). One warp per triangle.
__global__ void cu_bedGeomContact(
	int nVoxelX, int nVoxelY, int nYPR, int nTri, int yprID,
	float* cu_m4x3, int* cu_tri0, float* cu_vtx0, float* cu_vtxNrm0,
	CU_SLOT_BUFFER_TYPE* cu_bedGeo);

// ★ NEW (this work): deterministic rebuild of slots that reached CU_SLOT_CAPACITY_16 (see step1_voxelize.cu)
static const int CU_REPAIR_THREADS = 256;//threads per listed slot (block)
static const int CU_REPAIR_BLOCKS = 256;//grid-stride over the repair list
static const int CU_REPAIR_MAX_KEEP = 64;//>= CU_SLOT_TRUNCATE_TO
static const int CU_REPAIR_MAX_CAND = 2048;//stored entries + logged drops of one slot held in shared memory
static const int CU_DROPLOG_CAPACITY = 1 << 20;//dropped pixels logged per direction (per stream); multiple of 4
static_assert(CU_SLOT_TRUNCATE_TO <= CU_REPAIR_MAX_KEEP, "cu_repairOverflowSlots keeps at most CU_REPAIR_MAX_KEEP keys");
static_assert(CU_SLOT_CAPACITY_16 <= CU_REPAIR_MAX_CAND, "a full slot must fit in the candidate buffer");
__global__ void cu_repairOverflowSlots(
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
	int shell_z_offset);

__global__ void cu_truncateSlots(
	int nSlot, int keepN,
	CU_SLOT_BUFFER_TYPE* cu_nPixel,
	CU_SLOT_BUFFER_TYPE* cu_pKey,
	CU_SLOT_BUFFER_TYPE* cu_pTri,
	CU_SLOT_BUFFER_TYPE* cu_pType,
	CU_SLOT_BUFFER_TYPE* cu_pZcrd,
	CU_SLOT_BUFFER_TYPE* cu_pZnrm,
	int repairFrom = 0,//★ NEW (this work): slots with >= repairFrom entries are listed for repair, not truncated
	int* cu_repairCount = nullptr,
	int* cu_repairList = nullptr);