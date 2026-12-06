# How Nanogram for macOS differs from Telegram for macOS

Upstream: https://github.com/TelegramMessenger/telegram-macos (remote `telegram`), imported only as released code
(a shipped build-number bump; there are no tags) on the branch `upstream`. Merged: 13.2 (ec221d85, 2026-11-11) and,
on `nanogram/upstream-2026-11-26` only, release 13.3.0 (build 283603) up to 580fadbd (2026-11-30; it contains the
earlier unreleased 38309ec9 merge). Ours: `nanogram/integration` (this branch: 832 commits ahead of `upstream` 580fadbd at
2026-11-30, 977 files differ in `packages/`, `submodules/`, `Telegram-Mac/`). Overview: [NANOGRAM.md](NANOGRAM.md). Builds: [CHANGELOG.md](CHANGELOG.md).
Format: [docs/fork-records.md](docs/fork-records.md). Last checked against `git diff upstream..HEAD --stat`: 2026-11-30.

First version, assembled from NANOGRAM.md, docs/local-development.md and the CHANGELOG. Entries marked (check) were
not re-verified against the code; correct them on the next change in that area.

### Settings layer instead of project edits
- What: our build settings are passed with `-xcconfig` (deployment target 15.0, arm64 only, release optimization,
  edition conditions); upstream's project files and manifests change only by small marked hook lines.
- Where: `nanogram/Nanogram.xcconfig`, `nanogram/editions/`, `tools/dev/tg`, `tools/dev/nanogram/buildcheck.py`.
- Upstream: no. Sync: conflicts are rare because we leave their files alone; after a merge run `tg frameworks`, `tg warnings --update`, `tg check`.

### Native library builds
- What: the CMake libraries (tde2e, libjpeg-turbo) build with Ninja; dav1d's meson cross file is generated from `xcrun` (the checked-in `dav1d-arm64.meson` with a fixed Xcode path is deleted); framework stamps carry cmake/ninja/meson versions and `ccache=on|off`; `tg frameworks` routes CMake compiles through ccache (shared dir, `CCACHE_BASEDIR`); earlier tde2e hardening flags and the libjpeg-turbo swap live in the same scripts.
- Why: faster incremental and repeat builds, rebuild on Homebrew tool upgrades, no fixed Xcode path.
- Where: `core-xprojects/dav1d/dav1d/build.sh`, `core-xprojects/Mozjpeg/Mozjpeg/build.sh`, `core-xprojects/tde2e/tde2e/build.sh`, `scripts/framework-inputs.sh`, `tools/dev/nanogram/frameworks.py`.
- Upstream: no; these are upstream-owned scripts we edited (dav1d-arm64.meson deleted).
- Sync: conflicts are likely in those four scripts; keep the generated cross file, the Ninja generator and the stamp lines; tests `test_versions` (dav1d cross file), `test_fwcache` (stamp tests), `test_frameworks` (ccache env).
- Since 13.3 (580fadbd): upstream's units `nova-engine` (widget JavaScript engine from `submodules/nova`; nova's own script builds a universal archive, and our `core-xprojects/nova-engine/nova-engine/build.sh` then makes `NovaEngineFFI.xcframework` again from its arm64 slice, `macos-arm64`, which `framework-inputs.sh` and `tools/tests/widget-caps-lab/typecheck.py` name) and `litehtml-parser` (from twidget's `litehtml/html5`) run in `configure_frameworks.sh` and `fwcache`; upstream's path-prefix maps are kept (tde2e appends them to `HARDENING_FLAGS`); upstream's extra FFmpeg decoders (mjpeg, mjpegb, prores, mpeg4) are taken as Mac extras on top of the shared list (see "FFmpeg configure flags"); `scripts/prepare-lean-sync-core.py` (upstream) skips a core without `TelegramCore/SyncCore/generate-swiftpm.sh`. Our framework DerivedData stays in the stamp temp dir (upstream's `buildbox/cache-paths.sh` is used only by the engine scripts that source it).

### Two editions, identity, distribution
- What: `mas` (App Store/TestFlight) and `direct` (Developer ID, notarized dmg, Sparkle 2.10.1 from klaipher/nanogram-releases),
  both sandboxed; own bundle id and team; Telegram's update, crash-bot and store endpoints removed.
- Where: `nanogram/editions/`, `tools/dev/tg testflight|release-direct`, docs/local-development.md "Identity, credentials and editions", "Sparkle".
- XPC services: upstream 13.3's twelve service targets (WidgetService, LottieRenderService, ImageDecodeService, CodeHighlightService, MediaDecodeService, MediaDecodeStandbyService, DocumentService, DocumentFastService, DocumentRecognitionService, ModelPreviewService, TelegramUpdateDelta, CallsMediaHelper) take `org.klaipher.Nanogram.*` bundle ids from `NANOGRAM_BUNDLE_ID_<target>` in `nanogram/Nanogram.xcconfig`; `TELEGRAM_APP_ICON = AppIcon` is pinned there. The call-media client finds `CallsMediaHelper` by the embedded bundle's id at run time instead of upstream's `org.telegram.calls.RemoteVideo` (see "Sandboxed call video, audio in-process"); `tools/dev/tests/test_calls_helper.py` checks that both editions embed it, sandboxed, with the hardened runtime and that id.
- Database key (13.5 round, owner decision, 2e5e9969): upstream's device-bound database key (`submodules/BuildConfig/Sources/AppEncryptionParameters.m`) is never created or bound to a keychain item on the Mac: `configureDatabaseDeviceKey` (`Telegram-Mac/account/AccountManagerSetup.swift`) installs a read-only provider (`create: false`, `owner: false`), so the per-edition `PasscodeKeychainScope` cannot leave the shared data unreadable after an edition switch; a database already sealed with a key still opens. Tests: `tools/dev/tests/test_database_device_key.py`, and `LocalWipeTests.testTheAppsReadOnlyDeviceKeyProviderOpensAnOldDeviceBoundProfileAndLeavesTheFreshProfileWithoutAKey` in `tools/tests/passcode-integration` (a device-bound profile still opens; the fresh profile after Log Out and Erase gets a passcode-only envelope and no keychain item). Sync: keep the read-only provider when upstream changes this function.
- Wallet (13.5 round, 3b0f565c): the `mas` edition offers no wallet (App Review 3.1.5, as on iOS): `editionOffersWallet` and `walletIsAvailable(appConfiguration:)` in `Telegram-Mac/account/AccountContext.swift`; no wallet context, TON Connect prompt or wallet gift action in that edition. `direct` follows the server's `wallet_available`. Test: `tools/dev/tests/test_editions.py` `MasWalletGateTests`; sync: new upstream calls to `WalletConfiguration.with(...).isAvailable` must go through `walletIsAvailable`. ChatUI asks `chatWalletIsAvailable` (`wallet_available` and a wallet context), so the attach menu's Money item and the gram-transfer menu's Send Money do not show in `mas`. PeerInfoUI (Send Money), StarsUI (TON withdrawal to the wallet) and PasscodeUI (Lock Wallet) ask a fail-closed `walletIsAvailable: (AppConfiguration) -> Bool` hook (`PeerInfoUIHooks`, `StarsHooks`, `PasscodeCredentialHooks`, default false), which the app sets to `walletIsAvailable(appConfiguration:)` in `Telegram-Mac/packages-integration/hooks/{PeerInfoUI,Stars,PasscodeUI}HooksInstall.swift` (calls-isolation round). Sync: a new upstream `wallet_available` read in a package must go through such a hook (`MasWalletGateTests` scans the app and packages with no allow-list and asserts the three installer lines). `tools/tests/passcode-integration` compiles `PasscodeUIHooksInstall.swift` and `PasscodeCredentialHooks.swift` against its own stubs, so new app symbols there need a stub in its `IntegrationTests.swift`. `tools/tests/passcode-integration` stubs follow the Nanogram core, not upstream's: `migrateWalletKeychainScope(legacyItemsBelongToThisApp:environment:)` returning `PasscodeKeychainScope.Migration`, and the Share fixture's `ApiEnvironment.prefix`; `run.py` runs `PasscodeWalletGateTests` in its IntegrationTests target with `AppConfiguration`/`JSON` stand-ins. Sync: take upstream's changes to the suite and re-apply these stubs.
- Upstream: no.

### Shared core from the iOS repository
- What: `submodules/telegram-ios` is klaipher/nanogram `main` (history-free), not Telegram-iOS; tgcalls and webrtc come
  from our forks (one branch each, the same commits as iOS and Android); parity gate with the iOS repository.
- Where: `.gitmodules`, `docs/mac-core-paths.txt`, `tools/dev/parity/`, `tg core-bump`.
- tgcalls: `nanogram-shared` carries Telegram 13.2's engine changes (SCTP timer overrides, reflector candidate-IP default, `removeOutgoingChannel` fix); the 14.0.0 engine is not part of the Mac build, so its 13.2 changes only reach the iOS app. Records: the fork's `NANOGRAM-CHANGES.md`. Pin 73cc1f8d added the `ios/` exclude to `Package.swift` (the iOS bridge lives in the same tree); 7afc0b25 adds upstream defea4a (empty ssrc groups skipped). tgcalls 7087cac1 (klaipher/tgcalls `nanogram`, after 118958d5) adds the Mac-only call-media isolation hooks, a port of upstream 6301cf7: the Darwin video decoder factory and the engines' audio decoder factories are wrapped by `calls::video`/`calls::audio::wrapFactory` behind `#if defined(WEBRTC_MAC) && __has_include("CallsRemote{Audio,Video}.hpp")`, and the Mac-only `Package.swift` depends on `../../packages/CallsMediaIsolation` (product `CallsRemoteVideoClient`); iOS and Android have no such header and compile what they did before (fork records: "macOS call-media isolation hooks").
- Sync: core moves only through `tg core-bump`; see docs/local-development.md "The shared Telegram core".
- 13.3 (580fadbd) pins Telegram-iOS f58daae7, which no Telegram-iOS release contains yet (newest is release-13.2 = our core's base). Its `packages/SharedCore` needs the core's `TelegramCore/SyncCore` (Lean) and `third-party/lean-runtime`, and its code uses newer core APIs (`MediaResourceData.read()`, `MediaBoxContent`, `AccountManager.openReadOnly`, `MediaBox.protect`, `releaseMemory`) and symlinks new core files. The Mac stays on our core until Telegram-iOS releases a tag containing f58daae7.
- 13.5 (branch `nanogram/sync-13.5`, a50fec0f, not pushed): core c47006ec3 = iOS `sync/13.5` (SyncCore, lean-runtime, WebRTC M159), which unblocks the 13.3 merge; `docs/mac-core-paths.txt` adds `third-party/lean-runtime` and `third-party/svt-av1`. The 13.5 core's feed API is followed by NewsUI and LocalAgent (`requestsHeld: false`), and so is its News switch: the app config's `news_feed` (`enabled`/`premium`/`disabled`) instead of upstream 13.3.0's `dev` and `news_feed_enabled` (`packages/NewsUI/Sources/NewsUI/NewsFeedConfiguration.swift`, the AI assistant's `LocalAgentNewsAvailability`), and `tg test` / the frameworks runner run `scripts/prepare-lean-sync-core.py`. The `CallsMediaHelper` target and `packages/CallsMediaIsolation` build against `core-xprojects/webrtc/build/src` instead of upstream's `submodules/tg_owt/src`, without upstream's tg_owt-only `audio_decoder_opus_config.cc`, and the webrtc build passes dav1d (`TG_OWT_DAV1D_INCLUDE_PATH`) so `tg_owt` has the helper's AV1 decoder (ffa97c93); the client sources followed in the calls-isolation round (see "Sandboxed call video, audio in-process"). The M159 CMake lists and the dav1d option are on klaipher/webrtc `nanogram` (8da2553, 648e2a5, the pin since the 13.3.0 combined build). In the 13.3.0 fix round NewsUI also drives For You's 300-post window as iOS NewsScreen does (`loadAbove`, `showTop`, `setReadingPosition`, `itemsAbove`), fetches interest categories (`refreshInterestCategories`) and flushes Added's read mark (`flushRead`).

### One source per shared library (iOS, Mac, Android)
- Checks: the pre-push hook checks every pushed commit with `check_shared --ref` and refuses a stale core checkout; `build.sh` of webrtc preflights crc32c; the tgcalls `.gitmodules` entry is shallow.
- What: every shared native library has one source and one commit, listed in `shared/shared-libraries.json` of klaipher/nanogram-deps (the core's `shared/` submodule, reached at `submodules/telegram-ios/shared/`). The Mac builds the core's copies (via-ios-core) and has no vendored copy of them. Parity, the manifest check, the cache policy, the feature-parity and development-pipeline documents are no longer copied into this repository: `tools/dev/parity/parity.py` and `tools/dev/native/check_shared.py` are wrappers, and the pre-push hook runs `check_shared.py --side mac`.
- Where: `tools/dev/parity/` and `tools/dev/native/check_shared.py` (thin wrappers), `tools/dev/tg` (calls the shared tools: cachegc, worktree, perfgate, native-libs, module-settings, upstream-sync in `submodules/telegram-ios/shared/tools/`), `docs/mac-core-paths.txt` (iOS file, byte for byte).
- Highlighter: `CodeSyntax` compiles the fork's C++ core and its one `apple/Syntaxer.{h,mm}` (the Mac keeps no copy); OpenH264 is built from the core's klaipher/openh264 `nanogram` submodule (v2.7.0 plus H.264 level 6.0-6.2 and the sprite mode, off by default); rnnoise is the SwiftPM package in the core.
- Code highlighting service and on-device speech (13.5 round): `packages/CodeHighlightXPC` compiles libprisma and includes Boost.Regex from the core (`submodules/telegram-ios/third-party/libprisma/libprisma/libprisma`, `third-party/boost_regex/regex/include`, `BOOST_REGEX_MAX_BLOCKS=1536` as on iOS; 2285354a). `scripts/build-on-device-speech.sh` builds tinyasr and tinylid from the core's pinned submodules instead of fetching them at build time, and rebuilds when their sources change (bd18d0e4; test `tools/dev/tests/test_on_device_speech_shared.py`). Telegram's own libprisma (eabb829) throws out of `tokenize()` under `PRISMA_PROPAGATE_HIGHLIGHT_FAILURE` so the service fails an incomplete highlight; the shared libprisma (c9c36128) reports the same events in `TokenizeStats` instead, and `CHTokenize` fails when the depth cap or the search budget was hit, a search threw, or tokenizing was interrupted (`Sources/CodeHighlightNative/CodeHighlightNative.cpp`).
- Calls and WebRTC: `submodules/webrtc` = klaipher/webrtc `nanogram` (the tg_owt CMake build now lives at that tree's root; the Mac builds it from `build/src`, libyuv from the core, abseil with the fork's guarded lifetimebound workaround) and `submodules/tgcalls` is the commit iOS pins; the old klaipher/tg_owt is archived.
- Shared Swift/ObjC sources: the Mac packages HLSPlayback, SwiftMath, VP9Hardware, NanogramFeatures (link hygiene, search operators), RingBuffer, EDSunriseSet, QrStudioUI (logic files), SceneEffects (diamond, shaders, release policy) and the card logic of Stripe are symlinks (behaviour change, as on iOS: expired Visa, MasterCard and Other cards pass client-side expiry validation, and `validationStateForCard:` marks both expiry fields valid when either is invalid; BIN ranges 8600/9860 become Other instead of Unknown; owner to approve) into `submodules/telegram-ios` (iOS-reconciled files); AppKit views, the sticker reader, `LiquidGlassShapesTypes` and Svg stay per app.
- Widgets: `third-party/twidget` and `third-party/widget-sandbox` are klaipher/twidget and klaipher/widget-sandbox (`nanogram`), the same commits iOS and Android pin; QuickJS is klaipher/quickjs through the widget-sandbox fork (no local pin any more). Upstream 13.3 moved them to twidget 4e91abb4 (litehtml html5 parser) and widget-sandbox 914a5012 (`WidgetSandboxNova`, `packages/nova-engine`); both are merged into the forks (twidget 8a76284b = merge f24c32ff, widget-sandbox 204de742 = merge 3f32d2c2 with nested klaipher/quickjs 2e9ba705, which merges Telegram's QuickJS fbc91d85), so the Mac sees Telegram's widget API: the widget-sandbox Swift sources are 914a5012's byte for byte, the TwidgetRenderer sources 4e91abb's, and the fork's LiteHTML headers add only iOS-guarded API and `LHDocument(html:css:viewportSize:)`. As upstream, litehtml parses with html5ever (`LiteHTMLParser.xcframework`, universal, built by `core-xprojects/litehtml-parser/build.sh`, which `tg frameworks` also runs when `configure_frameworks.sh` does not); with it the fork's gumbo limits (400 open elements, input + 1 MiB of clones) do not apply and a document html5ever cuts short is not reported as truncated (Telegram's compat, as in 4e91abb). `TWIDGET_HTML_PARSER=gumbo` switches back to gumbo. twidget 724c7f42 (2026-12-06) is ahead of 4e91abb4 by Telegram-Android 13.4.4's core renderer fixes: the bot profile page reads the host's `surface` and `deviceSafeArea` (d6eabf2), a scripted layer keeps the overflow clip it moves under (3b6c9b1), and a widget keeps at most 1024 image URLs and 4 MiB of URL bytes (21f54c1; the fork's bound was 4096 and 32 MiB). All of these changes are in the fork's root `core/` and `tests/` (TwidgetCore, Android's renderer). The Mac's twidget package does not compile them (the Mac renders with `apple/Sources/LiteHTML`, which has its own `core/` headers), so Mac widgets behave as before, and the pin only keeps one commit for iOS, Mac and Android. `submodules/nova` (TelegramMessenger/nova-safe, https URL) is pinned as upstream pins it and is not yet in `shared-libraries.json` (`check_shared` warns). Upstream's `third-party/agent-desktop` (its Dictator app and CI harness) is not taken.
- Where (libraries): `submodules/CodeSyntax/CodeSyntax/CodeSyntax.xcodeproj`, `core-xprojects/OpenH264/OpenH264/build.sh`, `scripts/configure_frameworks.sh`, `Telegram.xcodeproj` (grammars.dat path), `.gitmodules` (twidget, widget-sandbox).
- Upstream: no.
- Sync: after a core bump, `docs/mac-core-paths.txt` is re-copied from the core; `native-libs.json` is the shared file in nanogram-deps (no copy here).

### Native sources shared with the iOS core, animated stickers on tlottie only
- What: libwebp is built from the core's `third-party/webp/libwebp` (no vendored tarball, no stale `build.sh`); libjpeg-turbo 3.2.1 is downloaded by URL and sha256 in `Mozjpeg/build.sh` (no vendored tarball); flatc 25.12.19 (the iOS pin) is built on first use by `scripts/prepare-flat-serialization.py` from the sha256-checked release archive (no committed binary); the dead OpenSSL `patch-conf.diff` and the stale `submodules/openssl` argument are gone. These files are upstream Telegram for macOS's own (`scripts/flatc` 24.12.23, `core-xprojects/libwebp/libwebp/build.sh`, `core-xprojects/openssl/OpenSSLEncryption/patch-conf.diff`, the libwebp and libjpeg-turbo tarballs), and we delete or replace them on purpose. flatc is cached per user in `~/Library/Caches/nanogram/flatc/25.12.19`; the first run needs network and cmake.
- Animated stickers render with tlottie always (as Telegram for macOS 13.2). There is no rlottie fallback, force switch or kill switch: the `macos_killswitch_disable_tlottie` server flag is ignored. Behaviour is the tlottie path of every release since 13.2.
- Where: `core-xprojects/{libwebp,Mozjpeg,boringssl}`, `scripts/prepare-flat-serialization.py`, `scripts/framework-inputs.sh`, `submodules/telegram-ios/shared/tools/native/native-libs.json`, docs/shared/w1-mac-native-sources.md.
- Upstream: yes, they are upstream's files.
- Sync: on upstream merges keep `scripts/flatc`, `libwebp/build.sh` and `patch-conf.diff` deleted (modify/delete conflicts resolve to delete), keep our `Mozjpeg/build.sh` and BoringSSL pbxproj shellScript edits, and compare any upstream flatc bump with `FLATBUFFERS_VERSION` in `prepare-flat-serialization.py`.

### Strictness and guardrails
- What: `packages/Nanogram*` build in Swift 6 with warnings as errors; upstream code may only lower its warning count;
  `tg check` as pre-push gate (crash-risk lint on changed lines, warning baseline, package tests).
- Where: `nanogram/warnings-baseline.json`, `tools/dev/lint/`, `tools/dev/tests/`.

### Security hardening
- What: sandboxed direct edition and hardened Sparkle updates, an isolated XPC sticker decoder (superseded by
  upstream's services in 13.3, unused), Lockdown Mode policy, memory-safety C flags, optional Enhanced Security entitlements.
- Where: `packages/NanogramDecoder`, `nanogram/entitlements/`, docs/decoder-isolation.md, docs/security-audit/.
- Since 13.3 upstream renders Lottie and decodes media, images, documents and code highlighting in its own XPC services; our NanogramDecoder switch and its `StickerImageDecodeHooks` seam were removed in the 13.3.0 fix round because nothing read them (the NanogramDecoder package and XPC target remain, unused; docs/decoder-isolation.md), and code highlighting still obeys `HardenedMediaPolicy.allowsCodeHighlighting` (`Telegram-Mac/packages-integration/bridges/CodeSyntaxKeyBridge.swift`). Remote VP8/VP9 call video decodes in upstream's `CallsMediaHelper` by default, remote call audio stays in the app (see "Sandboxed call video, audio in-process").
- Received PDF previews: a page over 4096 pt a side is rasterized at 1x instead of the display's scale, which on a Retina display exceeded the service's 8192 px limit and was refused (`packages/DocumentXPC/Sources/DocumentServer/DocumentParser.swift`, `renderReceivedPDFPreviewImage`; upstream refuses it).
- Upstream: partly.

### Runtime efficiency
- What: the M*/H*/R* items of the runtime-efficiency specs (chat-list and chat open latency, rendering, timers,
  power governor for calls, ScreenCaptureKit screen share, VideoToolbox paths) and PerfLab to measure them. (check)
- Where: docs/superpowers/specs/2026-11-02-macos-runtime-efficiency-specs.md, 2026-11-03-macos-round2-specs.md, docs/perflab/, `packages/PerfLab`.
- Also (round 3): closed chats are released (the history pipeline no longer holds `ChatController`; a live-controller counter and `chatControllerCreated`/`chatControllerDeinit` signposts prove it), `coalesceOnMain` at the chat header and the main window status, the first history transition prepared off main, the disk-write ledger rate-limited, and the shared signpost names emitted from the Mac call sites. Upstream has none of these. Where: `packages/ChatUI` (`ChatController`, `ChatControllerLifetime`, `ChatHistoryPreparePolicy`), `packages/TGUIKit` (`PerformanceSignposts`, `Window`, `Modal`, `TableView`), `packages/NanogramRuntime/DiskWriteReports.swift`. Round 3b adds: VP9 hardware sessions given back 2 s after the app is hidden and resumed with a replay, the 60 Hz player update on the display link, an LRU of Lottie cache maps with the map saved off the releasing thread, presence timers suspended for chats off the stack, and live tracking-area/observer counters (off in release unless `nanogram.liveObjectCounters` is set).

### Centered chat header
- What: opt-in (Settings > Nanogram Features > "Centered chat header", off by default). On: the glass title capsule is centered on the chat column, and the pinned and translate bars are a bounded capsule centered under it. Off: upstream 13.2, which anchors the title at the left and puts pinned, translate, search and Reopen Topic beside it (upstream #76, cfe7acc5). (check)
- Where: `packages/ChatUI` (`ChatHeaderLayout`, `ChatHeaderBubblesView.updateLayout`, `ChatControllerView.updateFrame`, `ChatHeaderState.fitsCenteredCapsule`); `ChatHeaderInlineLayout` stays for the off layout; the switch is `CenteredChatHeader` (`packages/NanogramRuntime`), read in `ChatControllerView` and `ChatHeaderBubblesView`. Capsule width is continuous in the window width, and it relayouts animated when the text width changes.
- Sync note: expect conflicts in `ChatHeaderBubblesView.swift`, `ChatController.swift` (`updateFrame`, `headerHeight`, `updateHeaderInsets`) and `ChatHeaderController.swift` at the next upstream merge; keep both branches (`centeredHeader` on our side, upstream code in the else paths).

### Features and switches
- What: Nanogram debug switches (experiments off by default except on-device voice transcription; listed inline on the Developer screen), HTML
  message widgets, iOS-style first display, accessibility work. (check)
- Where: `packages/NanogramDebug`, `packages/NanogramRuntime`, `packages/NanogramKit`, docs/accessibility/.
- Call experiments (hardware decode, hardware crop, native decode format, screen-share hardware encoder, thermal video limits,
  10-video cap in group calls, RNNoise-only group noise suppression) default to on in the Mac app; each can still be switched
  off on the Developer screen. Upstream has none of these. `packages/CallVideoLayer`.
- On-device voice transcription is the default for every account, Premium included, as on iOS (13.5 round, bd18d0e4): `SpeechModels.localVoiceTranscription` and the Data and Storage row default to on-device; the server transcribes only when the user turns it off for the account. Upstream 13.3 defaults Premium accounts to the server (`?? !isPremium`).

### Nanogram Features screen, search operators, link hygiene
- What: Settings > Nanogram Features lists the user-facing Nanogram options (search operators, link hygiene, system picture-in-picture, isolated sticker decoding, on-device translation and transcription, wide-gamut photos, centered chat header (off by default)). In-chat search understands `from:`, `before:`, `after:`, `date:`, `type:`. Links can lose tracking parameters when opened or copied, and t.me / tg:// links can ask first. Ideas from Mercurygram (GPL-2.0 Android, GPLv3+ mdesktop), reimplemented; no code copied. (check)
- Where: `packages/NanogramFeatures` (symlinks to the iOS core's NanogramFeatures: `SearchOperators`, `LinkHygiene`), `packages/NanogramRuntime` (`SearchOperatorOptions`, `LinkHygieneOptions`: only the switches), `packages/NanogramDebug` (`isUserFacing`), `packages/SettingsUI` (`NanogramFeaturesViewController`, `DeveloperHooks.nanogramFeatureSections`, one row in `AccountViewController`), `packages/ChatUI` (`ChatController` search request, `ChatSearchOperators`, `WPLayout`), `Telegram-Mac/utils/InAppLinks.swift`. Docs: `docs/specs/search-operators.md`, `docs/specs/link-hygiene.md`, `docs/mercurygram-port.md`.
- Review fixes: shared search grammar (Mercurygram `2b77cb2a5`, GPL-2.0, reimplemented), shared tracking list (Mercurygram `b469f4644`, GPL-2.0, reimplemented), both on-device switches default off (`translation.onDevice` gates macOS 26 too), per-switch energy stats on the Developer screen, own icon and plain descriptions for the screen. Model download progress UI is not built; model sizes in the descriptions are rough estimates. On-device switch ON: Translate window never uses the server, transcription never uploads (Premium included); the live whole-chat translation in the shared core can still fall back to the server (core change pending). Energy sampler stays Mac-local until the core pin has iOS's `EnergyNumbers`. Files: `NanogramRuntime/SearchOperators.swift`, `LinkHygiene.swift`, `ChatUI/ChatSearchOperators.swift`, `Translate/OnDeviceTranslation.swift`, `LocalAudioTranscription.swift`, `NanogramDebug/NanogramEnergy.swift`, `SettingsUI/DeveloperNanogramSections.swift`, `AccountViewController.swift`.
- Sync note: the upstream hooks are the `AccountViewController` row, the `searchRequest` closure in `ChatController`, and three lines in `InAppLinks.swift` (`execute`, `.external`, `resolveLink`).

### Branding
- What: Nanogram name and Sphere app icon in both editions, Telegram-owned endpoints removed; a lint keeps Telegram's name and logo out.
- Where: `nanogram/NanogramAppIcons`, `tools/dev/lint/branding.py` (check).

### Upstream bug fixes
- What: PollResultsUI's test target no longer links `InputView` directly next to SharedCore. Telegram's manifest did, which made Xcode build InputView and everything under it (35 products, the Lean runtime included) as separate frameworks; the Lean runtime then failed to link, because the 29 standard-library functions it calls live in LeanSyncCoreC. The tests reach InputView through SharedCore, as the package's sources do.
- Where: `packages/PollResultsUI/Package.swift` (test target), `packages/PollResultsUI/Tests/run-tests.sh`.
- Upstream: yes (test-only defect in Telegram 13.3.0's manifest; could be sent as is). Sync: a SharedCore member product must reach a target that also links SharedCore only through SharedCore; drop such a direct product again if a merge brings it back.
- What: app-config keys read with the wrong type or key: `starref_start_param_prefixes` (server sends a list, default `_tgr_`, also used when the list is empty or has no strings; upstream read a string with fallback `_tgref_`, so affiliate links never matched), `hidden_members_group_size_min` (integer, default 100; upstream read a string, so always 1), `group_profile_bg_icon_level_min` (key had a trailing space), `channel_autotranslation_level_min` (fallback was the wear-gift level).
- Where: `packages/TelegramContext/.../AppConfigurationValues.swift` (`AppConfigValueParsing`), `Telegram-Mac/utils/InAppLinks.swift`, `packages/PeerModerationUI/.../ChannelMembersViewController.swift`, `Telegram-Mac/account/AccountContext.swift`.
- Upstream: yes (upstream Telegram for macOS bugs; could be sent as is).
- What: protected images (channels with saving and copying turned off) keep their protection layer at the image view's size when the view is resized with `setFrameSize`; upstream left it 0×0, so those images showed grey.
- Where: `packages/TGUIKit/Sources/TransformImageView.swift` (`setFrameSize`).
- Upstream: no (upstream bug in 13.1.0; could be sent as is).
- What: the peer pill shown when hovering a t.me/@username link closes when the pointer leaves it or the chat scrolls
  (upstream kept it until a click). `AppMenu.dismissOnPointerExit` polls the pointer on the menu's 0.05 s tick
  (`closeIfPointerOutside`, the zone between the hover point and the pill counts as inside) and closes on scroll.
- Where: `packages/TGUIKit/Sources/AppMenuController.swift`, `AppMenu.swift`, `Telegram-Mac/utils/InAppLinks.swift` (bfca02af).
- Upstream: no (upstream bug; could be sent as is).
- Sync: since upstream #208 (38309ec9) menus are `MenuSurface` views in one `MenuHostWindow`: the zone uses
  `screenFrame` and the scroll handler sits on the host (`makeHost`). `AppMenuController` is `@MainActor` here
  (87dc1b4d), so upstream's new non-isolated calls into it (the pass-through `Timer`, `AppMenu.keepOpenOnNextMouseUp`)
  go through `MainActor.assumeIsolated`.

### Early upstream picks
- What: 15 telegram-macos master commits taken before their release (#117, #188, #205, #211, #212, #214, #216, #223,
  #225, #231, #233, #235, #237, #238, #239), and our fixes on top: code-block copy refused for protected layouts in the
  chat layer engine (since 38309ec9 replaced by upstream's own #226, which shows the copy notice), IME keys never reach window key handlers, wider Quick Look warning list, the peer-to-peer call
  rule is sent to the server, DevicesContext removes its listeners on `devicesQueue`.
- Why: content protection, privacy and data-safety fixes worth having before upstream's next release.
- Where: branch `upstream-picks` (b300aee8..5907a07b); review `nanogram-macos-recon/2026-11-05-upstream-picks-review.md`.
- Upstream: the picks are upstream's; our five fixes could be sent as is.
- Sync: at the next release merge the picks resolve as already applied (`git cherry` shows them); keep our follow-ups
  (`Window.keyBelongsToInputMethod`, the `.voiceCallsP2P` request) and re-run
  `tools/tests/{privacy-page-save,translate-copy-restriction,file-preview-warning}` and `TGUIKitTests`.
  Upstream deleted 38 `tools/tests` harnesses in c5f866ae (2026-11-17); we keep the four that guard our follow-ups
  (file-preview-warning, privacy-page-save, remove-recent-emoji, translate-copy-restriction), so a later upstream
  change there is a modify/delete conflict: keep ours.

### Guarded HLS playlist parsing, bounded HLS fetches, chat export offline fallback
- What: HLS playlist byte ranges use overflow-checked arithmetic and throw instead of trapping; every segment and init range
  must lie inside the file; bandwidth and level dimensions are clamped; playlist and range fetches stop after 5 retries;
  chat export decides copy protection from cached data when the refresh fails or times out (protected or unknown stays refused).
- Why: a hostile playlist crashed the app, also during chat-scroll preload; unsatisfiable ranges refetched forever; export needed the network.
- Where: `submodules/telegram-ios/submodules/HLSPlayback/Sources/{HLSMediaPlaylist,HLSLevel}.swift` (the Mac package symlinks it), `packages/TelegramMedia/Sources/{HLSVideoContent,HLSVideoNativeContentView}.swift`, `HLSNative/HLSNativePlaylistLoader.swift`, `packages/ChatExportUI/Sources/ChatExportUI/ChatExportManager.swift`, key `ChatExport.Unverified`.
- Upstream: the HLS files are upstream's 13.2 code with small edits; export gate is ours.
- Sync: keep the `rangesFit`, `addingReportingOverflow` and `hlsBoundedRetry` call sites when upstream's lines change; add the key to the generated `Localizable.swift` on the next `tg` localization run.

### Message widgets off by default
- What: one switch (`MessageWidgetsSwitch`, `UserDefaults.standard` key `nanogram.messageWidgets.enabled.2`, default off, Developer screen row "Message widgets") gates every path that can run a widget: chat rows (`TelegramMediaWidget`, local `htmlBubbleState`, bot HTML documents and their auto-fetch), inline-result widget previews, the mini-app share preview, the full-screen page, demo chats, `tg://voxelclash`, the multiplayer demo client, and the engine, validator and shell prewarm in `HTMLBubbleState`. Off, a widget message is an upstream "unsupported" or plain text row. The widget engine service fallback name is now `org.klaipher.Nanogram.WidgetEngine` (xcconfig `NANOGRAM_BUNDLE_ID_WidgetEngineService`).
- Why: widgets run a bot's script with no tap; a public report shows native code execution through the engine and Telegram's fixes do not close it.
- Where: `packages/HTMLBubbles/Sources/HTMLBubbles/MessageWidgetsSwitch.swift` (switch and pure decisions), `HTMLBubbleState.swift`, `HTMLDemoChatContents.swift` (upstream removed `HTMLBubblePage` in 13.3); `packages/ChatUI/Sources/ChatUI/{ChatRowItem,ChatHTMLRowItem,ChatHTMLDocumentRows,ContextListRowItem,InputContextHelper,ChatNavigationLab,ChatController}.swift`; `packages/ChatListUI` (`ChatListController`, `PeersListController`); `packages/SettingsUI` (`DeveloperHooks`, `DeveloperViewController`); `Telegram-Mac/app/AppDelegate.swift`, `Telegram-Mac/packages-integration/hooks/{BrowserHooksInstall,ChatUIHooksInstall,DeveloperHooksInstall,WidgetEngineInstall}.swift`, `nanogram/Nanogram.xcconfig`.
- 13.3.0 fix round: the bot profile widget page that 13.3.0 shows in place of a bot's profile follows the switch too, as iOS 13.5 does (`packages/PeerInfoUI`, `BotProfileWidgetPolicy`: entries, title bar, action bar, more-menu; an open profile rebuilds on `MessageWidgetsSwitch.didChangeNotification`).
- Upstream: all edits are one-line guards or small additions around upstream code; the switch file is ours. `third-party/widget-sandbox` is untouched (its `SandboxEngine.make` runs the engine in process when no remote factory is set, so our side never reaches it while the switch is off).
- Sync: after a merge grep for `MessageWidgetsSwitch` and keep each guard; a new upstream path that builds `ChatHTMLRowItem`, `HTMLBubbleState` or a `WidgetBubble` needs one too. 13.3 added guards on the remote-renderer paths of `HTMLBubbleState`, on `ChatWebWidgetRowItem` and the lockdown widget rows; upstream's engine target is now `WidgetService` (bundle id `org.klaipher.Nanogram.WidgetService`), while `WidgetEngineInstall` keeps our fallback service name.

### Launch at login (on by default)
- What: the app registers itself as a login item once (`SMAppService.mainApp`, sandbox-safe) on the first launch after the update; Settings > General has a switch "Launch at login". Off unregisters and nothing re-registers afterwards; a login item the user removed in System Settings is not restored. The row subtitle adds the Login Items hint when macOS reports "requires approval". Keys `nanogram.launchAtLogin.enabled` and `nanogram.launchAtLogin.defaultApplied`. Debug builds skip it.
- Why: iOS and Mac share the bundle id, so iPhone Mirroring stops forwarding the iPhone's notifications once the Mac app is installed, and the Mac app (no push) shows banners only while running.
- Where: `packages/NanogramKit/Sources/NanogramKit/LaunchAtLogin.swift`, `packages/SettingsUI/Sources/SettingsUI/{LaunchAtLoginHooks,GeneralSettingsViewController}.swift`, `Telegram-Mac/packages-integration/hooks/SettingsHooksInstall.swift`, `Telegram-Mac/app/AppDelegate.swift`, keys `Nanogram.LaunchAtLogin.*`.
- Upstream: no (small guarded addition to the General screen and one call in `applicationDidFinishLaunching`).
- Sync: keep the `LaunchAtLoginHooks.installed` row and its `launchAtLoginRefresh` argument when upstream edits `GeneralSettingsViewController`; add the strings to the generated `Localizable.swift` on the next localization run.

### Incoming call window, notification and lifecycle
- What: a ringing call makes the call window itself join every Space and, untested and possibly not for other apps' full-screen Spaces (it is not a non-activating panel), full-screen apps (level `.statusBar` while ringing, normal again after; the separate card was removed 2026-11-14), posts a time-sensitive notification with Accept/Decline, bounces the Dock icon, and the ringing window is shown without the animated transition. Closing the call window while ringing declines, after a busy/disconnected end it removes the session; a new ring replaces an ended session and answers `.busy` only when a live call exists.
- Why: the Mac could ring invisibly (other Space, full screen, hidden app) and a stuck session made it decline every later call silently.
- Where: `packages/PrivateCallScreen/Sources/{PeerCallWindowPolicy,PeerCallScreen}.swift`, `packages/NanogramRuntime/Sources/NanogramRuntime/{IncomingCallPolicy,IncomingCallNotification}.swift`, `Telegram-Mac/account/{IncomingCallPresenter,SharedWakeupManager,SharedAccountContext}.swift`, `Telegram-Mac/utils/UNUserNotifications.swift`, `packages/TelegramCallsCore/.../PCallSession.swift`, `packages/CallsUI/.../{CallScreenController,PCallLaunch}.swift`, `packages/CallVideoLayer/Sources/CallWindowTransition.swift`, `SharedAccountContextProtocol.dropCrossCall(ownedBy:)`; commits 4d62949a, 1911058b.
- Upstream: no (Nanogram-specific); the `.missed` busy drop and the `isUpdating` gate in `SharedWakeupManager` are upstream lines we changed.
- Sync: re-apply the ring pipeline in `SharedWakeupManager.updateRindingsStatuses` and the `closeInterceptor` in `PeerCallScreen.init`; tests `IncomingCallPolicyTests`, `PeerCallWindowPolicyTests`.
- End/Decline order (2026-11-14): the call window's `endcall` holds the session strongly and hangs up before marking it removable (`peerCallEndSteps`). Upstream marks it removable first on a weak reference; the synchronous window teardown then frees the session, whose `deinit` discards the call as `disconnect` and the hang-up never runs, so the other side shows "Call failed". Upstream bug, kept fixed here; re-apply in `CallScreenController.callScreen` after a merge. The notification Decline in `IncomingCallPresenter.respond` uses the same steps.
- Reverted 2026-12-06 (owner: GIFs in the panel played once and then hung; timers that stop visible animation hurt the UX): the GIF tile path is upstream's again. `SoftwareVideoLayerFrameManager` asks the media service for VideoToolbox for every non-VP9 tile (no 16-slot budget, no 320 px minimum: H5) and enqueues the latest due frame; `takeSampleBufferLayer` makes a fresh `AVSampleBufferDisplayLayer` per tile (no pool of reused layers: H25); `GIFContainerView` plays while its window is key (or `ignoreWindowKey`) and the tile is in view (no occlusion, hidden-app or screen-sleep gate: R2-3 for GIF tiles). `PlaybackVisibility` (chat media, round videos, avatars, service media) keeps its key-window, window-occlusion and hidden-app checks but no longer has the screen-sleep/screen-lock flag, which could stay set after a missed wake or unlock notification and stop every autoplay until relaunch (the occlusion state already covers a sleeping or locked screen). The shared display link (`SharedDisplayLinkDriver`) builds a new screen display link when the app becomes active and after the screens or the system wake, so a link that went silent cannot keep animations frozen.

### Media and power efficiency (MAC-POWER-1, MAC-IMAGE-1/2, MAC-VISION-1, MAC-MEDIA-1)
- What: video export holds a user-initiated activity and QoS (no App Nap throttling of a send in progress); photo send and WebP size reads stream through ImageIO instead of loading and decoding whole files; subject lift shares one CIContext; async video first-frame thumbnails behind a Debug Settings switch (off).
- Where: `packages/ImageCanvasUI` (`UserInitiatedActivity`), `packages/ChatHistoryModel` (`PhotoSourceReading`), `packages/TextRecognizing/SubjectLifting.swift`, `packages/TelegramMediaUtils` (`VideoFirstFrameGenerator`).
- Since 13.3: photo send and WebP size reads use upstream's XPC image probe (it fixes the same full decode; `PhotoSourceReading` is unused), subject lifting runs in upstream's document service, GIF and WebM sticker decoding run in upstream's media service (our VP9 hardware sticker path only serves export now).
- Upstream: no.

### Concurrency cleanups (modernization review)
- What: `activate()` instead of `activate(ignoringOtherApps:)` (28 sites); `FilePanels` uses `allowedContentTypes`; the share extension no longer blocks main on two semaphores (`continueLaunch`); `TabAllBadgeItem` caches the account count; the four export wait helpers are one `ExportBlocking`; `DecoderQuarantine`/`ReplyBox` are checked `Sendable`; the four packages named by the spec build with `StrictConcurrency` warnings.
- Why: deprecations, latent main-thread hangs and unchecked concurrency.
- Where: `TelegramShare/ShareViewController.swift`, `packages/ChatListUI/.../TabBadgeItem.swift`, `packages/ChatExportUI/.../ExportBlocking.swift`, `packages/FilePanels`, `packages/NanogramDecoder`, leaf `Package.swift` files.
- Upstream: the activate sites, `ShareViewController`, `TabBadgeItem` and `ChatExportManager` are upstream lines we changed.
- Sync: re-apply the semaphore removals in `ShareViewController` and `TabAllBadgeItem.makeView` after a merge; any new `activate(ignoringOtherApps:)` from upstream becomes `activate()`.

### Experimental modernization flags (macOS UI)
- What: four opt-in flags, all default off (`defaults write <bundle id> nanogram.experimental.<flag> -bool YES`): `deferredResizeRelayout` (chunked table relayout after live resize), `scaledImageCaches` (photo cache limits scale with memory), `coalescedMediaProgress` (30 Hz, 1% progress updates), `mediaFilePromiseDrag` (NSFilePromiseProvider for dragging media out). Also fixes `TableView.remove(range:)` (MACOS-LIST-2), not behind a flag.
- Where: `TGUIKit` (`ModernizationFlag.swift`, `TableRelayoutPlan.swift`, `TableView.layoutItems`, `TableView.remove(range:)`), `TelegramTheme/PhotoCacheSizing.swift` (+ `TelegramThemeShare` symlink), `TelegramMediaUtils/CoalescedProgress.swift`, `ChatUI/ChatMediaFilePromise.swift`, `ChatFileContentView`, `ChatInteractiveContentView`, `ChatMediaContentView`.
- `mediaFilePromiseDrag` writes plaintext (`MediaBoxContent.copyItem`, media is encrypted at rest since 13.3) and leaves files Lockdown does not allow to upstream's confirm-export drag.
- Upstream: no.
- Sync: conflicts possible in `TableView.swift` and `ChatMediaContentView.swift`.

### Round videos like iOS (480 px, 1.2 Mbps)
- What: circles are recorded at `max(server diameter, 480)` px (even, at most 640), `max(server video_bitrate, 1200)` kbps and `max(server audio_bitrate, 64)` kbps, 30 fps (fixed frame duration), on the session's existing preset chain. The size sent with the message is the real writer size. Upstream follows the server values (384 px, 1000 kbps).
- Where: `packages/MediaRecorderUI` (`RoundVideoEncodingPolicy.swift`, `VideoRecorderPipeline.swift`, `ChatRecordingState.swift`) and the renderer's even output side in `TGVideoCameraMovie`.
- Upstream: no; `VideoMessageConfig` and the server reading are untouched.
- Sync: re-apply the policy calls in `VideoRecorderPipeline` (init, `_configureFps`, `configureRecorderTracks`, `writerSide`) after a merge.

- libopus builds from the core's xiph/opus v1.6.1 submodule with CMake + Ninja and the shared options from nanogram-deps (`shared/opus/opus-options.sh`, NEON presumed; OSCE speech enhancement compiled in behind the opt-in "Enhance voice messages" switch), floating point (was fixed-point); libwebp builds with Ninja (2026-11-14). Where: `core-xprojects/libopus`, `core-xprojects/libwebp`. Upstream: no. Sync: keep ours.

### Unread counters confirmed while on screen (macOS)
- What: the chat list and an open chat or forum topic report which unread mention, reaction and poll-vote counters they show; the 13.5 core asks the server again only for counters on screen (it dropped the account-wide check), and only while the window is visible.
- Where: `packages/ChatUI/Sources/ChatUI/VisibleMessageCounters.swift`, `packages/ChatListUI/Sources/ChatListUI/ChatListMessageCounters.swift`, `ChatListController`, `ChatController` (`AccountViewTracker.updateVisibleMessageCounters`, `updateMessageCounterContextShown`, `endMessageCounterContext`), as iOS `ChatListNode` and `ChatController` do.
- Upstream: no (Telegram for macOS 13.3.0 targets an older core and makes none of these calls).
- Sync: keep the calls when upstream changes the chat list's visible-range handling or the chat's appear/disappear.

### Opus speech enhancement in the media decode service
- What: MediaDecodeService's open request carries a versioned `MediaDecodeOpenOptions` (Opus complexity, bandwidth extension) on two added selectors next to upstream's unchanged `open`/`openInput`; the service's FFmpeg opens Opus audio playback with `osce_complexity`/`osce_bwe` when they are set, and TelegramMedia sets them from `OpusSpeechEnhancement` for playback only.
- Where: `packages/MediaDecodeXPC` (`MediaDecodeProtocol.swift`, `MediaDecodeClient.swift`, `MediaDecodeService.swift`, `MediaDecodeFFmpeg.c`), `packages/TelegramMedia` (`IsolatedMediaFrameSource`, `IsolatedMediaInput`, `ChunkMediaPlayerV2`).
- Upstream: no; with the switch off the traffic is upstream's.
- Sync: keep the added selectors and options when upstream changes the decode protocol.

### Share extension reads shared files mapped
- What: shared files go to the upload mapped (`ShareAttachmentMedia.fileData(at:)`, `.alwaysMapped`) instead of read whole (2de7059a; re-applied on 13.3.0's `prepareMedia` in the fix round); images stay on upstream's isolated decode.
- Where: `TelegramShare/SESelectController.swift`, `tools/dev/tests/test_share_attachment_reads.py`.
- Upstream: no (upstream reads the whole file with `Data(contentsOf:)`).

## One Send Report button (macOS)
- What: Help > Send Report… bundles app logs with critical logs, call logs, crash and hang reports, MetricKit reports and debug-switch values into one zip with a README (Mac model, chip, macOS, app build). A note before sending lists what is included; no messages, contacts or phone numbers. The crash card and the Developer screen use it too; the four fine-grained exports stay on the Developer screen only.
- Where: `packages/NanogramDebug` (`NanogramReport.swift`, `NanogramReportReadme.swift`, `NanogramReportMenu.swift`, the `fullReport` kind) and the hooks in `Telegram-Mac/packages-integration/hooks`.
- Upstream: no, Nanogram-only.
- Sync: none beyond keeping the hook installs.

## Energy numbers and inline debug switches (macOS)
- What: the report zip gains `energy.txt` (CPU time, billed and task energy, instructions, cycles, wakeups of the app process since launch and per experiment switch since it last changed; battery, power source, Low Power Mode, thermal state). The Developer screen lists all Nanogram switches inline, generated from `NanogramDebugSettings`; the separate debug-switches window is removed.
- Where: `packages/NanogramDebug` (`NanogramEnergy.swift`, `NanogramExperimentEnergy.swift`, `NanogramReport.stage(extraFiles:)`), upstream hook: `DeveloperHooks.nanogramSections` and one `nanogramDeveloperEntries` call in `DeveloperViewController.swift` (rows in the new `DeveloperNanogramSections.swift`), `Telegram-Mac/packages-integration/hooks/DeveloperHooksInstall.swift`.
- Sync note: upstream `DeveloperViewController.swift` conflicts are small: the NANOGRAM block, the `nanogramChanged` argument, `nanogramRevision` state.

## Store purchase policy (macOS App Store edition)
- What: `StorePurchasePolicy` (one switch, `StorePurchasePolicy.current`) turns off every purchase entry point for Telegram-owned products (Premium, Premium gifts and giveaways, Stars and TON top-ups, ads top-up) in the `mas` edition; the direct edition is unchanged.
- Where: `packages/TelegramContext/.../StorePurchasePolicy.swift` (tests in `packages/NanogramKit/Tests`, via symlink), guards in `PremiumLimitConfig`, `AccountContext` (`PremiumConfiguration`, `premiumIsBlocked`), `PremiumBoardingController`, `Star_ListScreen`, `GiftingController`, `MultiGiftPremium`, `AddTonBalanceController`, `BoostChannelModalController`, `ChannelBoostStatsController`, `Fragment_BalanceRowItem`, `InAppLinks.swift`, `app/main.swift`.
- Upstream: yes (their files carry small guarded lines). Sync: keep the `StorePurchasePolicy` guards when upstream touches those screens.

### Mac TLS and crypto: OpenSSL 3.5.9 replaced by the shared BoringSSL
- What: the Mac links one BoringSSL (klaipher/boringssl `nanogram` 1c764cec, official 0.20261105.0) built from the core's `third-party/boringssl/src` with CMake, like iOS and Android. WebRTC (klaipher/webrtc now builds `boringssl_certificate.cc` and `boringssl_identity.cc` on the Mac), libsrtp, tde2e, tgcalls and the MTProto RSA/BN code all use it. `core-xprojects/openssl` and `webrtc/build-gn.sh` are deleted; `Telegram-Mac/app/main.swift` no longer calls `OPENSSL_init_crypto` (a no-op in BoringSSL).
- Where: `core-xprojects/boringssl`, `Telegram.xcodeproj` (library paths), `scripts/{configure_frameworks,framework-inputs,xcode27,setup_build_env}.sh`, `tools/dev/nanogram/doctor.py`, packages' `coreLibraries`, `run-tests.sh` files, `submodules/telegram-ios/shared/tools/native/native-libs.json`.
- Upstream: no. Upstream uses OpenSSL on the Mac.
- Sync: keep `core-xprojects/boringssl` and the `-lcrypto/-lssl` paths `core-xprojects/boringssl/build/boringssl/lib`; resolve upstream edits to `core-xprojects/openssl` as deleted. The test helper `LibCryptoEncryptionProvider.swift` in the core still dlopens Homebrew openssl@3 (tests only, not shipped).

### Rust libraries: one combined static library
- What: tlottie, mtproto-engine and wallet-engine are linked as one fat-LTO staticlib (`nanogram-rust`), so std exists once; no duplicate `rust_eh_personality`. The wallet-engine keeps `opt-level 3`. Repair: `configure_frameworks.sh` deletes a unit's build directory when outputs are missing or inconsistent, and the NanogramRust script phase also reruns when the xcframework is missing.
- Where: `core-xprojects/{nanogram-rust,wallet-engine,mtproto-engine}`, `packages/{RustLibraries,WalletEngine,TLottie}`, `scripts/{framework-inputs,configure_frameworks}.sh`, `tools/dev/nanogram/{fwcache,frameworks}.py`, the core's `third-party/nanogram-rust` and `submodules/MTProtoRustEngine/Package.swift`.
- Upstream: no (the engines are separate libraries upstream).
- Sync: keep the `tlottie` unit and `core-xprojects/tlottie` deleted; the core's `MTProtoRustEngine/Package.swift` points at `packages/RustLibraries` (a Mac-only path; iOS builds it with Bazel).

## Send a contact from the attach menu (macOS)
- What: the attach menu has a "Contact" entry (shown where Location is, permission-checked) that opens the contacts picker and sends the chosen contact as a contact card, as on iOS.
- Where: `packages/ChatUI/.../ChatInputAttachView.swift`, `ChatNavigationHooks.swift` (`showContactPicker` hook), `Telegram-Mac/packages-integration/hooks/ChatUIHooksInstall.swift` (uses `selectModalPeers`, then `chatInteraction.shareContact`).
- Upstream: no.

## View-once and self-destruct timer for photos and videos (macOS)
- What: in a private 1:1 chat, the send-preview menu has "Send with Timer" for a single photo or video: View Once, or 3 s to 60 s. Not offered for albums, files, GIFs/round videos, paid media, groups, channels, secret chats or Saved Messages (iOS rule `chatMediaGalleryHasTimer`). The attribute has no countdown start, so the countdown starts when the recipient opens the media (as on iOS).
- Where: `packages/PreviewSenderUI/.../PreviewSenderController.swift` (menu, `send(autoremoveTimeout:)`), `ChatUI/.../ChatInterfaceInteraction.swift` (one-shot `pendingMediaAutoremoveTimeout`), `ChatController.swift`, `ChatHistoryModel/.../SenderController.swift` (`Sender.enqueue(autoremoveTimeout:)`). Test fixtures updated (media-preview-context, media-send-observation, preview-pending-actions).
- Upstream: no.

## Share a video from its playback time (macOS)
- What: sharing a video of 10 minutes or longer from the media viewer adds "Start at m:ss" (current position, off by default) to the picker's Send menu; when on, the recipient's video opens at that time (`ForwardVideoTimestampAttribute`), as on iOS. Only the media viewer has a playback position on Mac.
- Where: `packages/ShareUI/.../ShareModalController.swift` (`ShareMessageObject.videoStartTimestamp`), GalleryUI (`MGalleryVideoItem.shareStartTimestamp`, `GalleryHooks`, `GalleryViewer`), `SenderController.swift` (`forwardMessages(videoTimestamp:)`), `GalleryUIHooksInstall.swift`.
- Upstream: no.

## Clear recent emoji (macOS)
- What: the Recent header of the emoji panel (emoji and stories modes) has a clear button that removes all recently used emoji, standard and custom; skin tones are kept. Mac keeps recents in `RecentUsedEmoji` app preferences, so both that and the core list are cleared.
- Where: `packages/EntertainmentUI/.../EmojiesController.swift`, `packages/InAppSettings/.../RecentUsedEmoji.swift` (`clearUsedEmoji`). Test: remove-recent-emoji.
- Upstream: no.

## Remove single recent hashtags and apps (macOS)
- What: right-click a recent hashtag suggestion to remove it (`removeRecentlyUsedHashtag`). "Remove from Recent" on a recent app in Search now removes it from recent apps (`removeRecentlyUsedApp`); it used to remove it from recent searches instead.
- Where: `packages/ChatUI/.../ContextHashtagRowItem.swift`, `packages/ChatListUI/.../SearchController.swift` (`peerContextMenuItems(isRecentApp:)`).
- Upstream: no.

## Topic notification exceptions (macOS)
- What: in Settings > Notifications, right-click a forum's exception and choose "Topic Exceptions" to see its per-topic exceptions and remove one or all (list and remove only, like the core of iOS NotificationExceptionsScreen).
- Where: `packages/SettingsUI/.../NotificationTopicExceptionsController.swift` (new), `NotificationCategorySettingsController.swift` (menu item); `forumChannelTopicNotificationExceptions`, `removeCustomThreadNotificationSettings`.
- Upstream: no.

## Failed-send reason when no error code is stored (macOS)
- What: the failed-message alert shows the shared Nanogram reason ("Not sent in time.", without the iOS "Tap to retry." hint because the alert has its own Resend button) instead of the generic text when no send error code was stored. Specific codes keep their detailed Mac text.
- Where: `packages/ChatUI/.../ChatRowItem.swift` (`resendFailed`), core `pendingMessageFailureDescription` (PendingSendFailurePolicy.swift), same as iOS.
- Upstream: no.

## nanogram:// link scheme (macOS)
- What: the Mac app registers `nanogram://` like iOS, so launchers and scripts can open Nanogram even when official Telegram also claims `tg://`. `nanogram://` alone brings the app to the front; `nanogram://x` is handled as `tg://x`.
- Where: `Telegram-Mac/Info.plist` (URL type `$(PRODUCT_BUNDLE_IDENTIFIER).nanogram`), `Telegram-Mac/app/AppDelegate.swift` `processURL` (uses the shared `NanogramAppScheme` from the core's NanogramFeatures, re-exported by NanogramRuntime; tests live with it in the core).
- Upstream: no.

## Call options on the Nanogram Features screen (macOS)
- What: "Group noise suppression" and "Thermal video limits" now show on Nanogram ▸ Features (they were only on the Developer screen), matching the iOS CALLS section. Defaults unchanged (RNNoise only; limits on).
- Where: `packages/CallVideoLayer/Sources/CallAudioDebugOptions.swift`, `CallSystemDebugOptions.swift` (`.userFacing(...)`).
- Upstream: no.

## Forward options in the share picker (macOS)
- What: long-press/right-click on Send in the forward picker and in the message Share picker (Share button on posts, gallery Share) now offers Show/Hide Sender Name and Show/Hide Captions (captions only when a forwarded message has media with a caption), like iOS. A checkmark marks the current choice; selecting only changes it, the menu still offers Send without sound and Schedule. Hiding captions implies hiding names; showing captions again restores the earlier name choice (as the in-chat forward panel does). The choice reaches the multi-chat send (also silent/scheduled), Saved Messages, the message Share send, and the open-chat paths (draft in the current chat, `ChatInitialAction.forward` for a new chat or topic). Rich-text messages keep the sender for non-premium users, so the options are hidden then (same rule as the in-chat forward panel).
- Where: `packages/ShareUI/.../ShareModalController.swift` (`ShareForwardOptions` protocol adopted by `ForwardMessagesObject` and `ShareMessageObject`, send menu), `packages/ChatModeTypes/.../ChatInitialAction.swift` (`.forward` gained defaulted `hideNames`/`hideCaptions`), `packages/ChatUI/.../ChatInterfaceInteraction.swift` (applies them to the chat interface state). Tests: `tools/tests/forward-object-context` (stubs + forward-option cases).
- Upstream: no (upstream macOS lacks the picker menu). Sync: keep the extra `.forward` payload, the pattern in `ChatInterfaceInteraction`, and `ShareForwardOptions` inside the `ForwardMessagesResult`..`SelectablePeersEntryStableId` range (the test harness splices that range).

### Sandboxed call media: video and audio (macOS)
- What: remote VP8/VP9 call video and remote Opus call audio decode in `CallsMediaHelper.xpc` by default, each behind a user-facing switch (Nanogram ▸ Features ▸ Streams & Calls ▸ "Sandboxed call video", user default `CallsRemoteSoftwareVideo`; "Sandboxed call audio", `CallsRemoteOpusAudio`; unset = on for both, as upstream since stage 2 on 2026-12-05); H.264/H.265 fall through to VideoToolbox, as upstream. Both read off when no helper is embedded, so calls decode in the app (`calls::helper::enabled`). The client finds the helper by the `CFBundleIdentifier` of the embedded `Contents/XPCServices/CallsMediaHelper.xpc` (ours `org.klaipher.Nanogram.CallsMedia`, from `NANOGRAM_BUNDLE_ID_CallsMediaHelper`), read once and never freed, instead of upstream's hard-coded `org.telegram.calls.RemoteVideo`. The client builds against WebRTC M159 (klaipher/webrtc), not tg_owt, and starts from upstream master's wire v3 client (DRED `dredParse`/`dredDecode`, weights in the handshake). Differences from upstream's client: the raw values of `WebRTC-Audio-OpusGeneratePlc` and `WebRTC-Audio-OpusDred` from the decoder Environment (an allow-list, at most 1,024 printable bytes each) instead of a `generate_plc` boolean, so the helper builds `AudioDecoderOpusImpl` with the same trials, channels and weights as the app and decodes bit-exactly, `complexity:5` deep PLC included (upstream's helper would drop it); DRED follows the forwarded trial with the weights optional (libopus has them built in); a 49,920-sample DRED reach instead of 48,000; the channel count by the in-process factory's rule (`SdpToConfig`, `WebRTC-Audio-OpusDecodeStereoByDefault`); no PLC round trip when the call has no PLC trial. The NetEq codes `AudioDecoder::kPayloadPending`/`kTemporarilyUnavailable` are klaipher/webrtc's port of tg_owt's patch (with three deviations that keep in-process decoders unchanged). As upstream, the wrapping video decoder factory (`remote/Proxy.mm`) answers `ShouldParseReceiveQp()` with false, so with sandboxed video on the app no longer reads the QP from remote VP8 frame headers (`vp8::GetQp` in `VideoReceiveStream2::OnEncodedFrame`) and the helper is the only code that parses remote VP8 bitstreams; the hook is klaipher/webrtc c83a2b94's port of tg_owt `macos-m159` 6b8027bb (restored 2026-12-06; M159 had dropped it).
- Why: security (remote media is parsed outside the app) without losing call quality.
- Where: `packages/CallsMediaIsolation` (`include/CallsHelperService.hpp`, `src/CallsHelperService.mm`, `include/CallsRemote{Audio,Video}.hpp`, `audio/{Proxy,Mixer,XpcTransport}.mm`, `audio/{AudioSession,Service}.hpp`, `remote/{Proxy,XpcTransport}.mm`; tests `tests/run.sh` (reached by `tg test CallsMediaIsolation` through `tests/run-tests.sh`) with `service_tests.mm`, `audio_tests.mm`, `parity.hpp`, `tests/bootstrap/`, `tests/forwarded_trials.py`, `tests/neteq_inert.sh`), `packages/CallVideoLayer/Sources/CallSystemDebugOptions.swift` (`sandboxedVideo`, `sandboxedAudio`), `packages/NanogramDebug/Sources/NanogramDebug/NanogramDebugSettings.swift` (`storedUnder`/`defaultsKey`), `packages/SettingsUI/Sources/SettingsUI/DeveloperViewController.swift` (rows `?? true`), tgcalls 7087cac1 (the wrap hooks), klaipher/webrtc (NetEq async decoder, `ShouldParseReceiveQp`), docs `docs/security/calls-isolation.md`, `docs/STATE_MACHINES.md` "Sandboxed call media".
- Upstream: no (Nanogram-specific). The helper, the client and the wrap hooks are upstream's (13.3.0, tgcalls 6301cf7, master's wire v3); the user switches, the run-time service name, the M159 client, and the forwarded trials are ours. Upstream has only the DEBUG rows, both on.
- Sync: keep the run-time service-name resolution and `forwardedDecoderTrials` in step with the Opus decoder's trials (`tests/forwarded_trials.py`); when upstream's client changes, merge it and keep those two. After a merge run `python3 -m unittest tools/dev/tests/test_calls_helper.py`, `packages/CallsMediaIsolation/tests/run.sh`, `tests/neteq_inert.sh` and the bootstrap lab.
- Not bit-exact by design (upstream's): a decode that misses the 6 ms playout tick is concealed with NetEq's expand (decoder not reset); a malformed packet with no duration is dropped on arrival; rare DRED pieces (more than 16 outstanding parses, a helper reset, a failed `dredDecode`) are concealed instead of decoded; two helper exits while starting with DRED turn helper DRED off for the app session.
- Open: real Mac calls with loss (9.0.0, 10/11, group) and CPU of app plus helper; no in-process fallback when the helper is embedded but cannot launch (as upstream).

### Opus DRED in calls (macOS; ported ahead of Telegram for macOS 13.4.0)
- What: Opus DRED in group calls and in 1:1 calls on 10.0.0/11.0.0, with the weights compiled into libopus (shared `opus/opus-options.sh`, `OPUS_DRED=ON`, no `USE_WEIGHTS_FILE`): no `OpusDredWeightsLoader`, no `GroupCallDredJoinGate`, no join wait. Group calls: `GroupCallDredSettings` (13.4.0's keys `group_call_dred_loss`, `ios_killswitch_disable_group_call_dred_receive`). 1:1 calls: `CallDredSettings` passes only the server's `audio_dred` to tgcalls (`engineCustomParameters`), not the call's full custom parameters, so the other server call parameters stay ignored on the Mac as before. The group bridge initializer has no `useReferenceImpl` (custom engine only); `GroupCallDredSettings.switchIsOn` is local (no `GroupCallEngineSelection`).
- Where: `packages/TelegramCallsCore` (`GroupCallDredSettings.swift`, `CallDredSettings.swift`, `PresentationGroupCall.swift`, `PCallSession.swift`, `OngoingCallContext.swift`, tests), core `TelegramVoip/Sources/macOS/GroupCallContext.swift`, tgcalls `Package.swift` (`TGCALLS_ENABLE_OPUS_DRED`, `macos/shims`) and the `macos/` bridge.
- Upstream: 13.4.0 downloads the weights and passes the call's full custom parameters. Sync: at the 13.4.0 merge keep the compiled-in weights (drop the loader and join-gate paths, or gate them off like iOS's `NanogramOpusDred`) and decide on the custom-parameters pass-through.

### FFmpeg configure flags
- What: `core-xprojects/ffmpeg/ffmpeg/build.sh` sources the core's shared `ffmpeg-common-flags.sh` (one decoder, demuxer and parser list for iOS and the Mac; network, SecureTransport, bzlib, iconv, AppKit, AVFoundation, CoreImage, Metal and SDL2 off) and adds the Mac extras: AudioToolbox, the `aac`, `alac_at`, `gsm_ms_at` decoders, upstream's `mjpeg`, `mjpegb`, `prores`, `mpeg4` decoders (MPEG-4 Part 2 GIFs, `MediaDecodeFFmpeg.c` handles `AV_CODEC_ID_MPEG4`), the VideoToolbox hwaccels and one muxer, `mp4` (`FFMpegMP4StreamWriter`, used by the streaming video edit writer `EditVideoStreamingWriter`). No encoders, no other muxers, `CONFIG_NETWORK 0`.
- Why: security and size (R2-27 8559624b dropped the network stack, the encoders and the unused muxers); the decoders and the mp4 muxer came back on 2026-12-06 (3cf40209) because MPEG-4 Part 2 GIFs had no decoder and every re-encoded video edit fell back silently to AVAssetWriter.
- Where: `core-xprojects/ffmpeg/ffmpeg/build.sh`; the shared list in the core (`submodules/ffmpeg/Sources/FFMpeg/ffmpeg-common-flags.sh`); the allowed Mac extras in nanogram-deps (`tests/test_ffmpeg_flags_parity.py`, `tools/native/native-libs.json`).
- Upstream: partly. Upstream has the same decoders but also builds the matroska and mpegts muxers, the libvpx_vp9 and aac_at encoders, the libopus parser and demuxer names, and leaves the network and Apple framework glue autodetected.
- Sync: on an upstream merge keep the sourced shared list and the Mac extras; a new upstream decoder or muxer goes into the Mac extras and the nanogram-deps allowance together. Tests: `tools/dev/tests/test_frameworks.py` (`NativeBuildFlagTests`: exactly the mp4 muxer, the four decoder extras), nanogram-deps `test_ffmpeg_flags_parity` and `test_native_libs`.

### Parser copies: nanosvg and minizip
- What: `packages/Svg/Sources/nanosvg.h` (memononen/nanosvg 3e2a632c of 2019 plus Telegram's patches, which upstream still ships) carries the upstream nanosvg fixes 419782d (CVE-2019-1000032, bounded color parsing), 402437f (`url()` out-of-bounds read), ddd39e9 (gradient reference loops, #185), dac455f, e7f5981 with its follow-up 45eb9f8, 44e5e4c (transform and path parser hangs, arc division by zero, #178/#179) and 239e102 (`nsvgParseFromFile` size checks); Telegram's patches and the `nanosvg.c` allocation limit are unchanged (d599cfd6). `submodules/minizip` is zlib v1.4 `contrib/minizip` (99623ef7) byte for byte instead of upstream's 2010 minizip 1.1 copy (no CVE-2023-45853 length checks); the public headers moved to `Sources/include` because v1.4's `skipset.h` cannot be public, the package links the SDK libz, and `submodules/Zip/Sources/Zip.swift` fills v1.4's `int` date fields with `Int32(clamping:)` (4a71659f).
- Why: security. DocumentXPC and ImageDecodeXPC parse remote wallpaper patterns and favicons with nanosvg; ArchiveUtils and NanogramLogExport write zip files with minizip.
- Where: `packages/Svg/Sources/nanosvg.h`; `submodules/minizip` (`Package.swift`, `Sources/`, `Sources/include/`, `LICENSE.Info-Zip`, `MiniZip64_info.txt`); `submodules/Zip/Sources/Zip.swift`.
- Upstream: yes for both, they are upstream fixes (nanosvg master, zlib v1.4); Telegram for macOS 13.3 (580fadbd) still ships the 2019 and 2010 copies.
- Sync: upstream merges of these files resolve to ours (an upstream edit to its old copy is re-applied by hand, if at all); refresh nanosvg from memononen/nanosvg and minizip from a zlib release, not from upstream. Tests: `tools/dev/tests/test_svg_parser_hardening.py`, `tools/dev/tests/test_minizip_copy.py`.

### Shared libraries newer than Telegram for macOS 13.3.0
- What: Telegram for macOS 13.3.0 (580fadbd) pins tlottie v1.0.6 (92df98dc), tgcalls ffc50884, tg_owt a0ce407a and
  twidget 4e91abb4, and builds FFmpeg 8.1.2. We pin tlottie 59164037 (v1.0.7 (since 1.0.6: x and y rotations of 3D
  layers in perspective like rlottie, 6b9288a; more parser checks and lower render limits, decc484: a repeater product
  of 256 per group and 16 Mi pixels) plus a6cfeca (missing AVX kernels, x86 only) and 5916403 (Cargo.lock)); tgcalls
  73eaf859, which already has Telegram for macOS 13.4.0's call crash fixes (recording restart on an output-device
  change, HEVC NALU bounds, video views without Metal, zero-size screen-share frames, the 1:1 `VideoSinkImpl` sink-list
  mutex); klaipher/webrtc c83a2b94 with 13.4.0's AudioDeviceMac empty-buffer guard (tg_owt 5f2a66e2); and FFmpeg 9.1
  (klaipher/FFmpeg 2952fc32: official n9.1, our three patches, three backports), built from the core's
  `submodules/ffmpeg/Sources/FFMpeg/ffmpeg-9.1`. Not ahead of 13.3.0: the webrtc `ShouldParseReceiveQp` hook (tg_owt
  6b8027bb, the API half of 21dfc1e2 from Telegram's M122 tree) restores what 13.3.0's tg_owt a0ce407a already had (see
  "Sandboxed call media"), and twidget 724c7f42 is no Mac code change: its move from 8a76284b touches only the fork's
  root `core/` and `tests/` (TwidgetCore, Android's renderer), which the Mac does not compile, so the pin only keeps one
  commit for iOS, Mac and Android (see "One source per shared library"). The other libraries the Mac builds from the
  core (dav1d, libvpx, libwebp, Opus, SQLCipher, mtproto-engine, tinyasr) follow the iOS repository's pins and records.
- Why: tlottie, tgcalls, webrtc and FFmpeg: security and crash fixes before upstream ships them. twidget: one commit for
  iOS, Mac and Android.
- Where: `submodules/tlottie`, `submodules/tgcalls`, `submodules/webrtc`, `third-party/twidget` (770c8900);
  `core-xprojects/ffmpeg/ffmpeg/build.sh` `FF_VERSION` (d241c39e); the pins in `shared/shared-libraries.json`
  (klaipher/nanogram-deps).
- Upstream: partly. The tgcalls and tg_owt fixes are Telegram's own (13.4.0), tlottie is dkaraush's upstream, the
  twidget fixes (not compiled on the Mac) are Telegram-Android 13.4.4's; FFmpeg 9.1 is an official release (Telegram for
  macOS 13.3.0 builds 8.1.2).
- Sync: on an upstream merge, gitlink conflicts in these four paths resolve to ours unless upstream's commit is newer and
  is merged into the fork first (tlottie stays equal to the core's pin; tgcalls, webrtc and twidget equal the core's,
  `tools/dev/tests/test_versions.py`); keep `FF_VERSION` at the core's FFmpeg (`test_ffmpeg`). At the 13.4.0 merge its
  tgcalls and tg_owt crash fixes are already here (the forks' records list them).
