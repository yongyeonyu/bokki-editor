# temp: 대표 메모 (2026-11-16, 빌드 85 뒤) — 아직 손대지 않음

## 1. 타임라인 하단에 프레임 눈금
- 화면(빌드 85, 18:21): 크게 확대하면 눈금자에 `0:04.7`, `0:04.8`만 보이고 그 사이가 비어 있음. 프레임 단위 눈금이 필요.
- 위치: 눈금자 아래쪽(클립 줄 바로 위), 프레임마다 짧은 선.
- 코드: `App/Sources/Editor/TimelineView.swift` `ruler(_:)` (180행 부근).

## 2. FINALiER의 프레임 양자화를 가져와 적용
FINALiER 코드 위치: `~/Documents/taption studio/ios`
- `Taption/Core/Engine/Frame/FrameTimeQuantizer.swift`. 실제 계산은 `Packages/TaptionCoreEngine/.../Frame/FrameTimeQuantizer.swift`에 있음.
  - 시간을 프레임 번호(정수)로 바꿔 다루고, CMTime은 경계에서만 변환.
  - `frame(...)`, `time(for:fps:)`, `snappedTime(_:fps:mode:)`, `frameAlignedDuration`, `frameDuration(fps:)`
  - fps 정규화 `normalizeFPS`, 반올림 방식 `FrameRoundingMode` (nearest 등)
- `Taption/Core/Engine/Presentation/TimelineRulerTickPolicy.swift`: 눈금 간격 규칙
  - 프레임 눈금 `frameTickFrames`
    - 화면상 최소 8pt 간격, 보이는 길이에 따라 1.2·1.45·1.8배로 넓힘
    - 최대 8,000개, 넘치면 N프레임마다 하나
  - 초 눈금: 최소 32pt 간격
  - 초 라벨: 최소 170pt 간격. 단계는 `niceSecondStep`(1, 2, 3, 4, 5, 6, 8, 10, 12, 15, 20, 30, 45, 60 … 3600초)
  - 라벨은 정수 초에만 붙음. 지금 BOKKI처럼 `0:04.7`식 소수 초 라벨이 아님.
- 참고 테스트: `TaptionTests/UX/TimelineRulerRenderDataCacheTests.swift`, `TaptionCoreEngineTests/FrameTimeQuantizerTests.swift`
- BOKKI 쪽 적용 후보:
  - 눈금 위치와 라벨을 클립의 실제 fps 프레임 경계에 맞추기
  - 재생헤드·스크럽·핸들 이동을 프레임 단위로 스냅. 지금 핸들 trim은 `snapToGrid`(EditProject.trim의 snap)로 프레임에 맞추지만, 재생헤드는 600 timescale 연속값.
  - 클립마다 fps가 다를 때(30/60/24) 어느 fps로 눈금을 그릴지 정해야 함. 대표에게 물을 것.

## 3. 프로젝트 저장 기능 + 첫 화면에 "프로젝트 불러오기"
- 지금 상태:
  - 편집기는 자동 저장만 함(`EditorModel.autosaveNow`: 앱이 백그라운드로 갈 때·편집기를 닫을 때·편집 후 잠시 뒤).
  - 첫 화면 위쪽 막대에 폴더 아이콘(`openProjects`)으로 프로젝트 목록이 열림(`ProjectsTab.swift`). `.finalier` 패키지 가져오기도 있음.
- 할 일 후보 (대표에게 확인):
  - 편집기에 명시적인 "저장"(이름 지정 / 다른 이름으로)
  - 첫 화면 본문에 "프로젝트 불러오기" 버튼 또는 최근 프로젝트 줄 (아이콘만으로는 잘 안 보임)
  - 파일로 내보내고 다시 불러오기(파일 앱)도 포함할지
