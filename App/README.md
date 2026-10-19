# BOKKI iOS 앱

앨범의 영상을 원본 그대로 두고 컷 편집하고, 재인코딩 없이(무손실) 새 영상으로 앨범에 저장합니다.

## 빌드·실행 (시뮬레이터)
```bash
cd App
python3 generate_xcodeproj.py                 # BOKKI.xcodeproj 생성 (Sources/ 폴더를 그대로 동기화)
xcodebuild -project BOKKI.xcodeproj -scheme BOKKI \
  -destination 'platform=iOS Simulator,id=<UDID>' -derivedDataPath <빌드폴더> build
xcrun simctl install <UDID> <빌드폴더>/Build/Products/Debug-iphonesimulator/BOKKI.app
xcrun simctl privacy <UDID> grant photos com.bokki.editor
xcrun simctl addmedia <UDID> <영상.MOV>        # 시뮬레이터 앨범에 영상 넣기
```
엔진(`BOKKICore`)은 저장소 루트 패키지를 로컬 패키지(`..`)로 참조합니다. 엔진 단위 테스트는 루트에서 `swift test`.

## 구조
| 폴더 | 내용 |
|---|---|
| `Sources/Photos` | 앨범 접근(`PhotoLibrary`), 편집 데이터 JSON 저장(`ProjectStore`) |
| `Sources/Editor` | 편집 상태·재생·내보내기(`EditorModel`), 타임라인(`TimelineView`), 파형 |
| `Sources/Screens` | 앨범 그리드, 프로젝트 탭, 편집 화면, 내보내기 시트 |
| `Sources/Debug` | PhotoKit 스파이크(`-spike`) |

## 디버그 실행 인자 (터치 없이 화면 상태를 재현)
`-open N` N번째 영상으로 편집 시작 · `-demo` 분할 2번 + 가운데 컷 삭제 · `-playtest` 재생 건너뛰기 로그(`Documents/playtest.log`)
`-export` 내보내기 실행(로그 `Documents/export.log`) · `-save` 편집 데이터 저장 · `-projects` 프로젝트 탭으로 시작 · `-spike` PhotoKit 왕복 검증

## 동작 규칙
- 원본은 수정·삭제하지 않습니다. 편집 정보는 `Application Support/BOKKI/Projects/<id>.json`.
- 모든 편집은 자동 저장되고(`ProjectStore`), 앱을 다시 열면 마지막 편집이 돌아옵니다. 더보기 → "새 편집 시작"으로 비웁니다.
- 내보내기는 `CutVerifier`가 영상 바이트·표시 시각·오디오 PCM까지 계획과 일치함을 확인한 뒤에만 앨범에 저장합니다.
- 서로 다른 설정의 영상도 묻지 않고 합칩니다: 검증된 구간은 복사하고, 안 되는 구간만 자동 재인코딩합니다. 내보내기 전 시트에서 화면 비율(9:16·1:1·16:9)과 크기(1080p·720p·작은 용량)를 고르면 전체를 재인코딩합니다(Pro).

## 테스트
- 엔진·모델·타임라인 로직: 저장소 루트에서 `swift test` (macOS) 또는 `xcodebuild test -scheme BOKKIEditor-Package -destination 'platform=iOS Simulator,id=<UDID>'`.
- **실제 터치 테스트(XCUITest)**: `xcodebuild test -project App/BOKKI.xcodeproj -scheme BOKKI -destination 'platform=iOS Simulator,id=<UDID>' -only-testing:BOKKIUITests`
  드래그 스크럽, 경계 핸들 끌기, 길게 눌러 순서 이동, 핀치 줌, 재생헤드에 영상 끼우기, 프레임 저장을 검증합니다. 시뮬레이터 앨범에 영상이 있어야 하고 `xcrun simctl privacy <UDID> grant photos com.bokki.editor`가 필요합니다. 앱은 `-ui-test` 인자일 때만 정확한 상태를 담은 접근성 요소(`cutlist`)를 노출합니다.
- 추가 디버그 인자: `-touchtest`(터치 이벤트를 같은 진입점으로 재생해 로그 출력), `-lang en|ko`, `-settings`.
