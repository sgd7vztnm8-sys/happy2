//  DailyScheduler.swift — 每日自动领券（BGTaskScheduler + 本地通知，对应 Android JobScheduler + BootReceiver）
import Foundation
import BackgroundTasks
import UserNotifications

enum DailyScheduler {
    static let taskID = "com.yg.ljcoupon.daily"

    // MARK: 注册（App 启动时调用一次）
    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskID, using: nil) { task in
            if let t = task as? BGAppRefreshTask { handle(t) }
            else { task.setTaskCompleted(success: false) }
        }
    }

    // MARK: 下一次运行时间（今天的 HH:MM 已过则排明天）
    static func nextRunDate(hour: Int, minute: Int) -> Date {
        let cal = Calendar.current
        let now = Date()
        var comps = cal.dateComponents([.year, .month, .day], from: now)
        comps.hour = hour; comps.minute = minute; comps.second = 0
        if let today = cal.date(from: comps) {
            if today > now { return today }
        }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now) {
            let c2 = cal.dateComponents([.year, .month, .day], from: tomorrow)
            var c3 = c2
            c3.hour = hour; c3.minute = minute; c3.second = 0
            if let t = cal.date(from: c3) { return t }
        }
        return now.addingTimeInterval(86400)
    }

    // MARK: 向系统提交 BGTask 请求
    @discardableResult
    static func schedule() -> Bool {
        let p = Prefs.shared
        guard p.dailyEnabled else { return false }
        let req = BGAppRefreshTaskRequest(identifier: taskID)
        req.earliestBeginDate = nextRunDate(hour: p.dailyHour, minute: p.dailyMinute)
        do {
            try BGTaskScheduler.shared.submit(req)
            LogStore.shared.append("[\(CouponEngine.nowTime())] [定时] 已排程 \(p.dailyTimeText)（\(nextRunDate(hour: p.dailyHour, minute: p.dailyMinute))）")
            return true
        } catch {
            LogStore.shared.append("[\(CouponEngine.nowTime())] [定时] 排程失败: \(error.localizedDescription)")
            return false
        }
    }

    static func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskID)
    }

    // MARK: BGTask 执行
    private static func handle(_ task: BGAppRefreshTask) {
        schedule()   // 先排好下一次
        let p = Prefs.shared
        let log = LogStore.shared
        let work = Task {
            let sum = await CouponEngine.runOnce(
                rawCookie: p.cookie, jitter: p.isJitter,
                listener: CouponEngine.Listener(),
                stop: { false }, logFile: log)
            await Notifier.notifyResult(sum)
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = { work.cancel() }
    }

    // MARK: 前台补跑：App 打开时若今天到了点还没跑，立即补一次
    static func catchUpIfNeeded() async {
        let p = Prefs.shared
        guard p.dailyEnabled else { return }
        let df = DateFormatter(); df.dateFormat = "yyyyMMdd"
        let key = "ljsc_last_daily_" + df.string(from: Date())
        if UserDefaults.standard.bool(forKey: key) { return }
        let scheduled = Calendar.current.date(bySettingHour: p.dailyHour, minute: p.dailyMinute, second: 0, of: Date()) ?? Date()
        guard Date() >= scheduled else { return }
        UserDefaults.standard.set(true, forKey: key)
        let log = LogStore.shared
        let sum = await CouponEngine.runOnce(
            rawCookie: p.cookie, jitter: p.isJitter,
            listener: CouponEngine.Listener(),
            stop: { false }, logFile: log)
        await Notifier.notifyResult(sum)
    }
}

enum Notifier {
    static func requestAuth() {
        let c = UNUserNotificationCenter.current()
        c.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    static func notifyResult(_ sum: CouponEngine.Summary) async {
        let c = UNUserNotificationCenter.current()
        let settings = await c.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        let content = UNMutableNotificationContent()
        content.title = sum.okRun ? "领券完成：成功 \(sum.ok) 张" : "领券失败"
        content.body = sum.toDisplayText()
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        try? await c.add(req)
    }
}
