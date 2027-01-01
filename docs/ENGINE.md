# BOKKICore 엔진 요약 (앱 UI가 붙을 API)

## 2026-12-30 · 편집 사본과 시간 기준

- 프록시 트랙은 재생 합성에서만 사용한다. 실제로 삽입한 컷 ID에 대해서만 배치 계산에 프록시의 크기와 방향을 대입한다. 타임라인 시간, 소리, 자막 인식, 출력 소스는 원본을 사용한다. 앱 세션이 프록시를 소유한다.
- 역재생과 마스크는 별도 SDR 동영상으로 만든다. bokki-render: 뒤의 UUID로 앱 지원 폴더의 사본만 연다. StillMovie.sequence는 원본 표시 시각 배열과 종료 시각을 분리한다. 역순의 새 시각은 원본 프레임의 끝에서 전체 길이를 거꾸로 센 값이다. 작성을 취소하거나 실패하면 임시 파일을 폐기하고, 프레임 수·길이 대조와 편집 대상 확인 후에만 프로젝트에 등록한다.
- CutLook.inputLUT는 창작 룩보다 먼저 적용하는 선택적 입력 테이블이다. 테이블이 없으면 새 렌더링을 중단한다. 다섯 기존 tone 값에 knot1부터 knot99까지의 제어점을 추가할 수 있다. 입력 LUT와 곡선은 렌더 캐시 키에 포함한다.
- SubtitleStyle.wordHighlight는 기존 문장의 공백·이모지를 유지하며 범위를 정한다. 매우 긴 문장은 최대 120묶음으로 제한한다. 미리보기와 출력이 같은 분할 함수를 쓴다. StudioAnalysis.lag의 부호는 기준 원본 시각에 더해 상대 카메라 시각을 구하는 방향이다.

## 2026-12-28 · 원본 구간과 편집 층

`SourceLayers.swift`의 `followSourceLayers(from:)`는 한 번의 편집 전후 컷 목록을 비교한다. 화면을 그릴 때마다 앵커를 계산하지 않는다. 빗금 구간도 포함하는 전체 타임라인을 저장하고 출력에서만 지운 시간을 접는다. 트림·분할로 영상 구간이 그대로 이어질 때는 원래 층을 유지한다. 순서를 바꾸면 겹치는 원본 시간으로 옮기고, 복제할 때는 별도 ID를 부여한다. 소리와 오버레이는 원본의 읽기 시작점도 옮긴다. 기존 삽입 옵션의 시간 이동과 이력 스냅샷에는 중복 적용하지 않는다.

`CaptionRequest`는 현재 표시한 텍스트 행만 JSON으로 묶는다. 사진·영상·음성·파일명·프로젝트 식별자를 포함하지 않는다. 전체 요청이 7,970바이트를 넘으면 분할이나 생략 없이 중단한다. 행수와 빈 행을 검증하고 미리보기 후 한 번의 편집으로 적용한다. AI 요청은 인증 세션·견적·명시적 승인에 의존한다. 승인 전 견적에는 본문의 해시를 사용한다.

- [Apple SpeechAnalyzer](https://developer.apple.com/videos/play/wwdc2025/277/) 사용 가능 여부와 언어를 확인한다. 필요한 경우 시스템 언어 자료를 받는다.
- [Moonshine 라이선스](https://github.com/moonshine-ai/moonshine/blob/main/LICENSE)에서 기존 비스트리밍 Korean Tiny·Base는 비상업용 목록에 있다. [35MB GGUF](https://huggingface.co/handy-computer/moonshine-tiny-ko-gguf)는 transcribe.cpp용 변환본이라 포함하지 않았다. 구형 기기는 스트리밍 한국어 가중치의 개별 출처·라이선스와 iOS 메모리·한국어 시간 정렬을 확인한 뒤 결정한다.

## 2026-12-28 · 고프레임 렌더와 삭제 구간 확인

- `PlaybackIndex.keptTime(forTimeline:)`은 첫 종료 시각이 요청 시각보다 큰 구간을 찾아 원본 위치를 출력 시각으로 바꾼다. 지운 구간에서는 다음 구간의 출력 시작 시각, 마지막 삭제 구간에서는 출력 끝을 반환한다. 간격이 있는 배치는 기존 `DeletedTimeIndex`를 사용한다. 시간 눈금과 재생 위치를 기존 순차 계산과 대조한다.
- `ScrubIndex`는 같은 거리의 경계가 여럿일 때 기존 후보 순서로 결정한다. 단일 기본 트랙에서 레이어·전환·간격이 없으면 인접한 두 컷의 공통 경계를 한 번만 넣는다. 그 외에는 기존 `snapPoints()`로 만든다.

- `ConformTarget.renderClock`은 기준 영상에서 물려받은 100~240fps에도 원본 시간 단위와 프레임 간격의 최소공배수를 사용한다. 기존 상한은 초당 100만 눈금이다. 600눈금으로 240fps의 1프레임을 표현하면 2.5눈금이 되므로 렌더 파일과 합성 트랙의 실제 시간 단위까지 맞춘다. 사용자가 출력률을 지정하면 그 값을 우선한다.
- `CutVerifier.scanVideo`가 표시 시각 매핑과 숨은 디코딩용 샘플 구분을 담당한다. 원본 복사 구간은 `VideoRead`로 해시까지 비교하고 렌더 구간은 `VideoTiming`으로 시각과 숨김 개수를 전달한다. 로컬 렌더 파일은 `AVAssetReaderSampleReferenceOutput`으로 샘플 참조만 읽는다. 지원하지 않거나 읽기 오류, 묶음 샘플, 빈 결과가 나오면 일반 리더로 다시 확인한다. 취소는 그대로 전달한다. 디코딩한 화면과 오디오 검사는 별도로 유지한다.
- `restoreScenes`는 요청한 컷 ID가 각각 하나씩 있고 모두 삭제 상태이며 원본 참조가 프로젝트에 있는지 확인한 뒤 일괄 변경한다. `restoreScene`은 속도 곡선·속도 그룹·타임랩스가 있는 컷의 통째 복원만 허용한다. 고정 배속 컷을 부분 복원하면 구도와 속도는 유지하고 새 내부 경계에 원래 가장자리의 페이드나 전환을 붙이지 않는다.

## 2026-12-27 · 복원 경계와 파일 쓰기, 메모리 관리

- `RestorePreview.edgeSelection`은 프레임 경계를 이진 탐색한다. 앞 1초는 끝을 내림하고 뒤 1초는 시작을 올림한다. 완전히 들어오는 프레임이 없으면 해당 버튼을 비활성화한다. 일부만 복원하면 양쪽에 남은 구간은 삭제 상태를 유지한다.
- `DeletedTimeIndex`는 겹치는 삭제 구간을 합쳐 누적 삭제 시간을 저장한다. 빈 구간이 있는 편집에서 경계가 겹치면 오른쪽으로 이동한다. `FinalierImport.project`는 자막마다 같은 타임라인 인덱스를 사용하고 마지막에 배열을 한 번 할당한다.
- `CutExporter.runExport`, `StillMovie.write`, `VerifyVideoMaker.make`는 기존 출력을 덮어쓰지 않는다. 대상 옆의 임시 파일을 성공 후에만 이동한다. Photos 합성 영상은 캐시 키가 같은 동시 요청끼리 작업을 공유하며 새 파일의 재생 가능 여부를 확인한 뒤 교체한다. 한 요청을 취소해도 공유 작업이 끝날 때까지 기다릴 수 있다.
- 사진 영상과 검증 영상 쓰기에 `PumpLanes`를 사용해 실패나 취소 때도 완료 대기를 끝낸다. 240fps 검증 영상은 초당 240틱으로 쓴다. 패킷 해시는 연속 메모리를 직접 읽고 불연속 구간은 최대 1MiB씩 복사한다.
- `CaptionAudio.withUploadBody`는 오디오를 한 번에 최대 256KiB씩 읽고 매번 autoreleasepool에서 임시 객체를 해제한다. multipart 임시 파일에 기존 오디오 한도 64MiB와 헤더만큼의 디스크 공간이 필요하다. 성공·오류·취소 시 정리하며 프로세스가 강제 종료되면 파일이 남을 수 있다.
- 앨범의 `ShapeCache`는 방향 조회를 최대 4개로 제한하고 `PlaceNames`는 지오코딩을 1개씩 처리한다. 선택창이 닫히면 대기 작업을 취소한다. 파형 처리는 샘플 버퍼를 재사용한다. 앱 전체의 최대 메모리 사용량은 실기기에서 별도로 측정한다.

재인코딩 없이 iPhone 원본을 자르고 이어붙이는 엔진입니다. 모든 결과는 `CutVerifier`로 계획 대비 증명할 수 있습니다.

## 2026-12-27 · 내장 연습 영상

`SampleVideos.grid`는 등록한 샘플 ID와 앱 번들 URL이 일치할 때만 `FrameGrid.loadPracticeMovie`를 호출한다. 파일 전체 SHA-256에 해당하는 121프레임의 표시 간격·키 프레임·안전한 종료 위치·음성 길이를 사용한다. 일치하지 않으면 일반 스캔으로 돌아간다. 연습 영상이 교체되면 실제 `FrameGrid.load` 결과에서 이 값을 다시 추출하고 여섯 파일의 동일성을 검사한다. 사진 보관함이나 외부 파일, 저장 후 검사에는 이 단축 경로를 적용하지 않는다.

## 2026-12-26 · 재생 위치와 복원

`EditProject.TimelineIndex`는 변경 전 프로젝트와 컷 시작 시각을 함께 보관한다. 정렬된 컷은 이진 탐색으로 같은 시각의 마지막 컷을 고른다. 짧은 삭제 구간보다 전환이 길어 시작 순서가 뒤집힌 경우에는 역순 검색을 사용한다. 명시적 빈 구간은 기존 배치 규칙을 따른다. `EditorModel`은 재생 중에는 `PlaybackIndex`로 출력 시각을 원래 타임라인에 매핑한다. 프로젝트를 바꿀 때 위치·재생 인덱스와 전체 길이 캐시를 함께 비운다. `placements()`에서 전환은 같은 트랙의 바로 앞 유효 컷이 현재 컷으로 연결될 때만 뺀다.

`FrameGrid.restorationBoundaries(in:)`는 정렬된 원본 시각에서 양끝을 이진 탐색하고 중복 표시 시각을 하나로 묶는다. 선택 끝은 미포함이며 끝을 조정할 때 화면에는 직전 프레임을 표시한다. `restoreScenes`는 비어 있거나 이미 복원됐거나 사라진 ID가 섞인 선택을 변경 전에 거절한다. 성공하면 기존 컷의 삭제 표시만 지우고 첫 복원 위치를 돌려준다. 프로젝트 포맷과 이력 보관 한도에는 변경이 없다.

## 2026-12-18 · 저장 취소

CutVerifier.readChecked는 호출 작업의 취소를 분리된 읽기 작업으로 전달한다. 압축 프레임·숨은 프레임·패킷과 이음매 비교 루프, PCM 묶음 경계, 최종 보고서 반환 전에 취소를 확인한다. 이미 진행 중인 AVFoundation 동기 읽기가 끝나는 시간까지는 지연될 수 있다. 기존 비교 임계값과 오류 판정은 유지한다.

## 2026-12-18 · 빌드 102 이후 다중 컷 검사

저장 후 검증에서는 정렬 탐색에서 끝까지 비교한 최종 후보의 최대 PCM 오차를 재사용한다. 후보에서 제외한 양쪽 경계는 별도로 전부 비교하고, 2초 이후와 양쪽 길이 차이도 확인한다. 바이트가 같은 float 배열은 오차 0으로 처리하며 차이가 있으면 기존 오차 규칙을 적용한다. 1080p보다 크고 4096×2160 이하인 단일 오디오 트랙의 짧은 복사 편집은 2구간 이상이면 영상과 PCM을 겹쳐 읽는다. iOS의 4K 영상 디코더는 한 구간씩 사용한다.

같은 원본의 순수 복사 구간 3개 이상은 영상 트랙과 구간 전체를 덮는 오디오 트랙을 각각 일괄 삽입한다. 일괄 삽입 오류 시 해당 트랙은 구간별 삽입으로 돌아간다. 시간 매핑은 정렬된 비중첩 목록에서만 이진 탐색한다. 겹치거나 역순이면 먼저 일치하는 항목을 사용한다. 각 구간이 30초 이하인 단일 파일 복사에서는 검증을 제한적으로 병렬 실행하고 결과는 편집 순서대로 모은다. iOS는 1080p 이하 최대 2개, 그 이상은 순차 검사한다.

동일한 FormatSignature의 후보는 처음 한 번만 점수를 계산한다. 합산은 원본 순서를 유지하며 중복 영상의 길이도 모두 포함한다. FPS 허용 오차와 미지정 색 범위 때문에 단순 호환성으로 그룹화하지 않는다. 내보내기에서 메타데이터 트랙 수는 이미 읽은 형식에서 비교한다. 검증은 별도로 형식을 읽고 그 결과를 기준 영상 선택과 변환 대상 판정에 함께 쓴다.

PCM 위치 탐색은 최대 오차가 현재 최선보다 작아질 수 없으면 해당 후보를 중단한다. 동점 순서와 경계 예외를 유지하고 선택한 오프셋에서 전체 PCM 검사를 실행한다. 양쪽 이음매 검사가 필요한 B프레임 복사 구간 중 16프레임 이하(720p 이하에서는 32프레임 이하)는 한 번에 디코딩해 중간 프레임까지 비교한다.

## 2026-12-18 · 이음매와 구간 재인코딩

무인코딩 이음매의 8비트 PSNR은 두 화면의 밝기 행을 직접 비교한다. 같은 행의 오차는 0으로 처리하고 나머지는 기존 간격으로 계산한다. 합성 화면의 SSIM·PSNR 검사는 유지한다. 연속된 압축 샘플은 블록의 수명 안에서 직접 SHA-256을 계산하고 분리된 블록은 기존 복사 방식을 사용한다. 오버레이의 장면 경계 시각은 구간 배열이 바뀔 때 갱신한다. 재인코딩 조각의 길이가 원본 시간 단위로 정확히 표현되면 MOV와 영상 트랙에 그 단위를 사용한다.

## 2026-12-16 · 여러 컷의 무인코딩 판정과 저장 예상치

`FrameGrid`는 표시 순서로 정렬한 인덱스로 프레임 시각 목록을 만들고 가변 프레임 여부를 한 번 계산한다. 컷마다 같은 간격을 다시 정렬하던 비용을 줄였다. 정렬된 시각 목록에서 컷 경계와 안전한 키 프레임을 이진 탐색한다. 구간의 시작은 포함하고 끝은 제외한다. 같은 시각의 여러 프레임을 유지하고, 시간 단위가 달라도 `CMTimeCompare`로 비교한다. 구간이 배열 중간에서 시작할 수 있으므로 렌더링과 검증에서 슬라이스의 시작 인덱스를 반영한다.

편집기의 `previewGrids`는 소스 ID와 URL, 채움, 화면 조정 설정까지 일치하는 프레임 목록을 제공한다. 타임라인과 저장 예상치에서 재사용하며 중간 렌더링으로 생성한 새 파일은 따로 읽는다. 실제 저장 시 FileSourceProvider가 편집기의 목록을 전달한다. 로컬 APFS 일반 파일만 최초 읽기 전후와 저장 단계별로 URL, 장치, inode, 크기, 수정·상태 변경 시각을 비교한다. 값이 다르거나 파일 상태를 확인할 수 없으면 다시 읽는다. 출력 패킷, 이음매 디코딩, 오디오 검사는 유지한다. 성능 측정 방법은 `TESTING.md` 참고.

## 2026-12-15 · 전체 MOV의 B프레임과 외장 저장 공간

`CutExporter.export`는 로컬 QuickTime MOV 한 개의 전체 범위에서 화면과 소리를 변경하지 않는 경우 `Remuxer`를 통해 Encoder 공용 `LosslessCopy`로 전달한다. 확장자만 확인하지 않고 실제 QuickTime 브랜드를 확인한다. 시작 시각 0과 영상 트랙 끝, 전체 파일의 길이가 정확하게 맞아야 한다. B프레임 때문에 맨 마지막에 디코딩하는 샘플과 마지막으로 보여 주는 샘플이 다를 때도 원래 시간표를 그대로 유지한다. 잘라낸 구간이 있거나 파일이 다른 형식이면 기존 편집 경로를 사용한다. 복사 전용의 색상·회전·소리 검사와 MOV 처리 표시 검사는 두 경로에 모두 적용한다.

외장 드라이브에서 중요 용도의 사용 가능 공간이 0이거나 없을 때는 같은 저장 위치의 일반 여유 공간을 확인한다. 양수로 반환된 중요 용도 한도와 기존 저장 공간 여유 기준은 유지한다.

## 2026-12-15 · Creator v1의 촬영 순서와 편집 보호

`CreatorProject.read`는 최대 16MiB, 50,000개 항목, 100자 이름의 JSON을 검사한다. ID가 같은 동일 항목은 한 번만 남긴다. 서로 다른 내용의 중복 ID와 파일명 불일치, 알 수 없는 버전을 거부한다. 시각은 Unix 초다. 사진과 영상은 따로 구분한다. 같은 밀리초에 원본과 처리본 하나씩만 있을 때 처리본을 우선하고 없으면 원본을 쓴다. 여러 후보가 있으면 모두 남긴다. 이 구분을 룩 적용 여부 판정에 쓰지 않는다.

`CreatorProject.assemble`은 영상 길이를 사진 앱에서 확인하고 촬영 시각순으로 연결한다. 사진을 각 촬영 구간까지의 거리로 배정한다. 같은 거리면 먼저 찍은 영상을 택한다. 끝에 걸치면 1초가 확보되도록 시작을 앞당긴다. 짧은 영상과 연속 사진은 해당 구간 길이를 나눠 한 레인에 겹치지 않게 배치한다. 영상 길이와 소리에는 영향을 주지 않는다.

`CreatorInbox`는 JSON을 읽기 전용으로 열고 사진 앱의 참조만 편집에 저장한다. 프로젝트 생성 시 영상을 복사하지 않는다. 촬영 사진의 미리보기 영상은 열 때 앱 임시 폴더에 생성한다. 원본 누락 시 기존 편집을 부분 교체하지 않는다. 자동 갱신은 같은 UUID의 생성 당시 편집과 SHA-256이 같고 새 버전이 있거나 사진 포함 설정이 달라진 경우에만 허용한다. 재생 위치는 비교에서 제외한다. 열려 있는 편집과 삭제한 항목은 보호한다. 외부 링크의 대상이 없더라도 다음 자동 갱신에서는 전체 폴더를 읽는다. 진단 로그를 보낼 때 Creator 편집 JSON은 제외한다.

## 2026-12-15 · 다섯 앱의 촬영 정보와 룩 처리

`VideoEncoding.captureFields`와 `VideoEncoding.renderedCameraMetadata`가 있는 공용 패키지가 필요하다. 단일 원본의 컷 복사는 촬영 정보를 그대로 둔다. 영상 일부만 재인코딩해도 원본 전용 표시를 제거한다. 서로 경쟁하는 두 촬영 레코드에서 임의로 한쪽을 선택하지 않는다. Editor에서 새 룩을 입히면 미적용 렌즈 보정 지시를 빼고, 합성 시에는 한 원본의 처리 표시와 촬영 위치를 결과 전체에 붙이지 않는다. 소리만 합친 MOV는 영상 내보내기 단계가 정한 정보를 다시 검증한다.

`CameraLookCatalog`는 CAM ID와 도시명, 과거 ID의 변환표, Editor의 실제 테이블 목록을 나눈다. 카메라가 보낸 JSON은 읽을 때만 현재 ID로 해석한다. 원본을 복사할 때 식별자를 새 이름으로 덮어쓰지 않는다. 표준 CAM JPEG·HEIC에서 명시적인 전체 화면 v1 룩을 읽으면 세 필드만 `ClipRef.photoLook`에 남긴다. 기존 프로젝트에 이 선택 필드가 없어도 열린다. 사진을 영상으로 만든 파일에 원본 사진의 EXIF를 옮기지 않는다. Natural 결과, DNG, Live Photo, 사진 앱 편집 정보가 있는 항목과 구역별 룩은 복원 대상에서 제외한다.

`LookBaker`는 강도를 반올림하지 않고 Double의 비트 값으로 정확한 구간과 상위 구간 캐시를 찾는다. 이전 반올림 방식의 캐시는 재사용하지 않는다.

`PumpLanes.run`은 부분 인코딩, 프레임 격자 변환, 오디오·영상 합성과 빈 구간 생성에서 콜백 등록 전에 모든 입력의 대기를 예약한다. 취소나 쓰기 실패 시 다시 호출되지 않는 입력도 대기에서 제외하고 쓰기 중인 입력이 나올 때까지 기다린다. 취소 후 파일 정리는 호출자의 `stopIfCancelled`가 맡는다.

## 2026-12-15 · 혼합 MOV의 중간 탐색

- 앞부분은 렌더링하고 마지막 H.264 원본 전체는 B프레임을 포함해 복사하면, AVFoundation이 디코드 지연만큼 벌어진 두 영상 편집 항목을 쓸 수 있다. FFmpeg의 편집 목록 처리에서 두 번째 키프레임이 중복되고 새 디코더 설정이 폐기되는 사례가 있었다.
- `CutExporter.export`는 출력 검증 전에 새 MOV의 끝에 있는 8MiB 이하 `moov`만 검사한다. `MixedMovieTiming`은 단일 영상 트랙, 같은 시간 단위, 고정 간격, 경계의 동기 프레임, 두 편집 항목의 재생 속도와 길이, 원본 프레임 수를 대조한다. 뒤쪽 각 샘플의 표시 시각이 정확히 한 번씩 연속된 격자에 놓여야 한다. 지원하지 않는 구조와 실제 트림, 무인코딩 전용은 건너뛴다.
- 앞 구간의 `ctts`에 뒤 구간의 지연을 더하고 `cslg`를 맞춘다. 전체에서 같은 지연을 한 번 빼도록 `elst`를 하나로 합치고 남은 12바이트는 `free`로 채운다. 영화 시각과 모든 청크의 위치가 유지된다. 오디오 시간표, 색 태그, 샘플 설명, 압축 데이터는 바꾸지 않는다. 쓰기가 실패하면 기존 내보내기 오류 처리로 출력을 폐기한다. 색 행렬이 바뀔 때 외부 영상 필터가 초기화되는 동작은 별개다.

## 2026-12-15 · 가로·세로 원본의 맞춤과 채우기

- `EditProject.frameGuides`는 남긴 바탕 장면에서 원본마다 첫 번째로 남긴 컷을 찾는다. 지운 구간, 별도 오버레이, 같은 원본의 두 번째 컷은 중복 집계하지 않는다. 사용자가 선택한 맞춤·채우기는 기존 `clipFills`에 보관한다. 복원된 컷도 같은 원본의 선택을 따른다.
- 회전을 반영한 원본에 `JoinLayout.adjusted`를 적용한 뒤 가로와 세로의 확대 배율을 비교한다. 작은 배율을 큰 배율로 나눈 값이 채우기 때 남는 비율이다. 나머지를 정수 백분율로 반올림해 양쪽 가장자리 합계로 안내한다. 이는 비율 변경으로 인한 추가 잘림으로, 기존 자유 회전이나 두 손가락 확대가 차지한 부분은 포함하지 않는다.
- 썸네일은 이미 카메라 방향이 반영되어 있다. `FrameGuide.placement`는 이 그림에 편집한 회전과 크롭을 적용한다. 반면 `EditorPlayer`에서 단순한 컷은 저장된 픽셀 좌표에 원본 회전을 한 번 적용한다. 두 경우 모두 `JoinLayout.transform`으로 내보내기와 같은 위치에 배치한다. 별도 비율을 정하지 않으면 `OutputSpec.make`는 계속 nil을 허용하므로 안내만 봐도 전체 영상을 다시 인코딩하지 않는다.
- `Reencoder.needsTenBit`는 공용 인코더의 `EncoderProfile`로 비트 심도와 전달 함수를 확인한다. 앱의 공유용 H.264 선택과 실제 인코딩의 판단 기준이 같다. 원본 우선 MOV는 서로 다른 샘플 설명과 편집 목록을 가질 수 있다. FFmpeg에서 필터가 재초기화되거나 중간 탐색이 실패한 시험 결과는 `docs/TESTING.md` 참고.

## 2026-12-15 · 중간에 장면을 넣을 때의 동기와 자막 색

- `insertClip`은 원본의 가장 가까운 프레임으로 삽입 경계를 정한다. 빈 구간 안에 넣으면 양쪽에 남은 시간을 나눠 둔다. 컷 안에 넣을 때는 기존 페이드와 전환이 바깥쪽 끝에만 남는다.
- `makeRoomForScene`은 지운 구간을 포함한 타임라인에서 삽입 전후 길이 차이만큼 자막·오버레이·소리를 옮긴다. 경계 직전에 끝난 항목을 유지하고 그 시각에 시작하는 항목은 통째로 옮긴다. 경계를 가로지르는 항목은 둘로 나누고 뒤쪽의 미디어 시작 지점과 ID를 바꾼다. 자막의 양쪽에는 같은 문구를 남긴다. 원본에 연결된 예전 자막은 원본 기준을 유지한다.
- 맨 뒤에 추가하거나 `moveLayers`를 끈 경우 이 처리를 생략한다. 시간 고정 시 `keepCaptionTimes`는 FINALiER에서 가져온 자막 중 삽입으로 위치가 바뀌는 자막만 직전 표시 시각으로 고정한다. 지운 장면에 숨은 자막은 복원할 수 있도록 연결을 유지한다. 효과음뿐 아니라 녹음·배경음악에도 같은 규칙이 적용된다. 이 동작은 삽입할 때의 편집이고 프로젝트 형식에 새 필드는 없다.
- `SubtitleBurn.image`에서 글자색을 Core Text 프레임 생성기 초기화 전에 지정한다. 초기화 이후에 속성을 바꾸면 이미 만들어진 문장에는 반영되지 않는다. `StillMovie.write`는 바탕을 채우는 사진 장면에서는 알파를 제거할 수 있다. 스티커와 자막의 기본값은 투명도 유지다.

## 2026-12-15 · 스티커와 소리, 부분 복원과 프로젝트 전달

- `EditProject.addSticker`는 남긴 컷 위에서만 동작한다. 길이는 3초와 그림 길이, 현재 컷 끝, 다음 컷 시작 중 가장 이른 경계로 제한한다. 효과음은 해당 범위 안에서 원래 길이만큼 재생한다. 복사본에서 오버레이와 선택한 소리를 모두 추가해야 편집에 반영한다. 프로젝트 형식은 유지한다.
- `layersForRestoration`은 임시 복사본에 `restoreScene`을 적용한다. 선택한 구간과 실제로 겹치는 불투명도·음량이 0보다 큰 레이어와 내용이 있는 자막을 센다. 경계에 닿기만 하면 제외한다. 직접 넣은 자막은 시간 구간을 따르고 예전 원본 기준 자막은 연결된 프레임을 따라간다.
- `FinalierExport.sourcesForPackage`는 지운 컷까지 포함해 기본 영상 줄에서 쓰는 원본만 선택한다. 그림 파일이 기본 줄의 사진·지도이면 포함하고 스티커로만 쓰이면 제외한다. `editNotes`는 파일 복사 전과 완료 후 같은 기준으로 빠지는 항목을 알려 준다. 추가 소리는 패키지에 없지만 원본 파일 자체의 소리는 음소거해도 포함된다.

## 2026-12-15 · 촬영본의 색 정보와 혼합 출력

- `BokkiCapture.read`가 편집 후보로 인정하는 값은 CAM의 버전 1, 전체 화면, 미적용 룩이다. `outputRole`은 없거나 `original`이어야 한다. 중복 키, 상충하는 역할, QR 표식이 있는 미적용 레시피는 제외한다. 렌즈 행렬의 `appliedToPixels`와 QR 처리값은 별개다.
- `DissolvePlan.prepare`가 만든 중간 영상에는 `EditPlan`의 임시 정보로 원본 출처를 연결한다. 편집 구성이 다르거나 여러 원본을 합친 경우 한 촬영본의 표식을 결과 전체에 쓰지 않는다. 이 정보는 프로젝트에 직렬화하지 않는다.
- 단일 원본을 그대로 복사하는 MOV에서는 촬영값을 보존한다. 화면을 다시 만들면 편집용 원본 상태를 지운다. 룩을 입히면 아직 적용하지 않은 렌즈 행렬도 제외한다. 이미 적용한 렌즈 보정과 처리된 QR 표식은 유지한다. `CutExporter`와 `AudioMix`에서 MOV를 다시 열고 촬영 필드와 행렬의 값까지 대조한다. MP4와 사진 앱이 다시 쓴 파일은 이 보장 범위 밖이다.
- `Renderer.ConformedFrames`는 형식을 바꾸는 컷에서만 사용한다. AVFoundation이 생략한 반복 화면을 다음 표시 시각 전까지 유지하며 기준 영상이나 사용자가 정한 간격으로 쓴다. 마지막 프레임은 컷 길이에 맞춘다. `checkConformedVideo`는 프레임 수의 상·하한과 표시 시각을 검사한다. 무인코딩 경로는 원본 프레임을 그대로 둔다.
- 재현용 파일은 `tools/make-camera-fixtures.sh`로 만든다. 90도 회전, 48kHz AAC, 2.002초짜리 Rec.709 H.264와 HLG BT.2020 HEVC Main10이다. 실제 촬영 색감은 기기에서 별도로 확인한다.

## 2026-12-15 · 전송 전 소리 확인과 자막 경계

- 앱은 지운 컷을 건너뛰는 재생 구성에서 기본 영상만 쓰거나, 사용자 선택에 따라 소리와 오버레이를 함께 쓴다. `CaptionAudio.write`는 구성의 음량과 페이드를 적용하고 메타데이터 목록을 비운 M4A를 만든다. 길이 차이가 60ms 이상이거나 디코딩된 모든 샘플의 절댓값이 0.0001 이하이면 전송하지 않는다. 음성 여부를 판단하는 검사는 아니다.
- `speechSRT`는 단어 시각을 편집본 길이로 제한하고 삭제 구간 양쪽의 단어를 나눈다. SRT를 들일 때 밀리초로 반올림한 같은 경계에서 앞 자막은 삭제 시작에 끝나고 다음 자막은 삭제 끝에서 시작한다. 구간을 되살려도 원래 비었던 곳에 자막이 생기지 않는다.
- 이어붙인 컷은 전환에서 이미 쓴 길이를 다음 유지 컷에서 한 번 뺀다. `keptPieces`의 영상 뒤 연장 구간은 삭제된 마지막 컷까지 포함한 전체 타임라인의 끝부터 시작한다. 추가한 음성이 마지막 삭제분을 되살리지 않도록 한다.

## 2026-12-15 · 사진을 섞은 편집과 무인코딩 검사

- `CutExporter.copyObstacle`은 원본 형식, 프레임 경계, 사진·지도, 음량, 속도, 합성, 잘린 구간의 숨은 프레임 여부를 검사한다. 시트에서는 보관한 프레임 표를 재사용한다. 파일을 쓰기 전에는 원본에서 다시 읽고 같은 판정 함수를 사용한다. 통과한 출력도 검증을 거친다. 자막을 영상에 입힐지는 앱이 `EditProject.keptSubtitleCues`로 확인한다.
- `StillMovie.write`는 사진·지도 장면과 겹친 이미지의 공통 경로다. 장면은 30fps, 기본 오버레이는 1fps다. `referencePicture`가 고른 원본의 크기와 식별자로 저장 설정을 안내한다. `FinalierExport`는 첫 영상의 프레임레이트를 쓰고 사진·지도만 있는 경우에만 첫 장면을 기준으로 삼는다. 지운 컷까지 모든 원본이 있어야 패키지를 쓴다.
- 사진·지도 장면에 소리가 없고 기준 영상에는 오디오가 있으면 `TimelapseBaker.addSilence`로 기준 오디오와 같은 형식의 무음 패킷을 만든다. 빈 편집 구간을 무시하는 재생기에서 다른 영상의 소리가 섞일 수 있기 때문이다. 음악이나 내레이션을 섞기 전 `CutVerifier.hasSilentSamples`가 미디어 구간을 확인하고 140ms보다 긴 장면은 양 끝 60ms를 제외한 PCM도 검사한다.
- `CutHistory`는 같은 원본과 레이어에 대한 컷 목록만 양방향 최대 10단계씩 보관한다. 방향별 총 3,000컷과 파일 전체 2MiB 상한이 있다. 프로젝트 JSON의 SHA-256, 프로젝트와 클립 ID, 현재 컷, 이전 컷의 유효성을 검사한다. 이력이 없거나 읽지 못해도 편집본을 그대로 연다.

## 구성
| 파일 | 역할 |
|---|---|
| `EditPlan.swift` | `RationalTime`(JSON 가능한 유리수 시간), `CutSegment`(원본 URL + 시작/끝), `EditPlan`(남길 구간 목록, 출력 순서) |
| `FrameGrid.swift` | 영상의 모든 보이는 프레임 시각. `ceil/floor/nearest`로 컷을 프레임 경계에 맞춤 |
| `Compatibility.swift` | 이어붙이기 가능 여부 검사 (코덱·해상도·fps·색공간/HDR·Dolby Vision·회전·오디오 구성). 불가 사유를 한국어 문장으로 반환 |
| `CutExporter.swift` | `EditPlan` → 새 MOV/MP4 (무손실). 진행률·취소 지원. `EditPlan.snappedToFrames()` 제공 |
| `CutVerifier.swift` | 출력이 계획과 일치하는지 증명 (영상 바이트·표시 시각, 오디오 PCM) |
| `Remuxer.swift`, `Verifier.swift` | 컷 없이 컨테이너만 바꾸는 스트림 복사와 그 검증 |

## API 계약 (v0.2.0)
- **소스 참조**: `CutSegment.source`는 `SourceRef(id:url:)`입니다. 파일이면 `url`을 채우고, 파일이 없는 소스(슬로모션 합성, iCloud)는 `SourceAssetProvider`가 `AVAsset`을 제공합니다(기본은 `FileSourceProvider`). 옛 계획 JSON의 URL 문자열 `source`도 읽습니다.
- **호환성**: `Compatibility.issues(for:provider:)`가 `[SourceIssues]`(타입이 있는 `CompatibilityIssue`)를 돌려주고, `check(_:)`는 메시지 문자열 편의 함수입니다. `FormatSignature`의 필드는 공개(읽기 전용)이며 타임스케일, 프레임레이트(0.2%), 코덱 설정(hvcC/avcC) 바이트까지 비교합니다.
- **검증 리포트**: `VerifyReport.findings`는 `.ok/.note/.failure` 구분이 있고, `failures`·`notes`·`details` 편의 속성이 있습니다. 앱은 문자열을 파싱하지 말고 `failures`를 쓰세요.
- **검증기**: PCM은 청크 단위로 비교해 메모리가 일정하고, PCM으로 디코딩할 수 없는 오디오(apac 등)는 패킷 바이트로 비교합니다. 복사하지 못한 트랙과 샘플 설명 2개 이상은 노트로 보고합니다.
- **내보내기**: 저장 공간 사전 검사(`checkFreeSpace`), 복사하지 않은 트랙 안내를 포함합니다.
- **언어**: `AppLanguage.current`(기본값은 기기 언어, CLI는 `BOKKI_LANG`). 엔진은 설정을 저장하지 않으므로 앱이 선택을 저장하고 `AppLanguage.current`에 대입하세요. 메시지는 `tr("English", "한국어")` 쌍입니다.
- **프로젝트 JSON**: `EditProject.decode`는 `version`을 검사해 더 새로운 형식은 `EditError.newerVersion`으로 거부하고, 옛 형식은 `migrate`를 거칩니다. 형식을 바꿀 때는 `Tests/BOKKICoreTests/Fixtures`에 새 골든 파일을 **추가**하고 기존 파일은 유지하세요. `ClipRef`는 지문 필드(`modificationDate`, `fileSize`)로 기기 복원 후 다시 연결할 수 있습니다.

## 프라이버시 컷 (v0.3.0, 기본 켜짐)
무손실 컷은 컷 시작점 앞의 키프레임부터 샘플을 보관하고 재생만 숨깁니다. 즉 사용자가 지운 앞부분(최대 약 1초)이 파일에 남아, 편집 리스트를 무시하는 도구에서는 보일 수 있습니다. `ExportOptions(privacyCut: true)`는 이를 막습니다.
- `ExportPlanner`가 컷 시작이 키프레임이 아니면 구간을 **재인코딩 머리**(시작~다음 키프레임 직전, 최대 약 1 GOP)와 **복사 꼬리**로 나눕니다. 키프레임 시작이면 순수 복사입니다.
- 머리는 `Reencoder`가 원본과 같은 코덱·해상도·색·비트심도로 높은 품질(원본 비트레이트 ×2, 필요하면 ×3으로 1회 재시도)로 인코딩합니다. VideoToolbox가 Dolby Vision RPU를 보존합니다(macOS 27 확인, 실기기 확인 필요).
- `QualityVerifier`가 머리를 PSNR로 확인합니다(평균 ≥ 45 dB, 최저 ≥ 40 dB). 못 미치면 내보내지 않습니다.
- 결과 파일의 영상 트랙은 샘플 설명이 2개가 됩니다(카메라 인코더 + 재인코딩). ffmpeg·AVFoundation에서 정상 재생을 확인했고, **사진 앱/실기기 재생은 M4에서 확인**합니다.
- **프레임이 순서대로 저장되지 않은 원본(B프레임)은 접합하지 않습니다**: 합성한 x264 B프레임 영상에서 ffmpeg가 접합부를 디코딩하지 못했습니다. 이런 원본은 무손실로 내보내고 `프라이버시 컷을 적용하지 못했다`는 노트를 냅니다. 실제 iPhone 영상(HEVC/H.264)은 B프레임이 없어 해당되지 않습니다.
- 오디오는 항상 그대로 복사됩니다. 컷 앞쪽 AAC 패킷 하나(약 21 ms)가 숨은 채 남을 수 있습니다.
- 사용자에게 알릴 문구: "무손실 우선: 컷 시작의 약 1초만 재인코딩해 지운 장면이 파일에 남지 않게 하고, 나머지는 원본 그대로 복사합니다."

## 편집 모델과 타임라인 로직 (v0.3.0)
- `EditProject.trim(cutID:edge:to:snap:)`: 컷 경계 조절. 같은 클립의 이어진 조각이면 공유 경계가 함께 움직여 클립을 빈틈없이 덮습니다.
- `EditProject.moveCut(cutID:toIndex:)`, `insertClip(_:atTimeline:snap:)`(경계에 넣거나 재생헤드 아래 컷을 분할해 끼움).
- `TimelineGeometry`(좌표↔시간), `EditProject.hitTest`(컷/경계 핸들 판정), `reorderDestination`, `TimelineInteraction`(스크럽·트림·길게 눌러 순서 이동·탭 상태 머신)은 UI와 분리된 순수 로직이라 엔진 테스트로 검증합니다. `swift test`는 이 저장소에서 매니페스트 단계에 막히므로 `xcodebuild test -scheme BOKKICore -destination 'platform=macOS'`를 씁니다(`docs/TESTING.md`).

## 호출 흐름 (UI 기준)
1. 타임라인 위치 → `FrameGrid.load(url)` → `grid.nearest(t)`로 분할 위치를 프레임 경계로 스냅 (한 번 로드해서 캐시)
2. 삭제되지 않은 컷들을 `EditPlan(segments:)`로 변환 (삭제된 구간은 목록에서 제외, 앱 쪽 프로젝트 JSON에는 남겨 둠)
3. 이어붙이기 전 `Compatibility.check(sources)` → 비어 있지 않으면 사유를 보여 주고 차단
4. `CutExporter.export(plan:destination:container:progress:)` (MOV 권장)
5. `CutVerifier.verify(plan:output:progress:)` → `report.ok`가 true일 때만 앨범에 저장

## CLI (엔진 확인용)
```bash
bokki-cli frames <file>                                  # 프레임 수와 첫 프레임 시각
bokki-cli plan <file> 0-2.0,3.5-6.0 > plan.json          # 초 단위로 계획 만들기
bokki-cli cut plan.json -o out.mov --snap --verify       # 프레임 경계로 스냅 + 내보내기 + 검증
bokki-cli verifycut plan.json out.mov --snap             # 이미 만든 결과 검증
bokki-cli compat a.mov b.mov                             # 이어붙이기 가능 여부
bokki-cli <입력> -o <출력> --verify                       # 컷 없는 스트림 복사 + 검증
```
계획 JSON의 `source`는 `file://` URL 문자열이어야 합니다.

## 동작 원리와 한계
- **프레임 정확 컷**: AVFoundation 패스스루가 컷 시작점 앞 키프레임부터 샘플을 보존하고(`DoNotDisplay`), 편집 리스트로 앞부분을 숨깁니다. 저장된 샘플은 원본과 바이트 동일합니다. 컷마다 최대 약 1초 분량 용량이 늘 수 있습니다.
- **이어붙이기**: 호환 검사를 통과한 영상만 허용합니다. AVFoundation은 다른 코덱도 한 트랙에 넣을 수 있지만(샘플 설명 2개) 다른 플레이어 호환이 불확실해 막습니다.
- **MOV 권장**: MP4는 `mebx` 보조 트랙, 촬영 메타데이터를 담지 못하고 공간 오디오 채널 구성이 바뀔 수 있습니다.
- **오디오 경계**: 600 타임스케일 iPhone 영상은 컷이 정수 샘플에 떨어져 오차가 없습니다. 29.97fps 등은 경계가 샘플 사이에 걸릴 수 있어 ±1샘플(20.8µs) 반올림이 생기며 검증 결과에 표시됩니다.
- **마지막 프레임**: 편집 리스트 끝에 맞춰 마지막 샘플 길이가 줄거나 늘 수 있고 재생 구간에는 영향이 없습니다.
- 아직 PhotoKit(앨범 읽기/저장), iCloud 원본, 앱 내 프로젝트 JSON은 만들지 않았습니다.

## Re-encoded cuts (speed, volume, fallback) — v0.4.0 (M6a)

`CutSegment.speed` (0.25–4×) and `CutSegment.volume` (0 = mute) make a segment non-copyable. `ExportPlanner.resolve` tags each segment:

- `renderAll` — speed ≠ 1, or listed in `ExportOptions.forceRender` (fallback after a failed lossless check). Picture and sound are rendered together by `Renderer.renderSegment` at the source's codec, size, fps scale and colour, then checked with PSNR (`QualityVerifier`, avg ≥ 45 dB, min ≥ 40 dB, one retry at a higher bitrate, otherwise export fails and nothing is saved). Slowing down keeps every frame (the frame rate drops); speeding up keeps ≈ one frame per `speed` (so 4K60 at 4× does not become 240 fps). Sound is pitch-preserved (spectral). Extra audio tracks (spatial) and timed-metadata tracks are not carried for rendered cuts; the export notes say so.
- `renderAudio` — volume ≠ 1 at normal speed: the picture is still a copy (plus privacy-cut head), only the first audio track is re-encoded to AAC.

`CutVerifier` checks rendered cuts without hashes: exact frame count, display times within 2 ms of `(t - start) / speed`, no hidden frames, PSNR floor, sound length (±2 ms normal speed, ±30 ms retimed), level against the set volume (±1.5 dB, ±10 dB retimed, silent when muted) and alignment (sample-level cross-correlation at normal speed, ≤ 2 samples; envelope correlation ≤ 10 ms when retimed). Total length is allowed to differ by one video media tick when a segment is retimed.

CLI: `bokki-cli plan <src> "2-8x2,10-12v0.5,14-16x0.5v0"` (`x` speed, `v` volume), `cut ... --render-all` forces the fallback path.

## Real-device findings (v0.4.3)

Found by running the engine on an iPhone 11 Pro against its own library (`-corpus`) and against generated clips (`bokki-verify`, `-verifyrun`):

- The exporter always writes a movie timescale of 1/600 s. Audio that starts a fraction of a tick after the picture (iPhone files with a 48000 timescale) is placed on the nearest tick and the verifier reports the constant offset (≤ half a tick, 0.83 ms; it never grows). Gaps shorter than a tick are dropped by `AVAssetExportSession`, so each segment's sound is filled up to the segment end.
- `FrameGrid` is in movie time (edit list applied); a leading edit of 25 ms used to shift cuts by one frame.
- Sound that ends before the picture (screen recordings) is valid: no audio track in the result when the kept part has no sound; no audio render for such cuts.
- `CutExporter.exportAdaptive` retries a cut whose privacy-cut head cannot reach the quality floor with that head copied as is; pass the returned options to `CutVerifier.verify`.
- The deprecated async `AVAssetExportSession.export()` can trap on iOS 27 ("more than once"); the exporter uses `export(to:as:)` (iOS 18+) or one `exportAsynchronously` call.
- AAC refuses PCM-sized bitrates: render bitrate is capped per channel. The last picture of a retimed cut is held to the cut's end.
- Pitch-preserving time stretching starts the sound 3–25 ms early (longer stretch, larger offset); frames and lengths stay exact.

Verification instruments: `Sources/BOKKIVerifyKit` makes clips whose frames carry a barcode (clip id + frame index) and whose sound has a tone burst on every 15th frame, then checks any result for the exact frame sequence, display times (0.2 ms) and burst-vs-frame alignment (1.5 ms), with negative controls that must be rejected.

## Re-encoded joins and speeds up to 16x (v0.5.0)

- `ExportOptions.conformJoins` (a Pro feature in the app) lets clips that differ in size, frame rate, codec settings, rotation or sound format share one file: every clip that differs from the FIRST clip is re-encoded to the first clip's codec, color, stored size, rotation and frame rate (scaled to fit with black bars, sound resampled to the first clip's rate and channel count). SDR next to HDR is still refused (`CompatibilityIssue.isConformable`). The first clip itself stays an exact copy.
- `JoinLayout.transform` places a clip in the first clip's frame; the editor's preview uses the same function.
- Verification of a conformed cut: frame times on the target grid, no frames beyond the expected count, nothing hidden, sound checked like any re-encoded sound; pixel quality is not measured because the size changed. A clip with fewer frames per second than the target is not padded with copies.
- `CutExporter.conformedSources(plan:options:provider:)` is what export, preview and verify use to agree on which clips are conformed.
- `Cut.speedRange` is 0.25...16. At 8x and more the sound is only checked for length (an 80 ms tone becomes a few milliseconds).
- PSNR floors are 42 dB average / 38 dB worst frame (measured: a re-encode at 4.5x the bitrate of iPhone 4K60 footage reaches about 44 / 42).

## Slow-motion and other composed videos (v0.8.0)

`PHImageManager.requestAVAsset(.current)` returns an `AVComposition` for slow-motion (a 240 fps file with Photos' slow range). `Flattener.flatten` writes it out once as an ordinary movie by a pass-through export (every frame untouched; the retiming is baked into the sample times) and the editor works on that file; the copy lives in Caches and is made again when missing. Slow-motion sound is stored as pieces played at other rates, which can't be cut like normal sound, so it is rendered once to ordinary AAC and remuxed with the untouched pictures (`Flattener.hasRateScaledAudio`). If a pass-through export is impossible the movie is re-encoded at the highest quality (`Result.reencoded`).

Tested on an iPhone 11 Pro with a generated 240 fps clip that Photos treats as slow-motion (`VerifyRunner.makeSlowMo`, launch arguments `-makeslomo`, `-slomotest`, `-openslomo`): all 960 frames in order after flattening; cutting and deleting a middle part gives exactly the expected frame numbers when read back from Photos.

## Export rules, fades, canvas (v1.0, builds 13–18)

- **Reference clip**: `Compatibility.referenceIndex` = most pixels → higher fps → most kept seconds → earliest. Output size, bitrate and frame rate follow it; the editor's dissolve frame (`DissolveFrame.duration`) uses the highest-pixel clip. Mixed formats are never refused (`isConformable` is true except for a missing video track, HDR/SDR included; AVFoundation converts).
- **Automatic fallback**: `CutExporter.exportVerified` exports, verifies, and re-renders only the segments that failed (`VerifyReport.failedSegments`); a failure it cannot attribute re-renders everything, then gives up. Progress counts re-encoded frames (`Reencoder.frameTick`), the final write is the last tenth. `FrameGrid.isVariableRate` needs more than 2 % (min 4) of the frame intervals off by 25 % (a dissolve used to flip it and re-encode everything).
- **Dissolve** shortens the timeline by exactly its length `L` (frame-quantized, `EditProject.dissolveLength`); `timelineStart/Duration`, `keptDuration` and `location(atTimeline:)` all account for it.
- **Fades** (`Cut.fadeIn/fadeOut`, 0–3 s, `CutSegment` fields, project version 4): `Renderer.volumeMix` ramps; a faded cut is a `renderAudio` cut (picture stays a copy) and its level check is skipped. Neighbours merge into one segment only when no fade sits at the join. `ExportOptions.joinFade` (settings toggle "smooth sound at cut joins", 8 ms, default off) adds a fade on both sides of every jump; `editPlan(source:joinFade:)` applies it.
- **Output spec** (`OutputSpec`, `ExportOptions.output`): canvas 9:16 / 1:1 / 16:9 (fit = bars, fill = crop) and a preset by SHORT side (1080 / 720 / 480 "small"; never above the reference). Everything is then conformed to that frame (`ConformTarget.make(asset:output:)`, `JoinLayout.transform(... fill:)`, bitrate from bits per pixel in `VideoEncoderConfig`); `DissolvePlan.prepare(plan, output:)` renders dissolves in the same frame; `CutExporter.conformedSources` returns every source. Pro feature. Not covered yet: rotate / crop, preview of the canvas in the editor.
- **Verifier details learned from real mixes**: the movie timescale is 1/600, so a segment sits up to one tick (0.83 ms) before its first picture; reading from that sliver makes the reader decode from the previous cut's keyframe and report its frames as hidden. Rendered/conformed reads use `startSlack` (one tick). The last cut of a file may carry the encoder's final AAC packet (≤ 1100 samples) past the last picture (allowed only there). Conformed cuts: frame count ≤ expected + 1, times on the grid within 2 ms.
- CLI: `bokki-cli cut plan.json -o out --snap --auto --conform [--canvas=9:16|1:1|16:9] [--preset=1080|720|small] [--fill]`.

## App behaviour worth knowing (builds 13–18)

- Start screen = the empty editor with "+" (album picker). Every edit is autosaved (`ProjectStore` JSON + `bokki.restoreProjectID` in UserDefaults) and comes back on launch; "Start a new edit" in the More menu.
- Export button → output sheet (canvas, size, estimate) → export with screen kept awake, background task, notification when done, size/time estimate. The timeline draws each cut's kind (green exact, green+orange partial start, yellow sound only, orange re-encode) and the readout sums them.
- The editor preview must not stay blank: a failed `AVPlayerItem` flashes the reason (`EditorModel.rebuildItems`). In the simulator a 5-clip mix (720×720 + 720×1280 + 4K + 1080p) failed with AVFoundation -11800/-12784 while the same composition played on the Mac; not yet seen on a device.
- TestFlight (release) builds were temporarily Pro-unlocked (`ProStore.init`, `#else` branch). Removed in build 75 (commit `ec3e7ee`); it must not come back.
- Settings › iCloud Drive (`CloudFolder`, `AppLog`): "Upload logs" copies the app's log files (Documents/*.log, Documents/Logs/app.log with preview/export events) and "Upload a project's videos…" copies the byte-exact Photos originals of a project's clips plus its last export into iCloud Drive › BOKKI Editor (container `iCloud.com.bokki.editor`, entitlement `App/BOKKI.entitlements`, folder name from `App/Info-extra.plist`). Layout: `Logs/<machine>-<time>/` and `Videos/<project>-<time>/`, each with `manifest.json` (name, bytes, SHA-256). Nothing uploads unless the person taps. On a Mac, `tools/pull-icloud.sh [Logs|Videos] [dest]` downloads the iCloud placeholders, checks free disk space, copies, and verifies every file against its manifest (exit 1 on mismatch). Not yet run against real iCloud (needs a device signed in to iCloud Drive).
- Projects › swipe right / long-press a project › "Export as FINALiER project" (`FinalierExport` in BOKKICore, `CloudFolder.exportFinalier`): writes `iCloud Drive › BOKKI Editor › Projects/<name>.finalier`, a FINALiER (Taption Studio) project package — `package.json`, one immutable generation (`timeline/subtitles/settings/translations/media.json`, ledger + root hash as in `TaptionProjectFormatKit`), originals copied into `Media/<clipID>/` (managed media). Kept cuts become `finalier.timeline.v1` clips in frames (timeline rate = first video's, rounded to a standard rate; source frames at each video's own rate); subtitles empty; settings/translations from FINALiER's own defaults (`FinalierTemplates`). Speed, volume, fades and dissolves are not representable and are reported in the result. Checked with FINALiER's own `FinalierPackage.open` (scratch package depending on the kit by path) and against the JSON key sets of a package FINALiER saved; not yet opened in the FINALiER app itself. (This describes the first version. What the package holds today, including deleted cuts and subtitles, is in "Deleted cuts in a FINALiER package".)
- Crash diagnostics: `AppLog` (Documents/Logs/app.log) records launch, unexpected end of the previous session, errors/messages, memory/thermal and step breadcrumbs; `CrashTrace` writes the call stack of a trap to crash-last.txt and the next launch copies it into app.log (symbolicate with the build's dSYM: `atos -arch arm64 -o BOKKI.app.dSYM/Contents/Resources/DWARF/BOKKI -l <load address> <addresses>`). After an unexpected end the editor does not auto-restore the last edit. Fixed in build 24: `cutSpans` crashed on a cut that ends before it starts.
- Projects › "Open FINALiER project" (`FinalierImport` in BOKKICore, `FinalierImporter` in the app): picks a `.finalier` folder, takes the newest generation whose ledger hash and file hashes validate (also checked against a package FINALiER itself saved), adds the package's managed videos to Photos as new items (the confirmation for this is the picker itself; originals in the package are untouched), and builds one cut per video clip in timeline order. Subtitles, speech analysis and settings are ignored for now; packages whose media is only linked (external bookmarks) are refused with a hint to use Consolidate Media. Subtitle editing without auto-captioning is planned: the data model for segments is not added yet. (First version; today's import keeps subtitles and deleted cuts, see "Deleted cuts in a FINALiER package".)
- Update (2026-10-20, build 29): FINALiER export now writes dissolves as `clip_transitions` (kind `dissolve`, `equalPower`, length in timeline frames; decodes with FINALiER's own `NLEClipTransition`) and import reads them back as the cut's dissolve; only speed, volume and fades are still left out. Import of a package whose videos are only linked (external) asks for the video files (matched by FINALiER's fingerprint, else name+size) instead of refusing. FINALiER export/import need Pro access (trial or purchase), like every feature after the 7-day trial.
- NLE stage 1 (project version 6): `Track` (V1/A1 implicit, `EditProject.effectiveTracks`), `Cut.trackID` and `Cut.timelineStart` (nil = follow the previous cut of its track), `EditProject.placements()` (equal to `timelineStart(ofCutAt:)` for every old project, covered by a test), `placedDuration`, `overlappingCuts()`. Nothing uses them yet: the next stages are in docs/NLE-DESIGN.md (decisions: gaps allowed as black + silence; overlay = opacity/position/size; subtitles follow their cut; NLE is Pro).
- NLE stage 2 (gaps, build 30): with explicit placement (`Cut.timelineStart`) the timeline functions (`timelineStart`, `timelineDuration`, `location`, `keptTimelineRanges`, `keptTime`, `timelineTime(forKept:)`, `cutSpans`) use `placements()`; projects without explicit starts run the original sequential code unchanged (a test compares the generic functions with the sequential ones on old-style projects, dissolve-free). Decisions: positions are on the full timeline (deleted ghosts included); deleting still closes the space up (ripple) in the output; a gap stays a gap. `editPlanWithMap` puts kept cuts in timeline order and inserts `CutSegment.gap` (filler) before a cut that starts after the previous output end; `DissolvePlan.prepare` renders each gap as a black clip written straight through a pixel buffer adaptor (`Renderer.renderFiller`, video-range black in the reference's pixel format, no sound: the output's sound is an empty edit there) and the plan then treats it as a prerendered segment. The preview composition (`EditorModel.makeItem`) inserts cuts at their placed times and `previewLayout` adds a black instruction over every empty stretch. Verified: `bokki-verify` scenario "A1 with a 1 s gap between two cuts" (engine verifier + independent frame/burst analysis: 120 picture frames at exact times, 30 black frames, silence), full kit 35/35, `bokki-cli plan "0-2,g1.5,5-8"` for a gap. Not exercised yet: the app UI cannot create explicit starts until stage 3.
- NLE stage 3 (build 31): gaps are a RELATIVE property, `Cut.gapBefore` (replaces the absolute `timelineStart` of build 29/30, which no saved project used): a cut starts `gapBefore` after the previous cut of its track, so trimming/speeding/deleting earlier cuts never changes a gap's length; splitting keeps the gap before the first piece; moving a cut or a whole video carries its gap. `EditProject.insertGap(atTimeline:length:snap:)` (splits the cut under the playhead, grows a gap the playhead is in, refuses the very end), `removeGap(beforeCutID:)`, `setGap`, `gap(atTimeline:)`, `moveClipCuts(clipID:before:)`. A dissolve cannot reach across a gap (`canDissolve` false; inserting one clears the dissolve before it). UI: the "Gap" toolbar button (sheet with length) adds empty space at the playhead; the timeline draws a dashed block with its length; tap it to select, and the Delete button becomes "Delete gap"; long-press a tile in the clip strip and drag it onto another tile (or the + tile for the end) to move the whole video. Dragging cuts on the timeline stays magnetic (reorder), by decision. Pro (paywall `.multitrack`). The gap clip carries silent sound in the reference's format (a hole in the sound track made the verifier see sub-sample shifts after it).
- NLE stage 4 (build 32): overlays, the second video track. `EditProject.overlays: [OverlayClip]` (clip, source range, ABSOLUTE `timelineStart` on the full timeline, `OverlayStyle` opacity/size/centre, `isMuted` default true) kept apart from `cuts`, so every base-timeline function is untouched. Output position = `keptTime(timelineStart)`; an overlay that runs past the base appends a gap to the plan (black base, the output gets longer). `EditPlan.overlays: [OverlaySegment]`; `DissolvePlan.prepare` → `OverlayPlan.apply`: for each overlay the base stretch [a,b) is split at source frame boundaries (a retimed segment is taken whole), rendered together with the overlay by `Renderer.renderComposite` (reader/writer path like a dissolve: base pieces on one track, the overlay on another with `JoinLayout.overlayTransform`, opacity, the pieces' sound at their volume plus the overlay's when on) and replaced by one prerendered segment; the segments around it stay copies. Verified by `bokki-verify` scenario "A1 with an A2 overlay" (36/36): all 360 base frames at their own times, the overlay area differs from the plain base only inside the window, the rest of the picture unchanged, only the base's sound. App: Insert menu (empty space / overlay video from the album / move the selected cut to the overlay track), a lane above the strip (tap to select, drag to move, snaps to playhead/0/cut edges), overlay sheet (opacity, size, position, sound), trash deletes the selected overlay. Preview: extra composition tracks and layer instructions split at the overlay windows (checked on the Mac with a replica). Build 33 added drag (move) and pinch (resize) of the selected overlay on the preview (`OverlayHandles`; the picture follows on release, one undo step). Not done: trimming an overlay, FINALiER export of overlays (FINALiER has one video track; noted in the result).
- NLE stage 5 (build 34): overlay trim (handles on the lane; `trimOverlayEdge` keeps the remaining picture in place) and the audio track. `EditProject.audioClips: [AudioClip]` (the sound of a project video, or a music file the app copied into Application Support/BOKKI/Audio; absolute timeline start, volume, fades); `addVideoSound`, `detachSound(cutID:)` (the cut is muted, its sound becomes an audio clip at the cut's place), look/move/trim/remove; `EditPlan.audio: [AudioSegment]` at OUTPUT times. Export: the picture and the file's own sound are exported and verified exactly as before; `AudioMix.apply` then mixes the layers: one continuous AAC mix (the file's sound + each layer at its volume/fades, read through an audio mix, written once in the file's own sound format) and a passthrough re-assembly of every other track with the mixed sound (the same assembly the export uses), so the picture is never re-encoded for sound. `AudioMix.verify` decodes the original, the mixed file and every layer independently: picture identical frame for frame (data and display time), length equal, sound = original + layers (per-layer placement within 8 ms, since AVFoundation places a layer within a few ms of the plan: packet boundaries, 1/600 s, resampling; reported; error energy per second ≤ 35% against a -40 dBFS floor; clipping reported). Kit scenario "A1 with A2's sound mixed in" (37/37). App: Insert menu (music from Files, an album video's sound, detach the selected cut's sound), a green sound lane (tap, drag, trim handles), sound sheet (volume, fades), the preview plays the layers; the app's export mixes and verifies before saving. Not in FINALiER exports (noted in the result). Pro.

## Lanes, pictures, subtitles, simplified editor (build 35)
- Lanes: up to 3 overlay lanes above the clip strip (videos and pictures), 2 sound lanes and 1 subtitle lane below. Clips snap magnetically to clip edges, the playhead and each other (yellow line). Exploration runs to `extendedDuration` (the end of the last overlay/sound/subtitle).
- Split at the playhead cuts the selected layer, or every layer under the playhead when none is selected.
- Pictures are 60 s one-frame-per-second movies (`StillMovie`, HEVC with alpha when transparent) on an overlay lane.
- Subtitles are anchored to footage; `EditPlan.subtitles` carries them at output times. Export either burns them in (`DissolvePlan.prepare(burnSubtitles:)`: each cue is a frame-sized transparent picture on overlay lane 3, so only the seconds a subtitle shows are re-encoded) or offers an .srt file. Kit scenario "subtitle" checks bottom band changes only inside the cue window.
- Editor UI: helper rows (speed, dissolve) show only with a base cut selected; stats moved to the export sheet; transport row « ‹ ▶ › ».

## Frames, canvas, rate (builds 43–45, 64)

- **Frame rate choice** (`OutputSpec.frameRate`, build 44): 24 / 25 / 29.97 / 30 / 50 / 59.94 / 60, never above the source's own rate; the chosen rate goes into `ConformTarget` and is verified like any other output property. A new edit opens with a frame sheet (match the first video, or pick shape and size) rather than inheriting silently (build 43).
- **Canvas in the preview** (build 45) and **fit or fill per clip** (`EditProject.clipFills`, `setClipFill(clipID:fill:)`, build 69): true = fill the chosen canvas (cropped), false = fit it (black bars), absent = the output's choice. The per-clip choice reaches the preview, the dissolves and the export, so a clip is not silently cropped by a global setting. A chosen frame (canvas or preset) no longer carries the source rotation — a portrait clip used to come out on its side (build 63).
- Project format is **version 6** (`EditProject.currentVersion`): version 4 added fades, 5 subtitles, 6 tracks. A project saved by a newer version is refused with a message rather than half-read.

## Re-encoded quality: SSIM, and the device traps behind it (builds 49–57, 63)

Re-encoded cuts are gated on luma SSIM, not PSNR: `QualityVerifier.averageSSIMFloor = 0.97`, `minimumSSIMFloor = 0.94`; PSNR (42 / 38 dB) is kept only as a fallback when SSIM is unavailable, and still reported. The floors were calibrated with the export's own encoder on real iPhone 4K60 HLG footage (2× source bitrate → 0.996 / 0.992; 0.1× → 0.984 / 0.913, refused). The final verification measures the finished file again instead of trusting the render's figure.

Four separate bugs had to be fixed before a long sped-up cut could verify at all, and each one is a trap worth remembering:

1. **Timescale too coarse.** An iPhone file counts 600 ticks a second, so a 16× cut's frames fell 0.6 tick apart and iOS dropped three quarters of them (636 written, 157 in the file). The composition track and the writer input now use the source's scale times the speed (build 52), and retimed frames are read at their source times and re-stamped on a 1/90000 s scale rather than scaled on the composition (build 53).
2. **The reader already applies the edit list.** A reader given a time range applies the edit list, so a camera file with a hidden lead-in failed with "frame not found". The range now opens two frames early and walks to the frame within half a frame of the grid time (build 55), and media times are mapped through the source's edit list before matching grid times (build 51).
3. **The movie clock differs between devices.** A time-based lookup of source frames passed on the Mac and failed on a camera file on the phone. The check now compares against **48 reference luma grids captured while the cut renders** — the source is never decoded a second time and no clock has to be matched (build 56). The sample is taken only when a full comparison would decode more than 600 source frames, and the verification note says it was a sample.
4. **The bitrate ladder's first rung was too low.** A 4×-or-faster cut now starts one rung up; on a 15-clip device project the failed first rung alone cost 58 s of a 180 s export (build 57).

Parallel pieces (a long sped-up cut rendered as two pieces, each starting on a kept frame and stamped on the cut's own clock) exist but are **off by default** (`BOKKI_PIECES=2` turns them on): on an iPhone 18 Pro Max a 16× cut of 4K60 took 58 s with one piece and with two, because the decoder is the limit, not the encoder.

When verification fails, the finished file is no longer thrown away: the export sheet offers "검증 없이 저장" and the library record is marked unverified with the check's findings (build 56). Subtitles burn over a retimed cut again after the composite's last instruction was made to run to the composition's end — the base piece's stretched sound was a tick longer than its picture, which made the video composition invalid (-11841) — and every sped-up cut's quality is checked against frames captured during its render (build 63).

## Subtitles as a first-class layer (builds 38–40, 64)

Anchored to footage, carried at output times in `EditPlan.subtitles`, either burned in or offered as `.srt`. Trim and move stop against their neighbours (build 40); a cue fits the free space and stays put (build 38); SRT import. Build 64 gave them their own style: size, position by centre coordinates, background, black outline and width, bold, device font, drag and pinch on the preview, a grid overlay chosen from the top bar, and a default style saved from the sheet for new cues. Subtitles are burned in by default when there are any (build 63). Burning only re-encodes the seconds a cue shows, because each cue is a frame-sized transparent picture on overlay lane 3.

## Layers over deleted footage (build 60)

A sound, overlay or subtitle laid across footage that was deleted is exported and previewed **in parts around it** — the removed footage takes its slice of the layer, the parts join up, and fades stay on the outer ends. On the lanes that stretch is drawn hatched, since the output skips it.

## The magnet, the playhead, the ruler (builds 37, 41, 42, 47, 48)

The magnet is ten screen points at any zoom, never under a tenth of a second, with a cut boundary beating the playhead beating a layer edge on ties; it buzzes once when it takes hold of a point, not on every move while it holds. The playhead sticks to segment ends and `«` `»` jump through every segment boundary (build 37). The ruler arrived in build 41, the playhead runs through every row and a nothing-selected mode only scrubs in build 42, scrubbing from lanes and pinch-anywhere zoom in build 47.

## Design system (builds 59–71)

The editor became "always dark" in build 59, laid out like a phone video editor, and that decision is now enforced by tokens rather than repeated by hand: `App/Sources/Design/BOKKIDesign.swift` holds the tokens, `BOKKIComponents.swift` the shared components, and a screen is not allowed to restyle what it uses. The two worlds are the rule that matters: the **stage** (editor) is always black with white text pinned via `BKColor.onMedia`, the **library** (album, projects, settings) follows system appearance. A stage component that reads `label`/`primary` renders black on black and disappears. Tokens, components and adoption: `docs/design/design-system.md`; hit-area audit: `docs/design/accessibility-audit.md`. The living guide is the app itself, launched with `-design-system [section]`.

## Trimming a cut that has been moved (2026-10-24)

`trim` follows the **footage**, not the timeline. A cut's resize neighbour is the cut that owns the second of source next to it (`neighbourInFootage`), wherever that cut sits in the list — after a reorder the piece beside it on the timeline is usually *not* the piece beside it in the file. So moving B in `A 1 B 2 C 3` (1/2/3 deleted) to `A 1 2 C B 3` and dragging its start left takes the second from **1**, and dragging its end right takes it from **2**: the deleted piece shrinks in place, B grows, the clip keeps its length, and no second of footage ends up owned twice. A deleted neighbour may be swallowed whole; a kept one only shrinks (it always keeps a frame), and a drag that would reach past it into other kept footage throws instead of eating it.

The old code compared `cuts[i ± 1]` only. For a moved cut that test failed, so the edge took the "outer edge of the clip" path, which inserted the piece it had "trimmed off" as `[cut.start, target)` — a **negative-length** piece whenever the drag was an outward one (`8.0-7.0x`). That piece's duration is negative, so the timeline did not grow where the user dragged and the clip appeared not to resize at all. The outer-edge path is now only reachable at the real ends of the clip, and it builds the piece from the footage that was actually given up.

Tests: `EditProjectTests.testMovingACutLeavesTheDeletedPiecesWhereTheyWere`, `…GrowsLeftIntoItsDeletedNeighbour`, `…GrowsRightIntoItsDeletedNeighbour`, `…SwallowsADeletedNeighbourButNotTheKeptFootageBeyondIt`, `…StillShrinksAndTakesTheFootageBack`, `…GrowsBothWaysWithoutDuplicatingFootage` (which also asserts the export plan: A `0-5`, C `16-21`, B `7-15`).

## A sound layer with no sound (2026-10-24)

A video added as a sound layer may have no audio track at all — a silent clip, a screen recording, a photo turned into a movie. That is not a broken project, and it is not a failed export: the layer is left out and the picture is saved as it is. `AudioMix.apply` used to throw `None of the sounds can be mixed.` when every layer turned out silent, which killed the whole export (`-layers=music/all` on a device with a silent clip). It now returns a **`MixResult`**:

| field | meaning |
|---|---|
| `mixed` | false when nothing was mixed — then `destination` was **not written** and the caller keeps its own file |
| `notes` | one line per layer that was left out, naming the file, plus a closing line |
| `layers` | how many layers went into the mix (0 when nothing was) |

An empty `audio` list is not an error either (it returns `mixed: false` with no notes: nothing was asked for). The two callers that could still hit this — `bokki-cli` and the verify kit — now check `mixed` and report "nothing to mix" instead of failing; `bokki-cli` exits with the verification result, the kit treats an empty mix of the *tone* fixtures as a fixture problem. The app already filtered with `AudioMix.mixable()` before mixing (2026-10-21), so it never reached the throw; the contract is now safe for every caller instead of only the one that remembered to filter.

Tests: `AudioMixTests` (3) — a silent layer is a note and writes nothing; a silent layer next to a loud one is dropped while the mix still verifies; no layers at all is not a failure. The silent fixture is made at test time from `Tests/Fixtures/clips/B.mov` by copying only its video track, so the test does not depend on a committed silent clip. Putting the old `throw` back makes the first test fail with exactly the reported error (`섞을 수 있는 소리가 없습니다`).

## The FINALiER settings document (2026-10-24)

`settings.json` used to be one long string constant in `FinalierTemplates`, with ten top-level keys and every value
inside it. That made the key set have two owners — BOKKI's copy of the format and FINALiER's — so a rename on either
side reset every setting in the other app, silently, with nothing to point at. It is now one constant per key:

| constant | what it becomes |
|---|---|
| `userSettings` | `settings.json` → `user_settings` |
| `editEnvironment` | `settings.json` → `edit_environment` |
| `videoCanvasDisplaySettings` | `settings.json` → `video_canvas_display_settings` |
| `waveformVADSettings` | `settings.json` → `waveform_vad_settings` |
| `waveformVADEnabled`, `waveformVADNoiseSuppressionEnabled` | the two top-level booleans |
| `settingsDocument()` | the whole document: those six handed to the kit's `FinalierSettingsBuilder` under `schema`, `reference_subtitle_tracks`, `speech_analysis_provenances`, `speech_ranges` |

`FinalierExport` calls `settingsDocument()` and then zeroes `edit_environment.editor.last_playhead_frame`, which is
already `0` in the template but is kept so a future template edit cannot leak a playhead into a new project.

The key set no longer lives in BOKKI. `BOKKICore` now depends on `../finalier-kit` (products `FinalierProjectFormatKit`
and `FinalierPackageIO`), so `FinalierSettingsKeys` owns the names, `FinalierSettingsBuilder.make` assembles the
document, and `FinalierSettingsContract.validate` checks the result at the producer — here — rather than leaving FINALiER
to discover a missing key when it opens the project. What is left in `FinalierTemplates` is only BOKKI's values, one
constant per key. `zeroingPlayhead` is BOKKI's one contribution to the shape, because it is the only value the editor
owns.

That dependency is a path, not a version, so it has two consequences worth knowing before a release:

- The kit must sit at `../finalier-kit` next to this checkout. A fresh clone without it does not resolve, and neither
  does an archive from one. This is a real cost paid for one implementation instead of two that happen to agree.
- The kit declares iOS 18 / macOS 15, so `Package.swift` and `App/generate_xcodeproj.py` both floor at **iOS 18**. The
  app itself uses nothing newer than iOS 17; the floor is the kit's, passed through. 1.0 has not shipped, so no
  existing install is left behind — but the App Store listing will read "iOS 18.0 or later".

Tests: `FinalierTemplatesTests` (5) pins the document at the producer — the exact key set (`required` plus
`speech_analysis_provenances`, and no `browser_memo`, which BOKKI has no concept of), every blob being an object, the
three lists staying empty lists, both booleans, the playhead being forced to 0 even when the template carries 4200, and
a malformed blob being reported by key. A malformed blob throws `TemplateError.malformed(key)` rather than crashing on a
cast, which is a programming error rather than a user-facing failure. **146/146** pass with the split and the kit in
place.

## Deleted cuts in a FINALiER package (2026-10-25 to 10-28, after build 76)

A delete now survives the trip between the two apps in both directions. These commits (`24ef90b`..`e9af4df`) are **not in any build yet**; build 76 still drops deleted cuts on export and import.

**Export** (`FinalierExport`, `CloudFolder.exportFinalier`). The package describes the timeline the editor holds, not the film that survives:

- Every cut becomes a clip record. A deleted cut keeps its frames and is written with `is_deleted: true`; the key appears only on a deleted cut.
- `total_frames` and subtitle frames are on that same full timeline, no longer projected through `keptTime`. Each reader hides the deleted frames itself.
- `schema` is the kit's `TaptionFinalierTimelineSchema.current`, which is `finalier.timeline.v2`, on every export, with or without deletes.
- A deleted cut's video is listed in `media.json` and copied into the package. Without it an importer would report the record as "not video".
- `Result.clipCount` counts kept cuts only; `Result.totalFrames` is the stored total, deleted frames included.
- A project with no kept cut is refused, so a package never holds nothing but deleted cuts.

**Import** (`FinalierImport`, `FinalierImporter`):

- Clip records decode through the kit's `TaptionFinalierTimelineClipRecord`, so the key names have one owner. Decoding is per element: an unreadable record is counted with the skipped clips and does not lose the timeline.
- A record with `is_deleted` becomes a `Cut` with `isDeleted` set: dimmed on the timeline, skipped on playback and export, and restorable. Earlier in this range it was skipped (`98ff49d`); that made the delete one-way.
- A dissolve's right side is the first *kept* cut after its left side, because a deleted cut between them is the gap the dissolve bridges. The old adjacency check dropped those dissolves.
- A package whose records are all deleted is refused with `ImportError.allClipsDeleted(n)`, which points to FINALiER as the way back. `noVideoClips` remains for a package with no usable video record.

Tests (`FinalierExportTests`): `testAPackageWithNoDeletesCarriesNoTombstone`, `testADeletedCutTravelsWithThePackage`, `testAClipDeletedInFinalierArrivesAsADeletedCut`, `testADeleteSurvivesTheRoundTripAndCanBeUndone`, `testAProjectWhoseClipsWereAllDeletedSaysSo`.

Not verified: no such package has been recorded as opened in the FINALiER app itself, and the flow has not been run on a device.

## MP4 output (2026-11-15)

The export can write MP4 as well as MOV. The export writes that container itself (`CutExporter.exportVerified(container:)`,
`AudioMix.apply(container:)`), so `CutVerifier` reads the file that is saved. Re-wrapping a finished MOV with `Remuxer`
was tried first and is wrong for a cut file: on a passthrough cut (a file with an edit list) the sound track's edit list
did not carry over and a packet landed 23 ms off. `Remuxer` is exact for a whole camera file, and that is all it is for.
`MP4OutputTests` holds both facts. Not known: how a TV treats Dolby Vision or a second (spatial) audio track in the MP4.

## Turn, mirror, crop (2026-11-15)

`ClipAdjust` (quarter turns clockwise, left-right mirror, a crop per side) is said as the picture is seen: crop, then
mirror, then turn. `JoinLayout.transform(…adjust:)` folds it into the clip's own rotation and fits the result, and
`JoinLayout.cropRectangle(…adjust:)` gives the kept part in stored pixels for the layer instruction. The renderer, the
dissolve, the overlay render and the app's preview all go through those two. `SourceRef.adjust` carries it (like `fill`,
it is not in the plan's JSON), and an adjusted source is added to the conformed set in `CutExporter.export` and
`conformedSources`, so it is re-encoded and verified as a conformed segment (frame count and times, not picture content).
The frame stays the reference clip's. `EditProject.clipAdjusts` is optional, so older projects load unchanged.

## The shared encoder core (2026-11-15)

`BOKKICore` depends on `../bokki-encoder-kit` (`BokkiEncoderCore` 01.00.00) for three things it used to hold as copies of
BOKKI Encoder's and FINALiER's code: the offline hardware-encode hints (`EncoderEngineHints` now only decides whether to
use them), the profile rule, and the stream copy inside `Remuxer`. Nothing an export produces changed. Bitrate, keyframe
interval and frame reordering are still this engine's own, and differ from the other two apps.

## Review fixes (2026-11-16)

A worst-case review of the engine found these and they were fixed in the same round:

- **A forced fallback no longer hides real failures.** When a cut is re-encoded because its copy failed, only an
  edge difference is softened to a note: one frame more or fewer than the source grid, or display times off by less
  than a frame. More than that, hidden footage and the quality floor fail as before (`RenderedVerifier.checkRenderedVideo(edgeFail:)`).
- **A writer that fails no longer hangs the export.** A failed `append` finishes the input and resumes the pump
  (`Renderer.pump`, `Reencoder.render`, `Reencoder.renderOnGrid`); the caller then reads the writer's error. Before,
  the writer never asked for data again and the export spinner never ended (an encoder lost in the background).
- **Clean key frames in linear time.** `FrameGrid.load` finds the key frames without leading pictures in one
  backward pass. All-intra footage (ProRes, every frame a key frame) made the old pairwise scan quadratic.
- **A slow-motion head shorter than one grid frame gets one frame,** and the verifier fails a re-encoded start with
  no picture, instead of expecting zero frames and passing a black gap.
- **Dissolves keep each cut's volume and mute.** A muted cut stayed audible through its dissolve, and a quieter cut
  jumped to full volume. A muted side stays in the piece at zero gain, so the piece keeps a sound track.
- **The sound mix says when it drops tracks.** The mix writes one sound track; extra ones (an iPhone's spatial audio)
  can't carry the added sound and are left out, now with a note in the report.
- **The mix refuses to overwrite its own source** (`AudioMix.apply` with `destination == exported`).

A second round the same day (`EngineReviewTests`):

- **Cancelling reaches the renders.** The pumps feed their writers from GCD queues, which never see a task's
  cancellation; `Renderer.cancellable` hands them a flag set by `withTaskCancellationHandler`, and
  `Renderer.stopIfCancelled` then stops the reader and writer, deletes the half-written file and throws. The export also
  checks between cuts, dissolves and overlays. A two-minute slow-motion render cancelled after 0.5 s stops in about a second.
- **No temporary files after a failure.** A render, quality check or cancel that throws removes its own files: a cut
  start's pieces, a re-encoded cut (and its parallel pieces), the dissolves, gaps and overlays of `DissolvePlan.prepare`
  and `OverlayPlan.apply`, and a half-written mix.
- **A cut's sound fades survive an overlay or a burned-in subtitle.** The stretch under one is rendered into one clip,
  which took only the cut's volume; it now has the same fade ramps as a cut rendered on its own.
- **The mix check streams.** `AudioMix.verify` reads every sound one second at a time (`MixLane`) instead of holding the
  file's sound, the mix and each layer as full-length arrays (about 1.5 GB for a 10-minute film with one music layer).
  A layer's placement is now searched with the other layers at their planned place, and its fade out ends where the mix
  ends it (at the end of the file when the layer runs past it).
- **A failing fallback round keeps the round before it.** `exportVerified` sets the previous round's file aside instead
  of deleting it. When the next round throws (a cut that can't be re-encoded, such as ProRes), that file and its report
  come back with a note. A cancel still keeps nothing.

These five were left open here and closed in the third round below: reference-frame memory, the free-space estimate,
the B-frame join decode check, ProRes re-encoding, fades inside a dissolve.

## Current state (2026-12-02)

- Engine suite: **about 250 tests** (latest run: `docs/TESTING.md`), `xcodebuild test -scheme BOKKICore -destination 'platform=macOS'`. `swift test` does not
  work in this repo (the manifest stage is blocked by the sandbox). Judge only by the `** TEST SUCCEEDED **` line.
- Test clips live in `Tests/Fixtures/clips/` (`A1.mov`, `A2.mov`, `B.mov`); the tests copy them where they need them.
- Project format is version 7 ("Project format 7" below). A project whose `minReaderVersion` is newer than the app is refused
  with a message; unknown keys, transitions and effects are kept.
- **Minimum OS is iOS 18.0** (`App/generate_xcodeproj.py`). The floor comes from `../finalier-kit`; the engine also
  needs `../bokki-encoder-kit` next to this checkout.
- The app is a paid app ($0.99). There is no purchase, trial or `isPro` code any more.
- Earlier device checks passed for video overlays. The simulator can report `-11800` with a composed video overlay.
  Since 2026-12-15 the editor can draw silent still overlays directly over the player. See `App/README.md`.

## Review items closed (2026-11-16, third round, `EngineOpenItemsTests`)

- **Reference-frame memory.** The luma grids a sped-up cut keeps for the check after the export (48 of about 1 MB per 4K
  cut) are now budgeted for the whole export: `QualityVerifier.referencePlan` keeps 64 MB in all, with fewer samples and
  then a coarser grid when there are many sped-up cuts (twenty 4K cuts held about 1 GB before). `compare` finds the
  stride again from the grid's width.
- **ProRes is re-encoded as ProRes** (same flavour, from 10-bit 4:2:2, 4:4:4 for 4444; `VideoEncoderConfig.encoderCodec`).
  Every encoder setting is checked with `AVAssetWriter.canApply` before an input is made, and `CutExporter.requireReencodable`
  / `DissolvePlan.prepare` ask before the first render, so a codec that can't be re-encoded, or ProRes on a device without
  a ProRes encoder, fails at once with the clip's name. Checked on the Mac only; not on an iPhone or with iPhone ProRes footage.
- **Free space** is estimated from what the export writes (`CutExporter.spaceNeeded`): a copied stretch's share of its
  source by data rate (works for Photos assets without a file), a re-encoded stretch at the re-encoder's bitrate, counted
  twice (intermediate file and result). Before, every source's whole file size was asked for.
- **Decode check across a B-frame join.** For footage with frame reordering, `CutVerifier.checkJoinDecodes` decodes the
  8 frames on each side of every join of a copy in the output and in the source and fails the segment (so the fallback
  re-encodes it) when a picture is missing or differs. Tested on a B-frame H.264 clip made on the Mac, not on iPhone HEVC.
- **Fades inside a dissolve.** A cut's fades are an envelope over its whole timeline length (`FadeEnvelope`); a cut that
  a dissolve shortens, or an overlay splits, plays its slice of it (`CutSegment.fadeShape`), and the dissolve multiplies
  its cross-fade by both sides' fades. Before, the fade out finished at the start of the dissolve and the sound came back
  inside it.
- **A cut that ends inside a B-frame reorder group leaves nothing deleted behind.** Frames shown just before such an end
  refer to a P-frame shown after it, which the copy kept as a hidden frame. `FrameGrid.cleanEndTimes` lists the ends where
  everything shown before is decoded before everything after; with the privacy cut on, `ExportPlanner.withCleanEnd` stops the
  copy at the last clean end and re-encodes the rest as a tail (`ResolvedSegment.tail`, placed and verified like a head).

## Volume that holds, snapping without the dragged piece (2026-11-17, `56d89f6`, in builds since 88)

- **AVFoundation's audio mixers do not hold a plain `setVolume`.** Between two volume commands they glide from the first
  value to the next, so a stretch meant to stay at one level drifted toward the following fade. `FadeEnvelope` now
  writes every flat stretch as a ramp from the value to itself, and the preview mix does the same. `VolumeHoldTests` pins
  the behaviour; the Debug launch argument `-mixcheck` plays test tones through the preview's mix and measures the levels.
- **A dragged piece no longer snaps to its own old end.** `EditProject.snapCandidates(excluding:)` takes the timeline's
  end without the piece being dragged (cuts, other overlays, sound clips and subtitles), and the snap line is drawn where
  a subtitle edge actually stopped.
- Not heard on a device (`test.md` D3, E6).

## Timelapse cuts (2026-11-28, `Timelapse.swift`, `TimelapseBaker.swift`, `TimelapseTests`)

A cut can be a timelapse: `Cut.timelapse = Timelapse(interval:, fps:)`. One picture is taken every `interval` of footage
(⌊length / interval⌋ pictures, at least one) and they play at `fps`, so the cut's timeline length is exactly
`frames / fps` and it runs `interval × fps` times faster. It is not a speed: speeds stop at 16× and are previewed by
`scaleTimeRange`, which a decoder cannot play at 30–1800×. Instead the pictures are **made once into a file**, and the
preview and the export both use that file.

- `EditProject.setTimelapse(_:cutID:)` is one undo step. Speed goes back to 1 (group and curve cleared), the dissolve on
  either side of the cut is removed (`canDissolve` is false next to a timelapse), the cut's sound is off
  (`effectiveVolume` 0). Subtitles on the cut shrink with the footage and the ones after it move up by what the cut
  lost; overlays move only their start; music is untouched. Times snap to `DissolveFrame.duration`.
- `split` of a timelapse cut snaps to a multiple of the interval, so both halves keep every picture.
- `TimelapseBaker.losslessPicks`: when every wanted time has a clean key frame (`FrameGrid.cleanSyncTimes`) within a
  quarter of the interval, picks strictly increasing, those samples are **copied** (passthrough, new PTS/DTS `k/fps`).
  Otherwise the first frame at or after each wanted time is decoded and re-encoded (`VideoEncoderConfig`).
- Reading: a 1/1200 s sliver at each wanted time, from a `supportsRandomAccess` track output. **One sliver per
  `reset(forReadingTimeRanges:)`**: given several ranges at once, a decoding output hands out the first and then blocks in
  `copyNextSampleBuffer` forever (passthrough does not). A one-hour file is never read whole.
- Silence in the footage's audio format is written in step with the pictures (`feedSound`), so the made clip joins cuts
  with sound as a copy and the writer never holds pictures waiting for sound.
- Cache: `Caches/BOKKI-timelapse/tl-<fnv64>.mov`, keyed by source id, range, interval, fps and a version. Written to
  `making-*.mov` and moved in place. A trim changes the key, so it is made again.
- Export: `DissolvePlan.prepare` first calls `TimelapseBaker.substitute`, which swaps each timelapse segment for a plain
  segment of the made file (fill and adjust kept). Preview: `EditorModel.makeItem` inserts the made track (until it
  exists, the footage's first frame held for the cut's length), no audio; `EditorModel+Timelapse.ensureTimelapses`
  makes the missing ones in turn.

Checked on the Mac only (fixtures `A1`/`A2` H.264, `B` HEVC, key frame every 1.5 s). How often real iPhone footage
qualifies for the lossless path is a device question (test.md).

## Rendered sound ends on the sample the cut ends in (2026-11-28, `Renderer.renderSegment`, `TimelapseBaker.write`)

Found by C6 on the simulator: a project with a timelapse cut could not be saved. The made timelapse clip makes the other
cuts conform, so every cut was rendered. The app's sample clips are 121 frames at 24 fps with 32 kHz sound, so a cut is
161,333⅓ samples long. `writer.endSession(atSourceTime:)` at the end of the cut kept 161,333 samples, which is ⅓ sample short.
The composition then held a 1/96000 s gap after each rendered cut. The passthrough export stores edits in whole
1/600 s movie ticks, rounded the sound edit down to 3024 ticks, and every later cut's sound came 53 samples (one tick)
early. CutVerifier refused the file (-106, -160, -213 samples).

- `renderSegment` ends the writer session at the cut's end rounded up to the next sample of the output sound.
  `Renderer.trimmed` keeps the sample the end falls in (rounded up, not to the nearest).
- `TimelapseBaker.write` does the same for its silence (10 pictures at 30 fps are 10,666⅔ samples at 32 kHz). The cache
  key moved to `v2`, so clips made by build 90 are made again.
- Cuts whose length is a whole number of samples (30 fps with 44.1 or 48 kHz, the fixtures) never showed it. Any
  conformed join with a cut that ends between samples did (24 fps or 29.97 fps footage with 44.1 or 32 kHz).
- Tests: `TimelapseTests.testTimelapseAmongTheAppSamplesVerifies` (the app's samples, failed with -106 before the fix) and
  `testTimelapseBetweenCutsWithSoundVerifiesWithTheAppsOptions` (fixtures, app export options).

## Layers inside a timelapse are not snapped (2026-11-28, `EditProject.setTimelapse`, `TimelapseTests`)

`setTimelapse` moves subtitles and overlay starts with the footage they sit on, then snapped every time to a frame of the
timeline. Inside a timelapse one timeline frame is `interval` seconds of footage (1 s at 1 s · 30 fps), so the snap lost up to
half of that for good: "Remove timelapse" put a subtitle back 0.31 s and an overlay 0.61 s late (UI test
`testTimelapseMovesLayersAndRemoveRestoresThem`). Now a time that lands inside the timelapse keeps its exact value, footage in
1/600 s over `interval.value × fps` as its timescale, and only times outside it are snapped. Removing maps it back exactly
(`testRemovingTheTimelapsePutsLayersBackWithAnOverlayPastTheEnd`). Undo was never affected (it restores a snapshot).

## Timelapse writing: two passes, one run of decoding (2026-11-28, `TimelapseBaker.write`, `writePictures`, `addSilence`)

The owner's iPhone stopped at 42 % making 30 s at 0.5 s · 24 fps, then failed; a second try did nothing. Reproduced on the
Mac: the one-pass writer stopped for good at picture 27 of 60 (1080p 10-bit HEVC, 44.1 kHz) and at 41 after offering more
silence while waiting. It took pictures and silence from one loop, and the writer held a picture back for sound that the loop
only gave with the next picture. Without a sound track the same footage finished every time.

- **Two passes.** `writePictures` writes the pictures alone; when the footage has sound, `addSilence` copies them unchanged
  into the made clip with silence in the footage's sound format beside them, each track fed on its own queue whenever the
  writer asks (`requestMediaDataWhenReady`). The session still ends on the sample the last picture ends in (section above).
- **No wait forever.** A picture input that takes nothing for 30 s throws "stopped at picture N of M" instead of waiting.
- **One run of decoding.** A re-encoded timelapse whose interval is at most two key frame gaps (`FrameGrid.syncTimes`) reads
  the footage from the first time to the last once, in order (`inOneRun`); a reset per picture decoded from the key frame
  before each one, the same stretch again and again. 30 s of 10-bit HEVC at 0.5 s · 24 fps: about 25 s → 1.7 s on the Mac
  (load about 40). Longer intervals still read one sliver per picture.
- Test: `testLongReencodedTimelapseWithSoundDoesNotStall` (`Tests/Fixtures/timelapse/hdr10-44k-30s.mov`, kept out of the
  UI tests' album).

The app side: a failed or stopped timelapse was remembered for the session (`EditorModel.timelapseFailed`), so applying it
again only shortened the timeline and played the footage. Applying again, or "Try again" in the failure alert, now clears that
and makes it again; the alert also offers "Send the log" (`SendLogButton`, `AppLog.makeShareFile`, also on the export failure
screen and in Settings). The log line `TIMELAPSE FAILED` has the cut, how far it got and the error's domain and code.

## Project format 7: unknown data is kept (2026-11-29, `ProjectJSON.swift`, `EditProject`, `ProjectFormatTests`)

Prepared for merging FINALiER's features later: a project written by a newer or a merged build must survive being opened
and saved here.

- **Unknown keys** of the project, of a cut and of a sound are read into `extra` (`UnknownKeys.read`, values as
  `ProjectJSON`) and written back by the custom `encode(to:)`. A `transitionStyle`, `timelapse` or sound `kind` whose
  value this build does not know is kept as raw JSON the same way and plays as the plain thing (a hard cut, the footage,
  what the sound looks like); a value chosen here replaces the kept one.
- **`minReaderVersion`**: `EditProject.decode` refuses a file only when `minReaderVersion` (or `version`, for files
  without it) is above `currentVersion`. A newer build that only adds optional fields keeps `minReaderVersion` at 7 and
  this build opens it; the file keeps its own `version`. `migrate` brings older files to 7.
- **`Cut.effects: [CutEffect]`** (`id`, `kind`, `params`): the place for anything applied to a cut that has no field of
  its own. An effect of an unknown kind is kept and not drawn. Effects follow the cut through a split and are part of
  `hasSameSettings`. The first kind is `"look"` (`CutLook`, read with `Cut.look`).
- **`AudioClip.kind`** (`music`, `effect`, `videoSound`; nil in older files, then `resolvedKind` works it out) and three
  sound lanes (`EditProject.audioLanes`): music, a video's sound and a sound effect can play at one time.

## Colour looks are baked like timelapses (2026-11-29, `Look.swift`, `LookTests`)

A look is a 3D table (`.cubebin`, the format of BOKKI Cam's `CubeLUTBinary`; the 28 files are in
`App/Sources/Resources/Looks`, see its README). `LookGrader` applies it with `CIColorCubeWithColorSpace` in sRGB
coordinates, extrapolating past 1 (HDR highlights), and mixes it with the original by `CutLook.intensity` in Core
Image's linear working space (half strength of 0.9 and 0.1 is 0.665, not 0.5: `testGradingAStill`). Strength 0 is no look.

The plan was a custom video compositor in every re-encode path and in the preview. What was built instead is the
timelapse pattern, which touches none of those paths:

- `LookBaker.bake` re-encodes the cut's range once through `Renderer.renderSegment(transformVideo:)` (each decoded
  frame goes through `LookGrader.graded(CMSampleBuffer)`, a new buffer with the frame's colour tags and times; 1.25×
  bitrate because the clip may be encoded once more for a speed change or a transition) into the caches folder
  (`BOKKI-look`, name = hash of source, range, look, strength, adjust; `prune` deletes files unused for 3 days).
- `LookBaker.substitute` (called in `DissolvePlan.prepare` after `TimelapseBaker.substitute`) replaces each segment that
  has a look with an ordinary segment of the made clip. Everything after that (copying, speed, dissolves, overlays, the
  verification) sees a plain clip, so nothing else changed and SSIM verification still runs. A timelapse cut's look is
  baked over the made timelapse.
- `editPlan` does not merge neighbours whose looks differ; a cut with a look has `needsRender`, the others stay copies
  (`testExportWithALookOnOneCutVerifiesAndOnlyThatCutChangesColour`).
- The editor's preview plays the same made clip (`EditorModel.ensureLooks`, `lookTrack`), so preview and export share
  one file when the cut's range is the same. A timelapse cut shows its look only after saving.

Limits: BOKKI Filter's formula looks, input correction, face protection and finishing are not here, so the colour is
close to, not the same as, BOKKI Filter. `FinalierExport` notes that looks are not sent.

**A split or shortened cut reuses the clip** (same day, `LookBaker.find`, `testAPieceOfAMadeCutIsFoundInsideItsClip`).
The first version baked a clip per exact range, so "filter, then split" made both pieces again (seen on the simulator:
the "필터 입히는 중…" card came back after every split of a 30 s cut). `bake` now writes what the clip holds beside it
(`look-<hash>.json`: source, look, strength, adjust, range), and `find` returns the clip made for the range or one made
for a longer range around it, with the offset of the wanted range in it (`MadeLook`). `substitute` and the editor
(`EditorModel.madeLook`, `lookTrack`) ask `find` first. A piece inside a made clip starts in the middle of that clip's
group of pictures, so the export re-encodes its start a second time (the usual smart-render head). Making a cut longer
than its made clip, or changing the look or strength, still bakes again.

**The made clip's end** (same day, `LookBaker.substitute`, `testALookOnFootageWithAnOddClockExports`). The first save
of a filtered cut on the simulator failed with "A cut isn't on a frame boundary (look-….mov)": the footage counts in
1/12288 s, the made movie in 1/32000 s (its sound's rate), so the made track ended 7 µs after the cut's end and
`requireFrameAligned` saw an end that was neither a frame nor the clip's end. The fixtures count in 1/600 s and never
showed it. `substitute` now takes the clip's own end when the wanted end is within 1 ms of it. The test rewrites
`A1.mov` on a 12288-tick clock with uneven steps; without the fix it fails (on the Mac the export's error came out as a
file-removal error, not the frame-boundary text the app showed; why the texts differ was not looked into).

**Pictures lost on the simulator, not on the Mac** (same day, `testTheSampleClipKeepsEveryPictureWhenBaked`). Re-encoded
results made on BOKKI-Editor-rows have about half the pictures of their source (the 24 fps samples: 726 → 389 in an
export from 11-22 on, and a look baked from that 389 → 205). On the Mac the same sample baked or plainly re-encoded keeps
121 of 121. Not looked into further: whether a phone does it is test.md K3.

## Fixes taken from BOKKI Encoder (2026-11-29, `EncoderPortTests`)

`../bokki-encoder-kit` has had one commit since the merge and the editor builds with it; what is newer lives in the
BOKKI Encoder app (`~/Documents/taption_encoder`, 31 commits after `4157903`, read only). Each candidate was first
written as an engine test here; only what failed here was changed.

| Encoder commit | Here | Result |
|---|---|---|
| `546b1a4` export progress read from the state sequence traps on short exports | `CutExporter.runExport` polls `session.progress` every 0.1 s instead of `states(updateInterval:)` | ported on the Encoder's evidence; not reproduced here (`testExportProgressIsPolledNotReadFromTheStateSequence` passes before and after) |
| `4473680` class: one input left waiting while the other is fed | `DissolvePlan.renderFiller` fed the picture, then the silence; a long empty stretch stopped the writer (120 s timeout in the test). Both are fed at once in a task group | reproduced and fixed (`testALongEmptyStretchWithSoundIsWritten`, 12 s) |
| `7b1e7b9` 29.97 kept exactly | a 600-tick clip exported at 29.97 has uneven frame steps (20/20/20/21 ticks); 2.8 ms worst offset | reproduced and fixed (2026-11-30): making only the pieces exact had not helped, because the saved track still counted in the first clip's 600 ticks. Now `ConformTarget.clock(holding:from:)` gives the encoder input (`VideoEncoderConfig.make`), the piece's movie (`Renderer.renderSegment`) and the saved video track (`CutExporter`) the least common multiple of the source's timescale and the chosen rate's (600 and 29.97 → 30000). Every step is 1001/30000 s; the only other step is at a join, where a cut that is not a whole number of frames ends on its own length (2.0 ms short at a 2 s cut). `testAnExportAt2997FromA600TickClipIsOnTheGrid` |
| `567f473` AAC bitrate outside the encoder's range | `Renderer.audioSettings` asked at least 64 kb/s a channel and `AudioMix.apply` at least 128 kb/s; below about 22 kHz AAC takes less, and the writer failed with "Cannot Encode Media". Now `Renderer.encodableAACBitrate` takes the highest bitrate `AVAudioConverter.applicableEncodeBitRates` allows at or below the request (the Encoder's method) | reproduced and fixed (2026-11-30): an 8 kHz and a 16 kHz mono cut with its volume changed, and music over an 8 kHz video, failed to save before (`testSoundAtLowSampleRatesOrSixChannelsIsReencoded`, `testMusicOverALowSampleRateVideoIsMixed`). 22.05 kHz stereo and six channels (mixed down to two) saved before and after |
| `638d585` picture cut short while the sound is full length | the cause (the VLC path taking pictures at the playback clock) is not in the editor; the verifier compares each piece's shown frame count with the source's, so a short picture is refused, not saved | not applicable; no test |
| odd nominal frame rates | 25, 23.976, 59.94 and 15 fps clips with a dissolve and a 2x cut | not reproduced: all save and verify (`testOddFrameRatesRenderAndVerify`) |

VLC, FFmpeg, AVI, import, ads and analytics commits do not apply (the editor has none of those paths).

## Sound layers are converted to the mix rate first (2026-11-29, `AudioMix.apply`, `AudioMix.convert`, `AudioMixTests`)

Found by hand on the simulator: a 35 s project with music and a file sound effect starting at 20.5 s was refused at export
("differs from the expected mix by 94% around 20 s"). Measured on the Mac with the same files (ffmpeg, independent of the
check): the file's own sound came through exactly, but each layer whose sample rate differed from the file's was placed off
the plan by the audio mix's own rate conversion: 44.1 kHz layers on the app's 32 kHz export of the sample videos 12.7 ms
late, on a 48 kHz iPhone video 3.75 ms early. The check allows 8 ms but fits a layer's placement only at a whole second of
it, so a sound effect (under a second) was compared unfitted and failed even at 3.75 ms.

- `apply` now decodes a layer whose rate differs from the mix's to stereo float at the mix rate (`convert`, read the way
  `verify` reads a layer) into a temporary CAF, and mixes that. Both bases then place the layers within 0.02 ms (ffmpeg).
  The converted assets are held until the mix is read: a composition does not keep its sources alive (-11800/-12780).
- `verify` fits a layer's placement at the second that holds most of it, also when the layer covers only part of it.
- Mixing at 48 kHz instead was tried and made it worse (19 ms early): the offset comes from converting inside the mix.
- `testAShortEffectAtAnotherSampleRateLandsOnTimeAndVerifies` lays the built-in ding, converted to 32 and 48 kHz, on a
  44.1 kHz export. The older tests passed because their layers matched the file's rate.

## A look is drawn one picture at a time, from a buffer pool (2026-11-30, `LookGrader.graded`, iPhone 11 Pro)

Found on a device. A 60 s 4K cut with a look on an iPhone 11 Pro (iOS 27.2.1, 4 GB): making the clip gave memory warnings
within seconds, the app's free memory fell from 2076 MB to 205–730 MB, and after 48–103 s the media services were reset
under the app (`AVFoundationErrorDomain -11819`, once `-11800` with OSStatus `!con`). The preview said the filter could not
be shown and the save failed with the same error. Three runs before the fix: two failed, one made the clip in 49.8 s.

The cause is in `LookGrader.graded(_: CMSampleBuffer)`. The pump (`Renderer.pump`) draws many pictures in one pass of
its `requestMediaDataWhenReady` loop. Core Image's objects (`CIImage`, `CIFilter`, the render task) are autoreleased and
each keeps its picture, so they piled up until the pass ended; and every picture was drawn into a newly created
`CVPixelBuffer`. Now each picture is drawn inside its own `autoreleasepool`, into a buffer from a `CVPixelBufferPool`
(made once per size and pixel format; the encoder hands buffers back).

After the fix, the same film on the same phone, twice (two looks): no memory warning at all, the clip made in 46.2 s and
41.2 s, the save verified, 1816 pictures as planned (`ffprobe -count_frames` on the file pulled from the phone).
`LookTests` 9/9 on the Mac. There is no test that fails without the fix: the Mac never ran short of memory.

The app side (`EditorModel.export`): a save started while the preview is still making a look clip now waits for that
clip instead of making the same clip beside it (before, the save spent 50 s making a second copy of the same 4K clip).

## A failed append ends every input of a writer (2026-11-30, `Renderer.pump`, `PumpLanes`, `FillerWaits`, `TimelapseBaker`)

Once an `AVAssetWriter` has failed it never calls the `requestMediaDataWhenReady` block of any input again. The pumps
ended only the input whose append failed, so the other input (the sound beside a picture, or the picture beside a
silence) waited forever: the render neither finished nor threw. A look clip that was neither "made" nor "LOOK FAILED"
for minutes on the simulator matches this, and a save started meanwhile waited on it (`EditorModel.export`).

- `Renderer.pump`: a failed append ends every input (`PumpLanes`, each leaves the group once, under a lock); the caller
  reads the writer's error as before. The dissolve filler (`FillerWaits`) and the timelapse writer do the same.
- An input ended from another queue leaves only when its own block is not running (`enter`/`exit` around the block):
  otherwise the pump could return while that queue was still appending, and the caller's `cancelWriting` or
  `finishWriting` would meet an append in flight.
- `EditorModel.export` waits for the preview's look run only while it makes progress (a clip finished, or bytes added to
  a `making-*.mov`, `LookBaker.bytesBeingMade`, checked every 5 s): after `lookWaitLimit` (300 s) without progress it
  stops the run (`stopLooksForSave`) and the save makes the clips itself. The sheet says "먼저 필터를 입히는 중" while it
  waits. After the save, `ensureLooks` opens a clip it had given up on once the cache holds it.
- A look run that was stopped and replaced no longer clears the newer run's `making` flag or shows a failure for itself
  (`EditorModel.ensureLooks`, `LookState.run`).

`PumpFailureTests` makes the writer fail at the 20th picture (a picture back at time zero) and checks that the pump
returns. It passed on the old pump as well (2026-12-01, Mac): there the failed writer still asked the sound input once
more, so the hang this guards against was not reproduced, and the stalled look clips on the simulator are more likely a
slow bake under load (8.3 s quiet, 195 s and more at load 160–620; `docs/TESTING.md`). The change stays as a guard.

## Sound read at another rate is converted by the stream, not by the reader (2026-12-01, `CutVerifier.PCMStream`, iPhone 11 Pro)

Found on the iPhone 11 Pro (iOS 27.2.1, test.md 2-5): 48 kHz stereo music over a 10 s 8 kHz mono video was refused at every
save ("differs from the expected mix by 105–260%"); the Mac mixed and verified the same files (pulled from the phone) at 2.2%.
The phone's mix kept the video's own sound exactly; the music in it was in place for 0.23 s, then 1.06 ms off, then drifting
about 80 ppm. Reading the same 48 kHz file at 8 kHz with `AVAssetReaderTrackOutput` on the phone (`-srccheck <file> <rate>`,
Debug) showed why: buffers of 682, 171, 342, 171, 512… frames, a 0.9 ms jump at 0.08 s, steady drift after it, and 80,015
frames for 10 s. The reader's own rate conversion is not sample accurate on iOS; `AudioMix.convert` (layers at another rate) and
the check (everything read at 48 kHz) both went through it.

`PCMStream` now asks the reader only to decode (the settings without `AVSampleRateKey`, so the track's own rate), and when the
rate asked for differs it converts with one `AVAudioConverter` (mastering quality) run over the whole stream. On the Mac a
440 Hz tone read 48→8, 8→48 and 44.1→48 kHz now has the exact frame count and stays within 0.013 ms of its own clock
(`testSoundReadAtAnotherRateKeepsItsTiming`); on the phone the same music-over-8 kHz save verified 2/2 (worst second 9.5%,
6.7%). `testLongMusicOverAnEightKilohertzVideo` keeps the device's shape (music running past the end) on the Mac.

A first guess, that the audio mix made a mono track 3 dB louder on iOS, was ffmpeg's own stereo-to-mono downmix in the
analysis (it sums the two channels at -3 dB): read channel by channel, the phone's mix kept the video's sound at exactly its
level. Nothing was changed for it.

## A copied key frame is taken by its read, not by its time (2026-12-02, `TimelapseBaker.writePictures`, `TimelapseTests`)

The owner's iPhone (build 94) failed a 5 s · 24 fps timelapse of a 5.04 s sample cut with "Cannot Open"
(AVFoundationErrorDomain -11829 ← -12848); 1 s and 0.5 s on the same cut worked. At 5 s the one picture sits on the
key frame at 0, so the cut takes the lossless path (copy the key frame). Copied samples carry the time stored in the
file, and the app's sample mp4s store their first picture at 2/24 s and show it at 0 through the edit list (the decoded
path hands out 0, the passthrough path 0.083). The copy looked for 0, matched nothing, wrote no picture, and adding the
silence then opened an empty file: hence "Cannot Open". The composition's segments do not show that offset (source
start 0 for both), so no time is corrected: a sliver read starts at the key frame it asks for, and the copy now takes the
first sync sample of each read. `write` also returns 0 before the sound pass when no picture was written, so such a case
says "0 pictures instead of 1" instead of "Cannot Open". `testOneKeyFrameCopyFromAnMp4WithAnEditListIsMade` bakes all six
samples at 5 s (before the fix the same bake failed with -11829 on every sample checked). Every interval of 5 s or more over a short cut from these samples took
this path.


## 2026-12-03: the ends of a lane piece trim at once

Owner: a subtitle's length could not be changed (overlay and music too). All three share `EditorModel.laneTouchBegan`.

- A handle waited for half a second of rest. The lane's drag gesture is reported only once the finger moves on a real
  screen, so that move was taken for a scrub. Handles of the selected piece now trim at once, as its middle moves at once
  (the cut strip keeps its own rule: hold, or tap the handle first).
- The end's magnet read the piece from the drag preview, so it looked for points twice as far as the finger. It reads `project`.
- The + pill beside a piece covered the outer half of its handle (`SideInset`, `selectedHandles`).
- `trimSubtitleEdge`: touching SRT subtitles (1/1000 s) overlapped after rounding to 1/600 s and the trim was refused.
- A start pulled past the timeline's beginning shifted the piece (`trimOverlayEdge`, `trimAudioEdge`); it stops there.

Tests: `LayerTrimUITests`, `SubtitleClampTests`.

## 2026-12-04: a sideways-stored first video stands upright; the chosen frame is saved

Owner (iPhone 18 Pro Max, builds 95 to 97): a portrait video opened lying on its side, and Turn did not put it right.

- The preview without a video composition shows the picture by `video.preferredTransform`. `EditorModel` kept that
  transform in a field that only `load()` filled, so videos added to an **empty** edit (the start screen: `insertClips`,
  `addClips`) got the identity and an iPhone portrait video (stored landscape, rotated 90°) lay on its side. `makeItem`
  now takes it from `clipTransforms` of the first kept cut's clip. Export was never affected.
- The frame chosen for an edit (9:16, 1080p, fit or fill, frame rate) lived only in `EditorModel`: closing and opening
  the edit went back to the first video's frame. It is `EditProject.output` (`OutputChoice`, an optional key, format
  stays 7); `outputChanged()` writes it, `init` and `load()` read it, and undo does not take it back (`apply`).
- Undo stops at the first videos (`canUndo`): one step further was the empty start screen, which has no Redo.
- `addClips` recomputes the dissolve frame (`updateDissolveFrame`), as `insertClips` and `load()` did.

Tests: `RotatedVideoUITests` (probe field `frame=`), `CanvasSheetUITests` (probe field `out=`),
`ProjectFormatTests.testTheChosenFrameIsSavedWithTheProject`.

After build 98 (code review, in build 99):
- `outputChanged()` does not save "Small file" in the first video's own frame: that is the export sheet's "send in a
  message", for one file; kept, the edit opened small next time. With a shape chosen it is part of the frame and kept.
- In the first video's own frame a fit left over from an earlier shape is not saved (`project.output` stays nil).
- `addClips` measures the dissolve frame (`updateDissolveFrame(clips:)`) before `perform` builds the preview, as `load()`
  does; it used to run after, so a dissolve already in the edit was previewed in the old frame until the next edit.
- Not changed (checked 2026-12-05): `canUndo` stops at any earlier state with no videos, not only the start. Only the
  start can be one: `removeClip` (model and the clip strip's badge) keeps the last video, and no other edit takes a video
  out of `clips` (`EditProject.removeClip` is the only removal).

Tests: `CanvasSheetUITests.testSmallFileInTheExportSheetIsNotKeptWithTheEdit` (fails with the first change turned off),
`testTurningMatchOffChoosesAFrameAndTheProjectKeepsIt` now picks Fill before going back to matching.
