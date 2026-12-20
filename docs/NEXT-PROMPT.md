# 다음 BOKKI Editor 채팅 시작 프롬프트 (2026-12-20)

아래 블록을 새 채팅에 그대로 붙여 넣는다. 상세 작업과 확인 기준은 `test.md`, 현재 제품 상태는 `docs/STATUS.md`, 실제 검사 결과는 `docs/TESTING.md`를 우선한다.

```text
/Users/u_mo_c/Documents/BOKKI Editor에서 BOKKI Editor 개발을 이어서 진행해줘. 한국어로 답해줘.

시작할 때 CLAUDE.md, docs/STATUS.md, test.md, docs/TESTING.md의 최신 항목, App/README.md, git status 및 최근 커밋을 읽고 현재 상태를 확인해줘. 다른 앱 연동은 ../BOKKI Cam/docs/bokki-apps.md도 확인해줘. 이 프롬프트보다 현재 코드와 검사 기록을 우선해줘.

현재 기준:
- main의 마지막 확인 커밋은 70dad50. 2.0 개발 변경과 BYOA rc.6 원격 의존성 전환은 커밋·푸시했고, 마지막 확인 때 작업 트리는 깨끗했어. 시작 시 다시 확인해줘.
- 공개 출시판과 2.0 개발본을 구분해줘. 마지막 문서상 판매판은 1.0(95), TestFlight는 1.0.1(102) VALID이다. 실시간 App Store 상태는 필요하면 별도 확인해줘. 새 업로드나 심사 제출은 하지 마.
- SwiftPM 루트 Package.resolved는 비공개 bokki-byoa-swift의 fe08c2fc8e790b39c65397a39771f3d3676061f7을 선택했다. 새 SDK로 Editor 앱을 실제 컴파일하는 시도는 공용 빌드 잠금 대기로 시작하지 못했다. 앱 빌드, Xcode의 Package.resolved, 후보→미리보기→사용자 승인→결과 확인의 합성 회귀를 먼저 확인해줘. 기존 결과를 rc.6의 결과로 기록하지 마.
- bokki-byoa-editor://connect만 기존 설정의 편집 도우미 화면을 연다. plist·Swift 구문·URL 5개 합성 검사는 통과했다. 실제 관리 앱→Editor 화면 전환, 거부 링크, 앱 재진입은 미검증이다. URL에서 인증·등록·복원을 실행하지 않아야 한다.
- Editor에는 인증된 제품 티켓 발급자와 운영 등록이 없어 BYOA 원격 기능은 비활성이다. 별도 관리 앱이 PIN/Face ID와 AI 연결을 담당하고, Editor는 기능 설정과 최종 복원 승인을 담당한다. 실계정 인증·유료 호출·키 전달을 대리하지 마.
- CAM 18 Pro Max의 위치 정보 제거 10.133초·15.100초 4K HEVC HLG 시험본으로 비DV 출력의 Dolby Vision 설정 추가 문제를 수정하고 삭제 보호 2구간 및 Encoder 동일 복사를 확인했다. docs/TESTING.md의 실제 시간·제약을 읽어줘. 실제 Dolby Vision 입력, Photos 및 Creator 폴더를 거친 앱 간 왕복, 저부하 반복 성능은 미검증이다.
- 영상 1·12·60컷 저장과 저장 후 검증 시간을 같은 입력·옵션·저부하에서 반복 측정하고, 프레임·오디오·색·삭제 구간 정확도를 유지해줘. 이전 단발 수치는 10배 개선의 증거가 아니다.
- BOKKI Creator v1은 CAM 작성, Editor/Filter/Encoder 읽기 전용이다. 명시된 Photos ID만 조회하고 기존 편집을 덮어쓰지 마. QR 처리, CAM 색 보정과 룩 적용 표식을 서로 독립적으로 다뤄줘.
- 최근 Editor 전용 외장 공간에서 종료된 DerivedData 약 2.0GiB와 임시 SDK 해석 캐시를 정리했다. 기존 시험 증거, 실촬영본, 앱 아카이브와 배포본은 보존했다. 다음 빌드는 실제 마운트·여유 공간을 다시 확인한 외장 전용 경로에 만들고 /tmp/bokki-build.lock, -jobs 1을 사용해줘. 외장이 부족하면 내장으로 대체하지 마.

우선순위는 ① rc.6 앱 빌드와 화면·승인 흐름 회귀 ② CAM 실촬영본의 앱 간 왕복과 Creator/Photos 권한·누락 처리 ③ 동일 조건의 다중 컷·검증 시간 측정 ④ test.md의 남은 P0 항목이다. 각각 실제 앱, 격리 호스트, 합성 시험의 근거를 구분해줘. 관련 세션과 규격 변경을 조율하되 다른 저장소나 사용자 자료를 임의로 고치지 마.

마치면 test.md에는 남은 일, docs/STATUS.md에는 바뀐 현재 상태, docs/TESTING.md에는 실행 결과와 미검증 범위를 기록하고 이 파일의 프롬프트도 갱신해줘. 기존 사용자 편집과 미커밋 작업을 보존해줘. 이번 프롬프트만으로 새 배포·스토어 제출·실계정 연결은 승인되지 않는다.
```
