# 다음 세션 시작 프롬프트 (2026-12-02, 빌드 94 기준)

새 세션에 아래 블록을 그대로 붙여 넣는다. 라운드가 끝날 때마다 `bokki-docs-sync` 스킬이 이 파일을 새로 쓴다
(날짜, 빌드, "지금 할 일"을 `test.md`와 맞춘다). 이 파일에 사실을 복사해 두지 말고 가리키기만 한다.

```text
BOKKI Editor 작업을 이어서 한다. 한국어로 답한다.

1. CLAUDE.md의 "Start of a session" 순서대로 docs/STATUS.md, test.md, git status, git log --oneline -5를 읽고
   남은 일을 먼저 보고해라(확인하지 못한 것은 따로 목록으로).
2. 기준: TestFlight 최신은 빌드 94(02c5cb4, VALID, 2026-12-02), 버전 1.0에는 빌드 87. 94에 들어간 것은 docs/STATUS.md builds 표.
   94는 아직 기기에서 보지 않았다. 94에 없는 것: 컷 도구 줄에서 삭제를 분할 바로 다음으로 옮긴 변경(`EditorTools.swift`, 커밋 여부는 git status로 확인).
3. 지금 할 일(대표 허락이 필요 없는 것만, 순서대로):
   a. 삭제 위치 변경이 커밋 전이면: 컷 도구를 쓰는 UI 테스트(GuideUITests, TimelineGestureUITests, TouchScenarioUITests)를 다시 돌려
      "editor never appeared"가 아닌 실패가 없는지 본다(스킬 bokki-ui-test). 커밋은 대표에게 묻는다.
   b. 2-2 첫 탭 빠짐(test.md 2-2): 드래그 제스처가 시작도 끝도 보고하지 않는 경우. 영상에 따라 빈도가 달라지는 이유를 찾는다.
   c. 코드를 바꿨다면 해당 UI 테스트를 다시 돌리고, 문서는 스킬 bokki-docs-sync 순서로 고친다.
4. 대표에게 물어야 하는 것(묻고 기다린다, 먼저 하지 않는다): 커밋·푸시, TestFlight 업로드("빌드업"이라고 할 때만),
   빌드 94를 1.0에 붙일지와 심사에 낼 빌드(test.md 1-4), LGPL 자료(2-1), App Store Connect 변경, 대표 iPhone 18 Pro Max에 설치,
   사진에 저장하는 기기 시험(L5 등), 외장 드라이브 폴더 삭제, 사이트 배포(1-6), 룩 파일 28개를 앱에 넣어도 되는지(출처 서면 근거 없음).
5. 끝나면: test.md의 항목을 고치고, STATUS에 한 줄, TESTING에 결과 행, docs/NEXT-PROMPT.md를 새로 쓰고,
   무엇을 확인하지 못했는지 따로 보고한다.
```

## 지금 대표 쪽에서 기다리는 것

`test.md` §1 (가격·인앱 구매 삭제·App Privacy·심사 빌드와 제출·LGPL 법적 판단)과 §3의 실기기 항목.
빌드 94를 TestFlight로 설치해 먼저 볼 것: K1~K5(필터·효과음), 디자인(2-12: 파란색·누름 효과·카드 모서리, L3),
C6·C7(타임랩스), D0·D3(전환·소리), E4·E6(자막), 그리고 묶음 A·B.
