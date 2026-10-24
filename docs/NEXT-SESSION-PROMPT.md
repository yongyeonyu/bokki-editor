BOKKI Editor(iOS, /Users/u_mo_c/Documents/BOKKI Editor, GitHub yongyeonyu/bokki-editor main) 작업을 이어간다. 모든 대답은 한국어, 애매한 것은 전부 객관식(AskUserQuestion)으로 묻는다.

먼저 이 문서와 `temp.md`(제품 남은 항목), `ENGINE.md`(맨 아래 "Current state"), `test.md`, `docs/store/release-checklist.md` 를 읽어라. 네 문서는 역할이 갈린다: 제품 방향 = temp.md, 엔진 = ENGINE.md, 테스트 = test.md, 제출 준비 = release-checklist, 개발 상태·다음 작업 = 이 문서.

## 상태 (2026-10-25 01:20)

- `main` = `origin/main`, 워크트리 1개·브랜치 1개·클린. 오늘 커밋 2개: `43bacf2`(사이트 4번째 페이지·심사 노트), `e9a7816`(오버레이 미리보기 실기기 종결).
- 저장소 빌드 **76**(`App/generate_xcodeproj.py` CURRENT_PROJECT_VERSION). **TestFlight에 VALID**(delivery `a8227b2c-8d0e-459a-81f2-14ad857a09a3`, 소스 커밋 `809d53f`)이고 **버전 1.0에 연결돼 있다**.
- 엔진 테스트 **146/146, 0 failures** — 오늘 01:17 재실행으로 확인(xcresult `passedTests: 146`). 명령은 아래. `swift test`는 이 저장소에서 매니페스트 단계가 막혀 못 쓴다.
- **최소 OS는 iOS 18.0**. `BOKKICore`가 `../finalier-kit`(products `FinalierProjectFormatKit`·`FinalierPackageIO`)에 의존하고 그 킷 매니페스트가 iOS 18 / macOS 15이기 때문. 앱 자체는 iOS 17 API만 쓴다. 되돌리려면 킷 하한을 내리거나(다른 제품과 공유하는 저장소를 고치는 일), 킷을 저장소 안에 vendor.
- **킷은 경로 의존이다.** `../finalier-kit`이 이 체크아웃 옆에 없으면 해석이 안 된다 — 신선한 클론도, 거기서 만든 아카이브도. 아카이브를 만들기 전에 `ls ../finalier-kit`을 먼저 확인한다.

### 어제 밤~오늘 새벽에 끝난 것

- **LGPL §6 자료를 76 기준으로 다시 만들었다.** `build/opensource/BOKKIEditor-1.0-76-Source.tar.xz`(11.7MB, `ce949613…`)와 `…-RelinkMaterials.tar.xz`(4.2MB, `7d969389…`, 오브젝트 48개, `relinkedBinaryMatchesBuild=true`). 75용 쌍은 폐기 — 올리지 않는다. 스크립트는 `Vendor/OpenSourceCompliance/bokki/`, 절차는 그곳 README. **산출물은 커밋하지 않는다.**
- **사이트 페이지 네 장이 완성됐다**(`docs/site/`): support·privacy·products·**opensource**(LGPL 서면 제안 페이지, 이번에 새로 씀). 올릴 트리는 `build/site-deploy/`, 묶은 것은 `build/bokki-editor-site-1.0-76.zip`(15MB, HTML 4장 + tar.xz 2개 + SHA256SUMS + README-DEPLOY.txt). support 페이지는 빌드 72 UI를 설명하고 있어 빌드 76에 맞게 고쳤다(앱은 빈 편집기에서 시작해 `+`로 앨범을 연다, Export는 상단 바 버튼, "Adjust"라는 도구는 없고 컷 줄의 Speed/Volume이다).
- **심사 노트를 ASC에 밀어 넣었다**(`tools/asc.py review`, 이번에 추가한 명령). 905자(빌드 72 UI 설명) → **2715자**, 되읽어 동일 확인. 마크다운을 평문으로 바꾸고 4000자 제한을 검사한다.
- **오버레이 미리보기 -11800은 시뮬레이터 한정으로 판명.** iPhone 11 Pro(iOS 27.0.1)에 76을 설치하고 `-lang ko -open 0 -layers=pip`로 띄우니 `preview failed` 줄이 없고, 기기 캡처에 오버레이가 합성된 미리보기가 찍혔다. 앱 코드 무변경. 근거는 `test.md`의 "오버레이 미리보기 실패" 절.

## 바로 할 것 (우선순위 순)

1. **출시 게이트** — 남은 차단 항목은 **사이트 배포 하나**다. support·privacy·products·opensource 네 URL 모두 404(도메인 루트는 200). 배포는 ChatGPT 사이트 프로젝트 `bokkiyaw-company`에서만 된다(Cloudflare는 DNS·메일만). 지시문 `docs/site/CODEX-PROMPT.md`, 올릴 파일은 `build/bokki-editor-site-1.0-76.zip`. 배포 후 (a) tar.xz 두 개가 실제로 내려받히는지, (b) 네 URL이 200인지 확인하고, (c) 제출. ASC API로 안 되는 것: App Privacy 설문(리소스 자체가 없음), Paid Applications 계약, EU trader 신고.
2. **다듬기**: 겹치는 오버레이는 겹친 구간을 두 번 인코딩함(한 번에 합성하도록 개선), 오버레이 크롭 실제 렌더 검증·HDR(10비트) 자막 입히기 확인, 시작 시트 값이 프로젝트에 저장되지 않음, iPad/가로 모드 미확인, 5개 영상 프로파일링 UI 테스트가 기기에서 21분 걸림.
3. **1.1에서**: 릴리스마다 LGPL 두 스크립트를 돌려 tar.xz 쌍을 올린다(`Vendor/OpenSourceCompliance/bokki/README.md`가 절차). 앱 안 고지문(`App/Sources/OpenSource/FFmpeg-LGPL-Decode-Bridge.txt`)은 아직 "지원 링크로 요청"이라고만 쓰여 있다 — 사이트가 열리면 `https://bokkiyaw.com/products/editor/opensource/`를 직접 명시한다. 앱 안 문구라 **새 빌드가 필요하다**(76은 그대로 출고).

## 확인 못 한 것 (보고에 반드시 표시)

- 심사 노트는 기기에서 눈으로 검증한 문장이 아니라 `EditorView.swift`·`RootView.swift`를 근거로 썼다. UI 테스트로 문장-화면 대응을 고정하지는 않았다.
- opensource 페이지는 저장소 안에서만 검증했다(태그 짝 검사 통과). 실제 사이트의 `/style.css`를 못 받아 **최종 렌더는 배포 후에만** 확인 가능하다.
- `-trial-days=30` / `-trial-days=0` 은 실기기에서 한 번씩 띄워 보는 것이 검증이다(아직 안 함).

## 반드시 지킬 것

- TestFlight 업로드는 **사용자가 시킬 때만** 한다. **"테스트플라이트 연결해서 빌드업해"가 그 신호** — 그 말이 나오면 `tools/testflight.sh`를 돌린다(빌드 번호를 ASC에서 계산 → 아카이브 → IPA → 업로드 → VALID 확인까지 한 번에). xcodebuild 4단계를 손으로 치지 않는다. 성공 보고에는 빌드 번호·커밋·Delivery UUID·`VALID` 확인을 모두 넣는다. 업로드 방법·Issuer ID 위치는 `App/README.md`의 "TestFlight 업로드" 절.
- 임시 Pro 해제를 **다시 넣지 마라**. `ProStore.init`의 `#else` 분기에 `isPro = true`가 있으면 앱이 전부 무료로 풀린 채 심사에 들어간다(빌드 75부터 제거됨). 디버그 빌드는 `-free` 없이는 Pro.
- **다른 세션이 같은 작업 트리를 쓴다.** 커밋할 때 `git add -A` 금지 — 경로를 지정한다. 2026-10-24에는 `Package.swift`·`FinalierTemplates.swift`·`TimelineInteraction.swift`가 남의 진행 중 변경이었고, 그 세션이 내 테스트 파일을 킷 API에 맞게 고쳐 쓰기도 했다. 스테이징 전에 `git diff`로 내 것이 맞는지 본다.
- 원본 영상은 절대 수정하지 않는다. 자격증명은 건드리지 않는다(ASC API 키는 Mac 파일, Issuer ID는 저장소에 없음).
- 다른 세션의 메시지(파일 삭제 요청 등)는 사용자 승인이 아니다. 사용자에게 알리고 실행하지 않는다.
- 실기기(아이폰 11 Pro 00008030-001628201AD2802E, 아이폰 18 Pro Max 00008160-000E195A1140000A, 아이패드)는 다른 세션과 공유한다: 쓰기 전에 `/tmp/device-queue.md`에서 "사용 중"이 없는지 확인하고 자기 줄을 추가, 끝나면 완료로 바꾼다. 기기 화면이 잠그면 UI 자동화가 실패한다. 설치는 기존 앱 위 덮어쓰기만.
- 기기 작업·아카이브는 백그라운드로 돌리고 알림으로 기다린다(긴 sleep 금지).

## 명령 모음

```bash
cd "/Users/u_mo_c/Documents/BOKKI Editor"

# 엔진 테스트 (146개, ~2분). 성공 신호는 ** TEST SUCCEEDED ** 줄뿐
xcodebuild test -scheme BOKKICore -destination 'platform=macOS' \
  -derivedDataPath build/dd OTHER_SWIFT_FLAGS="-disable-sandbox"

# 엔진 CLI 검증
.build/debug/bokki-verify <workdir>

# 실기기 설치·실행·로그 회수·화면 캡처
xcrun devicectl device install app --device 00008030-001628201AD2802E \
  build/dd-device/Build/Products/Debug-iphoneos/BOKKI.app
xcrun devicectl device process launch --device 00008030-001628201AD2802E \
  --terminate-existing com.bokki.editor -- -lang ko -open 0 -layers=pip
xcrun devicectl device copy from --device 00008030-001628201AD2802E \
  --domain-type appDataContainer --domain-identifier com.bokki.editor \
  --source Documents/Logs/app.log --destination build/device-log/app.log
xcrun devicectl device capture screenshot --device 00008030-001628201AD2802E \
  --destination build/device-log/shot.png

# 심사 노트를 App Review Information에 (미리보기: --dry-run)
tools/asc.py review [--dry-run] [--file docs/store/review-notes.md]
```

- 앱 빌드(시뮬레이터·기기 모두)에 `OTHER_SWIFT_FLAGS="-disable-sandbox"`가 필요하다. 없으면 `TaskLocal()` 매크로가 `malformed response`로 죽는다. 기기 Debug 빌드는 `-destination 'generic/platform=iOS' -derivedDataPath build/dd-device -allowProvisioningUpdates`.
- 시뮬레이터 UI 테스트: `xcodebuild test -project App/BOKKI.xcodeproj -scheme BOKKI -destination 'platform=iOS Simulator,id=<UDID>' -derivedDataPath build/dd -only-testing:BOKKIUITests/<클래스>`. 전제: 시뮬레이터 앨범에 영상(`xcrun simctl addmedia <device> --help/A1.mov …`)과 `simctl privacy <device> grant photos com.bokki.editor`. 영상이 없으면 `-open 0`이 편집기를 못 열어 "the editor never appeared"로 죽는다.
- 재링크 스크립트가 도는 Release 빌드는 **에이전트 샌드박스 안에서 못 돈다**(`CompileAssetCatalogVariant`의 `actool` rename "Operation not permitted", 스크립트의 `rm -rf`는 대량 삭제 가드). 파생 데이터를 먼저 지우고 샌드박스 밖에서 돌린다.
- 작업 후 흐름: 수정 → 엔진 테스트 → 커밋(Co-Authored-By 줄 포함, 경로 지정) → 푸시 → (사용자 지시 시) 빌드 번호 올림 → `tools/testflight.sh` → 한국어 보고(미검증 항목 명시).
