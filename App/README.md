# BOKKI iOS 앱

## 104 이후 개발본의 편집 화면

- `EditorView.editingDeck`은 창 높이와 기기별 도구 치수로 하단 공간을 정한다. `trackViewport`는 한 화면에 들어가는 기본 구성과 세로 스크롤이 필요한 다층·큰 글씨 구성을 구분한다. iPad 세로 속성창도 같은 하단 공간을 쓴다.
- `TimelineView.totalHeight()`는 전환·속도 행의 자리를 유지한다. 컷 모드 밖에서도 추가 버튼 너비는 남기고 터치와 접근성 노출을 끈다.
- `EditorModel.keepsFullPreview` 조건을 통과한 삭제 표시 변경에만 원본 경계와 재생 인덱스를 재사용한다. 전환이나 배치가 달라졌을 때는 다시 계산한다.
- [측정 방법과 iPad 검증 범위](../docs/qa/2027-01-01/ipad/README.md) · [미검증 항목](../test.md)

## 2027-01-01 · Blood 계측

파형 최대 진폭 계산은 기본 Swift로 동작한다. 격리 QA 빌드에서만 [Blood 연결 절차](../tools/editor-regression/blood/README.md)에 따라 정적 라이브러리를 선택할 수 있다.

## 다섯 모드 편집

왼쪽 하단의 반달 다이얼을 위로 밀면 다음 모드, 아래로 밀면 이전 모드로 순환한다. 가운데를 누르면 전체 목록이 열린다. 재생 중 다이얼로 모드를 바꿔도 영상은 계속 재생된다. 하단의 편집 도구를 실행할 때 일시정지한다.

- **컷**에서 영상을 불러와 자르고, 지운 장면을 검토·복원하고 저장한다. 원본 썸네일이나 컷을 선택하면 화면 조정과 복제 등을 볼 수 있다. 안전영역은 저장되지 않는다.
- 사진첩에서 묶기를 끄고 **오늘 촬영한 영상**을 고르면 추가할 수 있는 영상을 촬영 순서대로 선택한다. 기존 선택을 유지하며 마지막에 사용자가 직접 추가한다. iOS 음성 명령용 이름으로 ‘오늘 영상’, ‘오늘 찍은 영상’, ‘오늘 영상 선택’을 제공한다.
- **자막·비율**에서 세로·가로 비율과 자막의 위치·스타일을 바꾼다. 대사로 자막을 넣거나, 기존 자막을 전체 문맥으로 번역해 둘째 줄에 추가할 수 있다. BYOA 작업에는 별도 승인과 응답 검토가 필요하다.
- **꾸밈**에서 제목과 스티커, 오버레이를 추가한다. 제목은 삽입할 때 그림으로 만들어져 이후 위치와 크기를 바꿀 수 있다.
- **소리**에서 원본 소리·음악·효과음·녹음을 다룬다. 영상의 소리를 외부로 보내는 기존 ElevenLabs 기능과 기기 내 대사 인식은 별도의 메뉴다.
- **색감**에서 필터와 색 보정, 색 맞춤을 적용한다.
- 다른 모드의 항목은 확인만 한다. 실행 취소는 마지막 작업을 수행한 모드에서 한다.

앨범의 원본을 그대로 두고 컷을 편집해 새 영상으로 저장합니다. 형식과 컷 경계가 맞으면 무인코딩 복사를 사용합니다.

### 타임라인과 화면 조정 · 2026-12-28 개발본

- 재생 위치와 눈금은 같은 재생 인덱스로 지운 시간을 뺀다. 영상 순서와 남은 원본 ID는 편집마다 한 번 계산하고, 탐색 중에는 가장 가까운 경계와 다음 재생 가능 구간을 이진 탐색한다. 일반 컷의 삭제 상태만 바뀐 경우 원본 위치를 재사용한다. 복원 시 재생용 시간, 표시 구간과 남은 영상 목록은 다시 계산한다.

- `StripGeometry`는 일반 타임라인의 시작점과 원본별 구간을 캐시한다. 현재 보이는 컷과 양쪽 여백만 그리며, 전환이나 수동 배치가 있으면 겹침을 고려해 전체 목록을 검사한다.
- 썸네일과 파형 생성은 편집기당 두 작업까지 실행한다. 썸네일은 기본 512장, 메모리 경고 후 128장을 목표로 간격을 늘린다. 원본마다 최소 한 칸을 유지하고 사진은 원본을 재사용하므로 절대 상한은 아니다. 저장 영상과 되돌리기 기록은 변경하지 않는다.
- 구도는 이 컷만 변경하는 것이 기본이다. 같은 원본이나 전체 컷을 선택하면 지운 장면을 포함한 대상 수를 보여준다. 좁은 창과 접근성 글자 크기에서는 메뉴로 바뀐다. iPhone은 전체 화면 미리보기와 화면 조정 창에서 가로 전환을 지원한다. 가로로 넓은 조정 창은 미리보기와 도구를 좌우로 나눈다. 복원 화면은 큰 글씨에서 비교 버튼을 세로로 배치한다. 기준 영상에 따라 저장 설정에 119.88·120·240fps가 표시된다.

### 장면 편집과 복원 · 2026-12-26 개발본

- 기본 줄의 **도구** 또는 상단 더 보기 → **편집 도구**에서 현재 장면, 추가, 자막·꾸미기, 소리, 복원을 분류 버튼으로 고르거나 검색합니다. 선택한 레이어가 있으면 그 레이어의 도구가 맨 위입니다. `EditorToolDirectory`는 가로 도구 줄과 같은 `EditorToolbox` 작업을 사용합니다. 도구 창을 닫은 뒤 다음 창이나 파일 선택기를 엽니다.
- 일반 컷 안으로 흰 선을 옮긴 뒤 **왼쪽 지우기** 또는 **오른쪽 지우기**를 누르면 그 컷만 나누고 한쪽을 지운 장면으로 남깁니다. 다른 컷까지 지우지 않습니다. 음소거는 설정한 음량을 유지한 채 현재 컷에 적용합니다.
- 빗금 친 장면을 선택하고 **보고 복원**을 누르면 원본 확인 화면으로 바로 이동합니다. 상단 **지운 장면**에서 파일 이름이나 원본 시작·끝 시각으로 찾을 수도 있습니다. **선택** 모드에서는 검색어를 바꾸면 체크를 해제합니다. 체크한 장면은 전체 길이로 한꺼번에 복원하며 한 번에 되돌립니다.
- 원본 재생은 저장 결과의 효과·속도·합성 미리보기와 다릅니다. 일반 컷은 범위 버튼이나 시작·끝 슬라이더, 프레임 버튼으로 필요한 부분을 고릅니다. **선택한 구간 복원** 후 제외한 쪽은 목록에 남습니다. 타임랩스·속도 곡선·프레임 경계가 없는 컷은 전체만 복원합니다. 원본 파일 자체를 지웠다면 이 화면으로 되살릴 수 없습니다.

### 편집 도우미와 BYOA

공용 BYOA Swift SDK는 `bokki-byoa-swift`의 `1.0.0` 커밋(`7e39d4d`)으로 고정한다. 앱 프로젝트를 다시 만들 때 `generate_xcodeproj.py`가 EditorAgent 제품을 연결한다. 설정 → 편집 도우미에서 사용법과 연결 가능 여부를 확인한다.

지운 장면 → 장면 선택 → 범위 입력에서 ‘앞 2초’, ‘마지막 3초만 복원’, ‘가운데 절반’ 또는 영어 표현을 입력한다. 정해진 문법만 기기에서 해석한다. 초 단위는 1~99의 정수이며 현재 장면보다 짧아야 한다. 원본 프레임 경계 안쪽으로 맞춘다. 미리보기는 원본을 재생하며 복원되는 레이어는 개수로 표시한다. 취소하면 기존 범위로 돌아간다. 승인 시 EditorModel.perform으로 한 번만 반영한다. 타임랩스·속도 그룹은 기존 전체 복원만 지원한다.

`editorAgentSession`은 기본값이 nil이다. BOKKI Editor는 일반 고객이 별도 BOKKI BYOA 관리 앱에서 자신의 AI 서비스를 연결하는 공개 제품이다. 내부 Talk 계정은 사용하지 않는다. 고객이 관리 앱을 설치해 Editor 연결을 승인하고 Editor 기기 인증·제품 발급자가 준비되면 외부 후보 전송을 켤 수 있다. 복원 적용은 Editor에서 매번 직접 승인한다. 현재 App Attest 서명과 Editor 운영 발급자가 미완료라 외부 연결은 비활성이다. EditorAgentConnection은 SDK의 BYOAHub와 HubKeychain을 사용하며 후보에는 불투명한 식별자와 도구 이름만 담는다. 연결 전용 허브의 공개 상태 확인은 고객 인증이나 모델 사용을 의미하지 않는다.

### BOKKI Creator 프로젝트

Creator를 열 때는 프로젝트에 명시된 ID만 최대 500개씩 조회합니다. 사진 포함을 끄면 사진 ID도 조회하지 않습니다. 앱 시작, 사진 접근 권한 허용, 변경 알림만으로는 영상 목록을 요청하지 않습니다. 일반 앨범 화면이 목록을 요청할 때 읽고 다음 변경까지 재사용합니다.

**프로젝트 → BOKKI Creator → 폴더 연결**에서 파일 앱의 ‘나의 iPhone 또는 iPad → BOKKI CAM → BOKKI Creator’를 한 번 선택합니다. 그 부모를 고른 경우에는 이름이 정확히 일치하는 하위 폴더 하나만 읽습니다. CAM이 파일을 관리합니다. Editor는 사용자가 연결을 해제해도 이미 만든 편집을 유지합니다. 앱을 다시 열 때 새 촬영 목록을 읽고, 사용자가 열어 둔 프로젝트나 수정한 편집은 덮어쓰지 않습니다. 삭제한 편집은 폴더를 다시 읽어도 되살리지 않습니다.

폴더 연결 없이 **프로젝트 파일 하나 열기**로 CAM에서 받은 원래 이름의 `<UUID>.bokkicreator`를 열 수도 있습니다. 원본은 같은 기기의 사진 앱에서 찾아야 합니다. 사진 접근이 제한된 경우 해당 원본을 허용하고 다시 불러오세요. **사진 포함**을 끄면 영상만 가져옵니다. 이미 연 편집에서는 **더 보기 → Creator 사진 제외**로 촬영 사진 오버레이만 빼고 되돌릴 수 있습니다. 다른 스티커와 사진은 유지합니다.

불러오는 중에는 **불러오기 중지**로 멈출 수 있습니다. 중지 전에 저장한 편집은 남습니다. 원본이 누락된 경우 **설정에서 사진 접근 확인**으로 필요한 촬영본만 허용한 뒤 **다시 불러오기**를 누릅니다. 편집 화면에서 로딩에 실패하면 **다시 시도**를 선택합니다. 불러오기가 끝나기 전에 닫거나 설정에 다녀와도 저장된 편집과 되돌리기·다시 실행 이력을 유지합니다.

기본 동작은 촬영 시각순 영상과 1초 사진 오버레이입니다. 사진만 있으면 한 장이 3초인 장면으로 배치합니다. CAM에서 연 링크는 해당 프로젝트의 열기 버튼을 보여 줍니다. 연결한 프로젝트를 길게 누르면 설치된 Filter·Encoder에 원래 촬영 프로젝트의 ID만 보낼 수 있습니다. Editor의 컷 편집은 공유 폴더에 쓰지 않습니다.

### 편집 시작과 파일 받기

2.0 개발본의 첫 편집은 사진 권한 없이도 시작할 수 있습니다. SampleVideos는 번들에 있는 6개 파일을 `bokki-sample:v1:1`부터 `bokki-sample:v1:6`까지의 ID로 엽니다. 이전 프로젝트의 사진 앱 ID는 유지합니다. ClipRef.editorFile은 샘플과 앱에서 만든 사진·지도 장면의 파일을 찾습니다. 프로젝트를 다시 열거나 썸네일을 만들고 FINALiER 패키지에 미디어를 복사할 때도 이 경로를 사용합니다. 같은 ID의 샘플 파일을 교체하면 저장한 편집의 내용이 달라지므로 이전 버전 파일은 유지합니다.

2.0의 외부 MOV·MP4는 `Info-extra.plist`에 대체 뷰어로 등록합니다. `RootView`에서 파일 접근을 유지하고, `EditorView`가 준비되면 파일마다 사진 저장 여부를 묻습니다. 사용자가 수락한 경우에만 `ExternalVideoImport`가 사본을 읽고 사진 보관함에 넣습니다. 직접 전달 시에는 자동 변환을 하지 않습니다. 저장 요청을 보내기 전에 취소하면 사진 앱에 사본을 만들지 않습니다. 저장이 끝난 뒤 타임라인 추가를 취소하거나 추가에 실패하면 사진 앱에 사본이 있다는 사실을 안내합니다. 기존 파일 선택기의 변환 경로는 유지합니다. 디버그 인자 `-ui-test -incoming-sample`은 번들 1번 파일을 두 번 전달해 중복 처리를 확인합니다.

편집기 상단 크기 → 화면 비율·크기에서 원본별로 구도를 바꿉니다. `CanvasStartSheet`는 적용할 때까지 선택을 임시 보관합니다. 개별 맞춤·채우기는 원본의 모든 조각에 함께 반영되고 한 번에 되돌릴 수 있습니다. 비율·해상도는 프로젝트 설정이고 코덱과 파일 형식은 기존 저장 정책을 따릅니다. 저장 창에서 잘리는 원본이 있으면 같은 시트를 다시 열 수 있습니다.

`EditorModel.refreshOutput`에서 엔진이 정한 기준 영상을 확인하고, 편집 후 컷 목록이 달라지면 이전 조회 결과를 버립니다. 기본 화면, 전체 화면, 스티커와 크롭 핸들이 같은 표시 크기를 참조합니다. `EditorPlayer`는 단순 컷에서 플레이어 레이어에 원본별 변환을 적용합니다. 전환·수동 화면 보정·동영상 오버레이·명시적 배치가 있으면 기존 AVVideoComposition을 사용합니다.

보관함으로 저장한 혼합 MOV를 다른 재생기에서 건너뛸 때 문제가 있다면 ‘공유용 MP4로 통일하기’를 선택합니다. 표시 크기가 다른 바탕 장면이 있고 남긴 원본 모두에서 형식을 읽었으며 공용 엔진이 10비트 영상으로 판단한 장면이 없을 때 표시합니다. 무인코딩 전용 모드에서는 비활성화됩니다. 원본별 구도는 유지하며 H.264로 전체를 다시 인코딩합니다. 파일 형식 MP4는 다른 파일 형식 선택과 마찬가지로 다음 편집에도 유지됩니다.

편집 화면은 자동 저장과 닫기 때 `ProjectStore`에 컷 이력을 함께 넘깁니다. 프로젝트 JSON 옆에 같은 이름의 `.undo` 파일을 저장합니다. 프로젝트를 지우면 이력도 지우고, 이름을 바꿀 때는 유지합니다. 사본과 FINALiER 패키지, 사용자가 요청한 로그 공유에는 이력을 포함하지 않습니다. 저장 규칙은 `docs/ENGINE.md`를 참고하세요.

DEBUG에서 `-ui-test -camera-fixture`로 예시 영상 6개를 열면 `EditorModel+Debug`가 촬영 정보를 모의로 제공합니다. 1·5번은 편집 가능한 Rome 원본, 2번은 CAM 처리본, 3번은 Filter QR 처리본, 4번은 표시 충돌, 6번은 미지원 룩입니다. 번들 파일과 사진 보관함은 수정하지 않습니다. 실제 MOV 쓰기와 검증은 `CameraHandoffTests`에서 확인합니다.

`GuideUITests/testSampleMapThroughReopenAndExport`는 `TEST_RUNNER_BOKKI_LIVE_MAP=1`을 명시한 실행에서만 OpenStreetMap에 제주시 예시 지도 타일을 요청합니다.

‘음성·AI’에서 ‘자동 자막’을 열고 ‘기기에서 소리 준비하기’를 누르면 키 없이 전송할 파일을 재생할 수 있습니다. 기본은 주 영상 소리입니다. ‘추가한 소리도 포함’을 켜면 음악, 효과음, 녹음과 겹친 영상의 소리를 더해 다시 준비합니다. 자막은 Speech to Text 권한만으로 요청할 수 있습니다. 내레이션은 Voices 읽기와 Text to Speech 권한이 필요합니다. 키 저장은 별도 선택입니다.

DEBUG의 '-ui-test'는 키체인 읽기와 쓰기를 생략하고 ElevenLabs 네트워크를 차단합니다. 여기에 '-speech-fixture'도 주면 샘플 단어 응답, 목소리 한 개와 번들 효과음으로 확인창 이후의 편집 동작을 시험합니다. 실제 음성 인식과 합성 품질은 이 방법으로 확인할 수 없습니다.

## 빌드·실행 (시뮬레이터)
```bash
cd "/Users/u_mo_c/Documents/BOKKI Editor"
X=/Volumes/외장형HDD/dev-scratch/BOKKI-Editor          # 빌드 폴더는 외장 드라이브에(맥 디스크가 거의 참)
SIM=0C68E331-E75D-4B85-9A25-0203AB96AB04             # BOKKI-Editor-rows, 이 프로젝트의 시뮬레이터
xcodebuild build -project App/BOKKI.xcodeproj -scheme BOKKI -destination id=$SIM -derivedDataPath $X/dd
xcrun simctl install $SIM $X/dd/Build/Products/Debug-iphonesimulator/BOKKI.app
xcrun simctl privacy $SIM grant photos com.bokki.editor
xcrun simctl addmedia $SIM Tests/Fixtures/clips/A1.mov   # -open 테스트용. 번들 연습에는 필요 없음
```

- `-derivedDataPath`는 꼭 줍니다. 기본 위치(`~/Library/Developer/Xcode/DerivedData`)는 샌드박스에 막혀 `Unable to write to info file`로 죽고, 맥 디스크도 거의 찼습니다.
- `App/generate_xcodeproj.py`는 빌드 번호를 바꿀 때(`tools/testflight.sh`가 함)나 프로젝트 설정을 바꿀 때만 다시 돌립니다. `Sources/`·`UITests/`는 `PBXFileSystemSynchronizedRootGroup`이라 **파일을 추가해도 프로젝트를 다시 만들 필요가 없습니다**.
- 엔진(`BOKKICore`)은 저장소 루트 패키지를 로컬 패키지(`..`)로 참조합니다. `../finalier-kit`, `../bokki-encoder-kit`이 옆에 있어야 합니다.

> 셸 종료 코드로 성공을 판단하지 마세요. `** BUILD SUCCEEDED **` / `** TEST SUCCEEDED **` 줄만 믿을 수 있습니다.

## 구조
| 폴더 | 내용 |
|---|---|
| `Sources/Design` | 디자인 토큰(`BOKKIDesign.swift`)과 공용 컴포넌트(`BOKKIComponents.swift`). **화면은 스타일을 직접 쓰지 않고 여기서 가져다 씁니다.** |
| `Sources/Photos` | 앨범 접근(`PhotoLibrary`), 편집 데이터 JSON 저장(`ProjectStore`), Files에서 가져오기(`FinalierImporter`), 샘플 영상(`SampleVideos`) |
| `Sources/Editor` | 편집 상태·재생·내보내기(`EditorModel`과 `+Export`·`+Layers`·`+Look`·`+Media`·`+Picture`·`+SubtitleList`·`+Timelapse`·`+Touches`·`+Debug`), 도구 줄 표(`EditorTools`), 안내 문장(`EditorGuide`), 타임라인(`TimelineView`), 클립 스트립(`ClipStrip`), 파형(`Waveform`) |
| `Sources/Screens` | 시작 화면(`StartScreen`), 편집 화면(`EditorView`·`EditorSheets`·`PreviewOverlays`·`PreviewPicture`), 클립 패널(`ClipPanel`), 필터 시트(`LookPanel`), 효과음 시트(`SoundEffectSheet`), 타임랩스 시트(`TimelapsePanel`, 모델은 `Editor/EditorModel+Timelapse`), 저장(`ExportViews`), 사용법(`HelpView`), 자막 목록, 앨범, 프로젝트, 설정, 전체 화면 미리보기, 디자인 시스템(Debug), 오픈소스 고지 |
| `Sources/Codecs` | 외부 영상 가져오기와 정규화, FFmpeg 디코드 브리지(`FFmpegDecodeBridge`) |
| `Sources/Support` | 로그, 방향, 설정, iCloud 폴더, 크래시 추적, 볼륨, 포맷, 조인 검사, 플레이어, 스틸 무비 |
| `Sources/Debug` | 터치 없이 도는 검증 러너 — PhotoKit 스파이크, 자산 진단, 코퍼스·포맷·슬로모 기록, 가져오기 프로브, 검증 러너, 소리 섞기 측정(`MixCheck`) |
| `Sources/OpenSource` | FFmpeg LGPL 고지와 라이선스 원문 |
| `UITests` | 실제 터치 테스트 (타임라인 제스처, 선택 해제, 자막, 트랜스포트, 샘플 영상, 최근 프로젝트, 사용법, 스토어 스크린샷, 아이패드 배치·키보드) |

### 도구 줄, 시트, 기능 추가 규칙 (2026-11-29)

- **도구 줄은 표다**: `Editor/EditorTools.swift`의 `EditorToolbox.tools(for:)`가 선택 상태(`EditorToolContext`: 자막·소리·오버레이·빈 구간·컷·미디어·메인)마다
  `EditorTool` 목록을 돌려주고, `EditorView.toolbar`는 그것을 그리기만 한다. 도구를 더하려면 그 표에 한 줄을 넣는다(UI 테스트가 찾는 것은 `accessibilityID`).
- **시트는 하나다**: `EditorSheet` enum과 `.sheet(item: $ui.sheet)` 하나, 내용은 `EditorView.sheetContent`. 파일 고르기도 `EditorFilePick`과 `fileImporter` 하나.
  화면 상태(`sheet`, `filePick`, 메뉴)는 `EditorUI`에 있다.
- **새 기능의 상태는 `EditorModel`에 필드를 늘리지 않는다**: 자기 타입(예: `LookState`)과 얇은 다리 `EditorModel+<기능>.swift`에 둔다(FINALiER의
  `ContentViewModel+<Feature>` 규칙과 같음, 나중에 합치기 쉽게). 프로젝트 파일 쪽 준비는 `docs/ENGINE.md` "Project format 7".
- **복제·이름**: 컷 줄의 "복제"(`duplicateTool`)는 `EditorModel.duplicateTargetCut` → `EditProject.duplicateCut`(복사본을 바로 뒤에, 전환은 복사본으로,
  속도 곡선·타임랩스 컷은 안 됨). 프로젝트 이름은 편집 화면 ⋯ 메뉴(`EditorModel.rename`)와 프로젝트 목록 길게 누르기에서 바꾸고, 목록에서는 복제·삭제도 된다(삭제는 확인 창을 거친다: `ProjectsTab`의 `deleting`).
  자동 이름("…편집")은 `RootView.displayName`이 지금 언어로 다시 만들고, 작은 카드는 `RootView.cardName`(날짜·시각만)을 쓴다.
- **필터**: 컷 줄의 "필터"(`lookTool`) → `Screens/LookPanel.swift`. 룩 목록과 이름은 `LookCatalog`, 적용과 미리보기용 굽기는 `EditorModel+Look.swift`.
- **효과음**: 메인 줄의 "효과음"(`soundEffectsTool`) → `Screens/SoundEffectSheet.swift`. 내장 소리는 `Resources/SFX`(`tools/make_sfx.py`가 합성), 넣는 길은 음악과 같은
  `addMusic(from:kind:named:)`에 `kind: .effect`. 타임라인에서 주황색 "✦".

### 아이패드 (2026-12-06, 1단계)

- 기기군 iPhone+iPad(`generate_xcodeproj.py`), iPad는 네 방향 모두, `UIRequiresFullScreen` 없음. 세로 고정(`AppOrientationController`)은 iPhone에만.
- 배치는 `EditorView.arrangement`(`EditorArrangement`): 가로 크기 등급이 compact면 아이폰 배치 그대로(Split View 좁은 창 포함), regular면 가로는
  미리보기 | 속성 패널(`propertyPanel`, `BKLayout.sidePanel`) 위에 전폭 스트립·타임라인·도구, 세로는 아이폰 순서에 아래 패널. 패널에 들어가는 시트는
  `showsInPanel`(앨범·사용법은 시트로 남음); 시트의 취소·완료는 `BKDismiss`/`bkPanelClose`로 패널을 닫는다. 넓은 창의 크기 값은 `BKMetrics.regular`(`\.bkMetrics`),
  도구 줄은 다 들어가면 스크롤 없이 펼친다.
- 키보드: ⌘ 단축키는 `EditorCommands`(메뉴, ⌘Z/⇧⌘Z/⌘B/⌘D/⌘E/⌘⌫), ⌘ 없는 키(Space·←/→·⇧←/⇧→·Delete·Esc)는 `EditorKeyCatcher`(첫 응답자 + 시스템보다
  앞서는 `UIKeyCommand`). 모두 `EditorView.keyActions`를 거쳐 버튼과 같은 모델 함수를 부른다. 글을 쓰는 동안(`isTyping`)에는 끈다.
- UI 테스트 `iPadModeUITests`(가로·세로 패널은 iPad에서만, 키보드는 어디서나). 스크린샷은 `TEST_RUNNER_SHOT_DIR`.

### 분석 (PostHog 익명 사용 기록, 2026-12-09)

- 대표 지시(2026-12-08, 브리지 `pickle-bridge` PHG1208A01). 무엇을 보내고 무엇을 거르는지는 `Sources/BOKKICore/UsageEvents.swift` 한 곳(이벤트 5종·화면·기능·키의 닫힌 목록,
  값은 숫자·예/아니오·목록 단어·구간만), 시험은 `UsageEventsTests`. 앱 쪽은 `App/Sources/Analytics/EditorAnalytics.swift`(SDK 시작, `feature`·`screen`·`perf`·`error`,
  화면은 `.analyticsScreen`). SDK는 앱 타깃에만 연결(`generate_xcodeproj.py`의 `POSTHOG_URL`); UI 테스트·`bokki-cli`·`bokki-verify`에는 없다.
- 보내지 않는 것: 영상·사진, 프로젝트 이름, 파일 이름·경로·URL, 자막 글, 음악 제목, 오류 설명(`localizedDescription`), 기기 이름. 자동 화면·탭 수집, 세션 리플레이,
  오류 자동 수집, 사람 프로필은 끈다. SDK가 보내기 직전에도 같은 목록으로 한 번 더 거른다(`setBeforeSend`).
- 키: `App/Config/PostHog.xcconfig`(커밋, 값 비움)가 앱 타깃의 기본 설정이고, 그 안에서 git에 없는 `App/Config/PostHog.local.xcconfig`(`POSTHOG_API_KEY = phc_...`)를
  읽는다. Info.plist의 `PostHogAPIKey`가 비었거나 `$(`로 남으면, XCTest나 `-ui-test` 실행이면 SDK를 켜지 않는다(앱 로그 "analytics off").

## 디버그 실행 인자 (터치 없이 화면 상태를 재현)
인자는 `devicectl ... process launch ... -- <인자>`처럼 `--` 뒤에, 시뮬레이터는 `xcrun simctl launch $SIM com.bokki.editor <인자>`로 줍니다.

- **화면** — `-open N` N번째 영상으로 편집 시작(`-ui-test`와 함께면 앨범의 `ui-film.mov`(`Tests/Fixtures/clips`, 샘플 6개를 이은 30초·24fps 영상 하나)를 열고, 없으면 앱이 저장한 `export-…` 영상을 건너뛴 순서), `-project <UUID>` 저장된 프로젝트 열기, `-projects` 프로젝트 목록, `-settings` 설정, `-design-system [섹션]` 스타일 가이드(Debug), `-lang en|ko` 언어
- **편집 재현** — `-demo` 분할 2번 + 가운데 컷 삭제, `-speed2` 속도·볼륨 데모, `-layers=<종류>`(`sub`·`pip`·`music`·`look[:룩id]`·`sfx`, 쉼표로 여럿; `look`·`sfx`는 화면을 안 건드리고 기기에서 필터·효과음 저장을 볼 때)·`-subtitle=<글>` 레이어 얹기, `-save` 편집 저장, `-export` 내보내기(로그 `Documents/export.log`, 저장한 영상 사본 `Documents/export-last.mov`), `-playtest` 재생 건너뛰기 로그, `-touchtest` 터치 재생 로그, `-skimlog` 스크럽 로그, `-failtimelapse` 다음 타임랩스 만들기를 한 번 일부러 실패(실패 창 UI 테스트)
- **검증 러너** — `-spike` PhotoKit 왕복, `-diag` 자산 진단, `-import-probe <경로>`, `-add-video <이름>` 앱 Documents의 파일(devicectl로 복사)을 사진에 새 영상으로 추가, `-remove-video <id…>` 그 영상 지우기(폰에서 확인 창), `-srccheck <이름> <Hz>` 리더의 샘플레이트 변환만 따로 기록(모두 Debug, 기기 확인용; `-export`의 소리 섞기 검증이 실패하면 파일이 Documents/mixfail에 남음), `-verifyrun [-verifysave]` 검증 키트, `-corpus`·`-corpus-slowmo`·`-corpus-timelapse` 실제 앨범 코퍼스, `-recordformats`·`-recordslomo` 포맷 기록, `-makeslomo`·`-slomotest`·`-openslomo`·`-openverify N` 슬로모 검증, `-mixcheck` 미리보기 소리 섞기 측정
- **UI 테스트** — `-ui-test`: `cutlist` 접근성 요소(정확한 상태와 터치 로그, 미리보기 그림 크기 `frame=`, 프로젝트에 저장된 화면 비율 `out=`, 편집 화면과 따로 그려지는 `UITestProbe` 뷰)를 내놓고, 지난 세션 복구·자동 열기·첫 캔버스 시트를 건너뜁니다. 테스트가 아직 넘기는 `-pro`는 아무 일도 하지 않습니다(결제 코드는 없음).

앱은 0.99달러 유료 앱이라 결제·체험 코드가 없습니다. 이 인자들은 Release 빌드에도 남아 있지만, iOS에서는 사용자가 실행 인자를 줄 수 없으므로 App Store 빌드에서는 닿지 않습니다. 설정의 디자인 시스템 링크는 Debug 빌드에만 있습니다.

## 동작 규칙
- 추가 → 3초 멈춤은 `EditorModel.freezeFrame`이 영상 원본에서 정지 화면을 한 장 읽어 `StillMovie.makeScene`으로 프로젝트에 넣습니다. 원본의 회전, 클립 보정, 채우기와 컷의 룩을 이어받습니다. 기기 사진 보관함에 따로 저장하지 않습니다. 사진·지도·정지 화면은 30fps H.264 무음 장면으로 만듭니다.
- `AppSettings.followInsertedScene`은 기본으로 켜져 있습니다. `insertPrepared`가 장면 삽입과 다른 줄의 시간 변경을 한 번에 기록합니다. 나뉜 오디오에는 같은 파일의 재생 트랙을 연결합니다. 구간별 동작은 `docs/ENGINE.md`에 있습니다.
- 원본 캔버스에서 방향이 같고 별도 회전이 없는 같은 비율의 정지 장면은 해상도가 달라도 플레이어가 크기를 맞춥니다. 비율·회전이 다르거나 크롭·전환·별도 캔버스가 필요하면 `previewLayout`이 합성합니다.
- `StickerShelf`는 `stickers.json`과 `BokkiSymbols.ttf`를 읽고 `SoundEffectSheet`에서 선택한 효과음을 그림과 함께 넣습니다. `EditorModel.addImageOverlay`가 저장할 때 한 단계로 기록하고 실패하면 준비한 파일을 정리합니다. 자동 자막용 소리에 효과음을 넣으려면 ‘추가한 소리도 포함’을 켭니다.
- `EditorModel.stillPictures`에 그림을 보관합니다. 오버레이가 모두 기본 영상 길이 안의 무음 정지 이미지이고 캐시가 준비되면 `StillLayers`가 일반·전체 화면에서 그림을 직접 그립니다. 소리가 있거나 동영상이 섞이면 기존 재생 합성을 사용합니다. 파일 출력은 두 경우 모두 엔진의 합성 경로를 사용합니다.
- 원본은 수정·삭제하지 않습니다. 편집 정보는 `Application Support/BOKKI/Projects/<id>.json`.
- 모든 편집은 자동 저장되고(`ProjectStore`), 시작 화면의 "최근 프로젝트"에서 다시 엽니다.
- 내보내기는 먼저 "어떻게 저장할까요?"를 묻습니다: 원본 그대로(MOV), TV·다른 기기용(MP4), 작은 용량. 화면 비율·크기 같은 예전 선택은 "자세한 설정" 아래에 있습니다.
- 내보낸 파일은 `CutVerifier`가 영상 바이트·표시 시각·오디오 PCM까지 계획과 일치함을 확인한 뒤에 앨범에 저장합니다. 검증이 실패하면 무엇이 달랐는지 보여 주고, 사용자가 고르면 "검증 안 됨"으로 저장합니다.
- 도구 줄(`BKScrollingToolRow`)은 `row`(지금 줄 이름, `EditorToolbox.context`)가 바뀌면 처음 도구부터 다시 보인다. 시작 화면 배경은 `Info-extra.plist`의
  `UILaunchScreen`(`LaunchBackground`, 검정). 이름 바꾸기 알림 창은 닫힌 뒤에 버튼 동작이 돌므로 입력한 이름을 따로 둔다(`renameText`, `showRename`).
- 컷 줄을 탭했는데 SwiftUI의 드래그 제스처가 시작도 끝도 알리지 않으면(가끔 있음, test.md 2-2), `RawTouchProbe`가 본 손가락 기록으로 탭을 만든다
  (`TimelineView`의 `rawStrip`, 터치 로그 `raw`). 필름 위, 한 손가락, 0.45초·10pt 안쪽일 때만.
- 영상 추가: 타임라인 끝의 +는 마지막 컷 뒤에 넣고 재생 위치를 그 영상으로 옮깁니다. 미디어 → 영상과 ⋯ 메뉴의 "영상 추가"는 재생 위치에 넣습니다(컷을 나눔).
- 빈 구간의 +: 첫 탭은 구간만 고르고(노란 칸, 안내 줄이 "한 번 더 누르면…"), 둘째 탭이 넣습니다. 재생 위치가 그 구간 안이면 재생 위치에, 아니면 구간 시작에 들어가고, 자막은 3초입니다.
- 새 자막은 "자막"이라는 글로 생기지만, 글 창은 빈 칸으로 열립니다. 아무것도 안 쓰고 완료하면 "자막"이 그대로 남습니다. "줄바꿈"은 커서 자리에 줄을 바꿉니다.
- 서로 다른 설정의 영상도 묻지 않고 합칩니다: 검증된 구간은 복사하고, 안 되는 구간만 자동 재인코딩합니다.
- 로그(`Documents/Logs/app.log`)는 기기에만 있습니다. 밖으로 나가는 길은 사용자가 고르는 두 가지뿐입니다: 설정의 "로그를 iCloud Drive에 올리기"와 "로그 보내기…"(공유 시트, `SendLogButton`). 타임랩스 실패 창과 내보내기 실패 화면에도 "로그 보내기"가 있습니다. 앱이 스스로 보내는 데이터는 없습니다("Data Not Collected").

## TestFlight 로컬 준비와 업로드

업로드 전 준비만 할 때는 아래 명령을 사용합니다. App Store Connect에서 최신 번호를 읽고
프로젝트에 다음 번호를 반영합니다. 기존 서명 프로필로 현재 작업 트리를 빌드하고
`local-<빌드 번호>.<임의 값>`에 아카이브와 IPA를 남깁니다. 이 모드는 IPA 번호 확인 후 종료되며
업로드·커밋·푸시를 하지 않습니다. 미커밋 변경이 들어가므로 제출본 소스는 별도로 확정해야 합니다.

```bash
BOKKI_BUILD_ROOT=/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/tf-build lockf /tmp/bokki-build.lock tools/testflight.sh --prepare-only
```

실제 업로드는 대표 승인 후에만 진행합니다. 준비한 IPA를 그대로 보낼 때는 같은
`BOKKI_BUILD_ROOT`에서 `tools/testflight.sh --upload-prepared "$IPA" --build "$BUILD"`를 사용합니다.
IPA 절대 경로와 빌드 번호를 지정합니다. 스크립트는 기존 아카이브, SHA-256, 앱 ID, 빌드 번호,
App Store Connect의 최신 번호를 대조합니다. 재빌드·커밋을 하지 않으므로 이 단계에는 빌드 잠금이 필요 없습니다.
미커밋 변경이 있으면 일반 업로드와 동일하게 기본값으로 중단합니다.
```bash
tools/testflight.sh                 # 저장소 루트에서. 빌드 번호 계산 → 아카이브 → IPA → 업로드 → VALID 확인
tools/testflight.sh --check         # 인증·툴만 확인하고 아무것도 빌드하지 않음
tools/testflight.sh --allow-dirty   # 커밋 안 된 변경이 있어도 빌드(보고서에 변경 목록이 찍힘)
tools/testflight.sh --push          # 빌드 번호 커밋까지 푸시
```

스크립트가 하는 일을 손으로 하지 마세요. 순서와 이유는 이렇습니다.

1. **인증 확인** — `tools/asc.py`가 openssl로 ES256 JWT를 직접 서명해 `/v1/apps`에 물어봅니다. 키·Issuer가 틀리면 여기서 멈춥니다.
2. **빌드 번호** — App Store Connect에서 **아직 없는 번호**를 물어보고 그 값을 `generate_xcodeproj.py`에 씁니다. 이미 올린 번호는 409(`The bundle version must be higher than the previously uploaded version`)로 거부되므로, 아카이브 전에 결정합니다.
3. **아카이브 → IPA → 업로드** — `** ARCHIVE SUCCEEDED **`, `** EXPORT SUCCEEDED **`, `UPLOAD SUCCEEDED` 마커로 판정합니다. 이 환경에서 종료 코드는 성공해도 `failed`로 보이기 때문입니다.
4. **처리 확인** — 업로드만으로는 쓸 수 있는 빌드가 아닙니다. `processingState`가 `VALID`가 될 때까지 기다렸다가 마지막에 알려줍니다.

- Issuer ID는 팀 식별자이고 키와 짝을 이루므로 **저장소에 넣지 않습니다**. `~/.appstoreconnect/issuer-id.txt`(600)에 있고, 키는 같은 폴더의 `private_keys/AuthKey_AGB82JKGT3.p8`입니다. `ASC_KEY_ID` / `ASC_ISSUER_ID` / `ASC_KEY_PATH` 환경변수로 덮어쓸 수 있습니다.
- `destination: upload`로 바로 올리는 방법은 이 환경에서 동작하지 않습니다("App Store Connect access is required"). 로컬로 export한 뒤 `altool`로 올리는 것이 유일한 길입니다.
- `altool`이 `CDUploads` plist에 쓸 수 없다는 오류를 뱉어도 업로드는 성공하는 경우가 있습니다 — 마지막 줄을 보세요.
- 빌드 72부터 FFmpeg LGPL 브리지가 정적 링크됩니다. 그래서 출고하는 빌드마다 재링크 자료를 그 빌드 기준으로 다시 만들어 올려야 합니다(`Vendor/OpenSourceCompliance/bokki/README.md`).

## 디자인 규칙
화면은 두 세계로 나뉩니다. **스테이지**(편집 화면)는 항상 검은 배경에 흰 글자이고, **라이브러리**(앨범·프로젝트·설정)는 시스템 외관을 따릅니다. 스테이지 컴포넌트에서 `label`/`primary`를 읽으면 검은 배경에 검은 글자가 되어 사라집니다 — 스테이지는 `BKColor.onMedia` 계열만 씁니다.

토큰·컴포넌트 목록과 채택 현황은 [`docs/design/design-system.md`](../docs/design/design-system.md), 히트 영역 감사 결과는 [`docs/design/accessibility-audit.md`](../docs/design/accessibility-audit.md)에 있습니다.

## 테스트
명령, 조심할 점, 결과 기록은 [`docs/TESTING.md`](../docs/TESTING.md), 아직 안 한 테스트는 [`test.md`](../test.md)에 있습니다.

- 엔진·모델·타임라인 로직: `xcodebuild test -scheme BOKKICore -destination 'platform=macOS' -derivedDataPath $X/dd-core` (`swift test`는 매니페스트 단계에서 막힘). `-scheme BOKKICore`의 test 액션은 저장소에 넣어 둔 `.swiftpm/xcode/xcshareddata/xcschemes/BOKKICore.xcscheme`이 제공합니다. 스킴을 바꾸면 이 파일도 고칩니다.
- 실제 터치(XCUITest): `build-for-testing` 한 번, 그다음 `test-without-building -only-testing:BOKKIUITests/<클래스>`. 시뮬레이터 앨범에 영상이 있어야 합니다.
- `AllLayersRepro`는 자막·오버레이·음악을 한꺼번에 얹은 7가지 조합을 실제로 내보내 검증합니다. 클립은 `Tests/Fixtures/clips/`에 있습니다.
