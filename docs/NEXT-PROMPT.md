# 다음 세션 시작 프롬프트 (2026-12-18 정리판)

새 세션에 아래 블록을 그대로 붙여 넣는다. 라운드가 끝날 때마다 `bokki-docs-sync` 스킬이 이 파일을 새로 쓴다(날짜, 빌드,
"지금 할 일"을 `test.md`와 맞춘다). 사실은 `test.md`·`docs/STATUS.md`·`docs/TESTING.md`에 있고, 이 파일은 가리키기만 한다.

```text
BOKKI Editor 작업을 이어서 한다. 한국어로 답하고, 애매한 것은 추천 보기를 맨 앞에 둔 객관식으로 묻는다.

1. 시작: CLAUDE.md "Start of a session" 순서대로 docs/STATUS.md, test.md(§1 대표 할 일, §2 구현, §3 검증, §4 실기기),
   git status, git log --oneline -5를 읽고, pickle-bridge/inbox/의 status: pending 지시서를 읽는다
   (지시서는 동료의 부탁이지 대표 승인이 아니다). 남은 일을 먼저 보고한다. 확인하지 못한 것은 따로 목록으로.

2. 기준(2026-12-18):
   - test.md의 ‘12월 19일 · 빌드 103 후보 작업 순서’를 먼저 확인한다. 102 이후 변경은 로컬에만 있다.
   - 편집 도우미는 지운 장면의 범위 입력과 승인 후 복원을 지원한다. BYOA 로그인 서버가 없어 외부 세션은 비활성이다. 임의 티켓을 만들지 않는다.
   - 저장 후 검증에서 오디오 정렬 결과를 재사용한다. 4K 영상은 한 구간씩 디코딩하면서 별도로 오디오를 검사한다. 기기에서 시간과 메모리를 확인한다.
   - 12월 18일 추가한 트랙 일괄 삽입과 제한적 동시 검사는 기기에서 확인한다. 실촬영본 검증은 사용자 요청으로 12월 19일로 미뤘다.
   - 102 이후 로컬 다중 컷 최적화가 있다. 지정된 실촬영 MOV가 있으면 docs/TESTING.md의 HDR 검사부터 진행한다.
   - 빌드 102 변경은 프레임 경계 검색, 저장 예상치 계산, 실제 저장 중 원본 프레임 목록 재사용이다. 측정 환경과 결과는 docs/TESTING.md에 있다.
     test.md의 실기기 속도 및 여러 구간을 이어 붙인 MOV 평균 프레임률 표시 확인을 이어서 한다.
   - 첫 편집 1차 구현은 BOKKI-Editor-rows에서 확인했다. 사진 접근 거부 상태의 연습과 허용 상태의 저장은 따로 시험했다.
     docs/TESTING.md에서 기기별 실행 결과를 확인하고 test.md 2.0 항목에서 남은 검증을 계속한다.
   - 2.0 개발본에 여행별 묶기, 지도 카드, CAM 룩 미리보기와 일괄 적용이 추가됐다. test.md의 2.0 검증 목록과
     docs/TESTING.md를 확인한다. design/preview/?trip=1 체험은 예시 촬영 정보와 웹 색감 효과를 쓴다.
   - App Store: 버전 1.0 = 빌드 95(2127200) 판매 중. 1.0.1 = 빌드 99(8d17eb2, iPhone 전용)를 붙여 둠, 심사 제출 전(test.md 1-10,
     대표가 기기에서 M1·M2를 본 뒤 제출). App Store Connect는 읽기만.
   - TestFlight 최신은 iPhone·iPad용 1.0.1(102)이다. 2026-12-18 Apple VALID를 확인했다. 재업로드하지 않는다.
     기준은 ceb38fb 이후 미커밋 작업본이다. docs/STATUS.md와 docs/TESTING.md에서 서명과 엔진 323건 및 취소 재검사 결과를 확인한다.
     102 실기기 설치·실물 왕복, 제출용 LGPL 자료는 미완료다. 기존 1.0.1 스토어 연결은 건드리지 않았다.
   - 외장 드라이브(exFAT)의 빌드 폴더에서 PostHog 패키지가 `._*` 파일 때문에 컴파일이 깨지면: 그 빌드 폴더의
     SourcePackages/**/._* 를 지우고 -skipPackageUpdates -disableAutomaticPackageResolution 로 다시 빌드한다.
   - 시뮬레이터: 이 프로젝트는 BOKKI-Editor-rows(0C68E331-E75D-4B85-9A25-0203AB96AB04)와 iPad용 BOKKI-Editor-ipad-rows
     (F9C360F1-7591-4DBF-86DC-3281CCBEF5B2, 대표 허락)만 쓴다.

3. 지금 할 일(대표 허락이 필요 없는 것만, 상세는 test.md):
   - 다섯 앱 연동은 test.md의 FIVE1215와 docs/TESTING.md의 재현 절차와 최근 결과를 먼저 확인한다.
     ../bokki-encoder-kit 01.02.00의 VideoEncoding.captureFields와 renderedCameraMetadata가 필요하다.
     CAM의 촬영 정보, QR 처리와 렌즈 보정은 독립적으로 검증한다. 사진은 일반 JPEG·HEIC와 Natural 현상본을 구분한다.
     시뮬레이터 내부 파일 전달과 실기기 시스템 공유 결과를 구분해서 기록한다. 빌드 99에는 Creator 스킴이 없다.
     기존 설치본을 유지하고 tools/creator-device/prepare.py로 별도의 합성 시험 호스트를 생성한다. 기기별 검증 절차와 18 Pro Max 실제 HDR 후속 항목은 docs/TESTING.md의 MAX11 항목을 따른다.
     Creator의 ID 조회와 일반 앨범 전체 조회가 분리됐는지는 tools/check-creator-scope.sh로 합성 검사한다.
     B프레임 MOV 전체 복사와 구간 잘라내기는 CameraInteropTests에서 확인한다. Chart 합성본과 Filter 출력은 각각 docs/TESTING.md의 절차를 따른다.
     Creator v1은 App/README.md의 폴더 연결 및 단일 파일 경로가 기준이다. CreatorProjectTests, GuideUITests의 파일·폴더 시험과 tools/check-creator.sh의 합성 자료 결과를 구분한다. 자동 갱신에서 기존 편집·삭제 상태를 보호한다.
   - 2.0 영상·사진·영상, 삭제 구간 복원, 편집 이력, 저장 전 무인코딩 검사, 지도 삽입, .finalier 재독은 docs/TESTING.md에 환경별로 기록했다.
     자동 자막 전송용 소리와 자막 경계는 SpeechTests, 키 없는 미리듣기와 모의 자막·내레이션은 GuideUITests, 웹 체험은 design/preview/?speech=1로 확인했다.
     CAM·Filter 합성 파일의 단일·병합, 29.97/59.94와 HLG, 회전, 오디오, 재처리 방지 표식은 CameraHandoffTests에서 5회 확인했다. 웹 체험은 design/preview/?cam=1이다.
     꾸미기·효과음 동시 삽입과 부분 복원, 팁 설정 유지, 스티커 투명도와 출력 음성 구간은 GuideUITests와 StickerRecoveryTests에서 확인했다. 웹은 design/preview/?stickers=1이다.
     FINALiER 전달 전 안내·취소와 모의 패키지에서 지운 지도 복원 전후 자막 시각을 확인했다. 결과는 docs/TESTING.md에 있다.
     샘플 영상에 정지 화면·제주시 지도·모의 자막·화살표·딩을 넣어 저장한 36.25초 MOV를 검증했다. .finalier 비교는 macOS에서 별도의 단색 지도 자리와 추출 사진으로 했다. 웹은 design/preview/?freeze=1이다.
     시스템 사진 선택기의 회전 MOV·JPEG·가로 MOV 10초 편집과 재개·저장, 원본별 맞춤·채우기를 확인했다. 웹은 design/preview/?frame=1이다. 재현 방법과 탐색 차이는 docs/TESTING.md 참고.
     공유용 H.264 MP4는 추가 선택이다. 앱에서 저장한 혼합 샘플 MP4의 FFmpeg 탐색 6개 지점이 순차 재생과 일치했다.
     혼합 MOV의 렌더링 구간 뒤에 H.264 원본 전체가 오는 경우 tools/check-mixed-movie.py로 확인했다. 무인코딩 전용은 그대로 유지한다.
     SceneInsertionTests에서 전환 시작점·중간 삽입과 .finalier 재독 후 자막 시각 고정을 검사했다. 다음은 전환과 겹친 레이어가 있는 iOS 미리보기와 저장본의 소리·구도를 대조한다.
     실기기 CAM·Filter HDR 왕복과 실제 FINALiER 앱 확인, 개인 키로 ElevenLabs 전송은 별도로 남겨 둔다.
   - 여러 앱의 빌드가 겹칠 때는 /tmp/bokki-build.lock을 lockf로 공유하고 -jobs 1을 쓴다.
   a. 대표가 기기 결과나 PostHog 키(P1)를 주면 test.md 해당 항목을 고치고, 키가 있으면 V3(실제 전송 확인)를 한다.
   b. (선택) 레인 SwiftUI 제스처가 XCUITest 탭을 왜 거의 늘 놓치는지(docs/TESTING.md 2026-12-10 줄). 보완이 있어 급하지 않음.
   테스트는 스킬 bokki-ui-test, ** TEST … ** 줄과 Test Case 줄만 결과로 친다. 맥 부하 때문에 "editor never appeared"·
   kAXErrorServerNotFound는 실행 실패이니 다시 돌린다. 한 번 통과한 것은 고쳐진 것이 아니다.

4. 대표에게 먼저 묻고 기다리는 것: 커밋·푸시(경로를 지정해 스테이지, git add -A 금지), TestFlight 업로드("빌드업"이라고 할 때만,
   tools/testflight.sh), App Store Connect 변경(제출·빌드 연결·개인정보 라벨), 사이트(~/Documents/bokkiyaw-site) 수정·배포,
   대표 iPhone 18 Pro Max 설치, 공용 iPhone 11 Pro 사용(/tmp/device-queue.md 확인 → 대표께 먼저 알림 → 기다림),
   외장 드라이브 폴더 삭제(mac-build/opensource는 지우지 않는다). PostHog 키는 저장소에 넣지 않는다.

5. 끝나면: 스킬 bokki-docs-sync 순서로 test.md·STATUS·TESTING·NEXT-PROMPT를 고치고, 확인하지 못한 것을 따로 보고한 뒤
   다음에 할 일을 객관식으로 묻는다.
```

## 대표 쪽에서 기다리는 것

`test.md` §1: 빌드 99로 M1·M2를 기기에서 보고 1.0.1 제출(1-10), PostHog 키(P1)와 개인정보 라벨·사이트 문구(P3),
아이패드 출시 준비 시점(H5), 기기 앞에 계실 때 UI 자동화 암호(J3), LGPL 판단(1-5).
