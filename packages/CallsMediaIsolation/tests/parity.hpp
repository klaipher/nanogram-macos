#pragma once

#include "CallsRemoteAudio.hpp"
#include "CallsAudioPlayout.hpp"
#include "api/audio/audio_frame.h"
#include "api/audio_codecs/audio_decoder_factory_template.h"
#include "api/audio_codecs/opus/audio_decoder_opus.h"
#include "api/environment/environment_factory.h"
#include "api/field_trials.h"
#include "api/make_ref_counted.h"
#include "api/neteq/default_neteq_factory.h"
#include "api/neteq/neteq.h"
#include "api/rtp_headers.h"
#include "system_wrappers/include/clock.h"
#include <opus.h>
#include <CommonCrypto/CommonDigest.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <unistd.h>
#include <utility>
#include <vector>

namespace calls::audio::parity {

inline uint64_t wallNow() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

class Lcg {
public:
    explicit Lcg(uint32_t seed) : state_(seed) {}
    uint32_t next() {
        state_ = state_ * 1664525u + 1013904223u;
        return state_;
    }
    double unit() { return double(next() >> 8) / double(1u << 24); }
private:
    uint32_t state_;
};

struct Options {
    int channels = 1;
    int packetMs = 20;
    int packets = 400;
    double loss = 0.15;
    uint32_t seed = 7;
    std::string trials = "WebRTC-Audio-OpusGeneratePlc/Enabled,complexity:5/";
    std::string controlTrials = "WebRTC-Audio-OpusGeneratePlc/Enabled/";
    bool dred = false;
    std::shared_ptr<const std::vector<uint8_t>> weights;
    int ticks = 3000;
};

struct Report {
    bool ran = false;
    std::string failure;
    int decode = 0;
    int fec = 0;
    int plc = 0;
    int plcWithAudio = 0;
    int dred = 0;
    int mismatches = 0;
    int controlCompared = 0;
    int controlDiffers = 0;
    int ticks = 0;
    bool statisticsEqual = false;
    bool plcAudible = false;
    size_t bytes = 0;
    std::string firstMismatch;
    std::string referenceSha;
    std::string helperSha;
};

using ParseResults = std::vector<webrtc::AudioDecoder::ParseResult>;
using DecodeResult = webrtc::AudioDecoder::EncodedAudioFrame::DecodeResult;

inline std::shared_ptr<const std::vector<uint8_t>> weightsFromEnvironment() {
    auto path = getenv("OPUS_DNN_WEIGHTS");
    if (!path || !*path) return nullptr;
    FILE *file = fopen(path, "rb");
    if (!file) return nullptr;
    std::vector<uint8_t> bytes;
    uint8_t chunk[65536];
    size_t read = 0;
    while ((read = fread(chunk, 1, sizeof(chunk), file)) > 0) bytes.insert(bytes.end(), chunk, chunk + read);
    fclose(file);
    if (bytes.empty()) return nullptr;
    return std::make_shared<const std::vector<uint8_t>>(std::move(bytes));
}

class ReferenceFactory : public webrtc::AudioDecoderFactory {
public:
    explicit ReferenceFactory(std::shared_ptr<const std::vector<uint8_t>> weights) : weights_(std::move(weights)), inner_(webrtc::CreateAudioDecoderFactory<webrtc::AudioDecoderOpus>()) {}
    std::vector<webrtc::AudioCodecSpec> GetSupportedDecoders() override { return inner_->GetSupportedDecoders(); }
    bool IsSupportedDecoder(const webrtc::SdpAudioFormat &format) override { return inner_->IsSupportedDecoder(format); }
    using webrtc::AudioDecoderFactory::Create;
    std::unique_ptr<webrtc::AudioDecoder> Create(const webrtc::Environment &env, const webrtc::SdpAudioFormat &format, std::optional<webrtc::AudioCodecPairId> id) override {
        if (weights_) {
            if (auto config = webrtc::AudioDecoderOpus::SdpToConfig(format)) {
                config->dnn_weights = weights_;
                return webrtc::AudioDecoderOpus::MakeAudioDecoder(env, *config);
            }
        }
        return inner_->Create(env, format, id);
    }
private:
    std::shared_ptr<const std::vector<uint8_t>> weights_;
    webrtc::scoped_refptr<webrtc::AudioDecoderFactory> inner_;
};

class ReadyFactory : public webrtc::AudioDecoderFactory {
public:
    explicit ReadyFactory(webrtc::scoped_refptr<webrtc::AudioDecoderFactory> inner) : inner_(std::move(inner)) {}
    std::vector<webrtc::AudioCodecSpec> GetSupportedDecoders() override { return inner_->GetSupportedDecoders(); }
    bool IsSupportedDecoder(const webrtc::SdpAudioFormat &format) override { return inner_->IsSupportedDecoder(format); }
    using webrtc::AudioDecoderFactory::Create;
    std::unique_ptr<webrtc::AudioDecoder> Create(const webrtc::Environment &env, const webrtc::SdpAudioFormat &format, std::optional<webrtc::AudioCodecPairId> id) override {
        auto decoder = inner_->Create(env, format, id);
        if (decoder) {
            auto start = wallNow();
            while (decoder->ErrorCode() != 0 && wallNow() - start < 3 * NSEC_PER_SEC) usleep(1000);
            ready = decoder->ErrorCode() == 0;
        }
        return decoder;
    }
    bool ready = false;
private:
    webrtc::scoped_refptr<webrtc::AudioDecoderFactory> inner_;
};

inline webrtc::SdpAudioFormat opusFormat(int channels) {
    return webrtc::SdpAudioFormat("opus", 48000, 2, {{"stereo", channels == 2 ? "1" : "0"}});
}

inline std::string trialsFor(const std::string &trials, bool dred) {
    return dred ? trials + "WebRTC-Audio-OpusDred/Enabled/" : trials;
}

inline std::optional<webrtc::Environment> environment(const std::string &trials, webrtc::Clock *clock = nullptr) {
    auto values = webrtc::FieldTrials::Create(trials);
    if (!values) return std::nullopt;
    if (clock) return webrtc::CreateEnvironment(clock, std::move(values));
    return webrtc::CreateEnvironment(std::move(values));
}

inline std::vector<std::vector<uint8_t>> encode(const Options &options) {
    int error = OPUS_OK;
    auto encoder = opus_encoder_create(48000, options.channels, OPUS_APPLICATION_VOIP, &error);
    if (!encoder || error != OPUS_OK) return {};
    opus_encoder_ctl(encoder, OPUS_SET_BITRATE((options.dred ? 40000 : 32000) * options.channels));
    opus_encoder_ctl(encoder, OPUS_SET_COMPLEXITY(9));
    opus_encoder_ctl(encoder, OPUS_SET_INBAND_FEC(1));
    opus_encoder_ctl(encoder, OPUS_SET_PACKET_LOSS_PERC(options.dred ? 25 : 15));
    if (options.dred) {
        if (options.weights) opus_encoder_ctl(encoder, OPUS_SET_DNN_BLOB(options.weights->data(), int(options.weights->size())));
        if (opus_encoder_ctl(encoder, OPUS_SET_DRED_DURATION(100)) != OPUS_OK) {
            opus_encoder_destroy(encoder);
            return {};
        }
    }
    const int frame = 48 * options.packetMs;
    std::vector<int16_t> pcm(size_t(frame * options.channels));
    std::vector<std::vector<uint8_t>> packets;
    std::vector<uint8_t> out(4000);
    for (int p = 0; p < options.packets; ++p) {
        for (int i = 0; i < frame; ++i) {
            double t = double(p * frame + i) / 48000.0;
            double pitch = 130 + 50 * std::sin(2 * M_PI * 0.6 * t);
            double voice = std::sin(2 * M_PI * pitch * t) + 0.5 * std::sin(2 * M_PI * 2 * pitch * t) + 0.3 * std::sin(2 * M_PI * 3 * pitch * t);
            double envelope = 0.55 + 0.45 * std::sin(2 * M_PI * 3.1 * t);
            for (int c = 0; c < options.channels; ++c) pcm[size_t(i * options.channels + c)] = int16_t(6500 * voice * envelope * (c ? 0.8 : 1.0));
        }
        int size = opus_encode(encoder, pcm.data(), frame, out.data(), opus_int32(out.size()));
        if (size <= 0) {
            opus_encoder_destroy(encoder);
            return {};
        }
        packets.emplace_back(out.begin(), out.begin() + size);
    }
    opus_encoder_destroy(encoder);
    return packets;
}

inline std::vector<bool> lossMask(const Options &options) {
    std::vector<bool> lost(size_t(options.packets), false);
    Lcg random(options.seed);
    int burst = 0;
    for (int i = 20; i + 1 < options.packets; ++i) {
        if (burst > 0) {
            lost[size_t(i)] = true;
            --burst;
            continue;
        }
        if (random.unit() < options.loss / 2.5) {
            lost[size_t(i)] = true;
            burst = int(random.next() % 4);
        }
    }
    return lost;
}

struct DredSupport {
    bool available = false;
    std::string reason;
};

inline DredSupport dredSupport(const std::shared_ptr<const std::vector<uint8_t>> &weights) {
    int error = OPUS_OK;
    auto probe = opus_dred_decoder_create(&error);
    if (!probe || error != OPUS_OK) return {false, "libopus has no DRED"};
    opus_dred_decoder_destroy(probe);
    Options options;
    options.dred = true;
    options.packets = 70;
    options.weights = weights;
    auto packets = encode(options);
    if (packets.size() != 70) return {false, "the Opus encoder takes no DRED"};
    auto env = environment("WebRTC-Audio-OpusDred/Enabled/");
    if (!env) return {false, "field trials"};
    auto factory = webrtc::make_ref_counted<ReferenceFactory>(weights);
    auto decoder = factory->Create(*env, opusFormat(1), std::nullopt);
    if (!decoder) return {false, "no Opus decoder"};
    std::vector<int16_t> pcm(maximumSamples);
    for (size_t i = 0; i < 60; ++i) {
        auto frames = decoder->ParsePayload(webrtc::Buffer(packets[i].data(), packets[i].size()), uint32_t(i * 960));
        for (auto &frame : frames) if (frame.priority == 0) frame.frame->Decode(std::span<int16_t>(pcm.data(), pcm.size()));
    }
    auto frames = decoder->ParsePayloadWithGap(webrtc::Buffer(packets[63].data(), packets[63].size()), 63 * 960, 2 * 960);
    auto pieces = std::count_if(frames.begin(), frames.end(), [](const auto &frame) { return frame.priority == webrtc::AudioDecoder::kDredPriority; });
    if (!pieces) return {false, weights ? "the in-process decoder rebuilds nothing with this weights blob" : "the in-process decoder rebuilds nothing without a weights blob (set OPUS_DNN_WEIGHTS)"};
    return {true, ""};
}

inline std::string hex(const unsigned char *bytes, size_t size) {
    static const char digits[] = "0123456789abcdef";
    std::string text;
    for (size_t i = 0; i < size; ++i) {
        text.push_back(digits[bytes[i] >> 4]);
        text.push_back(digits[bytes[i] & 15]);
    }
    return text;
}

class Comparison {
public:
    Comparison(Report &report) : report_(report) {
        CC_SHA256_Init(&reference_);
        CC_SHA256_Init(&helper_);
    }
    bool same(const std::string &what, std::span<const int16_t> reference, std::span<const int16_t> helper) {
        CC_SHA256_Update(&reference_, reference.data(), CC_LONG(reference.size_bytes()));
        CC_SHA256_Update(&helper_, helper.data(), CC_LONG(helper.size_bytes()));
        report_.bytes += reference.size_bytes();
        if (reference.size() == helper.size() && std::equal(reference.begin(), reference.end(), helper.begin())) return true;
        mismatch(what, reference, helper);
        return false;
    }
    void mismatch(const std::string &what, std::span<const int16_t> reference = {}, std::span<const int16_t> helper = {}) {
        ++report_.mismatches;
        if (!report_.firstMismatch.empty()) return;
        std::string detail = what + ": reference " + std::to_string(reference.size()) + " samples, helper " + std::to_string(helper.size());
        for (size_t i = 0; i < std::min(reference.size(), helper.size()); ++i) {
            if (reference[i] != helper[i]) {
                detail += ", first difference at sample " + std::to_string(i) + " (" + std::to_string(reference[i]) + " vs " + std::to_string(helper[i]) + ")";
                break;
            }
        }
        report_.firstMismatch = detail;
    }
    void finish() {
        unsigned char value[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256_Final(value, &reference_);
        report_.referenceSha = hex(value, sizeof(value));
        CC_SHA256_Final(value, &helper_);
        report_.helperSha = hex(value, sizeof(value));
    }
private:
    Report &report_;
    CC_SHA256_CTX reference_;
    CC_SHA256_CTX helper_;
};

inline bool waitUntilReady(webrtc::AudioDecoder &decoder) {
    auto start = wallNow();
    while (decoder.ErrorCode() != 0) {
        if (wallNow() - start > 3 * NSEC_PER_SEC) return false;
        usleep(1000);
    }
    return true;
}

inline ParseResults helperParse(webrtc::AudioDecoder &helper, const std::vector<uint8_t> &packet, uint32_t timestamp, uint32_t missing) {
    auto start = wallNow();
    while (true) {
        ParseResults frames;
        {
            PlayoutScope scope(playoutNow() + 500 * NSEC_PER_MSEC);
            frames = missing ? helper.ParsePayloadWithGap(webrtc::Buffer(packet.data(), packet.size()), timestamp, missing) : helper.ParsePayload(webrtc::Buffer(packet.data(), packet.size()), timestamp);
        }
        if (!frames.empty() || helper.ErrorCode() == 0 || wallNow() - start > 2 * NSEC_PER_SEC) return frames;
        usleep(1000);
    }
}

inline std::optional<DecodeResult> helperDecode(webrtc::AudioDecoder &helper, const webrtc::AudioDecoder::EncodedAudioFrame &frame, std::vector<int16_t> &pcm) {
    auto start = wallNow();
    while (true) {
        std::optional<DecodeResult> decoded;
        {
            PlayoutScope scope(playoutNow() + 500 * NSEC_PER_MSEC);
            decoded = frame.Decode(std::span<int16_t>(pcm.data(), pcm.size()));
        }
        if (decoded || helper.ErrorCode() != webrtc::AudioDecoder::kPayloadPending || wallNow() - start > 2 * NSEC_PER_SEC) return decoded;
        usleep(1000);
    }
}

inline void helperPlc(webrtc::AudioDecoder &helper, size_t requested, webrtc::BufferT<int16_t> &out) {
    auto start = wallNow();
    while (true) {
        {
            PlayoutScope scope(playoutNow() + 500 * NSEC_PER_MSEC);
            helper.GeneratePlc(requested, &out);
        }
        if (!out.empty() || helper.ErrorCode() != webrtc::AudioDecoder::kPayloadPending || wallNow() - start > 2 * NSEC_PER_SEC) return;
        usleep(1000);
    }
}

inline const char *kindOf(int priority) {
    if (priority == webrtc::AudioDecoder::kDredPriority) return "dred";
    return priority == 1 ? "fec" : "decode";
}

inline Report frames(const Options &options) {
    Report report;
    auto packets = encode(options);
    if (packets.size() != size_t(options.packets)) {
        report.failure = "the Opus encoder failed";
        return report;
    }
    auto lost = lossMask(options);
    auto env = environment(trialsFor(options.trials, options.dred));
    auto controlEnv = environment(trialsFor(options.controlTrials, options.dred));
    if (!env || !controlEnv) {
        report.failure = "invalid field trials";
        return report;
    }
    auto factory = webrtc::make_ref_counted<ReferenceFactory>(options.weights);
    auto format = opusFormat(options.channels);
    auto reference = factory->Create(*env, format, std::nullopt);
    auto control = factory->Create(*controlEnv, format, std::nullopt);
    auto helper = wrapFactory(factory, true, options.weights)->Create(*env, format, std::nullopt);
    if (!reference || !control || !helper) {
        report.failure = "a decoder was not created";
        return report;
    }
    if (helper->Channels() != reference->Channels()) {
        report.failure = "the helper decodes " + std::to_string(helper->Channels()) + " channels, the app " + std::to_string(reference->Channels());
        return report;
    }
    if (!waitUntilReady(*helper)) {
        report.failure = "the helper did not answer the handshake in 3 s";
        return report;
    }
    report.ran = true;
    Comparison compare(report);
    const uint32_t samples = uint32_t(48 * options.packetMs);
    std::vector<int16_t> referencePcm(maximumSamples);
    std::vector<int16_t> helperPcm(maximumSamples);
    std::vector<int16_t> controlPcm(maximumSamples);
    int lostRun = 0;
    int operation = 0;
    for (int index = 0; index < options.packets; ++index) {
        auto &packet = packets[size_t(index)];
        auto timestamp = uint32_t(index) * samples;
        if (lost[size_t(index)]) {
            ++lostRun;
            for (int piece = 0; piece < options.packetMs / 10; ++piece) {
                webrtc::BufferT<int16_t> referencePlc;
                webrtc::BufferT<int16_t> helperPlcOut;
                webrtc::BufferT<int16_t> controlPlc;
                reference->GeneratePlc(480, &referencePlc);
                control->GeneratePlc(480, &controlPlc);
                helperPlc(*helper, 480, helperPlcOut);
                ++report.plc;
                compare.same("operation " + std::to_string(operation++) + " plc after packet " + std::to_string(index - 1), std::span<const int16_t>(referencePlc.data(), referencePlc.size()), std::span<const int16_t>(helperPlcOut.data(), helperPlcOut.size()));
                if (!referencePlc.empty()) ++report.plcWithAudio;
                if (std::any_of(helperPlcOut.begin(), helperPlcOut.end(), [](int16_t sample) { return sample > 64 || sample < -64; })) report.plcAudible = true;
                if (!referencePlc.empty() || !controlPlc.empty()) {
                    ++report.controlCompared;
                    if (referencePlc.size() != controlPlc.size() || !std::equal(referencePlc.begin(), referencePlc.end(), controlPlc.begin())) ++report.controlDiffers;
                }
            }
            continue;
        }
        uint32_t missing = options.dred && lostRun ? uint32_t(lostRun) * samples : 0;
        bool afterLoss = lostRun > 0;
        lostRun = 0;
        auto referenceFrames = missing ? reference->ParsePayloadWithGap(webrtc::Buffer(packet.data(), packet.size()), timestamp, missing) : reference->ParsePayload(webrtc::Buffer(packet.data(), packet.size()), timestamp);
        auto controlFrames = missing ? control->ParsePayloadWithGap(webrtc::Buffer(packet.data(), packet.size()), timestamp, missing) : control->ParsePayload(webrtc::Buffer(packet.data(), packet.size()), timestamp);
        auto helperFrames = helperParse(*helper, packet, timestamp, missing);
        bool sameFrames = referenceFrames.size() == helperFrames.size();
        for (size_t i = 0; sameFrames && i < referenceFrames.size(); ++i) {
            sameFrames = referenceFrames[i].timestamp == helperFrames[i].timestamp && referenceFrames[i].priority == helperFrames[i].priority && referenceFrames[i].frame->Duration() == helperFrames[i].frame->Duration();
        }
        if (!sameFrames) {
            compare.mismatch("operation " + std::to_string(operation++) + " parse of packet " + std::to_string(index) + ": " + std::to_string(referenceFrames.size()) + " frames in the app, " + std::to_string(helperFrames.size()) + " in the helper");
            continue;
        }
        std::vector<size_t> order;
        for (size_t i = 0; i < referenceFrames.size(); ++i) {
            if (afterLoss || referenceFrames[i].priority == 0) order.push_back(i);
        }
        std::stable_sort(order.begin(), order.end(), [&](size_t a, size_t b) { return uint32_t(timestamp - referenceFrames[a].timestamp) > uint32_t(timestamp - referenceFrames[b].timestamp); });
        for (auto i : order) {
            auto kind = kindOf(referenceFrames[i].priority);
            auto referenceDecoded = referenceFrames[i].frame->Decode(std::span<int16_t>(referencePcm.data(), referencePcm.size()));
            if (i < controlFrames.size()) controlFrames[i].frame->Decode(std::span<int16_t>(controlPcm.data(), controlPcm.size()));
            auto helperDecoded = helperDecode(*helper, *helperFrames[i].frame, helperPcm);
            std::string what = "operation " + std::to_string(operation++) + " " + kind + " of packet " + std::to_string(index);
            if (referenceFrames[i].priority == webrtc::AudioDecoder::kDredPriority) ++report.dred;
            else if (referenceFrames[i].priority == 1) ++report.fec;
            else ++report.decode;
            if (bool(referenceDecoded) != bool(helperDecoded)) {
                compare.mismatch(what + (referenceDecoded ? " failed in the helper" : " failed in the app"));
                continue;
            }
            if (!referenceDecoded) continue;
            if (referenceDecoded->speech_type != helperDecoded->speech_type) {
                compare.mismatch(what + " speech type");
                continue;
            }
            compare.same(what, std::span<const int16_t>(referencePcm.data(), std::min(referenceDecoded->num_decoded_samples, referencePcm.size())), std::span<const int16_t>(helperPcm.data(), std::min(helperDecoded->num_decoded_samples, helperPcm.size())));
        }
    }
    compare.finish();
    return report;
}

inline std::vector<uint64_t> statistics(webrtc::NetEq &neteq) {
    auto lifetime = neteq.GetLifetimeStatistics();
    webrtc::NetEqNetworkStatistics network;
    neteq.NetworkStatistics(&network);
    auto operations = neteq.GetOperationsAndState();
    return {
        lifetime.total_samples_received, lifetime.concealed_samples, lifetime.concealment_events, lifetime.jitter_buffer_delay_ms,
        lifetime.jitter_buffer_emitted_count, lifetime.jitter_buffer_target_delay_ms, lifetime.jitter_buffer_minimum_delay_ms,
        lifetime.inserted_samples_for_deceleration, lifetime.removed_samples_for_acceleration, lifetime.silent_concealed_samples,
        lifetime.fec_packets_received, lifetime.fec_packets_discarded, lifetime.packets_discarded, lifetime.delayed_packet_outage_samples,
        lifetime.delayed_packet_outage_events, lifetime.relative_packet_arrival_delay_ms, lifetime.jitter_buffer_packets_received,
        uint64_t(int64_t(lifetime.interruption_count)), uint64_t(int64_t(lifetime.total_interruption_duration_ms)), lifetime.generated_noise_samples,
        lifetime.total_processing_delay_us,
        network.current_buffer_size_ms, network.preferred_buffer_size_ms, network.jitter_peaks_found, network.expand_rate, network.speech_expand_rate,
        network.preemptive_rate, network.accelerate_rate, network.secondary_decoded_rate, network.secondary_discarded_rate,
        uint64_t(int64_t(network.mean_waiting_time_ms)), uint64_t(int64_t(network.median_waiting_time_ms)), uint64_t(int64_t(network.min_waiting_time_ms)), uint64_t(int64_t(network.max_waiting_time_ms)),
        operations.preemptive_samples, operations.accelerate_samples, operations.packet_buffer_flushes, operations.last_waiting_time_ms,
        operations.current_buffer_size_ms, operations.current_frame_size_ms, uint64_t(operations.next_packet_available)
    };
}

inline Report neteq(const Options &requested) {
    Report report;
    Options options = requested;
    options.packets = std::max(options.packets, options.ticks * 10 / options.packetMs + 10);
    auto packets = encode(options);
    if (packets.size() != size_t(options.packets)) {
        report.failure = "the Opus encoder failed";
        return report;
    }
    auto lost = lossMask(options);
    std::vector<std::pair<int64_t, int>> arrivals;
    Lcg jitter(options.seed * 31 + 1);
    for (int index = 0; index < options.packets; ++index) {
        if (lost[size_t(index)]) continue;
        arrivals.emplace_back(int64_t(index) * options.packetMs + int64_t(jitter.next() % 41), index);
    }
    std::stable_sort(arrivals.begin(), arrivals.end(), [](const auto &a, const auto &b) { return a.first < b.first; });
    webrtc::SimulatedClock clock(1000000);
    auto referenceEnv = environment(trialsFor(options.trials, options.dred), &clock);
    auto helperEnv = environment(trialsFor(options.trials, options.dred), &clock);
    if (!referenceEnv || !helperEnv) {
        report.failure = "invalid field trials";
        return report;
    }
    auto referenceFactory = webrtc::make_ref_counted<ReferenceFactory>(options.weights);
    auto helperFactory = webrtc::make_ref_counted<ReadyFactory>(wrapFactory(referenceFactory, true, options.weights));
    webrtc::NetEq::Config config;
    config.sample_rate_hz = 48000;
    auto reference = webrtc::DefaultNetEqFactory().Create(*referenceEnv, config, referenceFactory);
    auto proxied = webrtc::DefaultNetEqFactory().Create(*helperEnv, config, helperFactory);
    auto format = opusFormat(options.channels);
    if (!reference || !proxied || !reference->RegisterPayloadType(111, format) || !proxied->RegisterPayloadType(111, format)) {
        report.failure = "NetEq setup";
        return report;
    }
    report.ran = true;
    Comparison compare(report);
    webrtc::RTPHeader header;
    header.payloadType = 111;
    header.ssrc = 4242;
    webrtc::AudioFrame referenceFrame;
    webrtc::AudioFrame helperFrame;
    const uint32_t samples = uint32_t(48 * options.packetMs);
    size_t next = 0;
    bool checkedReady = false;
    for (int tick = 0; tick < options.ticks; ++tick) {
        int64_t nowMs = int64_t(tick) * 10;
        while (next < arrivals.size() && arrivals[next].first <= nowMs) {
            auto index = arrivals[next++].second;
            auto &packet = packets[size_t(index)];
            header.sequenceNumber = uint16_t(index);
            header.timestamp = uint32_t(index) * samples;
            int referenceStatus = reference->InsertPacket(header, std::span<const uint8_t>(packet.data(), packet.size()));
            int helperStatus = 0;
            {
                PlayoutScope scope(playoutNow() + 2 * NSEC_PER_SEC);
                helperStatus = proxied->InsertPacket(header, std::span<const uint8_t>(packet.data(), packet.size()));
            }
            if (!checkedReady) {
                checkedReady = true;
                if (!helperFactory->ready) {
                    report.failure = "the helper did not answer the handshake in 3 s";
                    report.ran = false;
                    return report;
                }
            }
            if (referenceStatus != helperStatus) compare.mismatch("tick " + std::to_string(tick) + " insert of packet " + std::to_string(index) + " returned " + std::to_string(referenceStatus) + " in the app, " + std::to_string(helperStatus) + " behind the helper");
        }
        clock.AdvanceTimeMilliseconds(10);
        bool referenceMuted = false;
        bool helperMuted = false;
        int referenceStatus = reference->GetAudio(&referenceFrame, &referenceMuted);
        int helperStatus = 0;
        {
            PlayoutScope scope(playoutNow() + 2 * NSEC_PER_SEC);
            helperStatus = proxied->GetAudio(&helperFrame, &helperMuted);
        }
        ++report.ticks;
        std::string what = "tick " + std::to_string(tick);
        if (referenceStatus != helperStatus || referenceMuted != helperMuted || referenceFrame.samples_per_channel_ != helperFrame.samples_per_channel_ || referenceFrame.num_channels_ != helperFrame.num_channels_ || referenceFrame.sample_rate_hz_ != helperFrame.sample_rate_hz_ || referenceFrame.speech_type_ != helperFrame.speech_type_ || referenceFrame.vad_activity_ != helperFrame.vad_activity_) {
            compare.mismatch(what + " frame fields");
            continue;
        }
        if (referenceFrame.speech_type_ == webrtc::AudioFrame::kPLC || referenceFrame.speech_type_ == webrtc::AudioFrame::kPLCCNG || referenceFrame.speech_type_ == webrtc::AudioFrame::kCodecPLC) ++report.plc;
        else ++report.decode;
        auto count = referenceFrame.samples_per_channel_ * referenceFrame.num_channels_;
        compare.same(what, std::span<const int16_t>(referenceFrame.data(), count), std::span<const int16_t>(helperFrame.data(), count));
    }
    report.statisticsEqual = statistics(*reference) == statistics(*proxied);
    if (!report.statisticsEqual) compare.mismatch("lifetime, network or operation statistics");
    compare.finish();
    return report;
}

inline std::string describeFrames(const Report &report) {
    return std::to_string(report.decode) + " decode, " + std::to_string(report.fec) + " fec, " + std::to_string(report.plc) + " plc (" + std::to_string(report.plcWithAudio) + " with audio), " + std::to_string(report.dred) + " dred buffers, " + std::to_string(report.mismatches) + " mismatches (" + std::to_string(report.bytes) + " bytes, sha256 " + report.helperSha.substr(0, 16) + "); complexity-0 control differs in " + std::to_string(report.controlDiffers) + " of " + std::to_string(report.controlCompared) + " plc buffers" + (report.plcAudible ? "; helper plc audible" : "") + (report.firstMismatch.empty() ? "" : "; first mismatch " + report.firstMismatch);
}

inline std::string describeNetEq(const Report &report) {
    return std::to_string(report.ticks) + " ticks (" + std::to_string(report.plc) + " concealed), " + std::to_string(report.mismatches) + " mismatches, statistics " + (report.statisticsEqual ? "equal" : "differ") + " (sha256 " + report.helperSha.substr(0, 16) + ")" + (report.firstMismatch.empty() ? "" : "; first mismatch " + report.firstMismatch);
}

}
