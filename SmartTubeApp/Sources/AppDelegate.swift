#if os(iOS)
import BackgroundTasks
import OSLog
import SmartTubeIOS
import SmartTubeIOSCore
import UIKit

private let appDelegateLog = Logger(subsystem: appSubsystem, category: "AppDelegate")

/// Sendable box so the launch handler can hop to the MainActor with the
/// (non-Sendable) BGAppRefreshTask under Swift 6 strict concurrency.
private final class BackgroundRefreshTaskBox: @unchecked Sendable {
    let task: BGAppRefreshTask

    init(_ task: BGAppRefreshTask) {
        self.task = task
    }
}

/// Tracks BGTask completion across the MainActor handler and the expiration
/// handler (which can run on an arbitrary queue) so `setTaskCompleted` is only
/// called once.
private final class BackgroundRefreshWork: @unchecked Sendable {
    private let task: BGAppRefreshTask
    private let lock = NSLock()
    private var completed = false

    init(task: BGAppRefreshTask) {
        self.task = task
    }

    func complete(success: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard !completed else { return }
        completed = true
        task.setTaskCompleted(success: success)
    }
}

/// Provides the per-screen orientation mask that UIKit queries on every
/// orientation-change event. Returns `.allButUpsideDown` so that
/// `UIWindowScene.requestGeometryUpdate` can successfully request landscape
/// when the player opens and portrait when it closes. Proactive
/// portrait↔landscape transitions are managed by `OrientationManager`.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        registerNotificationRefreshTask()
        scheduleNextNotificationRefresh()
        return true
    }

    #if ENABLE_DOWNLOADS
    /// V5 background downloads — INTEGRATOR REVIEW: this hook is required
    /// so the system can relaunch the app for finished background-transfer
    /// events. It only recreates the download session (same identifier) and
    /// stores the completion handler inside `VideoDownloadService`; no
    /// download logic lives here. Foreign identifiers complete immediately.
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        VideoDownloadService.handleBackgroundEvents(
            identifier: identifier, completionHandler: completionHandler)
    }
    #endif

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        // Return .allButUpsideDown at all times so that:
        // 1. UIKit's intersection with the view controller hierarchy does not
        //    restrict to portrait-only while the full-screen player cover is
        //    being presented (PresentationHostingController caches the supported
        //    mask at creation time, before PlayerView.onAppear fires).
        // 2. OrientationManager.requestGeometryUpdate can successfully request
        //    landscape when the player opens and portrait when it closes.
        // Proactive portrait↔landscape transitions are still managed by
        // OrientationManager via UIWindowScene.requestGeometryUpdate.
        let mask = UIInterfaceOrientationMask.allButUpsideDown
        appDelegateLog.notice(
            "[AppDelegate] supportedInterfaceOrientationsFor — returning mask=\(mask.rawValue) playerIsActive=\(OrientationManager.shared.playerIsActive)"
        )
        return mask
    }

    // MARK: - Background notification refresh (YT-09)

    private func registerNotificationRefreshTask() {
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: ChannelNotificationService.backgroundRefreshTaskIdentifier,
            using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            let box = BackgroundRefreshTaskBox(refreshTask)
            Task { @MainActor in
                await Self.handleNotificationRefresh(box)
            }
        }
    }

    @MainActor
    private func scheduleNextNotificationRefresh() {
        Task { @MainActor in
            await Self.scheduleNextNotificationRefreshTask()
        }
    }

    /// Runs the background channel-upload poll using persisted channels and the
    /// live notification permission, off the main actor, then reschedules.
    @MainActor
    private static func handleNotificationRefresh(_ box: BackgroundRefreshTaskBox) async {
        let task = box.task
        let work = BackgroundRefreshWork(task: task)
        let operation = Task.detached(priority: .utility) { () -> Bool in
            let settings = AppSettings.load()
            _ = await ChannelNotificationService.runBackgroundRefresh(
                enabled: settings.channelNotificationsEnabled)
            return !Task.isCancelled
        }
        task.expirationHandler = {
            operation.cancel()
            work.complete(success: false)
        }
        let success = await operation.value
        work.complete(success: success)
        await scheduleNextNotificationRefreshTask()
    }

    @MainActor
    static func scheduleNextNotificationRefreshTask() async {
        let identifier = ChannelNotificationService.backgroundRefreshTaskIdentifier
        let enabled = AppSettings.load().channelNotificationsEnabled
        guard enabled else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            return
        }
        let plan = await ChannelNotificationService.backgroundRefreshPlan(enabled: true)
        guard plan.shouldSchedule, let earliest = plan.earliestBeginDate else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            return
        }
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = earliest
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            appDelegateLog.error(
                "BGAppRefreshTask submit failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
#endif
