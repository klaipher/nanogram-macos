#ifndef MEDIA_DECODE_FFMPEG_H
#define MEDIA_DECODE_FFMPEG_H

#include "MediaDecodeTiming.h"
#include <stdbool.h>
#include <stdint.h>
#include <CoreVideo/CoreVideo.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MDDecoder MDDecoder;
typedef void (*MDOutputRelease)(void *context, uint32_t surface);

enum {
    MDDecodeFrame = 1,
    MDDecodeEnd = 0,
    MDDecodeError = -1,
    MDDecodeBackpressure = -2
};

typedef struct {
    int32_t width;
    int32_t height;
    int64_t duration;
    int32_t durationTimescale;
    int32_t sampleRate;
    int32_t channels;
    double rotationRadians;
    double sampleAspectRatio;
    double transformA;
    double transformB;
    double transformC;
    double transformD;
    double transformTX;
    double transformTY;
    double frameRate;
} MDMediaInfo;

typedef struct {
    CVPixelBufferRef pixelBuffer;
    const uint8_t *audioBytes;
    int32_t audioByteCount;
    int32_t audioFormat;
    int32_t sampleCount;
    int32_t sampleRate;
    int32_t channels;
    int64_t pts;
    int64_t duration;
    int32_t timescale;
    int32_t colorMatrix;
    int32_t colorPrimaries;
    int32_t transferFunction;
    bool fullRange;
    bool hardwareAccelerated;
    int32_t durationTimescale;
    uint32_t durationFlags;
    bool explicitDuration;
    void *budgetContext;
    uint32_t budgetSurface;
    MDOutputRelease releaseOutput;
} MDDecodedFrame;

typedef struct {
    int32_t opusComplexity;
    bool opusBandwidthExtension;
    // Scrub preview: hardware only for H.264/HEVC of at least 1920 on the long side, and libdav1d stays on one thread.
    bool scrubPreview;
    // libdav1d threads for software AV1 playback video: at most softwareThreads (and 8), only for streams of at least
    // softwareThreadsMinimumPixels. 0 and 1 keep a single thread (tests, lab).
    int32_t softwareThreads;
    int32_t softwareThreadsMinimumPixels;
} MDPlaybackOptions;

// libdav1d threads for a playback video stream of this size: 1 unless libdav1d decodes at least minimumPixels, then min(maximum, 8).
int32_t MDSoftwareVideoThreads(bool libdav1d, int32_t width, int32_t height, int32_t maximum, int32_t minimumPixels);
// Scrub previews open VideoToolbox only for "h264" and "hevc" (FFmpeg codec names) with long side >= 1920: smaller clips and
// single-frame decodes cost less in software than a hardware session, and AV1 first frames are faster in dav1d.
bool MDScrubPreviewUsesHardware(const char *codecName, int32_t width, int32_t height);
// Threads the decoder opened with (1 when not multi-threaded).
int32_t MDDecoderThreadCount(const MDDecoder *decoder);

typedef int32_t (*MDInputRead)(void *context, int64_t offset, uint8_t *destination, int32_t count);
typedef bool (*MDThumbnailReserve)(void *context, int64_t bytes);
typedef bool (*MDWorkingReserve)(void *context, int64_t bytes);
typedef bool (*MDOutputReserve)(void *context, uint32_t surface, int64_t bytes);
typedef void (*MDExecutionCallback)(void *context);
bool MDDecoderLastOpenHadNoTrack(void);
int64_t MDDecoderReservingOutputBytes(void);
CVPixelBufferRef MDDecoderPrewarm(void);
MDDecoder *MDDecoderOpen(int fd, bool video, bool hardware);
MDDecoder *MDDecoderOpenWithOptions(int fd, bool video, bool hardware, bool ignoreEditList);
MDDecoder *MDDecoderOpenThumbnailInput(void *context, int64_t size, MDInputRead read);
MDDecoder *MDDecoderOpenThumbnailInputWithBudget(void *context, int64_t size, MDInputRead read, MDThumbnailReserve reserve);
MDDecoder *MDDecoderOpenInput(void *context, int64_t size, MDInputRead read, bool video, bool hardware);
MDDecoder *MDDecoderOpenInputWithOptions(void *context, int64_t size, MDInputRead read, bool video, bool hardware, bool ignoreEditList);
MDDecoder *MDDecoderOpenScoped(int fd, bool video, bool hardware, void *context, MDExecutionCallback enter, MDExecutionCallback leave);
MDDecoder *MDDecoderOpenInputScoped(void *context, int64_t size, MDInputRead read, bool video, bool hardware, void *executionContext, MDExecutionCallback enter, MDExecutionCallback leave);
MDDecoder *MDDecoderOpenScopedWithOptions(int fd, bool video, bool hardware, bool ignoreEditList, void *context, MDExecutionCallback enter, MDExecutionCallback leave);
MDDecoder *MDDecoderOpenInputScopedWithOptions(void *context, int64_t size, MDInputRead read, bool video, bool hardware, bool ignoreEditList, void *executionContext, MDExecutionCallback enter, MDExecutionCallback leave);
MDDecoder *MDDecoderOpenWithBudget(int fd, bool video, bool hardware, bool ignoreEditList, void *context, MDWorkingReserve reserve);
MDDecoder *MDDecoderOpenInputWithBudget(void *input, int64_t size, MDInputRead read, bool video, bool hardware, bool ignoreEditList, void *context, MDWorkingReserve reserve);
MDDecoder *MDDecoderOpenPlaybackWithBudget(int fd, bool video, bool hardware, bool ignoreEditList, MDPlaybackOptions playback, void *context, MDWorkingReserve reserve);
MDDecoder *MDDecoderOpenPlaybackInputWithBudget(void *input, int64_t size, MDInputRead read, bool video, bool hardware, bool ignoreEditList, MDPlaybackOptions playback, void *context, MDWorkingReserve reserve);
void MDDecoderSetOutputBudget(MDDecoder *decoder, void *context, MDOutputReserve reserve, MDOutputRelease release);
void MDDecoderReclaimMemory(void);
int64_t MDDecoderResidentBytes(void);
MDMediaInfo MDDecoderGetInfo(const MDDecoder *decoder);
int32_t MDDecoderRead(MDDecoder *decoder, MDDecodedFrame *frame);
bool MDDecoderSeek(MDDecoder *decoder, int64_t value, int32_t timescale);
void MDDecodedFrameRelease(MDDecodedFrame *frame);
void MDDecoderClose(MDDecoder *decoder);

#ifdef __cplusplus
}
#endif

#endif
