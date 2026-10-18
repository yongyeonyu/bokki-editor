# BOKKI Editor — 테스트 상태 (2026-10-18)

| 테스트 | 결과 |
|---|---|
| `swift test` (BOKKICore) | 66/66 (기준 형식 그룹, 디졸브 모델, 원본 되돌리기, 바깥쪽 트림 테스트 포함) |
| UI 테스트 (iPhone 11 Pro, 실터치) | 13/13 (2026-10-18 최신 빌드; 홈 그리드·빠른 보기·셀렉트·묶기 탭·디졸브·속도 레인 포함). 전체 실행에서 가끔 탭이 씹혀 1개가 실패하면 단독 재실행으로 확인 |
| UI 테스트 (시뮬레이터) | 환경 문제로 실패 — 시뮬레이터에 사진 권한·영상 없음. 실기기로 돌릴 것 |
| bokki-verify (Mac, 바코드/톤 검증 + 음성 대조군) | 31/31 (기준 클립 변경 + 렌더 오디오 길이 보정 + prerendered 세그먼트 후) |
| `-verifyrun` (iPhone 11 Pro) | 31/31 (2026-10-18, 기준 클립 변경 후; 디졸브 엔진 이후 재실행은 아래 "다음에 돌릴 것") |
| 디졸브 (Mac CLI, A1→A2 0.5초) | 0.47초(14프레임)만 재인코딩, 주변 컷 복사, 엔진 검증기 통과, 총 길이 정확. 검증 키트 시나리오는 아직 없음 |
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
- iPhone 11 Pro `-verifyrun`·`-corpus` 재실행(디졸브·prerendered 변경 후), iPhone 18 코퍼스 완주, 실카메라 슬로모.
- 디졸브 검증 키트 시나리오(블렌드 프레임은 바코드로 읽히지 않아 디졸브 구간은 길이·위치만 확인하는 식으로).
- 기기에서 눈으로: 홈 묶기·필터·탭, 10초 미만 재생, 디졸브 미리보기, 속도 레인.
