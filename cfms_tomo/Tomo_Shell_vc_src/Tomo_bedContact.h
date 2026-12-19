#pragma once
// ★ NEW (this work): bed contact cells from the mesh geometry. Shared by the CPU path (STomoSh_INT3::GenerateBed) and the
//   CUDA path (cu_bedGeomContact in cuda_src/step1_voxelize.cu), so both make the same float decisions for the same
//   coordinates (device code uses __fmul_rn/__fadd_rn so nvcc does not fuse them into FMAs that the CPU code does not do).
//
//   Why: pixels are sampled only at cell centres. A thin wall that stands on the plate (an open shell rim, or a nearly
//   vertical wall) can pass between the centres, so the slots hold no row at z <= 0 and the old rule found no contact:
//   with a raft the bed mass was 0 and such directions looked best.
//
//   Rule: in rasterizer coordinates (after the transform, + g_fMARGIN; the cell of a point p is (int(p.x), int(p.y))),
//   the part of a triangle below z' = TOMO_BED_CONTACT_Z touches the plate (pixel z = int(z') <= 0 is the same band).
//   A grid cell is a geometric contact cell when that part's xy projection covers a point of the cell:
//   candidate cells int(minx)..int(maxx) x int(miny)..int(maxy), kept unless an edge normal of the clipped polygon
//   separates the polygon from the cell square [x, x+1] x [y, y+1] (closed intervals). The caller keeps a geometric cell
//   only if no row-based contact cell lies within one cell of it (see GenerateBed / cu_genBed).
#ifdef __CUDACC__
#define TOMO_BC_HD __host__ __device__ __forceinline__
#else
#define TOMO_BC_HD inline
#endif

#ifdef __CUDA_ARCH__
#define TOMO_BC_MUL(a, b) __fmul_rn((a), (b))
#define TOMO_BC_ADD(a, b) __fadd_rn((a), (b))
#define TOMO_BC_SUB(a, b) __fsub_rn((a), (b))
#define TOMO_BC_DIV(a, b) __fdiv_rn((a), (b))
#else
#define TOMO_BC_MUL(a, b) ((a) * (b))
#define TOMO_BC_ADD(a, b) ((a) + (b))
#define TOMO_BC_SUB(a, b) ((a) - (b))
#define TOMO_BC_DIV(a, b) ((a) / (b))
#endif

#define TOMO_BED_CONTACT_Z 1.0f //z' below which a triangle part touches the plate (pixel z = int(z') <= 0)

namespace Tomo
{
  struct TomoBedContactPoly
  {
    int   n;                              //0 (the triangle does not reach below z'), 3 or 4
    float x[4], y[4];                     //clipped polygon (xy)
    float nx[4], ny[4], pmin[4], pmax[4]; //edge normals and the polygon's extent along each
    int   cx0, cy0, cx1, cy1;             //candidate cells, not yet limited to the grid
  };

  //clip triangle (a, b, c: x, y, z in rasterizer coordinates) to z < TOMO_BED_CONTACT_Z; prepare the overlap test.
  TOMO_BC_HD int tomoBedContactSetup(const float* a, const float* b, const float* c, TomoBedContactPoly& P)
  {
    const float* V[3] = { a, b, c };
    const float zc = TOMO_BED_CONTACT_Z;
    P.n = 0;
    for (int i = 0; i < 3; i++)
    {
      const float* p = V[i];
      const float* q = V[(i + 1) % 3];
      const bool pin = p[2] < zc, qin = q[2] < zc;
      if (pin) { P.x[P.n] = p[0]; P.y[P.n] = p[1]; P.n++; }
      if (pin != qin)
      {
        const float t = TOMO_BC_DIV(TOMO_BC_SUB(zc, p[2]), TOMO_BC_SUB(q[2], p[2]));
        P.x[P.n] = TOMO_BC_ADD(p[0], TOMO_BC_MUL(t, TOMO_BC_SUB(q[0], p[0])));
        P.y[P.n] = TOMO_BC_ADD(p[1], TOMO_BC_MUL(t, TOMO_BC_SUB(q[1], p[1])));
        P.n++;
      }
    }
    if (P.n == 0) return 0;
    float minx = P.x[0], maxx = P.x[0], miny = P.y[0], maxy = P.y[0];
    for (int k = 1; k < P.n; k++)
    {
      minx = (P.x[k] < minx) ? P.x[k] : minx;  maxx = (P.x[k] > maxx) ? P.x[k] : maxx;
      miny = (P.y[k] < miny) ? P.y[k] : miny;  maxy = (P.y[k] > maxy) ? P.y[k] : maxy;
    }
    P.cx0 = int(minx); P.cx1 = int(maxx); P.cy0 = int(miny); P.cy1 = int(maxy);
    for (int i = 0; i < P.n; i++)
    {
      const int j = (i + 1 < P.n) ? i + 1 : 0;
      P.nx[i] = TOMO_BC_SUB(P.y[i], P.y[j]);//(-ey, ex): normal of edge i -> j
      P.ny[i] = TOMO_BC_SUB(P.x[j], P.x[i]);
      float lo = TOMO_BC_ADD(TOMO_BC_MUL(P.nx[i], P.x[0]), TOMO_BC_MUL(P.ny[i], P.y[0])), hi = lo;
      for (int k = 1; k < P.n; k++)
      {
        const float s = TOMO_BC_ADD(TOMO_BC_MUL(P.nx[i], P.x[k]), TOMO_BC_MUL(P.ny[i], P.y[k]));
        lo = (s < lo) ? s : lo;  hi = (s > hi) ? s : hi;
      }
      P.pmin[i] = lo; P.pmax[i] = hi;
    }
    return P.n;
  }

  //does the clipped polygon cover a point of cell (cx, cy)? (cx, cy) must be one of the candidate cells.
  TOMO_BC_HD bool tomoBedContactCell(const TomoBedContactPoly& P, int cx, int cy)
  {
    const float X0 = float(cx), X1 = float(cx + 1), Y0 = float(cy), Y1 = float(cy + 1);
    for (int i = 0; i < P.n; i++)
    {
      const float nx = P.nx[i], ny = P.ny[i];
      const float smin = TOMO_BC_ADD(TOMO_BC_MUL(nx, (nx >= 0.f) ? X0 : X1), TOMO_BC_MUL(ny, (ny >= 0.f) ? Y0 : Y1));
      const float smax = TOMO_BC_ADD(TOMO_BC_MUL(nx, (nx >= 0.f) ? X1 : X0), TOMO_BC_MUL(ny, (ny >= 0.f) ? Y1 : Y0));
      if (smax < P.pmin[i] || smin > P.pmax[i]) return false;
    }
    return true;
  }
}
