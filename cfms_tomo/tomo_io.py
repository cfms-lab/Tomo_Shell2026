#---------------------------------------------------------
# interface to Cpp Dll (ctypes)

import numpy as np
import ctypes as ct

Cptr1i  = ct.POINTER(ct.c_short)#16bit
Cptr1iL  = ct.POINTER(ct.c_long)#32bit. for element IDs'
Cptr1d  = ct.POINTER(ct.c_float)#32bit

# ★ NEW (this work): the DLL reads every array as one flat, row-major (C-ordered) buffer of a fixed type.
#   trimesh 4.4.0 returns vertex_normals in Fortran order and .astype keeps it; such an array used to
#   pass silently and the DLL read scrambled, non-unit normals. Refuse a wrong layout or type instead.
def _dll_buffer( X, dtype):
	if X.dtype != dtype:
		raise TypeError('DLL array must be %s, got %s' % (np.dtype(dtype), X.dtype))
	if not X.flags['C_CONTIGUOUS']:
		raise ValueError('DLL array must be C-contiguous (use np.ascontiguousarray); got strides %s' % (X.strides,))
	return X
def np_to_Cptr1i( X): 	return _dll_buffer(X, np.int16).ctypes.data_as(Cptr1i)
def np_to_Cptr1iL( X):	return _dll_buffer(X, np.int32).ctypes.data_as(Cptr1iL)
def np_to_Cptr1d( X):	return _dll_buffer(X, np.float32).ctypes.data_as(Cptr1d)

def Cptr1i_to_np(ptr, rows):
	if rows == 0:	return []
	return np.array(ptr[:rows]).astype(np.int16)

def Cptr1iL_to_np(ptr, rows):
	if rows == 0:return []
	return np.array(ptr[:rows]).astype(np.int32)

def Cptr1d_to_np(ptr, rows):
	if rows == 0:return []
	return np.array(ptr[:rows]).astype(np.float32)


#--------------------------------------------------------------
#strings
def my_FStr(float_value, precision=1):
	return "{0:.{precision}f}".format(float_value, precision=precision)
def my_toRadian(degree):	return degree * np.pi / 180.
def my_toDegree(radian):	return radian * 180. / np.pi

FStr     = np.vectorize( my_FStr)
toRadian = np.vectorize( my_toRadian)
toDegree = np.vectorize( my_toDegree)
#--------------------------------------------------------------
import time
import datetime
def StartTimer(str=""):
  if len(str)>0:
    print(str)
  return time.time()

def EndTimer( start_time, filename):
	end_time = time.time();    total_time = end_time - start_time
	print(filename + '= ', datetime.timedelta(seconds=total_time), ' seconds \n' )

def smallestN_indices(data1D, N, maintain_order=False):#find N optimal (smallest) and N worst (largest) values
	# ★ NEW (this work): rank the exact values. The old code rounded to 0.1 g first and used an unstable sort,
	#   so every direction under 0.05 g tied at 0 and an arbitrary one was returned instead of the minimum.
	#   Stable sorts: equal values go to the lowest direction index, for both best and worst.
	data1D = np.asarray(data1D)
	best_IDs = np.argsort(data1D, kind='stable')
	worst_IDs = np.argsort(-data1D, kind='stable')
	if best_IDs.size >=N:
		return (best_IDs[:N],worst_IDs[:N])
	return (best_IDs, worst_IDs)


def findOptimals(YPR, Mss,  bVerbose = False, nOptimalToFind = 1):#data is 1D array
	from cfms_tomo.tomo_result import TomoResult
	(best_IDs, worst_IDs) = smallestN_indices( Mss, nOptimalToFind, maintain_order=True)
	nOptimalToFind = min(best_IDs.size, nOptimalToFind)
	bests 	= []
	worsts  = []
	for i in range(nOptimalToFind):
		b_id = best_IDs[i]
		B    =  TomoResult( [YPR[b_id,0], YPR[b_id,1], YPR[b_id,2],
                        	0, Mss[b_id], Mss[b_id]])

		w_ID = worst_IDs[i]
		W    =  TomoResult( [YPR[w_ID,0], YPR[w_ID,1], YPR[w_ID,2],
                        0, Mss[w_ID], Mss[w_ID]] )

		if bVerbose:
			B.print()
			W.print()

		bests.append( B)
		worsts.append(W)
	return (bests[0], worsts[0])

