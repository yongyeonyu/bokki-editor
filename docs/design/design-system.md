# 디자인 시스템 (2026-10-23, Apple 레퍼런스 반영 2026-12-01)

기준 구현: `App/Sources/Design/BOKKIDesign.swift` (토큰), `App/Sources/Design/BOKKIComponents.swift` (컴포넌트),
`App/Sources/Screens/DesignSystemView.swift` (앱 안의 레퍼런스).

이 문서는 규칙을 설명합니다. 값은 여기에 적지 않습니다 — 값의 사본은 반드시 코드와 어긋나기 때문입니다.
색·크기·간격을 확인할 때는 설정 → 정보 → **디자인 시스템**, 또는 `-design-system` 으로 앱에서 바로 엽니다.
그 화면은 화면들이 쓰는 것과 같은 코드로 그려지므로 토큰을 바꾸면 같이 바뀝니다.

## 레퍼런스 (2026-12-01, 대표 선택)

저장소 루트의 `DESIGN.md`는 getdesign.md의 Apple 분석 문서입니다(그대로 받아 둔 사본, 고치지 않음). 분위기와 토큰을
참고만 하고, 앱은 Apple HIG를 먼저 따릅니다. 가져온 것:

- **액션 색 하나**: `AccentColor` 자산이 라이트 #0066CC, 다크 #2997FF. 글자·선은 `BKColor.brand`(이 자산), 흰 글자를 얹는
  채움은 `BKColor.brandFill`(#0066CC 고정, 흰 글자 대비 5.6:1). 다크의 #2997FF 위 흰 글자는 3:1이라 채움에 쓰지 않습니다.
- **누름 반응 하나**: `BKPressStyle`(0.95로 줄어듦, 동작 줄이기면 흐려짐). 주 버튼·칩·아이콘 버튼이 씁니다.
- 주 버튼과 보조 버튼 모두 알약. 카드 모서리 18. 큰 제목은 semibold.

가져오지 않은 것: 자간 조절(SF가 크기별로 이미 조절함), 본문 17pt(레이아웃이 바뀜), 사진 아래 그림자, 상표·문구.
편집 문법의 색(노랑 선택, 시안 자석, 빗금)은 그대로입니다.

## 두 개의 세계

| | 무대 (stage) | 라이브러리 (library) |
|---|---|---|
| 어디 | 편집기 | 홈·앨범·설정·시트 |
| 표면 | 항상 검정 (`BKColor.stage` / `.chrome`) | 기기 설정을 따름 (`BKColor.surface`) |
| 글자 | 항상 흰색 (`BKColor.onMedia`) | `.primary` / `.secondary` |
| 색의 역할 | 편집에 대해 말할 때만 | 브랜드 액션에 |
| 재질 | 없음 | 머티리얼 (`BKMaterial`) |

무대 컴포넌트는 색을 `label`/`primary` 에서 **가져오지 않습니다**. 무대는 언제나 검정이므로 흰색으로 고정합니다.
(처음 이 파일을 라이브 스타일 가이드에 그렸을 때 툴바 글자가 검정 위 검정이 되어 보이지 않았습니다. 그 뒤로 규칙입니다.)

## 네 가지 규칙

1. `.system(size:)` 를 화면에서 쓰지 않습니다. 글자는 `BKFont` 의 11단계 중 하나입니다. 굵기는 단계에 속합니다 — `headline` 은 이미 semibold 이므로 `.fontWeight` 를 덧붙이지 않습니다.
2. 간격은 4pt 격자(`BKSpacing`)입니다. `2, 4, 8, 12, 16, 24, 32` 외의 값을 쓰지 않습니다. 화면 여백·바 높이처럼 구조적인 값은 `BKLayout` 에 있습니다.
3. 누를 수 있는 것은 `BKHit.min`(44) 이상입니다. 밀집한 바에서만 `BKHit.iconDense`(36)를 쓰고, 그 아래로는 내려가지 않습니다.
4. 색은 의미를 가집니다. **노랑(`BKColor.selection`)은 선택, 시안(`BKColor.snap`)은 자석** — 이 둘은 다른 뜻으로 쓰지 않습니다. 레이어 색(`layerOverlay` 등)은 타임라인·칩·시트 어디서든 같은 레이어를 따라갑니다.

## 토큰

- `BKColor` — 브랜드(`brand` 글자·선, `brandFill` 채움)/글자/표면/의미(경고·위험·성공·선택·자석)/레이어/불투명도(`disabled`, `scrim`, `veil`). 무대 위 시트는 모양이 고정이라 `onMedia`·`onMediaSecondary`·`onMediaTertiary`(글자)와 `stageField`·`stageControl`(채움)을 씁니다 — 기기 설정을 따르는 `fill` 계열은 검은 시트 위에서 사라집니다.
- `BKFont` — `hero 44` → `display 28` → `title 22` → `input 20` → `headline 17` → `body 15` → `callout 14` → `subhead 13` → `caption 12` → `micro 11` → `nano 9`, 그리고 `mono`/`monoSmall`/`ruler` (시간·수치는 모노). `input` 은 사용자가 쓰는 글(자막 입력)이라 라벨이 아니라 내용의 크기입니다.
- `BKSpacing` — `hair 1` `xxs 2` `xs 4` `sm 8` `md 12` `lg 16` `xl 24` `xxl 32`
- `BKRadius` — `xs 3` `sm 5` `md 8` `lg 12` `xl 18` `pill`
- `BKHit` — `min 44` `icon 44` `iconDense 36` `handle 18`(타임라인 손잡이: 시각 크기, 히트 영역은 별도)
- `BKLayout` — 바 높이, 레인 높이, 클립 타일, 시트 여백. 편집기와 타임라인이 **같은 상수**를 읽으므로 미리보기와 레인의 정렬이 어긋나지 않습니다.
- `BKMotion` — `quick 0.18` `standard 0.25` `spring 0.4` `toast 0.2`, `pressScale 0.95`(`BKPressStyle`)
- `View` 확장 — `bkPill` `bkMaterialPill` `bkCard` `bkHairline` `bkOverMedia`

## 컴포넌트

| 컴포넌트 | 쓰는 곳 | 상태 |
|---|---|---|
| `BKIconButton` | 상단 바, 미리보기 위 | `style(.material/.plain)`, `isActive`, `isEnabled` |
| `BKChip` | 필터, 프레임 칩, 체험 배지 | `solid/material/quiet`, `isSelected`, 아이콘 앞/뒤 |
| `BKPrimaryButton` | 화면의 단 하나의 주요 액션 | `regular/compact`, `isLoading`, `isEnabled` |
| `BKSecondaryButton` | 주요 액션 옆의 조용한 액션 | |
| `BKToolItem` / `BKToolRow` / `BKBackTool` / `BKToolRowDivider` | 편집기 하단 | `isOn` = 지금 타임라인을 움직이는 도구. `onDisabledTap` = 꺼진 채 눌리면 이유를 말함(버튼은 꺼진 그대로, 위에 덮은 투명 층이 탭을 받음) |
| `BKHintBar` | 편집기 메뉴 바로 위 안내 줄 (`docs/UX-MODEL.md`) | 줄 전체가 사용법을 여는 버튼 하나. `stateID` = 상태 이름, 테스트가 값으로 읽음 |
| `BKTransportRow` / `BKTransportButton` | 미리보기 아래 트랜스포트 행 | `kind`(`jump`/`step`/`play`/`action`)가 너비와 글리프 크기를 정합니다 — 화면은 숫자를 고르지 않습니다 |
| `BKSheetBar` | 무대 위 시트의 상단 바 | 취소 · 제목 · 완료(유일한 채움 액션) |
| `BKStageField` | 자막 입력 | 포커스 상태는 시트가 소유(줄바꿈 뒤 다시 포커스) |
| `BKStagePill` | 무대 위 조용한 컨트롤(줄바꿈·폰트·기본값 저장) | 버튼이 아니라 **표면** — `Button`/`Menu`로 감쌉니다 |
| `BKSliderRow` | 자막 크기·테두리 굵기 | 라벨 또는 글리프 쌍(`leadingImage`/`trailingImage`) |
| `BKClipTile` / `BKAddTile` / `BKRemoveBadge` | 타임라인 위 클립 스트립 | 타일은 **표면** — 탭·드래그는 스트립이 감쌉니다. ×는 그 버튼의 형제여야 탭을 받습니다 |
| `BKToast` | 편집 결과 알림 | `isError` |
| `BKBadge` | 타일 위 표시 (편집됨, 2.0×, 삭제됨) | `material`, `tint` |
| `BKProgressCard` | 가져오기·내보내기·복구 | `detail`, `cancel` |
| `BKEmptyState` | 접근 거부, 빈 앨범 | 아이콘 + 한 문장 + 기껏해야 하나의 길 |
| `BKFeatureRow` / `BKSheetTitle` / `BKSectionFooter` | 페이월, 시트, 설정 | |

**규칙: 화면에 필요한 것이 이 파일에 없으면 화면에 만들지 말고 이 파일에 추가합니다.** 화면은 컴포넌트를 배치하고
무엇을 하는지만 말합니다.

## 비활성 상태

같은 버튼을 35% 로 흐리게 만드는 것은 비활성이 아닙니다. 채워진 액션은 **중립 채움 + 흐린 글자**로 바뀌고
(`fillDense` + `labelTertiary`), 재질 아이콘은 원을 남긴 채 글자만 흐려집니다. 진행 중(`isLoading`)인 버튼은
색을 그대로 유지합니다 — 스피너가 알리는 상태를 흐리게 만들면 안 되기 때문에, 대신 탭만 삼킵니다.

## 채택 현황

적용 완료: 편집기 상단 바·툴바·토스트·**트랜스포트 행·클립 스트립**, 홈 상단 바·필터 칩·묶기 바·가져오기 카드, 앨범 그리드의 선택 배지와 색
(`BKColor.pick`), 루트 진행/빈 상태, 페이월, 설정의 바닥글, **자막 편집 패널**(상단 바·입력·칩·슬라이더·필). 타임라인은 `BKLayout` 높이를 읽습니다.

의도적으로 리터럴로 남긴 곳:

- `TimelineView` 의 `Canvas` 드로잉 내부 — 초당 픽셀에서 계산한 기하와 폰트 크기가 성능에 직결되어, 토큰 대신 계산값을 씁니다.

그 밖에 화면에 남은 `.system(size:)` 는 글리프 크기(버튼 지름에서 계산)뿐이고, 그 경우도 컴포넌트 안에 있습니다.

## 확인 방법

```
xcrun simctl launch <udid> com.bokki.editor -design-system components -lang ko
```
섹션 이름: `intro` `palette` `type` `spacing` `radius` `components` `motion` `rules`.
`components` 안에 트랜스포트(`transport`), 클립 스트립, 무대 시트(`stage-sheet`) 스펙시먼이 따로 붙어 있어
`-design-system components`로 열고 스크롤하면 그 셋에 바로 닿습니다.

컴포넌트의 히트 영역은 `accessibility-audit.md` 에 컴포넌트별로 계산해 두었습니다 —
컴포넌트를 고칠 때 그 표의 해당 줄도 같이 고칩니다.
