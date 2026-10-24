# 컴포넌트 접근성 감사 (2026-10-24)

대상: `App/Sources/Design/BOKKIComponents.swift` 의 컴포넌트 25개.
방법: **소스에서 읽은 값**입니다. 스크린샷이나 눈대중이 아니라 각 컴포넌트가 실제로 잡는
`.frame(...)`·`.padding(...)` 을 계산했습니다. 규칙은 `design-system.md` 규칙 3 —
"누를 수 있는 것은 `BKHit.min`(44) 이상, 밀집한 바에서만 `BKHit.iconDense`(36)까지".

## 누를 수 있는 것

| 컴포넌트 | 잡는 영역 | 높이 | 판정 |
|---|---|---|---|
| `BKIconButton` | `frame(width: size, height: size)`, 기본 `BKHit.icon` | 44 | 통과 |
| `BKIconButton(size: .iconDense)` | 같음, 36 | 36 | 통과 (밀집) |
| `BKChip` | `frame(height: .iconDense)` | 36 | **고침** (30 → 36) |
| `BKPrimaryButton` `.regular` | `frame(height: .icon)` | 44 | 통과 |
| `BKPrimaryButton` `.compact` | `frame(height: .iconDense)` | 36 | **고침** (32 → 36) |
| `BKSecondaryButton` | `frame(height: .icon)` | 44 | 통과 |
| `BKToolItem` | `frame(height: BKLayout.tool)` | 56 | 통과 |
| `BKBackTool` | 같음 | 56 | 통과 |
| `BKTransportButton` | `frame(width: width, height: .icon)` | 44 | 통과 (높이) · 폭은 아래 참조 |
| `BKSheetBar` 취소 | `frame(minHeight: .min)` | 44 | **고침** (17 → 44) |
| `BKSheetBar` 완료 | `BKPrimaryButton(.compact)` | 36 | 통과 (밀집) |
| `BKStageField` | 패딩 12×2 + 줄 높이 24 | 48 | 통과 |
| `BKStagePill` | `frame(height: .iconDense)` | 36 | **고침** (34 → 36) |
| `BKClipTile` | `frame(66, 66)` | 66 | 통과 |
| `BKAddTile` | `frame(86, 86)` | 86 | 통과 |
| `BKRemoveBadge` | `frame(.iconDense, .iconDense)` — 원은 18 유지 | 36 | **고침** (30 → 36) |
| `BKProgressCard` 취소 | `.buttonStyle(.bordered).controlSize(.large)` | ~44 | **고침** (기본 크기 ~30) |
| `BKSliderRow` | 시스템 `Slider` | — | 시스템에 위임 |
| `BKEmptyState` 액션 | `.borderedProminent` | — | 시스템에 위임 |

누를 수 없는 것(`BKToast`, `BKBadge`, `BKToolRowDivider`, `BKFeatureRow`, `BKSheetTitle`,
`BKSectionFooter`, `BKTransportActions`)은 대상이 아닙니다.

## 고친 것 — 시각적으로 달라지는 것

| 컴포넌트 | 전 | 후 | 화면에서 보이는 차이 |
|---|---|---|---|
| `BKChip` | 30 | 36 | 홈 필터 바·앨범·자막 시트의 칩이 6pt 높아짐 |
| `BKPrimaryButton(.compact)` | 32 | 36 | 상단 바 Export 알약·시트의 완료가 4pt 높아짐 |
| `BKStagePill` | 34 | 36 | 자막 시트의 줄바꿈·폰트·저장 알약이 2pt 높아짐 |

셋 다 앱이 자기 문서에 적어둔 하한(36)을 어기고 있었습니다. 값을 낮추는 대신 문서에 맞췄습니다.

## 고친 것 — 보이지 않는 것

- `BKSheetBar` 의 취소는 글자 크기만큼만 잡혀 **높이 17pt** 였습니다. 52pt 바 안에서 44pt를 잡도록
  `frame(minHeight:)` + `contentShape` 를 넣었습니다. 시각 변화 없음.
- `BKRemoveBadge` 는 30pt였습니다. 18pt 원은 그대로 두고 **히트 영역만** 36으로 넓혔습니다.
  44로 키우면 66pt 타일의 2/3을 덮어 타일 자체를 누를 수 없게 됩니다.
- `BKProgressCard` 의 취소는 `.bordered` 기본 크기(≈30)였습니다. `.controlSize(.large)` 로 44.

## 고치지 않은 것 — 판단이 필요해서 남긴 것

**1. 트랜스포트의 « » 는 폭 26pt, ⏮ ⏭ 는 28pt.** 높이는 44로 통과하지만 폭이 좁습니다.
5개를 모두 44로 넓히면 행이 152 → 220pt가 되고, 왼쪽 시간 배지(≈90) + 오른쪽 실행 취소/재실행(≈96)과
합쳐 393pt 화면에서 겹칩니다. 지금은 간격 0으로 붙여 두어 빗나간 탭이 **이웃 버튼**에 떨어집니다
(아무 데도 안 닿는 것보다는 낫습니다). 넓히려면 행의 3분할 자체를 다시 설계해야 합니다.

**2. `BKProgressCard` 가 `.accessibilityElement(children: .combine)`.** 카드 안의 취소 버튼이
카드 하나로 합쳐져 독립 요소로 잡히지 않습니다. VoiceOver 로 확인하지 못했으므로 바꾸지 않았습니다.
`.contain` 이 맞을 가능성이 높지만, 스크린 리더로 검증하기 전에는 손대지 않는 편이 안전합니다.

**3. `BKIconButton`·`BKTransportButton` 의 레이블 기본값이 `""`.** 호출부가 레이블을 빠뜨리면
빈 문자열이 되어 조용히 무명 버튼이 됩니다. `nil` 이면 시스템 이미지 이름이라도 읽히도록 바꾸는 게
낫지만, 그러면 "Back" 같은 번역 레이블과 섞여 일관성이 깨집니다. 호출부 3곳을 전부 확인한 결과
지금은 모두 레이블을 넘기고 있어 실제 결함은 없습니다.

**4. 클립 타일의 길이 글자는 흰색 + 그림자 2pt.** 규칙 6("영상 위 글자는 흰색")을 그대로 따르지만,
첫 프레임이 아주 밝은 영상에서는 대비가 4.5:1 아래로 내려갑니다. 가이드 스펙시먼에서 흰 회색
타일 위에 얹어 보면 실제로 거의 읽히지 않습니다. 고치려면 "영상 위 글자" 규칙 자체를 바꿔야 하므로
(예: 항상 아래쪽에 검은 스크림) 여기서는 값만 기록해 둡니다.

## 가이드에서 발견한 것

`BKChip` 은 `label`/`fillDense`/`surface` 를 읽습니다 — 기기 설정을 따르는 색입니다. 그런데
가이드의 무대 시트 스펙시먼은 검은 배경 위에 그것을 그려서, 라이트 모드에서 **칩 글자가 검정으로
나와 검은 배경에 묻혔습니다**. 실제 시트는 `.preferredColorScheme(.dark)` 라 앱에서는 문제가 없지만,
가이드가 앱에 없는 모습을 보여주고 있었습니다. 스펙시먼에 `.environment(\.colorScheme, .dark)` 를
넣어 실제 시트와 같은 조건으로 그리게 고쳤습니다.

## 확인

`xcodebuild … -destination 'platform=iOS Simulator'` → BUILD SUCCEEDED.
가이드(`-design-system components`)를 라이트·다크로 캡처해 칩·알약·타일이 새 높이에서도
겹치거나 잘리지 않는 것을 확인했습니다 (`build/shots/ds-audit-light.png`, `ds-audit-dark.png`).
