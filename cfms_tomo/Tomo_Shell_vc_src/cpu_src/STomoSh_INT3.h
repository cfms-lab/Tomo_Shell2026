#pragma once
#include "STomoSh_Base.h"
#include "STomoVoxel.h"

using namespace Tomo;

// ★ NEW (this work): reads the debug switches of the CPU path (TOMO_DEBUG_SLOT_INPUT, TOMO_DEBUG_PAIR_OUTPUT,
//   TOMO_DEBUG_TRI_HIT_CALL, TOMO_CPU_FLAT_TRI, TOMO_CPU_ENV_LEGACY) once. _TomoSh_Function_Call calls it at the start
//   of every DLL call; Pixelize() and Pairing() then use the stored values instead of a _dupenv_s on every direction.
void  tomoCpuReadDebugEnv(void);

class DLLEXPORT STomoSh_INT3 : public STomoSh_Base
{
public:
  STomoSh_INT3();
  STomoSh_INT3(const STomoSh_INT3& Source);
  void	operator=(const STomoSh_INT3& Source);
  void	_Copy(const STomoSh_INT3& Source);
  ~STomoSh_INT3();

  void	Reset(void);
  void	Init(void);

  STomoVoxelSpaceInfo voxel_info;

  //virtual functions of STomoSh_Base
  void  Rotate(void);
  void  Pixelize();
  void  Pairing(void);
  void  GenerateBed(void);
  // ★ NEW (this work): number of bed cells found by GenerateBed() (one rule shared with CUDA); Calculate() turns it
  //   into Vbed. bedContact/bedBest are scratch buffers reused across directions (IsBedCandidate() was removed).
  int  nBedCell = 0;
  std::vector<int> bedContact, bedBest;
  std::vector<int> bedGeo;//★ NEW (this work): geometric contact candidates (x, y) of this direction (Tomo_bedContact.h)
  std::vector<unsigned char> bedMark;//★ NEW (this work): x_dim*y_dim marks, 1 = row-based contact, 2 = geometric candidate; cleared after use
  void  Calculate(void);
  TPVector   GetSSPixels(bool _bUseExplicitSS);//rendering
  TPVector  slotsToPxls(enumPixelType _type);//for rendering. time consuming. 

  void  vslotPair(const size_t S_W, SLOT_BUFFER_TYPE& S_L, SLOT_BUFFER_TYPE* curr_Pxl_slot, FLOAT32 theta_c,
    SLOT_SUM_TYPE& slotVo, SLOT_SUM_TYPE& slotVss);

  int  triVoxel(
    FLOAT32* _v0,
    FLOAT32* _v1,
    FLOAT32* _v2,
    FLOAT32* n0,
    FLOAT32* n1,
    FLOAT32* n2,
    /*output */ SLOT_BUFFER_TYPE* _Type_buffer);//for later CUDA version.


  void  createAlBePxls(         const size_t S_W, SLOT_BUFFER_TYPE& S_L,  SLOT_BUFFER_TYPE* curr_Pxl_slot);//Todo: �μ� ������ ����ü �ϳ��� ����.
    void  splitAlBe(            const size_t S_W, const size_t S_L,       SLOT_BUFFER_TYPE* curr_Pxl_slot);
    void  matchAlBeAlternation( const size_t S_W, SLOT_BUFFER_TYPE& S_L,  SLOT_BUFFER_TYPE* curr_Pxl_slot);
      inline int _xorAlBe(int _iTypeByte);
      bool  _hasPxlBetween(     const size_t S_W, SLOT_BUFFER_TYPE& S_L,  SLOT_BUFFER_TYPE* curr_Pxl_slot, int z0, int z1, int iTypeByte);

    void  matchPairNumber_Al_Be(const size_t S_W, SLOT_BUFFER_TYPE& S_L, SLOT_BUFFER_TYPE* curr_Pxl_slot);

    size_t  matchPairNumber_SS( const size_t S_W, SLOT_BUFFER_TYPE& S_L, SLOT_BUFFER_TYPE* curr_Pxl_slot, int nvb_type_byte, int be_type_byte);

    size_t countType(           const size_t S_W, const size_t S_L, SLOT_BUFFER_TYPE* curr_Pxl_slot, int typeByte = 0xff);
    SLOT_SUM_TYPE sumType(          const size_t S_W, const size_t S_L, SLOT_BUFFER_TYPE* curr_Pxl_slot, int typeByte = 0xff);
    VOXEL_ID_TYPE slotIDFromPtr(    const size_t S_W, SLOT_BUFFER_TYPE* curr_Pxl_slot) const;
    void  removeZNearPxls(      const size_t S_W, SLOT_BUFFER_TYPE& S_L, SLOT_BUFFER_TYPE* curr_Pxl_slot, int typeByte);
    void  sortSlotByZ(          const size_t S_W, const SLOT_BUFFER_TYPE S_L, SLOT_BUFFER_TYPE* curr_Pxl_slot);
    SLOT_BUFFER_TYPE erasePxl(  const size_t S_W, const size_t S_L, int p_id, SLOT_BUFFER_TYPE* curr_Pxl_slot);
    void  insertPxl(            const size_t S_W, SLOT_BUFFER_TYPE& S_L, SLOT_BUFFER_TYPE* curr_Pxl_slot,
      SLOT_BUFFER_TYPE _type, SLOT_BUFFER_TYPE _z, SLOT_BUFFER_TYPE nZ);

    void  createTCPixels(       const size_t S_W, const size_t S_L, SLOT_BUFFER_TYPE* curr_Pxl_slot);
    size_t  createShadowCastor( const size_t S_W, SLOT_BUFFER_TYPE& S_L, SLOT_BUFFER_TYPE* curr_Pxl_slot, FLOAT32 theta_c, bool _bUseExplicitSS=false);
    void  createShadowAcceptor( const size_t S_W, SLOT_BUFFER_TYPE& S_L, SLOT_BUFFER_TYPE* curr_Pxl_slot, int nvb_type_byte, int nva_type_byte);
      
    SLOT_SUM_TYPE  createVoPixels(       const size_t S_W, SLOT_BUFFER_TYPE& S_L, SLOT_BUFFER_TYPE* curr_Pxl_slot);
    SLOT_SUM_TYPE  createVss_Explicit(   const size_t S_W, SLOT_BUFFER_TYPE& S_L, SLOT_BUFFER_TYPE* curr_Pxl_slot);
    SLOT_SUM_TYPE  createVss_Implicit(   const size_t S_W, SLOT_BUFFER_TYPE& S_L, SLOT_BUFFER_TYPE* curr_Pxl_slot);
  
  void  matchAlBePairBriefly(const size_t S_W, SLOT_BUFFER_TYPE& S_L, SLOT_BUFFER_TYPE* curr_Pxl_slot);
  void  createShadowBriefly(const size_t S_W, SLOT_BUFFER_TYPE& S_L, SLOT_BUFFER_TYPE* curr_Pxl_slot, FLOAT32 theta_c);
};

