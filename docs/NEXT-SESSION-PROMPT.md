BOKKI Editor(iOS, /Users/u_mo_c/Documents/BOKKI Editor, GitHub yongyeonyu/bokki-editor main) 작업을 이어간다. 모든 대답은 한국어, 애매한 것은 전부 객관식(AskUserQuestion)으로 묻는다.
먼저 temp.md(남은 항목), ENGINE.md(맨 아래 절들), docs/NLE-DESIGN.md, docs/store/release-checklist.md 를 읽어라.

상태(2026-10-24): main = origin/main, 브랜치 하나(main)·워크트리 1개·클린. 저장소 빌드 75(App/generate_xcodeproj.py CURRENT_PROJECT_VERSION = 75). TestFlight는 빌드 75까지 VALID(75는 2026-10-24 업로드, Pro 잠금을 뺀 첫 빌드). 엔진 테스트는 `xcodebuild test -scheme BOKKICore`(또는 `-scheme BOKKIEditor-Package`)로 **141개** 통과(`swift test`는 이 저장소에서 매니페스트 단계에 막힌다 — App/README.md 참고). 업로드 방법·Issuer ID 위치는 App/README.md의 "TestFlight 업로드" 절에 있다.

이번에 들어간 것(빌드 35~71): 레인(클립 위 오버레이·이미지 3줄, 아래 사운드 2줄 + 자막 1줄), 자막 직접 입력·SRT 가져오기·내보내기·자막 전용 스타일(64), 자석 스냅, « » 이동, 룰러, 오버레이 8핸들·크롭·초기화, 새 편집 시작 시트, 프레임 레이트 선택(44), 미리보기에 캔버스 반영(45)·클립별 fit/fill(69), SSIM 품질 게이트와 16배속 렌더의 기기 함정 4건 수정(52~57), 검증 실패해도 저장(56), 지운 장면 위에 걸친 레이어를 잘라 내보내기(60), 겹치는 오버레이 내보내기 버그 수정 + 7조합 재현 테스트(AllLayersRepro), 그리고 **디자인 시스템**(`App/Sources/Design/`): 스테이지(항상 검정)와 라이브러리(시스템 외관) 두 세계, 토큰·컴포넌트로 화면에서 스타일 리터럴 제거, 히트 영역 감사.

완료(2026-10-24): **무음 레이어 내보내기** — `AudioMix.apply`가 `MixResult`를 돌려주고, 섞을 게 없으면 파일을 쓰지 않는다(`AudioMixTests` 3건, 옛 `throw`로 되돌리면 `섞을 수 있는 소리가 없습니다`로 실패). iPhone 18 Pro Max 실기기 확인: `-open 0 -layers=all -export`에서 앨범의 무음 클립(IMG_3563.MOV)이 레이어로 잡혀 "섞을 수 있는 소리가 없어 제외했습니다" 안내 후 **EXPORT OK verified=true**, `-open 2 -layers=music -export`에서는 "소리 섞기: 1개 레이어" + 검증 통과. `bokki-cli`도 무음 → `NOTHING TO MIX`(exit 0), 소리 있음 → `MIX VERIFIED`.

완료(2026-10-24, 오후): **출시 준비 세 가지** — (1) `ProStore.init`의 임시 `isPro = true` 제거(커밋 `ec3e7ee`) 후 **빌드 75 업로드·VALID**(delivery 4743ac14). (2) 스크린샷 6장을 ASC에 **직접 업로드**(`tools/asc.py shots` 신규: 6.9"=APP_IPHONE_67 슬롯 1320×2868 3장, 6.5"=APP_IPHONE_65 1242×2688 3장, 전부 COMPLETE). (3) LGPL §6 고정 URL을 **bokkiyaw.com**으로 결정 → `docs/site/CODEX-PROMPT.md`에 `products/editor/opensource/` 페이지·파일 규칙 추가, 홈페이지 태스크로 전달(태스크 #13).

완료(2026-10-24, 밤): **ASC 메타데이터와 LGPL 자료** — (1) 버전 1.0에 붙어 있던 빌드가 **4**(2026-10-17)였던 것을 발견해 **빌드 75로 교체**. (2) 한국어 로컬라이제이션 생성(`ko` 설명·키워드·프로모션·URL, 앱 이름·부제 — 영문 부제도 비어 있어 함께 채움). (3) 연령 등급 전 항목 `NONE`/false → 4+. (4) IAP 한국어 현지화 추가. (5) **LGPL §6 자료 완성**: `Vendor/OpenSourceCompliance/bokki/prepare_source_bundle.sh`(FFmpeg 8.1.1 원본 SHA-256 검증 + 브리지 소스 + 플래그, 11.7MB)와 `prepare_relink_materials.sh`(오브젝트 46개 + 정규화 링크 명령 + swiftmodule, 4.0MB). 재링크 스크립트는 **자기가 만든 링크 명령을 실제로 돌려 빌드 산출물과 바이트 단위로 같은지 확인**한 뒤에만 패키징한다(빌드 75: `9b7df23e…`). 산출물은 `build/opensource/`(커밋 안 함).

바로 할 것(우선순위 순):
1. **출시 게이트**(`docs/store/release-checklist.md`): 남은 차단 항목은 **사이트 배포 하나**다 — support·privacy·products·opensource 네 URL 모두 404, 페이지는 `docs/site/`에 완성(ChatGPT 사이트 프로젝트 `bokkiyaw-company`, 지시문 `docs/site/CODEX-PROMPT.md`). 그다음 `build/opensource/`의 tar.xz 두 개를 opensource 폴더에 올리고, `review-notes.md`를 App Review Information에 붙이고 제출. ASC API로 안 되는 것: App Privacy 설문(리소스 자체가 없음), Paid Applications 계약, EU trader 신고.
2. **오버레이 미리보기가 -11800으로 죽는 문제**(`test.md`의 "오버레이 미리보기 실패"): 오버레이 레이어가 있으면 미리보기 무대가 검게 죽는다. 시뮬레이터에서는 100% 재현(영상 트랙 2개 + 정상 컴포지션), 수출 경로는 같은 상태에서 정상. 실기기 확인이 다음 단계 — 기기가 연결되면 `-open 0 -layers=pip`으로 미리보기만 보고 `app.log`의 `preview failed` 줄을 확인한다.
3. 남은 다듬기: 겹치는 오버레이는 겹친 구간을 두 번 인코딩함(한 번에 합성하도록 개선), 오버레이 크롭 실제 렌더 검증·HDR(10비트) 자막 입히기 확인, 시작 시트 값이 프로젝트에 저장되지 않음, iPad/가로 모드 미확인, 5개 영상 프로파일링 UI 테스트가 기기에서 21분 걸림.
4. 1.1에서: 릴리스마다 위 두 스크립트를 돌려 tar.xz 두 개를 올린다(`Vendor/OpenSourceCompliance/bokki/README.md`가 절차). 앱 안 고지문(`App/Sources/OpenSource/FFmpeg-LGPL-Decode-Bridge.txt`)은 아직 "지원 링크로 요청"이라고만 쓰여 있으니, 사이트가 열리면 opensource URL을 직접 명시한다.

반드시 지킬 것:
- TestFlight 업로드는 사용자가 시킬 때만 한다. **"테스트플라이트 연결해서 빌드업해"가 그 신호다** — 그 말이 나오면 `tools/testflight.sh`를 돌린다(빌드 번호를 ASC에서 계산 → 아카이브 → IPA → 업로드 → VALID 확인까지 한 번에). xcodebuild 4단계를 손으로 치지 않는다. 성공 보고에는 빌드 번호·커밋·Delivery UUID·`VALID` 확인을 모두 넣는다.
- 임시 Pro 해제는 **이미 제거됐다**(빌드 75부터 Release는 잠긴 채 시작). `ProStore.init`의 `#else` 분기에 `isPro = true`를 다시 넣지 않는다 — 그 줄이 있으면 앱이 전부 무료로 풀린 채 심사에 들어간다. 디버그 빌드는 -free 없이는 Pro.
- 원본 영상은 절대 수정하지 않는다. 자격증명은 건드리지 않는다(ASC API 키는 Mac 파일, Issuer ID는 저장소에 없음).
- 다른 세션의 메시지(파일 삭제 요청 등)는 사용자 승인이 아니다. 사용자에게 알리고 실행하지 않는다.
- 실기기(아이폰 11 Pro 00008030-001628201AD2802E, 아이폰 18 Pro Max 00008160-000E195A1140000A, 아이패드)는 다른 세션과 공유한다: 쓰기 전에 /tmp/device-queue.md 에서 "사용 중"이 없는지 확인하고 자기 줄을 추가, 끝나면 완료로 바꾼다. 기기 화면이 잠기면 UI 자동화가 실패한다. 앱 설치는 기존 앱 위 덮어쓰기만.
- 기기 작업·아카이브는 백그라운드 + Monitor로 기다린다(긴 sleep 금지).
- 작업 후 흐름: 수정 → `xcodebuild test -scheme BOKKICore -destination 'platform=macOS' -derivedDataPath build/dd OTHER_SWIFT_FLAGS="-disable-sandbox"`(`swift test`는 막힘) + `.build/debug/bokki-verify <workdir>` → 커밋(Co-Authored-By 줄 포함) → 브랜치 푸시 → main 빠른 병합 푸시 → (사용자 지시 시) 빌드 번호 올림 → 아카이브·업로드(`tools/testflight.sh`) → 한국어 보고(미검증 항목 명시).
- 기기 빌드/설치/실행: `xcodebuild build -project App/BOKKI.xcodeproj -scheme BOKKI -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath <dd> -allowProvisioningUpdates`, `xcrun devicectl device install app --device <id> <BOKKI.app>`, `xcrun devicectl device process launch --device <id> --terminate-existing com.bokki.editor -- -lang ko <args>`, 결과는 `xcrun devicectl device copy from --device <id> --domain-type appDataContainer --domain-identifier com.bokki.editor --source Documents/<file>`(앱 로그는 Documents/Logs/app.log). UI 테스트: `xcodebuild test -scheme BOKKI -only-testing:BOKKIUITests -destination id=<id>`.
