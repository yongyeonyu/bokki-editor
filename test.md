# BOKKI Editor — 테스트 현황 (2026-10-24, 빌드 74)

## 지금 돌리는 명령

```bash
# 엔진·모델·타임라인 (138개, macOS)
cd "/Users/u_mo_c/Documents/BOKKI Editor"
xcodebuild test -scheme BOKKICore -destination 'platform=macOS' \
  -derivedDataPath build/dd OTHER_SWIFT_FLAGS="-disable-sandbox"

# 한 클래스만
xcodebuild test -scheme BOKKICore -destination 'platform=macOS' \
  -derivedDataPath build/dd OTHER_SWIFT_FLAGS="-disable-sandbox" \
  -only-testing:BOKKICoreTests/TimelineInteractionTests

# 실제 터치 (시뮬레이터 또는 기기)
cd App
xcodebuild test -project BOKKI.xcodeproj -scheme BOKKI \
  -destination 'platform=iOS Simulator,id=<UDID>' \
  -derivedDataPath ../build/dd OTHER_SWIFT_FLAGS="-disable-sandbox" \
  -only-testing:BOKKIUITests
```

- `swift test`는 이 저장소에서 **매니페스트 단계에 막힙니다**(샌드박스). `xcodebuild test`를 쓰세요.
- `-scheme BOKKICore`는 저장소에 들어 있는 공유 스킴(`.swiftpm/xcode/xcshareddata/xcschemes/`)이 test 액션을 제공합니다. 그 파일이 없으면 "not configured for the test action"으로 죽습니다.
- 종료 코드는 믿지 마세요. 샌드박스 stderr 때문에 성공해도 `failed`로 보입니다. `** TEST SUCCEEDED **` 줄이 유일한 신호입니다.

## 최근 결과

| 테스트 | 결과 | 언제 |
|---|---|---|
| 엔진 전체 (`-scheme BOKKICore`) | **141/141**, 0 failures, 66초 | 2026-10-24 |
| `EditProjectTests` (컷 편집 규칙 50건) | **50/50**, 16초 | 2026-10-24 |
| `AudioMixTests` (무음 레이어 3건) | **3/3**, 7초 | 2026-10-24 |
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

`AllLayersRepro`는 `--help/{A1,A2,B}.mov`를 `/tmp/bokki-full/`로 복사해 씁니다. 클립이 없으면 실패가 아니라 `XCTSkip`으로 건너뜁니다.

`-ui-test`의 `cutlist` 라벨에는 `sel=cut|gap|overlay|audio|subtitle|none`이 들어 있습니다. 선택 상태를 직접 단언할 수 있게 하려고 넣었고, `SelectionBeforeAddUITests`가 이 값으로 "추가 화면이 뜨기 전에 선택이 해제됐는지"를 검사합니다. 마지막 행은 그 검사가 실제로 회귀를 잡는지 확인한 기록입니다 — 픽스를 빼면 같은 테스트가 `sel=cut`으로 떨어집니다.

선택이 하나라도 있으면 하단 줄은 그 조각의 줄로 **바뀝니다**(`EditorView.clipTools`, 205행). 그래서 "선택된 상태에서 누를 수 있는 추가 항목"은 타임라인의 빈 구간 알약(`emptySegment-audio|overlay|subtitle`)과 영상 `+`(`addVideosTile`)뿐이고, Audio·Text·Overlay·Space 탭은 선택이 없을 때만 존재합니다. 알약 경로의 해제는 `EditorModel.insertEmptySegment`가 `showAlbumForEmpty`를 세우기 **전에** 하도록 옮겼습니다(빌드 74까지는 뷰의 `onChange`가 반응해서 했습니다).

마지막 두 행이 그 이유입니다. 해제를 통째로 빼면 테스트가 `sel=cut`으로 잡아내지만, 해제를 뷰의 `onChange`로 되돌린 빌드 74 모양은 **통과**합니다 — 모델 상태는 결국 같아지고 한 렌더 차이는 `cutlist` 라벨에 나타나지 않기 때문입니다. 즉 이 테스트는 "해제가 아예 없음"을 잡는 그물이고, "화면이 뜨기 전에 해제"라는 순서 자체는 코드 모양(`addFlow` 하나 + `insertEmptySegment` 첫 줄)이 보장합니다.

`emptySegment-*` 알약은 이번에 처음 접근성 요소가 됐습니다(라벨 + `.isButton` + 기본 액션). 그전에는 식별자만 붙은 도형이라 VoiceOver에도, XCUITest의 `app.buttons[...]`에도 잡히지 않았습니다.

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
- iPad·가로 모드, 5클립 프로파일링 UI 테스트(기기에서 21분).
- `bkPill`/`BKProgressCard`의 VoiceOver 낭독.

## 알려진 제약

- 재인코딩 컷은 타임드 메타데이터·추가 오디오 트랙 미포함(앱이 안내 문구를 띄움).
- 속도 변경 컷의 소리는 3~25 ms 앞섬(피치 보존 스트레처 특성).
- 화질 게이트는 SSIM 평균 0.97 / 최악 프레임 0.94 (PSNR 42/38 dB는 폴백).
- 1/2400 s 무비 틱 한계로 총 길이·소리 정렬이 최대 1틱(0.42 ms) 어긋날 수 있음(검증은 1틱 허용).
