# Calls media isolation

Remote call media is decoded outside the Telegram process. The app embeds `CallsMediaHelper.xpc`. In Nanogram its bundle id is `org.klaipher.Nanogram.CallsMedia` (`NANOGRAM_BUNDLE_ID_CallsMediaHelper` in `nanogram/Nanogram.xcconfig`, which overrides the target's upstream `org.telegram.calls.RemoteVideo`). The client does not name the service: it reads the bundle id of `Contents/XPCServices/CallsMediaHelper.xpc` inside the running app (`calls::helper::serviceName()`, `src/CallsHelperService.mm`). It links the same WebRTC, libvpx, dav1d and Opus libraries as the app, and its only entitlement is the app sandbox. The app-side client (`packages/CallsMediaIsolation`, product `CallsRemoteVideoClient`) has no software video decoder and no Opus parser. The state machines are in [STATE_MACHINES.md](../STATE_MACHINES.md#sandboxed-call-media-callsmediahelper).

## What runs where

| Media | Where it is decoded |
|---|---|
| Remote Opus audio (1:1 and group calls) | `CallsMediaHelper` (on by default, as upstream), through a shared PCM mapping per decoder. The helper's decoder gets the call's Opus decoder trials and DRED weights, so it decodes exactly as the app would (see [Nanogram stage 2](#nanogram-stage-2-video-and-audio)) |
| Remote VP8 and VP9 video | `CallsMediaHelper` (on by default); each frame is published as an IOSurface the renderer leases. The proxy also handles AV1, but the decoder factory doesn't advertise AV1 today. |
| Remote H.264 and H.265 video | VideoToolbox, which decodes in Apple's `VTDecoderXPCService` |
| Our own camera, screen and microphone | In the app (encoding, not untrusted input) |
| RTP/RTCP packets after SRTP decryption | In the app: `RtpTransport::DemuxPacket` in `submodules/webrtc` (klaipher/webrtc) |
| QP of each remote VP8 frame (receive statistics) | In the app: `vp8::GetQp` reads the VP8 frame header in `VideoReceiveStream2::OnEncodedFrame`. Upstream skips this parse with tg_owt's `ShouldParseReceiveQp` hook, which M159 and klaipher/webrtc do not have. |

## Bootstrap drop

The App Sandbox still lets the helper look up pasteboard, LaunchServices (`lsopen`), WindowServer, Dock, tccd, CARenderServer and other mach services. A nested `sandbox_init` returns EPERM inside App Sandbox, so the helper removes its bootstrap port instead. The code is in `service/CallsBootstrapDrop.hpp`. The drop runs once in `accept()`, before the first peer connection is resumed:

- clear `TASK_BOOTSTRAP_PORT`;
- set `bootstrap_port` to null;
- release every user reference to the old name, including libxpc's (it held 5);
- clear the registered ports if one still names it;
- confirm through `mach_port_space_info` that no name in the task still refers to that port.

The drop happens after launchd check-in. New connections from the app arrive on the listener's receive right, so reconnects need no lookup. Everything the helper does afterwards works without the bootstrap port: IOSurfaces (IOKit main port), shared mappings, semaphores, the realtime worker, `audio_hold`, the watchdog and `task_info`. Logging also keeps working, because the info-level line logged before `xpc_main` sets up os_log.

After the drop, `bootstrap_look_up` and `xpc_connection_create_mach_service` fail with EPIPE (32). libxpc logs a non-fatal "failed to do a bootstrap look-up" line for each attempt.

To confirm the drop:
- the helper logs `CallsMediaHelper: bootstrap dropped=1 released=N remaining=0`;
- every reply carries `bootstrap_dropped`;
- Debug app builds log `CallsMediaHelper: helper <pid> bootstrap dropped 1` with `RTC_LOG` once per audio handshake and once per video transport.

Debug helpers also answer a `bootstrap_report` op with lookups before and after the drop. The Xcode target defines no `DEBUG`, so the op is never compiled into the shipped helper.

## Switches

Two keys in the standard user defaults select the helper. Each call factory reads its key when a call starts, so a change applies to the next call.

| Key | Unset | Who sets it |
|---|---|---|
| `CallsRemoteSoftwareVideo` (remote VP8/VP9 video) | on | Nanogram ▸ Features ▸ Streams & Calls ▸ "Sandboxed call video" (`CallSystemDebugOptions.sandboxedVideo`, stored under this key with `storedUnder`; Reset to Defaults removes the key). Debug builds also show "Sandbox Call Video (next call)" under Developer Settings → Debugging. |
| `CallsRemoteOpusAudio` (remote Opus audio) | on (as upstream) | Nanogram ▸ Features ▸ Streams & Calls ▸ "Sandboxed call audio" (`CallSystemDebugOptions.sandboxedAudio`, stored under this key with `storedUnder`; Reset to Defaults removes the key). Debug builds also show "Sandbox Call Audio (next call)" under Developer Settings → Debugging. Upstream has only the Debug row. |

Both switches read off when the running app has no `Contents/XPCServices/CallsMediaHelper.xpc` with a bundle id (`calls::helper::enabled`, `src/CallsHelperService.mm`). The original factories are then used and calls decode in the app instead of failing.

## Nanogram stage 2: video and audio

Both are isolated by default. VP8 and VP9 decode in the helper and H.264 and H.265 stay on VideoToolbox, as upstream; the helper uses the same libvpx as the app and no Nanogram change touches the VP8/VP9 decoders. Remote Opus decodes in the helper with no quality loss against in-process decoding:

- **Same decoder, same arguments.** In the app the decoder would be `AudioDecoderOpusImpl(env.field_trials(), channels, 48000, dnn_weights)`. The helper builds exactly that (`audio/AudioSession.hpp`, `DecoderSession`), so its output is bit-exact by construction. What it needs reaches it in the wire v3 handshake (`audio_version` 3):
  - `trials`: an XPC dictionary with the call's **raw** values of an allow-list, `forwardedDecoderTrials` in `include/CallsRemoteAudio.hpp`: `WebRTC-Audio-OpusGeneratePlc` (our deep PLC, `Enabled,complexity:5` from tgcalls' `AudioLossPolicy.h`, and the `audio_neural_plc:false` rollback) and `WebRTC-Audio-OpusDred`. Each value is at most 1,024 printable bytes. The helper's `OpusTrials` answers only those keys, with exactly those values, so it cannot be steered by any other trial. A value the client cannot send keeps that decoder in the app (logged).
  - `dnn_weights`: a DRED weights blob passed as `wrapFactory`'s third argument, sent only when the DRED trial is on, at most 8 MiB; the helper shares one copy between sessions. The tgcalls engines pass none today (the argument defaults to none): Nanogram's libopus has the weights built in and ignores a blob, in the app and in the helper alike, so both use the same built-in tables. A build with a separate weights file would need tgcalls to pass the blob it gives its own decoder factory.
  - The channel count is decided in the client with the in-process factory's rule: `AudioDecoderOpus::SdpToConfig(format)` and, without a `stereo` parameter, `WebRTC-Audio-OpusDecodeStereoByDefault`. A format that rule rejects goes to the call's own factory, which rejects it too.
  - `tests/forwarded_trials.py` fails when the Opus decoder sources in `submodules/webrtc` read a `WebRTC-*` trial that is neither forwarded nor decided in the client.
- **DRED** (upstream's design): a gap goes to the helper as `dredParse` (at most 49,920 samples back, the fork decoder's own reach), which returns the pieces' offsets and ids; NetEq decodes them with `dredDecode`. The helper keeps at most 16 parses. A piece from a helper session that has since died is concealed locally (`DredFrame` generation). DRED follows the forwarded trial, not the presence of a blob. A helper that exits twice while starting with DRED is restarted without it (`WebRTC-Audio-OpusDred` removed, the other trials kept).
- **PLC without the trial**: the proxy answers `GeneratePlc` at once, as the decoder would, without a helper round trip.
- **NetEq pending handling** is in klaipher/webrtc (one source for iOS, macOS and Android): `AudioDecoder::kTemporarilyUnavailable` (-3) and `kPayloadPending` (-4), a port of Telegram's tg_owt `macos-m159` commits 02724cfc, ef87ba83 and 4538dd6c. Three NANOGRAM PATCH deviations keep every in-process decoder (iOS, Android, the Mac with audio isolation off, L16) exactly as before: `jitter_buffer_packets_received` still counts a packet once when it arrives; a first packet is still reinitialised before the RED and payload-type checks; only a replayed packet uses its receive time in the DRED stall check. One difference remains: packets are parsed before DTMF events are extracted, so a RED packet that carries audio and an invalid DTMF event now updates the DRED gap bookkeeping before it is rejected (tgcalls never sends DTMF inside RED). `tests/neteq_inert.sh` compiles the old and the new NetEq from source and compares seven scenarios byte for byte.
- **Not bit-exact by design**: a decode that misses the 6 ms playout deadline. NetEq conceals that tick with its own expand, keeps the decoder state and discards the late result in order (upstream's behaviour). Also, an Opus packet the helper reports no duration for (malformed) is dropped when it arrives, where the in-process decoder would fail its decode tick and be reset (upstream's behaviour).
- **Differences from upstream's client** (Telegram for macOS master, wire v3): raw trial values instead of a `generate_plc` boolean (upstream's helper would lose `complexity:5`); DRED follows the trial, weights optional; a 49,920-sample DRED reach instead of 48,000; the in-process channel rule; no PLC round trip without the trial; the service name read from the embedded bundle; a user-facing switch.

## Failure behavior

- **Video:** a helper crash, an invalid reply or the decode deadline returns `WEBRTC_VIDEO_CODEC_ERROR` and requests a keyframe. The deadline is 40 ms up to 1280×720 and grows with the pixel count of the last keyframe, up to 160 ms. Retries back off 250/500/1,000 ms and reset after 30 decoded frames. There is no in-app fallback decoder.
- **Audio:** while the helper starts or reconnects, NetEq holds packets (up to 200 packets or 1 MiB before playout started, the newest 50 after) and plays muted frames that are not counted in the output statistics. Held packets are replayed from `GetAudio`, at most 1 ms per tick, with their arrival tick, so the jitter buffer adapts as it would in the app; a held packet that fails on replay is dropped and logged. A pending DRED parse is retried with the packet. A slow helper is not a failure. A late request stays outstanding, NetEq conceals the ticks it misses with its own expand, and the result is discarded when it arrives. The decoder keeps its state, so the next packet decodes exactly as in an uninterrupted stream. The connection is replaced only after an XPC connection error or interruption, a helper exit, an invalid reply, an attributed fault, or a handshake or request with no answer for 2 s. A payload whose native fault crashes the helper is quarantined for the rest of the process.
- **Audio reconnects:** all decoders in the process share one backoff. It starts at 50 ms and doubles up to 400 ms. After a failure only one decoder probes the helper, and the others connect once its handshake succeeds. A connection counts as stable after 1 s, and a stable connection clears the backoff. The breaker counts only helper failures (connection errors, exits, invalid replies); a 2 s stall backs off but is not counted. After 8 helper failures in a row without a stable connection, the breaker opens: no more launches, and remote Opus audio stays silent until the last decoder is destroyed at the end of the call. Each failure and the breaker are logged with `RTC_LOG`. With a helper that dies on connect, an 11-source group call launches it 18 times in total and opens the breaker after about 2 s.
- **Helper priority:** an app's XPC service is throttled (task priority 4, realtime threads demoted to priority-4 timeshare) unless it is handling or holding a message from the app. `ProcessType` in the `XPCService` dictionary does not change this. The audio path uses shared memory and semaphores, not messages, so between handshakes the worker was not realtime. Under load it went unscheduled for hundreds of milliseconds. Each audio connection now sends an `audio_hold` request after its handshake. The helper keeps that reply until the session ends, which keeps the boost: task priority 31 and a realtime worker at priority 97, checked in a probe service. The worker reports its effective scheduling mode in the shared mapping, and the client logs once per connection if it is not realtime.
- **Hung video decode:** a native decoder can't be cancelled mid-call. After 200 ms the helper marks the payload faulted, so the client quarantines it; the client has already given up and reconnects with a new session. Audio and other video sessions keep running. The helper exits only if the decode is still running after 2 s.
- **Limits:** the helper exits on an audio operation stuck for 200 ms, a video decode stuck for 2 s, or a footprint above 512 MiB. One 20 ms watchdog timer checks every session and samples the footprint every 250 ms; it is suspended while the helper has no sessions.

## Measurements

These are upstream's figures (Telegram for macOS 13.3, before our 20 ms Opus packets); Nanogram has not re-measured them.

- **Lab, video:** the in-process and helper decoders were compared in the same run. For 720p/1080p VP8, VP9 and AV1, added p95 latency was 0.09–0.79 ms.
- **Lab, many streams and recovery:** twelve simultaneous 320×180 streams kept frame integrity and surface reuse. Recovery was checked with eight crashes and eight watchdog timeouts next to a healthy stream.
- **Lab, audio:** under 1 ms added p95 per decode.
- **Live calls, 2026-11-17:** in a group call and a 1:1 call, Opus decoding ran only in the helper, at about 0.3% CPU. Video from the iOS peers arrived as H.264/H.265.
- **Live group call under load, 2026-11-17 (load average ~87):** the client treated replies later than 200 ms as broken connections. That caused 72 reconnects with backoffs up to 3.2 s, and the breaker opened, silencing remote audio for the rest of the call. The cause was the throttled helper, see Helper priority.
- **Lab, stalls and load (in-process helper, `tests/run.sh`, `CALLS_AUDIO_HOG=36`):**

  | Case | Before | After |
  |---|---|---|
  | 300 and 600 ms stalls | 3 transports, 2 gate failures, 50 decodes not bit-exact | 1 transport, no gate failure, bit-exact, decoding resumes 0.2 ms after the helper answers |
  | Ten 250 ms stalls in 3.4 s | 5 transports, 4 gate failures | 1 transport, no gate failure |
  | Connection invalidated | Audio back after 110 ms | Audio back after 60 ms |
  | 36 busy threads, background-QoS worker | 6 transports, 5 gate failures, 292 of 300 ticks concealed | 1 transport, 264 ticks concealed |
  | 36 busy threads, realtime worker | — | 1 tick of 300 concealed |

## Open work

- RTP/RTCP parsing is still in the app. Moving it means moving the whole receive pipeline after SRTP decryption into the helper.
- The app still parses VP8 frame headers for QP. Skipping it needs a decoder-factory hook like tg_owt's `ShouldParseReceiveQp` (tg_owt `macos-m159` 6b8027bb) in klaipher/webrtc (one source, all three pins).
- The VP8/VP9 path has been exercised in the lab but not yet in a live call.
- Audio in the helper by default needs real Mac calls with loss (1:1 on 9.0.0, 1:1 on 10/11, a group call with DRED), in both editions, and a CPU measurement with our 20 ms packets (about 50 decodes and 50 inspections per second per remote stream).
- Once the helper is embedded there is no in-app fallback after the breaker opens; the "Sandboxed call audio" switch is the way out.

## Tests

`packages/CallsMediaIsolation/tests/bootstrap/run.sh <scratch>` builds the real helper sources into a sandboxed XPC service, signed ad hoc by default; `BOOTSTRAP_LAB_SIGN_IDENTITY` overrides the signer. The service gets a new test-only bundle identifier on every run and is embedded as `Contents/XPCServices/CallsMediaHelper.xpc`, so the real audio and video client transports find it the way the app does (`calls::helper::serviceName()`). The harness checks that:
- the client resolves the embedded helper to that identifier;
- lookups succeed before the drop and fail after it;
- the special port and the global are null and no name refers to the old port;
- 75 Opus packets decode bit-exact with the in-process Opus decoder under `audio_hold` without a "not realtime" warning;
- the sandboxed helper is bit-exact with in-process decoding (`tests/parity.hpp`): frame by frame (decode, FEC, PLC and DRED with bursty 15% loss) mono 20 ms and stereo 60 ms at `complexity:5`, the `Enabled` rollback and PLC disabled, and through two NetEqs for 3,000 ticks with every frame and statistic compared. A complexity-0 control must differ from the reference, so the check sees the deep PLC. `run.sh` fails without the `PASS parity frames mono 20 ms complexity:5`, `PASS parity frames stereo 60 ms complexity:5` and `PASS parity neteq mono 20 ms complexity:5` lines or with any `FAIL parity` line. DRED variants run when libopus has DRED (with `OPUS_DNN_WEIGHTS=<blob>` if it needs a blob);
- 12 VP8 frames decode into IOSurfaces;
- a second connection is accepted by the same helper process after the first closed.

`packages/CallsMediaIsolation/tests/run.sh` (also `tools/dev/tg test CallsMediaIsolation`, through `tests/run-tests.sh`) first runs `tests/forwarded_trials.py`, then builds and runs four suites, 300 s each at most:
- **Transport:** shared memory, deadlines and crash attribution.
- **Reconnect gate:** the backoff, the single probe, the breaker and the launch count for a dead helper, on a simulated clock.
- **Helper service:** the id read from an embedded `CallsMediaHelper.xpc`, no id without one, the two keys and their unset values (both on), stored values, and both switches off when no helper is found.
- **Audio:** the real transport, proxy and mixer against an in-process helper session. It covers:
  - a late decode keeping stream order (bit-exact with an uninterrupted decode);
  - 300 and 600 ms helper stalls and ten 250 ms stalls, which keep one connection, record no gate failure and stay bit-exact;
  - an invalidated connection recovering after the 50 ms backoff;
  - a dead helper backing off while NetEq holds its packets (`kPayloadPending`, `kTemporarilyUnavailable`), until the breaker opens;
  - audio isolation on by default, a stored false and a missing helper keeping the call's own factory;
  - NetEq: a missed decode failing no tick and not resetting the decoder; held frames and replayed packets not counted twice; held packets replaying within bounds (the newest 50 after playout started); the jitter buffer behind the proxy adapting to bursty arrivals as in the app;
  - the call's raw decoder trial values (and the weights only with the DRED trial) reaching the helper, nothing else; the channel count of the in-process factory; no PLC round trip without the trial;
  - bit-exact helper decoding at `complexity:5` (mono 20 ms, stereo 60 ms), on the rollback and with PLC disabled, and through NetEq;
  - DRED (when libopus has it): gaps rebuilt bit-exact in the helper, mono and stereo; unusable blobs rebuilding what the app would; the call's trial deciding; a parse off the playout thread not waiting; pieces from a dead session concealed; at most 16 parses held; DRED through NetEq, and not over a loss followed by a stall; a helper failing twice while it starts with DRED restarting without it, one that dies later keeping it;
  - the mixer under add/remove churn, and the video deadline.

  With `CALLS_AUDIO_HOG=<threads>`, the suite instead runs 6 s of decoding under that many busy threads, with a realtime and with a background-QoS helper worker. It compiles `neteq_impl.cc` from the staged WebRTC tree (`core-xprojects/webrtc/build/src`, from `submodules/webrtc`) so it tests the source the app links, and links the WebRTC and libopus builds from `core-xprojects`; without them the suite is skipped. `OPUS_DNN_WEIGHTS=<blob>` feeds a weights blob to the DRED cases; without it they use libopus's built-in weights and print `SKIP` if there are none.

`packages/CallsMediaIsolation/tests/neteq_inert.sh --base-git <full klaipher/webrtc clone> --base <revision before the NetEq patch>` (also from `run.sh` when `NETEQ_BASE_GIT` is set) proves that in-process decoders are unchanged: it compiles every NetEq source twice, from that revision and from the staged tree, links both against the same WebRTC and libopus archives, runs seven deterministic scenarios (deep PLC with loss, jitter and reordering; plain expand; stereo 60 ms; DTX; errors: two payload types and a switch, a flush, unknown payload types, empty payloads, duplicates, DTMF, sequence and timestamp wraps, an unknown-type first packet after the flush; receive times that disagree with the clock; DRED with a loss followed by a stall) and requires identical output, statistics included. The Mac's `submodules/webrtc` is shallow, so the base comes from a full clone.
