// Compile with the bridge source included so failures can be injected without changing the production ABI.
#include <assert.h>
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>

enum Fault { clean, readFailure, flushFailure, corrupt, ioFailure };
static enum Fault fault;
static int count;
static int read_packet(AVFormatContext *input, AVPacket *packet) {
    int status = av_read_frame(input, packet);
    if (status >= 0 && fault == corrupt && count > 0) packet->flags |= AV_PKT_FLAG_CORRUPT;
    if (status == AVERROR_EOF && fault == readFailure) return AVERROR(EIO);
    if (status == AVERROR_EOF && fault == ioFailure) input->pb->error = AVERROR(EIO);
    return status;
}
static int send_packet(AVCodecContext *decoder, const AVPacket *packet) {
    if (!packet && fault == flushFailure) return AVERROR(EIO);
    return avcodec_send_packet(decoder, packet);
}
#define av_read_frame read_packet
#define avcodec_send_packet send_packet
#include "../Vendor/FFmpegLGPLDecodeBridge/Sources/TaptionFFmpegDecodeBridge.c"

static int video(const TaptionFFmpegDecodeBridgeFrame *f, void *opaque) {
    assert(f->frameIndex == count++);
    return 0;
}
static int audio(const TaptionFFmpegDecodeBridgeAudioFrame *f, void *opaque) {
    count += f->sampleCount;
    return 0;
}

int main(int argc, char **argv) {
    assert(argc == 3);
    char error[512];
    for (fault = clean; fault <= ioFailure; ++fault) {
        int expected = fault == clean ? 0 : TaptionFFmpegDecodeBridgeStatusDecodeFailed;
        count = 0;
        int status = taption_ffmpeg_decode_bridge_decode_video_to_bgra(argv[1], 0, video, NULL, NULL, error, sizeof(error));
        assert(count > 0 && status == expected);
        if (fault == clean) assert(count == 60);
        count = 0;
        status = taption_ffmpeg_decode_bridge_decode_audio_s16(argv[1], audio, NULL, NULL, error, sizeof(error));
        assert(count > 0 && status == expected);
    }
    fault = clean;
    for (int limit = 1; limit <= 60; ++limit) {
        count = 0;
        assert(taption_ffmpeg_decode_bridge_decode_video_to_bgra(argv[1], limit, video, NULL, NULL, error, sizeof(error)) == 0);
        assert(count == limit);
    }
    count = 0;
    assert(taption_ffmpeg_decode_bridge_decode_video_to_bgra(argv[2], 0, video, NULL, NULL, error, sizeof(error)) != 0);
    count = 0;
    assert(taption_ffmpeg_decode_bridge_decode_audio_s16(argv[2], audio, NULL, NULL, error, sizeof(error)) != 0);
    puts("PASS: audio/video EOF, read, drain, corrupt packet, I/O error, 60 frame limits and truncated MOV");
}
