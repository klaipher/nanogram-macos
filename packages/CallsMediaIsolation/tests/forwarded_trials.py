"""Every WebRTC-* trial the Opus decoder reads either reaches the sandboxed helper's decoder (forwardedDecoderTrials,
sent raw in the wire v3 handshake) or is decided in the client (the channel count), so helper decoding stays bit-exact
with in-process decoding. Usage: python3 -I tests/forwarded_trials.py [mac repository root]."""
import re
import sys
from pathlib import Path

DECODER_SOURCES = (
    "submodules/webrtc/modules/audio_coding/codecs/opus/audio_decoder_opus.cc",
    "submodules/webrtc/modules/audio_coding/codecs/opus/audio_decoder_opus.h",
    "submodules/webrtc/modules/audio_coding/codecs/opus/audio_coder_opus_common.cc",
    "submodules/webrtc/modules/audio_coding/codecs/opus/audio_coder_opus_common.h",
    "submodules/webrtc/modules/audio_coding/codecs/opus/opus_interface.cc",
    "submodules/webrtc/api/audio_codecs/opus/audio_decoder_opus.cc",
)
REQUIRED_SOURCES = (
    "submodules/webrtc/modules/audio_coding/codecs/opus/audio_decoder_opus.cc",
    "submodules/webrtc/api/audio_codecs/opus/audio_decoder_opus.cc",
)
CLIENT_DECIDED = {"WebRTC-Audio-OpusDecodeStereoByDefault": "stereoByDefaultTrial"}
TRIAL = re.compile(r'"(WebRTC-[A-Za-z0-9-]+)"')
CONSTANT = re.compile(r'constexpr const char \*(\w+) = "(WebRTC-[A-Za-z0-9-]+)";')
FORWARDED = re.compile(r"forwardedDecoderTrials\{([^}]*)\}")
HELPER_DECODER = "std::make_unique<webrtc::AudioDecoderOpusImpl>(*trials_, size_t(channels), 48000, std::move(dnnWeights))"
RETIRED = (r'"generate_plc"', r'"previous_duration"', r"PlcUsePrevDecodedSamples", r"\bDecoderTrials\b", r"\bpendingErrorCode\b", r"\bunavailableErrorCode\b")


def forwarded_trials(header):
    constants = dict(CONSTANT.findall(header))
    match = FORWARDED.search(header)
    names = [name.strip() for name in match.group(1).split(",") if name.strip()] if match else []
    return constants, names, [constants.get(name) for name in names]


def decoder_trials(root):
    keys, missing = set(), []
    for relative in DECODER_SOURCES:
        path = root / relative
        if not path.is_file():
            if relative in REQUIRED_SOURCES:
                missing.append(relative)
            continue
        keys |= set(TRIAL.findall(path.read_text(errors="replace")))
    return keys, missing


def check(root):
    package = root / "packages" / "CallsMediaIsolation"
    texts = {name: (package / name).read_text() for name in ("include/CallsRemoteAudio.hpp", "audio/Proxy.mm", "audio/XpcTransport.mm", "audio/Service.hpp", "audio/AudioSession.hpp")}
    constants, names, forwarded = forwarded_trials(texts["include/CallsRemoteAudio.hpp"])
    problems = []
    if not names or None in forwarded:
        problems.append(f"forwardedDecoderTrials ({', '.join(names) or 'missing'}) names a constant CallsRemoteAudio.hpp does not define")
    keys, missing = decoder_trials(root)
    for relative in missing:
        problems.append(f"{relative} is missing: check out submodules/webrtc")
    if not missing and not keys:
        problems.append("the Opus decoder sources name no WebRTC-* trial: the pattern or the sources changed")
    for key in sorted(keys):
        if key in forwarded:
            continue
        name = CLIENT_DECIDED.get(key)
        if name and constants.get(name) == key and name in texts["audio/Proxy.mm"]:
            continue
        problems.append(f"{key} is read by the Opus decoder but is neither sent to the helper (forwardedDecoderTrials) nor decided in audio/Proxy.mm")
    for name in ("generatePlcTrial", "dredTrial"):
        if name not in names:
            problems.append(f"{name} is not in forwardedDecoderTrials")
    if '"trials"' not in texts["audio/XpcTransport.mm"] or "xpc_dictionary_set_string(trialValues" not in texts["audio/XpcTransport.mm"]:
        problems.append("audio/XpcTransport.mm does not send the trial values in the handshake's \"trials\" dictionary")
    if '"trials"' not in texts["audio/Service.hpp"] or "forwardedDecoderTrials" not in texts["audio/Service.hpp"]:
        problems.append("audio/Service.hpp does not read the allow-listed \"trials\" dictionary")
    if HELPER_DECODER not in texts["audio/AudioSession.hpp"]:
        problems.append("audio/AudioSession.hpp must build AudioDecoderOpusImpl from the forwarded trials, the channel count and the weights, as the app does")
    for retired in RETIRED:
        for name, text in texts.items():
            if re.search(retired, text):
                problems.append(f"{name} still uses the stage-1 {retired.strip(chr(92) + 'b')}")
    return problems, keys, forwarded


def main(argv):
    root = Path(argv[1]).resolve() if len(argv) > 1 else Path(__file__).resolve().parents[3]
    problems, keys, forwarded = check(root)
    for problem in problems:
        print(f"FAIL forwarded decoder trials: {problem}")
    if problems:
        return 1
    decided = sorted(key for key in keys if key not in forwarded)
    print(f"PASS forwarded decoder trials: the Opus decoder reads {', '.join(sorted(keys))}; sent to the helper: {', '.join(k for k in forwarded if k)}; decided in the client: {', '.join(decided) or 'none'}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
