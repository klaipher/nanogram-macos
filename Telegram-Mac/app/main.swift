import TGUIKit
import ImageDecodeXPC
import Cocoa
import LoomCompilerXPC
import LoomCore
import LoomTelegram
import DocumentXPC
import ApiCredentials
import CrashRecoveryUI
import Localization
import NanogramKit
import TelegramContext
import LockdownMode
import SharedCore
import LocalAnimations
import TelegramMediaResources
import MediaDecodeXPC
#if !APP_STORE && !NANOGRAM_MAS
import SettingsUI

LoomDeveloperMCPLaunch.runIfRequested()
#endif

guard SingleInstance.ensure() else { exit(0) }

#if DEBUG || LOOM_BENCH
LaunchTimeline.start()
#endif

#if NANOGRAM && !NANOGRAM_MAS
if let home = LegacyPreferences.userHomeDirectory() {
    LegacyPreferences.importOnce(into: UserDefaults.standard, domain: ApiEnvironment.bundleId, legacyFile: LegacyPreferences.legacyFile(home: home, bundleIdentifier: ApiEnvironment.bundleId), isSandboxed: LegacyPreferences.isSandboxed)
}
#endif
UserDefaults.standard.register(defaults: ["NSViewCanUseGPUAcceleration": false])

if let value = getenv("MallocSpaceEfficient"), String(cString: value) == "1" {
    unsetenv("MallocSpaceEfficient")
    if UserDefaults.standard.object(forKey: "CompactMemoryAllocator") as? Bool == false, let executable = Bundle.main.executablePath {
        execv(executable, CommandLine.unsafeArgv)
    }
}

MediaDecodeClient.shared.prewarm()

#if DEBUG
if let profile = ApiEnvironment.isolatedTestProfile, let defaults = UserDefaults(suiteName: "ru.keepcoder.Telegram.isolated." + profile) {
    let standard: @convention(block) (AnyObject) -> UserDefaults = { _ in defaults }
    if let method = class_getClassMethod(UserDefaults.self, #selector(getter: UserDefaults.standard)) {
        method_setImplementation(method, imp_implementationWithBlock(standard))
    }
}
#endif
if LockdownMode.restrictImageFormats() { ImageDecodeImageIOPolicy.restrictFormats() }

installLocalizationTransform(BrandingStrings.brand)

#if NANOGRAM_MAS
StorePurchasePolicy.current = .store
#endif
if let groupURL = ApiEnvironment.legacyContainerURL {
    armCrashMarker(folder: groupURL.appendingPathComponent(ApiEnvironment.prefix).path)
}

LoomHostProfile.current = .telegram
LoomCompilerClient.install()
#if DEBUG
LoomDebugEditor.installLiveReload()
#endif

installLegacyPresentationAdapters()
installTelegramThemeHooks()
installInputDataUIHooks()
installTooltipBodyHooks()
installFeatureNavigationHooks()
installLoomScreens()
installLoomUpdates()
installAppActions()
installLocalAgentHooks()
installPasscodeUIHooks()
installFilePanelsHooks()
installTelegramLinksHooks()
installInputTextViewHooks()
installInstantPageRenderHooks()
installMediaRenderHooks()
installLottieRenderHooks()
DispatchQueue.global(qos: .userInitiated).async {
    ImageDecodeClient.shared.prewarm()
}
installCollageHooks()
installMessagePermissionsHooks()
installMessageTextUtilsHooks()
installInstantPageUIHooks()
installBrowserUIHooks()
installCallsCoreUIHooks()
installPaymentsUIHooks()
installStarsUIHooks()
installMediaRecorderUIHooks()
installProxyUIHooks()
installGalleryUIHooks()
installPollResultsUIHooks()
installNanogramLogExportHooks()
installChatAppIntentsHooks()
installDeveloperUIHooks()
installWallpaperUIHooks()
installCallSettingsUIHooks()
installSettingsUIHooks()
installDataUsageUIHooks()
installStoriesUIHooks()
installPhoneCallUIHooks()
installBoostUIHooks()
installGroupCallUIHooks()
installScreenCaptureUIHooks()
installChatHistoryModelHooks()
installChatPanelsUIHooks()
installSelectPeersUIHooks()
installChatInterfaceUIHooks()
installChatMediaUIHooks()
installWidgetEngineService()
installChatHistoryUIHooks()
installChatInputUIHooks()
installChatUIHooks()
installEntertainmentUIHooks()
installPeerMediaUIHooks()
installAuthUIHooks()
installGroupCallScreenUIHooks()
installChatListUIHooks()
installShareUIHooks()
installChannelAdminUIHooks()
installAudioPlayerUIHooks()
installPeerInfoUIHooks()
Nanogram.installHooks()
installAIAssistantHooks()
installLoomEngines()
installLoomAgentScreens()
installLoomStoreHooks()
LoomEditorTools.install()
#if DEBUG || LOOM_BENCH
LaunchTimeline.mark("main.hooksInstalled")
#endif

#if DEBUG
if MediaEncryptionLab.runIfRequested() || ExportPasswordLab.runIfRequested() || OptimizeDatabaseLab.runIfRequested() || PasscodeStrengthWindowLab.runIfRequested() || MonochromeLab.runIfRequested() || LoomParityLab.runIfRequested() {
    exit(0)
}
DispatchQueue.main.async { LoomDebugEditor.install(); DevInspector.install(); Mockups.install() }
#if !APP_STORE && !NANOGRAM
if UpdateArchitectureLab.runIfRequested() {
    exit(0)
}
#endif
#endif

LocalBundleResources.install(RemoteAnimations.shared)

DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
    DocumentClient.shared.prewarm()
    DocumentClient.fast.prewarm()
}

#if DEBUG || LOOM_BENCH
LaunchTimeline.mark("main.applicationMain")
#endif
_ = NSApplicationMain(CommandLine.argc, CommandLine.unsafeArgv)
