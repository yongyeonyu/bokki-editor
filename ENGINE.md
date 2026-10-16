# BOKKICore 엔진 요약 (앱 UI가 붙을 API)

재인코딩 없이 iPhone 원본을 자르고 이어붙이는 엔진입니다. 모든 결과는 `CutVerifier`로 계획 대비 증명할 수 있습니다.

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
