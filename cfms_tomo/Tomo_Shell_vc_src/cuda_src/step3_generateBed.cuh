#pragma once
#include "cuda_runtime.h"
#include "device_launch_parameters.h"
#include <cuda.h>
#include <cuda_runtime_api.h>

#include "CUDA_types.cuh" 

using namespace Tomo;

// ★ NEW (this work): one bed rule for CPU and CUDA; see step3_generateBed.cu. blockDim.x must be a multiple of 32.
__global__ void cu_genBed(
	int nVoxelX, int nSlot,
	int bedtype, int R, int O2, int I2,
	const CU_SLOT_BUFFER_TYPE* cu_bedSrc,
	const CU_SLOT_BUFFER_TYPE* cu_bedGeo,
	CU_SLOT_BUFFER_TYPE* cu_nPixl,
	CU_SLOT_BUFFER_TYPE* cu_pType,
	CU_SLOT_BUFFER_TYPE* cu_pZcrd,
	CU_SLOT_BUFFER_TYPE* cu_pZnrm,
	CU_SLOT_BUFFER_TYPE* cu_nBed,
	bool bWriteBack);
