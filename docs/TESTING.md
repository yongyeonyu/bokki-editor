# BOKKI Editor — 테스트 현황 (2026-11-16 갱신. 아래 괄호는 11-15 기록: 2026-11-15, 저장소 빌드 번호 81. 79가 11-14 이후 변경을 담은 첫 빌드, 80은 영상 타일 끌기와 + 칸 탭 수정(iPhone 11 Pro UI 테스트 23건 통과), 81은 타일이 넘쳐도 바로 끌기(TouchScenarioUITests 6건과 타일 테스트 2건 통과). 엔진 테스트는 다시 돌리지 않음)

## 지금 돌리는 명령

```bash
# 엔진·모델·타임라인 (173개, macOS)
cd "/Users/u_mo_c/Documents/BOKKI Editor"
xcodebuild test -scheme BOKKICore -destination 'platform=macOS' \
  -derivedDataPath /Volumes/외장형HDD/dev-scratch/BOKKI-Editor/dd OTHER_SWIFT_FLAGS="-disable-sandbox"

# 한 클래스만
xcodebuild test -scheme BOKKICore -destination 'platform=macOS' \
  -derivedDataPath /Volumes/외장형HDD/dev-scratch/BOKKI-Editor/dd OTHER_SWIFT_FLAGS="-disable-sandbox" \
  -only-testing:BOKKICoreTests/TimelineInteractionTests

# 실제 터치 (시뮬레이터 또는 기기)
cd App
xcodebuild test -project BOKKI.xcodeproj -scheme BOKKI \
  -destination 'platform=iOS Simulator,id=<UDID>' \
  -derivedDataPath ..//Volumes/외장형HDD/dev-scratch/BOKKI-Editor/dd OTHER_SWIFT_FLAGS="-disable-sandbox" \
  -only-testing:BOKKIUITests
```

- `swift test`는 이 저장소에서 **매니페스트 단계에 막힙니다**(샌드박스). `xcodebuild test`를 쓰세요.
- `-scheme BOKKICore`는 저장소에 들어 있는 공유 스킴(`.swiftpm/xcode/xcshareddata/xcschemes/`)이 test 액션을 제공합니다. 그 파일이 없으면 "not configured for the test action"으로 죽습니다.
- 종료 코드는 믿지 마세요. 샌드박스 stderr 때문에 성공해도 `failed`로 보입니다. `** TEST SUCCEEDED **` 줄이 유일한 신호입니다.

## 최근 결과

| 테스트 | 결과 | 언제 |
|---|---|---|
| `SelectionBeforeAddUITests` 탭 선택 2건(5회·6회·10회 반복), `testSpeedAdjust…`, BOKKI-Editor-rows 시뮬레이터, 맥 부하 98~615 | 진단 변경 전 10회 중 2회 실패 — 탭은 컷 안(재생헤드 오른쪽 약 2pt)인데 `touchBegan`까지 오지 않음. 진단 변경(`touchLogVersion`) 후 21/21 통과. 실패 2건은 "editor never appeared"(맥 부하). `testSpeedAdjust…` 통과(STATUS 9) | 2026-11-17 |
| 엔진 전체, 빌드 86 소스(`a8325cf`: 곡선 속도·전환 스타일·자막 시간·엔진 남은 항목 5개·B프레임 개인정보 컷 꼬리) | **198건**, 0 failures, 1 skipped, 214초 | 2026-11-17 |
| `SubtitleTimeTests` 5 · `TransitionStyleTests` 3 · `SpeedCurveTests` 4 · `EngineOpenItemsTests` 11 | 모두 통과(엔진 전체에 포함) | 2026-11-16~17 |
| UI, 빌드 86 소스, BOKKI-Editor-rows 시뮬레이터(iOS 27): `testTimePopupChangesTheLength`, `testDissolveCanBeAddedAtTheBoundaryBetweenTwoVideos`, `testMediaOpensItsOwnRow`, `testZoomedInRulerShowsFrameLines` | **통과**(자막 시간 팝업·프레임 눈금은 스크린샷으로도 확인) | 2026-11-17 |
| 같은 실행: `testSplitAtTheCursorMakesTwoSubtitles`, `testSpeedAdjust…`, `RecentProjectsUITests` | 실패 — 탭이 커서를 단어 끝으로 붙임 / 탭으로 컷이 선택 안 됨(STATUS 9) / "editor never appeared"(맥 부하 80~186). 테스트를 고쳐 다시 돌림: 아래 줄 | 2026-11-17 |
| 엔진 전체, 2026-11-16 두 번째 리뷰 수정(취소·임시 파일·오버레이 페이드·소리 섞기 검증 스트리밍·재시도 라운드) 포함, `EngineReviewTests` 3건 추가 | **166/166**, 0 failures, 218초 | 2026-11-16 |
| 엔진 전체, 빌드 84 뒤 핸들 길이 조정(빗금 조각·경계 밀기)과 SRT 가져오기(인코딩·서식·출력 시간·바꾸기) 포함 | **173/173**, 0 failures, 54초 | 2026-11-16 |
| 엔진 전체, 2026-11-16 리뷰 수정 포함 | **163/163**, 0 failures, 1474초(다른 세션 빌드 4개와 동시) | 2026-11-16 |
| `SampleVideosUITests` (iPhone 17 Pro 시뮬레이터, iOS 27, 빈 앨범과 테스트 클립 3개 앨범 각각) | **통과** 2회 | 2026-11-16 |
| `TimelineGestureUITests` 15건, 같은 시뮬레이터, 앨범은 `Tests/Fixtures/clips` 3개 | 첫 실행 10 통과 · 5 실패. 실패 중 3건(`testASwipe…`, `testDissolveCanBeAddedAtTheBoundary…`, `testTrimDragging…`)은 재실행에서 **통과**(첫 실행은 "editor never appeared" — 맥 부하). `testSpeedAdjust…`는 **변경 전 HEAD 빌드에서도 같은 실패**(탭으로 컷이 선택되지 않음). `testPreviewFiveVideosAtOnceForProfiling`은 영상 5개가 필요해 러너가 범위 오류로 멈춤(환경) | 2026-11-16 |
| `SelectionBeforeAddUITests` 6건, 같은 시뮬레이터 | 4 통과. `testAddingVideosLetsGoOfTheSelectedCutFirst`는 **HEAD 빌드에서도 실패**(같은 탭 선택 문제). `testEmptyLanePills…`는 3회 중 1회 통과(HEAD에서는 1회 통과) — 시뮬레이터에서 `width*0.3` 탭 선택이 불안정함 | 2026-11-16 |
| 엔진 전체 (`-scheme BOKKICore`) | **146/146**, 0 failures, 216초 | 2026-10-24 (finalier-kit 연결 후) |
| 엔진 전체 (`-scheme BOKKICore`, 코드 변경 없음) | **146/146**, 0 failures | 2026-10-25 01:17 (xcresult `passedTests:146`) |
| 엔진 전체 (`-scheme BOKKICore`, FINALiER 삭제 컷 커밋 포함) | **151/151**, 0 failures, 0 skipped, 798초(다른 프로젝트 빌드로 부하 높음) | 2026-11-03 07:53 (xcresult `passedTests:151`) |
| 엔진 전체 (MP4·회전/자르기·공용 인코더 코어 포함, `main` `8ca0935`) | **163/163**, 0 failures, 69초 | 2026-11-15 |
| `MP4OutputTests` (컷·이어붙이기를 MP4로 내보내 검증, 통째 remux) | **3/3** | 2026-11-15 |
| `ClipAdjustTests` (배치 계산 8건 + 돌리고 자른 클립 내보내기 검증 1건) | **9/9**. 픽셀 방향은 보지 않음 | 2026-11-15 |
| `bokki-encoder-kit` 자체 테스트 (`-scheme BokkiEncoderKit`, macOS) | **6/6** | 2026-11-15 |
| BOKKI Encoder `encoder-core-kit` 브랜치 `./scripts/verify.sh` (킷 연결 후, 시뮬레이터) | **487건, 실패 0, 건너뜀 7** | 2026-11-15 |
| FINALiER `encoder-core-kit` 브랜치 `TaptionVideoOutputKit` 패키지 테스트 (빌드 잠금, macOS) | XCTest 11건·Swift Testing 19건, 실패 0. **앱 타깃은 빌드하지 않음** | 2026-11-15 |
| UI 테스트 2묶음, 도구 줄 **1차안** (iPhone 11 Pro) | 15건 실행 중 **14 통과, 1 실패**(`testDissolveCanBeSetOnASpedUpCut`, 테스트 쪽 선택 순서 문제로 수정). 중간에 중단함 | 2026-11-14 |
| UI 테스트 3묶음, **최종 코드** `0a5b566` (iPhone 11 Pro, 그룹·프로파일링 테스트 제외) | 17건 실행 중 **15 통과, 2 실패**, 그 뒤 `testPreviewFiveVideosAtOnceForProfiling`에서 기기 통신이 끊겨 중단. 실패 2건(`testGridButtonCyclesTheOverlayKinds`: 남아 있던 그리드 설정, `testDissolveCanBeSetOnASpedUpCut`: 시트를 닫으면 선택이 풀려 디졸브 표시가 사라짐)은 테스트를 고쳤으나 **고친 뒤 재실행은 못 함** | 2026-11-15 00:50 |
| UI 테스트, 테스트 2건 수정 후 (`TimelineGestureUITests` 14건 + 그리드 1건, iPhone 11 Pro) | 15건 중 **13 통과, 2 실패**. 고친 2건은 통과. 새 실패 2건(`testSaveCurrentFrameShowsConfirmation`, `testStartIsTheEditorAndPlusOpensTheAlbumPicker`)은 "More" 버튼이 상단과 하단에 하나씩 생겨 이름이 겹친 **앱 쪽 문제** | 2026-11-15 01:25 |
| UI 테스트, 하단 More의 접근성 이름을 "More tools"로 바꾼 뒤 | 위 2건 + `testAudioTabStillOpensItsMenuWithNothingSelected` **3/3 통과** | 2026-11-15 01:40 |
| UI 테스트 종합 (최종 코드, 세 묶음) | 그룹 탭·프로파일링 2건을 뺀 **24건이 각각 마지막 실행에서 통과**. 한 번의 실행으로 전부 통과시킨 적은 없고, More 이름 변경 뒤에는 3건만 다시 돌렸다. `TransportUITests`는 돌리지 않음 | 2026-11-15 |
| UI 테스트가 시작도 못 한 경우 | `Timed out while enabling automation mode` 4회(11-14 1회, 11-15 3회). 폰이 잠겨 있지 않아도 났고, 폰에서 암호를 입력한 직후의 실행만 돌았다. 실행마다 폰의 자동화 허용 암호 입력이 필요한 것으로 보인다(추정) | 2026-11-15 |
| `EditProjectTests` (컷 편집 규칙 50건) | **50/50**, 16초 | 2026-10-24 |
| `AudioMixTests` (무음 레이어 3건) | **3/3**, 7초 | 2026-10-24 |
| `FinalierTemplatesTests` (settings.json 계약 5건) | **5/5** | 2026-10-24 |
| 같은 무음 레이어 테스트를 옛 `throw`로 되돌림 | **실패** — `섞을 수 있는 소리가 없습니다` | 2026-10-24 |
| `AllLayersRepro` (자막·PiP·음악 7조합 실제 내보내기) | 7/7, 65.4초 | 2026-10-24 |
| `-scheme BOKKIEditor-Package` (같은 스위트) | 통과 | 2026-10-24 |
| 편집기 UI 테스트 (iPhone 18) | 16/16 | 2026-10-21 (마지막 전체 기록) |
| `TransportUITests` (프레임 이동·재생 토글) | 통과, 16.9초 | 2026-10-23 |
| `SelectionBeforeAddUITests` (추가 플로우 진입 시 선택 해제 6건) | **6/6**, 108초 | 2026-10-24 |
| 같은 테스트를 픽스 없이 (`addVideosTile`의 `clearSelection()` 제거) | **실패** — `sel=cut` | 2026-10-24 |
| 빈 구간 알약 테스트를 픽스 없이 (해제를 전부 제거) | **실패** — `sel=cut` | 2026-10-24 |
| 빈 구간 알약 테스트를 빌드 74 모양으로 (해제를 뷰의 `onChange`로 되돌림) | **통과** — 한 렌더 차이는 UI 테스트로 구분되지 않음 | 2026-10-24 |
| `bokki-verify` 검증 키트 (Mac) | 38/38 | 빌드 63 (마지막 기록) |
| `bokki-verify` 검증 키트 (iPhone 18 Pro Max) | 38/38 | 빌드 63 (마지막 기록) |
| iPhone 18 Pro Max `-open 0 -layers=all -export` (무음 클립이 레이어로 잡힘) | **EXPORT OK verified=true** — "IMG_3563.MOV에는 섞을 수 있는 소리가 없어 제외했습니다" 안내 후 저장 | 2026-10-24 |
| iPhone 18 Pro Max `-open 2 -layers=music -export` (소리 있는 레이어) | **verified=true** — "소리 섞기: 1개 레이어", 소리 검증 일치 | 2026-10-24 |
| `bokki-cli` 무음 레이어 / 소리 있는 레이어 | `NOTHING TO MIX` exit 0 / `MIX VERIFIED` exit 0 | 2026-10-24 |
| iPhone 11 Pro, 앱 강제 재실행 후 `-lang ko` (비정상 종료 후 복사 묻기, 미커밋 코드의 Debug 빌드) | **창 표시 확인** — "나중에"·"복사" 버튼. 두 버튼은 누르지 않았다 | 2026-11-03 |
| iPhone 11 Pro `-lang ko -open 0 -layers=pip` (오버레이 미리보기) | **실패 없음** — `preview failed` 줄 0건, 기기 캡처에 오버레이 합성 확인 | 2026-10-25 |

`AllLayersRepro`는 `--help/{A1,A2,B}.mov`를 `/tmp/bokki-full/`로 복사해 씁니다. 클립이 없으면 실패가 아니라 `XCTSkip`으로 건너뜁니다.

`settings.json`은 이제 **finalier-kit이 소유합니다**. `BOKKICore`가 `../finalier-kit`(products `FinalierProjectFormatKit`·`FinalierPackageIO`)에 의존하고, 키 이름은 `FinalierSettingsKeys`, 조립은 `FinalierSettingsBuilder.make`, 검사는 `FinalierSettingsContract.validate`가 맡습니다. `FinalierTemplates`에 남은 것은 BOKKI의 **값**뿐입니다. 이 변경으로 테스트가 141 → **146**이 됐습니다(`FinalierTemplatesTests` 5건).

대가가 둘 있습니다. (1) 경로 의존이라 `../finalier-kit`이 체크아웃 옆에 없으면 해석이 안 됩니다 — 신선한 클론과 거기서 만든 아카이브 둘 다. (2) 킷 매니페스트가 iOS 18 / macOS 15라 `Package.swift`와 `App/generate_xcodeproj.py`가 **iOS 18**로 올라갔습니다. 앱 자체는 iOS 17 API만 쓰므로 하한은 킷에서 온 것이고, 1.0은 아직 출시 전이라 기존 설치를 버리지는 않습니다. 이 상태에서 iOS 17 앱 빌드는 `compiling for iOS 17.0, but module 'BOKKICore' has a minimum deployment target of iOS 18.0`으로 죽습니다 — 실제로 그 오류를 보고 하한을 올렸습니다.

체험 관련 디버그 인자(`-trial-days=N`, `-trial-expired`)는 **테스트로 덮지 않았습니다** — `#if DEBUG` 안에서 `CommandLine.arguments`를 읽는 몇 줄이고, 제품 경로(Release)에서는 컴파일조차 되지 않습니다. 실기기에서 `-trial-days=30`으로 한 번, `-trial-days=0`으로 한 번 띄워 확인하는 것이 검증입니다.

`-ui-test`의 `cutlist` 라벨에는 `sel=cut|gap|overlay|audio|subtitle|none`이 들어 있습니다. 선택 상태를 직접 단언할 수 있게 하려고 넣었고, `SelectionBeforeAddUITests`가 이 값으로 "추가 화면이 뜨기 전에 선택이 해제됐는지"를 검사합니다. 마지막 행은 그 검사가 실제로 회귀를 잡는지 확인한 기록입니다 — 픽스를 빼면 같은 테스트가 `sel=cut`으로 떨어집니다.

선택이 하나라도 있으면 하단 줄은 그 조각의 줄로 **바뀝니다**(`EditorView.clipTools`, 205행). 그래서 "선택된 상태에서 누를 수 있는 추가 항목"은 타임라인의 빈 구간 알약(`emptySegment-audio|overlay|subtitle`)과 영상 `+`(`addVideosTile`)뿐이고, Audio·Text·Overlay·Space 탭은 선택이 없을 때만 존재합니다. 알약 경로의 해제는 `EditorModel.insertEmptySegment`가 `showAlbumForEmpty`를 세우기 **전에** 하도록 옮겼습니다(빌드 74까지는 뷰의 `onChange`가 반응해서 했습니다).

마지막 두 행이 그 이유입니다. 해제를 통째로 빼면 테스트가 `sel=cut`으로 잡아내지만, 해제를 뷰의 `onChange`로 되돌린 빌드 74 모양은 **통과**합니다 — 모델 상태는 결국 같아지고 한 렌더 차이는 `cutlist` 라벨에 나타나지 않기 때문입니다. 즉 이 테스트는 "해제가 아예 없음"을 잡는 그물이고, "화면이 뜨기 전에 해제"라는 순서 자체는 코드 모양(`addFlow` 하나 + `insertEmptySegment` 첫 줄)이 보장합니다.

`emptySegment-*` 알약은 이번에 처음 접근성 요소가 됐습니다(라벨 + `.isButton` + 기본 액션). 그전에는 식별자만 붙은 도형이라 VoiceOver에도, XCUITest의 `app.buttons[...]`에도 잡히지 않았습니다.

## LGPL §6 자료, 빌드 87 (2026-11-17)

`78da908` 깨끗한 워크트리(맥 디스크)에서 `prepare_source_bundle.sh` · `prepare_relink_materials.sh --build-version 87`:
**64개 오브젝트**(`BokkiEncoderCore.o` 포함), `relinkedBinaryMatchesBuild=true` (UUID 정규화 `2b85faac…`).
`BOKKIEditor-1.0-87-Source.tar.xz` 11.7MB `a963d3c7389441d41142d5be3f58d918e5466676c20fb6400095522fe5ab5081` ·
`BOKKIEditor-1.0-87-RelinkMaterials.tar.xz` 5.2MB `650fb3e155b8e7df172837954853832624e6346939886858eee0fd03b56592b4`.
외장 exFAT 드라이브의 워크트리에서는 다시 링크한 바이너리가 16바이트 달라 스크립트가 거부했다. 사이트에는 아직 안 올림.

## LGPL §6 자료, 빌드 86 (2026-11-17)

`prepare_source_bundle.sh` · `prepare_relink_materials.sh --build-version 86`: **61개 오브젝트**, `relinkedBinaryMatchesBuild=true`
(UUID 정규화 `b731988c…`). `BOKKIEditor-1.0-86-Source.tar.xz` 11.7MB `737222fa…` ·
`BOKKIEditor-1.0-86-RelinkMaterials.tar.xz` 5.0MB `4a2226dd…`. `build/opensource/`에 두고 커밋하지 않는다. 사이트 오픈소스
페이지에 해시를 올렸다(사이트 커밋, 2026-11-17).

## LGPL §6 자료 (2026-10-25, 76용으로 재생성·통과)

`Vendor/OpenSourceCompliance/bokki/`의 두 스크립트는 산출물을 만들면서 스스로를 검사합니다. **빌드 76**으로 돌린 결과(75용 쌍은 폐기 — 올리지 않는다):

| 검사 | 방법 | 결과 |
|---|---|---|
| FFmpeg 원본이 맞는가 | `prepare_source_bundle.sh`가 tar.xz의 SHA-256을 빌드 스크립트에 박힌 값과 대조 | 일치 (`b6863add…`), 불일치면 패키징 거부 |
| 링크 명령이 진짜 그 빌드의 것인가 | Release 빌드 로그에서 `clang … -filelist … BOKKI.app/BOKKI` 줄을 뽑아 경로를 변수로 정규화 | **48개 오브젝트**, `/Users/` 잔여 0 |
| 그 명령이 같은 바이너리를 내는가 | 명령을 빌드의 오브젝트 디렉터리에 대해 실제로 실행 → 산출물과 바이트 비교 | **동일** (`relinkedBinaryMatchesBuild=true`, UUID 정규화 `2360c99c…`) |
| 패키지가 혼자서도 링크되는가 | 추출된 패키지 배치에서 다시 실행 | 성공 (AST에 기록되는 모듈 경로 때문에 바이트는 다름 — README에 명시) |

`LC_UUID`는 출력 경로에서 파생되므로 비교할 때 양쪽 모두 0으로 지우고 합니다. 첫 시도에서 이걸 몰라 "다르다"로 실패했고, 바이트 차이가 정확히 16바이트(UUID)뿐임을 `cmp`/`otool -l`로 확인한 뒤 비교기를 고쳤습니다.

산출물: `BOKKIEditor-1.0-76-Source.tar.xz` 11.7MB `ce949613…` · `BOKKIEditor-1.0-76-RelinkMaterials.tar.xz` 4.2MB `7d969389…`(48 오브젝트). 둘 다 `build/opensource/`에 있고 커밋하지 않는다. 75용 쌍은 폐기.

## 오버레이 미리보기 실패 — 시뮬레이터 한정 (2026-10-24 발견 → 2026-10-25 실기기로 종결)

오버레이(PiP) 레이어가 하나라도 있으면 **시뮬레이터에서** 미리보기 무대가 검게 죽고 "미리보기를 만들지 못했습니다: -11800"이 뜹니다. 수출은 같은 상태에서 정상입니다(아래 표의 `-layers=all -export` 두 줄, `AllLayersRepro` 7/7) — 미리보기 경로만의 문제이고, **실기기에서는 재현되지 않습니다**(아래 "실기기 결과").

| 실험 (시뮬레이터 BOKKI-shots-69, iOS 27.0) | 결과 |
|---|---|
| `-layers=pip` (오버레이만) | 실패 2/2 |
| `-layers=sub` / `-layers=music` | 실패 0/2 |
| 오버레이를 그림 안에 맞춰 자름 (4.0초 타임라인에 1.6~4.0) | 여전히 실패 |
| 오버레이 없이 자막+소리 (`-layers=sub,music`) | 실패 0 |

실패한 아이템의 서명은 `4.000s, video 2 audio 1, 2 instructions [0.000-1.600 1.600-4.000], render 1080×1920` — 구간이 겹치지도 비지도 않는, 구조상 정상인 컴포지션입니다. 같은 서명의 빌드가 어떤 것은 로드되고 어떤 것은 실패해서, 처음 의심한 "지시가 없는 구간" 가설은 틀렸습니다(그래도 그 구간을 덮는 수정은 남겼습니다 — 아래). `current=Y`라서 화면에 걸린 아이템이 실제로 실패하는 것도 확인했습니다.

**실기기에서는 재현되지 않는다 (2026-10-25).** iPhone 11 Pro(00008030-001628201AD2802E, iOS 27.0.1)에 빌드 76을 설치하고 `-lang ko -open 0 -layers=pip`로 띄웠을 때:

| 확인 | 결과 |
|---|---|
| `app.log`의 `preview failed` 줄 | **없음**. 같은 실행에서 `demo layers (pip): overlays 1`은 찍혔고, 실패 토스트 경로(`preview failed (…) current=…`)는 한 번도 불리지 않았다 |
| 화면 (`devicectl device capture screenshot`) | 미리보기 무대에 **오버레이가 합성돼 보인다** — 검은 무대도, "-11800" 토스트도 없다 |

로그는 `build/device-log/app-2026-10-25.log`, 캡처는 `build/device-log/pip-preview-device.png`(둘 다 커밋 안 함). 즉 **시뮬레이터의 비디오 컴포지터가 2레이어 수동 컴포지션을 거부하는 것**이 원인이고, 앱 코드는 손대지 않았다. 앱스토어 스크린샷에 오버레이 장면을 넣고 싶다면 시뮬레이터 대신 기기 캡처를 쓴다.

같은 실행에서 `demo layers (pip)`가 두 번 찍혔다 — `.task(id: library.revision)`가 리비전 변경 때 다시 돌아 오버레이가 두 개 붙는, 디버그 인자 전용 현상이다. 출고 경로와 무관.

고친 것:
- 오버레이가 그림 끝을 넘어가면 컴포지션에 **지시가 없는 구간**이 생기던 것 → 그 꼬리를 덮는 검정 지시를 덧붙임(`previewLayout`). 수출이 같은 자리에 `.gap` 세그먼트로 검정을 까는 규칙과 같습니다. 이 실패 자체는 다른 원인이라 이것으로 낫지는 않습니다.
- 화면에 없는 아이템(`keptItem`)이 실패해도 토스트를 띄우던 것 → 플레이어에 걸린 아이템일 때만 띄웁니다.
- 실패 로그에 빌드 서명·`errorLog`·`current` 여부를 남김(`signature(of:kept:)`). 다음에 실기기에서 볼 때 바로 비교할 수 있게.

디버그 인자도 손봤습니다: `-layers=sub,music`처럼 쉼표 목록을 받고, `-subtitle="문구"`로 자막 문구를 바꿉니다(스토어 스크린샷용). 데모 오버레이는 그림 안에 맞춰 자릅니다.

## 기기 검증 (과거 기록, 빌드 18~35)

| 항목 | 결과 |
|---|---|
| 슬로모 코퍼스 iPhone 11 Pro | 76 PASS / 0 FAIL |
| 일반 코퍼스 iPad Pro | 76 PASS / 0 FAIL |
| `-verifyrun` 3대 (iPhone 11 Pro · 18 Pro Max · iPad Pro) | 각 34/34 |
| `-corpus` iPhone 11 Pro 실앨범 30클립 | 329 PASS / 0 FAIL |
| 생성 240fps 슬로모 (flatten 960프레임) | 컷·내보내기·앨범 리드백 통과 |
| 인앱 export 리드백 (Photos 저장본 분석) | 프레임 순서 정확 |
| 5클립 합치기 CLI (720×720·720×1280×2·4K·1080p) | 54.098초 정확, CUT VERIFIED |
| 혼합 편집 CLI (트림·2배속·볼륨·페이드·9:16·720p) | 22.015초 정확, CUT VERIFIED |

빌드 35 이후의 기기 기록은 커밋 메시지에 있습니다(예: 빌드 63 "iPhone 18 Pro Max, 17클립 + 자막 2개 = 146초, 검증됨").

## 아직 검증 안 된 것

- ~~iPhone 11에서 "자막 넣고 출력 안 됨"~~ — **해결된 문제**(사용자 확인, 2026-10-24).
- ~~무음 영상의 소리를 추가하고 내보내면 "섞을 수 있는 소리가 없습니다"로 실패~~ — 고침(`AudioMix.MixResult`, `AudioMixTests` 3건). 앱 경로는 2026-10-21에 이미 `mixable()`로 막혀 있었고, 남아 있던 CLI·검증 키트 경로와 API 계약을 정리했습니다. **iPhone 18 Pro Max에서 `-layers=all`·`-layers=music` 재실행 완료** — 무음 레이어는 안내 후 제외, 소리 있는 레이어는 믹스·검증 통과(위 표).
- iPhone 18 Pro Max 슬로모 코퍼스 완주(기기 연결 끊김으로 중단된 기록).
- 실카메라 슬로모(아이폰 18)로 `Flattener` 재검증 — 지금은 생성 240fps 클립으로만 확인.
- 공간 오디오(`apac`) 실클립 검증 — `docs/design/spatial-audio-rendered-cuts.md`.
- 삭제된 컷을 담은 `.finalier`(timeline v2)를 FINALiER 앱에서 직접 여는 것, 그리고 이 흐름의 실기기 실행 — 지금은 엔진 테스트로만 확인됐습니다(`FinalierExportTests`).
- iPad·가로 모드, 5클립 프로파일링 UI 테스트(기기에서 21분).
- `bkPill`/`BKProgressCard`의 VoiceOver 낭독.

## 알려진 제약

- 재인코딩 컷은 타임드 메타데이터·추가 오디오 트랙 미포함(앱이 안내 문구를 띄움).
- 속도 변경 컷의 소리는 3~25 ms 앞섬(피치 보존 스트레처 특성).
- 화질 게이트는 SSIM 평균 0.97 / 최악 프레임 0.94 (PSNR 42/38 dB는 폴백).
- 1/2400 s 무비 틱 한계로 총 길이·소리 정렬이 최대 1틱(0.42 ms) 어긋날 수 있음(검증은 1틱 허용).

## 실기기 명령

기기는 다른 세션과 공유한다. 쓰기 전에 `/tmp/device-queue.md`를 확인하고 자기 줄을 적는다.

```bash
X=/Volumes/외장형HDD/dev-scratch/BOKKI-Editor
xcodebuild build -project App/BOKKI.xcodeproj -scheme BOKKI -destination 'generic/platform=iOS' \
  -derivedDataPath $X/dd-device -allowProvisioningUpdates
xcrun devicectl device install app --device 00008030-001628201AD2802E $X/dd-device/Build/Products/Debug-iphoneos/BOKKI.app
xcrun devicectl device process launch --device 00008030-001628201AD2802E \
  --terminate-existing com.bokki.editor -- -lang ko -open 0 -layers=pip
xcrun devicectl device copy from --device 00008030-001628201AD2802E \
  --domain-type appDataContainer --domain-identifier com.bokki.editor \
  --source Documents/Logs/app.log --destination $X/device-log/app.log
xcrun devicectl device capture screenshot --device 00008030-001628201AD2802E --destination $X/device-log/shot.png
```

시뮬레이터 앨범에 영상이 필요하면 빈 편집기의 "샘플 영상으로 해 보기"를 누르거나
`xcrun simctl addmedia <UDID> Tests/Fixtures/clips/A1.mov …`를 쓴다.
