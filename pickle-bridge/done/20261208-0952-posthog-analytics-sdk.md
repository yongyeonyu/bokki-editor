---
id: 20261208-0952-posthog-analytics-sdk
created_at: 2026-12-08T09:52+09:00
status: done
finished_at: 2026-12-09T17:45+09:00
commit: 534e184
title: PostHog iOS SDK를 붙여 편집 사용 흐름·오류·성능을 익명으로 (생성 스크립트로 프로젝트에 넣기)
from: 비야
basis: 대표 직접 지시 (2026-12-08 오전) — 「우리 복희 엔코더를 비롯한 모든 개발 중인 앱에 포스트혹을 다 연결을 해서 사용자 패턴이나 로그나 오류나 이런 거 다 받았으면 좋겠는데」 / 같은 지시 「전부 브릿지에 추가해 줘」
---

## 0. 한 줄 요약

BOKKI Editor에는 **분석 SDK가 없습니다**(PostHog·Sentry 0건). 이번에 ① **PostHog iOS SDK를 SPM으로** 붙이고, ② 얇은 래퍼 `EditorAnalytics`로 **앱 시작·화면·핵심 동작(가져오기·자르기·전환·글자·음악·내보내기)·오류·성능**을 익명으로 보냅니다. 이 저장소는 `.xcodeproj`를 **`App/generate_xcodeproj.py`가 생성**하므로, 패키지·키 연결도 **생성 스크립트에 넣어야** 다음 세션이 잃어버리지 않습니다.

## 1. 근거와 경계

- 근거는 **2026-12-08 대표 직접 지시**입니다.
- `CLAUDE.md`: 「커밋·푸시는 요청 시에만, `git add -A`·`git add .` 금지」, 「App Store Connect 변경·프로덕션 사이트는 대표 확인 뒤」, 「TestFlight는 '빌드업'·'테스트플라이트 올려'일 때만」. 이 지시서가 요청하는 것은 **작업 커밋·브리지 커밋·푸시까지**이고 업로드·ASC는 없습니다.
- 앱은 **유료($0.99) 다운로드, 구매 코드 없음**. 인앱 구입·구독 이벤트는 이번 범위가 아닙니다.

## 2. 지금 저장소에서 확인한 사실 (2026-12-08 09:45, `origin/main` `f3a4ccf`)

| 곳 | 지금 있는 것 | 이번에 볼 점 |
|---|---|---|
| `App/generate_xcodeproj.py` | 프로젝트 생성기. `BUNDLE_ID = "com.bokki.editor"`, `IPHONEOS_DEPLOYMENT_TARGET = "18.0"`, `GENERATE_INFOPLIST_FILE = "YES"` + `INFOPLIST_FILE = "Info-extra.plist"`, `packageReferences`에는 **로컬 `XCLocalSwiftPackageReference ".."`만** | **원격 패키지 참조를 여기서 만든다.** 손으로 `.xcodeproj`를 고치면 다음 생성 때 사라진다 |
| `App/Info-extra.plist` | `UILaunchScreen`·`NSUbiquitousContainers`(iCloud 컨테이너) | 키를 `$(POSTHOG_API_KEY)`로 받는 자리를 여기 둔다 |
| `Package.swift` | `BOKKICore`·`BOKKIVerifyKit`·CLI, 로컬 패키지 `../finalier-kit`·`../bokki-encoder-kit` | **이 파일은 앱이 아니라 패키지 정의**다. PostHog는 `Package.swift`가 아니라 **생성기(앱 타깃)** 에 붙인다 |
| `App/Sources/Resources/PrivacyInfo.xcprivacy` | `NSPrivacyCollectedDataTypes`가 **빈 배열** | 수집 항목을 신고한다(8절) |
| `.gitignore`(루트, 있음) | `*.xcodeproj`·`.build/`·`DerivedData/` 등 | `App/Config/PostHog.local.xcconfig`를 한 줄 더한다 |
| `CLAUDE.md` | 시작 순서(`docs/STATUS.md` → `test.md` → `git status`), 사실별 문서 위치 표, 스킬 목록, 「대표가 먼저 말해야 하는 것」 목록 | 갱신 위치를 이 표대로 |
| `docs/` | `STATUS.md`·`TESTING.md`·`ENGINE.md`·`NEXT-PROMPT.md`·`store/release-checklist.md`, `docs/archive/` | 8절 문서 갱신 위치 |
| `App/` | `Sources/`(BOKKI Editor 앱, 폴더 동기화), `UITests/`, `BOKKI.entitlements` | 화면·기능 목록의 근거 |

## 3. 붙이는 방법

### 3.1 SDK·키를 생성 스크립트에 넣기

1. `App/generate_xcodeproj.py`에 **원격 패키지 참조**와 **앱 타깃의 product 의존성**을 더합니다:
   - `XCRemoteSwiftPackageReference` 한 개 — 저장소 `https://github.com/PostHog/posthog-ios.git`, 규칙 up-to-next-major, 최소 `3.59.3`.
   - 앱 타깃 `packageProductDependencies`에 `PostHog` 제품.
   - 프로젝트의 `packageReferences` 배열에도 그 참조를 넣습니다(지금 로컬 참조가 들어 있는 자리).
   - **UI 테스트 타깃에는 넣지 않습니다**(시험 중 SDK 금지).
2. 새 파일 `App/Config/PostHog.xcconfig`(커밋, **값 비움**):
   ```
   // PostHog 프로젝트 키. 값은 로컬 파일에만 둔다. 비어 있으면 SDK를 켜지 않는다.
   POSTHOG_HOST = us.i.posthog.com
   POSTHOG_API_KEY =
   #include? "PostHog.local.xcconfig"
   ```
   `App/Config/PostHog.local.xcconfig`는 `.gitignore`에 넣습니다(대표가 값 넣음).
3. 생성기가 앱 타깃 빌드 설정에 **`baseConfigurationReference`** 로 위 xcconfig를 걸게 합니다. 생성된 프로젝트를 열어 `project.pbxproj`에 그 참조가 있는지, 그리고 **다시 생성해도 남는지** 확인하십시오(생성기 밖에서 손으로 고친 설정은 다음에 사라집니다).
4. `App/Info-extra.plist`에 `PostHogAPIKey: $(POSTHOG_API_KEY)`·`PostHogHost: $(POSTHOG_HOST)`를 더합니다. 이 앱은 `GENERATE_INFOPLIST_FILE = YES` + `INFOPLIST_FILE` 병합이므로, **빌드된 앱의 Info.plist를 `plutil -p`로 읽어 값이 실제로 들어갔는지** 확인하십시오. 안 들어가면 `INFOPLIST_KEY_` 방식이나 생성기에서 plist 병합 설정을 조정하고 회신에 적으십시오.
5. 읽는 쪽은 `Bundle.main.object(forInfoDictionaryKey:)`, 빈 값·`$(`는 없는 것으로. 없으면 SDK를 켜지 않고 이벤트 함수가 조용히 반환합니다.

### 3.2 래퍼

새 파일 `App/Sources/Analytics/EditorAnalytics.swift`(앱 타깃, 폴더 동기화라 자동 포함):

```swift
/// 사용 흐름 이벤트(PHG1208A01). 화면 이름은 이 파일의 닫힌 목록에서만. 영상·글자 내용·파일 이름은 넣지 않는다.
enum EditorAnalytics {
    enum Screen: String { case home, editor, timeline, text_editor, music_picker, export, settings }
    static func start()
    static func screen(_ s: Screen, from: Screen?)
    static func feature(_ f: String, _ action: String, result: String, _ extra: [String: Any] = [:])
    static func error(_ error: Error, feature: String)
    static func perf(_ operation: String, ms: Int, _ extra: [String: Any] = [:])
}
```

SDK 설정(다른 BOKKI 앱과 같은 값): `captureScreenViews = false`, `captureApplicationLifecycleEvents = false`, `captureElementInteractions = false`, `sessionReplay = false`(편집 화면에 영상이 담김), `preloadFeatureFlags = false`, `personProfiles = .never`, `setBeforeSend`에 허용 키 화이트리스트.

- `PostHogSDK.shared.setup(config)`는 **앱 `init` 1회**, XCTest에서는 켜지 않음. 시험은 recorder sink로.
- **`bokki-verify`·`bokki-cli`(패키지 실행 파일)에는 넣지 않습니다** — GUI 앱에만. 이벤트를 CLI에서 보내면 시험·빌드가 사용량을 태웁니다.

## 4. 공통 스키마 (다른 BOKKI 앱과 같은 이름·같은 속성)

| 이벤트 | 언제 | 필수 속성 |
|---|---|---|
| `app_open` | 콜드 스타트로 처음 전면 | `launch_ms`, `is_first_open`, `build_channel`, `entry`(direct·document_open·recent) |
| `screen_view` | 화면이 처음 보임 | `screen`, `from_screen`, `stay_ms` |
| `feature_used` | 기능이 끝남 | `feature`, `action`, `result`(ok·fail·cancel), `value_bucket` |
| `error` | 사용자에게 실패가 보임 | `error_domain`, `error_code`, `error_type`, `feature` |
| `perf` | 오래 걸리는 작업이 끝남 | `operation`, `duration_ms`, `size_bucket`, `result` |

모든 이벤트: `app: "bokki-editor"`, `schema: 1`, `app_version`, `build`, `build_channel`, `locale`, `$process_person_profile: false`. `distinct_id`는 설치 단위 무작위 UUID(UserDefaults `editor_analytics_install_id`, IDFV·IDFA 금지).

## 5. 이 앱에서 보낼 이벤트 (닫힌 목록)

### `screen_view.screen`
`home` · `editor` · `timeline` · `text_editor` · `music_picker` · `export` · `settings`

### `feature_used.feature` / `action`
| feature | action | 붙일 것 |
|---|---|---|
| `project` | `new`·`open`·`save`·`close` | `value_bucket`=클립 수 구간 |
| `import` | `videos`·`from_photos` | `value_bucket`=파일 수 구간, `result` |
| `join` | `apply` | `value_bucket`=합친 수 |
| `cut` | `trim`·`split`·`delete` | — |
| `transition` | `add`·`remove` | `transition_kind`=닫힌 목록 |
| `text` | `add`·`edit`·`move` | `value_bucket`=글자 수 구간 (**본문 금지**) |
| `music` | `add`·`remove`·`volume_change` | `value_bucket` |
| `undo` | `undo`·`redo` | — |
| `export` | `start`·`cancel`·`finish` | `size_bucket`, `duration_bucket`, `resolution` |

- 프로젝트 **이름**, 파일 이름, 글자 내용, 음악 제목은 넣지 않습니다. 구간(`value_bucket`)만.

## 6. 오류·성능

- **오류**: 사용자에게 실패가 보이는 지점(가져오기 실패, 내보내기 실패, 프로젝트 열기 실패, iCloud 접근 실패)에서 `error` 한 건 — `error_domain`·`error_code`·`error_type`·`feature`만. **`localizedDescription` 금지**(파일 이름이 섞임).
- Error Tracking(`errorTrackingConfig.autoCapture`)은 **끕니다**. 이유: 영상 파이프라인 예외에 파일 경로가 붙기 쉽습니다. `error` 이벤트로 충분 — 회신에 한 줄.
- **성능**: `perf`로 ① 앱 시작 ② 가져오기 1회 ③ 내보내기 1건(`duration_ms`·`duration_bucket`·`size_bucket`) ④ 타임라인 첫 프레임. 측정 지점이 없으면 빼고 「안 쟀음」.

## 7. 개인정보 경계

**절대 넣지 않는 것**: 영상 내용, 프로젝트 이름·파일 이름·경로·URL, 글자 내용, 음악 파일 이름·제목, 사진, 위치, 연락처.
- 자유 입력은 **글자(텍스트 클립)** 뿐입니다. 길이 구간만 보냅니다.
- 세션 리플레이 금지, 자동 화면 이름 금지, 사람 프로필 없음.
- `setBeforeSend`에서 허용 키 화이트리스트 통과(모르는 키 버림).

## 8. 문서·매니페스트·라벨 (같은 커밋)

1. **`App/Sources/Resources/PrivacyInfo.xcprivacy`**: `NSPrivacyCollectedDataTypes`에 `ProductInteraction`을 더합니다(신원 비연결·추적 아님·목적 **앱 기능 + 분석**). `NSPrivacyTracking`은 `false` 그대로. 접근 API 목록은 지금 것을 그대로 두고, SDK가 쓰는 API가 새로 생기면 그때 같은 커밋에서 더합니다.
2. **`docs/STATUS.md`**: 이번 라운드가 무엇을 바꿨는지 한 줄 + 「분석: PostHog 익명 사용 기록」 결정 기록.
3. **`docs/ENGINE.md`가 아니라** 앱 쪽 문서에 분석 경로 한 절: 어디서 시작하고, 무엇을 보내고, 무엇을 보내지 않는지. 문구는 한 곳에만.
4. **`App/README.md`**(앱 구조·런치 인자): 분석 시작 지점과 「`--posthog-*` 같은 디버그 인자」를 쓰게 되면 그 자리에.
5. **`docs/store/release-checklist.md`**: 앱 개인정보 라벨에 「제품 상호작용(분석, 신원 비연결, 추적 아님)」이 들어가야 한다는 항목을 **초안으로** 더합니다. **ASC는 대표가 직접 입력**합니다.
6. **`docs/NEXT-PROMPT.md`**: 다음 세션이 생성기를 다시 돌려도 설정이 남는다는 사실을 한 줄.
7. **`bokkiyaw-site`의 `/privacy/editor/`**: 지금 「분석·광고·추적 없음」으로 적혀 있어 **틀리게 됩니다**. 다른 저장소이므로 이 세션에서 고치지 말고 회신에 「사이트 문구 갱신 필요」를 한 줄.

## 9. 비용·샘플링

- 같은 PostHog 프로젝트(미국)를 BOKKI 앱들이 같이 씁니다. `app: "bokki-editor"`가 반드시 붙어야 합니다.
- 무료 범위(스타트업 크레딧 + 제품별 월 한도) 안에서만. 유료 전환·한도 상향 금지.
- 샘플링: 이벤트 100%, 세션 리플레이 0%. 사용량이 적으므로 낮출 이유가 없습니다.

## 10. 하지 말 것

- `.xcodeproj`를 손으로 고치고 끝내지 않습니다 — **생성기에 반영**해야 다음 세션이 잃지 않습니다.
- 키를 커밋되는 파일(생성기·plist·코드)에 넣지 않습니다.
- 세션 리플레이·자동 화면 수집을 켜지 않습니다.
- 영상·글자 내용·프로젝트 이름·파일 이름을 속성에 넣지 않습니다.
- TestFlight·ASC·프로덕션 사이트를 건드리지 않습니다. `git add -A`·`git add .`를 쓰지 않습니다.
- `Package.swift`·`finalier-kit`·`bokki-encoder-kit`을 건드리지 않습니다(앱 타깃에만 추가).

## 11. 확인 기준 (이것이 되면 끝)

1. `python3 App/generate_xcodeproj.py`(또는 이 저장소가 쓰는 생성 명령)를 **두 번** 돌려도 PostHog 패키지와 xcconfig 참조가 남아 있다.
2. 빌드가 통과하고, 빌드된 앱 Info.plist에 `PostHogAPIKey`가 들어 있다(`plutil -p`).
3. 키가 있는 빌드에서 앱을 켜면 `app_open` 1건이 도착한다.
4. 영상 두 개를 가져와 이어 붙이고 내보내면 `feature_used`(`import`→`join`→`export`/`finish`)와 `perf`(`export`)가 도착하고, **파일 이름·프로젝트 이름이 없다**.
5. 글자를 하나 넣으면 `feature_used`(`text`/`add`)에 `value_bucket`만 오고 본문이 없다.
6. 키가 없는 빌드에서 SDK가 켜지지 않고 앱이 정상 동작한다.
7. `bokki-verify`·`bokki-cli` 실행이 이벤트를 보내지 않는다.
8. 기존 시험(엔진·UI)이 그대로 통과하고, 새 시험 최소 3건(키 없음 → 무전송, 화이트리스트, 목록 밖 이벤트 폐기).
9. `PrivacyInfo.xcprivacy`·`docs/STATUS.md`·`docs/NEXT-PROMPT.md`·`docs/store/release-checklist.md`가 8절대로 바뀌었다.
10. 시뮬레이터·실기기 결과를 나눠 적었다(「빌드됨」은 「화면에서 봄」이 아님).

## 12. 참고

- `pickle-bridge/README.md`, `CLAUDE.md`, `docs/STATUS.md`, `App/README.md`
- `App/generate_xcodeproj.py`(원격 패키지·xcconfig를 넣을 자리), `App/Info-extra.plist`
- 같은 조직의 선례: `taption-encoder`의 `ProductAnalytics.swift`, `BOKKI-CAM`의 `ProductDiagnostics.swift`

## 클로드 코드 회신

- 처리: 완료(키를 넣은 전송 확인은 대표 키가 있어야 함)
- 시작·끝: 2026-12-09 오전 ~ 17:40 (KST), 워크트리 `posthog-analytics`(main `ee6e899`에서)
- 커밋: `534e184` 작업, 이 문서 이동 커밋
- 바꾼 파일: `App/generate_xcodeproj.py`(PostHog SPM `posthog-ios` 3.97.2 이상·앱 타깃만, `App/Config/PostHog.xcconfig`를 앱 타깃 base configuration으로),
  `App/Config/PostHog.xcconfig`(키 빈 값, `#include? "PostHog.local.xcconfig"`; local은 `.gitignore`), `App/Info-extra.plist`(`PostHogAPIKey`·`PostHogHost`),
  `Sources/BOKKICore/UsageEvents.swift`(닫힌 이벤트·속성 목록, 값 검사, 버킷, 분당 120건 제한), `App/Sources/Analytics/EditorAnalytics.swift`(래퍼·`PostHogSink`),
  편집 모델·화면의 이벤트 지점(`EditorModel*.swift`, `RootView`·`EditorView`·`SettingsView`·`ExportViews`·`EditorSheets`·`SoundEffectSheet`, `BOKKIApp`),
  `PrivacyInfo.xcprivacy`(제품 상호작용, 신원 비연결·추적 아님), `SendLog.swift` 주석, `tools/testflight.sh`(아카이브 전 패키지 받기·`._*` 지우기),
  `App/README.md`·`docs/STATUS.md`·`test.md`(P, H6, 2-13)·`docs/TESTING.md`·`docs/NEXT-PROMPT.md`·`docs/store/release-checklist.md`·`CLAUDE.md`
- 검증: 생성기 2회 실행 결과 같음(PostHog 항목 남음) / 엔진 `UsageEventsTests` 5/5(키 없음·시험 실행 → 무전송, 화이트리스트, 목록 밖 이벤트 폐기, 분당 제한, 버킷)
  / 앱 빌드 통과, 빌드된 Info.plist에 `PostHogAPIKey`(빈 값)·`PostHogHost` / iPhone 시뮬레이터 UI 41건 중 39 통과, 실패 2건(`LayerTrimUITests`)은 main 빌드에서도 같은 실패라 이번 변경과 무관(test.md 2-13)
- 지시서와 다르게 한 것:
  - 설치 ID: `editor_analytics_install_id`를 따로 만들지 않고 PostHog SDK의 무작위 익명 ID를 그대로 씀(`personProfiles = .never`). 앱이 따로 저장하는 식별자가 없음.
  - 이벤트 검사 로직은 `BOKKICore`(`UsageEvents.swift`)에 두어 엔진 테스트로 확인했고, `Package.swift`는 건드리지 않음(SDK는 앱 타깃에만 연결). `bokki-verify`·`bokki-cli`는 `UsageReporter`를 시작하지 않으므로 보내지 않음.
  - SDK 자동 수집(화면·생명주기·요소 상호작용·세션 리플레이·오류 자동 수집·기능 플래그 미리 받기)은 모두 끔. 오류는 우리가 고른 곳에서 `error`(domain·code·type)만 보냄. `setBeforeSend`로 SDK 쪽에서도 목록을 다시 검사.
  - 키 없음·XCTest·`-ui-test`이면 SDK를 아예 켜지 않음.
- 확인하지 못한 것:
  - 키를 넣은 빌드에서 `app_open`·`feature_used`·`perf`가 실제로 도착하는지와 파일·프로젝트 이름이 없는지(확인 기준 3~5; test.md P2)
  - 실기기 전체
  - 사이트 `/privacy/editor/`와 App Store Connect 앱 개인정보 라벨(대표 확인 필요, 초안은 `docs/store/release-checklist.md`; test.md P3)
- 남은 것·확인 필요: 대표가 `App/Config/PostHog.local.xcconfig`에 키를 넣어야 전송이 켜짐(test.md P1). TestFlight·ASC·사이트는 하지 않음.
