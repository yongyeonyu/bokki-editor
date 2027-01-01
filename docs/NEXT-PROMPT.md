# BOKKI Editor 다음 작업 인계 · 2027-01-01

```text
/Users/u_mo_c/Documents/BOKKI Editor에서 한국어로 작업해줘. CLAUDE.md, docs/STATUS.md, test.md의 다음 작업 순서, docs/TESTING.md, App/README.md와 git status 및 최근 커밋을 먼저 확인해줘. 기존 미커밋 변경과 원본, 서명본, 시험 자료를 보존해줘.

2027-01-01 ASC 기준 1.0.1(104)과 1.0(95)은 READY_FOR_SALE이다. main의 42c83e7에 반영한 편집기는 컷·자막·꾸밈·소리·색감 다섯 모드를 쓴다. QA01H는 격리된 Swift -O 앱이다. iPad 가로에서 프레임 고정은 확인했고 정지 첫 전환 지연과 실행 취소 편차가 남아 있다.

세션을 시작하면
git status -sb와 git log -3, python3 tools/asc.py builds를 확인해줘. 2027-01-01 TestFlight 1.0.2(105)는 VALID 및 내부 IN_BETA_TESTING을 확인했다. 외부는 READY_FOR_BETA_SUBMISSION이며 심사 제출은 하지 않았다. 105 설치 후 사용자 프로젝트를 보존하고 합성 사본으로 먼저 회귀를 확인해줘. 처리 상태, 테스터 배정, 실기기 통과, App Store 출시는 각각 구분해줘. 105가 처리 중이거나 이미 등록돼 있으면 다시 업로드하지 마. 이번 빌드에만 허용된 내부 저장소 예외를 다음 빌드에 적용하지 마.

지금 할 일
1. docs/qa/2027-01-01/ipad/README.md의 명령으로 F/G/H 기록을 비교해줘. waits_ms 첫 값과 전환 전후 최장 간격을 구분하고 첫 콜백을 실제 화면 표시로 간주하지 마. EditorPages.swift, EditorView.swift, TimelineView.swift와 EditorModel.swift에서 원인을 좁혀줘.
2. 300컷 타임라인에서 한 컷을 삭제한 뒤 실행 취소와 직접 복원을 각각 최소 3쌍 교차 측정해줘. p95, 최대, 34ms 초과 횟수, 메모리와 299초→300초 복귀를 기록해줘. 300컷 일괄 삭제와 구분해줘. test.md P0-1~3 순서로 정지 첫 전환, 삭제·실행 취소와 직접 복원, 화면 고정 회귀를 확인해줘. 11 Pro의 01E는 이전 코드다. 현재 iPad 결과를 다른 기기의 결과로 인용하지 마.
3. P0-4 저장·복원과 기능별 연동을 이어가되 실촬영과 합성 영상, 개발본과 출시본을 구분해줘. Creator는 CAM이 작성하고 Editor는 지정된 항목만 읽어. 일반 앱의 파형 처리는 Swift를 유지해줘.

실행 조건
빌드·계측·기기 사용 전 현행 지시와 /tmp/device-queue.md를 확인하고 선행 담당과 조율해줘. 이전 예약은 재사용하지 마. 실제 외장 마운트와 여유를 확인하고 공용 빌드는 lockf -k /tmp/bokki-build.lock 아래 직렬로 실행해줘. 기존 시뮬레이터만 쓰고 생성·복제·초기화하지 마. 실기기는 실제 인계·사용자 미사용·대상·잠금·정상 온도를 확인하고 끝나면 Hub 및 키보드 상태를 복원하고 반납해줘.

대표에게 먼저 확인할 범위
새 배포·심사·커밋·푸시, 실계정 인증 및 유료 AI 호출, 사용자 자료 변경, 외장 공간 부족 시 내장 저장소 사용은 별도 지시 없이 진행하지 마. 기존 승인 범위는 유지해줘. 종료 후 test.md, docs/STATUS.md, docs/TESTING.md와 이 인계 문서를 갱신해줘.
```
