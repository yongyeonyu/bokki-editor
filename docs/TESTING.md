# BOKKI Editor — 테스트 명령과 결과 기록 (2026-12-27 갱신)

## 2026-12-27 · 1.0.1 (104) iPhone·iPad 재제출

- 23adadd. 서명 IPA UIDeviceFamily [1, 2], PostHog 키 없음. SHA-256 2cdebd020cb39236952486d4bac92427cedc70d0799e1841901f3af63448f575. 실기기 미검증.
- TestFlight d644d42f-963b-4831-96d9-441be09942e8 VALID. 103 철회 후 104 연결. iPad 한영 스크린샷 각 3장과 미리보기 각 1편 추가. 양 기종 영상 4편 재생 URL 확인. 제출 건과 버전 모두 WAITING_FOR_REVIEW.
- 홈페이지 a38a36e. 운영 다운로드 SHA-256 소스 e1605a7b8b5607b532c1e9a5b7c4b59cba40cae26bd7d2b892f496bf1e584601, 재링크 bd9cc024e8eca6d318309a101cfebe9b2d90dcf778cf3630c97f387b117daf4c. 88개 오브젝트, 최초 비교 차이 후 같은 검증으로 세 번째 재시도 성공. 결정성 원인 미확인.

## 2026-12-27 · 1.0.1 (103) TestFlight 및 심사

- main dff2577. 아카이브와 내보내기 성공. IPA SHA-256 a5f55187795c7cd18195b33dd18a17c9c217229ecd3585b15ee7afcd9ae80e65. UIDeviceFamily [1], PostHog 키 없음. 실기기 미검증.
- Delivery 620c40ab-5e3b-4485-b6c8-c4df464ea52f, VALID. 99 → 103 연결, 심사 메모와 한영 업데이트 문구 재조회. 두 미리보기 재생 URL 확인. 제출 후 버전과 심사 건 모두 WAITING_FOR_REVIEW.
- 홈페이지 cea9369. LGPL 소스 11,733,108 B SHA-256 b96167b926c26c0b4cb6702bd731fd063ddaa7f5f1f636c56dbdc724ac7002fc. 재링크 9,223,400 B SHA-256 b3280cdd50b954e7ac792a588283ba1a812a9e2fd495c164e3dda0e834854ab1. 한영 목록과 운영 다운로드 해시 확인.
- 별도 미서명 Release 재링크에서 첫 UUID 정규화 비교 실패. 동일 입력 반복 시 두 결과 관측. 검증 변경 없이 재실행해 원본 일치와 독립 재링크 통과. 오브젝트 88개, 링크 명령 로컬 경로 0건. 결정성 원인 미확인.

## 2026-12-27 · 저장 옵션, 스티커, 자막 재검사

- 08:41~08:42 KST 시뮬레이터 앱과 UI 타깃 빌드 성공. BOKKI-Editor-rows iOS 27, 영문, 로컬 Debug. 08:42~09:23 KST Mac 1분 부하 시작 17.19, 종료 직후 84.22. 각 5회 **18/25**. 첫 편집부터 저장·재생·길이 확인, 스티커와 효과음 추가·재열기, 앨범 그룹은 각각 5/5. 오프라인 자막은 3/5로 두 번은 45초 시점에 여전히 오디오 준비 중이었다. 무인코딩 상태에서 출력 선택은 0/5. 녹화상 ‘작은 파일’을 선택하자 인코딩 필요 안내가 늘어나고 저장 버튼이 잠겼지만, 중간 높이 시트에서는 선택 행이 가려져 선택 상태를 다시 읽지 못했다.
- 저장 화면이 큰 높이에서 열리도록 하고 사용자가 줄일 수 있게 했다. 자막은 동일한 편집 시각·페이드·믹스를 유지하며 재생기와 화면 합성 지시 생성을 생략한다. 기기 내 준비 중임을 표시한다. 시험에서는 45초가 지나면 진행 표시가 있을 때만 지연을 기록하고 최대 75초 더 기다린다.
- 09:24~09:26 KST 최종 앱과 UI 타깃 빌드 성공. 09:26~09:40 KST Mac 1분 부하 23.57 → 26.71. 같은 시뮬레이터에서 **15/15 통과**. 무인코딩에서 작은 파일 선택·저장 차단·원본으로 복귀, 첫 편집부터 저장·재생·길이 확인, 오프라인 자막 준비·취소·승인·삽입이 각각 5/5. 자막은 추가 대기 0회. 미리 듣기 버튼 대기 시작부터 탭까지 6.11, 11.51, 12.04, 3.08, 2.91초로 자동화 시간을 포함한다. 실제 서비스 전송은 없었다.
- 09:41~10:02 KST 같은 최종 빌드, Mac 1분 부하 23.64 → 4.38. **25/25 통과**. 도우미 URL 진입·잘못된 링크 거부, 범위 입력 취소·승인, 삭제 장면 확인·미세 조정·다중 복원·되돌리기, 스티커와 효과음 추가·재열기, 도구 검색 후 필터 진입이 각각 5/5였다.
- 최종 두 실행의 테스트 이름을 대조해 8개 시나리오 각 5회, **40/40**을 확인했다. 최초 간헐 실패 대상 6개도 이 안에서 30/30이었다. 앱 전체 UI 시험·실기기·BYOA 계정·장시간 지연은 별도 확인 대상이다. 위의 실행별 기록과 직전 실패 이력은 함께 보존한다.

## 2026-12-27 · 앨범과 편집 UI 재현

iOS 27 BOKKI-Editor-rows, 로컬 Debug, 영문, 합성 자료와 오프라인 자막 응답. 빌드 후 공용 잠금을 반환하고 단독 시뮬레이터에서 test-without-building으로 실행했다.

- 06:32~06:43 KST, Mac 1분 부하 시작 33.09. 영상 2개 선택·병합 통과. 오프라인 자막과 그룹 탭은 app.launch()에서 각각 PID 없음과 백그라운드 실행 권한 획득 오류로 중단됐다. 결과 1/3.
- 06:43~07:46 KST, Mac 시작 48.09, 중간 표본 16.42~62.09, 종료 직후 87.71. 6개 흐름 각 5회 **24/30**. 링크 설정 진입, 범위 취소·승인, 삭제 확인·미세 조정·다중 복원과 실행 취소, 검색 후 필터 열기가 각각 5/5였다.
- 첫 편집부터 저장까지 2/5. ‘무인코딩만 허용’ 스위치를 한 번 탭하고도 3회 값이 그대로여서 저장 전 중단됐다. 이후 행 전체를 한 번에 누르는 단일 컨트롤로 바꾸고 내보내기 버튼의 활성 여부와 저장 길이 검사를 유지했다.
- 스티커와 효과음 추가·재열기 2/5. 실패 3건의 녹화 모두 추가 진행 표시가 나타났고 60초 내 선택창 닫힘을 확인하지 못했다. 당시 편집 로그에는 새 레이어가 없었다. 이후 추가 취소, 작은 미리보기 캐시, 원본 CGImage 직접 전달을 적용했다. 느린 지점의 실기기별 소요 시간은 미측정이다.

## 2026-12-27 · 병렬 코드 리뷰 후 회귀 검사

- macOS BOKKICore 전체, 05:03~05:14 KST, Mac 1분 부하 15.24 → 종료 직후 33.32. 공용 잠금과 작업 1개로 359건 실행, **358건 통과, 실패 0건, 건너뜀 1건**. TEST SUCCEEDED. 기존 파일 보호, 실패 후 임시 파일 정리, 240fps MOV의 240개 표시 시각과 종료점, 복원·레이어·빈 구간·자막 회귀를 포함했다.
- `EngineOpenItemsTests.testFramesBesideABFrameJoinDecode`는 AVAssetWriter로 만든 입력에 지정 시간대의 재정렬 구간 내부 절단점이 없어 단독 재시도에서도 건너뛰었다. 동일한 시험 번들에서 A1.mov 앞 6.5초를 libx264로 인코딩한 별도 입력(`-bf 3 -g 30 -x264-params b-adapt=0:scenecut=0`, 영상만)으로 다시 실행해 05:19에 **1/1 통과**. 보호 옵션 켜기·끄기와 보호 시 숨은 프레임 0개를 검사했다. 기존 입력은 복구했다.
- 1,000컷에서 위치 100회 조회 시 인덱스 재생성 84.40ms, 재사용 0.051ms. 동일 실행에서 두 코드 경로를 비교했다. 화면 반응 시간과 최대 메모리는 미측정이다.
- 자막 업로드 본문 준비 단계만 macOS 독립 실행 파일로 측정했다. `swiftc -O`, 64MiB 합성 입력, 앞 512바이트·뒤 32바이트, 네트워크 없이 각 3회 별도 프로세스의 `/usr/bin/time -l` 최대 RSS 중앙값을 기록했다. 기존 Data 전체 읽기·추가 134.5MiB, 파일에 나눠 쓰기 70.8MiB, 매번 autoreleasepool로 256KiB 묶음을 해제하면 **7.0MiB**. 외장 디스크에서 임시 파일 위치만 입력 옆으로 지정했다. 최종 비교에서 3회 모두 67,109,408바이트와 표본 값이 일치했다. 저장 공간을 추가 사용하며 속도 개선이나 iOS 전체 앱 수치로 해석하지 않는다.
- 05:20~05:46 KST 첫 시뮬레이터 앱·시험 타깃과 macOS `bokki-cli`, `bokki-verify` 빌드 성공. CLI 실행 9/9 통과. 세 구간 편집 계획의 JSON을 확인했고 잘못된 범위·숫자·인수 7건은 종료 코드 2, 기존 출력 파일과의 충돌은 종료 코드 1과 원래 내용 보존을 확인했다.
- 05:46~06:26 KST `bokki-verify` macOS 전체 40/40 통과. 4개 합성 원본을 새 폴더에서 생성했다. H.264, HEVC, 24·30fps, 44.1·48kHz의 중간 삭제·이어붙이기·속도·볼륨·겹침·자막을 확인했다. 한 프레임 틀린 컷, 한 프레임 빠르거나 늦은 소리, 5ms 지연, 잘못된 음량, 다른 원본을 넣은 대조군 6건도 모두 감지했다.
- 06:21~06:32 KST 메모리 보완 후 `SpeechTests` 7/7 통과 및 iOS 시뮬레이터용 BOKKI 앱·시험 타깃 재빌드 성공. Mac 1분 부하 22.89 → 33.09. 전체 macOS 359건은 마지막 autoreleasepool 추가 전 결과다.
- Swift 198개와 셸 13개, Python 9개, JS 1개 구문 검사 통과. 테스트를 제외한 단독 참조 후보는 호출부와 프레임워크 진입점을 대조했다. 스토어 스크린샷 교체 모의 시험 4건, 로컬 합성 파일 복사·재실행·동일 길이 변조·누락 검사 4건, 미리보기 탐색 7.5초 모의 검사 통과. 실제 iCloud, App Store Connect, TestFlight 및 배포용 재링크는 실행하지 않았다.

## 2026-12-27 · 다중 선택 화면 보완 후 반복 검사

03:18~04:01 KST, iOS 27 BOKKI-Editor-rows, Editor 1.0.1(102) 번호의 로컬 Debug, 영문 연습 영상. Mac 1분 부하 표본 9.56, 20.05, 완료 직후 46.44. 6개 시나리오를 각각 5회 실행해 **24/30, TEST FAILED**. 이전 10개 단회 검사와 별도다.

| 시나리오 | 통과 | 관찰 |
|---|---:|---|
| 빗금에서 바로 열기·한 프레임 조정·초기화·가운데 절반 복원·남은 두 조각 일괄 복원·되돌리기 | 5/5 | 최종 캡처에 선택된 두 항목과 복원 개수 표시. 선택 모드에서 재생 아이콘이 사라짐 |
| 도구 검색으로 필터 열기 | 5/5 | 검색 결과를 눌러 필터 진입 |
| 범위 입력·취소·승인 | 4/5 | 1회 미리보기 탭 후 승인 버튼 대기 실패. 접근성 기록에 middle half가 입력된 Which part? 창이 남아 있음 |
| 첫 편집부터 영상 저장까지 | 4/5 | 1회 저장 전 ‘복사만’ 스위치를 두 번 탭한 뒤 값 0, 기대값 1. 해당 회차는 출력 전에 중단 |
| 효과음과 스티커 동시 추가·재열기 및 프로젝트 메뉴 | 3/5 | 1회 프로젝트 내보내기 메뉴를 기다릴 때 영상 읽기 화면. 1회 소리 선택 버튼 소멸 대기 실패 당시 편집 상태는 mode=idle, sel=overlay, stills=1, 그림과 소리 추가 기록이 있고 접근성 화면에도 추가 안내가 보임 |
| 편집 도우미 URL | 3/5 | 2회 앱 시작 또는 재실행 중 PID를 얻지 못함 |

실패 원인이 앱, 자동화 입력, 접근성 갱신, 시스템 부하 중 어디에 있는지는 분리되지 않았다. 스위치나 승인 흐름이 안정적이라고 볼 수 없다. 화면 캡처와 시험별 결과 요약은 외장 HDD의 `dev-scratch/BOKKI-Editor/Recovery.ESEuLT/evidence/`에 보관했다. 실기기 반응 시간과 초보자 완주율은 측정하지 않았다.

## 2026-12-27 · 연습 영상 준비와 복원 화면 개선 후

- 01:53 KST macOS Debug, 완료 시 부하 5.18. EditProjectTests 66, TracksTests 15, EditorAgentTests 4, RestoreRecoveryTests 4, StickerRecoveryTests 4, TimelineInteractionTests 19, TransitionStyleTests 3. 총 115/115 통과. 기존 114건을 포함한다. 샘플 여섯 개의 표시 시각·동기 프레임·안전한 양끝·재정렬 여부·음성 범위와 영상 끝이 실제 스캔과 일치했다. 1,000컷 100회 조회는 매번 인덱스 생성 87.71ms, 만든 뒤 재사용 0.054ms였다.
- 01:53~02:04 KST iOS 27 BOKKI-Editor-rows, Editor 1.0.1(102) 번호의 로컬 Debug, Mac 부하 관측 5~36. 연습용 6영상 열기, 분할·삭제·미리보기·부분 복원·저장, 전체 복원, 부분 복원 뒤 재열기와 되돌리기, 범위 입력 취소·승인, 직접 열기·프레임 이동·초기화·두 장면 일괄 복원과 되돌리기, 검색으로 필터 열기, 왼쪽 지우기·복원, 스티커·효과음, 편집 도우미 링크까지 10/10 통과. 캡처에서 다중 선택 안내와 시간 대비를 확인하고 선택 중에는 재생 표식을 숨기고 안내와 대비를 보완했다.
- XCUIApplication.open으로 쿼리와 추가 경로를 거절하고 정확한 주소로 편집 도우미 화면만 열었다. 외부 전송 스위치 비활성과 승인 버튼 미표시를 확인했다. 실제 BYOA 관리 앱 실행·사용자 승인·계정 연결·키체인 세션 복구·유료 호출은 검증하지 않았다. 미인증 앱에 원격 세션을 주입하지 않았다.

## 2026-12-27 · 앱 빌드와 복원 회귀

- Editor 1.0.1(102) 번호를 유지한 로컬 개발본. 첫 빌드는 시작 때 rc.6을 해석했고 병행 작업에서 추가한 HubKeychain.loadValidated가 해당 SDK에 없어 실패했다. 루트·앱 패키지 모두 BYOA Swift 1.0.0 (7e39d4d)으로 일치시킨 현재 작업 트리에서 기존 loadValidated 호출을 유지했다. 00:04 KST BOKKI-Editor-rows 대상 build-for-testing이 TEST BUILD SUCCEEDED로 끝났다. 배포·심사용 아카이브와 실계정 연결은 시험하지 않았다.
- 첫 화면 시험은 00:47~01:22 KST, BOKKI-Editor-rows, Mac 부하 37~112에서 3/9 통과. 원본 재생·전체 복원, 부분 복원 뒤 다시 열고 되돌리기, 검색으로 왼쪽 지우고 바로 복원은 통과했다. 앱 PID 확인 2건, 연습 편집 진입 2건, 스티커 삽입 대기와 검색 키보드 응답에서 각각 1건 실패했다. 실행 중 샘플링에서 연습 영상 준비는 FrameGrid.load가 AVAssetReader의 다음 샘플을 기다렸고, 검색창은 UIKit 키보드 대기 상태였다. 장치 자체 성능과 구분한다. 후속 변경에서 연습 영상 6개 프레임 정보 재사용, 읽기 단계 안내, 분류 버튼과 한쪽 지우기 설명을 추가했다.
- 00:05 KST macOS Debug, 완료 시 1분 부하 13.25. EditorAgentTests 4, RestoreRecoveryTests 4, StickerRecoveryTests 4, TimelineInteractionTests 19, TransitionStyleTests 3, 총 34/34 통과. 합성 후보 승인·취소·승인 도중 변경 거절, 완료 응답 유실 뒤 재열기, 계정 격리, 부분 복원 후 합성 투명도·소리 구간을 포함한다. 이전 80건과 합계 114건이다.

## 2026-12-26 · 지운 장면 복원과 다중 컷 위치 계산

- macOS Debug, Xcode BOKKICore, 23:41~23:43 KST, 완료 시 Mac 부하 14.52. EditProjectTests 65건, TracksTests 15건 총 80/80 통과. 삭제·전환·속도 혼합 시작점, 빈 구간과 삭제 후 재생 위치, 일괄 복원 원자성 및 저장 이력, 프레임 경계 중복을 검사했다. testLongTimelineLocation의 1,000컷 100회 조회는 매번 인덱스 생성 124.17ms, 한 번 만든 인덱스 재사용 0.077ms였다. 변경한 엔진의 두 경로를 비교한 단회 측정이다.
- 기준 ae32a5f 이후 로컬 작업. macOS Swift 6.4.2의 독립 검사에서 기존 위치 계산과 변경한 인덱스에 동일한 합성 1·12·60컷을 넣었다. 프레임과 재생 시각은 CoreMedia를 사용하고 프로젝트 자료형은 시험용으로 단순화했다. 각 123건씩 총 369건에서 컷 번호·소스 시각이 일치했다. 전환 길이보다 짧은 삭제 조각과 마지막 시각, 범위 밖을 포함한다. 재생 인덱스는 기존 순차 계산과 1,289개 시각이 일치했다. 중복 시각을 포함한 10만 개 프레임 표에서 40개 범위와 일괄 복원의 잘못된 ID 거절·정상 처리를 확인했다.
- Mac의 1분 부하 평균은 검사 전후 32~40 수준이었다. 60컷의 123회 조회는 독립 Swift 인터프리터에서 기존 방식 약 2,660~8,748ms, 미리 만든 인덱스 약 0.21~0.31ms였다. 전자는 결과 배열 작성, 후자는 일치 확인이 포함된다. 인덱스 생성, 미디어 디코딩, 화면 그리기는 측정 밖이다. 기기 체감이나 저장 속도의 개선 배율로 사용하지 않는다.
- Swift 드라이버가 exFAT 임시 경로에서 종료되어 외장 HDD의 Editor 전용 HFS+ 작업 볼륨을 사용했다. 공유 빌드 잠금 대기와 실제 빌드·시험 성공은 구별한다.

## 2026-12-20 · Editor 전용 임시 빌드 공간 정리

실제 마운트를 확인하고 사용이 끝난 외장 HDD `dev-scratch/BOKKI-Editor/tf-build/dd-archive`(재생성 가능한 DerivedData 약 2.0GiB)와 `TaptionEncoderWork2/EditorRC6`(해석 캐시·대기 로그 약 644KiB)을 정리했다. 두 마운트의 여유 공간 표시는 같은 공유 저장 공간을 반영해 중복 합산하지 않는다. 정리 전 약 6.8GiB에서 후 약 8.8GiB로 증가했다. 앱 아카이브·배포본, 실촬영본과 시험 결과, 소스는 보존했고 Git 작업 트리는 깨끗했다.

## 2026-12-19 · BYOA 전용 앱 열기와 rc.6 의존성

`bokki-byoa-editor://connect`만 설정의 편집 도우미로 이동한다. 쿼리, 추가 경로, 다른 호스트를 붙인 링크는 처리하지 않는다. 기존 Creator 링크와 일반 영상 파일 열기는 유지한다. plist 형식, Swift 구문, URL 5개 합성 사례가 통과했다. 링크 자체는 인증, 등록, 복원을 수행하지 않는다. 실제 앱 화면 전환과 관리 앱 간 왕복은 아직 확인하지 않았다.

공용 Swift SDK는 비공개 `bokki-byoa-swift`의 rc.6 커밋 `fe08c2fc8e790b39c65397a39771f3d3676061f7`로 고정했다. SwiftPM `resolve`가 이 커밋을 선택했고 루트 `Package.resolved`에 기록했다. 앱 Xcode 빌드는 공용 빌드 잠금이 다른 프로젝트에 점유되어 시작하지 못했다. 실제 앱 컴파일과 관리 앱 왕복은 후속 검증이 필요하다.

## 2026-12-19 · 실촬영 HLG 형식 보존 재검증

CAM의 위치 정보 제거 시험본 10.133초(304프레임)와 15.100초(453프레임)를 입력으로 사용했다. 두 파일 모두 3840×2160 HEVC Main 10, HLG, BT.2020, AAC다. 삭제 보호를 켠 두 구간 편집과 CutExporter.exportVerified, Encoder LosslessCopy 바이트 일치가 각각 통과했다. 출력은 HLG·BT.2020과 회전 및 AAC를 유지하며 원본에 없던 Dolby Vision 프로필 설정이 생기지 않았다. VideoToolbox 자동 HDR 메타데이터 삽입을 일반 HLG 원본에 한해 비활성화한 결과다. HEVC 레벨과 설정 바이트는 재인코딩으로 변경됐으므로 원본과 동일하다고 기록하지 않는다. 재인코딩된 컷의 카메라 시간 메타데이터 트랙은 출력에서 빠진다.

10초 본의 첫 검증 포함 처리 시간은 약 285.72초, 15초 본은 약 179.28초다. 입력과 실행 시점이 달라 속도 개선율로 해석하지 않는다. 같은 10초 파일을 순차 재측정했을 때 기존 계산 107.80초, 새 배열 접근 방식 171.92초였다. 다른 시간대의 측정은 기존 163.64초, 새 방식 146.95초로 순서가 뒤집혔다. 개선이 재현되지 않아 배열 접근 변경은 되돌렸다. 같은 10초 출력의 검증만 따로 돌릴 때 내보내기가 사용한 옵션을 전달하지 않아 불일치했고 비교 대상에서 제외했다. 관련 회귀 35건 통과.

## 2026-12-19 · BYOA-MANAGER-02

Editor 설정 → 편집 도우미에 BYOAAppSettings를 적용했다. PIN과 Face ID는 별도 관리 앱 담당이다. Editor의 기기 내 범위 입력은 기본 켜짐, 외부 후보 전달은 기본 꺼짐이다. 인증된 세션이 없어 실제 등록 여부와 연결 수는 미확인이다. 연결 상태는 복원 실행 권한을 부여하지 않는다.

Mac 합성 회귀 94건 통과. 제품명만 포함하는 관리 링크와 후보 전달 조건 8개 조합을 검사했다. arm64 iOS Simulator Debug 앱 빌드 성공. 앞선 범용 시뮬레이터 빌드의 x86_64 FFmpeg 브리지 링크 실패는 남아 있다. 실제 관리 앱 전환과 운영 권한 조회는 미검증이다.

## 2026-12-19 · BYOA-PIN-06 (관리 앱 통합으로 개별 설정 비활성)

Mac Debug 합성 검사 92건 통과. DevicePINTests 두 건은 ASCII 숫자 길이, 확인 불일치, 초기 생체 인증 비활성, 오입력 5회 후 재시도 제한과 직렬화 후 복구를 검사했다. 실제 키체인·Face ID·App Attest·익명 세션 발급은 검사하지 않았다. iOS 외 플랫폼은 기기 연결을 제공하지 않는다.

## 2026-12-19 10:04 KST · BYOA-LIVE-05

EditorAgent에서 참조하는 로컬 BOKKI BYOA 1.0.0-rc.5 소스로 Mac Debug 회귀 검사 90건 재실행, 실패 0건. 이전 결과와 합산하지 않는다. 공개 GET /healthz는 HTTP 200과 connection-only, MCP 보호 리소스 안내는 HTTP 200과 지정된 MCP 리소스 일치를 확인했다. 운영 서버의 배포 버전은 이 결과만으로 확인할 수 없다. Editor에 인증된 로그인과 단회 티켓 발급자를 연결하는 경로가 없어 실계정 인증과 권한이 필요한 도구 조회는 실행하지 않았다.

## 2026-12-19 · BYOA-REV05

Mac Debug에서 RestoreRecoveryTests 4건과 기존 회귀 검사 86건 통과. Swift SDK에 합성 전송기를 주입해 승인 중 후보 무효화, 취소와 다른 후보 유지, 대기 요청 거절과 계정 분리, 완료 응답 유실 후 동일 계정으로 연결 객체를 다시 만들어 영수증 확인과 재실행 차단을 검사했다. UI 이탈은 작업 취소로 모사했다. 실제 앱 종료·재실행, 실계정과 서버, 기기 UI는 검사 범위에서 제외했다.

RestoreJournal은 편집 직전 명령을 선점하고 적용과 보고 확인을 구분한다. 적용된 명령은 연결 시 BYOAHub.recover로 대조하고 서버가 실행 중이면 같은 영수증으로 완료만 보고한다. 선점 후 적용 여부를 확인할 수 없는 명령은 자동으로 재실행하거나 완료로 보고하지 않는다.

## 2026-12-19 · CAM 실촬영 4K HDR과 실기기 분리 검사

Editor Checks 별도 호스트에서 11 Pro 36/36(67.898초), 18 Pro Max 36/36(45.654초) 통과 후 기기 잠금 반환. 각 기기에서 CameraHandoff 8, CameraInterop 14, CreatorDevice 5, CreatorProject 5, EditorAgent 4건을 실행했다. 실제 Photos와 계정은 사용하지 않았다.

합성 4K HLG 90프레임 무음 MOV에서 [0,30)과 [60,90)을 번갈아 사용했다. Debug에서 copyOnly와 requireCleanCuts를 켠 CutExporter.export와 CutVerifier.verify를 순서대로 한 번씩 측정했다. 각 출력은 30×구간 수 프레임과 검증 통과를 확인했다. 측정 종료 시 열 상태는 모두 정상이다. Photos 저장과 원본 그리드 로딩은 제외했다. 이전 버전과의 속도 비교용 수치로 쓰지 않는다.

| 기기 | 구간 수 | 작성(초) | 검증(초) |
| --- | ---: | ---: | ---: |
| 11 Pro | 1 | 0.069 | 0.052 |
| 11 Pro | 12 | 0.184 | 6.174 |
| 11 Pro | 60 | 1.039 | 31.823 |
| 18 Pro Max | 1 | 0.025 | 0.019 |
| 18 Pro Max | 12 | 0.071 | 5.243 |
| 18 Pro Max | 60 | 0.226 | 28.410 |

### Mac에서 실촬영 파일 검사

- 삭제 보호 2구간은 tools/check-hdr-join.swift에서 시험용으로 [0,32), [64,96) 프레임을 지정하고 copyOnly=false, requireCleanCuts=true, conformJoins=true로 실행했다. CutExporter.exportVerified 통과. 두 구간 모두 재인코딩됐으며 시간 메타데이터 트랙 누락 경고가 있었다. 출력은 64프레임, 2.133333초. Encoder LosslessCopy 후 cmp 일치, CAM --whole-copy 영상 64패킷과 오디오 1트랙 변경 없음.
- **원본 대비 형식 일치 실패**. 원본과 편집본은 3840×2160 Main 10, HLG BT.2020, 제한 범위, 회전 −90°, AAC LC 48kHz 스테레오가 같다. ffprobe에서 HEVC level 150→156, 영상 설정 해시 변경, 원본에 없던 Dolby Vision 프로필 8 설정 레코드가 편집본에 생겼다. 복사 모드 5구간은 level 150, DV 레코드가 없다. 재인코딩 후 설정 해시 변경 자체와 DV 프로필 추가를 구분한다. 실제 동적 메타데이터 생성 여부는 미확인. 고부하 Mac Debug 실행 중 QualityVerifier.psnr → lumaGrid 10비트 루프가 관찰됐다. 기기 Release 성능으로 해석하지 않는다.

- CAM이 iPhone 18 Pro Max로 촬영한 위치 정보 제거 사본 1개를 사용했다. ffprobe로 HEVC 3840×2160, 10비트, 30fps, HLG, BT.2020, 304프레임을 확인했다. CAM에 따르면 원본과 사본의 영상·음성 패킷 해시와 시각이 일치했다.
- Mac Debug bokki-cli cut --no-privacy --verify. 0·64·128·192·256번 프레임에서 시작하는 각 32프레임 구간을 순서대로 반복해 5·12·60구간을 검사했다. 모두 CUT VERIFIED. 60구간은 64초, 표시 1,920프레임, 각 구간 PCM 51,200샘플과 이음매 디코딩 일치. 세 출력 모두 HEVC 4K HLG BT.2020과 AAC 유지. 숨은 프레임을 허용하는 복사 경로이며 배포용 삭제 보호 판정에서 제외한다.
- 첫 32프레임의 CLI 기본 설정은 경계 재인코딩 실패 후 복사 경고와 숨김 프레임 1개, 표시 영상·PCM 일치를 보고했다. 같은 설정 5구간은 고부하에서 7분 경과 후 중단했다. HEVC 키프레임 뒤에 더 이른 시각의 프레임이 있어 키프레임만으로 안전한 경계를 판단할 수 없다. AppSettings의 requireCleanCuts는 별도로 검사한다.

## 2026-12-18 · 편집 도우미와 검증 취소

- Mac Debug, 공용 빌드 잠금과 단일 작업 사용. 첫 86건 중 1건에서 테스트가 전체 타임라인과 저장 길이를 혼동했다. 지운 구간을 포함한 4초와 실제 저장 2초를 각각 단언하도록 고친 뒤 86건 통과했다. EditorAgentTests 4건에는 기기 내 문장 해석, 승인 전 변경 차단, 범위·버전 변경과 중복 승인 거부, SDK 합성 초대·권한·회수·영수증, 읽기 작업 취소가 포함된다. 재실행 대기 직후 1분 평균 부하 24.44.
- 같은 빌드의 추가 68건 통과(시작 부하 21.79). CameraHandoff, CameraInterop, CreatorProject, FinalierExport, FinalierTemplates, MixedMovieTiming, ProjectFormat, Speech, StickerRecovery, SubtitleTime 대상. 외부 API 전송이나 실기기 왕복으로 계산하지 않는다.
- BOKKI-Editor-rows 시뮬레이터, 개발 빌드 번호 102. 실행 직전 부하 11.47. GuideUITests.testDescribeRemovedRangeCancelAndApprove와 testReopenAndUndoPartialRestore 2건 통과 후 시뮬레이터를 종료했다. 첫 검사는 영어 middle half 입력·취소·재입력·승인을, 두 번째는 기존 부분 복원 후 프로젝트 재실행·실행취소·재실행·다시 실행을 확인한다.
- BYOA rc.3 공개 상태와 MCP 보호 리소스 안내가 각각 HTTP 200으로 응답했다. connection-only 모드와 리소스 일치만 확인했다. 제품 계정 인증, 실제 에이전트 요청·회수, 원격 실행 결과 반영은 확인하지 않았다.

## 2026-12-18 16시 22분 · 저부하 저장 후 검증 재측정

Mac Debug에서 아래 12구간 합성 MOV를 고정하고 CutVerifier.verify 호출부터 반환까지 측정했다. 파일 작성·Photos 저장은 제외했다. 1분 평균 부하 7.90~9.52에서 각 버전 예열 1회를 제외하고 순서를 번갈아 해상도별 6쌍을 비교했다.

| 입력 | 기존 중앙값 | 수정 중앙값 | 시간 감소 | 수정본이 빠른 쌍 |
|---|---:|---:|---:|---:|
| 4K HEVC 10비트 HLG | 2535.19 ms | 2020.93 ms | 20.3% | 4/6 |
| 720p H.264 | 567.90 ms | 477.61 ms | 15.9% | 4/6 |

예열 포함 28회 모두 성공했다. AAC 최대 오차 12개가 각각 2e-6 이하임을 확인하고 해당 수치만 정규화한 보고서가 일치했다. 회귀 테스트 23건(오디오 경계·정렬 2, 비연속 편집과 보고 순서 1, ExportPlanner 20)도 통과했다. 실제 iPhone 촬영·기기 성능은 별도다.

## 2026-12-18 · 저장 후 검사만 독립 비교

바로 아래 합성 파일의 12구간 저장 결과를 변경 전후 CutVerifier.verify로 각각 다시 읽었다. 4K HLG와 720p 정상 파일 모두 통과했다. 12개 오디오 검사별 최대 오차는 8.2e-8 이하(기준 2e-6)였다. AAC 디코더의 실행별 수치 차이를 제외한 보고서가 같았다. 외장 디스크와 동시 빌드 부하가 커서 1회씩 측정한 4K 150.14 → 39.25초와 720p 13.34 → 28.94초는 배속 근거로 쓰지 않는다. 낮은 부하의 실기기에서 재측정해야 한다.

720p 별도 복제본의 5번째 구간에서 영상 한 비트를 바꾸면 양쪽 검사 모두 15번째 프레임과 이음매 오류를 보고했다. 손상된 이음매에서 디코딩에 성공한 장수는 15장과 13장으로 달랐다. AAC 패킷 하나를 같은 길이의 다른 패킷으로 바꾼 경우 양쪽 모두 구간 5의 PCM 최대 오차 0.112로 실패했다. 합성 4초 PCM의 양 끝과 2초 직전·직후 오류, 허용 범위 안 최대 오차와 샘플 수 테스트 및 정렬 전수 탐색 대조 통과.

## 2026-12-18 · 12개 구간 실제 MOV 저장 비교

Mac Debug BOKKICore, 외장 HFS 작업 볼륨, 합성 30000/1001 B프레임 영상과 48 kHz 스테레오 AAC. 같은 원본에서 60프레임 간격으로 30프레임씩 12회 선택. copyOnly와 requireCleanCuts를 켜고 exportVerified 호출부터 검증 완료까지 측정했다. 변경 전후와 역순 두 묶음에서 매번 예열 1회 제외, 각각 6회 중앙값이다. 앱 화면과 Photos 저장은 포함하지 않았다.

- 4K HEVC HLG 10비트 전체 3.510 → 2.640초. 작성 단계는 0.222 → 0.235초. 첫 순서 전체 2.914 → 2.010초, 역순 전체 3.779 → 3.551초. iOS 4K는 메모리 때문에 병렬 검사를 사용하지 않는다.
- 720p H.264 전체 2.363 → 0.974초. 초기 변경 전 묶음에 22초 이상 두 번이 포함되어 변동이 크다. 해당 묶음을 별도 재측정한 대조군으로 바꾸면 1.222 → 0.974초, 작성 0.116 → 0.111초.
- 57건 통과. 기존 55건에 편집 목록 경계·중복·공백과 실제 역순 구간 4개 저장 및 보고 순서 검사 추가. 각 묶음 마지막 파일에서 원본 360프레임의 압축 데이터, 출력 프레임 시각, 변경 전후 오디오 586패킷 및 영상 패킷 해시와 PTS·DTS·길이를 대조한다. 4K는 BT.2020 HLG 확인. 실촬영·기기 검사는 별도다.

## 2026-12-18 · 빌드 102 이후 다중 컷과 HDR 전달

격리된 Mac Debug 모듈에서 Compatibility 10, AudioMix 6, CameraInterop 12, CameraHandoff 8, ExportPlanner 19건을 재실행했다. 55건 모두 통과. 빌드 102 이후 로컬 변경이며 실기기 실촬영 결과는 없다.

시험용 원본이 지정되면 아래처럼 읽기 전용으로 열고 새 외장 경로에만 출력한다. 실행 전 실제 외장 마운트와 여유 공간을 확인한다. `TMPDIR`은 외장 SSD 위에 있는 프로젝트별 작업 볼륨의 디렉터리다. 체크 도구는 독립적으로 복사 가능한 GOP를 최대 12개 건너뛰며 선택한다. 형식·회전·HDR·카메라 처리 상태 및 Encoder 복사본을 검사한다. 실제 Photos 권한과 앱 전환은 별도로 확인한다.

```bash
X=/Volumes/외장형HDD/dev-scratch/BOKKI-Editor
P="$X/dd-core/Build/Products/Debug"
export TMPDIR=$(mktemp -d /Volumes/TaptionEncoderWork2/EditorHDR.XXXXXX)
lockf -k /tmp/bokki-build.lock xcrun swiftc -parse-as-library -O -j 1 -swift-version 5 -target arm64-apple-macos26.0 \
  -I "$P" -module-cache-path "$X/dd-core/ModuleCache.noindex" "$P"/*.o tools/check-hdr-join.swift -o "$TMPDIR/check"
"$TMPDIR/check" "$INPUT_MOV" "$TMPDIR/output"
python3 -B "../BOKKI Cam/Scripts/check_bokki_video.py" --whole-copy "$TMPDIR/output/editor.mov" "$TMPDIR/output/encoder.mov"
```

- 합성 HEVC 3840×2160, 10비트 HLG/BT.2020, 30000/1001, AAC 스테레오, 720프레임. 60프레임마다 앞 30프레임씩 12구간을 사용했다. AVFoundation mdta로 CAM 처리본·렌즈 보정·QR 처리 표시를 기록했다. FFmpeg만으로 생성한 별도 메타데이터는 AVFoundation에서 itsk로 읽혀 동일 시험용으로 사용할 수 없었다.
- 최종 HFS 외장 작업 볼륨에서 이전·이후·이후·이전 순서로 회당 예열 한 번과 본 측정 세 번을 실행했다. 4K 작성과 검증 시간 중앙값은 84.97→39.80초, 118.93→78.63초였다. 실행별 편차가 크다. 이전 시도에서 4K 중간 프레임까지 검사했을 때 20.41→33.87초로 느려진 사례가 있어 최종 코드는 720p 이하에서만 검사 범위를 넓혔다.
- 같은 순서의 720p 12컷은 36.12→33.89초, 32.63→32.82초로 거의 차이가 없었다. 이전 exFAT 반복 비교에서는 12.39→10.72초, 12.64→10.80초였다. 500개의 동일한 형식에서 기준 영상 선택 함수만 따로 5회 측정한 중앙값은 720p 77.20→0.32ms, 97.54→0.37ms, 4K 77.58→0.91ms, 136.86→0.97ms였다. 파일 열기와 영상 출력 시간은 이 함수 측정에서 제외했다.
- 마지막 결과마다 FFprobe로 편집 리스트를 제외한 영상 360패킷의 해시를 선택한 원본과 비교했다. 표시 시각은 i×1001/30000으로 일치했다. 변경 전후 영상·오디오 패킷의 PTS, DTS, 길이, SHA-256이 모두 일치했다. Encoder 공용 엔진의 MOV 복사 결과는 파일 전체 바이트까지 같았다. 기존 FFprobe 평균 FPS 표기 차이(28125/1001)는 남아 있다.

## 2026-12-18 · 이음매 검사와 내보내기

- iPhone 11 Pro에서 별도 Editor Checks 31/31 통과. 4K 10비트 HEVC 30000/1001 HLG 태그 합성본 90프레임 중 처음과 마지막 30프레임씩 무인코딩으로 저장해 시각, 3840 너비, HLG 전달 함수를 확인했다. 앱 설치본·개인 앨범은 쓰지 않았다. HDR 실촬영과 실제 앱 간 전환은 별도다. 재현용 호스트 생성 명령은 `python3 -B tools/creator-device/prepare.py "$(mktemp -d)" --4k-hlg`. 실기 검사는 생성한 시험 프로젝트에 같은 시험과 합성본을 직접 추가해서 수행했다.
- Mac Debug 엔진 초기 323건 중 322건 통과, 1건 건너뜀. 자동 생성된 영상에서 재정렬 그룹 내부의 종료 경계를 못 찾아 빠진 `testFramesBesideABFrameJoinDecode`를 아래 720p pattern.mov로 별도 실행했다. privacy 활성 시 1.868533초 계획이 1.868467초로 짧아지는 문제를 발견했다.
- 아래 AAC 벤치마크를 변경 전·후·후·전 순서로 두 묶음 실행했다. 12컷 제작과 검증을 합친 3회 중앙값(초)은 첫 묶음 24.59→16.63, 15.33→6.26, 둘째 20.21→24.44, 71.62→6.27이었다. 동시 작업 부하가 크게 변해 일정한 배율을 입증할 수 없다. 각 비교에서 마지막 MOV의 패킷 시각·길이·SHA-256과 원본 선택 프레임 150개·360개 및 표시 시각 일치. 첫 로딩·Photos 저장은 제외했다.


최종 확인에서는 잘라낸 구간의 길이가 원본 트랙의 시간 단위로 정확히 표현될 때 재인코더의 영화·영상 트랙에 같은 단위를 지정했다. 동일한 720p 합성본으로 빠진 검사 단독 통과, 전체 재실행에서도 이음매 검사 통과. Mac 323건 중 322건 통과, 취소 시간 한 건이 19.02초로 4초 기준 초과. 단독 재검사 3회는 1.093·0.597·0.597초로 모두 통과했다. 고부하 취소 지연은 추가 관찰한다. iPhone 11 Pro 격리 호스트 최종 재검사 31/31 통과(27.755초). 최초 IPA는 업로드하지 않았다. 수정 후 local-102.ZESwSZ에서 재생성했다.

## 2026-12-17 · 편집기에서 실제 MOV 출력과 검증

아래 명령으로 만든 실행 파일에 추가 인수 `--export-only`를 준다. 입력 MOV를 Mac 내부 APFS 볼륨에 두고 출력 디렉터리는 매번 새 경로를 쓴다. 변경 전 소스로 빌드할 때는 `-D LEGACY_EXPORT`를 쓴다. 최초 프레임 목록 로딩을 따로 기록하고, 중간 150프레임과 떨어진 30프레임 12구간을 각각 출력한다. 작성 및 검증을 합친 시간은 예열 한 번을 제외한 세 번의 중앙값이다. Photos 저장은 포함하지 않는다. 외장 exFAT에서는 매번 다시 읽는 경로를 확인한다.

720p와 AAC를 함께 시험할 때는 아래 합성본을 사용한다.

```bash
A=$(mktemp -d /private/tmp/bokki-export.XXXXXX)
ffmpeg -nostdin -loglevel error -f lavfi -i 'testsrc2=size=1280x720:rate=30000/1001' -an -frames:v 900 -c:v libx264 -threads 1 -preset veryfast -g 30 -keyint_min 30 -bf 2 -sc_threshold 0 -video_track_timescale 30000 "$A/pattern.mov"
ffmpeg -nostdin -loglevel error -stream_loop 19 -i "$A/pattern.mov" -f lavfi -i 'sine=frequency=440:sample_rate=48000:duration=600.6' -c:v copy -c:a aac -threads 1 -video_track_timescale 30000 "$A/audio.mov"
"$D/bench" "$A/audio.mov" "$A/output" --export-only
```

### 12월 17일 측정 기록

Mac에서 변경 전후의 dd-core Debug 오브젝트에 `@testable import BOKKICore`를 붙인 벤치마크를 각각 연결했다. 위의 전체 최적화 빌드 명령과 빌드 구성이 다르다. 720p AAC 입력에서 공용 빌드가 과도하게 겹친 첫 실행은 패킷 대조에만 쓰고 이후 순서를 뒤집어 한 쌍씩 측정했다. 각 칸은 예열 후 3회 중앙값이며 단위는 초다.

| 실행 순서 | 5.005초 한 컷 변경 전 → 후 | 12.012초 12컷 변경 전 → 후 |
|---|---|---|
| 전 → 후 | 16.285 → 1.124 | 39.289 → 21.707 |
| 후 → 전 | 11.199 → 0.354 | 54.123 → 30.328 |

빌드 부하 변동이 커 배율은 참고용이다. 두 입력의 첫 비교 및 AAC 반복 비교에서 각 마지막 MOV의 ffprobe 원시 영상·오디오 패킷 SHA-256, PTS, DTS, 길이가 변경 전후 일치했다. 영상은 선택한 입력 패킷 150개·360개와 일치하고 디코딩한 프레임 표시 시각은 30000 단위에서 1001씩 증가했다. CameraInteropTests와 ExportPlannerTests 총 30건 통과. iOS 앱 빌드와 실기기 속도 측정은 별도다.

## 2026-12-16 · 컷 수에 따른 비용 측정

macOS용 dd-core 빌드에서 의존 모듈을 준비하고 아래 명령을 저장소 루트에서 실행한다. 시험 MOV는 160×90, H.264 B프레임, 30000/1001fps, 18,000프레임, 오디오 없음. 편집기에 프레임 목록을 이미 읽어 둔 상태를 가정한다. 첫 로딩은 별도 기록한다. 화면 표시용 판정은 키 프레임에서 7프레임 떨어진 컷으로, 무인코딩 가능 여부와 저장 예상치는 키 프레임에 맞춘 컷으로 측정한다. 예열 한 번을 제외한 5회 중앙값을 사용한다. 실제 파일 출력은 12컷에 대해 `exportVerified`를 실행하고 예열을 제외한 3회 중앙값을 사용한다. 이 시간에는 Photos 저장이나 UI 대기가 포함되지 않는다.

```bash
X=/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/dd-core
P="$X/Build/Products/Debug"
D=$(mktemp -d "$X/../bench-cuts.XXXXXX")
ffmpeg -nostdin -loglevel error -f lavfi -i 'testsrc2=size=160x90:rate=30000/1001' -an -frames:v 18000 \
  -c:v libx264 -threads 1 -preset veryfast -g 30 -keyint_min 30 -bf 2 -sc_threshold 0 -video_track_timescale 30000 "$D/input.mov"
lockf -k /tmp/bokki-build.lock xcrun swiftc -parse-as-library -O -whole-module-optimization -num-threads 1 -j 1 \
  -swift-version 5 -target arm64-apple-macos26.0 -I "$P" -module-cache-path "$X/ModuleCache.noindex" \
  "$P/BokkiEncoderCore.o" "$P/FinalierProjectFormatKit.o" "$P/FinalierPackageIO.o" \
  Sources/BOKKICore/*.swift tools/benchmark-cuts.swift -o "$D/bench"
"$D/bench" "$D/input.mov" "$D/outputs"
```

변경 전 엔진과 비교하려면 같은 명령에서 엔진 소스 경로를 변경 전 사본으로 바꾸고 `-D LEGACY_PREVIEW`를 추가한다. 같은 MOV를 사용하되 매번 새 출력 디렉터리를 지정한다.

### 2026-12-16 측정 결과

Mac에서 변경 전·후, 후·전, 전·후 순서로 세 쌍을 실행했다. 아래 값은 각 실행의 중앙값 세 개에서 다시 구한 중앙값이다. 편집기에서 이미 확보한 프레임 정보를 저장 예상치에 전달하는 효과를 포함한다. 숫자는 엔진 호출 시간이며 화면 표시와 입력 지연을 포함하지 않는다.

| 측정 구간 | 변경 전 | 변경 후 | 속도 비율 |
|---|---:|---:|---:|
| 1컷의 무인코딩 가능 여부 | 1.87 ms | 1.49 ms | 1.25배 |
| 12컷의 무인코딩 가능 여부 | 6.38 ms | 1.36 ms | 4.68배 |
| 60컷의 무인코딩 가능 여부 | 23.04 ms | 1.61 ms | 14.28배 |
| 60컷의 처리 방식 분류 | 20.72 ms | 1.50 ms | 13.80배 |
| 60컷의 저장 예상치 계산 | 436.04 ms | 1.59 ms | 274.17배 |
| 12컷의 MOV 작성과 검증 | 2,080.95 ms | 1,577.81 ms | 1.32배 |

처음 프레임 목록을 읽는 시간은 외장 드라이브와 시스템 부하에 따라 편차가 컸다. 동일 프로세스에서 순서를 교대로 바꾼 별도 12쌍의 중앙값은 1,265 ms와 1,200 ms였다. 초기 로딩 개선은 확정하지 않는다. 모든 쌍의 표시 시각, 안전한 복사 시작·종료 시각, 가변 프레임 판정과 트랙 끝이 일치했다.

예열 포함 MOV 24개를 FFprobe로 대조했다. 각 파일의 압축 패킷 360개가 선택한 원본 구간과 해시가 같았다. 변경 전후 패킷의 PTS·DTS·길이와 디코딩한 360프레임의 표시 시각도 같았다. 출력 길이는 12.012초다. 기존 MOV의 편집 목록 때문에 FFprobe의 평균 프레임률은 변경 전후 모두 28125/1001로 표시된다. 표시 프레임은 30000분의 1001초 간격이다. 평균값 표기는 별도 확인 대상으로 남긴다.

## 2026-12-15 · 2.0 개발본

- iOS 시뮬레이터 빌드 성공. BOKKI-Editor-rows의 첫 실행에서 팝업 메뉴의 제주시 버튼을 찾지 못해 예시 도시 세 개를 화면에 바로 표시하도록 바꿨다. 다시 빌드한 뒤 GuideUITests/testTravelMapRequiresExplicitPreview 1건 통과(124.731초). 지도 진입, 초기 미리보기 비활성, 제주시 선택 후 이름·미리보기 활성, 미리보기 전 삽입 버튼 부재까지 확인했다. 네트워크를 사용하는 iOS 지도 삽입과 내보내기는 별도 검증 대상이다.
- 여행별 묶기, 좌표 반올림과 날짜 변경선, CAM 룩 선택 조건을 추가하고 LookTests를 포함해 macOS 엔진 99건 통과. 앞선 88건과 중복되는 선별 실행이다.
- 여행 웹 체험은 Node 문법 검사와 모의 DOM으로 시간순 배열, 지도 요청 시점, 강도 조절, 카드 삽입, 삭제·복원과 되돌리기·다시 실행, 저장 안내를 확인했다. 지도 응답과 캔버스는 모의 객체를 썼다.
- 이어서 실제 브라우저에서 `design/preview/?trip=1`을 열고 제주시 지도 미리보기를 눌러 OpenStreetMap 지도와 출처 표시를 확인했다. 지도 3초 + 샘플 영상 5초씩 세 편이 총 18초로 표시됐다. 웹 체험에서는 파일을 저장하지 않는다.

- 전용 BOKKI-Editor-rows 시뮬레이터에서 GuideUITests/testRemovedSceneCanBeReviewedBeforeRestore 통과. 첫 실행에서 도움말의 중간 장면 자르기 항목이 보이지 않아 소개문을 아래로 옮기고 자르기 항목을 목록 첫 번째로 배치했다. 재빌드 후 testTheStartScreenSaysWhatToDoAndOpensTheGuide도 통과했다.
- 초기 복원 구현 시점의 macOS 엔진 전체 257건에서 실패 0건. 이후 CAM 연동과 공용 출력 설정 변경분은 아래 선별 실행으로 확인했다. 두 실행에는 같은 테스트가 포함된다.
- macOS에서 EditProjectTests, ExportPlannerTests, CompatibilityTests, OutputSpecTests, FrameRateSpecTests 및 MP4OutputTests/testBokkiCameraMovieRoundTrip 총 88건 통과. CAM v1 룩 미적용 표시 제거, 시간순 정리와 편집 중 정렬 차단, 무인코딩 강제, 혼합본 표식 제외를 포함한다.
- 첫 시험의 A1.mov에는 색 태그가 없었고 재인코딩 결과에 Rec. 709가 생겼다. 명시된 색 태그 보존은 기존 ui-portrait-rotated.mov 앞부분에 H.264 VUI와 MOV 컨테이너의 BT.709 정보를 넣은 camera-rec709.mov로 확인했다. 이 샘플에 시험용 CAM·Filter 태그를 붙이고 무인코딩 복사 및 1~2초 재인코딩 후 회전과 색 정보, 렌즈·QR 상태를 다시 읽었다. 실제 CAM 촬영본이나 HDR 실기기 시험 결과로 해석하지 않는다.
- 브라우저 체험에서 지운 구간 3초 복원과 예시 촬영본 3개 시간순 정리 후 15초 타임라인을 확인했다. 앱 리소스의 스티커 150개는 서로 다른 글리프이고 효과음 100개는 파일 해시가 서로 다르다.

명령, 결과 기록, 기기 명령을 둡니다. test.md 번호 가운데 2-1~2-12의 자세한 기록은 `docs/archive/test-history-2026-12-02.md`. **아직 안 한 테스트와 기기 확인 목록은 저장소 맨 위 `test.md`**에 있습니다.

## MAX11 · Creator 출시 전 확인

- 별도 시험 앱은 `python3 -B tools/creator-device/prepare.py "$(mktemp -d)"`로 만든다. 출력된 EditorChecks.xcodeproj에서 EditorChecks 스킴과 Checks 한 대상만 사용한다. 새 빈 폴더에서 매번 생성해야 변경된 소스가 반영된다. 이 명령 자체는 설치나 서명을 하지 않는다.
- 호스트의 ID는 `com.bokki.editor.creatorchecks`이고 Editor의 URL 스킴이나 사용자 데이터가 없다. 실기기에서 BOKKICore와 앱의 저장·가져오기 코드를 실행하며, Photos 조회·권한은 메모리 모형으로 대체한다. 개인 보관함, 기기 간 URL 전환, 시스템 권한 화면의 검증과 구분한다. 화면 첨부물은 합성 프로젝트만 포함한다.
- `lockf /tmp/bokki-build.lock`, `-jobs 1`, 기기별 `/tmp/bokki-device-<UDID>.lock` 디렉터리를 사용한다. 기기 잠금 또는 승인 대기 시 즉시 반환한다. 기존 설치 및 대기 상태를 변경하지 않는다.
- 전용 시뮬레이터의 세 합성 샘플로 GuideUITests/testCreatorFileToSortedEditWithPhotoToggle을 실행할 때 `TEST_RUNNER_BOKKI_MIXED_CAM_PHOTO=1 TEST_RUNNER_BOKKI_CREATOR_SAVE=1`을 지정하면 사진 제외와 되돌리기 후 저장 화면 취소, 다시 진입, 저장, 길이 확인까지 수행한다.

### 18 Pro Max 연결 후 순서

1. 장치 연결과 잠금 해제, 사용 가능한 Creator 지원 빌드 및 기기 사용 순서를 확인한다. 기존 앱은 교체하지 않는다. 별도 시험 호스트만 있으면 합성 검증으로 범위를 한정한다.
2. CAM에서 별도 시험용 세로 HLG 10비트 영상과 사진을 준비한다. 최종 파일의 색 원색·전달 함수·행렬, 방향, 실제 프레임 시각과 오디오를 읽어 기준을 정한다. HDR 요청에 SDR이 저장되면 HDR 통과로 세지 않는다.
3. CAM → Editor 링크로 이동하고 첫 연결 때만 같은 로컬 BOKKI Creator 폴더를 선택한다. 사용자 승인 범위 내에서 시험 항목만 허용한다. 누락 안내와 재시도, 촬영순 타임라인, 사진 1초와 짧은 클립 경계, 제외·되돌리기, 부분 삭제·복원, 재실행 후 편집 보존을 확인한다.
4. 단일 전체 복사와 컷, 합성 저장을 분리해 결과 파일을 읽는다. 무변경 복사는 패킷·시각·색·회전·오디오까지 비교한다. 렌더와 혼합은 CAM 원본 역할과 미적용 룩의 오승계, QR과 렌즈 보정 중복, HDR 손실을 확인한다. 실제 Filter 재수신까지 기록한다.

## 지금 돌리는 명령

```bash
cd "/Users/u_mo_c/Documents/BOKKI Editor"
X=/Volumes/외장형HDD/dev-scratch/BOKKI-Editor          # 빌드 폴더는 외장 드라이브에(맥 디스크가 거의 참)
SIM=0C68E331-E75D-4B85-9A25-0203AB96AB04             # BOKKI-Editor-rows, 이 프로젝트의 시뮬레이터 (iOS 27)

# 엔진·모델·타임라인 (약 250개, macOS)
xcodebuild test -scheme BOKKICore -destination 'platform=macOS' -derivedDataPath $X/dd-core

# 한 클래스만
xcodebuild test -scheme BOKKICore -destination 'platform=macOS' -derivedDataPath $X/dd-core \
  -only-testing:BOKKICoreTests/TimelineInteractionTests

# 실제 터치 (시뮬레이터): 한 번 빌드하고 필요한 것만 돌린다
xcodebuild build-for-testing -project App/BOKKI.xcodeproj -scheme BOKKI -destination id=$SIM -derivedDataPath $X/dd
xcodebuild test-without-building -project App/BOKKI.xcodeproj -scheme BOKKI -destination id=$SIM -derivedDataPath $X/dd \
  -only-testing:BOKKIUITests/SelectionBeforeAddUITests/testAddingVideosLetsGoOfTheSelectedCutFirst

# 가끔 실패하는 테스트는 반복해서 본다
xcodebuild test-without-building ... -test-iterations 5 -only-testing:...
```

- `swift test`는 이 저장소에서 **매니페스트 단계에 막힙니다**(샌드박스). `xcodebuild test`를 쓰세요.
- `-scheme BOKKICore`는 저장소에 들어 있는 공유 스킴(`.swiftpm/xcode/xcshareddata/xcschemes/`)이 test 액션을 제공합니다. 그 파일이 없으면 "not configured for the test action"으로 죽습니다.
- 종료 코드는 믿지 마세요. `** TEST SUCCEEDED **` / `** TEST BUILD SUCCEEDED **` 줄과 `Test Case ... passed/failed` 줄만 봅니다.
- 맥 부하(`uptime`)가 50을 넘으면 "the editor never appeared"(실행 60초 초과)로 실패하는 일이 잦습니다. 테스트 실패가 아니라 실행 실패로 적고 다시 돌립니다.
- 앨범을 쓰는 테스트에만 영상이 필요합니다. 연습 버튼은 샘플을 앨범에 추가하지 않습니다. 영상 추가는 `xcrun simctl addmedia $SIM Tests/Fixtures/clips/*.mov`, 사진 권한은 `xcrun simctl privacy $SIM grant photos com.bokki.editor`.
- `-ui-test` 인자일 때만 앱이 `cutlist` 접근성 요소를 내놓습니다. 라벨에 `pps`, `playhead`, `total`, `mode`, `sel=cut|gap|overlay|audio|subtitle|empty|none`, `touches=`(D 손가락 닿음, B 터치 시작, M 이동, S 끌기 시작, H 길게 누름, LP 길게 누름 인식)가 들어 있습니다. 실패 메시지에 이 라벨 전체를 넣으면 원인을 바로 볼 수 있습니다.

## 화면 비율과 사진 보관함 재현 (2.0 개발본, 2026-12-15)

`MixedCanvasTests`는 외부 사진 없이 실행한다. `CanvasSheetUITests.testFramingDraftAndIndividualClipAfterReopen`은 앱 번들의 여섯 영상을 쓴다. 다음 절차는 별도의 혼합 선택 시험용이다. 전용 시뮬레이터에서만 실행한다. 사진 보관함에 파일을 추가하며, 기존 항목은 삭제하지 않는다.

```sh
SIM=0C68E331-E75D-4B85-9A25-0203AB96AB04
D="$(mktemp -d)/media"
sh tools/make-framing-fixtures.sh "$D"
xcrun simctl addmedia "$SIM" "$D/bk7-landscape.mov" "$D/bk7-photo.jpg" "$D/bk7-portrait.mov"
```

사진 권한이 있는 BOKKI-Editor-rows의 세로 화면에서 시스템 선택기의 첫 줄이 **해변 3초, 아이스크림 사진, 모래놀이 4초** 순서일 때만 `TEST_RUNNER_BOKKI_MIXED_PICKER=1`로 `CanvasSheetUITests/testMixedPickerToSavedMovie`를 실행한다. 시스템 사진 선택기는 앱의 접근성 트리 밖에 있어 이 시험만 402×874 화면 기준 상대 좌표를 쓴다. 사진은 3초로 들어가며 회전 정보가 있는 영상이 첫 번째라도 가로 1280×720이 기준이다. 가운데 사진만 채운다. 내보내기 경고까지만 반복하고 마지막 한 번만 `TEST_RUNNER_BOKKI_MIXED_SAVE=1`도 지정한다. 저장하면 첫 줄이 달라질 수 있다. 공유용 MP4 선택 검사는 별도로 `TEST_RUNNER_BOKKI_MIXED_COMPAT=1`도 지정한다.

수정 전 10초 원본 우선 MOV는 FFmpeg에서 3초에 색 행렬이 smpte170m에서 bt709로 바뀌며 필터가 재초기화된다. 한 번에 장면을 뽑을 때는 `-reinit_filter 0`을 입력 앞에 둔다. 7초에 입력 탐색(`-ss 7 -i`)하면 H.264 디코딩 오류가 발생했다. 첫 프레임부터 디코딩한 뒤 이동(`-i … -ss 7`)하면 세 번째 장면이 정상이다. FFmpeg의 6초 경계 첫 PTS는 6.066667초다. Apple의 AVAssetReader는 0초부터 299/30초까지 300프레임이 정확하고 AVAssetImageGenerator의 0·89·90·179·180·181·182·210·299번 탐색도 프레임 단위로 맞았다. 명목 FPS 29.801325와 실제 시각을 구분한다.

수정 후의 원본 우선 MOV는 `python3 tools/check-mixed-movie.py "/path/to/result.mov" "$D/bk7-landscape.mov"`로 확인한다. 같은 입력 세 개를 앞의 순서대로 골라 저장한 경우 전용이다. FFmpeg와 ffprobe가 필요하다. 공유용 MP4에는 압축 패킷 일치 검사를 적용하지 않는다.

## 다섯 앱의 촬영 정보와 파일 수신 재현 (2.0 개발본, 2026-12-15)

- macOS용 BOKKICore 빌드 후 `lockf /tmp/bokki-build.lock sh tools/check-creator-scope.sh`로 앱의 PhotoLibrary 조회 코드와 CreatorInbox.resolve를 모의 보관함에 연결한다. 개인 사진과 기기를 사용하지 않는다. 앱의 실제 UI·PhotoKit 통합 시험과 구분한다.

- CAM의 실제 기본 폴더는 파일 앱의 나의 iPhone 또는 iPad → BOKKI CAM → BOKKI Creator다. 연결 절차는 App/README.md 참고. `CreatorProjectTests`는 원본 파일 없이 시간 정렬·사진 위치·연속 촬영·원본/처리본 쌍·중복·변경 보호를 검사한다. `GuideUITests/testCreatorFileToSortedEditWithPhotoToggle`은 전용 시뮬레이터의 아래 혼합 선택용 원본 3개로 앱 내부에 임시 프로젝트를 만든다. `TEST_RUNNER_BOKKI_MIXED_CAM_PHOTO=1`로 실행한다. 실기기 앱 간 권한 시험은 별도다.

- 같은 시험용 사진과 영상으로 `GuideUITests/testCreatorFolderAfterMissingLink`를 실행한다. 시뮬레이터에 기존 폴더 연결이 없어야 한다. 임시 부모 폴더·북마크와 없는 ID, 자동 갱신, 올바른 ID, 연결 해제 후 프로젝트 열기를 검사한다. 파일 앱에서 직접 폴더를 선택하는 단계는 포함하지 않는다.
- macOS에서 BOKKICore 테스트를 빌드한 다음 `lockf /tmp/bokki-build.lock sh tools/check-creator.sh`를 실행하면 CAM의 프로젝트 작성 코드를 Editor와 함께 컴파일해 양쪽의 합성 프로젝트를 검사한다. 인자로 Filter 합성 폴더를 주면 `filter-ntsc-output.mov`와 `filter-consumed-qr.mov`의 Editor 무인코딩 출력과 공용 Encoder의 MOV 복사도 대조한다. 두 번째 인자로 Chart 합성 폴더를 지정하면 A6와 P3 각각의 입력과 FFmpeg로 처리 표시를 넣은 비교용 파일에 대해 전체 MOV 바이트, 60프레임과 종료 시각까지 비교한다. 다른 작업 경로에서는 `EDITOR_SCRATCH`를 dd-core의 상위 폴더로 지정한다.
- 같은 상위 디렉터리에 CAM·Filter·Color 저장소와 공용 Encoder 키트를 둔다. `python3 -B tools/sync-camera-looks.py`로 ID·도시명·과거 이름·번들 색상표를 대조한다. `--write`는 카탈로그 변경을 검토한 뒤에만 사용한다.
- macOS에서 `CameraInteropTests`와 `CameraHandoffTests`를 함께 실행한다. 전자는 합성 HEIC/JPEG, QR과 렌즈 표식 단독 보존, 29.97fps 부분 인코딩 뒤 Encoder 복사와 취소 경로를 다룬다. 후자는 단일·병합·재배열·자막·소리·HLG 경로를 다룬다.
- 사진 시험은 위 혼합 선택 절차의 `addmedia` 전에 `xcrun swift tools/make-camera-photo.swift "$D"`를 실행하고 가운데 파일만 `cam-still.jpg`로 교체한다. `TEST_RUNNER_BOKKI_MIXED_PICKER=1 TEST_RUNNER_BOKKI_MIXED_CAM_PHOTO=1`을 함께 지정한다. 프로젝트 재개 후 Hanoi 룩을 사진 한 장에만 적용하고 되돌린다.
- `GuideUITests/testIncomingMovieCancellationAndDuplicateDelivery`는 앱 번들 파일을 두 번 전달한다. 수락 시험 `testIncomingMovieAcceptedIntoPhotosAndTimeline`과 기존 ui-film.mov 뒤에 추가하고 되돌리는 `testIncomingMovieAppendsToOpenEditAndCanUndo`는 사진 권한이 있는 전용 시뮬레이터에 사본을 추가하므로 사진 시험을 마친 후 `TEST_RUNNER_BOKKI_INCOMING_SAVE=1`로 실행한다. 세 시험 모두 URL을 앱 내부에서 전달하며 iOS 공유 메뉴와 다른 앱의 파일 접근 권한은 별도 확인이 필요하다.

## 최근 결과

| 테스트 | 결과 | 언제 |
|---|---|---|
| 102 이후 병렬 코드 리뷰 · iOS 27 BOKKI-Editor-rows | 로컬 최종 Debug 앱과 UI 시험 빌드 성공. 이전 실패 대상 6개와 저장 옵션·오프라인 자막을 각 5회 실행해 40/40 통과. 상단에 중간 실패 이력 포함 | 2026-12-27 |
| 102 이후 병렬 코드 리뷰 · macOS | 359건 중 358건 통과, 실패 0건, 건너뜀 1건은 재정렬 영상으로 별도 통과. 합성 검증 40/40, 자막 재검사 7/7. 상단 실행 기록 참조 | 2026-12-27 |
| 102 이후 편집 도우미 및 검증 취소 | Mac 154건과 BOKKI-Editor-rows UI 2건 통과. 전체 앱 시뮬레이터 빌드 성공. 문서 상단 실행 기록 참조 | 2026-12-18 |
| 빌드 101 이후 · 프레임 검색과 저장 예상치 | macOS BOKKICore 321/321 통과(399.103초, 빌드 시작 부하 9.43). 새 경계 검색과 부분 프레임 목록 재사용 검사 포함. iOS 시뮬레이터용 앱 build-for-testing 성공(시작 부하 13.93). 화면 조작과 실기기 속도는 미측정. 위의 2026-12-16 측정 결과 참고. | 2026-12-16 |
| Editor 1.0.1(101) · iOS Release | Xcode 27.2, 공용 잠금, -jobs 1. ARCHIVE SUCCEEDED, EXPORT SUCCEEDED. Mac 부하 205까지 관측. 첫 서명 검사는 샌드박스에서 실패해 호스트에서 재확인했다. 앱과 SDK의 동명 개인정보 파일은 각각 분리해 앱 본체 매니페스트를 비교했다. codesign --verify --deep --strict, Apple Distribution, TestFlight, iCloud Production, 디버그 비활성, Creator URL·읽기 전용 문서 등록과 리소스 138개 일치. PostHog 미설정. 빌드 전후 앱과 로컬 패키지 소스 해시 일치. IPA 33,015,101바이트, SHA-256 `8030a1916bac76959aaef8b536d71b4c5391e4d4df6b216a768f25be675f3094`. 외장 BOKKI-Editor/tf-build/local-101.JGQgtQ에 보관. | 2026-12-15 |
| macOS · Creator 101 준비 · BOKKICore | 소스의 테스트 319건과 일치하는 319건 통과, 실패·중복 0. 공용 잠금을 컴파일 뒤 반환할 때 첫 실행이 125건 통과 후 종료됐다. 같은 번들로 통과한 항목만 제외하고 test-without-building으로 나머지 194건 통과(282.834초, TEST EXECUTE SUCCEEDED). Mac 부하 첫 실행 약 19, 재개 약 30. CAM 인계 8건, 상호운용 10건, Creator 프로젝트 5건 포함. | 2026-12-15 |
| TestFlight 스크립트 · 모의 실행 | 별도 임시 폴더에서 가짜 ASC·Xcode·전송 도구를 사용했다. 로컬 준비와 업로드를 나눠 아카이브 1회, 모의 전송 1회, 자동 커밋 0회. 같은 번호 재사용, 체크섬 불일치, 승인 없는 미커밋 업로드를 각각 차단했다. | 2026-12-15 |
| BOKKI-Editor-rows · MAX11 단일 파일 → 7초 저장 재검사 | 시뮬레이터를 먼저 기동한 뒤 같은 빌드를 test-without-building -test-iterations 5로 실행. 5/5 통과(334.671초, 시작 부하 9.41). 사진 포함 끄기·켜기, 3초와 4초 영상, 2초 지점 사진 1초, 제외·되돌리기, 저장 화면 취소·재진입 후 저장과 7초 재생 확인. CAM 연동 전 기준의 1,431개 프로젝트와 이력 20개는 누락·변경 0개, 새 시험 파일 10개. 폴더 미연결과 사진 포함 상태 유지. | 2026-12-15 |
| iPhone 11 Pro · MAX11 세로 재검사 · 2.0 개발 소스 | 시험용 CGContext 초기화 인자 수정 후 같은 28건을 강화해 28/28 통과(29.766초, 빌드 시작 시 Mac 부하 약 189). 처음 결과와 합산하지 않는다. 30fps 합성 MOV를 다시 디코딩해 0부터 센 9·45·60번 프레임에 사진 색이 없고 15·44번에 있는지 검증. 최신 이력 재확인 포함. 375pt 폭, 큰 글씨에서 편집 시작·사진 포함·다시 불러오기 노출 확인. 공개용 합성 화면은 design/screens/Creator-11Pro-ko.png. Editor 99 유지, 기기 잠금 반환. | 2026-12-15 |
| BOKKI-Editor-rows · MAX11 첫 4건 · 2.0 개발 소스 | 첫 실행기가 테스트 전에 종료되어 중단. 빌드 재사용 후 4건 중 폴더 재연결, 샘플 부분 복원·저장·재생, 외부 영상 중복 수신 취소 3건 통과(406.974초, 시작 부하 약 24). 단일 파일의 사진 포함을 가운데 탭한 뒤 1이 유지되어 실패. 양쪽 끝을 명시하고 값과 활성 상태를 기다리도록 UI 검사를 변경했다. 재빌드 통과 후 첫 반복 시도는 실행기 시작 중 Mach -308 오류로 테스트 0건. | 2026-12-15 |
| iPhone 11 Pro · MAX11 별도 Editor Checks · 2.0 개발 소스 | 초기 호스트는 UIScene 설정 누락으로 시험 시작 전 종료. SwiftUI 앱 생명주기 수정 후 CameraHandoff 8, CameraInterop 10, CreatorDevice 5, CreatorProject 5 총 28/28 통과(28.054초, 부하 약 62). 29.97과 HLG 59.94, B프레임, 709/709/601, QR·렌즈 표시, 모의 권한 재시도·500+1개 지정 조회·누락 시 보존, 편집·redo, 1초 오버레이 부분 삭제 후 2.5초 75프레임 저장을 확인했다. 실제 Photos 접근이나 CAM 전환은 하지 않았다. 기존 Editor 1.0.1(99) 전후 일치. 최초 캡처는 가로 방향이다. | 2026-12-15 |
| CAM 161 → BOKKI-Editor-rows · Creator v1 연결 | CAM 세션이 만든 합성 영상 2개와 사진 1개로 파일 앱에서 폴더 선택, 7초 편집의 2초 지점에 사진 1초, 사진 제외·되돌리기, 앱 재실행 후 자동 연결, 연결 해제를 확인했다. Editor에서 기존 프로젝트 1,431개와 이력 20개의 SHA-256 전후 일치 확인. 새 시험 프로젝트 1개만 추가됐다. | 2026-12-15 |
| CREATOR11, iOS 시뮬레이터용 arm64 컴파일 및 macOS 모의 보관함 | 컴파일 중 부하 약 5, 공용 잠금 대기 중 약 95. iOS 빌드 성공. check-creator-scope.sh 통과. 앱 초기화·권한 허용·영상 ID 500+1개·사진 제외·오버레이·누락·변경 알림·재개에서 전체 영상 조회 0회. 일반 앨범 첫 요청 1회, 반복 시 재사용, 변경 후 다음 요청 1회. 권한 거부 시 빈 목록. 기기·개인 보관함 접근과 설치 없음. | 2026-12-15 |
| macOS, 10:10 Editor 모듈과 CAM·Chart·Filter·Encoder 합성 연동 | 부하 약 9. tools/check-creator.sh에서 CAM 작성 → Editor 읽기·저장·재개, 짝 처리본 선택과 빈 구간 사진 1초 확인. Chart A6·P3 각각 입력과 FFmpeg 표시 파일 4개 전체 MOV가 원본 바이트와 일치했다. 각 60프레임, 끝 60060/30000초. 별도 Filter 실출력 합성 영상 2개는 Editor 무인코딩과 Encoder MOV 복사 후 30·8프레임 시각, 렌즈와 QR 독립 표식, Editor→Encoder 바이트 일치를 확인했다. Chart 세션도 B프레임 원본과 표시된 2개에서 각 60패킷의 PTS·DTS·길이·해시와 QR 판독 상태를 확인했다. | 2026-12-15 |
| macOS, 외장 exFAT 저장 공간 | 첫 연동 시험에서 여유 공간 0으로 내보내기 거부. 같은 경로의 중요 용도 API는 0, 일반 용량과 파일 시스템 조회는 각각 79,206,547,456바이트였다. 일반 용량으로 재확인하도록 변경 후 검사 2건 각 5회, 총 10/10 통과. 실제 해당 외장 경로 내보내기 성공. | 2026-12-15 |
| macOS, 2.0 개발 소스, B프레임과 전체 회귀 검사 | 부하 약 7~20. BOKKICoreTests 319/319 통과(343.78초), 실패·건너뜀 0. 합성 H.264 29.97fps B프레임 MOV 전체 60프레임은 파일 바이트 일치, 앞 30프레임만 남긴 출력은 해당 시각만 일치했다. 이번 코어 변경 이후 iOS 실기기 검사는 하지 않았다. | 2026-12-15 |
| BOKKI-Editor-rows, Creator v1 재검사 | 부하 약 27. 파일 재검사와 폴더 검사 2/2 통과(44.57초). 잘못된 링크 뒤 임시 부모 폴더와 북마크로 전체 목록 갱신, 유효한 ID 열기, 연결 해제 뒤 7초 프로젝트 재개를 확인했다. 실제 Files 선택과 보안 범위는 실기기에서 별도 확인한다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발 소스, CAM·Creator와 외부 영상 수신 | 부하 약 6. UI 7건 모두 통과(184.22초). 합성 CAM 사진과 두 영상 선택·저장, 처리본과 충돌 제외, 강도 복원, 단일 Creator 파일의 촬영순 7초 편집과 2초부터 사진 1초, 사진 제외와 되돌리기, 중복 URL 수신 취소·수락·기존 편집 뒤에 추가를 확인했다. 시스템 공유 메뉴는 사용하지 않았다. | 2026-12-15 |
| macOS, 2.0 개발 소스, 전체 회귀 검사 | 부하 약 4~7. 09:33에 새로 빌드한 테스트 묶음으로 BOKKICoreTests 전체 317/317 통과(212.08초), 실패·건너뜀 0건. 개별 Test Case 317개를 확인했다. Creator·CAM 연동과 취소 선별 검사도 이 수치에 포함된다. | 2026-12-15 |
| macOS, Creator v1·CAM 처리 정보·엔진 코드 리뷰 | 부하 약 7. CreatorProjectTests 5건, CameraHandoffTests 8건, CameraInteropTests 9건, EngineReviewTests 3건 총 25/25 통과(10.62초). 촬영 구간 내·사이·끝의 사진, 연속 사진, 사진 전용, 명확한 쌍과 대체 원본, 편집·재개·버전·중복·URL 및 누락 원본 포함. 합성 데이터로 실행했다. | 2026-12-15 |
| macOS, 앱 간 정적 대조 | CAM·Editor·Filter·Encoder의 파일 유형 com.bokki.creator.project, public.json과 각 URL 등록 확인. CAM 비교기로 Filter 합성 입력과 복사본의 영상 패킷 30개가 일치했다. 원본에 색 태그 없음. Filter 렌더본은 29.97fps·709·렌즈 적용, 별도 QR 파일은 처리 표시 1을 FFprobe에서 확인했다. | 2026-12-15 |
| macOS, 혼합 색 태그 HEVC와 호환성 | 부하 약 203. 합성 29.97fps HEVC의 709 원색·전달 함수, 601 행렬과 90도 회전을 FFprobe로 읽었다. 단일 컷·재배열·병합·Encoder 동일 MOV 복사 1건과 CompatibilityTests 9건, 합계 10/10 통과. CAM 실촬영 파일은 사용하지 않았다. | 2026-12-15 |
| BOKKI-Editor-rows, 첫 UI 재실행 | 부하 약 120~145. 빌드 재사용. 개별 검사 전 XCTWaiter에서 다시 종료, 실행된 테스트 0건. 시뮬레이터를 부팅하고 합성 사진과 영상 두 개를 추가했다. | 2026-12-15 |
| macOS, Editor 개발본, 공용 Encoder 01.02.00 | 부하 약 36~47. CameraHandoffTests 7건과 CameraInteropTests 9건, 합계 16/16 통과(21.55초). 합성 JPEG·HEIC 재개와 처리본 제외, 3.5%와 3.54% 캐시 구분. 29.97 부분 인코딩 후 Encoder 복사본 비교, 59.94 HLG, 단독 QR·보정 표식, 합성 시 위치 제거, 콜백이 끊긴 입력의 취소 검사 포함. 원본 MOV의 프레임 시각·회전·키프레임·AAC는 FFprobe에서도 확인했다. | 2026-12-15 |
| BOKKI-Editor-rows, 첫 연동 UI 실행 | 부하 약 134~166. BOKKIUITests-Runner가 준비 중 XCTWaiter에서 종료돼 개별 시험 0건. 빌드된 시뮬레이터 앱에 MOV·MP4 대체 뷰어 등록, 번들 1번 샘플과 색상표 28개 일치를 별도로 확인했다. 번들 버전은 1.0.1(100)이다. | 2026-12-15 |
| macOS, 2.0 개발본, 카탈로그 대조 | 부하 약 62. sync-camera-looks.py와 CAM check_bokki_looks.py 통과. 64개 도시, 기본 영상 57종, 과거 ID 4개와 색상표 28개 대조. Info-extra.plist 형식 검사 통과. | 2026-12-15 |
| macOS, 2.0 개발본, SceneInsertionTests 보강 | 부하 약 4. 전환 중간 삽입으로 겹치는 시간이 줄어든 경우와 실제 로컬 .finalier 패키지를 가져와 복원한 뒤 시간 고정 삽입 확인. 7/7 통과. 아래 전체 실행과 6건 중복. 같은 가상 iPhone MOV의 외부 탐색 검사는 최초 포함 5/5 통과. | 2026-12-15 |
| macOS, 2.0 개발본, BOKKICoreTests 전체 | 부하 약 4~5. 공용 잠금과 작업 수 1. 301/301 통과, 201.6초. CAM·Filter의 합성 표식 검증 7건 포함. | 2026-12-15 |
| macOS, 2.0 개발본, SceneInsertionTests | 부하 약 3~5. 6/6 통과. 전환 시작점의 삽입·삭제와 스티커·음성·자막 시각 확인. 연결된 자막의 표시 시각 고정, 프로젝트 재개 후 숨은 자막 복원 검사. | 2026-12-15 |
| BOKKI-Editor-rows 및 macOS, 2.0 개발본, 원본 우선 MOV | 부하 약 3~5. 사진 선택기부터 저장·열기 1/1 통과. FFmpeg 9.0.2에서 이전 MOV는 복사본 첫 시각 검사 실패. 새 시뮬레이터 저장본과 macOS 출력 모두 영상 시각 300개와 직접 탐색 12곳 일치. 마지막 영상 120개와 AAC 189개 패킷은 입력과 SHA-256 일치, 표시 시각 +6초. 전후 시뮬레이터 저장본의 편집 목록을 무시하고 비교한 영상 300개·소리 475개 패킷 해시도 각각 동일. 파일 내부 배치는 달랐다. 0.5·3.5·6.5초부터 1.8초 평균 −33.5·−91.0·−36.1dB. macOS AVAssetReader 전체 300프레임과 AVAssetImageGenerator 9곳 시각 오차 0. | 2026-12-15 |
| macOS, 2.0 개발본, MixedMovieTimingTests | 부하 약 4~5. 첫 7건 중 MixedCanvasTests 4건과 합성 시간표 2건 통과. 회전 원본 7초 앞에 렌더링한 1초를 붙이면 마지막 표시 프레임에 지연이 포함돼 편집 목록이 두 개로 남았다. cslg 끝값 검사를 보완한 뒤 시간표 3건 × 5회 통과. 원본 트림, 키프레임 누락, 중복 시각과 잘린 표 제외 검사 포함. | 2026-12-15 |
| BOKKI-Editor-rows와 macOS, 2.0 개발본, 앱에서 공유용 MP4 저장 | 부하 약 5~8. 공유용 MP4 실제 저장·다시 열기와 작은 파일 설정 회귀 2/2 통과. 사진 보관함의 결과를 복사해 바이트 일치 확인. H.264 1280×720 30fps 300프레임, AAC, 각 10.000초. FFmpeg 1·3·4·6·7·9.9초 직접 탐색과 순차 디코딩의 영상 전용 해시 6/6 일치. 0.5·3.5·6.5초부터 1.8초씩 평균 음량 −33.5·−91.0·−36.1dB. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 공유용 MP4 선택 | 부하 약 5~6. 첫 시도에서 사진 선택기가 두 번째 탭부터 받아 7초가 되어 실패했다. 다른 저장 설정 1건은 통과했다. 화면 캡처에서 선택된 항목이 두 개임을 확인한 뒤 테스트의 선택기 준비 시간과 탭 간격을 늘렸다. 10초 구성, 재개·재생, 무인코딩 전용 켜면 비활성·끄면 선택, 구도 경고 유지를 5/5 확인했다. | 2026-12-15 |
| macOS, 2.0 개발본, 공유용 인코딩 | 부하 약 4. 공용 잠금, 작업 수 1. MixedCanvasTests 4, CameraHandoffTests 7, ClipAdjustTests 9, OutputSpecTests 4건 통과. Rec.709·HLG의 10비트 필요 여부 확인. | 2026-12-15 |
| BOKKI-Editor-rows와 macOS, 2.0 개발본, 혼합 저장 | 부하 약 4~6. 10초 MOV 저장과 결과 열기, 작은 파일 설정, 자동 맞춤 복귀 3/3 통과. MOV 가운데 사진 3초 구간 중 1.8초 무음과 앞뒤 영상의 AAC 소리 확인. 별도 BOKKICore 720p 30fps H.264 MP4에서 1·3·4·6·7·9.9초 입력 탐색과 순차 디코딩의 영상 해시가 일치했다. MOV 외부 탐색 차이는 위 재현 절차 참고. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 구도와 사진 선택 반복 | 부하 약 5~6. 공용 잠금, 작업 수 1. CanvasSheetUITests에서 정사각 설정·취소·원본별 예외·재개·두 장면 재생과 저장 창의 재확인 5/5, 한국어 시스템 사진 선택·10초 혼합 편집·재개·세 장면 재생과 잘림 안내 5/5 통과. 저장은 별도로 확인한다. | 2026-12-15 |
| 로컬 웹, 2.0 체험 | ?frame=1에서 정사각 5개 44%, 가로 5개 68%, 두 번째 원본을 맞춤으로 변경 후 저장 4개 68%와 재인코딩 안내 확인. node --check 통과. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 혼합 선택 | 부하 약 5~7. 첫 시험은 영상 전용 앨범 버튼을 눌러 실패했다. 시작 버튼으로 바꿔 시스템 선택기를 캡처하고 상대 좌표를 확인했다. 회전된 세로 MOV·JPEG·가로 MOV를 함께 골라 재개, 세 장면 재생, 저장 전 68% 안내까지 1회 통과했다. 재현 스크립트의 세 파일은 첫 시험 자료와 디코딩한 픽셀 해시가 같다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 화면 비율 | 부하 약 4~7. 초기 2/3 통과. 잘림 경고에서 아이콘 이름만 읽혀 접근성 문구를 통합했다. 이후 재개 시 미리보기 -11800/-12784로 실패해 단순 컷을 플레이어 레이어에 배치했다. 재생 및 맞춤·채우기 캡처 후 저장 창 아래의 경고를 찾지 못해 실패했다. 경고를 맨 위로 옮기고 구도 확인 버튼으로 돌아가는 검사 1회 통과. | 2026-12-15 |
| macOS, 2.0 개발본, 화면 비율 | 부하 약 5. 공용 잠금, 작업 수 1. MixedCanvasTests 3건과 OutputSpecTests 4건 통과. 480×480 MOV에서 사진 위쪽 여백과 중앙·왼쪽 픽셀을 검사했다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 여행 편집 재생 시각 5회 | 부하 약 4~6. TEST_RUNNER_BOKKI_LIVE_MAP=1, TEST_RUNNER_BOKKI_PREVIEW_ONLY=1. GuideUITests/testFreezeKeepsStickerAndSoundWithScene 5/5 통과(346.8초). 제주시 지도 삽입과 재개 이후 재생할 때 StillLayers의 실제 onAppear 시각이 매회 8.500초 이상 11.042초 미만이었다. 저장본 확인은 별도 1회다. | 2026-12-15 |
| BOKKI-Editor-rows, 여행 미리보기 첫 반복 | 부하 약 5~7. TEST_RUNNER_BOKKI_PREVIEW_ONLY=1과 TEST_RUNNER_BOKKI_LIVE_MAP=1로 반복해 4/5 통과(366.0초). 첫 회 재생 위치 22.9436초까지 진행됐으나 8.500~11.042초의 화살표를 확인하는 검사가 시간 초과됐다. 접근성 검사 간격이 최대 4초였다. 화면이 나타날 때 DEBUG에서 시각을 남기고 실제 표시 시점이 구간 안인지 확인하도록 변경했다. | 2026-12-15 |
| BOKKI-Editor-rows, 여행 영상 저장본 독립 검사 | 부하 약 5~6. 사진 보관함 MOV를 그대로 복사해 대조했다. H.264 720×1280 24fps 870프레임, AAC 32kHz 스테레오, 모두 36.25초. FFmpeg로 지도 2.5~5.5초, 이어진 정지 화면 72프레임과 첫 샘플의 60번 프레임 SSIM 0.983~0.990, -55dB 이하 구간 2.502~8.496초를 확인했다. 8.5초 전후 20ms에서 딩 음원과의 정규화 상관계수 최대 0.988, 시차 0. 네 시점에서 모의 Welcome! 자막, 제주시·OpenStreetMap 표기, 정지 화면, 화살표를 확인했다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 실제 지도와 정지 화면 재생·저장 | 부하 약 4~6. 같은 비율 정지 화면의 불필요한 합성을 생략한 뒤 GuideUITests/testFreezeKeepsStickerAndSoundWithScene 1/1 통과(97.8초). TEST_RUNNER_BOKKI_LIVE_MAP=1로 예시 제주시를 직접 선택했다. 모의 자막과 스티커·딩, 정지 화면 추가·취소·재실행, 지도 삽입 후 재개하고 재생해 8.5초 이후 스티커 위치를 지나 사진 보관함 저장·결과 열기까지 확인했다. ElevenLabs 전송은 없었다. | 2026-12-15 |
| macOS, 2.0 개발본, 장면 삽입과 자막 색 수정 후 전체 엔진 | 부하 약 4~6. BOKKICoreTests 292/292 통과(199.8초), 실패·건너뜀 0건. 알파가 있는 그림을 기본 장면으로 쓸 때 H.264로 쓰는 검사와 투명 스티커 합성을 포함한다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 자막·화살표·효과음·정지 화면·제주시 지도 | 부하 약 4~8. 첫 검사 0/1 통과. 모의 자막과 효과를 넣고 3초 정지 화면의 취소·재실행·재개까지 확인했다. 실제 지도 삽입 후 36.25초와 효과 시각 8.5초가 맞았으나 미리보기 -11800이 발생했다. 영상 바탕의 HEVC 알파를 H.264로 바꾼 뒤에도 0/1 통과. 하위 오류 -12784와 720×1280, 1080×1920 혼합 구성을 확인했다. | 2026-12-15 |
| 로컬 브라우저, 2.0 정지 화면 체험 | 부하 약 5. `?freeze=1` 체험에서 2.5초 지점에 정지 화면 3초 삽입 후 13초, 취소 10초, 재실행 13초를 확인했다. 재생 시 정지 화면이 끝난 다음 화살표가 다시 보였다. 브라우저 오류 0건. | 2026-12-15 |
| macOS, 2.0 개발본, 여행 편집 통합 검사 | 부하 약 4~6. 첫 검사 3/4 통과. 테스트를 앱의 `jsonData` 방식으로 수정한 뒤 3/4 통과. 자막이 들어갈 프레임에 녹색 픽셀이 0개였다. 색 지정 시점을 바꿔 4건씩 5회, 20/20 통과(79.0초). 샘플 영상 두 편, 실제 추출 사진, 단색 시험용 지도 자리, 투명 표시와 딩을 사용했다. 삭제 구간과 자막을 포함한 .finalier 재독, 원본 4개 바이트, MOV 음원 검사와 8개 시점의 픽셀을 대조했다. | 2026-12-15 |
| macOS, 2.0 개발본, 중간 삽입 | 부하 약 4~5. SceneInsertionTests 3건과 EditProjectTests 60건 통과. 프레임 맞춤, 음원 원본 오프셋, 비활성 설정, 연속 삽입·빈 구간과 원본에 연결한 자막을 확인했다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 꾸미기부터 FINALiER 확인창 취소까지 | 부하 약 4~11. GuideUITests/testStickerWithSoundIsOneEdit 5/5 통과(319.3초). 스티커와 소리를 넣고 앱 재실행·부분 복원·재생 후 프로젝트 목록에서 FINALiER를 선택했다. 원본 영상·소리와 복원 가능한 구간 2개, 제외되는 화면·추가 소리 각 1개, 영상 저장 안내를 확인했다. 5회 모두 취소 후 목록에 프로젝트가 남았다. 실제 iCloud 전송은 하지 않았다. | 2026-12-15 |
| macOS, 2.0 개발본, 꾸미기·복원·FINALiER 변경 후 전체 엔진 | 부하 약 4~6. BOKKICoreTests 288/288 통과, 건너뜀·실패 0건(178.8초). StickerRecoveryTests 4건 포함. 모의 미디어로 만든 .finalier를 패키지 라이브러리로 재독했다. 삭제된 지도와 영상 두 원본, 자막 105프레임을 확인했다. 스티커와 소리 줄은 제외되고 지도 복원 전후 자막은 0.5초와 3.5초에 시작한다. iCloud 전송과 FINALiER 앱에서의 재생은 미검증이다. | 2026-12-15 |
| macOS, 2.0 개발본, 복원 시 자막 기준 | 부하 약 5. 동시 접근을 없앤 뒤 `testProposedRecoveryCountsOnlyWhatOverlapsTheSelection` 5/5 통과. 같은 1.5~2.0초 선택에서 수동 자막은 0.5초 남고 원본 1초 프레임에 연결된 예전 자막은 숨겨진다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, FINALiER 내보내기 전 확인 | 부하 약 5~6. 꾸미기와 부분 복원 뒤 프로젝트 목록의 내보내기를 열어 원본과 소리, 지운 구간 2개, 빠지는 화면과 추가 소리 각 1개, 완성 영상 저장 안내를 확인했다. 취소 버튼을 찾지 못해 0/1 통과. 전송하지 않았다. 취소를 명시한 alert로 변경했다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 꾸미기와 팁 각 5회 | 부하 약 4~6. GuideUITests 10/10 통과(470.7초). 편집 재개·삭제·부분 복원·재생과 모든 팁 끄기·재실행 후 설정에서 다시 켜기를 반복했다. FINALiER 확인창을 추가하기 전의 시험이다. | 2026-12-15 |
| 로컬 브라우저와 BOKKI-Editor-rows 앱 번들 | 부하 약 5. `?stickers=1`에서 하트 검색 4개, 딩과 동시 삽입, 취소·재실행, 분할 후 범위에 따른 복원 표시를 확인했다. 효과음 선택은 없음과 100개, 별도 소리 목록도 100개다. 물방울 10 검색·미리듣기·삽입을 확인했다. 6개 분류의 이름·글리프 150개가 모두 고유하며 웹 CSS와 일치한다. 앱 번들의 카탈로그·글꼴·라이선스·M4A가 원본과 일치한다. afinfo로 100개 모두 AAC 44.1kHz, 오디오 데이터 해시 100종, 목록의 소수 둘째 자리 반올림과 실제 길이 차이 최대 4.989ms를 확인했다. | 2026-12-15 |
| macOS, 2.0 개발본, 자막 기준 시각 검사 | 부하 약 5. 수정 후 반복에서 예전 자막을 구성하는 테스트 코드가 project를 동시에 읽고 쓰면서 중단됐다. 이후 나머지 10건은 통과했지만 전체 판정은 실패다. 원본 ID를 먼저 지역 변수에 저장했다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 스티커와 팁 | 부하 약 5~8. 2/2 통과(105.6초). 삽입·재실행 후의 스크린샷에서 흰 화살표의 투명 배경 확인. 스티커와 효과음을 한 번에 취소·재실행하고 앱 종료·재개, 분할·삭제 후 가운데 절반 복원과 재생 진행 확인. 모든 팁 끄기와 재실행, 설정에서 다시 켜기 확인. | 2026-12-15 |
| macOS, 2.0 개발본, 첫 전체 엔진 검사 | 부하 약 5~6. 286/287 통과(183.7초). 새 테스트에서 수동 자막의 뒷부분을 살릴 때 해당 자막이 안 보일 것으로 잘못 예상했다. 직접 입력한 자막과 원본 프레임을 따르는 예전 자막을 나눠 출력 자막과 대조하도록 고쳤다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 꾸미기 첫 검사와 보완 | 부하 약 3~5. 첫 1/3 통과(모의 내레이션). 121프레임 샘플의 남은 길이 2.542초와 설정 버튼 식별자를 수정했다. 정지 화면 합성 중 -11800이 발생해 직접 그리도록 했다. 다음 0/2 통과. 자식 이미지 식별자를 찾지 못하고 팁 하위 메뉴를 누르지 못해 화면 캡처와 재생 시각을 대조하고 팁 선택을 바로 표시했다. | 2026-12-15 |
| macOS, 2.0 개발본, StickerRecoveryTests | 부하 약 4~5. 분할 전 ID를 쓴 첫 검사 1/2 통과. 분할 결과의 ID로 수정해 2/2 통과(5.0초), 5회 반복 10/10 통과(19.3초). 끝 0.3초 제한과 삽입 실패 시 원상 유지, 삭제 후 JSON 재개와 1.2~1.8초 복원 확인. 실제 효과음의 0.2~0.8초 조각과 합성 음원을 검증했다. 2.6초 MOV의 0.8·1.1·1.5·1.7초 프레임에서 가운데 색과 투명 테두리를 대조했다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 촬영 강도 복원 | 부하 약 3~8. GuideUITests 3/3 통과(87.1초). 다음 컷 → 강도 변경 → 촬영 강도 80%로 되돌리기 → 지금 보는 5번 컷만 적용 → 취소를 확인했다. 대상 2개 일괄 적용·취소와 저장 설정별 무인코딩 검사도 통과했다. 촬영 정보는 모의 값이다. | 2026-12-15 |
| macOS, 2.0 개발본, 촬영 연동 변경 후 전체 엔진 | 부하 약 3~5. BOKKICoreTests 284/284 통과, 건너뜀·실패 0건, 180.1초. 공용 잠금과 단일 작업으로 실행했다. | 2026-12-15 |
| macOS, 2.0 개발본, CameraHandoffTests 5회 | 부하 약 5~6. 혼합 출력의 프레임 수 하한과 표시 시각 검사를 추가한 뒤 7건씩 5회, 35/35 통과(35.2초). 합성 MOV에서 무인코딩 구간·재정렬·동일 규격 두 원본 병합의 회전, 색 태그, 48kHz 오디오, 표시 시각, 표식을 대조했다. 실기기 HDR 색감과 Photos 경유는 미검증. | 2026-12-15 |
| macOS, 2.0 개발본, 혼합 영상 일반 저장 | 부하 약 6~7. 무인코딩 거절 후 일반 저장까지 확장한 7건 중 1건 실패. 29.97 Rec.709와 59.94 HLG를 이으면 180프레임, 44.96fps가 됐다. 시간 기준 트랙을 비워도 단독 재현. 변환기가 1001/60000초마다 같은 화면을 유지하도록 바꿨다. CAM 7건과 EncoderPort 8건 통과(38.6초). 240프레임, 4.004초, HLG·BT.2020, 프레임 시각과 오디오 끝점 오차 1ms 이내. | 2026-12-15 |
| 2.0 체험, 로컬 브라우저 | `design/preview/?cam=1`에서 촬영 룩 80% → 촬영 시간순으로 정리 → 09:12, 12:24, 17:48. 가운데 Filter 컷만 색 효과가 없고 두 CAM 원본은 강도를 유지했다. 편집과 저장 화면에서 합계 15초와 인코딩 이유를 확인했다. CSS 모의 색감과 모의 저장이다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 촬영 정보 | 부하 약 3. 모의 6개 중 1·5번에만 Rome 80% 적용, 원본 비교와 일괄 되돌리기, 저장 설정에 따른 무인코딩 여부 2/2 통과(51.5초). | 2026-12-15 |
| macOS, 2.0 개발본, CAM과 Filter 표식 | 부하 약 4~6. 첫 3건 중 충돌 처리 1건 실패. 역할과 QR 표식 중복 판단을 수정하고 실제 Rome 룩 합성을 포함한 선별 99건 통과(30.8초). 자막을 입힌 뒤 효과음을 섞은 MOV 재독, 렌즈 행렬 변조와 QR 누락 거절 등을 더한 CAM·AudioMix 12건 통과(24.8초). `tools/make-camera-fixtures.sh`와 `Tests/Fixtures/clips/camera-{2997,hlg-5994}.mov` 사용. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 미리듣기 재검증 | 부하 약 6, 선택 변경과 동시에 이전 미리듣기를 폐기하도록 고쳤다. 테스트는 스위치 안쪽을 누르고 실제 켜짐 상태까지 확인한다. 키 없이 원음 준비·듣기 → 생성 불가 → 추가 소리 포함 → 이전 미리듣기 제거 → 재준비·듣기 → 닫기 연속 5/5 통과(158.8초). 직전 실패에서 스위치 상태는 수집하지 않아 원인 단정은 보류한다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 전송 확인과 취소 | 부하 약 7. alert 변경 후 모의 자막 취소·재시도와 내레이션 2건 통과. 이어 각 5회 반복한 10건 중 취소·재시도 5/5, 키 없는 미리듣기는 4/5. 한 번은 스위치를 탭한 뒤 재준비 버튼을 찾지 못했다. 모의 자막은 0.500~1.250초, 번들 효과음을 사용한 내레이션은 2.500초에 삽입했다. 실제 API·키체인·마이크는 사용하지 않았다. | 2026-12-15 |
| macOS, 2.0 개발본, 자동 자막과 편집 타이밍 | 첫 선별 91건 통과 후 전환과 소수점 컷 경계까지 추가. 부하 약 4~5, 전체 277건 통과, 건너뜀·실패 0건, 179.5초. SpeechTests 6건 포함. 440·1800·660·880Hz 중 지운 구간의 1800Hz만 제외하고 3초 무음을 유지했다. 출력 M4A를 디코딩해 확인했다. 음량 0, 마지막 컷 삭제, 29.97fps, 전환 직후 삭제, 자막과 내레이션의 지도 뒤 시간, 복원 후 자막 범위 회귀도 통과했다. | 2026-12-15 |
| 웹 편집 체험, 2.0 개발본 | 로컬 브라우저에서 ?speech=1 원음과 효과음 포함 재생 시간 증가, 13초 편집본에 예시 자막 2개 삽입 후 되돌리기, 확인 취소 시 효과음 선택 유지, 캐시 갱신 후 Beginner 재생 삼각형 아이콘을 확인했다. 웹에서 음성 인식이나 파일 전송은 하지 않는다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 음성 도구 첫 검증 | 부하 약 4. 첫 3건 중 모의 내레이션 삽입 통과, 자동 자막 2건은 Form 아래 버튼을 찾지 못했다. 하단에 주요 버튼을 고정한 뒤 키 없는 미리듣기·내레이션·도움말 3건 통과, 1건은 시스템 확인창의 Cancel을 찾지 못했다. 확인을 두 선택지가 있는 alert로 바꿨다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 실제 지도 출력 재검증 | 무음 처리 변경 후 부하 약 5, testSampleMapThroughReopenAndExport 통과(56.36초). 시뮬레이터 사진 보관함의 MOV는 720×1280, 24fps, 798프레임, 33.250초, AAC 33.249938초였다. FFmpeg에서 2.500~5.500초 사이 정확히 3초 무음을 확인했다. 2.75~5.25초 평균 -91dB, 앞뒤는 -33.8/-33.0dB였다. 4초 프레임은 출처가 보이는 수정 전 프레임과 동일했다. 실기기와 외부 플레이어 전반은 미확인이다. | 2026-12-15 |
| macOS, 2.0 개발본, 사진 장면 소리 검사 | 부하 5 안팎. 아래 114건을 무음 처리 변경 후 재실행해 실패 0건, 30.01초. 사진 장면의 오디오 구간과 내부 PCM을 검사하고 앞 영상은 무음이 아님을 확인했다. | 2026-12-15 |
| macOS, 2.0 개발본, 재개와 앱 연동 | 부하 약 6. EditProjectTests 60건, ExportPlannerTests 17건, FinalierExportTests 11건, LookTests 9건, MP4OutputTests 8건, OutputSpecTests 4건, SubtitleTimeTests 5건으로 총 114건 통과, 29.65초. 오래된 이력 거부, 10단계 제한, 맨 앞 지도의 프레임레이트와 삭제한 장면의 원본 누락 처리 포함. 실제 FINALiER 앱에서 열거나 iCloud Drive로 전송하지 않았다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 이력과 실시간 지도 | 부하 약 6, UI 4건 통과, 173.73초. 저장 설정·부분 복원 후 재생, 앱 강제 종료와 재실행 두 번을 거쳐 지운 장면 2개 → 되돌리기 1개 → 다시 실행 2개 확인. 예시 제주시 타일 요청, 지도 삽입, 되돌리기와 다시 실행, 재개, 인코딩 안내, 저장본 재생까지 확인했다. 33.25초 MOV의 4초 화면에서 출처를 확인했다. 별도 FFmpeg 디코딩에서 2.75~5.25초 구간에 평균 -34.3dB 소리가 발견돼 실제 무음 데이터를 쓰도록 수정했다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 무인코딩 사전 안내 | 최초 부하 약 6. 세 가지 저장 방식 선택 1건 통과, 무인코딩 스위치 행을 탭한 두 검사에서 버튼 잠금 단언 실패. 스위치 내부 컨트롤을 조작하고 실제 값을 읽도록 시험을 수정했다. 부하 약 7에서 설정 변경과 부분 복원·저장본 재생을 각각 5회씩 실행해 10회 통과, 실패 0건, 350.94초. | 2026-12-15 |
| 브라우저, 2.0 개발본, `?mix=1` | 13초 구성에서 두 번째 사진 때문에 인코딩이 필요한 안내를 확인했다. 사진 삭제 후 10초와 무인코딩 가능 예상, 작은 용량으로 바꿨을 때 인코딩 필요, 원본 화질 우선 복귀 및 되돌리기 후 13초와 사진 안내를 확인했다. 웹은 실제 인코딩을 하지 않는다. | 2026-12-15 |
| macOS, 2.0 개발본, 혼합 편집 | 부하 약 23, 선별 35건 통과. MP4OutputTests에서 3초 사진 90프레임, 샘플 두 편과 합친 출력 289프레임, 사진 전후와 중간 프레임의 픽셀, 오디오 트랙, 패키지의 원본 내용과 삭제 표시, 재개 후 자막 시작 7.5초를 확인했다. 무인코딩 사전 검사와 실제 컷 거부 사유가 같았다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 사진 접근 거부 | 전용 시뮬레이터 부팅 후 Editor의 Photos 권한을 revoke하고 같은 앱에서 도움말과 샘플 6개 연결을 실행했다. test-without-building 2건 통과, 71.57초, 준비 시 부하 11, 테스트 중 64. 종료 시 기존 테스트용 사진 권한 grant 확인. 처음으로 권한을 허용하는 흐름과 거절 후 내보내기는 이 실행에 포함되지 않았다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 첫 편집 | 기존 실행기의 두 번째 연결도 첫 테스트 전에 종료돼 대기 명령만 정리했다. 공용 잠금으로 빌드 및 테스트를 직렬 실행하고 작업 수를 1로 제한했다. 빌드 시 부하 약 94, 첫 테스트 진행 중 42. UI 4건 통과, 실패 0건, 224.72초. testFirstEditThroughSavedVideo에서 샘플 시작, 분할·삭제, 가운데 절반 선택·재생·복원, 4단계 저장 취소·재시도, Photos 저장본 재생 요청 및 읽어 온 길이(695/24초 ±0.07초) 확인. 지운 장면 전체 복원, 지도 미리보기 전 상태, 샘플 6개 연결도 확인. 기기에서의 실제 음질·화질은 별도다. | 2026-12-15 |
| 로컬 웹 체험 `?lesson=1` | 브라우저에서 6개 샘플 분할·삭제, 2.50초 중 가운데 1.25초 선택 및 복원, 잔여 구간 2개, 예상 길이 28.75초와 결과 재생 시작을 확인했다. 웹은 예시당 5초를 쓰고 실제 파일은 저장하지 않는다. | 2026-12-15 |
| macOS, 2.0 개발본, 첫 편집과 CAM 원본·처리본 | 공용 잠금 후 작업 수 1, 부하 약 162에서 시작. 최신 VideoEncoding 포함 EditProjectTests 58, ExportPlannerTests 17, FrameRateSpecTests 1, MP4OutputTests 6건 통과. 82건 실패 0, 127.28초. testSampleLessonExportsOnlySelectedFramesAfterReopening에서 번들 6개 × 121프레임 중 첫 영상의 [0,60), [75,105)와 나머지 5편을 저장했다. 프로젝트 재개 후 검증 성공, 결과 695프레임과 길이, 오디오 트랙 확인. testCameraRecipeFlagsInMovieFiles는 합성 Rec.709 MOV의 lutApplied 0과 1을 각각 재독했다. 단일 복사는 두 상태 보존, 단일 강제 재인코딩은 0 해제 및 1 보존, 혼합은 모두 제거됐다. | 2026-12-15 |
| BOKKI-Editor-rows, 2.0 개발본, 첫 UI 실행 | 동시에 여러 앱이 빌드되어 부하 418 이상. Swift 컴파일과 서명 후 첫 테스트 시작 전 실행기 연결 종료. 남은 Xcode 명령만 중단했다. 테스트 통과로 집계하지 않는다. | 2026-12-15 |
| 2026-12-14 V4·TestFlight 빌드 100(`e46cd02`, bump `3df1311`, 외장 드라이브 `BOKKI_BUILD_ROOT`) | `tools/testflight.sh`: 패키지 받기 + `SourcePackages/**/._*` 삭제 뒤 `** ARCHIVE SUCCEEDED **`, `** EXPORT SUCCEEDED **`(28M, CFBundleVersion 100), `UPLOAD SUCCEEDED`(delivery `bae4858a`), `build 100 is VALID`. test.md V4 지움. 실기기 미확인 | 2026-12-14 |
| 2026-12-14 H6·V5 iPad UI 실패 4건 수정·iPad 전체 재실행·iPhone 회귀(작업 트리, 미커밋) | 원인·수정: ① `RecentProjectsUITests`·`SampleVideosUITests` — **앱 버그**(`ProjectsTab.swift` `RecentProjectCard`의 9:16 썸네일 `.scaledToFill()` 히트 영역이 카드 위로 ~83pt 넘쳐 iPad 그리드 위 `See all`·`Practice with sample videos` 탭을 가로챔 → `.allowsHitTesting(false)`·`.contentShape` 추가; `RecentProjectsUITests` iPad 팝오버 바깥 탭을 `(0.05, 0.2)`로 보정). ② `TouchScenarioUITests` — **테스트 수정**(화면 폭에 맞춰 타일 수 계산, 부족 시 `XCTSkip`). ③ `CanvasSheetUITests` — **앱+테스트**(`ExportViews.swift` `CanvasStartSheet` `.presentationDetents([.medium, .large])`로 잘림 해소, `flip()` 보강). 검증: `** TEST BUILD SUCCEEDED **`. iPad(BOKKI-Editor-ipad-rows, 부하 4~27): `CanvasSheetUITests` **5/5**, `RecentProjectsUITests` **5/5**; 전체 66건 **63 통과, 2 건너뜀, 1 실패**(`GuideUITests.testExportOffersThreeWaysBeforeTheSettings`, `list.swipeUp()`이 iPad 시트 하단에서 스크롤 누락 → 폼 내부 드래그로 수정 뒤 **5/5 통과**). iPhone 회귀(BOKKI-Editor-rows, 부하 7~19): 변경 5개 묶음 18건 중 17 통과, 1 실패(`RecentProjectsUITests` `[0.05, 0.05]` 상태 바 간섭 → `[0.05, 0.2]`로 수정 뒤 iPhone **3/3**, iPad **3/3** 통과, 부하 7~271, `** TEST EXECUTE SUCCEEDED **`). test.md H6·V5 지움 | 2026-12-14 |
| 2026-12-10 V1·V2, main `b1f8ca9`(레인 탭 보완 + 터치 기록 미룸 커밋) | 엔진 전체(Mac, 부하 4~7): **255건, 1 건너뜀, 0 실패**(`** TEST SUCCEEDED **`, 295초). 앱 `** TEST BUILD SUCCEEDED **`. iPhone UI 전체(BOKKI-Editor-rows, 부하 19~62): **66건, 63 통과, 3 건너뜀, 0 실패**(`** TEST EXECUTE SUCCEEDED **`, 1600초) — LayerTrim 3건 포함. test.md 2-13·V1·V2 지움 | 2026-12-10 |
| 2026-12-10 LayerTrim 원인 가르기(test.md 2-13, 작업 트리, iPhone BOKKI-Editor-rows) | 가설: `RawTouchProbe`의 `touchesBegan`에서 `fingerDown`이 `touchLogVersion`을 올려 `cutlist` probe가 터치 전달 도중 다시 그려짐 → SwiftUI 제스처가 터치를 놓침. `logTouch`의 갱신을 다음 메인 루프로 미룸(`-ui-test` 전용). ① 레인 탭 보완 + 미룸(부하 15~54): LayerTrim `-test-iterations 5` **15/15 통과**, 터치 묶음(TouchScenario·SelectionBeforeAdd·SubtitleGrid) **20건 중 19 통과**(`testTappingTheOtherLanesSlotMovesThePickWithoutOpening` 첫 음악 칸 탭 빠짐, 11-30에도 부하 실패 기록). ② 대조: 미룸만, 레인 보완 뺌(부하 16~143): LayerTrim **15회 중 13 실패**, 모두 조각 고르기에서 `sel=none`·`touches=D`뿐(`Lb` 없음); 터치 묶음 + TimelineGesture **48 통과, 1 실패**(`testLookAppliesToTheCutAndUndoRestoresIt` 하노이 타일 스크롤, 11-29부터 알려진 것). → 미룸은 **끌기**를 살리고(보완만일 때 끌기 실패 6/15 → 0/15), 레인 **탭**은 미룸으로도 안 잡혀 보완이 필요. 두 수정을 함께 둠 | 2026-12-10 |
| 2026-12-10 LayerTrim 레인 탭 보완(test.md 2-13, 작업 트리·커밋 안 됨, iPhone BOKKI-Editor-rows, 부하 48~76) | 진단 2회차: 실패 때 `touches=D`뿐(`Lb` 없음) → 레인 `DragGesture`가 탭을 아예 못 받음, 3회차는 중단. 레인에도 `RawTouchProbe` 보완(기록 `rawL`)을 넣고 `** TEST BUILD SUCCEEDED **`. `LayerTrimUITests` `-test-iterations 5`: **15회 중 9 통과, 6 실패**(오버레이·음악·자막 각 2). 실패 6건 모두 `sel=`은 맞음(조각 고르기는 됨), 그다음 **손잡이 끌기**가 안 먹음(`the start did not move` 3, 끝 손잡이 위치 60pt 어긋남 3), 기록은 `touches=D`뿐 → 끌기도 같은 이유로 빠짐. 터치 묶음(TouchScenario·SelectionBeforeAdd·SubtitleGrid) **20건 중 17 통과, 3 실패**: `testASlotLeftForACutStartsOver`(`touches=D`뿐, 2-2 종류), `testTappingTheOtherLanesSlotMovesThePickWithoutOpening`(앨범 안 열림, 11-30에도 부하로 실패 기록), `testEmptySubtitleSegmentInsertsAndOpensTheSheet`(`touches=D LPend`, 빈 자막 칸 탭 빠짐). 보완 때문인지 기존 빠짐인지 1회로는 판정 못 함 | 2026-12-10 |
| 2026-12-09~10 LayerTrim 원인 찾기(test.md 2-13, iPhone BOKKI-Editor-rows) | main 빌드(`dd`)와 PostHog 빌드(`dd-posthog`)를 번갈아 2회씩(부하 9~90): `testOverlayEndsTrim`·`testSoundEndsTrim` 실패 main 2·2건, PostHog 3·1건 → PostHog 무관. 실패 화면 녹화의 탭 좌표 (265, 642)는 그려진 음악 조각 위, `sel=none`, `touches=D`뿐. 레인 진단 기록(`Lb`/`Le`/`Le0`/`Lec`/`Lc`/`Lt`/`Lx`, 커밋 안 됨)을 넣은 빌드: 첫 빌드는 `dd`의 PostHog `._*.h`로 컴파일 실패 → `._` 1495개 지우고 다시 `** TEST BUILD SUCCEEDED **`. 1회차(부하 240~380) **2/2 통과**, 2회차 실패(`touches=D`뿐), 3회차 중단(위 줄) | 2026-12-10 |
| 2026-12-09 PostHog 붙인 뒤(브랜치 `posthog-analytics`, 키 없음; `dd-core-posthog`·`dd-posthog`) + iPad UI 전체(main 코드, `dd-ipad`) | 엔진 `UsageEventsTests` **5/5**, 앱 `** TEST BUILD SUCCEEDED **`(exFAT `._*.h` 지운 뒤), Info.plist `PostHogAPIKey`=빈 값·`PostHogHost`. iPhone(BOKKI-Editor-rows, 부하 30~50) Guide·SubtitleGrid·TimelineGesture·LayerTrim **41건 중 39 통과**; 실패 `LayerTrimUITests` 오버레이·음악은 다시 해도 실패, main 빌드와 번갈아 2회씩(부하 9~90): main 2·2건, PostHog 3·1건 실패 → PostHog 무관(test.md 2-13). iPad(BOKKI-Editor-ipad-rows, 부하 30~90) 전체 **63건: 52 통과, 2 건너뜀, 9 실패** → 9건 다시: 5 통과, **4건 같은 값으로 다시 실패**(test.md H6). 키 있는 전송·기기는 안 함 | 2026-12-09 |
| 2026-12-09 아이패드 모드 병합 뒤(`db274a8`) iPad 시뮬레이터(BOKKI-Editor-ipad-rows, iPad Pro 13" iOS 27, 대표 허락) `iPadModeUITests`, 부하 200~370 | **3/3 통과**(`** TEST EXECUTE SUCCEEDED **`, 1624초): 가로 패널 미리보기 옆, 세로 패널 도구 아래, 키보드 단축키(963초). 다른 UI 묶음은 iPad에서 안 돌림 | 2026-12-09 |
| 2026-12-09 아이패드 모드 병합 뒤(`db274a8`) iPhone UI 묶음 전체(BOKKI-Editor-rows) | `** TEST BUILD SUCCEEDED **`. 1차(부하 110~280) **66건: 42 통과, 3 건너뜀, 21 실패**: 대부분 실행 실패(`kAXErrorServerNotFound`, UI 조회 시간 초과, 메인 스레드 30초 바쁨, 편집 화면 안 뜸)와 부하 의존 값(스와이프 0.94초, 필터 `lookready=N`). 실패 21건만 부하 10~25에서 다시: **21/21 통과**(`** TEST EXECUTE SUCCEEDED **`, 982초). iPad 시뮬레이터·기기는 안 돌림 | 2026-12-09 |
| 2026-12-06 아이패드 모드 1단계(브랜치 `claude/project-thread-x7saw7`, 커밋 전; derived data `dd-ipad`, 부하 10~130) | `** TEST BUILD SUCCEEDED **`. 아이폰(BOKKI-Editor-rows): `TimelineGestureUITests`·`CanvasSheetUITests`·`TransportUITests`·`iPadModeUITests` **31 통과, 2 건너뜀(iPad 전용), 실패 0**(`** TEST EXECUTE SUCCEEDED **`; 앞 회차의 3건 실패는 실행 중 다시 빌드한 것과 "editor never appeared"였고 다시 돌려 통과). 아이패드(새 BOKKI-Editor-ipad-rows, iPad Pro 13" iOS 27): `iPadModeUITests` **3/3**. 자막 입력 회귀 `SubtitleGridUITests` 6/6(아이폰). 엔진 전체 250개 중 **1 실패**: `EngineReviewTests.testCancellingStopsTheRenderAndLeavesNoFiles`(취소 뒤 34초 > 4초, 부하 시간; 엔진 코드는 안 바뀜, 다시 돌리지 않음). Delete·Esc 키는 XCUITest로 보낼 수 없어 미확인. 스크린샷: 외장 드라이브 `ipad-shots/` | 2026-12-06 |
| 2026-12-06 A4 테스트 수정(`testADimmedToolSaysWhy`가 사라지는 `toast` 대신 `cutlist`의 `said=`를 봄; 앱 코드는 그대로), BOKKI-Editor-rows, 부하 82~165 | `** TEST BUILD SUCCEEDED **`. x3 두 번: 앱이 열린 3회 **모두 통과**(103·82·52초), 3회는 "the editor never appeared"·"does not have a process ID"(부하로 인한 실행 실패, 판정 없음). **iPhone 11 Pro 3/3 통과**(`** TEST EXECUTE SUCCEEDED **`, 131~138초, 고친 테스트를 넣은 기기 빌드) | 2026-12-06 |
| 2026-12-05 A4 재실행(`GuideUITests.testADimmedToolSaysWhy` x3, iPhone 11 Pro, 빌드 99 코드 Debug) | 첫 시도는 UI 자동화 암호 인증 취소로 0회 실행. 두 번째 **0/3**(줄 90, `toast` 없음). 앱 로그에는 매번 `message: Nothing to undo yet.` → 앱은 안내를 띄움. XCUITest 단계 시간: 탭 전후 "Wait for com.bokki.editor to idle"이 매번 60초 시간 초과, 안내는 2.2초 뒤 사라지므로 확인 시점(탭 후 약 60초)에는 없음. 테스트 쪽 타이밍 문제(기기에서 앱이 idle이 안 됨; 같은 이유로 다른 기기 테스트도 수백 초) | 2026-12-05 |
| 2026-12-05 기기 확인 M1·L10·M2~M5(iPhone 11 Pro, 빌드 99와 같은 코드 643446f Debug, 테스트 영상 2개를 `-add-video`로 사진에 추가) | `** TEST BUILD SUCCEEDED **`, 실행 `** TEST EXECUTE FAILED **`: 8개 중 **7개 통과**. 통과: `RotatedVideoUITests`(M1), `LayerTrimUITests` 3개(L10), `CanvasSheetUITests` 2개(M2·M4·M5), `GuideUITests.testTheHintFollowsTheEdit`(M3, 798초). **실패**: `GuideUITests.testADimmedToolSaysWhy` — 흐린 되돌리기 탭 뒤 5초 안에 `toast`가 안 보임(되돌리기가 흐린 것은 통과; A4). 한 번만 돌림, 총 2542초 | 2026-12-05 |
| 2026-12-04 빌드 98 코드 리뷰 수정 뒤(작은 용량 비저장·남는 채우기·전환 기준 순서, BOKKI-Editor-rows, 부하 10~29) | `** TEST BUILD SUCCEEDED **`. `CanvasSheetUITests` 두 테스트 각 **3/3**. 새 테스트는 첫 수정을 끈 빌드에서 **실패**(`out=`에 작은 용량이 남음) 확인 뒤 되돌림. `GuideUITests.testExportOffersThreeWaysBeforeTheSettings`, `RotatedVideoUITests`, 영상 추가·전환 4건(`TimelineGestureUITests`) **모두 통과**. UI 전체 묶음과 엔진은 돌리지 않음(앱 코드만 바뀜) | 2026-12-04 |
| 2026-12-04 세로 영상 회전·화면 비율 저장·되돌리기 멈춤 수정 뒤(BOKKI-Editor-rows, 부하 10~90) | 고치기 전 `RotatedVideoUITests` `frame=640x360`(누움), 고친 뒤 `frame=360x640` **5/5**. `CanvasSheetUITests` **3/3**. UI 전체 묶음 **61건 통과, 실패 0**(`** TEST EXECUTE SUCCEEDED **`). 엔진 전체 **250개 중 1개 건너뜀, 실패 0**(`** TEST SUCCEEDED **`; `addClips`·`canUndo` 수정 전에 돌렸고 그 둘은 앱 코드). 중간에 `LayerTrimUITests` 음악·자막 각 4/5(부하 약 60, 고른 탭이 `sel=none`, test.md 2-2), 뒤 전체 묶음에서는 통과. 손으로: 세로 영상이 똑바로 열림, 1080P로 바꾼 편집을 닫았다 열면 칩이 1080P 유지. 못 본 것: 틀을 고른 미리보기 그림(시뮬레이터 -11800), 회전 뒤 그림, 기기 | 2026-12-04 |
| 2026-12-03 자막·오버레이·음악 길이 조정(새 `LayerTrimUITests`, BOKKI-Editor-rows, 부하 12~30) | **고치기 전** 세 종류 모두 실패(길이는 그대로, 화면만 움직임). 1차 수정 뒤 오버레이·음악 2/2, 자막 0/2(빈 칸 버튼이 손잡이 바깥쪽을 가로챔). 2차 수정 뒤 **각 5/5**. 관련 UI 네 묶음 **47/47**, 엔진 전체 **249개 중 248 통과, 1 건너뜀, 실패 0** | 2026-12-03 |
| 2026-12-02 B7 기기 탭(`testEmptyLanePillsLetGoOfTheSelectedCutFirst` x5, iPhone 11 Pro, 빌드 95 코드, 부하 약 50) | `TEST BUILD SUCCEEDED`, 실행은 "Timed out while enabling automation mode"로 시작 못 함(암호 입력 없음, J3). 판정 없음 | 2026-12-02 |
| 2026-12-02 스토어 스크린샷(`StoreShotsUITests`, 임시 iPhone 18 Pro Max 시뮬레이터 iOS 27.0, 빌드 95 코드, 부하 20~140) | 영어 1차 실패(사진 권한 화면에서 멈춤) → 권한을 준 뒤 **통과**. 한국어: 설치 다시 한 뒤 첫 화면이 비지 않아 2번 실패, 1번은 샘플 버튼 탭 뒤 편집 화면이 안 뜸 → 시뮬레이터를 지우고 권한을 준 뒤 **통과**(`** TEST EXECUTE SUCCEEDED **`). 14장 모두 App Store Connect에 COMPLETE. 임시 시뮬레이터는 지움 | 2026-12-02 |
| 2026-12-02 첫 탭 빠짐(test.md 2-2) 반복, 빌드 95 코드(`2127200`) 시뮬레이터(BOKKI-Editor-rows, 부하 25~131) | `testEmptyLanePillsLetGoOfTheSelectedCutFirst` **10/10**, `testASlotLeftForACutStartsOver` **10/10**(`-test-iterations 10`, `** TEST EXECUTE SUCCEEDED **`). 실패가 없어 `raw` 처리가 실제로 쓰였는지는 이번에도 못 봄 | 2026-12-02 |
| 2026-12-02 타임랩스 키프레임 복사 고침(`TimelapseBaker.writePictures`)과 앨범 선택 버튼 문구(`PickPurpose`) 뒤 엔진·시뮬레이터 UI(부하 50~230) | 고치기 전 맥에서 재현: 샘플 mp4 한 컷 전체 5초 간격(24·30·60fps)이 -11829 "열 수 없음"(대표 iPhone 빌드 94 로그와 같은 오류), 0.5~2초는 통과. 고친 뒤 `TimelapseTests` **15/15**(새 `testOneKeyFrameCopyFromAnMp4WithAnEditListIsMade` 포함), 엔진 전체 **247개 실패 0, 건너뜀 1**(`** TEST SUCCEEDED **`), UI `SelectionBeforeAddUITests` 6 + `testInsertAnotherVideoAtThePlayhead` + `testTimelapseShortensTheTimelineAndUndoRestoresIt` **8/8**(`** TEST EXECUTE SUCCEEDED **`). 앨범 영상 소리 넣기는 시뮬레이터 화면에서 봄(새 문구는 화면 미확인) | 2026-12-02 |
| 2026-12-02 자막 시트 키보드가 편집 화면을 줄이지 않게(`EditorView` `.ignoresSafeArea(.keyboard)`) 뒤 시뮬레이터 UI(BOKKI-Editor-rows, 부하 22~160) | `SubtitleGridUITests`·`SelectionBeforeAddUITests` **12/12 통과**(`** TEST EXECUTE SUCCEEDED **`, 자막+오버레이 저장 포함). 화면: 고치기 전 키보드가 오르면 미리보기 높이 0, 고친 뒤 미리보기가 시트 위에 보이고 아래 약 20%만 가려짐 | 2026-12-02 |
| 2026-12-02 컷 도구 줄에서 삭제를 분할 바로 다음으로(`EditorTools.swift`) 뒤 시뮬레이터 UI(BOKKI-Editor-rows, 부하 90~436, TestFlight 아카이브와 겹침) | `GuideUITests`·`TimelineGestureUITests`·`TouchScenarioUITests` 40건: 1차 35 통과, 5 실패(모두 "editor never appeared"·"process ID 없음" = 실행 실패). 그 5건만 다시(부하 125~200): **5/5 통과**(`** TEST EXECUTE SUCCEEDED **`) | 2026-12-02 |
| 2026-12-02 로딩 카드 뒤 덮개(`EditorView` 시작 화면 영상 넣는 중, `RootView` 영상 준비 중) 뒤 시뮬레이터 UI(BOKKI-Editor-rows, 부하 65~155) | `SampleVideosUITests`·`GuideUITests`·`RecentProjectsUITests` **8/8 통과**(`** TEST EXECUTE SUCCEEDED **`). 화면: "영상 넣는 중 6/6" 동안 시작 화면이 어둡게 덮이고 카드만 밝음 | 2026-12-02 |
| 2026-12-02 모서리 토큰(`TimelineView`·`ProjectsTab`·`EditorView`) 뒤 시뮬레이터 UI(BOKKI-Editor-rows, 부하 80~120) | `RecentProjectsUITests`+`SelectionBeforeAddUITests` 8건: 7 통과, 1 실패(`testDeletingAProjectFromTheListAsksFirst` "backing out keeps the project": 취소 뒤 행이 없음). 그 테스트 5회: 4 통과, 1 "editor never appeared". 취소 뒤 행이 사라진 것은 6번 중 1번, 테스트가 취소 버튼을 못 누르면 화면 아래 0.95 지점을 눌러 창을 닫는데, 그 자리가 아래쪽 "Delete project"에 닿을 수 있음 → 대체 탭을 위쪽 0.2로 옮긴 뒤 **8/8 통과**(부하 50~100). 앱의 취소는 `deleting = nil`만 함 | 2026-12-02 |
| 2026-12-02 기기 2-4 미리보기 동시 재생 프로파일링(iPhone 18 Pro Max, `6c7bcba`+모서리 토큰 Debug, 대표 지시·잠금 해제) | `testPreviewFiveVideosAtOnceForProfiling` **통과**(75초). `-skimlog`: 4K 미리보기 **8개 동시**(3840×2160·3840×3840·2160×3840, 5~592초), 8개 모두 그림 나옴, 파일 준비 25~57ms, 재생 준비 54~129ms. 남은 메모리 3320~3323MB로 그대로, 온도 nominal, 저전력 아님. 10초 건너뛰기 136번: 중앙값 756ms, 90% 1052ms, 최대 1260ms(1개만 열렸을 때는 142~211ms) | 2026-12-02 |

이전 결과(2026-12-01까지)는 `docs/archive/TESTING-history-*.md`(11-29~12-01, 11-16~28, 10월~11월 15일).

`AllLayersRepro`는 `Tests/Fixtures/clips/{A1,A2,B}.mov`를 `/tmp/bokki-full/`로 복사해 씁니다. 클립이 없으면 실패가 아니라 `XCTSkip`으로 건너뜁니다.

`settings.json`은 이제 **finalier-kit이 소유합니다**. `BOKKICore`가 `../finalier-kit`(products `FinalierProjectFormatKit`·`FinalierPackageIO`)에 의존하고, 키 이름은 `FinalierSettingsKeys`, 조립은 `FinalierSettingsBuilder.make`, 검사는 `FinalierSettingsContract.validate`가 맡습니다. `FinalierTemplates`에 남은 것은 BOKKI의 **값**뿐입니다. 이 변경으로 테스트가 141 → **146**이 됐습니다(`FinalierTemplatesTests` 5건).

대가가 둘 있습니다. (1) 경로 의존이라 `../finalier-kit`이 체크아웃 옆에 없으면 해석이 안 됩니다 — 신선한 클론과 거기서 만든 아카이브 둘 다. (2) 킷 매니페스트가 iOS 18 / macOS 15라 `Package.swift`와 `App/generate_xcodeproj.py`가 **iOS 18**로 올라갔습니다. 앱 자체는 iOS 17 API만 쓰므로 하한은 킷에서 온 것이고, 1.0은 아직 출시 전이라 기존 설치를 버리지는 않습니다. 이 상태에서 iOS 17 앱 빌드는 `compiling for iOS 17.0, but module 'BOKKICore' has a minimum deployment target of iOS 18.0`으로 죽습니다 — 실제로 그 오류를 보고 하한을 올렸습니다.

`-ui-test`의 `cutlist` 라벨에는 `sel=cut|gap|overlay|audio|subtitle|none`이 들어 있습니다. 선택 상태를 직접 단언할 수 있게 하려고 넣었고, `SelectionBeforeAddUITests`가 이 값으로 "추가 화면이 뜨기 전에 선택이 해제됐는지"를 검사합니다. 마지막 행은 그 검사가 실제로 회귀를 잡는지 확인한 기록입니다 — 픽스를 빼면 같은 테스트가 `sel=cut`으로 떨어집니다.

선택이 하나라도 있으면 하단 줄은 그 조각의 줄로 **바뀝니다**(`EditorView.clipTools`). 그래서 "선택된 상태에서 누를 수 있는 추가 항목"은 타임라인의 빈 구간 알약(`emptySegment-audio|overlay|subtitle`)과 영상 `+`(`addVideosTile`)뿐이고, Audio·Text·Overlay·Space 탭은 선택이 없을 때만 존재합니다. 알약 경로의 해제는 `EditorModel.insertEmptySegment`가 `showAlbumForEmpty`를 세우기 **전에** 하도록 옮겼습니다(빌드 74까지는 뷰의 `onChange`가 반응해서 했습니다).

마지막 두 행이 그 이유입니다. 해제를 통째로 빼면 테스트가 `sel=cut`으로 잡아내지만, 해제를 뷰의 `onChange`로 되돌린 빌드 74 모양은 **통과**합니다 — 모델 상태는 결국 같아지고 한 렌더 차이는 `cutlist` 라벨에 나타나지 않기 때문입니다. 즉 이 테스트는 "해제가 아예 없음"을 잡는 그물이고, "화면이 뜨기 전에 해제"라는 순서 자체는 코드 모양(`addFlow` 하나 + `insertEmptySegment` 첫 줄)이 보장합니다.

`emptySegment-*` 알약은 이번에 처음 접근성 요소가 됐습니다(라벨 + `.isButton` + 기본 액션). 그전에는 식별자만 붙은 도형이라 VoiceOver에도, XCUITest의 `app.buttons[...]`에도 잡히지 않았습니다.

## LGPL §6 자료, 빌드 87 (2026-11-17)

`78da908` 깨끗한 워크트리(맥 디스크)에서 `prepare_source_bundle.sh` · `prepare_relink_materials.sh --build-version 87`:
**64개 오브젝트**(`BokkiEncoderCore.o` 포함), `relinkedBinaryMatchesBuild=true` (UUID 정규화 `2b85faac…`).
`BOKKIEditor-1.0-87-Source.tar.xz` 11.7MB `a963d3c7389441d41142d5be3f58d918e5466676c20fb6400095522fe5ab5081` ·
`BOKKIEditor-1.0-87-RelinkMaterials.tar.xz` 5.2MB `650fb3e155b8e7df172837954853832624e6346939886858eee0fd03b56592b4`.
외장 exFAT 드라이브의 워크트리에서는 다시 링크한 바이너리가 16바이트 달라 스크립트가 거부했다. 사이트 오픈소스 페이지에 올림(2026-11-17).

## LGPL §6 자료, 빌드 95 (2026-12-02, 버전 1.0에 붙은 빌드)

`d4db4fe`(소스 `2127200` + 빌드 번호) 깨끗한 워크트리(맥 디스크, `generate_xcodeproj.py`로 프로젝트를 만든 뒤)에서 `prepare_source_bundle.sh` ·
`prepare_relink_materials.sh --build-version 95`: **72개 오브젝트**, `relinkedBinaryMatchesBuild=true` (UUID 정규화 `0532e499…`), 링크 명령에 `/Users/` 없음.
`BOKKIEditor-1.0-95-Source.tar.xz` 11.7MB `2e12e6a231bfc721b3fb511fd2d1fa1b6d4078bbee91f58325c6e6209ccd821a` ·
`BOKKIEditor-1.0-95-RelinkMaterials.tar.xz` 5.8MB `5f9b463e397a63523ec0756ee459a9d2fe8af671986763e79c5479cb4f8d8405`.
보관: `/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/mac-build/opensource/`(복사 뒤 해시 같음). 워크트리는 지움. 사이트 오픈소스 페이지에 올림(2026-12-02, 사이트 `7e8515d`).

## LGPL §6 자료, 빌드 97 (2026-12-03, 1.0.1 제출 준비)

`14affd6`(소스 `db27059` + 빌드 번호) 깨끗한 워크트리(맥 디스크)에서 두 스크립트 `--marketing-version 1.0.1 --build-version 97`:
**72개 오브젝트**, `relinkedBinaryMatchesBuild=true` (UUID 정규화 `27aeb990…`), 링크 명령에 `/Users/` 없음.
`BOKKIEditor-1.0.1-97-Source.tar.xz` 11.7MB `c17c261b7bf41b0293b66b7d9505010d479ee5e980da8cd9a133fd920a8c6fbb` ·
`BOKKIEditor-1.0.1-97-RelinkMaterials.tar.xz` 5.8MB `a4d14553131be431cab2a0b569f06005120f2c634526f28795e9636133a18ebc`.
보관: `/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/mac-build/opensource/`(복사 뒤 해시 같음). 사이트에는 아직 올리지 않음.

## LGPL §6 자료, 빌드 100 (2026-12-14, TestFlight iPhone+iPad)

`3df1311`(소스 `e46cd02` + 빌드 번호) 깨끗한 워크트리(맥 디스크, `generate_xcodeproj.py` 먼저)에서 두 스크립트
`--marketing-version 1.0.1 --build-version 100`: **78개 오브젝트**, `relinkedBinaryMatchesBuild=true` (UUID 정규화 `c3d6c020…`; 1차 재링크는 `ld` 병렬 스텁 순서 차이로 거부, `--skip-build` 재시도에서 일치),
`LINK_COMMAND.sh`·`BOKKI.LinkFileList`·메타데이터·README에 `/Users/` 없음.
`BOKKIEditor-1.0.1-100-Source.tar.xz` 11.7MB `941ba7c73fe9eed0c3aa54a90571b7352c81dadb9cdf36297a325be53015d8ce` ·
`BOKKIEditor-1.0.1-100-RelinkMaterials.tar.xz` 7.3MB `5b4a9cd8ef592939b972974147a859686f6d07a00889e8a01a0351b16803a70b`.
보관: `/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/mac-build/opensource/`(복사 뒤 해시 같음). 워크트리는 지움. 사이트에는 아직 올리지 않음.

## LGPL §6 자료, 빌드 99 (2026-12-04, 1.0.1 제출용)

`63fb386`(소스 `8d17eb2` + 빌드 번호) 깨끗한 워크트리(맥 디스크, `generate_xcodeproj.py` 먼저)에서 두 스크립트
`--marketing-version 1.0.1 --build-version 99`: **72개 오브젝트**, `relinkedBinaryMatchesBuild=true` (UUID 정규화 `5de70ea7…`),
`LINK_COMMAND.sh`·`BOKKI.LinkFileList`·메타데이터·README에 `/Users/` 없음(오브젝트 파일의 디버그 경로는 빌드 98과 같은 방식).
`BOKKIEditor-1.0.1-99-Source.tar.xz` 11.7MB `e7cc3ad42d5cf9ef568dae1b8b9e13214f43d82622618f482e2728c1f66f2544` ·
`BOKKIEditor-1.0.1-99-RelinkMaterials.tar.xz` 5.8MB `eb759450e53e89bbd529737a24e7a5fa31d3a5ddd336b49e8fb5fa296ac185ea`.
보관: `/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/mac-build/opensource/`(복사 뒤 해시 같음). 워크트리는 지움. 사이트 오픈소스 페이지에 올림(2026-12-04, 사이트 `805b226`, bokkiyaw.com에서 curl로 확인).

## LGPL §6 자료, 빌드 98 (2026-12-04, 1.0.1 제출 준비)

`6aa90d3`(소스 `2a4d523` + 빌드 번호) 깨끗한 워크트리(맥 디스크, `generate_xcodeproj.py`로 프로젝트를 만든 뒤; 없으면 재링크 스크립트가
"BOKKI.xcodeproj does not exist"로 멈춘다)에서 두 스크립트 `--marketing-version 1.0.1 --build-version 98`:
**72개 오브젝트**, `relinkedBinaryMatchesBuild=true` (UUID 정규화 `f4bd2938…`), 링크 명령·파일 목록·메타데이터에 `/Users/` 없음.
`BOKKIEditor-1.0.1-98-Source.tar.xz` 11.7MB `624515ba23e5f59b1ccf2ee57175fa93df679599cfd150648b35d88dd82069f0` ·
`BOKKIEditor-1.0.1-98-RelinkMaterials.tar.xz` 5.8MB `8966bf90e8bdfe02cb857ee364e28ce1aa338cdf404e736b8035bcf63dbc224b`.
보관: `/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/mac-build/opensource/`(복사 뒤 해시 같음). 워크트리는 지움. 사이트에는 아직 올리지 않음.

## LGPL §6 자료, 빌드 86·76 다시 만듦 (2026-12-02, 대표 결정: 사이트의 제공 약속을 지키기 위해)

예전 파일은 지워져 있었다. 각 빌드의 커밋에서 깨끗한 워크트리(맥 디스크)로 같은 두 스크립트를 돌림. 링크 명령(`LINK_COMMAND.sh`)에 `/Users/` 없음.
- 빌드 86(`abac33f`): **61개 오브젝트**, `relinkedBinaryMatchesBuild=true` (UUID 정규화 `26d49e57…`).
  `BOKKIEditor-1.0-86-Source.tar.xz` 11.7MB `737222fa80a034c739222b1f6a76ac5c8218ed07c886fe4b834c9394e53322df`(사이트에 적힌 값과 같음) ·
  `BOKKIEditor-1.0-86-RelinkMaterials.tar.xz` 5.0MB `9e56f406e5ac131ca7c0bc33e5b20ea23bb054bc74a8df655790010443659e07`(사이트 값 `4a2226dd…`와 다름).
- 빌드 76(`809d53f`): **48개 오브젝트**, `relinkedBinaryMatchesBuild=true` (UUID 정규화 `c15f9c0c…`).
  `BOKKIEditor-1.0-76-Source.tar.xz` 11.7MB `b5ecd789ea028b06820da83082bd6e015c1a119ba241d7dbf076ae8a216ec5a0`(사이트 값 `ce949613…`와 다름) ·
  `BOKKIEditor-1.0-76-RelinkMaterials.tar.xz` 4.3MB `9417dcdaad7569caacde065a8f7485f6ec2b63df898fb534c4e27f5008df2279`(사이트 값 `7d969389…`와 다름).
보관: `/Volumes/외장형HDD/dev-scratch/BOKKI-Editor/mac-build/opensource/`. 워크트리는 지움. 사이트 페이지의 해시 셋과 76 재링크 크기를 새 값으로 고쳐 배포함(2026-12-02, 사이트 `9157805`, bokkiyaw.com에서 curl로 확인).

## 알려진 제약

- 재인코딩 컷은 타임드 메타데이터·추가 오디오 트랙 미포함(앱이 안내 문구를 띄움).
- 속도 변경 컷의 소리는 3~25 ms 앞섬(피치 보존 스트레처 특성).
- 화질 게이트는 SSIM 평균 0.97 / 최악 프레임 0.94 (PSNR 42/38 dB는 폴백).
- 1/2400 s 무비 틱 한계로 총 길이·소리 정렬이 최대 1틱(0.42 ms) 어긋날 수 있음(검증은 1틱 허용).

## 실기기 명령

기기는 다른 세션과 공유한다. 쓰기 전에 `/tmp/device-queue.md`를 확인하고 자기 줄을 적는다.

```bash
X=/Volumes/외장형HDD/dev-scratch/BOKKI-Editor
xcodebuild build -project App/BOKKI.xcodeproj -scheme BOKKI -destination 'generic/platform=iOS' \
  -derivedDataPath $X/dd-device -allowProvisioningUpdates
xcrun devicectl device install app --device 00008030-001628201AD2802E $X/dd-device/Build/Products/Debug-iphoneos/BOKKI.app
xcrun devicectl device process launch --device 00008030-001628201AD2802E \
  --terminate-existing com.bokki.editor -- -lang ko -open 0 -layers=pip
xcrun devicectl device copy from --device 00008030-001628201AD2802E \
  --domain-type appDataContainer --domain-identifier com.bokki.editor \
  --source Documents/Logs/app.log --destination $X/device-log/app.log
xcrun devicectl device capture screenshot --device 00008030-001628201AD2802E --destination $X/device-log/shot.png
```

시뮬레이터 앨범에 영상이 필요하면 시작 화면의 "샘플 영상으로 연습하기"를 누르거나
`xcrun simctl addmedia <UDID> Tests/Fixtures/clips/A1.mov …`를 쓴다.
