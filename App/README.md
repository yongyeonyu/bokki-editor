# BOKKI iOS 앱

앨범의 영상을 원본 그대로 두고 컷 편집하고, 재인코딩 없이(무손실) 새 영상으로 앨범에 저장합니다.

## 빌드·실행 (시뮬레이터)
```bash
cd App
python3 generate_xcodeproj.py                 # BOKKI.xcodeproj 생성 (Sources/ 폴더를 그대로 동기화)
xcodebuild -project BOKKI.xcodeproj -scheme BOKKI \
  -destination 'platform=iOS Simulator,id=<UDID>' \
  -derivedDataPath ../build/dd \
  OTHER_SWIFT_FLAGS="-disable-sandbox" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
  build
xcrun simctl install <UDID> ../build/dd/Build/Products/Debug-iphonesimulator/BOKKI.app
xcrun simctl privacy <UDID> grant photos com.bokki.editor
xcrun simctl addmedia <UDID> <영상.MOV>        # 시뮬레이터 앨범에 영상 넣기
```

**이 세 플래그는 선택이 아니라 필수입니다.** `-derivedDataPath`를 주지 않으면 Xcode가 `~/Library/Developer/Xcode/DerivedData`에 쓰려다 샌드박스에 막혀 `Unable to write to info file`로 죽습니다. `OTHER_SWIFT_FLAGS="-disable-sandbox"`는 SwiftPM의 매니페스트 평가 단계가 막히는 것을 풀고, `ONLY_ACTIVE_ARCH=YES`는 arm64 시뮬레이터용만 빌드해 시간을 줄입니다.

> 셸 종료 코드로 성공을 판단하지 마세요. 샌드박스가 stderr에 남기는 잡음 때문에 성공한 빌드도 `failed`로 보입니다. `** BUILD SUCCEEDED **` / `** TEST SUCCEEDED **` 줄을 읽는 것이 유일하게 믿을 수 있는 신호입니다.

`generate_xcodeproj.py`는 `Sources/`·`UITests/`를 `PBXFileSystemSynchronizedRootGroup`으로 묶습니다. **파일을 추가할 때 프로젝트를 다시 만들 필요가 없습니다** — 폴더에 넣기만 하면 다음 빌드에 포함됩니다.

엔진(`BOKKICore`)은 저장소 루트 패키지를 로컬 패키지(`..`)로 참조합니다.

## 구조
| 폴더 | 내용 |
|---|---|
| `Sources/Design` | 디자인 토큰(`BOKKIDesign.swift`)과 공용 컴포넌트(`BOKKIComponents.swift`). **화면은 스타일을 직접 쓰지 않고 여기서 가져다 씁니다.** |
| `Sources/Photos` | 앨범 접근(`PhotoLibrary`), 편집 데이터 JSON 저장(`ProjectStore`), Files에서 가져오기(`FinalierImporter`) |
| `Sources/Editor` | 편집 상태·재생·내보내기(`EditorModel`), 타임라인(`TimelineView`), 클립 스트립(`ClipStrip`), 파형(`Waveform`) |
| `Sources/Screens` | 앨범 그리드, 프로젝트 탭, 편집 화면, 내보내기 시트, 전체 화면 미리보기, 설정, 스타일 가이드, 오픈소스 고지 |
| `Sources/Codecs` | 외부 영상 가져오기와 정규화, FFmpeg 디코드 브리지(`FFmpegDecodeBridge`) |
| `Sources/Store` | Pro 상태(`ProStore`), 페이월 |
| `Sources/Support` | 로그, 방향, 설정, iCloud 폴더, 크래시 추적, 볼륨, 포맷, 조인 검사, 플레이어, 스틸 무비 |
| `Sources/Debug` | 터치 없이 도는 검증 러너들 — PhotoKit 스파이크, 자산 진단, 코퍼스/포맷/느린영상 기록, 가져오기 프로브, 내보내기 검증 러너 |
| `Sources/OpenSource` | FFmpeg LGPL 고지와 라이선스 원문 |
| `UITests` | 실제 터치 테스트 (타임라인 제스처, 자막 그리드, 트랜스포트, 추가 플로우 진입 시 선택 해제) |

## 디버그 실행 인자 (터치 없이 화면 상태를 재현)
**화면을 바로 띄우는 인자** — `-design-system [섹션]` 스타일 가이드(섹션을 주면 그 위치로 스크롤된 채 시작, 예: `components`), `-projects` 프로젝트 탭, `-settings` 설정, `-open N` N번째 영상으로 편집 시작
**동작을 재현하는 인자** — `-demo` 분할 2번 + 가운데 컷 삭제, `-save` 편집 데이터 저장, `-export` 내보내기 실행(로그 `Documents/export.log`), `-playtest` 재생 건너뛰기 로그(`Documents/playtest.log`)
**검증 러너** — `-spike` PhotoKit 왕복, `-diag` 자산 진단, `-import-probe <경로>` 외부 파일 가져오기, `-touchtest` 터치 이벤트를 같은 진입점으로 재생해 로그 출력
**그 밖** — `-ui-test` 접근성 요소(`cutlist`) 노출, `-lang en|ko` 언어
**결제·체험(DEBUG 전용)** — `-free` 무료 버전으로 시작(페이월 표시), `-pro` 구매한 상태로 시작, `-trial-expired` 체험 종료, `-trial-days=N` 체험 길이를 N일로 바꿔 시작(`0`이면 즉시 종료, `30`이면 한 달). Release 빌드는 이 인자를 무시합니다 — 스토어의 체험은 7일이고 문구도 7일입니다.

`-design-system`은 토큰 하나를 바꿨을 때 화면을 일일이 열어보지 않고 한 페이지에서 확인하는 용도입니다. 컴포넌트 섹션이 맨 앞에 있어 스크롤 스크린샷이 트랜스포트·클립 스트립·시트에 바로 떨어집니다.

## 동작 규칙
- 원본은 수정·삭제하지 않습니다. 편집 정보는 `Application Support/BOKKI/Projects/<id>.json`.
- 모든 편집은 자동 저장되고(`ProjectStore`), 앱을 다시 열면 마지막 편집이 돌아옵니다. 더보기 → "새 편집 시작"으로 비웁니다.
- 내보내기는 `CutVerifier`가 영상 바이트·표시 시각·오디오 PCM까지 계획과 일치함을 확인한 뒤에만 앨범에 저장합니다.
- 서로 다른 설정의 영상도 묻지 않고 합칩니다: 검증된 구간은 복사하고, 안 되는 구간만 자동 재인코딩합니다. 내보내기 전 시트에서 화면 비율(9:16·1:1·16:9)과 크기(1080p·720p·작은 용량)를 고르면 전체를 재인코딩합니다(Pro).

## TestFlight 업로드
```bash
tools/testflight.sh                 # 저장소 루트에서. 빌드 번호 계산 → 아카이브 → IPA → 업로드 → VALID 확인
tools/testflight.sh --check         # 인증·툴만 확인하고 아무것도 빌드하지 않음
tools/testflight.sh --allow-dirty   # 커밋 안 된 변경이 있어도 빌드(보고서에 변경 목록이 찍힘)
tools/testflight.sh --push          # 빌드 번호 커밋까지 푸시
tools/testflight.sh --test-pro      # Pro가 켜진 테스트 전용 빌드. 시킬 때만 쓰고 어떤 버전에도 연결하지 않음
```

스크립트가 하는 일을 손으로 하지 마세요. 순서와 이유는 이렇습니다.

1. **인증 확인** — `tools/asc.py`가 openssl로 ES256 JWT를 직접 서명해 `/v1/apps`에 물어봅니다. 키·Issuer가 틀리면 여기서 멈춥니다.
2. **빌드 번호** — App Store Connect에서 **아직 없는 번호**를 물어보고 그 값을 `generate_xcodeproj.py`에 씁니다. 이미 올린 번호는 409(`The bundle version must be higher than the previously uploaded version`)로 거부되므로, 아카이브 전에 결정합니다.
3. **아카이브 → IPA → 업로드** — `** ARCHIVE SUCCEEDED **`, `** EXPORT SUCCEEDED **`, `UPLOAD SUCCEEDED` 마커로 판정합니다. 이 환경에서 종료 코드는 성공해도 `failed`로 보이기 때문입니다.
4. **처리 확인** — 업로드만으로는 쓸 수 있는 빌드가 아닙니다. `processingState`가 `VALID`가 될 때까지 기다렸다가 마지막에 알려줍니다.

- Issuer ID는 팀 식별자이고 키와 짝을 이루므로 **저장소에 넣지 않습니다**. `~/.appstoreconnect/issuer-id.txt`(600)에 있고, 키는 같은 폴더의 `private_keys/AuthKey_AGB82JKGT3.p8`입니다. `ASC_KEY_ID` / `ASC_ISSUER_ID` / `ASC_KEY_PATH` 환경변수로 덮어쓸 수 있습니다.
- `destination: upload`로 바로 올리는 방법은 이 환경에서 동작하지 않습니다("App Store Connect access is required"). 로컬로 export한 뒤 `altool`로 올리는 것이 유일한 길입니다.
- `altool`이 `CDUploads` plist에 쓸 수 없다는 오류를 뱉어도 업로드는 성공하는 경우가 있습니다 — 마지막 줄을 보세요.
- 빌드 72부터 FFmpeg LGPL 브리지가 정적 링크됩니다. 그래서 출고하는 빌드마다 재링크 자료를 그 빌드 기준으로 다시 만들어 올려야 합니다(`Vendor/OpenSourceCompliance/bokki/README.md`). `ProStore.init`의 임시 Pro 해제는 빌드 75에서 제거했고, 다시 넣으면 안 됩니다.

## 디자인 규칙
화면은 두 세계로 나뉩니다. **스테이지**(편집 화면)는 항상 검은 배경에 흰 글자이고, **라이브러리**(앨범·프로젝트·설정)는 시스템 외관을 따릅니다. 스테이지 컴포넌트에서 `label`/`primary`를 읽으면 검은 배경에 검은 글자가 되어 사라집니다 — 스테이지는 `BKColor.onMedia` 계열만 씁니다.

토큰·컴포넌트 목록과 채택 현황은 [`docs/design/design-system.md`](../docs/design/design-system.md), 히트 영역 감사 결과는 [`docs/design/accessibility-audit.md`](../docs/design/accessibility-audit.md)에 있습니다.

## 테스트
- **엔진·모델·타임라인 로직**: 저장소 루트에서
  ```bash
  xcodebuild test -scheme BOKKICore -destination 'platform=macOS' \
    -derivedDataPath build/dd OTHER_SWIFT_FLAGS="-disable-sandbox"
  ```
  `swift test`는 이 저장소에서 매니페스트 단계에 막히므로 위 명령을 씁니다. 개별 테스트는 `-only-testing:BOKKICoreTests/<클래스>`로 좁힙니다.

  `BOKKICore` 와 `BOKKIEditor-Package` 둘 다 같은 테스트를 돌립니다. SwiftPM 패키지를 그냥 열면 Xcode가 제품마다 스킴을 자동으로 만들고, 그 자동 스킴에는 test 액션이 없습니다 — 라이브러리 제품이라 테스트를 모르기 때문입니다. 그래서 `.swiftpm/xcode/xcshareddata/xcschemes/BOKKICore.xcscheme` 을 저장소에 넣어 두었습니다. 이 파일이 있으면 `-scheme BOKKICore` 가 `BOKKICoreTests` 를 테스트합니다. **스킴을 손대기 전에 이 파일이 자동 생성 스킴을 이긴다는 것을 기억하세요** — 스킴을 바꾸면 여기도 같이 고쳐야 합니다.
- **실제 터치 테스트(XCUITest)**: `xcodebuild test -project App/BOKKI.xcodeproj -scheme BOKKI -destination 'platform=iOS Simulator,id=<UDID>' -derivedDataPath build/dd OTHER_SWIFT_FLAGS="-disable-sandbox" -only-testing:BOKKIUITests`
  드래그 스크럽, 경계 핸들 끌기, 길게 눌러 순서 이동, 핀치 줌, 재생헤드에 영상 끼우기, 프레임 저장, 자막 시트, 클립 스트립, 트랜스포트 버튼, 추가 플로우 진입 시 선택 해제(영상 `+`, 빈 구간 알약, 메뉴 항목)를 검증합니다. 시뮬레이터 앨범에 영상이 있어야 하고(일부 테스트는 영상 2개 이상 필요 — `xcrun simctl addmedia`) `xcrun simctl privacy <UDID> grant photos com.bokki.editor`가 필요합니다. 앱은 `-ui-test` 인자일 때만 정확한 상태를 담은 접근성 요소(`cutlist`)를 노출합니다 — 그 라벨에는 `sel=cut|gap|overlay|audio|subtitle|none`이 들어 있어 선택 상태를 직접 단언할 수 있습니다. 빈 구간 알약은 `emptySegment-audio|overlay|subtitle` 식별자로 잡히고, 라벨·버튼 형질·기본 액션을 가진 한 요소입니다.
  테스트 케이스가 `passed`로 찍힌 뒤 번들 후처리에서 수 분간 멈추는 일이 있습니다. 통과 기록이 나왔으면 하네스 특성으로 보고 중단해도 됩니다.

`AllLayersRepro`는 자막·오버레이·음악이 한꺼번에 얹힌 7가지 조합을 실제로 내보내 검증합니다. 필요한 클립(`--help/A1.mov`, `A2.mov`, `B.mov`)은 저장소에 들어 있고, 테스트가 `/tmp/bokki-full/`로 복사해 씁니다.
