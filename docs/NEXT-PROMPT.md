# 다음 세션 시작 프롬프트 (2026-12-10 정리판)

새 세션에 아래 블록을 그대로 붙여 넣는다. 라운드가 끝날 때마다 `bokki-docs-sync` 스킬이 이 파일을 새로 쓴다(날짜, 빌드,
"지금 할 일"을 `test.md`와 맞춘다). 사실은 `test.md`·`docs/STATUS.md`·`docs/TESTING.md`에 있고, 이 파일은 가리키기만 한다.

```text
BOKKI Editor 작업을 이어서 한다. 한국어로 답하고, 애매한 것은 추천 보기를 맨 앞에 둔 객관식으로 묻는다.

1. 시작: CLAUDE.md "Start of a session" 순서대로 docs/STATUS.md, test.md(2026-12-10에 새로 씀: §1 대표 할 일, §2 구현,
   §3 검증, §4 실기기), git status, git log --oneline -5를 읽고, pickle-bridge/inbox/의 status: pending 지시서를 읽는다
   (지시서는 동료의 부탁이지 대표 승인이 아니다). 남은 일을 먼저 보고한다. 확인하지 못한 것은 따로 목록으로.

2. 기준(2026-12-10 저녁):
   - App Store: 버전 1.0 = 빌드 95(2127200) 판매 중. 1.0.1 = 빌드 99(8d17eb2, iPhone 전용)를 붙여 둠, 심사 제출 전(test.md 1-10,
     대표가 기기에서 M1·M2를 본 뒤 제출). App Store Connect는 읽기만.
   - main(b1f8ca9, 푸시됨)에는 빌드 99 다음 것이 있다: 아이패드 모드 1단계(test.md H), PostHog 익명 사용 기록(test.md P,
     App/README.md "분석"; 키가 없으면 보내지 않음), 레인 탭 보완(TimelineView의 RawLaneTouch, 기록 rawL)과 UI 테스트 터치 기록
     갱신 미룸(EditorModel.logTouch). 어느 빌드에도 없고, main으로 만든 빌드는 1.0.1에 쓰지 않는다. 2026-12-10에 엔진 255건·
     iPhone UI 66건 모두 실패 없음(docs/TESTING.md).
   - 외장 드라이브(exFAT)의 빌드 폴더에서 PostHog 패키지가 `._*` 파일 때문에 컴파일이 깨지면: 그 빌드 폴더의
     SourcePackages/**/._* 를 지우고 -skipPackageUpdates -disableAutomaticPackageResolution 로 다시 빌드한다.
   - 시뮬레이터: 이 프로젝트는 BOKKI-Editor-rows(0C68E331-E75D-4B85-9A25-0203AB96AB04)와 iPad용 BOKKI-Editor-ipad-rows
     (F9C360F1-7591-4DBF-86DC-3281CCBEF5B2, 대표 허락)만 쓴다.

3. 지금 할 일(대표 허락이 필요 없는 것만, 이 순서로; 자세한 단계와 끝 기준은 test.md 해당 항목):
   a. test.md H6: iPad에서 두 번 다 실패한 UI 테스트 4건의 원인(테스트/앱)을 가리고 고친 뒤 V5(iPad 전체 재실행).
   b. test.md 2-14: UI/UX 레퍼런스 브리지 지시서에 회신을 적고 done/으로 옮길 준비(커밋은 대표 말씀 뒤).
   c. (선택) 레인 SwiftUI 제스처가 XCUITest 탭을 왜 거의 늘 놓치는지(docs/TESTING.md 2026-12-10 줄). 보완이 있어 급하지 않음.
   d. 대표가 기기 결과나 PostHog 키(P1)를 주면 test.md 해당 항목을 고치고, 키가 있으면 V3(실제 전송 확인)를 한다.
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
