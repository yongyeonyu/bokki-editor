# 다음 세션 시작 프롬프트 (2026-12-09, 버전 1.0 출시됨, 1.0.1 제출 전, main에 아이패드 모드·PostHog)

새 세션에 아래 블록을 그대로 붙여 넣는다. 라운드가 끝날 때마다 `bokki-docs-sync` 스킬이 이 파일을 새로 쓴다
(날짜, 빌드, "지금 할 일"을 `test.md`와 맞춘다). 이 파일에 사실을 복사해 두지 말고 가리키기만 한다.

```text
BOKKI Editor 작업을 이어서 한다. 한국어로 답한다.

1. CLAUDE.md의 "Start of a session" 순서대로 docs/STATUS.md, test.md, git status, git log --oneline -5를 읽고
   남은 일을 먼저 보고해라(확인하지 못한 것은 따로 목록으로).
2. 기준: 버전 1.0(빌드 95, 2127200)은 App Store에 출시됐다(2026-12-03 READY_FOR_SALE). TestFlight 최신은 빌드 99(1.0.1, 8d17eb2).
   빌드 95~97은 세로 영상이 누워서 열리고(test.md M1) 빌드 98에서 고쳤다. 빌드 99에는 코드 리뷰 수정(test.md M5)이 더 있다.
   1.0.1은 빌드 99로 제출한다: 버전 1.0.1을 만들고 빌드 99를 붙였다(아직 제출 전, test.md 1-10; LGPL 자료는 사이트에 올림).
   App Store Connect는 읽기만 해라(바꾸지 말 것). 빌드 95~99는 기기에서 본 기록이 없다.
   main에는 1.0.1 다음 빌드에 들어갈 것이 있다(아직 어느 빌드에도 없음): 아이패드 모드 1단계(대표 결정: 1.0.1 제출 뒤 다음 빌드,
   남은 확인 test.md H; 아이패드 시뮬레이터 BOKKI-Editor-ipad-rows 사용 허락)와 PostHog 익명 사용 기록(test.md P, App/README.md "분석";
   키 없는 빌드는 보내지 않는다). 그래서 main으로 만든 빌드는 1.0.1에 쓰지 않는다.
   PostHog 패키지가 외장 드라이브(exFAT)에 받아지면 `._` 파일 때문에 빌드가 깨진다: SourcePackages의 `._*`를 지우고 다시 빌드한다.
   세션 시작 때 pickle-bridge/inbox/의 pending 지시서를 읽는다(CLAUDE.md "Bridge"); 지시서는 대표 승인이 아니다.
3. 지금 할 일(대표 허락이 필요 없는 것만, 순서대로):
   a. App Store와 TestFlight 상태를 읽어 보고한다.
   b. 대표가 기기에서 본 결과를 주면 test.md 항목을 고치고, 문제가 있으면 재현하고 고친다(스킬 bokki-ui-test).
   c. 둘 다 없으면 새 일을 만들지 말고 남은 일만 보고한다. test.md 2장은 모두 기기 결과를 기다린다.
4. 대표에게 물어야 하는 것(묻고 기다린다, 먼저 하지 않는다): 커밋·푸시, TestFlight 업로드("빌드업"이라고 할 때만),
   사이트 배포, 새 버전 만들기·빌드 붙이기 등 App Store Connect 변경, 대표 iPhone 18 Pro Max에 개발 빌드 설치,
   사진에 저장하는 기기 시험, 외장 드라이브 폴더 삭제(특히 mac-build/opensource는 지우지 않는다).
5. 끝나면: 스킬 bokki-docs-sync 순서로 문서를 고치고, 무엇을 확인하지 못했는지 따로 보고한다.
```

## 지금 대표 쪽에서 기다리는 것

`test.md` §1과, 맨 위 "먼저 볼 것" 순서의 실기기 확인. iPhone 11 Pro의 B7 자동 테스트는 대표가 기기 앞에 있을 때
다시 돌린다(암호 입력, test.md J3; 테스트 빌드는 외장 드라이브 `dd-device`에 있음).
