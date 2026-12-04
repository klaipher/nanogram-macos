// WebRTC M159 (modules/audio_coding/codecs/opus/opus_inst.h) includes libopus as
// "third_party/opus/src/include/opus_multistream.h". The webrtc build maps that prefix onto
// core-xprojects/libopus/build/libopus/include/opus (cmake/nanogram_shims.cmake);
// CallsMediaHelper gets the same mapping here, with that directory on its header path.
#pragma once
#include <opus_multistream.h>
