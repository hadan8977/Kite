import AppKit
import Sparkle

// Looks for a newer Kite at every launch and once a day, fetches it in the background, and changes over when nobody is using this one.
@MainActor final class Update: NSObject, ObservableObject, SPUUpdaterDelegate {
    var idle: () -> Bool = { false }
    private var controller: SPUStandardUpdaterController?
    // Fetched and waiting for a quiet moment.
    private var install: (() -> Void)?, ready: Task<Void, Never>?
    @Published private var checkable = false
    var free: Bool { install != nil || checkable || previewing }
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    // Only the packaged app knows where its updates are.
    func start() {
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        self.controller = controller
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$checkable)
        if controller.updater.automaticallyChecksForUpdates { controller.updater.checkForUpdatesInBackground() }
    }
    var automatic: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            objectWillChange.send()
            controller?.updater.automaticallyChecksForUpdates = newValue
            controller?.updater.automaticallyDownloadsUpdates = newValue
            if newValue { wait() } else { ready?.cancel() }
        }
    }
    var available: Bool { controller != nil || previewing }
    func check() { if let install { install() } else { controller?.checkForUpdates(nil) } }
    private func wait() {
        ready?.cancel()
        guard let install else { return }
        ready = Task {
            // A moment without anyone in it, not a gap between two sentences.
            var quiet = 0
            while quiet < 10 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                quiet = idle() ? quiet + 1 : 0
            }
            install()
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock install: @escaping () -> Void) -> Bool {
        nonisolated(unsafe) let install = install
        MainActor.assumeIsolated { objectWillChange.send(); self.install = install; if automatic { wait() } }
        return true
    }
}
