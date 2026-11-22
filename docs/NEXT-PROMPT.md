# 다음 세션 시작 프롬프트 (2026-11-21, 빌드 88 기준)

새 세션에 아래 블록을 그대로 붙여 넣는다. 라운드가 끝날 때마다 `bokki-docs-sync` 스킬이 이 파일을 새로 쓴다
(날짜, 빌드, "지금 할 일"을 `test.md`와 맞춘다). 이 파일에 사실을 복사해 두지 말고 가리키기만 한다.

```text
BOKKI Editor 작업을 이어서 한다. 한국어로 답한다.

1. CLAUDE.md의 "Start of a session" 순서대로 docs/STATUS.md, test.md, git status, git log --oneline -5를 읽고
   남은 일을 먼저 보고해라(확인하지 못한 것은 따로 목록으로).
2. 기준: TestFlight 최신은 빌드 88(0a40631), 버전 1.0에는 빌드 87이 붙어 있다. 실기기 확인은 아직 하나도 안 됐다.
3. 지금 할 일(대표 허락이 필요 없는 것만, 순서대로):
   0. 작업 트리에 커밋 안 된 수정이 있다(`FadeEnvelope`·`EditorModel` 전환 소리 충돌 고침, 도구 줄 페이드). 대표가 커밋을 말하면 `git diff`를 읽고 경로를 지정해 커밋한다.
   a. UI 테스트 3건 실패(test.md 2-3)의 원인 조사. 그 뒤 맥 부하(uptime)가 낮을 때 시뮬레이터 UI 테스트 묶음을 한 번에 돌려 결과를 docs/TESTING.md에 적는다
      (test.md 2-3, 스킬 bokki-ui-test). 시뮬레이터는 BOKKI-Editor-rows만 쓴다.
   b. 시뮬레이터에서 볼 수 있는 것을 본다(test.md 2-6: 큰 글씨, iPhone SE 폭, 도구 줄, SRT 서식·겹침).
      본 것은 test.md에 날짜·기기·빌드와 함께 [x]로 바꾼다. 시뮬레이터는 기기가 아니니 기기 항목은 열어 둔다.
   c. 코드를 바꿨다면 해당 UI 테스트를 다시 돌리고, 문서는 스킬 bokki-docs-sync 순서로 고친다.
4. 대표에게 물어야 하는 것(묻고 기다린다, 먼저 하지 않는다): 심사에 낼 빌드(87/88), App Store Connect 변경,
   TestFlight 업로드("빌드업"이라고 할 때만), 커밋·푸시, 대표 iPhone 18 Pro Max에 설치, 외장 드라이브 폴더 삭제,
   사이트 배포.
5. 끝나면: test.md의 항목을 고치고, STATUS에 한 줄, TESTING에 결과 행, docs/NEXT-PROMPT.md를 새로 쓰고,
   무엇을 확인하지 못했는지 따로 보고한다.
```

## 지금 대표 쪽에서 기다리는 것

`test.md` §1 (가격·인앱 구매 삭제·App Privacy·심사 빌드와 제출·LGPL 법적 판단)과 §3의 실기기 항목.
빌드 88의 D3(소리 크기 유지)와 E6(자막 끝 맞춤)이 가장 먼저 기기에서 볼 것이다.
