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
- `완료`를 눌러야 저장되고, `취소`는 변경을 버립니다(확인 창).
- 내보내기는 `CutVerifier`가 영상 바이트·표시 시각·오디오 PCM까지 계획과 일치함을 확인한 뒤에만 앨범에 저장합니다.
- 서로 다른 설정의 영상은 무손실로 이어붙일 수 없어 추가 단계에서 사유와 함께 거부합니다.
