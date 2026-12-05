#pragma once

#include "CallsRemoteAudio.hpp"
#include "api/field_trials_view.h"
#include <algorithm>
#include <deque>
#include <map>
#include <memory>
#include <span>
#include <string>
#include <stdlib.h>
#include "modules/audio_coding/codecs/opus/audio_decoder_opus.h"

namespace calls::audio {

class OpusTrials final : public webrtc::FieldTrialsView {
public:
    explicit OpusTrials(const std::map<std::string, std::string> &values = {}) {
        for (auto &entry : values) {
            if (forwardedDecoderTrial(entry.first) && validTrialValue(entry.second)) values_.emplace(entry.first, entry.second);
        }
    }
    std::string Lookup(absl::string_view key) const override {
        auto found = values_.find(std::string(key.data(), key.size()));
        return found == values_.end() ? std::string() : found->second;
    }
    const std::map<std::string, std::string> &values() const { return values_; }
private:
    std::map<std::string, std::string> values_;
};

class DecoderSession {
public:
    static constexpr size_t maximumDredParses = 16;
    explicit DecoderSession(int channels, const std::map<std::string, std::string> &trials = {}, std::shared_ptr<const std::vector<uint8_t>> dnnWeights = nullptr) : trials_(std::make_unique<OpusTrials>(trials)), nextDredId_(arc4random()) {
        if (channels != 1 && channels != 2) return;
        decoder_ = std::make_unique<webrtc::AudioDecoderOpusImpl>(*trials_, size_t(channels), 48000, std::move(dnnWeights));
    }
    Result perform(Operation operation, const uint8_t *bytes, size_t size, size_t requested) {
        Result result;
        result.connected = true;
        if (!decoder_ || size > maximumPacketBytes || (size && !bytes) || !validRequest(uint64_t(operation), requested)) return result;
        if (operation == Operation::reset) {
            decoder_->Reset();
            dredParses_.clear();
            result.count = 0;
        } else if (operation == Operation::plc) {
            webrtc::BufferT<int16_t> pcm;
            decoder_->GeneratePlc(requested, &pcm);
            if (pcm.size() > maximumSamples) return result;
            result.count = int(pcm.size());
            std::copy(pcm.begin(), pcm.end(), result.pcm.begin());
        } else if (operation == Operation::dredParse) {
            result.count = parseDred(bytes, size, uint32_t(requested), result.pcm);
        } else if (operation == Operation::dredDecode) {
            result.count = decodeDred(uint32_t(requested), result.pcm);
        } else {
            result.duration = decoder_->PacketDuration(bytes, size);
            result.redundantDuration = decoder_->PacketDurationRedundant(bytes, size);
            result.fec = decoder_->PacketHasFec(bytes, size);
            if (operation == Operation::inspect) {
                result.count = 0;
            } else if (operation == Operation::decode) {
                result.count = decoder_->Decode(bytes, size, 48000, result.pcm.size() * sizeof(int16_t), result.pcm.data(), &result.speech);
            } else if (operation == Operation::fec) {
                result.count = decoder_->DecodeRedundant(bytes, size, 48000, result.pcm.size() * sizeof(int16_t), result.pcm.data(), &result.speech);
            }
        }
        return result;
    }
    const std::map<std::string, std::string> &trials() const { return trials_->values(); }
    size_t heldDredParses() const { return dredParses_.size(); }
    size_t heldDredFrames() const {
        size_t count = 0;
        for (auto &parse : dredParses_) count += parse.frames.size();
        return count;
    }
private:
    struct DredParse {
        std::vector<uint8_t> packet;
        uint32_t missing = 0;
        std::vector<std::pair<uint32_t, std::unique_ptr<webrtc::AudioDecoder::EncodedAudioFrame>>> frames;
    };
    int parseDred(const uint8_t *bytes, size_t size, uint32_t missing, std::array<int16_t, maximumSamples> &out) {
        if (!size || missing < dredPieceSamples) return 0;
        dredParses_.erase(std::remove_if(dredParses_.begin(), dredParses_.end(), [bytes, size, missing](const DredParse &parse) { return parse.missing == missing && parse.packet.size() == size && std::equal(parse.packet.begin(), parse.packet.end(), bytes); }), dredParses_.end());
        const uint32_t timestamp = uint32_t(maximumDredSamples);
        auto results = decoder_->ParsePayloadWithGap(webrtc::Buffer(bytes, size), timestamp, missing);
        DredParse parse;
        int count = 0;
        for (auto &item : results) {
            if (item.priority != webrtc::AudioDecoder::kDredPriority || !item.frame) continue;
            auto offset = timestamp - item.timestamp;
            if (offset == 0 || offset % dredPieceSamples != 0 || offset > missing || size_t(count + 3) > out.size()) continue;
            if (++nextDredId_ == 0) ++nextDredId_;
            auto id = nextDredId_;
            parse.frames.emplace_back(id, std::move(item.frame));
            out[count++] = int16_t(uint16_t(offset / dredPieceSamples));
            out[count++] = int16_t(uint16_t(id & 0xffff));
            out[count++] = int16_t(uint16_t(id >> 16));
        }
        if (!parse.frames.empty()) {
            parse.packet.assign(bytes, bytes + size);
            parse.missing = missing;
            dredParses_.push_back(std::move(parse));
            while (dredParses_.size() > maximumDredParses) dredParses_.pop_front();
        }
        return count;
    }
    int decodeDred(uint32_t id, std::array<int16_t, maximumSamples> &out) {
        for (auto parse = dredParses_.begin(); parse != dredParses_.end(); ++parse) {
            auto item = std::find_if(parse->frames.begin(), parse->frames.end(), [id](const auto &entry) { return entry.first == id; });
            if (item == parse->frames.end()) continue;
            auto frame = std::move(item->second);
            parse->frames.erase(item);
            auto decoded = frame->Decode(std::span<int16_t>(out.data(), out.size()));
            if (parse->frames.empty()) dredParses_.erase(parse);
            if (!decoded) return -1;
            return int(decoded->num_decoded_samples);
        }
        return -1;
    }
    std::unique_ptr<OpusTrials> trials_;
    std::unique_ptr<webrtc::AudioDecoder> decoder_;
    std::deque<DredParse> dredParses_;
    uint32_t nextDredId_;
};

}
