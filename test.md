# BOKKI Editor — 테스트 상태 (2026-10-18)

| 테스트 | 결과 |
|---|---|
| `swift test` (BOKKICore) | 57/57 (기준 형식 그룹 선택 테스트 5개 추가) |
| UI 테스트 (iPhone 11 Pro, 실터치) | 9/9 (메뉴 정리 후: Speed 버튼, 재생헤드 삽입 고정) |
| UI 테스트 (시뮬레이터) | 환경 문제로 실패 — 시뮬레이터에 사진 권한·영상 없음. 실기기로 돌릴 것 |
| bokki-verify (Mac, 바코드/톤 검증 + 음성 대조군) | 31/31 (기준 클립 변경 + 렌더 오디오 길이 보정 후) |
| `-verifyrun` (iPhone 11 Pro) | 31/31 (2026-10-18, 같은 변경 후) |
| `-corpus` iPhone 11 Pro 실앨범 30클립 | 303 PASS / 3 FAIL(수정 후 Mac 재현 통과) / 23 정상 거부 |
| `-corpus` iPhone 18 Pro Max | 미완주 (5 PASS 후 중단) |
| 슬로모 (생성 240fps, iPhone 11 Pro) | flatten 960프레임 정확, 컷·내보내기·앨범 리드백 통과 |
| 인앱 export 리드백 (Photos 저장본 분석) | 프레임 순서 정확 |

## 실행 방법
- Mac: `swift test`, `swift run bokki-verify build/verify [filter|controls]`
- 기기: `xcodebuild build -destination id=<UDID>` → `devicectl install` → `devicectl ... launch com.bokki.editor -- -lang en -corpus|-verifyrun|-slomotest|-openslomo`
- 결과: `devicectl device copy from ... --source Documents/{corpus,verify,slomo-test}.log`
- UDID: iPhone 11 Pro 00008030-001628201AD2802E, iPhone 18 Pro Max 00008160-000E195A1140000A, 시뮬레이터 `.bokki_sim_udid`

## 다음에 돌릴 것
- iPhone 18 코퍼스 완주, 실카메라 슬로모, iPhone 11 Pro UI 테스트 9개 재실행(홈=편집기 변경 후).
