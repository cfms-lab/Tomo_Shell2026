#pragma once
#include "../Tomo_types.h"
#include "CUDA_types.cuh"
#include <vector>

using namespace Tomo;

class DLLEXPORT SlotData
{
public:
	SlotData();
	SlotData(const SlotData& Source);
	void	operator=(const SlotData& Source);
	void	_Copy(const SlotData& Source);
	~SlotData();

	void	Reset(void);
	void	Init(void);

	void	Malloc(int _nSlot);
	void  Free(void);

	bool	bDevice;//true=GPU, false=CPU

	static const int n_uliData = 4;
	static const int s_uliData = sizeof(CU_ULInt) * n_uliData;
	union
	{
		struct 
		{ 
			//params
			CU_ULInt nSlot, nSlotData;
			CU_ULInt s_nSlot, s_nSlotData;
		};			
		CU_ULInt uliData[n_uliData];
	};

	//GPU memory.
	static const int n_sbpData = 12;//★ NEW (this work): was 9 (+cu_sBedSrc, cu_nBed, cu_sBedGeo)
	static const int s_sbpData = sizeof(CU_SLOT_BUFFER_TYPE*) * n_sbpData;
	union
	{
		struct
		{
			CU_SLOT_BUFFER_TYPE* cu_sNPxl;//number of pxles in slot (X,Y)
			CU_SLOT_BUFFER_TYPE* cu_sVo;//pixel volume
			CU_SLOT_BUFFER_TYPE* cu_sVss;//pixel support structure volume

			CU_SLOT_BUFFER_TYPE* cu_sdType;//type of pixel
			CU_SLOT_BUFFER_TYPE* cu_sdZcrd;///Z coordinate of pixel
			CU_SLOT_BUFFER_TYPE* cu_sdZnrm;//normal vector's Z-component of pixel
			CU_SLOT_BUFFER_TYPE* cu_sdKey;//packed (z,nZ) entry-claim key for lock-free dedup insert (device only, 0=empty)
			CU_SLOT_BUFFER_TYPE* cu_sdTri;//min inserting (parent) triangle ID per entry; defines the deterministic CPU-like truncation order (device only)

			CU_SLOT_BUFFER_TYPE* cu_ReducedSum_Buffer;//4 byte
			CU_SLOT_BUFFER_TYPE* cu_sBedSrc;//★ NEW (this work): per slot, 1 = bed contact cell (written by step2 pairing, read by cu_genBed). device only
			CU_SLOT_BUFFER_TYPE* cu_nBed;//★ NEW (this work): one int, number of bed cells of this direction (cu_genBed). device only
			CU_SLOT_BUFFER_TYPE* cu_sBedGeo;//★ NEW (this work): per slot, 1 = geometric contact candidate (cu_bedGeomContact, read by cu_genBed). device only
		};
		CU_SLOT_BUFFER_TYPE* sbpData[n_sbpData];
	};

	void	ReadPxls(
		CU_SLOT_BUFFER_TYPE* nPixel,
		CU_SLOT_BUFFER_TYPE* pType,
		CU_SLOT_BUFFER_TYPE* pZcrd,
		CU_SLOT_BUFFER_TYPE* pZnrm);

	void	SetZero(void);

	//stream
	cudaStream_t	stream;
	cudaEvent_t		event;
	
	#ifdef _CUDA_USE_REDUCED_SUM_BATCH
	cudaStream_t Vo_stream, Vss_stream;
	cudaEvent_t		Vo_event, Vss_event;
	#endif

	void	CreateStream(void);
	void	DestroyStream(void);

};

typedef std::vector<SlotData> SlotDataVector;
typedef SlotDataVector::iterator SlotDataIterator;

