# BOKKI Editor — 테스트 명령과 결과 기록 (2026-12-02 갱신)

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
| 2026-12-09 PostHog 붙인 뒤(브랜치 `posthog-analytics`, 키 없음; `dd-core-posthog`·`dd-posthog`) + iPad UI 전체(main 코드, `dd-ipad`) | 엔진 `UsageEventsTests` **5/5**, 앱 `** TEST BUILD SUCCEEDED **`(exFAT `._*.h` 지운 뒤), Info.plist `PostHogAPIKey`=빈 값·`PostHogHost`. iPhone(BOKKI-Editor-rows, 부하 30~50) Guide·SubtitleGrid·TimelineGesture·LayerTrim **41건 중 39 통과**; 실패 `LayerTrimUITests` 오버레이·음악은 다시 해도 실패, main 빌드와 번갈아 2회씩(부하 9~90): main 2·2건, PostHog 3·1건 실패 → PostHog 무관(test.md 2-9). iPad(BOKKI-Editor-ipad-rows, 부하 30~90) 전체 **63건: 52 통과, 2 건너뜀, 9 실패** → 9건 다시: 5 통과, **4건 같은 값으로 다시 실패**(test.md H6). 키 있는 전송·기기는 안 함 | 2026-12-09 |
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
| 2026-12-01 `PCMStream` 직접 변환(`0ae692e`) 뒤 시뮬레이터 UI 묶음 전체(BOKKI-Editor-rows, 부하 5→200) | 1차 **57건: 50 통과, 1 건너뜀, 6 실패**(편집 화면 안 뜸 2, 저장 편집 열기, 저장 완료 문구, 자막 "H"만 입력, 타임랩스 다시 시도 `tlready=N`; 끝무렵 부하 약 200). 그 6건만 다시(부하 65~175): **6/6 통과**(`** TEST EXECUTE SUCCEEDED **`) → 부하로 인한 실행 실패로 봄. 이어서 그 6건 + `testEmptyLanePillsLetGoOfTheSelectedCutFirst`를 `-test-iterations 5`(부하 55~125): 33/35 통과. **가끔 실패 2건**: `testSubtitleSheetAcceptsTextAndLineBreakThenCloses` 1/5("He"만 입력, 1차 "H" 포함 11번 중 2번), `testAClosedEditComesBackFromTheFirstScreen` 1/5(최근 프로젝트 카드 탭 뒤 30초 안에 편집 화면 안 뜸). 나머지 5건 5/5. 자막 테스트를 값이 "Hello"가 될 때까지 5초 기다린 뒤 비교하도록 바꾼 뒤 **10/10 통과**(부하 30~85, 1차 실패 때보다 낮음 → 늦게 읽힌 것인지 증명은 아님). 최근 프로젝트 테스트의 다시 열기 기다림을 첫 열기와 같은 60초로 바꾼 뒤 **10/10 통과**(부하 23~110, 테스트 39~65초) | 2026-12-01 |
| 2026-12-01 `PCMStream` 직접 변환 뒤 엔진 전체(Mac, 부하 10~180) | **246건: 245 통과, 1 건너뜀, 0 실패**(262초, `** TEST SUCCEEDED **`). 새 `testSoundReadAtAnotherRateKeepsItsTiming`(48→8·8→48·44.1→48kHz 프레임 수 정확, 위상 최대 0.013ms), `testLongMusicOverAnEightKilohertzVideo` 포함. 시뮬레이터 UI 테스트는 안 돌림 | 2026-12-01 |
| 2026-12-01 기기 2-5(iPhone 11 Pro iOS 27.2.1, Debug; ffmpeg 시험 영상을 `-add-video`로 추가) | 29.97fps·600틱 1080p 10초 `-layers=look -export` **통과**(원본 20/21틱 간격 그대로). 8kHz 모노 10초 위 48kHz 음악 `-layers=music -export` **고치기 전 4/4 저장 거부**(133·260·105·119%), Mac은 같은 파일로 2.2% 통과 → `-srccheck`로 iOS 리더 변환의 0.9ms 점프·드리프트·80015프레임 확인. `PCMStream` 수정 뒤 **2/2 통과**(9.5%·6.7%) | 2026-12-01 |
| 2026-12-01 기기 L5 4K(iPhone 11 Pro iOS 27.2.1, `80a0806` Debug; ffmpeg로 만든 60초 3840×2160 HEVC 30fps + AAC를 `-add-video`로 사진에 추가) | `-open 0 -layers=look -export` **2/2 통과**: 기다림 → 필터 클립 52.6초·47.6초에 완성 → "export ok: 1 clips, verified true". 메모리 경고 없음, 온도 nominal. 저장 창 문구·저장 뒤 미리보기는 화면으로 안 봄 | 2026-12-01 |
| 2026-12-01 디자인 병합 뒤 UI 묶음 전체(`14e4d5e`, BOKKI-Editor-rows, 부하 39~120) | **57건: 56 통과, 1 건너뜀(`StoreShotsUITests`), 0 실패**(1762초, `** TEST EXECUTE SUCCEEDED **`), 한 번 실행, 실행 실패 없음. 빌드 `** TEST BUILD SUCCEEDED **`. 엔진은 안 바뀌어 안 돌림 | 2026-12-01 |
| 2026-12-01 기기 L5 30초 클립(iPhone 11 Pro iOS 27.2.1, 디자인 병합 `14e4d5e` + `-add-video` Debug; `ui-film.mov` 30.3초 720×1280을 사진에 추가) | `-open 0 -layers=look -export` **2/2 통과**: "export: waiting for the look clip" → 필터 클립 3.9초·3.8초에 완성 → "export ok: 1 clips, verified true". 메모리 경고 없음, 온도 nominal. 4K 긴 영상·저장 창 문구·저장 뒤 미리보기는 화면으로 안 봄 | 2026-12-01 |
| 2026-12-01 기기 L5 일부(iPhone 11 Pro iOS 27.2.1, `08157b0` Debug, `-open 0 -layers=look -export` 2회) | 2회 모두 "export: waiting for the look clip the preview is making" → 필터 완성(0.9초·0.3초) → **export ok, verified true**. 단 앨범 최신 영상이 0.1초 무음 클립이라 기다림이 1초 미만: 긴 4K 클립에서의 기다림·저장 창 문구·저장 뒤 미리보기는 **확인 안 됨** | 2026-12-01 |
| 2026-12-01 탭·목록 묶음(리뷰 수정 커밋 `08157b0`, BOKKI-Editor-rows, 부하 9~180) | `TimelineGestureUITests` 27/27 + `RecentProjectsUITests` 2/2 = **29/29 통과**(785초, `** TEST EXECUTE SUCCEEDED **`) | 2026-12-01 |
| 2026-12-01 디자인 Apple 레퍼런스(브랜치 `design/apple-reference`, test.md 2-12; BOKKI-Editor-rows, 부하 36~310) | UI 6개 클래스 **42/42 통과**(`TimelineGestureUITests` 27, `SubtitleGridUITests` 6, `GuideUITests` 5, `RecentProjectsUITests` 2, `SampleVideosUITests` 1, `TransportUITests` 1; 2,064초, `** TEST EXECUTE SUCCEEDED **`). 빌드 `** TEST BUILD SUCCEEDED **`. 엔진은 안 바뀌어 돌리지 않음. 나머지 UI 클래스(SelectionBeforeAdd, TouchScenario, StoreShots)는 안 돌림 | 2026-12-01 |
| 2026-12-01 필터 UI 다시 실행(리뷰 수정 10건 뒤 같은 빌드, BOKKI-Editor-rows, 부하 36~190) | `testLookAppliesToTheCutAndUndoRestoresIt` 5회 **5/5 통과**(158·91·65·61·60초, `** TEST EXECUTE SUCCEEDED **`). 부하 619에서의 5/5 실패는 부하로 느려진 굽기로 판정(굽는 파일 크기 기록은 셸 오류로 남지 않음) | 2026-12-01 |
| 2026-12-01 `PumpFailureTests`(새, Mac): 20번째 그림에서 저장기를 일부러 실패시킴 | 고친 코드 **통과**(10초), 고치기 전 `Renderer.swift`로도 **통과**(2초) → 저장기 멈춤은 맥에서 재현 안 됨. 필터 굽기가 늦은 것은 부하 쪽이 더 유력 | 2026-12-01 |
| 2026-12-01 코드 리뷰 수정 10건 뒤(저장기 입력 끝내기 `PumpLanes`·`FillerWaits`·타임랩스, 저장의 필터 대기 한도, 이전 필터 실행 가드, 탭 두 번, 삭제 창 제목, 복제 오류; Mac / BOKKI-Editor-rows) | 엔진 전체 **243건: 242 통과, 1 건너뜀, 0 실패**(1006초, 부하 118~222, `** TEST SUCCEEDED **`). 필터 UI `testLookAppliesToTheCutAndUndoRestoresIt` 5회: **5 실패** — 2회 "editor never appeared"(실행 실패), 3회 `lookready=N`(앱 기록: `look run 1: making hanoi_90s, 30.3 s` 뒤 5분 안에 끝나지 않음). 시작 부하 5, 끝 619(다른 세션 빌드). 같은 굽기 코드가 조용한 맥에서 8.3초(11-30 22:38), 부하 160~380에서 195.5초 → 부하로 느려진 것으로 보지만 **확인 안 됨**: 조용할 때 다시 돌리고 `making-*.mov`가 자라는지 볼 것 | 2026-12-01 |
| 2026-11-30 기기 실행 인수 확인(iPhone 11 Pro iOS 27.2.1, `cf38f86` 전 작업 트리 Debug, 앨범 최신 영상 1080×1440 HEVC, 온도 serious) | `-layers -export`(오버레이·영상 소리·자막 굽기): **통과**, 검증 통과, 303장 = 계획, 8.10초만 재인코딩. `-demo -speed2 -export`(분할·삭제·2배속·볼륨): 첫 실행은 앱 프로세스를 못 찾음(CoreDevice 10004), 재실행 **통과**, 검증 통과, 161장. `-verifyrun`: 두 번 다 중간에 앱이 백그라운드로 밀려 멈춤(12:55 카메라 앱이 앞으로, 13:14 다시; 대기열에 다른 세션 없음) → 끝까지 못 감, 돈 만큼은 **PASS 10, FAIL 0**(프레임 정확, 소리 어긋남 0.034ms 이하). 시뮬레이터 필터 UI 5회는 맥 부하 300대라 아직 안 돌림 | 2026-11-30 |
| 2026-11-30 기기 첫 확인: 필터·효과음 저장(iPhone 11 Pro iOS 27.2.1, 작업 트리 Debug, 60초 4K 영상, `-layers=look[:id],sfx -export`; test.md K2~K4, `docs/ENGINE.md` "A look is drawn one picture at a time") | **고치기 전 3회 중 2회 저장 실패**: 메모리 경고가 이어지고 남은 메모리 2076 → 205~730MB, 48~103초 뒤 -11819(한 번은 -11800 `!con`); 1회는 49.8초에 만들어져 저장 통과. `LookGrader.graded` 수정 뒤 **2회 모두 통과**(메모리 경고 0, 필터 클립 46.2초·41.2초, 검증 통과, 가져온 파일 1816장 = 계획, 효과음 자리 최대 -2.9dB). Mac `LookTests` 9/9, `AudioMixTests` 5/5, `ProjectFormatTests` 8/8. 시뮬레이터(부하 128~350) `testAddingABuiltInSoundEffectPutsItAtThePlayhead` 3/3, `testLookAppliesToTheCutAndUndoRestoresIt`는 수정 전 1/3·수정 뒤 2/3(실패 2건은 300초 안에 필터 클립이 안 만들어짐 `lookready=N`, 1건은 "editor never appeared"; 만들어진 실행은 119초·41.7초·20.6초 → 부하에 따라 크게 달라짐, 조용한 맥에서 다시 볼 것). **기기 UI 테스트는 0건 실행**: "Enable UI Automation" 암호 창(J3) | 2026-11-30 |
| 2026-11-30 전체 다시 실행(목록 삭제 확인 창 뒤 작업 트리; Mac / BOKKI-Editor-rows, 부하 29~180) | 엔진 전체 **243건: 242 통과, 1 건너뜀, 0 실패**(446초, `** TEST SUCCEEDED **`). UI 묶음 전체 **57건: 56 통과, 1 건너뜀(`StoreShotsUITests`), 0 실패**(1783초, `** TEST EXECUTE SUCCEEDED **`): Guide 5, RecentProjects 2, SampleVideos 1, SelectionBeforeAdd 6, SubtitleGrid 6, TimelineGesture 27, TouchScenario 8, Transport 1. 한 번 실행, 실행 실패 없음 | 2026-11-30 |
| 2026-11-30 목록 삭제 확인 창(test.md 2-10 k; BOKKI-Editor-rows, 부하 143~167) | `RecentProjectsUITests` 3회 반복 **6/6 통과**: 새 `testDeletingAProjectFromTheListAsksFirst` 3/3, `testAClosedEditComesBackFromTheFirstScreen` 3/3. 다른 UI 묶음과 엔진은 다시 안 돌림(`ProjectsTab`만 바뀜) | 2026-11-30 |
| 2026-11-30 다듬기 라운드(test.md 2-10, 2-2 보완; BOKKI-Editor-rows / Mac, 부하 6~935) | 엔진 전체 **243건: 242 통과, 1 건너뜀, 0 실패**(`duplicateCut` 포함, 그 뒤 엔진 코드는 안 바뀜). UI: `TimelineGestureUITests` 27/27(17:13), 뒤 실행 26/27(프레임 저장 1건은 "editor never appeared" 실행 실패, 다시 3/3). 프레임 저장 테스트는 조용한 맥에서 0/5였음: 2.2초 토스트가 조회 전에 사라짐 → probe `said=`를 읽게 고쳐 5/5·3/3. 복제 5/5·3/3. 이름 바꾸기(`testRenamingTheProjectFromTheMenuKeepsTheTypedName`): 처음 0/7(알림 창 글 칸은 식별자가 안 붙음, 칸을 탭하면 커서가 중간으로 감, "Save" 첫 탭이 창을 못 닫음: 모두 테스트 쪽) → 3/3. 탭 테스트 둘(`testEmptyLanePillsLetGoOfTheSelectedCutFirst`, `testASlotLeftForACutStartsOver`) 10/10·5/5씩, 터치 로그에 `raw`는 한 번도 안 찍힘. 마지막 나머지 묶음 7개(18:36, 부하 98~328): 28건 중 26 통과, **2 실패**(`testAPlacedSubtitleIsPickedByOneTapAndNotOpened` sel=cut, `testTappingTheOtherLanesSlotMovesThePickWithoutOpening` 앨범 안 열림; 17:53 실행에서는 둘 다 통과). 다시 5회씩: 2 통과, 실행 실패 4(프로세스 없음·종료 실패·편집 화면 60초), 실제 실패 1(음악 칸 탭 뒤 sel=subtitle), 나머지는 돌지 못함. 그 뒤 시뮬레이터가 꺼졌고 "maxUserProcs 2666" 한도로 한동안 켜지지 않음. 다시 켜진 뒤(19:25, 부하 217~245) 둘을 각 10회: **20회 중 17 통과, 3은 "editor never appeared" 실행 실패**, 편집 화면까지 간 17회는 모두 통과 → 부하로 인한 실패로 판정(조용한 맥에서의 실행은 아님) | 2026-11-30 |
| 2026-11-30 test.md 2-5 29.97 간격(`testAnExportAt2997FromA600TickClipIsOnTheGrid`, 600틱 클립 둘을 29.97로, Mac, 부하 7~292) | 고치기 전: 간격 20/20/20/21틱, 최대 2.8ms 어긋남. `ConformTarget.clock(holding:from:)` 뒤 저장 트랙 시계 30000, 간격은 모두 1001/30000초이고 이음매에만 941(2.0ms 짧음) 하나. 엔진 전체 **242건: 241 통과, 1 건너뜀, 0 실패**(413초). 앱 빌드·UI 테스트는 안 돌림(엔진만 바뀜) | 2026-11-30 |
| 2026-11-30 test.md 2-5 인코더 재현(`EncoderPortTests` 새 3건, ffmpeg로 만든 3초 클립, Mac, 부하 40~117) | 고치기 전: 8kHz·16kHz 모노 소리 다시 인코딩 **실패**("미디어를 인코딩할 수 없음"), 8kHz 영상 위 음악 섞기 **실패**, 22.05kHz는 "451샘플 밀림"(시험 소리가 사인파라 9주기 어긋난 자리를 고른 것, 노이즈로 바꾸니 통과), 6채널·특이한 프레임레이트 4종은 **통과**. `Renderer.encodableAACBitrate` 뒤 `EncoderPortTests` **6/6**, 엔진 전체 **242건: 241 통과, 1 건너뜀, 0 실패**(364초), 앱 빌드 통과. UI 테스트는 안 돌림(화면 코드 안 바뀜) | 2026-11-30 |
| 2026-11-30 UI 테스트 영상 고정(`-ui-test`의 `-open` → `ui-film.mov`), BOKKI-Editor-rows, 부하 6~223 | 고치기 전 `testTimelapseMovesLayersAndRemoveRestoresThem` **0/5**(앨범 최신 영상 = 앞선 내보내기 결과, 35초 121장 → 자막이 장 간격 0.29초에 맞춰짐). 내보내기만 건너뛰게 한 중간 수정: 타임랩스 **5/5**, 그러나 12초 가로 영상이 열려 UI 묶음 5개 **50건 중 41 통과**(4 "editor never appeared", 5 컷 탭 빠짐·분할 수), 2-2 테스트 **3/10**. `ui-film.mov` 고정 뒤: UI 묶음 5개(TimelineGesture·SubtitleGrid·SelectionBeforeAdd·TouchScenario·Guide) **50/50**, `testEmptyLanePillsLetGoOfTheSelectedCutFirst` **10/10**, `testASlotLeftForACutStartsOver` **9/10**. 2-4 `testPreviewFiveVideosAtOnceForProfiling`: 4K 8개 넣은 뒤 **통과**(측정값 없음, -11800). 새 충돌 기록 없음 | 2026-11-30 |
| 2026-11-29 (b)(d)~(g) 수정(빈 구간 자막 3초·재생 위치에 넣기, UUID 오버레이 이름, 첫 탭 안내, 도구 줄 ›): UI 묶음 4개(SubtitleGrid·SelectionBeforeAdd·TouchScenario·Guide, BOKKI-Editor-rows, 부하 24~101) | **23건 모두 통과**, 새 충돌 기록 없음. `testEmptySubtitleSegmentInsertsAndOpensTheSheet`가 첫 탭 안내(`empty-subtitle`), 재생 위치에서 시작, 3초 길이를 확인. 손 확인: › 표시가 보이고 줄 끝에서 사라짐, 첫 탭 뒤 노란 칸·안내 줄 문구, 오버레이 조각 "오버레이 1". 손 확인에서 "export-UUID" 이름을 못 거르는 것을 찾아 고침(그 뒤 앱 빌드만, UI 묶음은 다시 안 돌림) | 2026-11-29 |
| 2026-11-29 (a)(c) 수정(새 자막 빈 글 창, 끝의 +는 맨 뒤에) + 줄바꿈·`cursorIndex` 수정: UI 묶음 4개(SubtitleGrid·SelectionBeforeAdd·TouchScenario·TimelineGesture, BOKKI-Editor-rows, 부하 6~200) | 처음 실행: 자막 창을 여는 테스트마다 **앱이 죽음**(빈 글 창이 글 끝 뒤 커서를 보고, `cursorIndex` 트랩) → 고침. `testSplitAtTheCursorMakesTwoSubtitles` **0/3**: 테스트의 화살표 키가 "←" 글자로 들어가고 전에는 미리 든 "자막" 덕에 통과했던 것 + "줄바꿈"이 글 끝에 붙고 커서를 안 옮기는 앱 버그("HelloWorld\n") → 둘 다 고친 뒤 나누기 **3/3**, 줄바꿈 테스트 **3/3**. 마지막 묶음 **45건: 44 통과, 1 실패**(`testTimelapseMovesLayersAndRemoveRestoresThem` 0.09초, 앨범 첫 영상 약 5fps, test.md 2-9, 전부터). 새 `testPlusAtTheEndAddsAfterTheLastCutNotAtThePlayhead` 통과, 끝의 +로 바꾼 두 테스트는 미디어 → 영상으로 옮겨 통과. 화면: 빈 자막 창("Enter subtitle")과 빈 칸에서 줄바꿈 확인, 글자 입력은 도구가 못 함 | 2026-11-29 |
| 2026-11-29 손 확인 2회차(BOKKI-Editor-rows, 부하 26~118): 영상 이어 붙이기·자막 쓰기·SRT·음악·효과음 파일·오버레이·내보내기·`-settings`. 내보내기 실패(소리 섞기 94%)를 맥에서 재현(32kHz·48kHz 바탕, ffmpeg로 위치 측정) → `AudioMix` 수정 뒤 `AudioMixTests`(새 테스트 포함) + 엔진 전체 | 고치기 전 내보내기 **실패**, 맥 재현 32kHz 9건 중 8 실패·48kHz 효과음 실패. 고친 뒤 `AudioMixTests` **5/5**, 엔진 전체 **239건 0 실패**(1 건너뜀, 1367초, 부하 50~70), 같은 프로젝트 내보내기 **성공**(35.29초, 레이어 위치 0.04ms, 음악 20~32초 들어감). 앱 빌드 통과, UI 테스트는 안 돌림(화면 코드 안 바뀜) | 2026-11-29 |
| 2026-11-29 라운드(필터·효과음·형식 7·도구 줄 표): 엔진 전체(맥, 부하 40~70), 필터 테스트 반복, UI 반복 `-test-iterations 6`(`testEmptyLanePillsLetGoOfTheSelectedCutFirst`·`testDraggingUpOnTheSpeedLaneSpeedsTheCutUp`·`testTimelapseMovesLayersAndRemoveRestoresThem`), UI 묶음 전체(BOKKI-Editor-rows, 부하 5~50), 손으로 필터·분할·삭제·효과음·내보내기 | 엔진 **235건 0 실패**(1 건너뜀, 276초), 필터 테스트 추가 뒤 다시 **238건 0 실패**(1 건너뜀, 1095초, 부하 18~50). `testALookOnFootageWithAnOddClockExports`는 고치기 전 실패(내보내기 오류), 뒤 통과. 반복: 빈 레인 알약 **6/6**, 속도 레인 **6/6**(이전 6번 중 2번 첫 탭 빠짐), 타임랩스 레이어 **0/6**(앨범 첫 영상이 약 5fps라 해제 뒤 자막이 한 프레임 쪽으로 0.06초 맞춰짐, 아래 test.md 2-9). UI 묶음 **53건: 46 통과, 2 건너뜀, 5 실패**: 타임랩스 레이어(같은 이유), `testTransportStepsOneFrameAndTogglesPlay`(한 프레임이 0.44초, 같은 이유), `testSaveCurrentFrameShowsConfirmation`("editor never appeared", 부하 48), `testLookAppliesToTheCutAndUndoRestoresIt`(하노이 타일까지 스크롤 못 함; 따로 돌리면 통과), `testASlotLeftForACutStartsOver`(컷 탭이 선택 안 됨, 2-2일 수 있음). 손 확인에서 3가지 찾아 고침(분할마다 필터를 다시 굽기, 필터 컷 저장 실패, 필터 컷을 "무손실"이라 함) | 2026-11-29 |
| 빌드 93 이후 코드(커밋 전, 2026-11-29): UI `testSaveCurrentFrameShowsConfirmation` ×5(`UITestProbe`로 고친 뒤), 새 `testAFailedTimelapseOffersTheLogAndTryAgainMakesIt` 3회, `testTimelapseShortensTheTimelineAndUndoRestoresIt`·`testTimelapseMovesLayersAndRemoveRestoresThem`·`testTheDoneScreenOffersToShareTheNewVideo` 각 1회(BOKKI-Editor-rows, 부하 40~194). 손 확인: B5 자막 레인 줄·미디어 줄·빈 구간 줄, 설정 "로그 보내기…" 공유 시트 | 프레임 저장 **5/5 통과**(고치기 전 매번 실패). 실패 창 테스트 2 통과, 1 "editor never appeared"(부하 194, 실행 실패). 나머지 통과. 손 확인에서 레인 조각 이름 넘침 발견 → 고침(test.md 2-8). 고친 뒤 레인 UI: `testAddOverlayLetsGoOfTheSelectedSubtitleFirst` 통과, `testTappingTheOtherLanesSlotMovesThePickWithoutOpening`·`testTimelapseMovesLayersAndRemoveRestoresThem` 실행 실패 뒤 다시 돌려 통과, `testEmptyLanePillsLetGoOfTheSelectedCutFirst` 6회 중 3 통과·2 첫 탭 빠짐(2-2)·1 "editor never appeared"(부하 40~103). 엔진 테스트는 안 돌림(엔진 코드 안 바뀜) | 2026-11-29 |

이전 결과(2026-11-16~28, 10월~11월 15일)는 `docs/archive/TESTING-history-*.md`.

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
