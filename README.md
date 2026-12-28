# Tomo_Shell2026

**3D 프린팅 지지구조 부피 예측 — solid & shell 메쉬, CPU/CUDA**
Support-structure volume prediction for 3D printing (solid & shell meshes, CPU/CUDA) — latest public release of the Tomo series.

얇은 쉘 구조의 인체 마네킨 메쉬와 일반적인 닫힌(solid) 메쉬에 대해 **3D 프린팅 최적 배향**과 **지지구조 부피·필라멘트 소모량**을 예측하는 "지지구조 단층촬영(support structure tomography)" 코드와, 이를 위한 **인체 메쉬 분할·계측** 코드를 담고 있습니다. 2025년 한국섬유공학회지에 발표한 세 편의 논문 코드가 그대로 들어 있고, 발표 이후 정정·개선한 부분은 소스 안에 `★ NEW` 주석으로 표시되어 있습니다. 다만 지지구조 계산 엔진(`cfms_tomo`)은 2026-12-19 판부터 오류를 그 자리에서 고쳤으므로 `TSE_TomoSh1.py`·`TSE_TomoSh2.py` 의 계산 결과가 발표 당시와 다릅니다(§3).

> - 이 리포지토리는 `cfms-lab/Tomo_Shell2025`(원본)의 후속 **공개판**입니다. 개발은 별도의 비공개 리포지토리에서 진행하며, 이곳에는 검증된 스냅샷만 올립니다.
> - 논문 초안(미발표 원고) 폴더는 이 공개판에 **포함되어 있지 않습니다.** 관련 코드(`BodyMeasureRobust`, `bone_p2bdist2` 등)만 포함되며, 상세 내용은 논문 게재 후 공개합니다.

---

## 1. 빠른 시작 (Windows, 수업·실습용)

| 항목 | 요구 사항 |
|---|---|
| OS | Windows 10/11 x64 (C++ 계산 엔진이 `cfms_tomo/Tomo_Shell2026.dll` 로 미리 빌드되어 있음) |
| Python | **3.10 권장** (`.python-version` = 3.10.20). 3.11/3.12도 동작. 3.13 이상은 일부 패키지 설치 실패 가능 |
| GPU | 선택 사항. CUDA 모드는 NVIDIA GPU + CUDA 13.3 런타임 필요. DLL 에 RTX 20xx(sm_75)·30xx(sm_86)·40xx(sm_89)·50xx(sm_120) 용 GPU 코드가 들어 있음(RTX 4090 에서 실행 검증, RTX 20xx·30xx·50xx 실물에서는 이 DLL 을 아직 돌려 보지 않음). GPU 메모리는 기본 설정에서 약 5.5–6.7 GB 이므로 8 GB 이하 카드는 `TOMO_CUDA_STREAMS=2`(약 1.6–2.0 GB, 속도는 거의 같음) 권장. GPU가 없으면 CPU 모드로 동작 |

```powershell
# 1) 받기
git clone https://github.com/cfms-lab/Tomo_Shell2026.git
cd Tomo_Shell2026

# 2) 가상환경 만들기 (폴더 이름은 .venv 로 — pics/regen_pics.ps1 이 이 경로를 사용)
python -m venv .venv
.\.venv\Scripts\activate

# 3) 패키지 설치
pip install -r "requirements(python3.10).txt"

# 4) 첫 실행: 쉘 메쉬(바디스) 최적 배향 탐색
python TSE_TomoSh1.py
```

실행이 끝나면 3D 그래프(matplotlib) 창 또는 polyscope 뷰어가 열립니다. 창이 뜨지 않는 환경(원격, CI)에서는 `TOMO_NO_SHOW=1` 을 설정하고 `TOMO_PLOT3D_SAVE=파일명.png` 로 그림만 저장할 수 있습니다(아래 §4 참고).

---

## 2. 세 가지 예제 스크립트 (2025 한국섬유공학회지 발표 코드)

세 스크립트는 모두 **파일 상단의 변수로 입력 메쉬를 고르는 방식**입니다(주석 처리된 줄 중 하나를 살리면 됩니다). 명령행 인자는 받지 않습니다.

### `TSE_TomoSh1.py` — 얇은 쉘 구조 마네킨 메쉬의 3D프린팅 필라멘트 소모량 예측
Filament Usage Prediction in 3D Printing of Thin-Shell-Structured Manikin Mesh
· [한국섬유공학회지 2025-10, TSE.2025.62.319](http://dx.doi.org/10.12772/TSE.2025.62.319)

- 입력: `DataSet` 변수 (`MeshData/(1)sphere.ply` ~ `(7)bodice5.ply`). 환경변수 `TOMO_MESH_FILE` 로도 지정 가능.
- `theta_YP = 0` 이면 지정한 자세 하나만 계산, `theta_YP = 5` 이면 5° 간격으로 전체 자세를 탐색해 최적 배향을 찾습니다.
- 프린터 조건(벽 두께, 채움률, 임계각 60°, 래프트 등)은 `(2) specify 3D printer's g-code conditions` 블록에서 수정합니다.

![sh1](pics/tomo_sh1.png)

**solid 메쉬도 그대로 지원합니다.** 입력 메쉬가 watertight(닫힌 면)인지 여부로 `bShellMesh` 를 자동 판정하므로(★ NEW), Stanford Bunny 같은 일반 메쉬를 넣으면 별도 설정 없이 같은 파이프라인이 돌아갑니다.

```powershell
$env:TOMO_MESH_FILE = 'MeshData/Bunny_69k.stl'   # 약 69k 삼각형
python TSE_TomoSh1.py
```

![solid1](pics/tomo_solid1.png)

### `TSE_TomoSh2.py` — 뼈대 구조와 군집 분석을 이용한 인체 마네킨의 최적 3D프린팅
Optimal 3D Printing of Human Manikin Using Bone Structure and Cluster Analysis
· [한국섬유공학회지 2025-12, TSE.2025.62.337](http://dx.doi.org/10.12772/TSE.2025.62.337)

- 입력: `filename` 변수 (`MeshData/SK6th_*.gltf`, `masha1_*.gltf` — 뼈대(skeleton)가 포함된 glTF).
- CUDA 사용 여부: 환경변수 `TOMO_USE_CUDA=1` / `0` (기본값 CPU).
- 그 밖의 슬라이싱 옵션도 환경변수로 바꿀 수 있습니다: `TOMO_THETA_YP`(탐색 각도 간격, 기본 10°), `TOMO_SHELL_MESH`, `TOMO_SHELL_THICKNESS`, `TOMO_BED_TYPE`.
- 발표본과 동일한 코드입니다(★ NEW 없음).

![sh2](pics/tomo_sh2.png)

### `TSE_TomoSh3.py` — 뼈대 구조와 군집 분석을 이용한 사용자 정의 삼차원 인체 계측
User-Defined Three-Dimensional Human Body Measurement Using Bone Structure and Cluster Analysis
· [한국섬유공학회지 2025, TSE.2025.62.346](http://dx.doi.org/10.12772/TSE.2025.62.346)

- 입력: `gltfLoader(filename=..., max_height=...)` — `max_height` 는 SizeKorea 키(mm).
- 환경변수 `TSE_SH3_USE_ROBUST` (기본 `1`): `1` 이면 개선된 강건 계측 파이프라인(`BodyMeasureRobust` + `bone_p2bdist2`), `0` 이면 발표본 그대로(baseline)를 실행합니다. 두 결과를 나란히 비교할 수 있습니다.

![sh3](pics/tomo_sh3.png)

---

## 3. 발표본 대비 변경 사항 (`★ NEW` 표시)

발표본 코드는 원형을 유지하고, 새 항목은 **이름을 달리해서**(`*_v2`, `BodyMeasureRobust`, `bone_p2bdist2/3`, `bone_skinweight`) 추가했습니다. 소스에서 `★ NEW` 를 검색하면 모두 찾을 수 있습니다. 예외는 `cfms_tomo` 입니다. 이 코드를 다른 곳에서 다시 쓸 수 있도록, 2026-12-19 판에서 찾은 오류는 새 이름으로 나누지 않고 기본 동작을 고쳤습니다(표 아래 「2026-12-19 오류 수정」).

| 위치 | 변경 내용 |
|---|---|
| `TSE_TomoSh1.py` | PLA 밀도를 측정값 0.001121 g/mm³ 로 정정(논문 Table 1의 0.0121은 오타). `bShellMesh` 를 watertight 여부로 자동 판정 |
| `cfms_meshcut/cut_math.py`, `cut_function.py` | 점-뼈대 거리 분할의 연속 법선 패널티 `point_to_bone_dist_v2`, `cutType.bone_p2bdist2 / bone_p2bdist3 / bone_skinweight` (고해상도 메쉬에서 둘레선 검출이 깨지는 문제 개선). 패널티 세기 λ 의 기본값은 **0.5** (2026-09-11, 이전 2.0; 계측값은 λ 0.5~8 에서 동일하고 연결성분은 0.5 에서 가장 적음). 제거 실험용 변형 `cutType.bone_p2bdist_noinv`(거리 역전만 없앤 이진 패널티)·`bone_p2bdist_step`(연속 램프 대신 계단)을 2026-12-18 판에 추가(계측에는 쓰지 않음) |
| `cfms_bodym/robust.py` | `BodyMeasureRobust`: 분할 실패 격리, 둘레선 **두 단계 유효성 검증**(절단면에 닫힌 곡선이 있어야 하고, 그 곡선이 절단 원점을 감싸야 함 — 원 구현은 열린 곡선의 길이를 둘레로 보고할 수 있었음), 감김수(winding number) 판정 선택(`VALIDITY='winding'`), 채택되지 않은 항목의 사유 기록(`girth_status`: no_section / no_closed_loop / rejected), 비다양체 허용 길이 측정 |
| `highfestiva_gltfLoader/` | 볼록껍질 씨앗의 초기화되지 않은 점 제거(배율 결함; 발표본 재현은 `TOMO_HULL_SEED_FIX=0`), 애니메이션이 없는 glTF(정지 자세 리그) 지원 |
| `tools/` | 보조 스크립트(2026-09-11 부터 공개). `mh_avatar.py`: MakeHuman 합성 인체(.npz)를 분할·계측 파이프라인에 물리는 어댑터와 분할 통계(연결성분·오분류 면적·스킨 가중치 라벨 일치율). `makehuman_*.py`: MakeHuman/Blender 헤드리스 내보내기. `check_hull_variant.py`: 배율 결함 전후 비교. `build_tse_docx.py`: 원고 빌드(원고 폴더가 필요하므로 이 공개판에서는 단독 실행 대상이 아님) |
| `cfms_tomo/Tomo_Shell2026.dll`, `Tomo_Shell_vc_src/` | CUDA 13.3 으로 재빌드. 2026-12-18 판부터 GPU 코드에 sm_75·86·89·120 포함(이전 DLL 은 sm_120 전용이라 RTX 50xx 가 아닌 카드에서는 CUDA 모드가 오류 메시지만 남기고 종료됨). 같은 판에서 CPU 모드의 스레드 처리를 방향마다 새로 만들던 방식에서 상주 작업 스레드로 변경 — 결과는 비트 단위로 같고, 정육면체 메쉬 2° 격자·16스레드(16코어 데스크톱 CPU)에서 3.8 s → 0.4 s. 2026-12-19 판(「Xmas」 버전)에서 CUDA 모드의 지지구조 임계각 비교를 CPU 모드와 같은 소수(float) 비교로 바꿈 — 이전 DLL 은 기준값을 정수로 잘라서(60° 에서 −866) 법선 z 성분이 꼭 −0.866 인 아랫면을 CPU 모드와 다르게 처리했고, `bUseExplicitSS = False`(`SlicingOptions` 기본값, `TSE_TomoSh2.py` 가 이 설정)로 계산하면 일부 배향에서 CUDA 의 지지구조 부피가 더 크게 나왔음(`bUseExplicitSS = True` 인 `TSE_TomoSh1.py` 는 이 수정과 무관함). 같은 판부터 CUDA 실행 중 오류가 나면 `Cuda failure <파일>:<줄>: '<오류>'` 를 찍고 종료 코드 3 으로 끝남(이전 DLL 은 종료 코드 0 으로 끝나 호출한 쪽에서 실패가 드러나지 않았음). 2026-12-29 판(「Xmas-hoist」 버전)에서 CPU 모드가 방향마다 읽던 디버그 환경변수를 DLL 호출당 한 번만 읽게 바꿈 — 결과는 「Xmas」 버전과 비트 단위로 같고, 작은 메쉬의 방향 탐색이 빨라짐(표 아래 「2026-12-29 CPU 탐색 속도」). int16 오버플로로 지지구조 부피가 음수·축소되던 문제 수정(`BUGREPORT_2026-07-03_INT16_vss_overflow.md`), CUDA 슬롯 삽입 경합 수정(`TODO_CUDA_issues_2026-07-04.md`, 당시 RTX 5080 에서 취약 방향 반복 실행 결과 일치 확인). 셸 메쉬에서 CUDA 결과가 실행마다 달랐던 문제와, 래프트를 켜면 CPU 모드와 CUDA 모드의 지지구조 질량이 달랐던 문제는 2026-12-19 오류 수정(표 아래)에서 고침. 정확성 수정 후 속도 회귀는 `PERF_REGRESSION_2026-07-05_correctness_fix.md` 참고 |

### 2026-12-19 오류 수정 — 「Xmas」 버전 (`cfms_tomo`)

이 판부터 DLL 과 `cfms_tomo` 의 파이썬 코드가 바뀌어 `TSE_TomoSh1.py`·`TSE_TomoSh2.py` 의 CPU·CUDA 결과가 이전과 다릅니다. 고친 곳에는 `★ NEW (this work)` 주석을 달았습니다. 아래 1~8번을 고치기 전 동작은 이 리포의 커밋 `1ada16c` 로 재현됩니다. 수치는 RTX 4090, 5° 간격 5329 방향에서 쟀습니다.

이날 고친 판 전체(위 표의 CUDA 임계각 float 비교와 아래 1~8번)를 **「Xmas」 버전**이라 부릅니다. 이 리포에서는 git 태그 `Xmas`(커밋 `bd6a39e`)가 이 판이고, DLL 의 sha256 은 `bf24b709…` 입니다. 그 전 판은 커밋 `9a4ace5`(2026-12-18 스냅샷)입니다. 두 판은 계산 결과가 다르므로(특히 raft·brim·skirt 를 켠 Mss), 두 판으로 계산한 값을 섞어 비교하지 마십시오.

1. **법선 배열 순서.** trimesh(4.4.0)의 `vertex_normals` 는 열 우선(Fortran) 배열입니다. 그런데 `cfms_tomo/tomo_dll_interface.py` 와 `cfms_tomo/shell_test/tomoSh_io_trimesh.py` 가 이 배열을 그대로 DLL 에 넘겼습니다. DLL 은 x·y·z 가 차례로 놓인 행 우선 배열로 읽으므로 법선이 뒤섞였습니다(CPU·CUDA 모두). 이제 DLL 에 넘기는 배열을 모두 행 우선(C)으로 바꿉니다. 자료형이나 배열 순서가 맞지 않으면 `TypeError`·`ValueError` 를 냅니다.
2. **CUDA 화소 키.** 법선 z 성분이 −1.024 보다 작으면(1번처럼 단위 법선이 아닐 때) 화소 키에서 높이 값이 지워졌습니다. 그래서 같은 입력에서도 실행마다 Mss 가 달랐습니다(`TSE_TomoSh1.py` 기본 입력 bodice1 을 CUDA 로 두 번 실행하면 806 방향). 이제 법선 값을 ±2.047 로 자르고 키를 다시 짰습니다. 단위 법선에서는 결과가 그대로입니다.
3. **최적 방향 고르기.** `smallestN_indices`(`tomo_io.py`, `tomoSh_io_trimesh.py`)가 Mss 를 0.1 g 단위로 반올림한 뒤 정렬했습니다. 조각이 0.1 g 보다 가벼우면 모든 방향이 동점이 되어 사실상 아무 방향이나 골랐습니다. 이제 반올림하지 않고, 값이 같으면 번호가 작은 방향을 고릅니다. `TSE_TomoSh2.py` 의 bone4 분할(6조각)에서 고른 방향의 Mss 합은 CUDA 0.0179 g, CPU 0.0205 g 이었고, 7번 바닥판 수정 뒤에는 둘 다 0.0535 g, 8번 접촉 판정 보강 뒤에는 둘 다 0.1170 g 입니다.
4. **CUDA 슬롯 넘침.** 한 화소 기둥에 서로 다른 화소가 512 개 넘게 쌓이는 큰 메쉬(약 51만 면, 이 리포에는 없음)에서는 넘친 화소가 스레드 실행 순서대로 버려졌습니다. 그래서 결과가 실행마다 달랐습니다(Mss 약 130 방향, Mo 약 2,000 방향). 이제 버린 화소를 기록해 두고, 넘친 슬롯을 원래 규칙(삼각형 번호가 작은 것부터 63 개)대로 다시 만듭니다. 방향 탐색 중 바닥판 계산이 채우지 않은 칸을 읽던 오류(`step2_slotPairing.cu`)도 고쳤습니다. 이제 이 메쉬도 실행마다 같은 결과가 나옵니다. 계산 시간은 17.7 s 에서 18.3 s 로 늘었고, 기록용으로 스트림마다 약 12 MB(기본 8개면 약 0.1 GB)를 더 씁니다. 기본값이 아닌 래스터라이저(`TOMO_CUDA_WARP_TRI=0`, `TOMO_CUDA_ORIGINAL_TRI_VOXELIZE=0`)는 고치지 않았습니다.
5. **메모리 누수.** DLL 을 부를 때마다 CUDA 는 약 1 GB, CPU 는 약 1 MB 를 풀지 않았습니다. 이제 다음 호출이나 `OnDestroy()` 에서 이전 결과를 풉니다. `OnDestroy()` 뒤에 `getnData2i()` 를 부르면 0 을 돌려줍니다.
6. `run_dll` 이 볼록 껍질 삼각형을 좌표(`H.triangles`)로 넘기던 것을 꼭짓점 번호(`H.faces`)로 고쳤습니다. 이 값을 읽는 계산이 없어 결과는 같습니다.
7. **바닥판(raft·brim·skirt) 규칙.** CPU 와 CUDA 가 바닥판을 서로 다른 규칙으로 계산했습니다. CUDA 는 바닥판 칸마다 지지 부피에 1 을 더했습니다. 그래서 바닥판 두께(BedThickness)가 빠졌고, 방향 탐색 값과 한 방향만 계산한 값이 서로 달랐습니다. CPU 는 화소 기둥의 맨 아래 화소 하나만 보고, 그 화소가 꼭 z = 0 일 때만 바닥에 닿았다고 보았습니다. 또 바닥판 화소를 붙이는 도중에 그 화소를 다시 읽어서, 결과가 격자를 훑는 순서에 따라 달라졌습니다. 이제 두 경로가 같은 규칙을 씁니다.
   - 바닥에 닿은 칸: z ≤ 0 에 윗면이나 아랫면 화소(법선 z 성분이 0 이 아닌 화소)가 있는 칸, 또는 바닥까지 내려간 지지구조가 있는 칸입니다(8번에서 메쉬 삼각형으로 찾은 칸을 더했습니다). 수직 벽 화소(법선 z 성분 0)는 세지 않습니다. 수직 벽은 CPU 와 CUDA 가 화소로 바꾸는 방식이 달라서입니다.
   - 바닥판 칸: 가장 가까운 닿은 칸까지 거리의 제곱을 d² 라 하면, raft 는 d² ≤ ⌊바깥 경계²⌋, brim 은 0 < d² ≤ ⌊바깥 경계²⌋, skirt 는 ⌊안쪽 경계²⌋ < d² ≤ ⌊바깥 경계²⌋ 인 칸입니다.
   - 질량: Vbed = (바닥판 칸 수) × BedThickness, Mbed = Vbed × wall_thickness × 밀도 를 Mss 에 더합니다. 예전 CPU 식과 같습니다.

   raft 를 켠 Mss 가 이제 CPU 와 CUDA 에서 비트 단위까지 같습니다. 5329 방향 가운데 정육면체는 5328 방향, 4번의 큰 메쉬는 5323 방향이 같고, 나머지는 바닥판을 꺼도 지지 부피가 다른 방향입니다. 한 방향만 계산한 값도 방향 탐색 값과 같습니다. 대신 raft 를 켠 Mss 가 커졌습니다(평균: 정육면체 CPU 0.328 → 0.389 g, 큰 메쉬 CPU 0.760 → 1.161 g). 바닥판을 끈 값과 Mo 는 그대로입니다. CUDA 가 격자가 524,288 칸(약 724 × 724)보다 크면 그 뒤의 칸에서 바닥판을 찾지 않던 것도 고쳤습니다. 바닥판을 켠 값과 끈 값을 비교할 때는 BedType 만 `ebtNone` 으로 바꾸고 경계값은 그대로 두십시오. DLL 이 바깥 경계만큼 메쉬를 옮겨 놓기 때문에, 경계값을 0 으로 바꾸면 화소가 조금 달라집니다.

8. **바닥 접촉 판정.** 7번 규칙은 칸 가운데에서 찍은 화소만 보았습니다. 그래서 셸 조각이 거의 수직인 열린 가장자리로만 바닥에 닿으면, 그 가장자리가 칸 가운데 사이를 지나가 z ≤ 0 화소가 하나도 생기지 않았습니다. 이런 방향에서는 raft 를 켜도 바닥판 질량이 0 이었고, 지지구조도 필요 없으면 Mss 가 0 이 되어 최적 방향으로 뽑혔습니다. `TSE_TomoSh2.py` 기본 설정(10° 간격 1369 방향)에서는 45 조각 가운데 41 조각, 모두 7,965 방향이 이랬고, KMedoids_20 과 bone2 분할의 Mss 합이 0 으로 나왔습니다(7번 이전 규칙에서는 14,457 방향). 이 항목을 고치기 전 동작은 커밋 `40c9440` 으로 재현됩니다. 이제 메쉬 삼각형에서 바닥 접촉을 직접 찾습니다. 계산은 CPU 와 CUDA 가 같은 소스(`cfms_tomo/Tomo_Shell_vc_src/Tomo_bedContact.h`)를 씁니다.
   - 삼각형에서 z′ < 1 인 부분을 잘라 냅니다. z′ 은 화소를 찍는 좌표의 높이이고, 이 높이 띠는 화소 z ≤ 0 과 같습니다. 잘라 낸 부분을 위에서 내려다본 그림자가 조금이라도 덮는 칸은 모두 닿은 칸 후보입니다. 칸 가운데를 지나지 않아도 되고, 수직 벽도 셉니다.
   - 후보 칸에서 한 칸 안(옆과 대각선)에 7번 규칙의 닿은 칸이 있으면 그 후보는 버립니다. 바닥에 놓인 넓은 면은 칸 가운데 화소로 이미 나타납니다. 그 테두리 칸까지 더하지 않으려는 것입니다.

   raft 를 켠 Mss 는 줄어든 방향이 없고, 바닥판을 끈 값과 Mo 는 그대로입니다. `TSE_TomoSh2.py` 조각에서 Mss 가 0 인 방향은 CPU·CUDA 모두 없어졌습니다. 고른 방향의 Mss 합은 KMedoids_20 0 → 0.2262 g, bone1 0.0450 → 0.1164 g, bone2 0 → 0.0879 g, bone3 0.0473 → 0.1242 g, bone4 0.0535 → 0.1170 g 이고, 분할하지 않은 메쉬(0.8231 g)는 그대로입니다. 바로 선 정육면체는 그대로이고, 모서리나 꼭짓점으로 서는 방향이 바뀝니다(5° 간격 5329 방향 가운데 1088 방향, 평균 +0.012 g). 4번의 큰 메쉬는 602 방향(평균 +0.011 g)이 바뀝니다. CPU 와 CUDA 는 바닥판을 끈 값이 같은 방향에서 거의 다 같습니다. 다른 곳은 정육면체 2 방향(바닥판 칸 25 대 18)과 `TSE_TomoSh2.py` 조각 6 방향(1~7 칸)입니다. 시간은 큰 메쉬 CUDA 18.05 → 18.43 s, CPU 8.24 → 8.62 s 입니다.

   CPU 와 CUDA 가 다른 여덟 방향의 원인: 두 곳 모두 칸 경계에 꼭 걸린 값을 두 경로가 다르게 반올림해서 생깁니다. 어느 한쪽 계산이 틀린 것은 아닙니다. 정육면체 2 방향은 꼭짓점 하나로 바닥에 서는 자세이고, 8번이 새로 만든 차이입니다. 잘라 낸 부분의 x 끝은 정확히 계산하면 22.999999 로, 칸 경계 23 보다 0.000001 작습니다. 이 차이는 float 자료형이 23 근처에서 나타낼 수 있는 가장 작은 간격(약 0.000002)보다 작습니다. 그래서 CPU 는 이 값을 23 으로 반올림해 옆 칸을 닿은 칸으로 셌고, CUDA 는 세지 않았습니다. 판정은 같은 소스로 하지만 꼭짓점 좌표를 만드는 순서가 다릅니다. CPU 는 중심 빼기·회전·평행이동을 차례로 하고, CUDA 는 이 셋을 미리 합친 행렬을 곱합니다. 조각 6 방향은 8번 전부터 있던 차이입니다(7번까지 고친 커밋 `40c9440` 의 DLL 에서도 같은 방향이 다릅니다). 방향마다 한 칸에서만 z ≤ 0 화소가 한쪽 경로에만 생겼습니다. 3 방향은 높이가 z′ = 1 경계에 걸려 화소 z 가 한쪽은 0, 다른 쪽은 1 이 되었습니다. 나머지 3 방향은 칸 가운데가 열린 가장자리 삼각형의 변 위에 놓여, 한쪽만 그 삼각형 안으로 판정했습니다. 이 화소는 지지 부피를 바꾸지 않고 닿은 칸만 바꿉니다. 그래서 바닥판을 끈 값은 같습니다. 여덟 방향 모두 CPU 와 CUDA 가 고르는 최적 방향은 같습니다. 정육면체의 두 방향은 CUDA 값이 전체 최솟값과 같지만, 값이 같으면 번호가 작은 방향을 고르므로 고르는 방향은 같습니다. 두 경로의 좌표 계산을 비트 단위로 맞추지 않는 한 이런 차이는 남으므로, 고치지 않고 두었습니다.

점검용 환경변수: `TOMO_CUDA_REPAIR_ALL=1` 은 잘라 낼 슬롯을 모두 다시 만들고, `TOMO_CUDA_REPAIR_RESCAN=1` 은 기록 대신 모든 삼각형을 다시 훑어 만듭니다. 둘 다 기본값과 같은 결과를 내야 합니다. `TOMO_DEBUG_DROPLOG=1` 은 방향마다 넘친 슬롯 수와 버린 화소 수를 찍습니다.

**DLL 을 직접 부르는 파이썬 래퍼를 쓸 때.** 위 1번은 `cfms_tomo` 안의 코드만 고친 것입니다. DLL 을 따로 부르는 래퍼는 아래 두 가지를 직접 지켜야 합니다.

- DLL 에 넘기는 배열은 모두 `np.ascontiguousarray(..., dtype=...)` 로 만듭니다. `np.asarray(..., dtype=...)` 와 `.astype` 은 배열이 메모리에 놓인 순서를 그대로 둡니다. trimesh 의 `vertex_normals` 는 scipy 1.11.4 에서 계산하거나, 법선을 한 번 계산해 둔 메쉬를 복사하지 않고 그 자리에서 회전·이동하면 열 우선으로 나옵니다.
- 꼭짓점 법선은 메쉬 형상에서 계산해 넘깁니다. trimesh 가 `vertex_normals` 를 계산할 때 쓰는 함수를 그대로 부르면 됩니다: `trimesh.geometry.weighted_vertex_normals(vertex_count=len(T.vertices), faces=T.faces, face_normals=T.face_normals, face_angles=T.face_angles)`. trimesh 4.4.0 은 OBJ 파일에 저장된 법선(`vn`)을 길이와 방향 그대로 `vertex_normals` 로 씁니다. DLL 은 법선 길이를 1 로 맞추지 않습니다. 저장 법선의 길이가 1.6~6.3 인 OBJ 하나는 30° 간격 169 방향의 Mss 평균이 형상 법선으로 계산할 때의 약 5 배였습니다(2026-12-18 판 DLL, 솔리드 모드). 길이가 1 이어도 방향이 형상과 최대 149° 다른 OBJ 는 Mss 가 최대 0.77 g 달랐고 최적 방향도 바뀌었습니다. trimesh 4.12.2 는 저장 법선을 버리고 다시 계산하므로 이 문제가 없습니다. `cfms_tomo` 는 메쉬를 `deepcopy` 하거나 꼭짓점을 다시 넣은 뒤 법선을 읽으므로 이미 형상 법선을 씁니다.

### 2026-12-29 CPU 탐색 속도 — 「Xmas-hoist」 버전 (`cfms_tomo`)

「Xmas」 버전과 계산 결과가 같고, 작은 메쉬의 CPU 방향 탐색이 빨라진 판입니다. 이 리포에서는 git 태그 `Xmas-hoist` 가 이 판이고, DLL 의 sha256 은 `0421f519…` 입니다. 태그 `Xmas` 는 그대로 커밋 `bd6a39e` 를 가리킵니다. 파이썬 코드는 바뀌지 않았습니다.

CPU 모드는 디버그용 환경변수 네 개(`TOMO_DEBUG_SLOT_INPUT`, `TOMO_DEBUG_PAIR_OUTPUT`, `TOMO_DEBUG_TRI_HIT_CALL`, `TOMO_CPU_FLAT_TRI`)를 방향마다 읽었습니다. C 런타임은 환경변수를 읽는 동안 잠금을 겁니다. 그래서 한 방향의 계산이 짧은 작은 메쉬에서는 스레드들이 이 잠금을 기다렸고, 8 스레드를 넘으면 거의 빨라지지 않았습니다. 이제 DLL 함수를 한 번 부를 때 한 번만 읽습니다. 방향마다 되풀이하던 조회를 반복문 밖으로 끌어올렸다(hoist)는 뜻에서 붙인 이름입니다. 고친 곳은 `cfms_tomo/Tomo_Shell_vc_src/cpu_src/STomoSh_INT3.cpp` 와 `Tomo_Shell2026.cpp` 이고, `★ NEW (this work)` 주석을 달았습니다.

- **시간.** 정육면체(12 면)를 1° 간격 130,321 방향으로 탐색하는 시간은 16 스레드에서 1.14 → 0.58 s, 32 스레드에서 1.40 → 0.46 s 입니다(16코어 32스레드 데스크톱 CPU, 세 번 중 최솟값). 약 7만 면, 약 51만 면(위 4번의 큰 메쉬), 약 105만 면 메쉬는 4 % 안에서 같습니다.
- **결과.** Mss·Mo·Vtc 가 「Xmas」 버전 DLL 과 비트 단위까지 같습니다. CPU 모드는 위 네 메쉬를 16·32 스레드로, CUDA 모드는 정육면체와 약 7만 면 메쉬로 확인했습니다. `TSE_TomoSh1.py` 의 출력도 시간을 찍는 줄만 빼고 같습니다.
- **환경변수.** `TOMO_CPU_ENV_LEGACY=1` 을 설정하면 예전처럼 방향마다 읽습니다(전후 비교용). 위 네 디버그 환경변수는 DLL 함수를 부를 때 한 번 읽으므로, 계산 도중에 바꾸어도 그 호출에는 반영되지 않습니다.
- **넣지 않은 것.** 한 방향의 계산을 여러 스레드가 나눠 맡는 방식도 시험했습니다. 결과는 같았지만 방향별 병렬화보다 1.8~3.9 배 느려서(메쉬마다 가장 빠른 스레드 수끼리 비교) 넣지 않았습니다.

> 주의: 2026-07-03 이전 DLL로 계산한 지지구조 부피 값은 int16 래핑으로 오염되어 있었습니다. 논문 수치를 재현하려면 현재 DLL로 다시 계산하세요.
>
> 주의(2026-09-11): `tools/mh_avatar.py` 의 이전 판은 MakeHuman 좌표축을 자리바꿈(반사)해 법선이 모두 안쪽을 향했습니다. 그 판으로 얻은 합성 인체 분할 통계는 무효이며, 현재 판은 회전으로 축을 맞춥니다. 새 로더·어댑터를 쓸 때는 `tmesh.volume > 0` 을 먼저 확인하세요.

---

## 4. 그림 재생성과 환경변수

`pics/` 의 네 그림은 프로젝트 루트에서 다음으로 다시 만들 수 있습니다(`.venv\Scripts\python.exe` 사용).

```powershell
.\pics\regen_pics.ps1          # 네 장 모두
.\pics\regen_pics.ps1 sh2      # sh1 | sh2 | sh3 | solid1 중 하나
```

| 환경변수 | 뜻 |
|---|---|
| `TOMO_NO_SHOW=1` | 창을 띄우지 않음(headless) |
| `TOMO_MESH_FILE` | `TSE_TomoSh1.py` 입력 메쉬 교체 |
| `TOMO_PLOT3D_SAVE`, `TOMO_PLOT3D_DPI` | `TSE_TomoSh1.py` 3D 그래프를 PNG로 저장 |
| `TOMO_SCREENSHOT`, `TOMO_SCREENSHOT_W/H`, `TOMO_CAMERA_*`, `TOMO_GROUND_PLANE`, `TOMO_SSAA` | polyscope 화면 캡처와 카메라(값 설명: `pics/camera_settings.md`) |
| `TOMO_USE_CUDA`, `TOMO_THETA_YP`, `TOMO_SHELL_MESH`, `TOMO_SHELL_THICKNESS`, `TOMO_BED_TYPE` | `TSE_TomoSh2.py` 슬라이싱 옵션(CUDA 사용, 탐색 각도 간격, 쉘 모드·두께, 바닥구조) |
| `TSE_SH3_USE_ROBUST` | `TSE_TomoSh3.py` 강건 파이프라인 / baseline 전환 |
| `TOMO_HULL_SEED_FIX` | glTF 로더의 배율 결함 수정 켜기/끄기(기본 `1`; `0` 이면 2025 발표본과 같은 옛 배율) |
| `TOMO_CPU_THREADS` | CPU 모드 스레드 수(기본: 논리 코어 수) |
| `TOMO_CUDA_STREAMS` | CUDA 스트림 수(기본: min(SM 수, 8); 기본값보다 줄이기만 가능). 스트림 하나에 GPU 메모리 약 0.64 GB |
| `TOMO_CPU_SCHED_LEGACY=1` | CPU 모드를 2026-12-18 이전의 스레드 처리(방향마다 스레드 생성)로 실행 — 전후 비교용 |
| `TOMO_CUDA_THETA_C_LEGACY=1` | CUDA 모드의 임계각 비교를 2026-12-19 이전 방식(정수로 자른 기준값)으로 실행 — 전후 비교용 |
| `TOMO_CPU_ENV_LEGACY=1` | CPU 모드가 디버그 환경변수를 2026-12-29 이전처럼 방향마다 읽음 — 전후 비교용(§3 「2026-12-29 CPU 탐색 속도」) |
| `TOMO_CUDA_REPAIR_ALL=1`, `TOMO_CUDA_REPAIR_RESCAN=1`, `TOMO_DEBUG_DROPLOG=1` | CUDA 슬롯 넘침 복구 점검용(§3 「2026-12-19 오류 수정」 4번). 앞의 둘은 기본값과 같은 결과를 내야 하고, 마지막은 방향마다 넘친 슬롯 수와 버린 화소 수를 찍음 |

---

## 5. 폴더 구조

```
TSE_TomoSh1.py / .pdf        # 쉘·solid 메쉬 최적 배향, 필라멘트 소모량 (논문 1)
TSE_TomoSh2.py / .pdf        # 뼈대·군집 분석 기반 마네킨 최적 프린팅 (논문 2)
TSE_TomoSh3.py / .pdf        # 뼈대 기반 사용자 정의 인체 계측 (논문 3)
cfms_tomo/                   # 지지구조 단층촬영 엔진: Python 래퍼 + Tomo_Shell2026.dll
  Tomo_Shell_vc_src/         #   C++/CUDA 소스 (Visual Studio 솔루션, cpu_src, cuda_src)
  shell_test/                #   쉘 모드 테스트·검증 스크립트
cfms_meshcut/                # 메쉬 분할 (k-means, k-medoids, 뼈대 거리 등)
cfms_bodym/                  # 인체 계측 (BodyMeasure, BodyMeasureRobust)
highfestiva_gltfLoader/      # glTF(뼈대 포함) 로더
tools/                       # 보조 스크립트: MakeHuman 어댑터·내보내기, 배율 결함 점검, 원고 빌드
MeshData/                    # 예제 메쉬: 구·반구·마네킨·바디스(.ply), SizeKorea 아바타(.gltf), Bunny_69k.stl
pics/                        # README 그림과 재생성 스크립트
requirements(python3.10).txt # pip 설치 목록 (권장)
requirements.txt, conda.yaml, pyproject.toml, uv.lock   # 대안 환경 정의
BUGREPORT_*.md, TODO_*.md, PERF_*.md                    # DLL 수정 이력(정확성·성능)
```

---

## 6. 참고문헌

지지구조 단층촬영(TomoNV)과 마네킨 3D 프린팅 관련 선행 연구:

1. Jin Young Jung, Seonkoo Chee and In Hwan Sul, "Automatic Segmentation and 3D Printing of A-shaped Manikins using a Bounding Box and Body-feature Points", *Fashion and Textiles*, 8(13), pp.1-21, (2021) <a href="https://dx.doi.org/10.1186/s40691-021-00255-8" target="_blank" rel="noopener">doi:10.1186/s40691-021-00255-8</a>
2. Jin Young Jung, Seonkoo Chee, and In Hwan Sul, "Support structure tomography using per-pixel signed shadow casting in human manikin 3D printing", *Fashion and Textiles*, (2022) <a href="https://dx.doi.org/10.1186/s40691-022-00290-z" target="_blank" rel="noopener">doi:10.1186/s40691-022-00290-z</a>
3. Jin Young Jung, Seonkoo Chee, and In Hwan Sul, "Prediction of optimal 3D printing orientation using vertically sparse voxelization and modified support structure tomography", *International Journal of Clothing Science and Technology*, 35(5), pp.799-832, (2023) <a href="https://dx.doi.org/10.1108/IJCST-04-2023-0041" target="_blank" rel="noopener">doi:10.1108/IJCST-04-2023-0041</a>
4. Jae Ryoung Kim and In Hwan Sul, "Fast Prediction of 3D Printing Optimal Orientation Using General-Purpose Graphic Card Unit Calculation", *3D Printing and Additive Manufacturing*, 13(1), pp.50-62, (2026) <a href="https://dx.doi.org/10.1089/3dp.2024.0165" target="_blank" rel="noopener">doi:10.1089/3dp.2024.0165</a>

이 리포지토리의 코드를 사용하실 때는 위 §2의 해당 논문(TSE.2025.62.319 / .337 / .346)을 인용해 주세요.

---

## 7. 관련 리포지토리와 라이선스

- `cfms-lab/Tomo_Shell2025` — 이 코드의 원본(2025 발표 당시 버전)
- `cfms-lab/tomoNV` — solid 메쉬용 지지구조 단층촬영(초기 버전)
- 라이선스: **GPL-3.0** (루트 `LICENSE`). C++/CUDA 엔진 소스(`cfms_tomo/Tomo_Shell_vc_src/LICENSE`)도 동일합니다.

문의: 설인환, 국립금오공과대학교 소재디자인공학과
