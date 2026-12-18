import numpy as np
import trimesh

ps_white = np.array( [255,255,255])

def normalize(x):
	n = np.linalg.norm(x)
	return x / n if n > 1e-12 else np.asarray(x, dtype=float)

def pt_to_plane_dist(point, plane_point, plane_normal):
    vec = np.subtract(point, plane_point).flatten()
    vec = normalize(vec)
    return np.dot( plane_normal, vec)


def append_bbox(bbox1,bbox2):
	bmin = bbox1[0]
	bmax = bbox1[1]
	bmin = np.min( np.column_stack((bmin,bbox2[0])).T , axis=0)
	bmax = np.max( np.column_stack((bmax,bbox2[1])).T , axis=0)
	return np.column_stack((bmin,bmax)).T

def point_to_bone_dist( point6f, bone6f):
	#[ORIGINAL METHOD - kept as-is for before/after comparison] cutType.bone_p2bdist
	#https://math.stackexchange.com/questions/322831/determing-the-distance-from-a-line-segment-to-a-point-in-3-space
	q  = np.array(point6f[0:3]) #reference vertex (or triangle center)
	qn = np.array(point6f[3:6]) #vertex normal (or triangle normal)
	p1 = np.array(bone6f[0:3]) #bone_tip
	p2 = np.array(bone6f[3:6]) #the other tip
	u  = np.subtract( p2, p1).flatten()
	v  = np.subtract(  q, p1).flatten()
	u_norm = np.linalg.norm( u)
	uv_dot = np.dot( u, v)
	criteria = uv_dot
	if np.abs(u_norm) > 1e-5:  criteria = uv_dot / (u_norm * u_norm)

	signed_dist1 = pt_to_plane_dist( p1, q, qn)
	signed_dist2 = pt_to_plane_dist( p2, q, qn)
	if all([signed_dist1 > 1e-3,signed_dist2 > 1e-3]):
		return max(signed_dist1, signed_dist2)*1e3

	if criteria > 1.:
		return np.linalg.norm( np.subtract( p2, q))
	elif criteria < 1e-5:
		return np.linalg.norm( np.subtract( p1, q))
	#else:# [0,1] interval
	p = p1 + (uv_dot / u_norm / u_norm) *u
	return np.linalg.norm( np.subtract(  p, q))


def point_to_bone_dist_v2( point6f, bone6f, normal_weight=0.5):
	#[NEW METHOD - improved] cutType.bone_p2bdist2
	#★ 2026-09-11: default normal_weight (lambda) 2.0 -> 0.5. The peer review (P1-M4) noted that
	#lambda=0.5 gave the ideal 6 components on M20/87k while the manuscript used 2.0. A sweep on
	#the synthetic density series (draft_sh4/lambda_sweep_mh.csv) showed lambda=0.5 or 1.0 giving the
	#fewest components in every one of the 18 (body, density) combinations and lambda>=2 in none, and
	#every measurement value is identical for lambda in [0.5, 8] (draft_sh4/lambda_measure.csv).
	#Results reported before 2026-09-11 used 2.0.
	#Distance from a surface point (with its outward normal) to a bone segment p1-p2.
	#The original point_to_bone_dist() applies a BINARY penalty (x1e3) whenever both bone
	#tips lie on the +normal side, using a hard cosine threshold (1e-3). That discontinuity
	#makes adjacent triangles with slightly different normals jump to different bones -> the
	#noisy, fragmented body parts reported in the paper (e.g. M20/87k hip not detected).
	#Here the penalty is a CONTINUOUS factor of the surface-to-segment distance, so
	#neighbouring elements vary smoothly and stay connected.
	q  = np.asarray(point6f[0:3], dtype=float) #reference vertex (or triangle center)
	qn = np.asarray(point6f[3:6], dtype=float) #vertex normal (or triangle normal)
	p1 = np.asarray(bone6f[0:3], dtype=float)  #bone_tip
	p2 = np.asarray(bone6f[3:6], dtype=float)  #the other tip
	u  = p2 - p1
	v  = q  - p1
	uu = np.dot( u, u)
	t  = np.dot( u, v) / uu if uu > 1e-12 else 0.0
	t  = min( 1.0, max( 0.0, t))            #clamp the projection onto the segment [p1,p2]
	closest = p1 + t * u
	d  = np.linalg.norm( q - closest)       #geometric point-to-segment distance

	#normal consistency: for a watertight body the bone must lie on the INWARD (~ -qn) side.
	to_bone = closest - q
	n = np.linalg.norm( to_bone)
	align = np.dot( qn, to_bone) / n if n > 1e-9 else 0.0  # +1: bone is outward (wrong side), -1: inward (good)
	return d * (1.0 + normal_weight * max( 0.0, align))


def point_to_bone_dist_noinv( point6f, bone6f):
	#★ NEW 2026-10-20 (TSE 1차 심사 R3-1, 제거 실험 전용) cutType.bone_p2bdist_noinv
	#point_to_bone_dist() 와 같은 판정(두 끝점이 모두 표면 바깥쪽, 코사인 임계값 1e-3)과 같은
	#갑작스러운 도약은 그대로 두고, 바꿔 넣는 값만 max(s1,s2)*1e3 대신 d*1e3 으로 한다.
	#즉 벌점을 받은 거리가 기하 거리 d 보다 작아지는 일(거리 역전)만 없앤 이진 패널티다.
	#원고가 지목한 두 문제(불연속·역전) 가운데 역전의 몫을 가르기 위한 변형이며 계측에는 쓰지 않는다.
	q  = np.asarray(point6f[0:3], dtype=float)
	qn = np.asarray(point6f[3:6], dtype=float)
	p1 = np.asarray(bone6f[0:3], dtype=float)
	p2 = np.asarray(bone6f[3:6], dtype=float)
	u  = p2 - p1
	v  = q  - p1
	uu = np.dot( u, u)
	t  = np.dot( u, v) / uu if uu > 1e-12 else 0.0
	t  = min( 1.0, max( 0.0, t))
	d  = np.linalg.norm( q - (p1 + t * u))
	signed_dist1 = pt_to_plane_dist( p1, q, qn)
	signed_dist2 = pt_to_plane_dist( p2, q, qn)
	if signed_dist1 > 1e-3 and signed_dist2 > 1e-3:
		return d * 1e3
	return d


def point_to_bone_dist_step( point6f, bone6f, normal_weight=0.5):
	#★ NEW 2026-10-20 (TSE 1차 심사 R3-1, 제거 실험 전용) cutType.bone_p2bdist_step
	#point_to_bone_dist_v2() 와 같은 정렬도 a 와 같은 세기 normal_weight(λ) 를 쓰되, 가중치를
	#연속 램프 1+λ·max(0,a) 대신 계단 1+λ·[a>0] 으로 둔다. 역전은 없고(항상 d 이상) 불연속만 남는다.
	#연속성의 몫을 가르기 위한 변형이며 계측에는 쓰지 않는다.
	q  = np.asarray(point6f[0:3], dtype=float)
	qn = np.asarray(point6f[3:6], dtype=float)
	p1 = np.asarray(bone6f[0:3], dtype=float)
	p2 = np.asarray(bone6f[3:6], dtype=float)
	u  = p2 - p1
	v  = q  - p1
	uu = np.dot( u, u)
	t  = np.dot( u, v) / uu if uu > 1e-12 else 0.0
	t  = min( 1.0, max( 0.0, t))
	closest = p1 + t * u
	d  = np.linalg.norm( q - closest)
	to_bone = closest - q
	n = np.linalg.norm( to_bone)
	align = np.dot( qn, to_bone) / n if n > 1e-9 else 0.0
	return d * (1.0 + normal_weight) if align > 0.0 else d


def smooth_vertex_labels(labels, tmesh, iterations=3):
	#Mesh-connectivity label smoothing: iterative neighbour-majority vote over the mesh graph.
	#Removes isolated mislabelled vertices (the disconnected/fragmented body parts reported in
	#the paper) regardless of the underlying distance metric. Used by cutType.bone_p2bdist3.
	labels = np.asarray(labels).copy()
	neighbors = tmesh.vertex_neighbors #list (per vertex) of adjacent vertex indices
	for _ in range(iterations):
		new_labels = labels.copy()
		for vi, nb in enumerate(neighbors):
			if len(nb) == 0: continue
			votes = np.append(labels[np.asarray(nb, dtype=int)], labels[vi]) #include self
			new_labels[vi] = np.bincount(votes).argmax()
		labels = new_labels
	return labels


def rescale(vertices, max_height, RxRyRz=(0., 0., 0.)):#avatar 키가 max_height가 되도록 self.과 joints를 확대시킨다. (RxRyRz was an undefined global -> now a parameter)
	m_min = np.ones(3) * 1e5
	m_max = np.ones(3) * -1e5
	p_min = np.min( vertices,axis=0)
	p_max = np.max( vertices,axis=0)
	m_min = np.min( np.array([p_min, m_min]), axis=0)
	m_max = np.max( np.array([p_max, m_max]), axis=0)

	vec1 = m_min * -1
	D1 = np.eye(4)
	D1[0:3,3] = m_min * -1

	R = trimesh.transformations.euler_matrix(
		RxRyRz[0],
		RxRyRz[1],
		RxRyRz[2], 'syxz')

	finalM = R @ D1
	finalM[:3, :3] *= max_height# / (m_max[2] - m_min[2])

	new_vtx = np.c_[ vertices, np.ones(len(vertices))]
	new_vtx = np.dot(finalM, new_vtx.T).T
	return new_vtx[:,0:3]

