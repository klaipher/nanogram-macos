#include "api/audio/audio_frame.h"
#include "api/audio_codecs/audio_decoder_factory_template.h"
#include "api/audio_codecs/opus/audio_decoder_opus.h"
#include "api/environment/environment_factory.h"
#include "api/field_trials.h"
#include "api/make_ref_counted.h"
#include "api/neteq/default_neteq_factory.h"
#include "api/neteq/neteq.h"
#include "api/rtp_headers.h"
#include "api/units/time_delta.h"
#include "api/units/timestamp.h"
#include "system_wrappers/include/clock.h"
#include <opus.h>
#include <CommonCrypto/CommonDigest.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <vector>

namespace {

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

class Hash {
public:
    Hash() { CC_SHA256_Init(&context_); }
    void add(int64_t value) { CC_SHA256_Update(&context_, &value, sizeof(value)); }
    void add(std::span<const int16_t> samples) { CC_SHA256_Update(&context_, samples.data(), CC_LONG(samples.size_bytes())); }
    std::string finish() {
        unsigned char value[CC_SHA256_DIGEST_LENGTH];
        CC_SHA256_Final(value, &context_);
        static const char digits[] = "0123456789abcdef";
        std::string text;
        for (auto byte : value) {
            text.push_back(digits[byte >> 4]);
            text.push_back(digits[byte & 15]);
        }
        return text;
    }
private:
    CC_SHA256_CTX context_;
};

enum class Kind { normal, errors, receiveTime, dred };

struct Scenario {
    const char *name;
    Kind kind = Kind::normal;
    const char *trials = "";
    int channels = 1;
    int frameMs = 20;
    int seconds = 30;
    double loss = 0;
    int jitterMs = 0;
    double reorder = 0;
    bool dtx = false;
    bool dred = false;
    uint32_t seed = 1;
};

struct Packet {
    int64_t arrivalMs = 0;
    int index = 0;
    std::vector<uint8_t> payload;
};

bool dredAvailable() {
    int error = OPUS_OK;
    auto decoder = opus_dred_decoder_create(&error);
    if (!decoder || error != OPUS_OK) return false;
    opus_dred_decoder_destroy(decoder);
    return true;
}

std::optional<std::vector<std::vector<uint8_t>>> encode(const Scenario &scenario, int count) {
    int error = OPUS_OK;
    auto encoder = opus_encoder_create(48000, scenario.channels, OPUS_APPLICATION_VOIP, &error);
    if (!encoder || error != OPUS_OK) return std::nullopt;
    opus_encoder_ctl(encoder, OPUS_SET_BITRATE((scenario.dred ? 40000 : 28000) * scenario.channels));
    opus_encoder_ctl(encoder, OPUS_SET_COMPLEXITY(9));
    opus_encoder_ctl(encoder, OPUS_SET_INBAND_FEC(1));
    opus_encoder_ctl(encoder, OPUS_SET_PACKET_LOSS_PERC(scenario.dred ? 25 : 15));
    if (scenario.dtx) opus_encoder_ctl(encoder, OPUS_SET_DTX(1));
    if (scenario.dred && opus_encoder_ctl(encoder, OPUS_SET_DRED_DURATION(100)) != OPUS_OK) {
        opus_encoder_destroy(encoder);
        return std::nullopt;
    }
    const int frame = 48 * scenario.frameMs;
    std::vector<int16_t> pcm(size_t(frame * scenario.channels));
    std::vector<uint8_t> out(4000);
    std::vector<std::vector<uint8_t>> packets;
    for (int p = 0; p < count; ++p) {
        for (int i = 0; i < frame; ++i) {
            double t = double(p * frame + i) / 48000.0;
            bool silent = scenario.dtx && std::fmod(t, 3.0) > 1.7;
            double pitch = 120 + 60 * std::sin(2 * M_PI * 0.45 * t);
            double voice = std::sin(2 * M_PI * pitch * t) + 0.45 * std::sin(2 * M_PI * 2 * pitch * t) + 0.25 * std::sin(2 * M_PI * 3 * pitch * t);
            double envelope = silent ? 0 : 0.5 + 0.5 * std::sin(2 * M_PI * 2.7 * t);
            for (int c = 0; c < scenario.channels; ++c) pcm[size_t(i * scenario.channels + c)] = int16_t(7000 * voice * envelope * (c ? 0.7 : 1.0));
        }
        int size = opus_encode(encoder, pcm.data(), frame, out.data(), opus_int32(out.size()));
        if (size <= 0) {
            opus_encoder_destroy(encoder);
            return std::nullopt;
        }
        packets.emplace_back(out.begin(), out.begin() + size);
    }
    opus_encoder_destroy(encoder);
    return packets;
}

std::vector<Packet> schedule(const Scenario &scenario, const std::vector<std::vector<uint8_t>> &encoded) {
    Lcg random(scenario.seed);
    std::vector<Packet> packets;
    int burst = 0;
    int dtxRun = 0;
    int64_t stall = 0;
    for (int index = 0; index < int(encoded.size()); ++index) {
        bool lost = false;
        if (index >= 25) {
            if (burst > 0) {
                lost = true;
                --burst;
            } else if (random.unit() < scenario.loss / 2.5) {
                lost = true;
                burst = int(random.next() % 4);
            }
        }
        if (scenario.kind == Kind::dred && index == 400) {
            lost = true;
            burst = 1;
            stall = 1500;
        }
        if (encoded[size_t(index)].size() <= 2) {
            if (dtxRun++ % 20 != 0) continue;
        } else {
            dtxRun = 0;
        }
        int64_t arrival = int64_t(index) * scenario.frameMs + stall + (scenario.jitterMs ? int64_t(random.next() % uint32_t(scenario.jitterMs + 1)) : 0);
        if (scenario.reorder > 0 && random.unit() < scenario.reorder) arrival += scenario.frameMs + 5;
        if (!lost) packets.push_back({arrival, index, encoded[size_t(index)]});
    }
    std::stable_sort(packets.begin(), packets.end(), [](const Packet &a, const Packet &b) { return a.arrivalMs < b.arrivalMs; });
    return packets;
}

void addStatistics(Hash &hash, webrtc::NetEq &neteq) {
    auto lifetime = neteq.GetLifetimeStatistics();
    webrtc::NetEqNetworkStatistics network;
    hash.add(neteq.NetworkStatistics(&network));
    auto operations = neteq.GetOperationsAndState();
    for (int64_t value : {int64_t(lifetime.total_samples_received), int64_t(lifetime.concealed_samples), int64_t(lifetime.concealment_events), int64_t(lifetime.jitter_buffer_delay_ms),
                          int64_t(lifetime.jitter_buffer_emitted_count), int64_t(lifetime.jitter_buffer_target_delay_ms), int64_t(lifetime.jitter_buffer_minimum_delay_ms),
                          int64_t(lifetime.inserted_samples_for_deceleration), int64_t(lifetime.removed_samples_for_acceleration), int64_t(lifetime.silent_concealed_samples),
                          int64_t(lifetime.fec_packets_received), int64_t(lifetime.fec_packets_discarded), int64_t(lifetime.packets_discarded), int64_t(lifetime.delayed_packet_outage_samples),
                          int64_t(lifetime.delayed_packet_outage_events), int64_t(lifetime.relative_packet_arrival_delay_ms), int64_t(lifetime.jitter_buffer_packets_received),
                          int64_t(lifetime.interruption_count), int64_t(lifetime.total_interruption_duration_ms), int64_t(lifetime.generated_noise_samples), int64_t(lifetime.total_processing_delay_us),
                          int64_t(network.current_buffer_size_ms), int64_t(network.preferred_buffer_size_ms), int64_t(network.jitter_peaks_found), int64_t(network.expand_rate),
                          int64_t(network.speech_expand_rate), int64_t(network.preemptive_rate), int64_t(network.accelerate_rate), int64_t(network.secondary_decoded_rate),
                          int64_t(network.secondary_discarded_rate), int64_t(network.mean_waiting_time_ms), int64_t(network.median_waiting_time_ms), int64_t(network.min_waiting_time_ms),
                          int64_t(network.max_waiting_time_ms), int64_t(operations.preemptive_samples), int64_t(operations.accelerate_samples), int64_t(operations.packet_buffer_flushes),
                          int64_t(operations.last_waiting_time_ms), int64_t(operations.current_buffer_size_ms), int64_t(operations.current_frame_size_ms), int64_t(operations.next_packet_available)}) {
        hash.add(value);
    }
}

bool run(const Scenario &scenario) {
    if (scenario.dred && !dredAvailable()) {
        std::printf("scenario %s skipped: libopus has no DRED\n", scenario.name);
        return true;
    }
    const int ticks = scenario.seconds * 100;
    auto encoded = encode(scenario, ticks * 10 / scenario.frameMs + 10);
    if (!encoded) {
        std::printf("scenario %s skipped: the Opus encoder refused the settings\n", scenario.name);
        return true;
    }
    auto packets = schedule(scenario, *encoded);
    webrtc::SimulatedClock clock(webrtc::Timestamp::Seconds(1000));
    auto trials = webrtc::FieldTrials::Create(scenario.trials);
    if (!trials) {
        std::printf("scenario %s: invalid trials\n", scenario.name);
        return false;
    }
    auto env = webrtc::CreateEnvironment(&clock, std::move(trials));
    webrtc::NetEq::Config config;
    config.sample_rate_hz = 48000;
    auto neteq = webrtc::DefaultNetEqFactory().Create(env, config, webrtc::CreateAudioDecoderFactory<webrtc::AudioDecoderOpus>());
    Hash hash;
    auto opus = [&](int channels) { return webrtc::SdpAudioFormat("opus", 48000, 2, {{"stereo", channels == 2 ? "1" : "0"}}); };
    hash.add(neteq->RegisterPayloadType(111, opus(scenario.channels)));
    if (scenario.kind == Kind::errors) {
        hash.add(neteq->RegisterPayloadType(112, opus(2)));
        hash.add(neteq->RegisterPayloadType(126, webrtc::SdpAudioFormat("telephone-event", 48000, 1)));
    }
    const uint32_t frame = uint32_t(48 * scenario.frameMs);
    webrtc::RTPHeader header;
    header.ssrc = 77;
    webrtc::AudioFrame audio;
    size_t next = 0;
    bool unknownAfterFlush = false;
    uint64_t inserted = 0;
    auto insert = [&](uint8_t payloadType, int index, std::span<const uint8_t> payload, std::optional<webrtc::Timestamp> received) {
        header.payloadType = payloadType;
        if (scenario.kind == Kind::errors) {
            header.sequenceNumber = uint16_t(65500 + index);
            header.timestamp = 0xFFFF0000u + uint32_t(index) * frame;
        } else {
            header.sequenceNumber = uint16_t(index);
            header.timestamp = uint32_t(index) * frame;
        }
        int status = received ? neteq->InsertPacket(header, payload, *received) : neteq->InsertPacket(header, payload);
        hash.add(status);
        ++inserted;
    };
    for (int tick = 0; tick < ticks; ++tick) {
        auto nowMs = int64_t(tick) * 10;
        if (scenario.kind == Kind::errors) {
            if (tick == 1000) {
                neteq->FlushBuffers();
                unknownAfterFlush = true;
            }
            if (tick == 1400) hash.add(neteq->RemovePayloadType(112));
            if (tick == 1450) hash.add(neteq->RegisterPayloadType(112, opus(2)));
        }
        while (next < packets.size() && packets[next].arrivalMs <= nowMs) {
            auto &packet = packets[next++];
            std::span<const uint8_t> payload(packet.payload.data(), packet.payload.size());
            std::optional<webrtc::Timestamp> received;
            if (scenario.kind == Kind::receiveTime) received = clock.CurrentTime() - webrtc::TimeDelta::Millis(packet.index % 3 == 0 ? 1500 : 0);
            uint8_t type = 111;
            if (scenario.kind == Kind::errors) {
                if (unknownAfterFlush) {
                    insert(99, packet.index, payload, received);
                    unknownAfterFlush = false;
                }
                if (packet.index >= 600 && packet.index < 900) type = 112;
                if (packet.index % 97 == 0) insert(99, packet.index, payload, received);
                if (packet.index % 89 == 0) insert(type, packet.index, std::span<const uint8_t>(), received);
                if (packet.index % 211 == 0) {
                    const uint8_t event[4] = {uint8_t(packet.index % 16), 10, 0x03, 0xC0};
                    insert(126, packet.index, std::span<const uint8_t>(event, sizeof(event)), received);
                }
                if (packet.index % 307 == 0) {
                    const uint8_t invalid[4] = {20, 10, 0, 0};
                    insert(126, packet.index, std::span<const uint8_t>(invalid, sizeof(invalid)), received);
                }
            }
            insert(type, packet.index, payload, received);
            if (scenario.kind == Kind::errors && packet.index % 53 == 0) insert(type, packet.index, payload, received);
        }
        clock.AdvanceTimeMilliseconds(10);
        bool muted = false;
        int status = neteq->GetAudio(&audio, &muted);
        hash.add(status);
        hash.add(muted);
        hash.add(int64_t(audio.samples_per_channel_));
        hash.add(int64_t(audio.num_channels_));
        hash.add(audio.sample_rate_hz_);
        hash.add(int64_t(audio.speech_type_));
        hash.add(int64_t(audio.vad_activity_));
        hash.add(std::span<const int16_t>(audio.data(), audio.samples_per_channel_ * audio.num_channels_));
    }
    addStatistics(hash, *neteq);
    auto lifetime = neteq->GetLifetimeStatistics();
    std::printf("scenario %s ticks %d inserts %llu received %llu concealed %llu sha256 %s\n", scenario.name, ticks, (unsigned long long)inserted, (unsigned long long)lifetime.jitter_buffer_packets_received, (unsigned long long)lifetime.concealed_samples, hash.finish().c_str());
    return true;
}

}

int main() {
    std::vector<Scenario> scenarios;
    {
        Scenario s{"opus20-mono-plc5"};
        s.trials = "WebRTC-Audio-OpusGeneratePlc/Enabled,complexity:5/";
        s.loss = 0.15;
        s.jitterMs = 60;
        s.reorder = 0.02;
        s.seed = 3;
        scenarios.push_back(s);
    }
    {
        Scenario s{"opus20-mono-expand"};
        s.loss = 0.15;
        s.jitterMs = 60;
        s.reorder = 0.02;
        s.seed = 3;
        scenarios.push_back(s);
    }
    {
        Scenario s{"opus60-stereo"};
        s.trials = "WebRTC-Audio-OpusGeneratePlc/Enabled/";
        s.channels = 2;
        s.frameMs = 60;
        s.loss = 0.05;
        s.jitterMs = 30;
        s.seed = 5;
        scenarios.push_back(s);
    }
    {
        Scenario s{"dtx"};
        s.dtx = true;
        s.loss = 0.05;
        s.jitterMs = 20;
        s.seed = 7;
        scenarios.push_back(s);
    }
    {
        Scenario s{"errors"};
        s.kind = Kind::errors;
        s.trials = "WebRTC-Audio-OpusGeneratePlc/Enabled,complexity:5/";
        s.seconds = 40;
        s.loss = 0.08;
        s.jitterMs = 40;
        s.reorder = 0.03;
        s.seed = 11;
        scenarios.push_back(s);
    }
    {
        Scenario s{"receive-time"};
        s.kind = Kind::receiveTime;
        s.trials = "WebRTC-Audio-OpusGeneratePlc/Enabled,complexity:5/WebRTC-Audio-OpusDred/Enabled/";
        s.dred = true;
        s.loss = 0.2;
        s.jitterMs = 40;
        s.seed = 13;
        scenarios.push_back(s);
    }
    {
        Scenario s{"dred"};
        s.kind = Kind::dred;
        s.trials = "WebRTC-Audio-OpusGeneratePlc/Enabled/WebRTC-Audio-OpusDred/Enabled/";
        s.dred = true;
        s.loss = 0.2;
        s.jitterMs = 30;
        s.seed = 17;
        scenarios.push_back(s);
    }
    bool ok = true;
    for (auto &scenario : scenarios) ok = run(scenario) && ok;
    return ok ? 0 : 1;
}
