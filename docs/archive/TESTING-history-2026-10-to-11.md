# TESTING history (moved out of docs/TESTING.md, 2026-11-21)

## 결과 기록 (2026-10-24 ~ 2026-11-15)

| 테스트 | 결과 | 언제 |
|---|---|---|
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
