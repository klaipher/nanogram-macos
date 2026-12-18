# AGENTS.md

This file provides guidance to coding agents working with code in this repository.

## Hard rules

- Marketing version follows upstream; only the build number changes. Never fetch upstream tags/branches into this repository by hand (`tg sync-upstream` only, released code only).
- A fix in shared code (the core, tgcalls, webrtc and every library in `submodules/telegram-ios/shared/shared-libraries.json`) lands in the single source (an official pin or ONE klaipher fork branch), then all three pins (iOS, Mac, Android) move the same day: iOS `main` first, then `tools/dev/tg core-bump` here. No vendored copies, no per-platform branches; `tools/dev/native/check_shared.py` (a wrapper around the core's `shared/`) runs in the pre-push hook.
- Never `--no-verify`. Never read `~/.config/telegram-ios`, keychains or signing material. No scheduled jobs.
- Agents do not build or launch the app (`tg build/check/test/warnings`, `xcodebuild`, `swift build/test`); one combined build at the end of a round. Pure-Python tests are fine.
- Work in your own worktree and branch under `~/Projects/wt/`, never in the main checkout.
- Stage explicit paths. Never commit `.loomb` files, symlinks in place of submodule gitlinks, or pin moves you did not intend.
- Mac releases go to the GitHub release (`tg release-direct`); Mac TestFlight only on request. Commits follow the project's normal author and attribution rules, not upstream's `tmacos` convention; this overrides step 3 of `.claude/commands/land.md`, START_HERE section 11 and HOW_TO, which stay byte for byte as upstream, and agents skip `--run-tests` for swift tests (no builds by agents).

## Loom and UI rules
- **The UI is Loom.** Almost every screen is a `.loom` document in `packages/<Pkg>/Sources/<Pkg>/Loom/<id>.loom`. A Swift host only shows it (`LoomScreens.make`, `LoomScreenRegistry`). The screen's logic is written in the document: formatting, text assembly, sorting, filtering, grouping, visibility, validation and small UI state machines. Its per-screen Swift library only reads app data through TelegramEngine (`source` functions) and performs side effects (navigation, network, alerts). The Loom layer never touches Postbox directly: a read or write the engine lacks becomes a TelegramEngine extension in our code, not a Postbox call in a library. It hands raw model data, and the document derives everything it shows. Never put logic in the host (`lint-hosts.py` enforces it). Where the logic goes: [START_HERE](docs/START_HERE.md#where-the-logic-goes).
- **Loom markup changes take seconds.** Edit the checkout `.loom`; the running Debug app re-renders it live. Look with `tgdev shot` (owner's combined build only; agents do not launch the app) and commit. No app build, relaunch, tests or `loom check` for a markup-only change (CI compiles every screen). New English strings reload live too; run `python3 -B tools/l10n gen` (2 s) ([START_HERE §4](docs/START_HERE.md#4-fixing-a-ui-bug)).
- **Loom is a submodule.** Run `git submodule update --init -- packages/Loom` before building. It is pinned to a commit of `TelegramMessenger/Loom`; this repository never pushes there. A Loom engine change needs the owner's OK and a klaipher/Loom fork in `.gitmodules`; until then `packages/Loom` stays at upstream's pin.
- **Dictator is a submodule at `tools/agent-harness`.** Run `git submodule update --init --recursive -- tools/agent-harness` before building it (agent-desktop is its own submodule). It is not built into the app, and upstream's `.mcp.json` registers the tgdocs MCP server. This repository never pushes to `TelegramMessenger/Dictator`.
- **Never improve legacy UI.** This covers TGUIKit views and the remaining legacy controllers and row items: no perf work, refactors, accessibility passes or polish. Allowed: deleting code, the smallest hook a Loom host needs, minimal crash or security fixes.
- **No unsafe code, in any case.** Never add `Unsafe*Pointer`/`Unsafe*BufferPointer`, `withUnsafe*`, `withUnsafeTemporaryAllocation`, `unsafeBitCast`, `unsafeDowncast`, `Unmanaged`, `assumingMemoryBound`/`bindMemory`/`withMemoryRebound`, `loadUnaligned`/`copyMemory`, `@exclusivity(unchecked)`, `-enforce-exclusivity=unchecked` or `nonisolated(unsafe)`, not for speed, not with bounds checks, not in a package, the engine or a tool. Use `Array`, `Data`, `Span`/`MutableSpan` (gated with `#available`) and plain indexing. Code that already has unsafe constructs is being removed (`docs/loom/engine/unsafe.md`); never add to it. A pull request that adds any of them is rejected or reverted.
- **No comments in code** except task markers such as `//TODOLANG` (a string that needs localization) and `//TODOLOOM(<id>)`. Use clear names instead.
- **Untrusted bytes are parsed only in XPC helper services** (`Telegram-Mac/<Name>Service`, clients in `packages/<Name>XPC`). That covers images, media, documents, Lottie, widgets and plugin assets. The app accepts only bounded, validated results ([START_HERE §10](docs/START_HERE.md#10-untrusted-data-and-xpc-services)).
- **Strings:** `Telegram-Mac/en.lproj/Localizable.strings` is UTF-16, so never append UTF-8 to it. After adding a key or changing the keys a target uses, run `python3 -B tools/l10n gen` and commit the generated `Strings+<Target>.swift`. CI fails on stale output.
- **Performance and memory:** one Core Animation commit per frame, no CPU drawing in a commit, native images decoded off the main thread, Release lab numbers before any speed claim. Normal use stays under about 100 MB footprint ([START_HERE §8](docs/START_HERE.md#8-performance-rules)).
- **Loom over-the-air screen updates and agent-written plugin installs are off by default.** They run only when the user turns on the Settings > Nanogram Features > Loom switch `loom.remoteContent`. Loom Developer tooling, including the demo and Dictator downloads, is as upstream in both editions (see `NANOGRAM-CHANGES.md`).
- **Deployment target and signing:** the minimum macOS version and the build settings come from `nanogram/Nanogram.xcconfig`, not from upstream's project settings.

## Development pipeline (full text: [submodules/telegram-ios/shared/development-pipeline.md](submodules/telegram-ios/shared/development-pipeline.md))

1. Research and review in parallel lenses, with evidence. 2. Adversarial verification of every finding.
3. Fix confirmed findings on branches, tests first. 4. No builds by agents. 5. One combined build per platform at the end.
6. Fix what the build shows. 7. Push through the hooks. 8. Report: findings with evidence, decisions with trade-offs, open questions.

## Change records (see [docs/fork-records.md](docs/fork-records.md))

Every change that alters behaviour updates `CHANGELOG.md` (`## Unreleased`: what and how, with commit) and, when it changes how we differ from upstream, `NANOGRAM-CHANGES.md`. A fork submodule change also needs the fork's own records. Public notes (releases repo, appcast) are short and say which part got better, never how. The pre-push hook warns when a push of product code touches neither file.

## Disk and worktrees

DerivedData, SwiftPM scratch (`~/.cache/nanogram-macos/spm-*`) and the compilation cache are per checkout. `git worktree remove` finished worktrees, then `tools/dev/tg cache-cleanup`. Details in the pipeline doc and `docs/cache-cleanup.md`.

## Commands and docs

Everything goes through `tools/dev/tg` (`tg help`); the guide is [docs/local-development.md](docs/local-development.md); all documents are indexed in [docs/README.md](docs/README.md).

## Code Style

### Comments
- Do NOT add comments to code except task markers like `//TODOLANG` (a string that needs localization) and `//TODOLOOM(<id>)`
- Code should be self-documenting through clear naming


## Where to look
Read [docs/START_HERE.md](docs/START_HERE.md) before your first task.

| Task | Read |
|---|---|
| **Start here for any question** | `tools/tgdocs/tgdocs search "<words>"` (every doc, module card and recipe), `how "<task>"` (recipes), `module <Name>` (any package: purpose, deps, screens, hooks, tests), `where "<text, key, screen id, lib.fn, Type>"` (the code behind it); offline, cached, `--json` |
| Port a feature, screen, animation or logic from telegram-ios | `tgdocs ios "<feature, iOS key or type>"` (iOS files, strings mapped to ours, macOS counterparts), [PORTING_FROM_IOS.md](docs/PORTING_FROM_IOS.md) |
| Check a change before committing | `tools/tgcheck --changed` (owner's combined build only; agents run pure-Python checks such as `python3 -B tools/l10n gen --check`; typecheck touched targets and the app in seconds; `--flavour release` for `#if !DEBUG`/`APP_STORE` code), `tools/tgprecommit` (pre-commit checks and the tests to run); tgdocs as MCP tools ([HOW_TO](docs/HOW_TO.md#check-a-change-before-committing)) |
| Loom language and engine docs only | `loom docs search "<english words>"`; `loom docs <id>` prints one section (8 KB pages) |
| Find the code behind something on the display (a string, a screenshot) | [START_HERE §3](docs/START_HERE.md#3-finding-the-screen-behind-something-on-the-display) |
| Fix a UI bug: live reload, markup or engine | [START_HERE §4](docs/START_HERE.md#4-fixing-a-ui-bug), [tools/live-reload.md](docs/loom/tools/live-reload.md) |
| Create a screen, modal or panel; add a library function | [START_HERE §5](docs/START_HERE.md#5-creating-a-new-screen), [screens/cheatsheet.md](docs/loom/screens/cheatsheet.md), `loom docs start` ([language docs](packages/Loom/Sources/LoomCompiler/Docs/start.md)), [telegram-language-notes.md](docs/loom/telegram-language-notes.md) |
| Chat history and message bubbles | [START_HERE §2](docs/START_HERE.md#2-chat-history-and-message-bubbles) |
| Tests: which ones a change needs (none for markup), flow tests, labs | [START_HERE §7](docs/START_HERE.md#7-testing) |
| Measure or improve performance | [START_HERE §8](docs/START_HERE.md#8-performance-rules), [engine/performance.md](docs/loom/engine/performance.md), [engine/optimization-backlog.md](docs/loom/engine/optimization-backlog.md) |
| Bugs agents keep making | [START_HERE §9](docs/START_HERE.md#9-common-bugs-and-how-to-avoid-them) |
| Layers, hubs, dependency rules, where new code goes | [ARCHITECTURE.md](docs/ARCHITECTURE.md) |
| Fix a crash from a crash report (symbols, dSYMs) | [CRASH_REPORTS.md](docs/CRASH_REPORTS.md) |
| Land a change | [START_HERE §11](docs/START_HERE.md#11-landing) |
| See and drive the running Debug app (open, screenshot, element tree, click and type) | [tools/dev-inspector.md](docs/loom/tools/dev-inspector.md) |
| Drive Loom Developer projects from Claude Code, Codex, or the CLI | [tools/loom-dev-mcp.md](docs/loom/tools/loom-dev-mcp.md) |
| Show a design mockup in the Debug app | [tools/mockups.md](docs/loom/tools/mockups.md) |
| Design new or changed UI (modals, settings pages, empty states, colors, spacing) | `loom docs design` (measured tokens and compiled snippets), [design/README.md](docs/loom/design/README.md) |
| Strings and the generated accessors | [swift/LocalizationArchitecture.md](docs/swift/LocalizationArchitecture.md) |
| Add, remove or break a package dependency | [HOW_TO](docs/HOW_TO.md#add-remove-or-break-a-dependency), `python3 -B tools/lint-deps` |
| Subscriptions, caches, observers, timers, leaks | [swift/MemoryAndLifetimes.md](docs/swift/MemoryAndLifetimes.md) |
| UI state with SwiftSignalKit | [swift/StateWithSignals.md](docs/swift/StateWithSignals.md) |
| A lifecycle: start/stop, request/response, retry, timers, calls, recording, playback, payments | [STATE_MACHINES.md](docs/STATE_MACHINES.md) |
| Untrusted parsing and the XPC services | [START_HERE §10](docs/START_HERE.md#10-untrusted-data-and-xpc-services) |
| HLS (adaptive) video playback | [packages/HLSPlayback/README.md](packages/HLSPlayback/README.md) |
| Checking whether a feature exists on iOS, on the Mac or in official Telegram | [submodules/telegram-ios/shared/feature-parity.md](submodules/telegram-ios/shared/feature-parity.md) (one copy for iOS, Mac and Android in the core's `shared/` submodule, klaipher/nanogram-deps; update the row there when a feature lands) |
| Commands, builds, releases | [docs/local-development.md](docs/local-development.md), [docs/README.md](docs/README.md) |
| Everything about Loom (engine, tools, plugins) | [docs/loom/README.md](docs/loom/README.md) |


## Architecture

### Project structure
- **Telegram-Mac/** - The thin app target: launch and hook installation (`app/`), the concrete `AccountContext` (`account/`), hook installers and bridges (`packages-integration/`), the XPC helper services (`<Name>Service/`), strings (`en.lproj/Localizable.strings`)
- **packages/** - Swift packages; almost every feature and screen lives here
- **packages/Loom/** - The UI engine checkout pinned to a commit of `TelegramMessenger/Loom`
- **tools/agent-harness/** - Dictator, the agent harness app, pinned to a commit of `TelegramMessenger/Dictator`; it builds against `packages/` and has agent-desktop as its own submodule
- **packages/LoomTelegram/** - Telegram's Loom host profile: prelude, library declarations and the screen build plugin
- **packages/LoomTelegramCLI/** - The `loomc-telegram` executable behind `tools/loom/loom`
- **TelegramShare/** - Share extension
- **submodules/** - Core libraries and telegram-ios shared code (TelegramCore, Postbox, SSignalKit)
- **core-xprojects/** - Native framework build projects (OpenH264, FFmpeg, WebRTC, etc.)
- **tools/** - The `loom` CLI, labs (`screen-lab`, `loom-bench`, `component-lab`, `loom-lab`), `tgdev`, `l10n`
- **docs/** - Guides, not part of any target

### Main modules
These are the modules you will touch most. Find anything else with `grep -rn "func NameController" packages`.

| Module | Use it for |
|---|---|
| `Loom` | The engine: `LoomCore` (values, bytecode, runtime, layout), `LoomCompiler` (the language), `LoomUI` (`LoomView`, renderer), `LoomTools`, `Loom2D`, `Loom3D`, `LoomAudio` |
| `LoomTelegram` | `prelude.loom` (Telegram components), `Resources/TelegramLibraries.json` (library declarations), `LoomScreensPlugin` (compiles `Loom/` folders; `.loomb` is a build product) |
| `InputDataUI` | Loom screen hosts and their infrastructure, including `LoomScreens.make`/`open`, `LoomScreenRegistry`, `LoomScreenController`, `LoomModalController`, and `LoomEmbeddedScreen` |
| `FeatureNavigation`, `FilePanelHooks`, `HiddenChatHooks`, `PeerAvatarHooks`, `SceneEffectHooks` | Shared feature contracts, imported by their callers and installers |
| `TGUIKit` | The legacy chrome Loom hosts stand on: `Window`, `ViewController`, `NavigationViewController`, `MajorNavigationController`, `Modal`, `ProgressModal`, the navigation bar views, `SectionViewController`, `StackedBarView` and the list scroll types (`TableScrollState`, `UpdateTransition`). Frozen except for Loom hooks and crash fixes |
| `TelegramContext` | `AccountContextProtocol`; packages take `any AccountContextProtocol` |
| `Localization` | The lookup runtime behind the per-target `L` accessors that `tools/l10n gen` writes |
| `TelegramTheme` | The `theme` global, `TelegramPresentationTheme`, `deliverOnPrepareQueue` |
| `ColorPalette`, `TelegramIconsTheme` | Palette colors and `theme.icons` |
| `InAppSettings` | App preferences stored in Postbox, `FastSettings` |
| `TelegramUtils` | Telegram helpers shared by many features (formatting, peer status text, `bestWindow`) |
| `FoundationUtils`, `Strings`, `DateUtils`, `ObjcUtils` | Pure helpers with no Telegram UI |
| `TelegramMedia`, `TelegramMediaUtils`, `TelegramMediaResources` | Players, media fetching and saving, media resources |
| `ImageDecodeXPC`, `MediaDecodeXPC`, `DocumentXPC`, `LottieRenderXPC`, `WidgetRenderXPC`, ... | Clients of the XPC helper services |
| `AlertsUI`, `AvatarUI`, `ShortPeerRow`, `SelectPeersUI`, `InputView`, `InlineStickerLayer` | Alerts, avatars, peer rows, peer pickers, text input, inline custom emoji |
| `ChatModeTypes`, `ChatHistoryModel`, `MessageUtils`, `MessageTextUtils` | Chat and message model shared by several screens |
| `ChatUI`, `ChatListUI`, `SettingsUI`, `PeerInfoUI` | The big screens: chat, chat list, settings, peer info |
| `PremiumUI`, `StarsUI`, `StoriesUI`, `CallsUI`, `GalleryUI`, `WalletUI`, ... | One `*UI` package per feature |

### Adding a feature
- Add the screen to the package it belongs to. Create a new package only for a standalone multi-file feature: copy `packages/GroupsInCommonUI/Package.swift`, add the package to the `Packages` group and link it to the `Telegram` target
- A screen is a `.loom` document in the package's `Loom/` folder that holds its logic, a per-screen `<Feature>LoomLibrary.swift` that only reads data and runs side effects, and a host that only calls `LoomScreens.make` or registers the id ([START_HERE §5](docs/START_HERE.md#5-creating-a-new-screen))
- App-only code (`AccountContext`, app singletons) is reached through a `<Name>Hooks` struct in the package, installed from `Telegram-Mac/packages-integration/hooks/` and `app/main.swift`
- Shared hooks go in the package that owns the contract. Give a new shared contract its own small package when its callers differ from those of existing contracts. Keep `InputDataUI` hooks specific to screen and menu hosting
- Other features' screens are opened through `FeatureNavigationHooks`, `LoomScreens.open(id)` or `navigate.*` in a document, never by importing the package
- Release builds compile packages with `-Osize`. A package on a hot path (chat, chat list, media, calls) is listed in `buildbox/swift-optimization.xcconfig` to stay at `-O`

### Dependencies
`python3 -B tools/lint-deps` checks every `packages/*/Package.swift` against these rules in about a second. CI runs it with `--ci` and fails on any violation that isn't recorded debt in `tools/lint-deps.baseline.json`. Recipe: [HOW_TO](docs/HOW_TO.md#add-remove-or-break-a-dependency).
- Declare exactly the modules your sources import. An unused declaration fails (`--fix-unused` removes it; one kept only for linking needs an allow entry), and so does an import that only works through someone else's dependency
- A new dependency needs a reason: `"Target -> Product": "<one line>"` in `tools/lint-deps.allow.json`. Edges to hubs, `SharedCore` and Loom, and to modules the target already reaches, need none
- **No `*UI` package depends on another `*UI` package** (owner rule, 2026-12-06), so editing one screen or feature never rebuilds another. A `*UI` package may depend only on the hubs and the shared components listed in `SHARED_COMPONENTS` in `tools/lint_deps.py` (`AlertsUI`, `AvatarUI`, `ShortPeerRow`, `SelectPeersUI`, `InputView`, `InlineStickerLayer`). Open another feature with `LoomScreens.open`, `FeatureNavigationHooks` or a hooks struct; put code two features share in a package that isn't a `*UI` package. `lint-deps` enforces it (`ui_to_ui`); the remaining edges are recorded debt that only shrinks, and a new edge or a new shared component needs the owner's review
- Hubs (`TGUIKit`, `TelegramTheme`, `TelegramContext`, `Localization`, `TelegramUtils`, `InAppSettings`, `InputDataUI`, `SharedCore`) take no feature dependencies. A hub API change recompiles about 90 packages
- A package that needs both Loom and TGUIKit depends on `SharedCore` and imports its members (TGUIKit, TelegramCore, Postbox, SwiftSignalKit, ...) through it, never declaring a member directly
- Foundation packages (`FoundationUtils`, `Strings`, `DateUtils`, `ObjcUtils`) and `*XPC` packages pull in no UI, `*Share` products are for the share extension only, and packages form no cycles
- `--update-baseline` only shrinks the debt. Recording new debt (`--accept-new`) needs the owner's review

### Moving code into packages
- Packages enforce runtime exclusivity (the app has it off), so `inout` access conflicts can trap after a move
- `BETA`/`STABLE`/`ALPHA`/`APP_STORE` are false in packages in Xcode UI builds; only `buildbox/build-mac.sh` sets them
- App extensions such as `Peer.isForum` and `Peer.displayLetters` shadow TelegramCore members; in a package, call them through hooks

## Apple platform planning and API compatibility

- Before planning any fix or feature on an Apple platform, consult the current [Apple Developer Documentation](https://developer.apple.com/documentation/) and Apple's best practices for the specific use case. Check relevant SDK declarations, deprecations, replacements and release notes. For UI work consult the [Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines/). For optimization follow [Apple's performance guidance](https://developer.apple.com/documentation/xcode/improving-your-app-s-performance).
- Base the implementation and test plan on that evidence. Record the relevant Apple references and how they informed the choice in the plan or review. If a source is unavailable, state what could be verified against the installed SDK and what remains uncertain.
- Review existing calls on the affected path. Migrate superseded APIs to the newest applicable stable public API, including newer OS capabilities. Make it the primary path. Explain any remaining legacy use and the concrete constraint that requires it.
- Preserve the deployment floor unless the owner explicitly changes it. Follow [Apple's availability guidance](https://developer.apple.com/documentation/xcode/running-code-on-a-specific-version). Use `#available` and capability checks where needed. Keep older implementations only where a supported OS or device cannot use the primary API for the required operation. Remove obsolete fallbacks and switches once that constraint goes away.
- For a bug, reproduce it with a failing test or measurement before fixing it whenever feasible. Test the primary path and any fallback for output, cancellation, errors and resource lifetime. Measure performance separately and report any unverified conditions or regressions.

## Experimental controls

- When a feature becomes the normal implementation, remove obsolete experiment switches, their actions, empty sections and unused registrations in the same change. Keep required compatibility fallbacks automatic.
- Verify readers and writers first. Preserve diagnostics, recovery tools and choices with a real effect. Hide unavailable controls until their prerequisites are met, retain saved values, and test visibility and behavior across mode changes.
