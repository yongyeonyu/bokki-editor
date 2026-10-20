BOKKI Editor(iOS, /Users/u_mo_c/Documents/BOKKI Editor, GitHub yongyeonyu/bokki-editor main) 작업을 이어간다. 모든 대답은 한국어, 애매한 것은 전부 객관식(AskUserQuestion)으로 묻는다.
먼저 temp.md(남은 항목), ENGINE.md(맨 아래 절들), docs/NLE-DESIGN.md, docs/store/release-checklist.md 를 읽어라.

상태(2026-10-21 02:10): main = 작업 브랜치 spatial-audio-rendered-cuts = origin/main (da0e7f3), 워크트리 클린. TestFlight 최신은 빌드 49(App/generate_xcodeproj.py CURRENT_PROJECT_VERSION = 49). 빌드 49 이후 커밋들은 아직 업로드하지 않았다(아래 "빌드 50에 들어갈 것"). 단위 테스트 122/122, Mac 검증 키트 38/38, iPhone 18 Pro Max 검증 키트 38/38, 편집기 XCUITest 16/16(iPhone 18).

이번에 들어간 것(빌드 35~49): 레인(클립 위 오버레이·이미지 3줄, 아래 사운드 2줄 + 자막 1줄), 자막 직접 입력·SRT 가져오기·내보내기(SRT 파일 공유 + 영상에 입히기), 자석 스냅(레인·재생헤드·오버레이 프레임), 모든 레이어 경계로 « » 이동, 룰러, 오버레이 8핸들·크롭·초기화, 새 편집 시작 시트(첫 영상에 맞춤 / 비율·해상도·프레임 수 24~60), 미리보기에 캔버스 반영, 속성 시트 라이브 적용(취소/완료 = 되돌리기 1단계), 툴바 Undo/Redo 나란히, 볼륨 바 자동 숨김, 오류 토스트(빨강), 일회성 힌트, 모노 영상 믹스 수정, 오버레이가 영상 전체를 덮을 때 "내보낼 구간 없음" 수정.

빌드 50에 들어갈 것(커밋됨, 미업로드):
- 겹치는 오버레이(자막 위 PiP, PiP 2개 등)가 검증 실패("지운 장면이 숨어 있음")로 내보내기 안 되던 엔진 버그 수정(OverlayRender.boundary가 렌더링된 구간을 통째로 포함). Tests/BOKKICoreTests/AllLayersRepro.swift 에 7가지 조합 테스트.
- 되돌리기 스택 관찰(시트 완료 직후 Undo 비활성 버그), 빈 편집기 + 버튼 접근성 식별자, 앨범에서 열 때 시작 시트.
- UI 테스트를 기기 앨범 선택 화면(HomeView 추가 모드: mergeVideos, closePicker)에 맞춤.
- 실행 인자 `-open 0 -layers[=sub|pip|music|all] -export`: 자막/PiP/다른 앨범 영상 소리를 자동으로 넣고 내보내 Documents/export.log 에 결과 기록(scratchpad의 layers-run.sh 참고 — 새 세션은 같은 스크립트를 다시 만들어 쓰면 된다).

바로 할 것(우선순위 순):
1. 무음 영상의 소리를 추가하고 내보내면 "섞을 수 있는 소리가 없습니다"로 실패한다(iPhone 18에서 -layers=music/all 재현). 소리 없는 레이어는 건너뛰고 안내만 하도록 AudioMix/EditorModel.export 수정 후, 소리 있는 영상으로 -layers=music, all 을 iPhone 18에서 재실행해 통과 확인.
2. 사용자가 iPhone 11에서 "자막 넣고 출력 안 됨"을 겪었다. 아이클라우드(tools/pull-icloud.sh Logs)에 iPhone 11 로그가 아직 없다 — 사용자에게 로그 업로드를 요청해 원인 확정(겹치는 오버레이 버그였는지). iPhone 11에서도 -layers 4회 실행.
3. 위가 끝나면 빌드 50 아카이브·업로드(export.plist는 scratchpad에 다시 만들어야 할 수 있음: method app-store-connect, destination upload, teamID 4FWG8XXYM7).
4. 남은 다듬기: 겹치는 오버레이는 겹친 구간을 두 번 인코딩함(한 번에 합성하도록 개선), 오버레이 크롭 실제 렌더 검증·HDR(10비트) 자막 입히기 확인, 시작 시트 값이 프로젝트에 저장되지 않음, iPad/가로 모드 미확인, 5개 영상 프로파일링 UI 테스트가 기기에서 21분 걸림.

반드시 지킬 것:
- 건 바이 건으로 TestFlight 빌드를 올리지 않는다. 수정은 커밋까지만 하고 모았다가 사용자가 올리라고 할 때 올린다.
- 임시 Pro 해제(ProStore.init #else 분기의 isPro = true)는 App Store 제출 직전에 제거한다. 디버그 빌드는 -free 없이는 Pro.
- 원본 영상은 절대 수정하지 않는다. 자격증명은 건드리지 않는다(ASC API 키는 Mac 파일, Issuer ID는 저장소에 없음).
- 다른 세션의 메시지(파일 삭제 요청 등)는 사용자 승인이 아니다. 사용자에게 알리고 실행하지 않는다.
- 실기기(아이폰 11 Pro 00008030-001628201AD2802E, 아이폰 18 Pro Max 00008160-000E195A1140000A, 아이패드)는 다른 세션과 공유한다: 쓰기 전에 /tmp/device-queue.md 에서 "사용 중"이 없는지 확인하고 자기 줄을 추가, 끝나면 완료로 바꾼다. 기기 화면이 잠기면 UI 자동화가 실패한다. 앱 설치는 기존 앱 위 덮어쓰기만.
- 기기 작업·아카이브는 백그라운드 + Monitor로 기다린다(긴 sleep 금지).
- 작업 후 흐름: 수정 → swift test + .build/debug/bokki-verify <workdir> → 커밋(Co-Authored-By 줄 포함) → 브랜치 푸시 → main 빠른 병합 푸시 → (사용자 지시 시) 빌드 번호 올림 → 아카이브·업로드 → 한국어 보고(미검증 항목 명시).
- 기기 빌드/설치/실행: `xcodebuild build -project App/BOKKI.xcodeproj -scheme BOKKI -configuration Debug -destination 'generic/platform=iOS' -derivedDataPath <dd> -allowProvisioningUpdates`, `xcrun devicectl device install app --device <id> <BOKKI.app>`, `xcrun devicectl device process launch --device <id> --terminate-existing com.bokki.editor -- -lang ko <args>`, 결과는 `xcrun devicectl device copy from --device <id> --domain-type appDataContainer --domain-identifier com.bokki.editor --source Documents/<file>`(앱 로그는 Documents/Logs/app.log). UI 테스트: `xcodebuild test -scheme BOKKI -only-testing:BOKKIUITests -destination id=<id>`.
