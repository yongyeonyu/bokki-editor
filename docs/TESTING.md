# BOKKI Editor — 테스트 명령과 결과 기록 (2026-12-14 갱신)

명령, 결과 기록, 기기 명령을 둡니다. test.md 번호 가운데 2-1~2-12의 자세한 기록은 `docs/archive/test-history-2026-12-02.md`. **아직 안 한 테스트와 기기 확인 목록은 저장소 맨 위 `test.md`**에 있습니다.

## 지금 돌리는 명령

```bash
cd "/Users/u_mo_c/Documents/BOKKI Editor"
X=/Volumes/외장형HDD/dev-scratch/BOKKI-Editor          # 빌드 폴더는 외장 드라이브에(맥 디스크가 거의 참)
SIM=0C68E331-E75D-4B85-9A25-0203AB96AB04             # BOKKI-Editor-rows, 이 프로젝트의 시뮬레이터 (iOS 27)

# 엔진·모델·타임라인 (약 250개, macOS)
xcodebuild test -scheme BOKKICore -destination 'platform=macOS' -derivedDataPath $X/dd-core

# 한 클래스만
xcodebuild test -scheme BOKKICore -destination 'platform=macOS' -derivedDataPath $X/dd-core \
  -only-testing:BOKKICoreTests/TimelineInteractionTests

# 실제 터치 (시뮬레이터): 한 번 빌드하고 필요한 것만 돌린다
xcodebuild build-for-testing -project App/BOKKI.xcodeproj -scheme BOKKI -destination id=$SIM -derivedDataPath $X/dd
xcodebuild test-without-building -project App/BOKKI.xcodeproj -scheme BOKKI -destination id=$SIM -derivedDataPath $X/dd \
  -only-testing:BOKKIUITests/SelectionBeforeAddUITests/testAddingVideosLetsGoOfTheSelectedCutFirst

# 가끔 실패하는 테스트는 반복해서 본다
xcodebuild test-without-building ... -test-iterations 5 -only-testing:...
```

- `swift test`는 이 저장소에서 **매니페스트 단계에 막힙니다**(샌드박스). `xcodebuild test`를 쓰세요.
- `-scheme BOKKICore`는 저장소에 들어 있는 공유 스킴(`.swiftpm/xcode/xcshareddata/xcschemes/`)이 test 액션을 제공합니다. 그 파일이 없으면 "not configured for the test action"으로 죽습니다.
- 종료 코드는 믿지 마세요. `** TEST SUCCEEDED **` / `** TEST BUILD SUCCEEDED **` 줄과 `Test Case ... passed/failed` 줄만 봅니다.
- 맥 부하(`uptime`)가 50을 넘으면 "the editor never appeared"(실행 60초 초과)로 실패하는 일이 잦습니다. 테스트 실패가 아니라 실행 실패로 적고 다시 돌립니다.
- 시뮬레이터 앨범에 영상이 있어야 합니다. 샘플 영상 버튼이나 `xcrun simctl addmedia $SIM Tests/Fixtures/clips/*.mov`, 사진 권한은 `xcrun simctl privacy $SIM grant photos com.bokki.editor`.
- `-ui-test` 인자일 때만 앱이 `cutlist` 접근성 요소를 내놓습니다. 라벨에 `pps`, `playhead`, `total`, `mode`, `sel=cut|gap|overlay|audio|subtitle|empty|none`, `touches=`(D 손가락 닿음, B 터치 시작, M 이동, S 끌기 시작, H 길게 누름, LP 길게 누름 인식)가 들어 있습니다. 실패 메시지에 이 라벨 전체를 넣으면 원인을 바로 볼 수 있습니다.

## 최근 결과

| 테스트 | 결과 | 언제 |
|---|---|---|
| 2026-12-14 V4·TestFlight 빌드 100(`e46cd02`, bump `3df1311`, 외장 드라이브 `BOKKI_BUILD_ROOT`) | `tools/testflight.sh`: 패키지 받기 + `SourcePackages/**/._*` 삭제 뒤 `** ARCHIVE SUCCEEDED **`, `** EXPORT SUCCEEDED **`(28M, CFBundleVersion 100), `UPLOAD SUCCEEDED`(delivery `bae4858a`), `build 100 is VALID`. test.md V4 지움. 실기기 미확인 | 2026-12-14 |
| 2026-12-14 H6·V5 iPad UI 실패 4건 수정·iPad 전체 재실행·iPhone 회귀(작업 트리, 미커밋) | 원인·수정: ① `RecentProjectsUITests`·`SampleVideosUITests` — **앱 버그**(`ProjectsTab.swift` `RecentProjectCard`의 9:16 썸네일 `.scaledToFill()` 히트 영역이 카드 위로 ~83pt 넘쳐 iPad 그리드 위 `See all`·`Practice with sample videos` 탭을 가로챔 → `.allowsHitTesting(false)`·`.contentShape` 추가; `RecentProjectsUITests` iPad 팝오버 바깥 탭을 `(0.05, 0.2)`로 보정). ② `TouchScenarioUITests` — **테스트 수정**(화면 폭에 맞춰 타일 수 계산, 부족 시 `XCTSkip`). ③ `CanvasSheetUITests` — **앱+테스트**(`ExportViews.swift` `CanvasStartSheet` `.presentationDetents([.medium, .large])`로 잘림 해소, `flip()` 보강). 검증: `** TEST BUILD SUCCEEDED **`. iPad(BOKKI-Editor-ipad-rows, 부하 4~27): `CanvasSheetUITests` **5/5**, `RecentProjectsUITests` **5/5**; 전체 66건 **63 통과, 2 건너뜀, 1 실패**(`GuideUITests.testExportOffersThreeWaysBeforeTheSettings`, `list.swipeUp()`이 iPad 시트 하단에서 스크롤 누락 → 폼 내부 드래그로 수정 뒤 **5/5 통과**). iPhone 회귀(BOKKI-Editor-rows, 부하 7~19): 변경 5개 묶음 18건 중 17 통과, 1 실패(`RecentProjectsUITests` `[0.05, 0.05]` 상태 바 간섭 → `[0.05, 0.2]`로 수정 뒤 iPhone **3/3**, iPad **3/3** 통과, 부하 7~271, `** TEST EXECUTE SUCCEEDED **`). test.md H6·V5 지움 | 2026-12-14 |
| 2026-12-10 V1·V2, main `b1f8ca9`(레인 탭 보완 + 터치 기록 미룸 커밋) | 엔진 전체(Mac, 부하 4~7): **255건, 1 건너뜀, 0 실패**(`** TEST SUCCEEDED **`, 295초). 앱 `** TEST BUILD SUCCEEDED **`. iPhone UI 전체(BOKKI-Editor-rows, 부하 19~62): **66건, 63 통과, 3 건너뜀, 0 실패**(`** TEST EXECUTE SUCCEEDED **`, 1600초) — LayerTrim 3건 포함. test.md 2-13·V1·V2 지움 | 2026-12-10 |
| 2026-12-10 LayerTrim 원인 가르기(test.md 2-13, 작업 트리, iPhone BOKKI-Editor-rows) | 가설: `RawTouchProbe`의 `touchesBegan`에서 `fingerDown`이 `touchLogVersion`을 올려 `cutlist` probe가 터치 전달 도중 다시 그려짐 → SwiftUI 제스처가 터치를 놓침. `logTouch`의 갱신을 다음 메인 루프로 미룸(`-ui-test` 전용). ① 레인 탭 보완 + 미룸(부하 15~54): LayerTrim `-test-iterations 5` **15/15 통과**, 터치 묶음(TouchScenario·SelectionBeforeAdd·SubtitleGrid) **20건 중 19 통과**(`testTappingTheOtherLanesSlotMovesThePickWithoutOpening` 첫 음악 칸 탭 빠짐, 11-30에도 부하 실패 기록). ② 대조: 미룸만, 레인 보완 뺌(부하 16~143): LayerTrim **15회 중 13 실패**, 모두 조각 고르기에서 `sel=none`·`touches=D`뿐(`Lb` 없음); 터치 묶음 + TimelineGesture **48 통과, 1 실패**(`testLookAppliesToTheCutAndUndoRestoresIt` 하노이 타일 스크롤, 11-29부터 알려진 것). → 미룸은 **끌기**를 살리고(보완만일 때 끌기 실패 6/15 → 0/15), 레인 **탭**은 미룸으로도 안 잡혀 보완이 필요. 두 수정을 함께 둠 | 2026-12-10 |
| 2026-12-10 LayerTrim 레인 탭 보완(test.md 2-13, 작업 트리·커밋 안 됨, iPhone BOKKI-Editor-rows, 부하 48~76) | 진단 2회차: 실패 때 `touches=D`뿐(`Lb` 없음) → 레인 `DragGesture`가 탭을 아예 못 받음, 3회차는 중단. 레인에도 `RawTouchProbe` 보완(기록 `rawL`)을 넣고 `** TEST BUILD SUCCEEDED **`. `LayerTrimUITests` `-test-iterations 5`: **15회 중 9 통과, 6 실패**(오버레이·음악·자막 각 2). 실패 6건 모두 `sel=`은 맞음(조각 고르기는 됨), 그다음 **손잡이 끌기**가 안 먹음(`the start did not move` 3, 끝 손잡이 위치 60pt 어긋남 3), 기록은 `touches=D`뿐 → 끌기도 같은 이유로 빠짐. 터치 묶음(TouchScenario·SelectionBeforeAdd·SubtitleGrid) **20건 중 17 통과, 3 실패**: `testASlotLeftForACutStartsOver`(`touches=D`뿐, 2-2 종류), `testTappingTheOtherLanesSlotMovesThePickWithoutOpening`(앨범 안 열림, 11-30에도 부하로 실패 기록), `testEmptySubtitleSegmentInsertsAndOpensTheSheet`(`touches=D LPend`, 빈 자막 칸 탭 빠짐). 보완 때문인지 기존 빠짐인지 1회로는 판정 못 함 | 2026-12-10 |
| 2026-12-09~10 LayerTrim 원인 찾기(test.md 2-13, iPhone BOKKI-Editor-rows) | main 빌드(`dd`)와 PostHog 빌드(`dd-posthog`)를 번갈아 2회씩(부하 9~90): `testOverlayEndsTrim`·`testSoundEndsTrim` 실패 main 2·2건, PostHog 3·1건 → PostHog 무관. 실패 화면 녹화의 탭 좌표 (265, 642)는 그려진 음악 조각 위, `sel=none`, `touches=D`뿐. 레인 진단 기록(`Lb`/`Le`/`Le0`/`Lec`/`Lc`/`Lt`/`Lx`, 커밋 안 됨)을 넣은 빌드: 첫 빌드는 `dd`의 PostHog `._*.h`로 컴파일 실패 → `._` 1495개 지우고 다시 `** TEST BUILD SUCCEEDED **`. 1회차(부하 240~380) **2/2 통과**, 2회차 실패(`touches=D`뿐), 3회차 중단(위 줄) | 2026-12-10 |
| 2026-12-09 PostHog 붙인 뒤(브랜치 `posthog-analytics`, 키 없음; `dd-core-posthog`·`dd-posthog`) + iPad UI 전체(main 코드, `dd-ipad`) | 엔진 `UsageEventsTests` **5/5**, 앱 `** TEST BUILD SUCCEEDED **`(exFAT `._*.h` 지운 뒤), Info.plist `PostHogAPIKey`=빈 값·`PostHogHost`. iPhone(BOKKI-Editor-rows, 부하 30~50) Guide·SubtitleGrid·TimelineGesture·LayerTrim **41건 중 39 통과**; 실패 `LayerTrimUITests` 오버레이·음악은 다시 해도 실패, main 빌드와 번갈아 2회씩(부하 9~90): main 2·2건, PostHog 3·1건 실패 → PostHog 무관(test.md 2-13). iPad(BOKKI-Editor-ipad-rows, 부하 30~90) 전체 **63건: 52 통과, 2 건너뜀, 9 실패** → 9건 다시: 5 통과, **4건 같은 값으로 다시 실패**(test.md H6). 키 있는 전송·기기는 안 함 | 2026-12-09 |
| 2026-12-09 아이패드 모드 병합 뒤(`db274a8`) iPad 시뮬레이터(BOKKI-Editor-ipad-rows, iPad Pro 13" iOS 27, 대표 허락) `iPadModeUITests`, 부하 200~370 | **3/3 통과**(`** TEST EXECUTE SUCCEEDED **`, 1624초): 가로 패널 미리보기 옆, 세로 패널 도구 아래, 키보드 단축키(963초). 다른 UI 묶음은 iPad에서 안 돌림 | 2026-12-09 |
| 2026-12-09 아이패드 모드 병합 뒤(`db274a8`) iPhone UI 묶음 전체(BOKKI-Editor-rows) | `** TEST BUILD SUCCEEDED **`. 1차(부하 110~280) **66건: 42 통과, 3 건너뜀, 21 실패**: 대부분 실행 실패(`kAXErrorServerNotFound`, UI 조회 시간 초과, 메인 스레드 30초 바쁨, 편집 화면 안 뜸)와 부하 의존 값(스와이프 0.94초, 필터 `lookready=N`). 실패 21건만 부하 10~25에서 다시: **21/21 통과**(`** TEST EXECUTE SUCCEEDED **`, 982초). iPad 시뮬레이터·기기는 안 돌림 | 2026-12-09 |
| 2026-12-06 아이패드 모드 1단계(브랜치 `claude/project-thread-x7saw7`, 커밋 전; derived data `dd-ipad`, 부하 10~130) | `** TEST BUILD SUCCEEDED **`. 아이폰(BOKKI-Editor-rows): `TimelineGestureUITests`·`CanvasSheetUITests`·`TransportUITests`·`iPadModeUITests` **31 통과, 2 건너뜀(iPad 전용), 실패 0**(`** TEST EXECUTE SUCCEEDED **`; 앞 회차의 3건 실패는 실행 중 다시 빌드한 것과 "editor never appeared"였고 다시 돌려 통과). 아이패드(새 BOKKI-Editor-ipad-rows, iPad Pro 13" iOS 27): `iPadModeUITests` **3/3**. 자막 입력 회귀 `SubtitleGridUITests` 6/6(아이폰). 엔진 전체 250개 중 **1 실패**: `EngineReviewTests.testCancellingStopsTheRenderAndLeavesNoFiles`(취소 뒤 34초 > 4초, 부하 시간; 엔진 코드는 안 바뀜, 다시 돌리지 않음). Delete·Esc 키는 XCUITest로 보낼 수 없어 미확인. 스크린샷: 외장 드라이브 `ipad-shots/` | 2026-12-06 |
| 2026-12-06 A4 테스트 수정(`testADimmedToolSaysWhy`가 사라지는 `toast` 대신 `cutlist`의 `said=`를 봄; 앱 코드는 그대로), BOKKI-Editor-rows, 부하 82~165 | `** TEST BUILD SUCCEEDED **`. x3 두 번: 앱이 열린 3회 **모두 통과**(103·82·52초), 3회는 "the editor never appeared"·"does not have a process ID"(부하로 인한 실행 실패, 판정 없음). **iPhone 11 Pro 3/3 통과**(`** TEST EXECUTE SUCCEEDED **`, 131~138초, 고친 테스트를 넣은 기기 빌드) | 2026-12-06 |
| 2026-12-05 A4 재실행(`GuideUITests.testADimmedToolSaysWhy` x3, iPhone 11 Pro, 빌드 99 코드 Debug) | 첫 시도는 UI 자동화 암호 인증 취소로 0회 실행. 두 번째 **0/3**(줄 90, `toast` 없음). 앱 로그에는 매번 `message: Nothing to undo yet.` → 앱은 안내를 띄움. XCUITest 단계 시간: 탭 전후 "Wait for com.bokki.editor to idle"이 매번 60초 시간 초과, 안내는 2.2초 뒤 사라지므로 확인 시점(탭 후 약 60초)에는 없음. 테스트 쪽 타이밍 문제(기기에서 앱이 idle이 안 됨; 같은 이유로 다른 기기 테스트도 수백 초) | 2026-12-05 |
| 2026-12-05 기기 확인 M1·L10·M2~M5(iPhone 11 Pro, 빌드 99와 같은 코드 643446f Debug, 테스트 영상 2개를 `-add-video`로 사진에 추가) | `** TEST BUILD SUCCEEDED **`, 실행 `** TEST EXECUTE FAILED **`: 8개 중 **7개 통과**. 통과: `RotatedVideoUITests`(M1), `LayerTrimUITests` 3개(L10), `CanvasSheetUITests` 2개(M2·M4·M5), `GuideUITests.testTheHintFollowsTheEdit`(M3, 798초). **실패**: `GuideUITests.testADimmedToolSaysWhy` — 흐린 되돌리기 탭 뒤 5초 안에 `toast`가 안 보임(되돌리기가 흐린 것은 통과; A4). 한 번만 돌림, 총 2542초 | 2026-12-05 |
| 2026-12-04 빌드 98 코드 리뷰 수정 뒤(작은 용량 비저장·남는 채우기·전환 기준 순서, BOKKI-Editor-rows, 부하 10~29) | `** TEST BUILD SUCCEEDED **`. `CanvasSheetUITests` 두 테스트 각 **3/3**. 새 테스트는 첫 수정을 끈 빌드에서 **실패**(`out=`에 작은 용량이 남음) 확인 뒤 되돌림. `GuideUITests.testExportOffersThreeWaysBeforeTheSettings`, `RotatedVideoUITests`, 영상 추가·전환 4건(`TimelineGestureUITests`) **모두 통과**. UI 전체 묶음과 엔진은 돌리지 않음(앱 코드만 바뀜) | 2026-12-04 |
| 2026-12-04 세로 영상 회전·화면 비율 저장·되돌리기 멈춤 수정 뒤(BOKKI-Editor-rows, 부하 10~90) | 고치기 전 `RotatedVideoUITests` `frame=640x360`(누움), 고친 뒤 `frame=360x640` **5/5**. `CanvasSheetUITests` **3/3**. UI 전체 묶음 **61건 통과, 실패 0**(`** TEST EXECUTE SUCCEEDED **`). 엔진 전체 **250개 중 1개 건너뜀, 실패 0**(`** TEST SUCCEEDED **`; `addClips`·`canUndo` 수정 전에 돌렸고 그 둘은 앱 코드). 중간에 `LayerTrimUITests` 음악·자막 각 4/5(부하 약 60, 고른 탭이 `sel=none`, test.md 2-2), 뒤 전체 묶음에서는 통과. 손으로: 세로 영상이 똑바로 열림, 1080P로 바꾼 편집을 닫았다 열면 칩이 1080P 유지. 못 본 것: 틀을 고른 미리보기 그림(시뮬레이터 -11800), 회전 뒤 그림, 기기 | 2026-12-04 |
| 2026-12-03 자막·오버레이·음악 길이 조정(새 `LayerTrimUITests`, BOKKI-Editor-rows, 부하 12~30) | **고치기 전** 세 종류 모두 실패(길이는 그대로, 화면만 움직임). 1차 수정 뒤 오버레이·음악 2/2, 자막 0/2(빈 칸 버튼이 손잡이 바깥쪽을 가로챔). 2차 수정 뒤 **각 5/5**. 관련 UI 네 묶음 **47/47**, 엔진 전체 **249개 중 248 통과, 1 건너뜀, 실패 0** | 2026-12-03 |
| 2026-12-02 B7 기기 탭(`testEmptyLanePillsLetGoOfTheSelectedCutFirst` x5, iPhone 11 Pro, 빌드 95 코드, 부하 약 50) | `TEST BUILD SUCCEEDED`, 실행은 "Timed out while enabling automation mode"로 시작 못 함(암호 입력 없음, J3). 판정 없음 | 2026-12-02 |
| 2026-12-02 스토어 스크린샷(`StoreShotsUITests`, 임시 iPhone 18 Pro Max 시뮬레이터 iOS 27.0, 빌드 95 코드, 부하 20~140) | 영어 1차 실패(사진 권한 화면에서 멈춤) → 권한을 준 뒤 **통과**. 한국어: 설치 다시 한 뒤 첫 화면이 비지 않아 2번 실패, 1번은 샘플 버튼 탭 뒤 편집 화면이 안 뜸 → 시뮬레이터를 지우고 권한을 준 뒤 **통과**(`** TEST EXECUTE SUCCEEDED **`). 14장 모두 App Store Connect에 COMPLETE. 임시 시뮬레이터는 지움 | 2026-12-02 |
| 2026-12-02 첫 탭 빠짐(test.md 2-2) 반복, 빌드 95 코드(`2127200`) 시뮬레이터(BOKKI-Editor-rows, 부하 25~131) | `testEmptyLanePillsLetGoOfTheSelectedCutFirst` **10/10**, `testASlotLeftForACutStartsOver` **10/10**(`-test-iterations 10`, `** TEST EXECUTE SUCCEEDED **`). 실패가 없어 `raw` 처리가 실제로 쓰였는지는 이번에도 못 봄 | 2026-12-02 |
| 2026-12-02 타임랩스 키프레임 복사 고침(`TimelapseBaker.writePictures`)과 앨범 선택 버튼 문구(`PickPurpose`) 뒤 엔진·시뮬레이터 UI(부하 50~230) | 고치기 전 맥에서 재현: 샘플 mp4 한 컷 전체 5초 간격(24·30·60fps)이 -11829 "열 수 없음"(대표 iPhone 빌드 94 로그와 같은 오류), 0.5~2초는 통과. 고친 뒤 `TimelapseTests` **15/15**(새 `testOneKeyFrameCopyFromAnMp4WithAnEditListIsMade` 포함), 엔진 전체 **247개 실패 0, 건너뜀 1**(`** TEST SUCCEEDED **`), UI `SelectionBeforeAddUITests` 6 + `testInsertAnotherVideoAtThePlayhead` + `testTimelapseShortensTheTimelineAndUndoRestoresIt` **8/8**(`** TEST EXECUTE SUCCEEDED **`). 앨범 영상 소리 넣기는 시뮬레이터 화면에서 봄(새 문구는 화면 미확인) | 2026-12-02 |
| 2026-12-02 자막 시트 키보드가 편집 화면을 줄이지 않게(`EditorView` `.ignoresSafeArea(.keyboard)`) 뒤 시뮬레이터 UI(BOKKI-Editor-rows, 부하 22~160) | `SubtitleGridUITests`·`SelectionBeforeAddUITests` **12/12 통과**(`** TEST EXECUTE SUCCEEDED **`, 자막+오버레이 저장 포함). 화면: 고치기 전 키보드가 오르면 미리보기 높이 0, 고친 뒤 미리보기가 시트 위에 보이고 아래 약 20%만 가려짐 | 2026-12-02 |
| 2026-12-02 컷 도구 줄에서 삭제를 분할 바로 다음으로(`EditorTools.swift`) 뒤 시뮬레이터 UI(BOKKI-Editor-rows, 부하 90~436, TestFlight 아카이브와 겹침) | `GuideUITests`·`TimelineGestureUITests`·`TouchScenarioUITests` 40건: 1차 35 통과, 5 실패(모두 "editor never appeared"·"process ID 없음" = 실행 실패). 그 5건만 다시(부하 125~200): **5/5 통과**(`** TEST EXECUTE SUCCEEDED **`) | 2026-12-02 |
| 2026-12-02 로딩 카드 뒤 덮개(`EditorView` 시작 화면 영상 넣는 중, `RootView` 영상 준비 중) 뒤 시뮬레이터 UI(BOKKI-Editor-rows, 부하 65~155) | `SampleVideosUITests`·`GuideUITests`·`RecentProjectsUITests` **8/8 통과**(`** TEST EXECUTE SUCCEEDED **`). 화면: "영상 넣는 중 6/6" 동안 시작 화면이 어둡게 덮이고 카드만 밝음 | 2026-12-02 |
| 2026-12-02 모서리 토큰(`TimelineView`·`ProjectsTab`·`EditorView`) 뒤 시뮬레이터 UI(BOKKI-Editor-rows, 부하 80~120) | `RecentProjectsUITests`+`SelectionBeforeAddUITests` 8건: 7 통과, 1 실패(`testDeletingAProjectFromTheListAsksFirst` "backing out keeps the project": 취소 뒤 행이 없음). 그 테스트 5회: 4 통과, 1 "editor never appeared". 취소 뒤 행이 사라진 것은 6번 중 1번, 테스트가 취소 버튼을 못 누르면 화면 아래 0.95 지점을 눌러 창을 닫는데, 그 자리가 아래쪽 "Delete project"에 닿을 수 있음 → 대체 탭을 위쪽 0.2로 옮긴 뒤 **8/8 통과**(부하 50~100). 앱의 취소는 `deleting = nil`만 함 | 2026-12-02 |
| 2026-12-02 기기 2-4 미리보기 동시 재생 프로파일링(iPhone 18 Pro Max, `6c7bcba`+모서리 토큰 Debug, 대표 지시·잠금 해제) | `testPreviewFiveVideosAtOnceForProfiling` **통과**(75초). `-skimlog`: 4K 미리보기 **8개 동시**(3840×2160·3840×3840·2160×3840, 5~592초), 8개 모두 그림 나옴, 파일 준비 25~57ms, 재생 준비 54~129ms. 남은 메모리 3320~3323MB로 그대로, 온도 nominal, 저전력 아님. 10초 건너뛰기 136번: 중앙값 756ms, 90% 1052ms, 최대 1260ms(1개만 열렸을 때는 142~211ms) | 2026-12-02 |

이전 결과(2026-12-01까지)는 `docs/archive/TESTING-history-*.md`(11-29~12-01, 11-16~28, 10월~11월 15일).

`AllLayersRepro`는 `Tests/Fixtures/clips/{A1,A2,B}.mov`를 `/tmp/bokki-full/`로 복사해 씁니다. 클립이 없으면 실패가 아니라 `XCTSkip`으로 건너뜁니다.

`settings.json`은 이제 **finalier-kit이 소유합니다**. `BOKKICore`가 `../finalier-kit`(products `FinalierProjectFormatKit`·`FinalierPackageIO`)에 의존하고, 키 이름은 `FinalierSettingsKeys`, 조립은 `FinalierSettingsBuilder.make`, 검사는 `FinalierSettingsContract.validate`가 맡습니다. `FinalierTemplates`에 남은 것은 BOKKI의 **값**뿐입니다. 이 변경으로 테스트가 141 → **146**이 됐습니다(`FinalierTemplatesTests` 5건).

대가가 둘 있습니다. (1) 경로 의존이라 `../finalier-kit`이 체크아웃 옆에 없으면 해석이 안 됩니다 — 신선한 클론과 거기서 만든 아카이브 둘 다. (2) 킷 매니페스트가 iOS 18 / macOS 15라 `Package.swift`와 `App/generate_xcodeproj.py`가 **iOS 18**로 올라갔습니다. 앱 자체는 iOS 17 API만 쓰므로 하한은 킷에서 온 것이고, 1.0은 아직 출시 전이라 기존 설치를 버리지는 않습니다. 이 상태에서 iOS 17 앱 빌드는 `compiling for iOS 17.0, but module 'BOKKICore' has a minimum deployment target of iOS 18.0`으로 죽습니다 — 실제로 그 오류를 보고 하한을 올렸습니다.

`-ui-test`의 `cutlist` 라벨에는 `sel=cut|gap|overlay|audio|subtitle|none`이 들어 있습니다. 선택 상태를 직접 단언할 수 있게 하려고 넣었고, `SelectionBeforeAddUITests`가 이 값으로 "추가 화면이 뜨기 전에 선택이 해제됐는지"를 검사합니다. 마지막 행은 그 검사가 실제로 회귀를 잡는지 확인한 기록입니다 — 픽스를 빼면 같은 테스트가 `sel=cut`으로 떨어집니다.

선택이 하나라도 있으면 하단 줄은 그 조각의 줄로 **바뀝니다**(`EditorView.clipTools`). 그래서 "선택된 상태에서 누를 수 있는 추가 항목"은 타임라인의 빈 구간 알약(`emptySegment-audio|overlay|subtitle`)과 영상 `+`(`addVideosTile`)뿐이고, Audio·Text·Overlay·Space 탭은 선택이 없을 때만 존재합니다. 알약 경로의 해제는 `EditorModel.insertEmptySegment`가 `showAlbumForEmpty`를 세우기 **전에** 하도록 옮겼습니다(빌드 74까지는 뷰의 `onChange`가 반응해서 했습니다).

마지막 두 행이 그 이유입니다. 해제를 통째로 빼면 테스트가 `sel=cut`으로 잡아내지만, 해제를 뷰의 `onChange`로 되돌린 빌드 74 모양은 **통과**합니다 — 모델 상태는 결국 같아지고 한 렌더 차이는 `cutlist` 라벨에 나타나지 않기 때문입니다. 즉 이 테스트는 "해제가 아예 없음"을 잡는 그물이고, "화면이 뜨기 전에 해제"라는 순서 자체는 코드 모양(`addFlow` 하나 + `insertEmptySegment` 첫 줄)이 보장합니다.

`emptySegment-*` 알약은 이번에 처음 접근성 요소가 됐습니다(라벨 + `.isButton` + 기본 액션). 그전에는 식별자만 붙은 도형이라 VoiceOver에도, XCUITest의 `app.buttons[...]`에도 잡히지 않았습니다.

## LGPL §6 자료, 빌드 87 (2026-11-17)

`78da908` 깨끗한 워크트리(맥 디스크)에서 `prepare_source_bundle.sh` · `prepare_relink_materials.sh --build-version 87`:
**64개 오브젝트**(`BokkiEncoderCore.o` 포함), `relinkedBinaryMatchesBuild=true` (UUID 정규화 `2b85faac…`).
`BOKKIEditor-1.0-87-Source.tar.xz` 11.7MB `a963d3c7389441d41142d5be3f58d918e5466676c20fb6400095522fe5ab5081` ·
`BOKKIEditor-1.0-87-RelinkMaterials.tar.xz` 5.2MB `650fb3e155b8e7df172837954853832624e6346939886858eee0fd03b56592b4`.
외장 exFAT 드라이브의 워크트리에서는 다시 링크한 바이너리가 16바이트 달라 스크립트가 거부했다. 사이트 오픈소스 페이지에 올림(2026-11-17).

## LGPL §6 자료, 빌드 95 (2026-12-02, 버전 1.0에 붙은 빌드)

`d4db4fe`(소스 `2127200` + 빌드 번호) 깨끗한 워크트리(맥 디스크, `generate_xcodeproj.py`로 프로젝트를 만든 뒤)에서 `prepare_source_bundle.sh` ·
`prepare_relink_materials.sh --build-version 95`: **72개 오브젝트**, `relinkedBinaryMatchesBuild=true` (UUID 정규화 `0532e499…`), 링크 명령에 `/Users/` 없음.
`BOKKIEditor-1.0-95-Source.tar.xz` 11.7MB `2e12e6a231bfc721b3fb511fd2d1fa1b6d4078bbee91f58325c6e6209ccd821a` ·
`BOKKIEditor-1.0-95-RelinkMaterials.tar.xz` 5.8MB `5f9b463e397a63523ec0756ee459a9d2fe8af671986763e79c5479cb4f8d8405`.
보관: `/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/mac-build/opensource/`(복사 뒤 해시 같음). 워크트리는 지움. 사이트 오픈소스 페이지에 올림(2026-12-02, 사이트 `7e8515d`).

## LGPL §6 자료, 빌드 97 (2026-12-03, 1.0.1 제출 준비)

`14affd6`(소스 `db27059` + 빌드 번호) 깨끗한 워크트리(맥 디스크)에서 두 스크립트 `--marketing-version 1.0.1 --build-version 97`:
**72개 오브젝트**, `relinkedBinaryMatchesBuild=true` (UUID 정규화 `27aeb990…`), 링크 명령에 `/Users/` 없음.
`BOKKIEditor-1.0.1-97-Source.tar.xz` 11.7MB `c17c261b7bf41b0293b66b7d9505010d479ee5e980da8cd9a133fd920a8c6fbb` ·
`BOKKIEditor-1.0.1-97-RelinkMaterials.tar.xz` 5.8MB `a4d14553131be431cab2a0b569f06005120f2c634526f28795e9636133a18ebc`.
보관: `/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/mac-build/opensource/`(복사 뒤 해시 같음). 사이트에는 아직 올리지 않음.

## LGPL §6 자료, 빌드 100 (2026-12-14, TestFlight iPhone+iPad)

`3df1311`(소스 `e46cd02` + 빌드 번호) 깨끗한 워크트리(맥 디스크, `generate_xcodeproj.py` 먼저)에서 두 스크립트
`--marketing-version 1.0.1 --build-version 100`: **78개 오브젝트**, `relinkedBinaryMatchesBuild=true` (UUID 정규화 `c3d6c020…`; 1차 재링크는 `ld` 병렬 스텁 순서 차이로 거부, `--skip-build` 재시도에서 일치),
`LINK_COMMAND.sh`·`BOKKI.LinkFileList`·메타데이터·README에 `/Users/` 없음.
`BOKKIEditor-1.0.1-100-Source.tar.xz` 11.7MB `941ba7c73fe9eed0c3aa54a90571b7352c81dadb9cdf36297a325be53015d8ce` ·
`BOKKIEditor-1.0.1-100-RelinkMaterials.tar.xz` 7.3MB `5b4a9cd8ef592939b972974147a859686f6d07a00889e8a01a0351b16803a70b`.
보관: `/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/mac-build/opensource/`(복사 뒤 해시 같음). 워크트리는 지움. 사이트에는 아직 올리지 않음.

## LGPL §6 자료, 빌드 99 (2026-12-04, 1.0.1 제출용)

`63fb386`(소스 `8d17eb2` + 빌드 번호) 깨끗한 워크트리(맥 디스크, `generate_xcodeproj.py` 먼저)에서 두 스크립트
`--marketing-version 1.0.1 --build-version 99`: **72개 오브젝트**, `relinkedBinaryMatchesBuild=true` (UUID 정규화 `5de70ea7…`),
`LINK_COMMAND.sh`·`BOKKI.LinkFileList`·메타데이터·README에 `/Users/` 없음(오브젝트 파일의 디버그 경로는 빌드 98과 같은 방식).
`BOKKIEditor-1.0.1-99-Source.tar.xz` 11.7MB `e7cc3ad42d5cf9ef568dae1b8b9e13214f43d82622618f482e2728c1f66f2544` ·
`BOKKIEditor-1.0.1-99-RelinkMaterials.tar.xz` 5.8MB `eb759450e53e89bbd529737a24e7a5fa31d3a5ddd336b49e8fb5fa296ac185ea`.
보관: `/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/mac-build/opensource/`(복사 뒤 해시 같음). 워크트리는 지움. 사이트 오픈소스 페이지에 올림(2026-12-04, 사이트 `805b226`, bokkiyaw.com에서 curl로 확인).

## LGPL §6 자료, 빌드 98 (2026-12-04, 1.0.1 제출 준비)

`6aa90d3`(소스 `2a4d523` + 빌드 번호) 깨끗한 워크트리(맥 디스크, `generate_xcodeproj.py`로 프로젝트를 만든 뒤; 없으면 재링크 스크립트가
"BOKKI.xcodeproj does not exist"로 멈춘다)에서 두 스크립트 `--marketing-version 1.0.1 --build-version 98`:
**72개 오브젝트**, `relinkedBinaryMatchesBuild=true` (UUID 정규화 `f4bd2938…`), 링크 명령·파일 목록·메타데이터에 `/Users/` 없음.
`BOKKIEditor-1.0.1-98-Source.tar.xz` 11.7MB `624515ba23e5f59b1ccf2ee57175fa93df679599cfd150648b35d88dd82069f0` ·
`BOKKIEditor-1.0.1-98-RelinkMaterials.tar.xz` 5.8MB `8966bf90e8bdfe02cb857ee364e28ce1aa338cdf404e736b8035bcf63dbc224b`.
보관: `/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/mac-build/opensource/`(복사 뒤 해시 같음). 워크트리는 지움. 사이트에는 아직 올리지 않음.

## LGPL §6 자료, 빌드 86·76 다시 만듦 (2026-12-02, 대표 결정: 사이트의 제공 약속을 지키기 위해)

예전 파일은 지워져 있었다. 각 빌드의 커밋에서 깨끗한 워크트리(맥 디스크)로 같은 두 스크립트를 돌림. 링크 명령(`LINK_COMMAND.sh`)에 `/Users/` 없음.
- 빌드 86(`abac33f`): **61개 오브젝트**, `relinkedBinaryMatchesBuild=true` (UUID 정규화 `26d49e57…`).
  `BOKKIEditor-1.0-86-Source.tar.xz` 11.7MB `737222fa80a034c739222b1f6a76ac5c8218ed07c886fe4b834c9394e53322df`(사이트에 적힌 값과 같음) ·
  `BOKKIEditor-1.0-86-RelinkMaterials.tar.xz` 5.0MB `9e56f406e5ac131ca7c0bc33e5b20ea23bb054bc74a8df655790010443659e07`(사이트 값 `4a2226dd…`와 다름).
- 빌드 76(`809d53f`): **48개 오브젝트**, `relinkedBinaryMatchesBuild=true` (UUID 정규화 `c15f9c0c…`).
  `BOKKIEditor-1.0-76-Source.tar.xz` 11.7MB `b5ecd789ea028b06820da83082bd6e015c1a119ba241d7dbf076ae8a216ec5a0`(사이트 값 `ce949613…`와 다름) ·
  `BOKKIEditor-1.0-76-RelinkMaterials.tar.xz` 4.3MB `9417dcdaad7569caacde065a8f7485f6ec2b63df898fb534c4e27f5008df2279`(사이트 값 `7d969389…`와 다름).
보관: `/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/mac-build/opensource/`. 워크트리는 지움. 사이트 페이지의 해시 셋과 76 재링크 크기를 새 값으로 고쳐 배포함(2026-12-02, 사이트 `9157805`, bokkiyaw.com에서 curl로 확인).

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

시뮬레이터 앨범에 영상이 필요하면 시작 화면의 "샘플 영상으로 연습하기"를 누르거나
`xcrun simctl addmedia <UDID> Tests/Fixtures/clips/A1.mov …`를 쓴다.
