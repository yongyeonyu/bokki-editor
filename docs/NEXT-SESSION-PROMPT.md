BOKKI Editor(iOS, /Users/u_mo_c/Documents/BOKKI Editor, GitHub yongyeonyu/bokki-editor main) 작업을 이어간다. 모든 대답은 한국어, 애매한 것은 전부 객관식(AskUserQuestion)으로 묻는다.

먼저 이 문서와 `temp.md`(제품 남은 항목), `ENGINE.md`(맨 아래 "Current state"), `test.md`, `docs/store/release-checklist.md` 를 읽어라. 네 문서는 역할이 갈린다: 제품 방향 = temp.md, 엔진 = ENGINE.md, 테스트 = test.md, 제출 준비 = release-checklist, 개발 상태·다음 작업 = 이 문서.

## 상태 (2026-11-15) — 이 절이 최신이다. 아래 11-03 절과 어긋나면 이 절이 맞다

제품이 다시 정의됐다(대표, 2026-11-14, `temp.md` 맨 위): **완전 초보를 위한, 영상 컷 편집만 하는 툴.** 그에 따른 커밋들은 `origin/main`에 푸시됐고(2026-11-15), **빌드 79**(TestFlight `VALID`, delivery `71fab8af-6f5d-4676-8292-bf597a62524d`, 소스 `de16a32`)에 들어 있다. 79는 인앱 구매와 체험이 없는 첫 빌드다. 버전 1.0에는 연결하지 않았고, 연결된 것은 여전히 76이다. 그 뒤 **빌드 80**(2026-11-15, TestFlight `VALID`, delivery `8640279b-8912-4683-86f2-071e3b65eebd`, 소스 `4119d0a`)이 올라갔다: 영상 타일을 누르고 기다리지 않아도 바로 끌어 옮길 수 있고(타일이 화면에 다 들어올 때만), 음악·자막 줄의 + 칸은 첫 탭에 선택만 되고 선택된 칸을 다시 탭해야 열린다. 80은 푸시됐다. 이어서 **빌드 81**(2026-11-15, TestFlight `VALID`, delivery `36d7cb6d-78e5-4e53-a515-1fdaa01902a4`, 소스 `67dd11e`): 타일이 화면에 다 들어오지 않아도(6개 이상) 바로 끌어 옮겨지고, 끌던 타일을 화면 끝에 대고 있으면 줄이 저절로 넘어간다. 터치 흐름은 `App/UITests/TouchScenarioUITests.swift` 6건으로 iPhone 11 Pro에서 확인했다. 81은 푸시되지 않았고, 80·81 모두 iPhone 18 Pro Max에서는 확인하지 못했다.

- `287b4e2` 지운 컷은 항상 그 자리에 흐리게(숨김 설정 삭제). 하단 도구는 분할 · 삭제/복원 · 텍스트 · 음악 · 더 보기. 컷 줄에 전환(디졸브 시트). 빈 오버레이 줄은 그리지 않는다. **MP4 내보내기**(MOV 기본, 선택은 기억). 완료 화면에 파일 형식·걸린 시간·무손실 표시.
- `df05de4` **유료 앱 전환(코드만)**: `ProStore`·결제 화면·7일 체험·모든 `isPro` 게이트 삭제, `TESTFLIGHT_PRO`와 `testflight.sh --test-pro`도 삭제. App Store Connect는 건드리지 않았다(`docs/store/release-checklist.md`의 "Paid app at $0.99" 절에 사람이 할 일).
- `4c9cfb2` **회전·좌우 반전·자르기**(`ClipAdjust`, 컷 줄의 "화면" 시트). 바꾼 클립만 재인코딩된다.
- `8ca0935` **공용 인코더 코어**: `~/Documents/bokki-encoder-kit`(`BokkiEncoderCore` 01.00.00, 새 저장소, 커밋 `d07b3e2`, 태그 `01.00.00`)에서 속도 힌트·프로파일 규칙·무손실 복사를 가져온다. `finalier-kit`처럼 **옆에 없으면 패키지가 해석되지 않는다.**
- 엔진 테스트 **163/163**(2026-11-15, 위 커밋 포함). MP4와 `ClipAdjust` 테스트가 새로 들어갔다.
- 다른 두 저장소는 `encoder-core-kit` 브랜치의 worktree에만 있다(병합·푸시 안 함): `~/Documents/taption_encoder-encoder-core-kit`, `~/Documents/taption studio-encoder-core-kit`(커밋 `1bcdb733f`). 상태는 `temp.md`.

확인하지 못한 것(보고에 표시):
- UI 테스트는 iPhone 11 Pro에서 세 묶음 24건이 각각 마지막 실행에서 통과했다(그룹 탭·프로파일링 2건 제외, `test.md`). 한 번에 전부 통과시킨 실행은 없다. 실행이 `Timed out while enabling automation mode`로 자주 멈추는데, 폰에 뜨는 자동화 허용 암호를 입력한 직후에만 돌았다. **새 "화면" 시트와 MP4 선택에는 UI 테스트가 없고, 눈으로 본 사람도 없다.**
- MP4를 TV에서 재생해 본 적이 없다. Dolby Vision·공간 음향 트랙이 든 영상의 TV 호환성도 모른다.
- 회전·반전·자르기 내보내기에서 픽셀이 실제로 어느 쪽을 향하는지는 테스트하지 않았다(배치 계산과 검증 통과만 확인).
- 한계: 프레임은 첫 클립의 것이라, 가로 영상 하나를 세로로 돌리면 가로 프레임 안에 맞춰진다(세로 프레임을 고르면 해결).
- LGPL 소스 묶음 스크립트는 `bokki-encoder-kit`을 아직 포함하지 않는다. `docs/site/` 사본은 유료 앱 문구로 고쳤지만 실제 사이트 저장소는 그대로다.

## 상태 (2026-11-03)

- `main`은 `origin/main`보다 앞서 있고 **푸시되지 않았다**: FINALiER 삭제 컷 커밋 5개(`24ef90b`..`e9af4df`, 10월 25~28일)와 이후 커밋들.
- **그 5개는 빌드 77부터 들어 있다.** 앱 코드(`FinalierImporter`, `CloudFolder`)와 엔진(`FinalierExport`, `FinalierImport`)이 바뀌었고, 버전 1.0에 연결된 빌드 76은 여전히 삭제된 컷을 내보내기·가져오기에서 버린다. 내용은 `ENGINE.md`의 "Deleted cuts in a FINALiER package".
- 저장소 빌드 **78**(`App/generate_xcodeproj.py` CURRENT_PROJECT_VERSION). **78은 Pro가 켜진 테스트 전용 빌드이고 어떤 버전에도 연결하면 안 된다**(2026-11-03, 사용자 승인, delivery `7b075db1-7dac-4717-8915-9fe193ab6993`, VALID, 소스 `aa5a3f6`에 커밋 전 `ProStore`·`testflight.sh` 변경, `tools/testflight.sh --test-pro`). 출시 후보는 **77**(2026-11-03, VALID, delivery `291eff3f-7c55-440e-97a1-215018df5f5c`, 소스 커밋 `66f7a64`)이나 이후의 일반 빌드다. 77과 78은 **버전 1.0에 연결하지 않았다.** 1.0에 연결된 것은 2026-11-03 API로 다시 읽어도 빌드 **76**(delivery `a8227b2c-8d0e-459a-81f2-14ad857a09a3`, 소스 커밋 `809d53f`)이고, LGPL 쌍·사이트 해시도 76 기준이다. 77용 LGPL 쌍은 만들지 않았다.
- 엔진 테스트 **151/151, 0 failures** — 2026-11-03 재실행으로 확인(xcresult `passedTests: 151`). 이 숫자는 `e9af4df`까지 포함한 `main` 기준이고, 빌드 76의 소스 기준이 아니다. 이후 77까지의 변경은 앱 코드와 문서뿐이라 엔진 테스트를 다시 돌리지 않았다. 명령은 아래. `swift test`는 이 저장소에서 매니페스트 단계가 막혀 못 쓴다.
- **최소 OS는 iOS 18.0**. `BOKKICore`가 `../finalier-kit`(products `FinalierProjectFormatKit`·`FinalierPackageIO`)에 의존하고 그 킷 매니페스트가 iOS 18 / macOS 15이기 때문. 앱 자체는 iOS 17 API만 쓴다. 되돌리려면 킷 하한을 내리거나(다른 제품과 공유하는 저장소를 고치는 일), 킷을 저장소 안에 vendor.
- **킷은 경로 의존이다.** `../finalier-kit`이 이 체크아웃 옆에 없으면 해석이 안 된다 — 신선한 클론도, 거기서 만든 아카이브도. 아카이브를 만들기 전에 `ls ../finalier-kit`을 먼저 확인한다.

### 10월 25일까지 끝난 것

- **LGPL §6 자료를 76 기준으로 다시 만들었다.** `build/opensource/BOKKIEditor-1.0-76-Source.tar.xz`(11.7MB, `ce949613…`)와 `…-RelinkMaterials.tar.xz`(4.2MB, `7d969389…`, 오브젝트 48개, `relinkedBinaryMatchesBuild=true`). 75용 쌍은 폐기 — 올리지 않는다. 스크립트는 `Vendor/OpenSourceCompliance/bokki/`, 절차는 그곳 README. **산출물은 커밋하지 않는다.**
- **사이트 페이지 네 장이 완성됐다**(`docs/site/`): support·privacy·products·**opensource**(LGPL 서면 제안 페이지, 이번에 새로 씀). 올릴 트리는 `build/site-deploy/`, 묶은 것은 `build/bokki-editor-site-1.0-76.zip`(15MB, HTML 4장 + tar.xz 2개 + SHA256SUMS + README-DEPLOY.txt). support 페이지는 빌드 72 UI를 설명하고 있어 빌드 76에 맞게 고쳤다(앱은 빈 편집기에서 시작해 `+`로 앨범을 연다, Export는 상단 바 버튼, "Adjust"라는 도구는 없고 컷 줄의 Speed/Volume이다).
- **심사 노트를 ASC에 밀어 넣었다**(`tools/asc.py review`, 이번에 추가한 명령). 905자(빌드 72 UI 설명) → **2715자**, 되읽어 동일 확인. 마크다운을 평문으로 바꾸고 4000자 제한을 검사한다.
- **오버레이 미리보기 -11800은 시뮬레이터 한정으로 판명.** iPhone 11 Pro(iOS 27.0.1)에 76을 설치하고 `-lang ko -open 0 -layers=pip`로 띄우니 `preview failed` 줄이 없고, 기기 캡처에 오버레이가 합성된 미리보기가 찍혔다. 앱 코드 무변경. 근거는 `test.md`의 "오버레이 미리보기 실패" 절.

## 바로 할 것 (우선순위 순)

1. **어느 빌드로 출시할지 결정** — 사용자 결정 사항이다. 76으로 나가면 삭제 컷 커밋 5개, 복사 전 묻기, 새 고지문이 1.1로 밀린다. 포함하면 77(또는 이후 빌드)을 쓰고, 그 빌드 기준으로 LGPL tar.xz 쌍·opensource 페이지의 해시·배포 zip을 다시 만들고, 버전 1.0에 다시 연결하고, 심사 노트를 다시 대조해야 한다. 사이트 배포 전에 정한다. `docs/store/release-checklist.md`의 차단 항목 4번.
2. **출시 게이트** — 저장소 밖에서 남은 차단 항목은 **사이트 배포**다. support·privacy·products·opensource 네 URL 모두 404(2026-11-03 재확인). 사이트 원본은 `~/Documents/bokkiyaw-site`이고 Cloudflare Pages `bokkiyaw`에 직접 올린다(그 저장소 README 필독, `docs/site/README.md` 참고). 미리보기는 `bash scripts/deploy.sh`, 실제 사이트는 대표 승인 후 메인 세션만 올린다. Editor 페이지 4장·이미지는 그 저장소에 있다. LGPL 쌍은 **공개하지 않는다**(메인 세션이 전한 대표 결정, 2026-11-03). opensource 페이지는 서면 제안이고, 요청은 support@bokkiyaw.com으로 받으며, 쌍은 `build/opensource/`에 보관한다. 서면 제안만으로 LGPL §6을 충족하는지는 미확인이다. 로컬 커밋 `f9bf01d`에는 tar.xz가 남아 있다. 이력은 다시 쓰지 않았고, 저장소를 GitHub에 올리기 전에 메인 세션이 대표와 처리한다. 그 파일을 담은 미리보기 `ef630716`, `e9e7bd90`은 대표 승인으로 삭제했다(2026-11-03). 다만 `preview.bokkiyaw.pages.dev`의 재링크 자료 주소는 Cloudflare 에지 캐시(`cf-cache-status: HIT`, `s-maxage=604800`)가 삭제 후에도 실제 파일을 내줬다. 캐시 수명은 최대 7일이고, 비우는 방법은 확인하지 못했다. 실제 사이트 반영, 공용 메뉴·sitemap·privacy 목록은 메인 세션 몫이고 아직 404다. 배포 후 (a) tar.xz 두 개가 실제로 내려받히는지, (b) 네 URL이 200인지 확인하고, (c) 제출. ASC API로 안 되는 것: App Privacy 설문(리소스 자체가 없음), Paid Applications 계약, EU trader 신고.
3. **다듬기**: `FinalierExport`의 레코드 생성부 주석이 아직 "this app's import skips the record"라고 쓰여 있다(`e9af4df` 이후 틀린 설명, 동작과 무관). 겹치는 오버레이는 겹친 구간을 두 번 인코딩함(한 번에 합성하도록 개선), 오버레이 크롭 실제 렌더 검증·HDR(10비트) 자막 입히기 확인, 시작 시트 값이 프로젝트에 저장되지 않음, iPad/가로 모드 미확인, 5개 영상 프로파일링 UI 테스트가 기기에서 21분 걸림.
4. **1.1에서**: 릴리스마다 LGPL 두 스크립트를 돌려 tar.xz 쌍을 만들어 보관한다(`Vendor/OpenSourceCompliance/bokki/README.md`가 절차). 앱 안 고지문(`App/Sources/OpenSource/FFmpeg-LGPL-Decode-Bridge.txt`)은 작업 트리에서 이메일·3년·사이트 주소로 고쳤다. 앱 안 문구라 **빌드 77부터 적용된다**. 빌드 76의 고지문은 "지원 링크로 요청"이고 3년 기간이 없다.

## 확인 못 한 것 (보고에 반드시 표시)

- 빌드 76은 비정상 종료 다음 실행에서 로그와 편집 프로젝트를 사용자의 iCloud Drive로 묻지 않고 복사한다. 빌드 77부터는 묻고 동의할 때만 복사한다(`RootView`). TestFlight 빌드에서 그 창을 눈으로 확인하지는 않았고, 기기 확인은 Debug 빌드로 했다. 사이트 개인정보 페이지와 `docs/store/privacy-policy.md`에는 둘 다 빌드 기준으로 적었다. 출시 빌드가 77 이후로 정해지면 76 문구를 정리한다. ASC에 올라간 설명(`listing-*.md`의 "Your videos never leave your device", "nothing is saved")과 `review-notes.md`의 "makes no network requests"는 아직 그대로이고, 사용자 결정이 필요하다.
- 빌드 76 재링크 자료의 오브젝트 48개와 Swift 모듈에 로컬 경로(`/Users/u_mo_c/…`)가 들어 있다. 출고 바이너리에도 같은 경로가 있다. `relink-metadata.json`의 `minimumOS`는 스크립트 고정값 17.0이라 실제 18.0과 다르다. **다음 빌드에서 경로를 지울 것**(Release 빌드에 경로 치환을 넣고 재링크 바이트 일치를 다시 확인).
- 심사 노트는 기기에서 눈으로 검증한 문장이 아니라 `EditorView.swift`·`RootView.swift`를 근거로 썼다. UI 테스트로 문장-화면 대응을 고정하지는 않았다.
- opensource 페이지는 저장소 안에서만 검증했다(태그 짝 검사 통과). 실제 사이트의 `/style.css`를 못 받아 **최종 렌더는 배포 후에만** 확인 가능하다.
- `-trial-days=30` / `-trial-days=0` 은 실기기에서 한 번씩 띄워 보는 것이 검증이다(아직 안 함).
- 삭제된 컷을 담은 `.finalier`(timeline v2)를 FINALiER 앱에서 직접 열었다는 기록이 없고, 이 흐름을 실기기에서 돌린 적도 없다. 엔진 테스트로만 확인됐다.
- ASC 웹 전용 항목(Paid Applications 계약, EU trader 신고, App Privacy 설문)의 완료 여부는 API로 읽을 수 없어 모른다.

## 반드시 지킬 것

- TestFlight 업로드는 **사용자가 시킬 때만** 한다. **"테스트플라이트 연결해서 빌드업해"가 그 신호** — 그 말이 나오면 `tools/testflight.sh`를 돌린다(빌드 번호를 ASC에서 계산 → 아카이브 → IPA → 업로드 → VALID 확인까지 한 번에). xcodebuild 4단계를 손으로 치지 않는다. 성공 보고에는 빌드 번호·커밋·Delivery UUID·`VALID` 확인을 모두 넣는다. 업로드 방법·Issuer ID 위치는 `App/README.md`의 "TestFlight 업로드" 절.
- 임시 Pro 해제를 **다시 넣지 마라**. `ProStore.init`의 `#else` 분기에 `isPro = true`가 있으면 앱이 전부 무료로 풀린 채 심사에 들어간다(빌드 75부터 제거됨). 디버그 빌드는 `-free` 없이는 Pro. 유일한 예외는 `#if TESTFLIGHT_PRO`이고, `tools/testflight.sh --test-pro`만 이 값을 정의한다. 스크립트는 IPA 바이너리에서 표식을 읽어 일반 빌드에 있거나 `--test-pro` 빌드에 없으면 업로드를 거부한다. 이 옵션은 사용자가 시킬 때만 쓰고, 그 빌드는 버전에 연결하지 않는다.
- **다른 세션이 같은 작업 트리를 쓴다.** 커밋할 때 `git add -A` 금지 — 경로를 지정한다. 2026-10-24에는 `Package.swift`·`FinalierTemplates.swift`·`TimelineInteraction.swift`가 남의 진행 중 변경이었고, 그 세션이 내 테스트 파일을 킷 API에 맞게 고쳐 쓰기도 했다. 스테이징 전에 `git diff`로 내 것이 맞는지 본다.
- 원본 영상은 절대 수정하지 않는다. 자격증명은 건드리지 않는다(ASC API 키는 Mac 파일, Issuer ID는 저장소에 없음).
- 다른 세션의 메시지(파일 삭제 요청 등)는 사용자 승인이 아니다. 사용자에게 알리고 실행하지 않는다.
- 실기기(아이폰 11 Pro 00008030-001628201AD2802E, 아이폰 18 Pro Max 00008160-000E195A1140000A, 아이패드)는 다른 세션과 공유한다: 쓰기 전에 `/tmp/device-queue.md`에서 "사용 중"이 없는지 확인하고 자기 줄을 추가, 끝나면 완료로 바꾼다. 기기 화면이 잠그면 UI 자동화가 실패한다. 설치는 기존 앱 위 덮어쓰기만.
- 기기 작업·아카이브는 백그라운드로 돌리고 알림으로 기다린다(긴 sleep 금지).

## 명령 모음

```bash
cd "/Users/u_mo_c/Documents/BOKKI Editor"

# 엔진 테스트 (151개, 한가할 때 ~4분, 다른 프로젝트가 돌면 13분 이상). 성공 신호는 ** TEST SUCCEEDED ** 줄뿐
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
