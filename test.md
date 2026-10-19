# BOKKI Editor — 테스트 상태 (2026-10-19)

| 테스트 | 결과 |
|---|---|
| `swift test` (BOKKICore) | 70/70 (기준 형식 그룹, 디졸브 모델, 원본 되돌리기, 바깥쪽 트림, 표준 프레임레이트 매핑 포함; 2026-10-19 최신 커밋 `8ce3483`) |
| UI 테스트 (iPhone 11 Pro, 실터치) | 13/13 (2026-10-18 최신 빌드; 홈 그리드·빠른 보기·셀렉트·묶기 탭·디졸브·속도 레인 포함). 전체 실행에서 가끔 탭이 씹혀 1개가 실패하면 단독 재실행으로 확인 |
| UI 테스트 (시뮬레이터) | 환경 문제로 실패 — 시뮬레이터에 사진 권한·영상 없음. 실기기로 돌릴 것 |
| bokki-verify (Mac, 바코드/톤 검증 + 음성 대조군) | 34/34 (2026-10-19 `458d966` 기준; 디졸브 시나리오 3개 포함) |
| 슬로모 코퍼스 iPhone 11 Pro (`8ce3483`) | 76 PASS / 0 FAIL (2026-10-19 완주; 조인 `slomo-240` 실패 해결) |
| 일반 코퍼스 iPad Pro (`8ce3483`) | 76 PASS / 0 FAIL (2026-10-18 완주; 슬로모 영상 없음) |
| 슬로모 코퍼스 iPhone 18 Pro Max (`8ce3483`) | 미완주: 재실행 중 기기 연결 끊김 (직전 빌드 102 PASS / 0 FAIL, 거부 7은 정상 거부) |
| `-verifyrun` (iPhone 11 Pro) | 34/34 (2026-10-19, 디졸브 미리보기 위치 수정 `458d966` 빌드) |
| 디졸브 (Mac 검증 키트) | A1+A2 0.5초, 삭제 구간 위 0.3초: 정확히 0.500/0.300초, 주변 컷 프레임 232/244개 정확, 소리 버스트 정확 |
| `-corpus` iPhone 11 Pro 실앨범 30클립 | 329 PASS / 0 FAIL (2026-10-18, 소리 형식·채널·길이 수정 후) |
| `-corpus` iPhone 18 Pro Max | 미완주 (5 PASS 후 중단 — 구버전 기록) |
| 슬로모 (생성 240fps, iPhone 11 Pro) | flatten 960프레임 정확, 컷·내보내기·앨범 리드백 통과 |
| 인앱 export 리드백 (Photos 저장본 분석) | 프레임 순서 정확 |

## 실행 방법
- Mac: `swift test`, `swift run bokki-verify build/verify [filter|controls]`
- 기기: `xcodebuild build -destination id=<UDID>` → `devicectl install` → `devicectl ... launch com.bokki.editor -- -lang en -corpus|-verifyrun|-slomotest|-openslomo`
- 결과: `devicectl device copy from ... --source Documents/{corpus,verify,slomo-test}.log`
- UDID: iPhone 11 Pro 00008030-001628201AD2802E, iPhone 18 Pro Max 00008160-000E195A1140000A, 시뮬레이터 `.bokki_sim_udid`

## 다음에 돌릴 것
- iPhone 18 Pro Max 슬로모 코퍼스를 `8ce3483` 빌드로 완주 (기기 연결 필요).
- 실카메라 슬로모(아이폰 18) 검증.
- 알려진 제약: 1/2400 s 무비 틱 단위 한계로 총 길이·소리 정렬이 최대 1틱(0.42 ms) 어긋날 수 있음 (검증은 1틱까지 허용).
- 기기에서 눈으로: 홈 묶기·필터·탭, 10초 미만 재생, 디졸브 미리보기, 속도 레인.
