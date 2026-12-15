import Cocoa
import SwiftSignalKit
import Postbox
import TelegramCore
import BuildConfig
import TGUIKit
import LoomUI
import ObjcUtils
import InAppSettings
import NotificationsCore
import NanogramRuntime
import PasscodeCore
import WalletContext
import LocalAgent
import GalleryUI
import InstantPageUI
import PasscodeUI
import TelegramUtils

struct LockNotificationsData : Equatable {
    let screenLock:Bool
    let passcodeLock:Bool
    
    init() {
        self.screenLock = false
        self.passcodeLock = false
    }
    
    init(screenLock: Bool, passcodeLock: Bool) {
        self.screenLock = screenLock
        self.passcodeLock = passcodeLock
    }
    
    func withUpdatedScreenLock(_ lock: Bool) -> LockNotificationsData {
        return LockNotificationsData(screenLock: lock, passcodeLock: passcodeLock)
    }
    func withUpdatedPasscodeLock(_ lock: Bool) -> LockNotificationsData {
        return LockNotificationsData(screenLock: screenLock, passcodeLock: lock)
    }
    
    var isLocked: Bool {
        return screenLock || passcodeLock
    }
}

final class SharedNotificationBindings {
    let navigateToChat:(Account, PeerId) -> Void
    let navigateToThread:(Account, MessageId, MessageId?, MessageHistoryThreadData?) -> Void // threadId, fromId
    let navigateToStory:(Account, PeerId) -> Void
    let applyMaxReadIndexInteractively:(MessageIndex)->Void
    init(navigateToChat: @escaping(Account, PeerId) -> Void, navigateToThread: @escaping(Account, MessageId, MessageId?, MessageHistoryThreadData?) -> Void, navigateToStory: @escaping(Account, PeerId) -> Void, applyMaxReadIndexInteractively:@escaping(MessageIndex)->Void) {
        self.navigateToChat = navigateToChat
        self.navigateToThread = navigateToThread
        self.navigateToStory = navigateToStory
        self.applyMaxReadIndexInteractively = applyMaxReadIndexInteractively
    }
}


private final class PasslockSleepObserver: NSObject {
    private let monitor: PasslockMonitor

    init(monitor: PasslockMonitor) {
        self.monitor = monitor
        super.init()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(self.willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(self.didWake), name: NSWorkspace.didWakeNotification, object: nil)
    }

    func invalidate() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func willSleep() {
        self.monitor.systemWillSleep()
    }

    @objc private func didWake() {
        self.monitor.systemDidWake()
    }
}

final class SharedNotificationManager : NSObject, NSUserNotificationCenterDelegate {

    private let screenLocked: Promise<LockNotificationsData>
    private(set) var _lockedValue:LockNotificationsData = LockNotificationsData() {
        didSet {
            didUpdateLocked?(_lockedValue)
        }
    }
    
    var didUpdateLocked:((LockNotificationsData)->Void)? = nil
    
    private let passlockTrigger = PasscodeLockTrigger()
    private let passcodeLockDeferral = PasscodeLockDeferral()
    private var hasPasscodeState = false
    private var passcodeEnabled: Bool?
    private var appliedAgentAccess: LocalAgentAccessLock?
    private let passcodeEnabledDisposable = MetaDisposable()
    private var agentLockPolicyObserver: NSObjectProtocol?

    var passlocked: Signal<Bool, NoError> {
        return passlockTrigger.signal
    }

    
    private func updateLocked(_ f:(LockNotificationsData) -> LockNotificationsData) {
        let value = f(_lockedValue)
        if value.isLocked && !_lockedValue.isLocked {
            MediaBoxPlaintextLeaseStore.shared.purgeAll()
        }
        applyAgentAccess(agentAccess(for: value))
        _lockedValue = value
        if #available(macOS 10.15, *) {
            PasscodeSession.setApplicationAvailable(!_lockedValue.passcodeLock)
        }
        screenLocked.set(.single(_lockedValue))
        passcodeLockDeferral.updateLocked(_lockedValue.passcodeLock)
    }

    private func agentAccess(for value: LockNotificationsData) -> LocalAgentAccessLock {
        return LocalAgentLockPolicy.access(passcodeEnabled: hasPasscodeState ? passcodeEnabled : nil, screenLocked: value.screenLock, passcodeLocked: value.passcodeLock, locksWithScreen: LocalAgentLockPolicy.locksWithScreen)
    }

    private func applyAgentAccess(_ access: LocalAgentAccessLock) {
        let previous = appliedAgentAccess
        appliedAgentAccess = access
        switch access {
        case .pending:
            LocalAgentPasscodeGate.shared.setLocked(true)
        case .locked:
            LocalAgentPasscodeGate.shared.setLocked(true)
            AIAssistantHistory.flushAll()
            AIAssistantEncryptedStorage.setLocked(true)
        case .open:
            if previous != .open || AIAssistantEncryptedStorage.isLocked {
                AIAssistantEncryptedStorage.setLocked(false)
                AIAssistantHistory.flushAll()
            }
            LocalAgentPasscodeGate.shared.setLocked(false)
        }
    }

    private func updateAgentAccess() {
        let access = agentAccess(for: _lockedValue)
        if access != appliedAgentAccess {
            applyAgentAccess(access)
        }
    }

    func deferUntilPasscodeUnlock(_ action: @escaping () -> Void) -> Bool {
        return passcodeLockDeferral.deferWhileLocked(action)
    }

    var isPasscodeLocked: Signal<Bool, NoError> {
        return screenLocked.get() |> map { $0.passcodeLock } |> distinctUntilChanged
    }
    
    private let notificationListener: NotificationListener
    private let inAppSettingsDisposable = MetaDisposable()
    let accountManager: AccountManager<TelegramAccountManagerTypes>
    
    var activeAccounts: (primary: Account?, accounts: [(AccountRecordId, Account)]) {
        return notificationListener.activeAccounts
    }
    let bindings: SharedNotificationBindings
    
    private var lockers:[ModalViewController] = []
    private var localWipeOutcome: Signal<Bool, NoError>?
    
    init(activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account)]), NoError>, accountManager: AccountManager<TelegramAccountManagerTypes>, bindings: SharedNotificationBindings) {
        let screenLocked = Promise(LockNotificationsData())
        self.screenLocked = screenLocked
        self.notificationListener = NotificationListener(accountManager: accountManager, screenLocked: screenLocked.get() |> map { $0.isLocked })
        self.accountManager = accountManager
        self.bindings = bindings
        
        
        super.init()

        if #available(macOS 10.15, *) {
            PasscodeSession.setApplicationAvailable(true)
        }
        
        UNUserNotifications.initialize(manager: self)
        
        inAppSettingsDisposable.set((appNotificationSettings(accountManager: accountManager) |> deliverOnMainQueue).start(next: { [weak self] inAppSettings in
            self?.notificationListener.showNotificationsOutOfFocus = inAppSettings.showNotificationsOutOfFocus
            self?.requestUserAttention = inAppSettings.requestUserAttention
        }))

        UNUserNotifications.current?.authorize(completion: { value in
            
        })
        
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(screenIsLocked), name: NSNotification.Name(rawValue: "com.apple.screenIsLocked"), object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(screenIsUnlocked), name: NSNotification.Name(rawValue: "com.apple.screenIsUnlocked"), object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screenIsLocked), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sessionDidBecomeActive), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        if LocalAgentScreenLock.isCurrentSessionLocked {
            updateLocked { $0.withUpdatedScreenLock(true) }
            _isLockedValue.set(true)
        }

        passcodeEnabledDisposable.set((accountManager.accessChallengeData() |> map { $0.data.isLockable } |> distinctUntilChanged |> deliverOnMainQueue).start(next: { [weak self] enabled in
            self?.passcodeEnabled = enabled
            self?.updateAgentAccess()
        }))
        agentLockPolicyObserver = NotificationCenter.default.addObserver(forName: LocalAgentLockPolicy.didChange, object: nil, queue: .main, using: { [weak self] _ in
            self?.updateAgentAccess()
        })

        
        _ = (passlockTrigger.signal |> mapToSignal { show in additionalSettings(accountManager: accountManager) |> take(1) |> map { (show, $0) }} |> deliverOnMainQueue |> mapToSignal { show, settings -> Signal<Bool, NoError> in
            if show {
                LocalAgentPasscodeGate.shared.setLocked(true)
                closeInstantView()
                closeGalleryViewer(false)
                closePipVideo()
                
                var signals:[Signal<Bool, NoError>] = []

                let lock: (AccountContext)->Void = { context in
                    closeAllModals(window: context.window)
                    context.sharedContext.closeCallWindowModals()
                    _ = context.sharedContext.getAudioPlayer()?.pause()
                    let unlocked = ValuePromise<Bool>(false)
                    guard let controller = PasscodeLockController(accountManager, useTouchId: settings.useTouchId, logoutImpl: {
                        return self.logout()
                    }, onUnlock: {
                        unlocked.set(true)
                    }) else {
                        Logger.shared.log("PasscodeLock", "the lock screen could not be loaded")
                        signals.append(.single(false))
                        return
                    }

                    self.lockers.append(controller)
                    showModal(with: controller, for: context.window, isOverlay: true)
                    signals.append(unlocked.get())
                }
                appDelegate?.enumerateExternalChatContexts(lock)
                appDelegate?.enumerateAccountContexts(lock)
                let signal: Signal<Bool, NoError> = combineLatest(signals)
                |> map { values in
                    return passcodeLockIsActive(unlockedByWindow: values, loggedOut: false)
                }
                return .single(show && !signals.isEmpty) |> then(signal)
            }
            if !self.hasPasscodeState {
                return .single(false)
            }
            return .never()
        } |> deliverOnMainQueue).start(next: { lock in
                
                appDelegate?.enumerateAccountContexts({ context in
                    setRootSplitHidden(lock, in: context.window)
                })
                if !lock {
                    while !self.lockers.isEmpty {
                        self.lockers.removeLast().close()
                    }
                }
                
                self.hasPasscodeState = true
                self.updateLocked { previous -> LockNotificationsData in
                    return previous.withUpdatedPasscodeLock(lock)
                }
            })
        
        _ = (activeAccounts |> deliverOnMainQueue).start(next: { accounts in
            self.notificationListener.updateAccounts(accounts)
        })
        
        
        passlockTrigger.installIdleTrigger(self.idlePasslock)
        
    }
    
    func updatePasslock(_ signal: Signal<Bool, NoError>) {
        guard !_lockedValue.passcodeLock else {
            return
        }
        passlockTrigger.trigger(signal)
    }
    
    private var idlePasslock: Signal<Bool, NoError> {
        let lockTimeout: Signal<Int32?, NoError> = combineLatest(accountManager.accessChallengeData(), passcodeSettingsView(accountManager))
        |> map { challenge, settings -> Int32? in
            return challenge.data.isLockable ? settings.timeout : nil
        }
        |> distinctUntilChanged
        return combineLatest(lockTimeout, self.isPasscodeLocked)
        |> mapToSignal { timeout, isLocked -> Signal<Bool, NoError> in
            if isLocked {
                return .never()
            }
            guard let timeout = timeout else {
                return .single(false)
            }
            return Signal { subscriber in
                let monitor = PasslockMonitor(timeout: timeout, wallClock: {
                    return Date().timeIntervalSince1970
                }, idleTime: {
                    return Double(SystemIdleTime())
                }, resignedAt: {
                    return nil
                }, schedule: { delay, fire in
                    let timer = SwiftSignalKit.Timer(timeout: delay, repeat: false, completion: fire, queue: .mainQueue())
                    timer.start()
                    return {
                        timer.invalidate()
                    }
                }, lock: {
                    subscriber.putNext(true)
                })
                let observer = PasslockSleepObserver(monitor: monitor)
                subscriber.putNext(false)
                monitor.start()
                let stop = {
                    observer.invalidate()
                    monitor.stop()
                }
                return ActionDisposable {
                    if Queue.mainQueue().isCurrent() {
                        stop()
                    } else {
                        Queue.mainQueue().async(stop)
                    }
                }
            } |> runOn(.mainQueue())
        }
        |> deliverOnMainQueue
    }
    
    func find(_ id: AccountRecordId?) -> AccountContext? {
        return appDelegate?.activeContext(for: id)
    }
    
    func logout() -> Signal<Bool, NoError> {
        if let localWipeOutcome = self.localWipeOutcome {
            return localWipeOutcome
        }
        guard let rootPath = appDelegate?.containerUrl else {
            return .single(false)
        }
        let accountManager = self.accountManager
        let ids = self.activeAccounts.accounts.map { $0.0 }
        let outcome = Promise<Bool>()
        let result = outcome.get() |> take(1)
        self.localWipeOutcome = result
        let committed: Signal<Bool, NoError> = Signal { subscriber in
            let lock = acquireLocalWipeLock(rootPath: rootPath)
            guard writeLocalWipeMarker(rootPath: rootPath) else {
                releaseLocalWipeLock(lock)
                Logger.shared.logCritical("LocalWipe", "marker could not be written, logout aborted")
                subscriber.putNext(false)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            let shredded = shredLocalDatabaseKey(rootPath: rootPath)
            if #available(macOS 10.15, *) {
                _ = try? resetWalletLocalSecrets()
            }
            Logger.shared.logCritical("LocalWipe", "marker written, key shredded: \(shredded)")
            subscriber.putNext(true)
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(Queue.concurrentDefaultQueue())
        let recordsRemoved = accountManager.accountRecords()
        |> filter { view in
            return !view.records.contains(where: { ids.contains($0.id) })
        }
        |> take(1)
        |> ignoreValues
        let serverLogout = (combineLatest(ids.map { logoutFromAccount(id: $0, accountManager: accountManager, alreadyLoggedOutRemotely: false) }) |> ignoreValues |> then(recordsRemoved))
        |> timeout(5.0, queue: Queue.mainQueue(), alternate: .complete())
        _ = (committed |> deliverOnMainQueue).start(next: { [weak self] committed in
            guard committed else {
                self?.localWipeOutcome = nil
                outcome.set(.single(false))
                return
            }
            LocalAgentAccountLifecycle.accountsRemoved(nil)
            self?.passcodeLockDeferral.discardPendingAction()
            _ = (serverLogout |> deliverOnMainQueue).start(completed: {
                SharedNotificationManager.relaunchAfterLocalWipe()
            })
        })
        return result
    }

    static func relaunchAfterLocalWipe() {
        do {
            try appRelaunchProcess().run()
        } catch {
            Logger.shared.logCritical("LocalWipe", "relaunch failed: \(error)")
        }
        NSApp.terminate(nil)
    }
    
    
    @objc func screenIsLocked() {
        
        if !_lockedValue.passcodeLock {
            passlockTrigger.trigger(accountManager.transaction { transaction -> Bool in
                switch transaction.getAccessChallengeData() {
                case .none:
                    return false
                default:
                    return true
                }
            })
        }
        
        updateLocked { (previous) -> LockNotificationsData in
            return previous.withUpdatedScreenLock(true)
        }
        _isLockedValue.set(true)
    }
    
    @objc func sessionDidBecomeActive() {
        LocalAgentScreenLock.whenUnlocked { [weak self] in
            guard let self, self._lockedValue.screenLock else {
                return
            }
            self.screenIsUnlocked()
        }
    }

    @objc func screenIsUnlocked() {
        updateLocked { (previous) -> LockNotificationsData in
            return previous.withUpdatedScreenLock(false)
        }
        _isLockedValue.set(false)
    }
    
    private let _isLockedValue = ValuePromise(false, ignoreRepeated: true)
    var isLockedValue: Signal<Bool, NoError> {
        return _isLockedValue.get()
    }

    
    var isLocked: Bool {
        return _lockedValue.isLocked
    }
    
    private(set) var requestUserAttention: Bool = false
}

func setRootSplitHidden(_ hidden: Bool, in window: NSWindow) {
    for subview in window.contentView?.subviews ?? [] {
        if let container = subview as? ApplicationContainerView {
            container.setSplitHidden(hidden)
            break
        }
        if let subview = subview as? LoomSplitView {
            subview.isHidden = hidden
            break
        }
    }
}
