#pragma once

#include "api/audio_codecs/audio_decoder_factory.h"
#include "api/audio/audio_mixer.h"
#include "api/scoped_refptr.h"
#include <array>
#include <functional>
#include <optional>
#if CALLS_REMOTE_AUDIO_LAB
#include <xpc/xpc.h>
#endif

namespace calls::audio {

constexpr uint64_t audioWireVersion = 2;
constexpr size_t maximumPacketBytes = 65536;
constexpr size_t maximumFrames = 5760;
constexpr size_t maximumSamples = maximumFrames * 2;
constexpr uint64_t stallLimitNs = 2000000000;

enum class Operation : uint64_t { inspect = 1, decode, fec, plc, reset };

constexpr int pendingErrorCode = -10001;
constexpr int unavailableErrorCode = -10002;
static_assert(pendingErrorCode != unavailableErrorCode && pendingErrorCode < -2 && unavailableErrorCode < -2);

constexpr const char *generatePlcTrial = "WebRTC-Audio-OpusGeneratePlc";
constexpr const char *previousDurationTrial = "WebRTC-Audio-OpusPlcUsePrevDecodedSamples";

struct DecoderTrials {
    bool generatePlc = false;
    bool previousDuration = false;
};

struct Result {
    bool connected = false;
    bool pending = false;
    bool attributed = false;
    bool stalled = false;
    std::optional<std::array<unsigned char, 32>> failedPayload;
    int duration = -1;
    int redundantDuration = -1;
    bool fec = false;
    int count = -1;
    webrtc::AudioDecoder::SpeechType speech = webrtc::AudioDecoder::kSpeech;
    std::array<int16_t, maximumSamples> pcm{};
};

class Transport {
public:
    virtual ~Transport() = default;
    virtual bool ready() { return perform(Operation::inspect, nullptr, 0, 0).connected; }
    virtual Result perform(Operation operation, const uint8_t *bytes, size_t size, size_t requested) = 0;
};

using TransportFactory = std::function<std::unique_ptr<Transport>()>;
void quarantine(const std::array<unsigned char, 32> &value);
bool enabled();
webrtc::scoped_refptr<webrtc::AudioMixer> makeMixer();
std::unique_ptr<Transport> makeXpcTransport(int channels, DecoderTrials trials = {});
std::unique_ptr<webrtc::AudioDecoder> makeProxy(int channels, TransportFactory factory = {}, DecoderTrials trials = {});
webrtc::scoped_refptr<webrtc::AudioDecoderFactory> wrapFactory(webrtc::scoped_refptr<webrtc::AudioDecoderFactory> factory, bool enable);
#if CALLS_REMOTE_AUDIO_LAB
void setLabFault(int fault);
void setLabEndpoint(xpc_endpoint_t endpoint);
uint64_t labHelperPid();
uint64_t labTimeouts();
int labStartedFault();
bool labRealtimeWorkers();
uint64_t labLatePending();
void resetLabRealtimeWorkers();
bool labPlayoutRealtime();
#endif

}
