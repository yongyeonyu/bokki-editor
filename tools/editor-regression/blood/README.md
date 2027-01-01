# Editor 로컬 계측과 Blood 0.0.29

[Blood](https://github.com/anomalyco/blood) 컴파일러가 있는 Mac에서만 실행한다.
외장 EditorReviewESEuLT의 여유 공간과 공용 순서를 먼저 확인한다.
이미 잠금을 가진 셸에서는 아래 명령의 lockf 부분을 생략한다.

```sh
lockf -kn /tmp/bokki-build.lock bash tools/editor-regression/blood/check.sh
# 첫 줄의 Artifacts 디렉터리를 OUT으로 지정한다.
"$OUT/editorqa" < tools/editor-regression/blood/dial.txt
```

- check.sh 인수로 기존 QA 텍스트 보고서 경로를 여러 개 지정할 수 있다.
  보고서마다 한 줄에 DIAL, RATEQA 또는 CUTPROBE 한 건을 넣는다. 한 입력은 최대 4 MiB다.
  editorqa는 통과 0, 누락·불일치 1, 기준 초과 또는 열 주의 2를 반환한다.
  check.sh는 주의 데이터를 보존하며 검증 실패만 중단한다. dial.txt는 QA31S 관측치로 경고가 예상된다.
- DIAL의 expected와 expectedPlay는 조작 전에 정한 순서와 재생 중 전환 예정 횟수다.
  trace와 play는 실제 계측값이다. T0에서만 판정한다. 34ms 초과는 화면 콜백 간격 기준이다.
  녹화 프레임 누락과 구분한다. 영상 데이터나 자막을 전송하지 않는다.
- RATEQA는 1초 번호 영상의 120·240fps 한 쌍과 두 오디오 신호를 검사한다.
  CUTPROBE는 30·120·300컷의 탐색, 편집, 재생 및 삭제 복원 순서를 검사한다.
  video24가 없는 구형 보고서로 영상 프레임 무결성을 판정할 수 없다.

## 선택적 앱 연결

외장 QA 사본의 앱 타깃 전용 Debug 설정 파일 끝에 아래 두 줄을 추가한다.
경로는 이번 실행 결과로 바꾼다. 배포 앱과 다른 타깃에는 설정하지 않는다.

```xcconfig
EDITOR_BLOOD_DIR = /absolute/path/to/run.XXXXXX
#include "/absolute/path/to/tools/editor-regression/blood/native.xcconfig"
```

arm64 기기와 arm64 시뮬레이터용 정적 라이브러리 및 C 헤더를 따로 생성한다.
연결을 요청한 빌드는 모듈 누락 시 중단한다. 설정이 없는 일반 빌드는 Swift로 실행된다.
PCM은 동기 호출 동안만 빌려주며 계산 실패 시 같은 블록을 Swift에서 처리한다.
파형은 8kHz 모노 80표본마다 최대 진폭을 기록하고 마지막 조각도 보존한다.
