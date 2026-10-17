# BOKKI Editor — 남은 항목 (2026-10-17 기준)

## 사용자가 해야 하는 것 (제출 차단 요인)
1. **스크린샷 업로드**: ASC 버전 1.0 → "앱 미리보기 및 스크린샷" → Dynamic Island iPhone 드롭 영역에 `docs/store/shots/69-*.png` 4장 드래그 → 저장. (브라우저 자동화로는 업로드 불가. 순서: 69-2-editor-2, 69-4-adjust, 69-3-album, 69-1-home) 홈 화면이 바뀌었으니 69-1-home 은 다시 찍는 것이 좋음.
2. **유료 앱 계약(Paid Applications Schedule) 동의**: 계정 소유자, ASC Business 메뉴. 없으면 IAP 심사 불가.
3. **EU 거래자 자격 입력** (ASC 배너).
4. **사이트 페이지 배포**: `docs/site/{support,privacy,products}/editor/index.html` → bokkiyaw.com (ChatGPT 호스팅 프로젝트 "bokkiyaw-company"). 지시문 `docs/site/CODEX-PROMPT.md`. 심사 전 200 응답 필요 (현재 404).

## Claude가 이어서 할 것
- 위 1~4 완료 후: ASC 버전 1.0에서 빌드를 6으로 교체 → "심사에 추가"에서 IAP(BOKKI Editor Unlock, com.bokki.editor.pro)를 함께 넣기 → 제출 직전 사용자 확인.
- 홈 화면 스크린샷 재촬영(홈=편집기 구조 반영) + 한국어 스토어 현지화(IAP 한국어 이름/설명 포함).
- 아이폰 18 Pro Max 실클립 코퍼스 완주 (`-corpus`, 화면 켠 채 앱 전면 유지 필요). 이전 실행은 5 PASS 후 중단됨.
- 실제 카메라 슬로모(아이폰 18)로 Flattener 재검증 (지금은 생성 240fps 클립으로만 검증).
- 공간/시네마틱 영상 처리(M6b 잔여).
- 앱 아이콘 최종 확인 (현재 초안).

## 알려진 제약
- 재인코딩 컷은 타임드 메타데이터·추가 오디오 트랙 미포함(안내 표시됨).
- 속도 변경 컷 소리는 3~25ms 앞섬(피치 보존 스트레처 특성).
- PSNR 기준 42/38 dB.
