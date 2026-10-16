# 무손실 스트림 복사 엔진 — Taption Studio 맞춤용 인수인계

BOKKI Editor에서 만들고 실측으로 검증한 엔진입니다. Taption Studio에 이미 있는 동일 기능을 이 기준에 맞춰 점검·수정할 수 있도록 정리했습니다.
(이 문서는 BOKKI 쪽에서만 작성했고, Taption Studio 코드는 수정하지 않았습니다.)

- 구현 위치: `Sources/BOKKICore/Remuxer.swift`, `Verifier.swift`, `MediaInfo.swift`
- 테스트용 CLI: `Sources/bokki-cli/main.swift`
  - `bokki-cli <입력> -o <출력.mov|mp4> [--verify]`
  - `bokki-cli verify <원본> <결과>`
- 요구사항: **재인코딩 없이** 압축 스트림을 그대로 복사, **영상·오디오 싱크가 1프레임은커녕 1틱도 어긋나면 안 됨**

---

## 1. 엔진 구조 (반드시 이렇게)

`AVAssetReader` → `AVAssetWriter`, 양쪽 `outputSettings: nil` (패스스루).

| 항목 | 올바른 방식 |
|---|---|
| Reader output | `AVAssetReaderTrackOutput(track:, outputSettings: nil)`, `alwaysCopiesSampleData = false` |
| Writer input | `AVAssetWriterInput(mediaType:, outputSettings: nil, sourceFormatHint: track 첫 formatDescription)` |
| 영상 회전 | `input.transform = track.preferredTransform` |
| 언어 | `input.extendedLanguageTag = track.extendedLanguageTag` |
| 세션 | `writer.startSession(atSourceTime: .zero)` (시작 오프셋이 있는 원본에서도 안전함을 실측 확인) |
| 복사 대상 | video, audio, (MOV일 때만) metadata 트랙 |

### 함정 1 — 타임스케일 (싱크 어긋남의 실제 원인)
AVAssetWriter는 영상 입력의 기본 타임스케일이 **600**입니다. 29.97fps(`1001/30000`초)처럼 600으로 나누어떨어지지 않는 프레임 간격이 **반올림**됩니다.

실측(수정 전): 영상 PTS 최대 **0.83~1.8ms** 어긋남, A/V 시작 오프셋 **0.33ms** 변동, 영상 시작 1.001s → 1.000s.

수정:
```swift
// 영상 입력에만. 오디오 입력에 설정하면 NSInvalidArgumentException으로 앱이 크래시함.
if type == .video {
    let timescale = try await track.load(.naturalTimeScale)
    if timescale > 0 { input.mediaTimeScale = timescale }
}
// 무비 레벨 타임스케일도 유지 (편집 리스트의 A/V 오프셋 반올림 방지)
let assetDuration = try await asset.load(.duration)
if assetDuration.timescale > 0 { writer.movieTimeScale = assetDuration.timescale }
```
수정 후 8개 조합(4 케이스 × MOV/MP4)에서 PTS 오차 **0**, A/V 오프셋 변동 **0**.

### 함정 2 — 트랙을 하나씩 순서대로 채우면 교착
영상 입력이 오디오를 기다리며(인터리빙) 멈춥니다. 모든 입력에 `requestMediaDataWhenReady`를 걸고 `DispatchGroup`으로 합류시켜야 합니다.
```swift
for pipe in pipes {
    group.enter()
    pipe.input.requestMediaDataWhenReady(on: queue) {
        while pipe.input.isReadyForMoreMediaData {
            guard let s = pipe.output.copyNextSampleBuffer() else { pipe.input.markAsFinished(); group.leave(); return }
            if !pipe.input.append(s) { pipe.input.markAsFinished(); group.leave(); return }
        }
    }
}
```
취소는 `withTaskCancellationHandler { … } onCancel: { reader.cancelReading() }`, 이후 `writer.cancelWriting()` + 출력 삭제.

### 함정 3 — 메타데이터
- `writer.metadata = try await asset.load(.metadata)`는 **MOV 출력에서만**. MP4에는 QuickTime `mdta` 항목이 안 들어가므로 빠짐(문서화할 것).
- 실제 iPhone 방식(`mdta`: creationdate, make, model, location.ISO6709, software) 5종 **전부 보존** 확인.
- 주의: ffmpeg `-movflags use_metadata_tags`로 만든 테스트 파일은 AVFoundation이 `itsk`로 읽어 **iPhone 원본과 다르게 동작**함. 테스트 파일은 AVFoundation으로 `AVMutableMetadataItem(identifier: .quickTimeMetadata…)`를 써서 만들 것.
- 컨테이너 안의 `mvhd` 생성 시각은 변환 시각으로 바뀜(촬영 시각은 `creationdate` 메타데이터에 남음). Finder 날짜는 후처리로 원본과 동일하게 복사:
```swift
let attrs = try? FileManager.default.attributesOfItem(atPath: source.path)
// .creationDate / .modificationDate 를 destination 에 setAttributes
```

### 사전 검사 (사용자 메시지 품질)
원본 읽기 불가 / 출력 파일 이미 존재 / 원본=출력 경로 / `asset.load(.tracks)` 실패(영상 아님·쓰다 만 파일) 를 각각 구분해 오류를 던질 것.

---

## 2. 검증 방법 (엔진이 스스로 증명하도록)

원본과 결과를 각각 패스스루로 다시 읽어 **트랙별로** 비교합니다.

1. **패킷 단위**로 비교한다. 버퍼 단위 비교는 오탐: AVAssetWriter가 AAC 패킷을 더 큰 청크로 다시 묶어서 원본 183버퍼 → 결과 11버퍼가 됨. `CMSampleBufferGetNumSamples`와 `CMSampleBufferGetSampleSizeArray`로 패킷 단위로 풀어서 본다.
2. **데이터**: 페이로드 바이트 SHA-256 + 패킷 크기 시퀀스 SHA-256.
3. **타이밍**: 패킷별 PTS / DTS / duration을 `CMTimeCompare == 0`으로 **정확한 유리수 비교**(초 단위 `Double` 비교 금지). 오디오는 타이밍 엔트리 1개가 여러 패킷을 덮을 수 있으므로 `pts + i × duration`으로 풀어서 비교.
4. **편집 리스트**: `track.segments`의 source/target 시작·길이·isEmpty 비교.
5. **A/V 재생 시작 오프셋**: 각 트랙의 "첫 샘플이 실제로 재생되는 위치"를 편집 리스트로 매핑해 `오디오 − 영상` 비교.
   `target.start + max(minPTS − source.start, 0)` (첫 non-empty segment 기준). 편집 리스트로 표현된 시프트와 PTS로 표현된 시프트를 같게 취급하려는 것.
6. 독립 교차검증: `ffmpeg -i X -map 0:v:0 -c copy -f md5 -` (영상/오디오 각각) 원본·결과 비교. ffprobe로 `-show_packets` 패킷별 pts/dts/duration과 stream `start_time` 비교.

---

## 3. 실측 결과

모두 합성 영상(ffmpeg + hevc_videotoolbox/h264_videotoolbox)으로 측정했고 **실제 iPhone 원본은 아직 쓰지 않았습니다.**

| 케이스 | MOV | MP4 |
|---|---|---|
| HEVC 1080p 29.97fps + AAC | 완전 일치 | 완전 일치 |
| 오디오가 0.479s 늦게 시작 | A/V 오프셋 +478.667 → +478.667ms | 동일 |
| 영상이 1.001s 늦게 시작 | −1001 → −1001ms | 동일 |
| 영상이 0.234s 늦게 시작 | −233.567 → −233.567ms | 동일 |
| H.264 1080p30 | 데이터 일치 | 데이터 일치 |
| HEVC 4K60 10-bit | 데이터 일치 | 데이터 일치 |
| 오디오 없는 영상 | 데이터 일치 | 데이터 일치 |

음성 테스트(검증기가 잡아내야 하는 것) — 모두 `MISMATCH`:
- 결과 파일 비트 1개 변조
- 오디오 1ms 이동 (편집 구간 불일치로 검출)
- 오디오 정확히 1프레임(33.4ms) 이동 (A/V 오프셋 +12.06ms 어긋남으로 검출)
- 영상 타임스케일 600 반올림(수정 전 버그 재현) (패킷 길이·편집 구간 불일치로 검출)

테스트 영상 생성 예:
```bash
V=(-f lavfi -i "testsrc2=size=1280x720:rate=30000/1001"); A=(-f lavfi -i "sine=frequency=440:sample_rate=48000")
E=(-c:v hevc_videotoolbox -b:v 6M -tag:v hvc1 -c:a aac)
ffmpeg $V $A -t 4 $E a.mov                       # 기준
ffmpeg $V -itsoffset 0.5 $A -t 4 $E b.mov        # 오디오 지연
ffmpeg -itsoffset 1.0 $V $A -t 5 $E c.mov        # 영상 지연
```
(zsh에서는 변수를 배열로 써야 단어 분리됨. 위처럼 `V=( … )`.)

---

## 4. Taption Studio 쪽 점검 체크리스트

- [ ] 영상 입력에 `mediaTimeScale = 원본 naturalTimeScale` 을 설정하는가? (**가장 가능성 높은 싱크 어긋남 원인**, 오디오 입력에는 설정하면 안 됨)
- [ ] `writer.movieTimeScale`을 원본 무비 타임스케일로 유지하는가?
- [ ] 모든 입력을 동시에 펌핑하는가(트랙별 순차 채우기 금지)?
- [ ] `sourceFormatHint`를 주는가? (HDR/색 정보·코덱 설정이 포맷 디스크립션에 실려 감)
- [ ] 영상 `transform`(회전)을 유지하는가?
- [ ] 검증이 버퍼 단위가 아니라 **패킷 단위**인가? 타이밍을 **정확한 유리수**로 비교하는가? 편집 리스트와 A/V 재생 오프셋까지 보는가?
- [ ] 검증기가 실제로 어긋남을 잡는지 음성 테스트(오디오 1프레임 이동 등)를 갖고 있는가?
- [ ] MP4 출력 시 `mdta` 메타데이터가 빠진다는 점을 사용자에게 알리는가?

## 5. 실제 iPhone 18 Pro Max 원본으로 확인한 것 (2026-10-16)

대상: H.264 Baseline 480×360, 30fps(평균 29.97), 회전 -90°, 7초. 스트림 8개 = 영상 1 + AAC 스테레오 1 + **Apple 공간 오디오 `apac` 4채널 1** + `mebx` 타임드 메타데이터 5개.

| 항목 | MOV 출력 | MP4 출력 |
|---|---|---|
| 영상(209프레임)·AAC(329)·apac(327) 데이터·PTS·DTS | 완전 일치 | 완전 일치 |
| 편집 리스트 (영상 4180틱, AAC 4179틱·priming 2112 유지) | 소스와 동일 | - |
| A/V 재생 시작 오프셋 | 0 변화 | 0 변화 |
| `mebx` 5개 트랙 내용(MD5) | **전부 동일** | **트랙 자체가 빠짐** |
| `com.apple.quicktime.*` 메타데이터 5종·회전 -90 | 보존 | 빠짐(회전은 유지) |
| apac 채널 수 | 4채널 유지 | **2채널로 바뀜(사실상 손상)** |

> **결론: iPhone 원본은 MOV 출력만 무손실입니다. MP4는 공간 오디오·타임드 메타데이터를 잃으므로 iPhone 원본에는 쓰지 말 것(또는 경고).**

### 새로 확인된 함정
1. **빈 끝 표시 버퍼**: `AVAssetReaderTrackOutput`은 샘플이 0개인 버퍼(`numSamples == 0`)를 몇 개 더 주고, 마지막 것은 "직전 샘플은 pts에서 끝난다"는 표시입니다(원본 213버퍼 = 209샘플 + 표시 4).
   - 샘플 단위 비교·타이밍 리스트를 만들 때 이 버퍼를 **제외**하지 않으면 마지막 프레임 판정이 틀어집니다.
   - writer는 이 표시를 따라 마지막 프레임을 재생 끝에 맞춰 자릅니다. `endSession`을 지정하거나 표시 버퍼를 건너뛰어도 바뀌지 않았습니다(시험 후 되돌림).
2. **마지막 프레임 길이가 1틱 다를 수 있음**: 원본 20틱 → 결과 19틱(1.667ms). 편집 리스트(재생 끝)는 동일하고 **재생 끝 이후 구간만** 다릅니다. 가변 프레임레이트 영상에서는 반대로 +33ms 길어진 경우도 있었습니다.
   - 검증기는 "소스·결과 양쪽의 마지막 패킷 끝이 모두 재생 끝 이후일 때만" 이 차이를 **참고(통과)**로 분류하고, 재생 구간 안쪽의 길이 차이·PTS·DTS 차이는 모두 실패로 처리합니다.
3. **재생 구간 밖의 꼬리 패킷은 AVFoundation이 아예 읽어 주지 않음**: 이 파일에서 apac은 컨테이너에 329개였지만 리더는 327개만 줍니다(뒤 2개 = 편집 리스트 이후 42.7ms, 재생 구간과 겹치지 않음). ffmpeg도 같은 327개를 읽습니다. 검증기는 이를 볼 수 없으니, 컨테이너의 `stsz`를 직접 파싱하는 교차 확인이 필요하면 `stsz.py`/`elst.py` 방식을 쓰세요(박스 경로가 달라 `trak` 단위로 모아야 함).
4. **`ffprobe`의 `nb_frames`는 샘플 수가 아니라 헤더 값**: 패킷 수는 `-show_packets`로 세야 합니다.

### 실제 iPhone 18 Pro Max 4K60 HDR(Dolby Vision) 원본 (`IMG_2789.MOV`, 44.3MB, 6.87초)

HEVC Main 10 · 3840×2160 · 평균 59.94fps · HLG(arib-std-b67)/BT.2020 · AAC 스테레오 · `mebx` 6개 · 시네마틱 비디오 플래그 · GPS. 영상 412패킷(DTS=PTS), 오디오 325패킷.

| 항목 | MOV 출력 | MP4 출력 |
|---|---|---|
| 영상·오디오 데이터·PTS·DTS·편집 리스트 | 완전 일치 | 완전 일치 |
| A/V 재생 시작 오프셋 | 0 변화 | 0 변화 |
| 영상/오디오 패킷 MD5 (ffmpeg 독립 측정) | 동일 | 동일 |
| HDR 색 태그(10-bit, tv range, BT.2020, HLG) | 동일 | 동일 |
| **Dolby Vision `dvvC`**(프로파일 8.4), `hvcC`, `amve` | **바이트 동일** | `dvvC`·`hvcC`·`amve` 동일 (`colr`은 nclc→nclx, `fiel`/`chrm` 추가) |
| `mebx` 6개 트랙 | 전부 동일 | 빠짐 |
| `com.apple.quicktime.*` (GPS·기종·시네마틱 플래그 등) | 전부 동일 | 빠짐(0개) |
| 마지막 프레임 길이 | -1.667ms (재생 끝 이후, 참고) | 동일 |

변환+검증 0.26초(MOV). Dolby Vision RPU는 샘플 안에 들어 있어 샘플 바이트 일치로 함께 보존됨.

### 장시간·다양한 구조 (합성 영상)
| 케이스 | 결과 |
|---|---|
| HEVC B프레임 20s (DTS≠PTS 359/599) | 완전 일치 (MOV/MP4) |
| H.264 B프레임 20s (DTS≠PTS 567/599) | 완전 일치 (MOV/MP4) |
| 가변 프레임레이트 20s (703패킷) | 일치 + 마지막 프레임 길이 참고 (MOV/MP4) |
| **30분** 720p29.97 HEVC + AAC (영상 53,946 / 오디오 84,376 패킷) | **PTS·DTS·길이 전부 일치, 누적 드리프트 0**, 변환+검증 6.3초, 최대 메모리 45MB |
| 음성: 오디오 1프레임 이동 / 타임스케일 600 반올림 | 둘 다 `MISMATCH` |

## 6. 아직 검증하지 못한 것 (그쪽에서 이미 다뤘다면 알려 주세요)

- ProRes, Apple Log (HEVC 4K60 HDR/Dolby Vision은 위에서 확인 완료)
- 시네마틱 모드 *촬영본*(위 파일은 플래그만 있고 보조 트랙 구조는 일반 영상과 같음), 공간 비디오(MV-HEVC), 슬로모션(가변 속도 편집 리스트), 타임랩스
- Live Photo의 `.MOV`(스틸 메타데이터 트랙), PQ(HDR10) 색 태그
- 수 GB 이상의 큰 파일, 촬영 중 앱 전환 등으로 끊긴 영상
