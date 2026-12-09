# BOKKI iOS 앱

앨범의 영상을 원본 그대로 두고 컷 편집하고, 재인코딩 없이(무손실) 새 영상으로 앨범에 저장합니다.

## 빌드·실행 (시뮬레이터)
```bash
cd "/Users/u_mo_c/Documents/BOKKI Editor"
X=/Volumes/외장형HDD/dev-scratch/BOKKI-Editor          # 빌드 폴더는 외장 드라이브에(맥 디스크가 거의 참)
SIM=0C68E331-E75D-4B85-9A25-0203AB96AB04             # BOKKI-Editor-rows, 이 프로젝트의 시뮬레이터
xcodebuild build -project App/BOKKI.xcodeproj -scheme BOKKI -destination id=$SIM -derivedDataPath $X/dd
xcrun simctl install $SIM $X/dd/Build/Products/Debug-iphonesimulator/BOKKI.app
xcrun simctl privacy $SIM grant photos com.bokki.editor
xcrun simctl addmedia $SIM Tests/Fixtures/clips/A1.mov   # 또는 앱의 "샘플 영상으로 연습하기"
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

## TestFlight 업로드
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
