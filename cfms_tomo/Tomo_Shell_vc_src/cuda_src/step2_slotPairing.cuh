#pragma once
#include "CUDA_types.cuh" 

template<typename T> __global__ void cu_slotPairing(
	CU_SLOT_BUFFER_TYPE* cu_nPixel , 
	CU_SLOT_BUFFER_TYPE* cu_pType , 
	CU_SLOT_BUFFER_TYPE* cu_pZcrd , 
	CU_SLOT_BUFFER_TYPE* cu_pZnrm , 
	CU_SLOT_BUFFER_TYPE*  cu_Vo, 
	CU_SLOT_BUFFER_TYPE*  cu_Vss, 
	ShouldSwap<T> shouldSwap , int nSlot , float sin_theta_c_x1000 /* ★ NEW (this work): was int */);

// ★ NEW (this work): RTX 20xx (sm_75) only. The step2 block is CU_SLOT_PAIRING_CAPACITY_16 x CU_SLOTS_PER_WORK = 65 x 15 = 975 threads
//   (31 warps). On sm_75 this kernel otherwise compiles to 66 registers -> 31 x 2304 = 71,424 > 65,536 registers per block, and the
//   launch is refused. The bound is applied only in the sm_75 device pass, so code for sm_86/sm_89/sm_120 is unchanged.
#if defined(__CUDA_ARCH__) && (__CUDA_ARCH__ < 800)
#define CU_SLOTPAIRING_BOUNDS __launch_bounds__(1024)
#else
#define CU_SLOTPAIRING_BOUNDS
#endif
template<typename T> __global__ void CU_SLOTPAIRING_BOUNDS cu_slotPairing_Streamed(
	int nSlot , ShouldSwap<T> shouldSwap , float sin_theta_c_x1000 /* ★ NEW (this work): was int */,
	bool bWriteBackPxlsForRendering, bool bUseExplicitSS,
	CU_SLOT_BUFFER_TYPE* cu_nPixel , 
	CU_SLOT_BUFFER_TYPE*  cu_Vo, 
	CU_SLOT_BUFFER_TYPE*  cu_Vss, 
	CU_SLOT_BUFFER_TYPE* cu_pType , 
	CU_SLOT_BUFFER_TYPE* cu_pZcrd , 
	CU_SLOT_BUFFER_TYPE* cu_pZnrm,
	CU_SLOT_BUFFER_TYPE* cu_bedSrc /* ★ NEW (this work): [nSlot] bed contact flags, see step2_slotPairing.cu */);
