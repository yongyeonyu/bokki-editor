BOKKI Editor(iOS, /Users/u_mo_c/Documents/BOKKI Editor, GitHub yongyeonyu/bokki-editor main) 작업을 이어간다. 모든 대답은 한국어, 질문은 객관식으로.
먼저 temp.md(남은 항목), test.md(테스트 상태), ENGINE.md(맨 아래 "Export rules, fades, canvas"·"App behaviour" 절), docs/store/release-checklist.md 를 읽어라.

상태(2026-10-19): TestFlight 빌드 19까지 업로드·VALID, main = 작업 브랜치 spatial-audio-rendered-cuts 와 동일, 워크트리 클린. 단위 테스트 78/78, 검증 키트 34/34, 실기기 3대(iPhone 11 Pro·18 Pro Max·iPad Pro) -verifyrun 34/34. 이번에 들어간 것: 자동 저장+복원, 내보내기 케어(화면 유지·알림·용량/시간), 타임라인 복사/재인코딩 표시, 소리 페이드(컷별 + 이음새 옵션), 화면 비율(9:16·1:1·16:9, 맞춤/채우기)·크기 프리셋(1080p·720p·작은 용량) 시트, 최고 해상도 클립 기준, 검증 자동 폴백.

먼저 확인할 것:
1. TestFlight 빌드 19를 폰에서 열어 사진 앨범의 영상 5개(해상도·방향이 섞인 것)를 합쳐 보기. 시뮬레이터에서는 미리보기가 비고 재생이 안 됐다(AVPlayerItem -11800/-12784, Mac에서는 같은 합성이 정상). 실기기에서도 그러면 EditorModel.makeItem/previewLayout 가 원인이고, 빌드 18부터 실패 사유가 화면에 뜬다. 원인 확정 후 수정.
2. 눈으로 확인: 볼륨바↔기기 볼륨, HDR 색, 내보내기 시트(비율·프리셋)로 만든 결과 영상.

남은 개선(우선순위 순): 미리보기에 캔버스 비율 반영, 회전/자르기, 내보내기 완료 문구(비율을 바꿨을 때도 "원본과 같은 크기"라고 나오는 안내), iPhone 18 Pro Max 코퍼스 완주(-corpus, 화면 켠 채), 실카메라 슬로모 검증, 공간/시네마틱 영상 처리.

반드시 지킬 것:
- 임시 Pro 해제(ProStore.init #else 분기의 isPro = true)는 App Store 제출 전에 제거한다. TestFlight 빌드는 지금 모두 Pro.
- 원본 영상은 절대 수정하지 않는다. 자격증명은 건드리지 않는다(ASC API 키는 Mac 파일, Issuer ID는 저장소에 없음).
- 실기기 3대와 시뮬레이터는 다른 세션과 공유한다: 쓰기 전에 /tmp/device-queue.md 에서 "사용 중"인 줄이 없는지 확인하고, 시작·끝을 모든 세션에 공지하고 표를 갱신한다. 기기 화면이 잠기면 UI 테스트가 실패한다.
- 기기 테스트는 Monitor/백그라운드로 기다린다(긴 sleep 금지).
- 작업 후 흐름: 수정 → swift test + bokki-verify → 커밋 → 브랜치 푸시 → main 빠른 병합 푸시 → 빌드 번호 올림(App/generate_xcodeproj.py의 CURRENT_PROJECT_VERSION) → 아카이브·업로드 → ASC에서 VALID 확인 → 한국어 보고(미검증 항목 명시).
