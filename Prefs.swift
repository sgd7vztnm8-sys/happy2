//  Prefs.swift — 本地配置（对应 Android 版 Prefs.java）
import Foundation

final class Prefs {
    static let shared = Prefs()
    private let d = UserDefaults.standard

    private enum K {
        static let cookie = "ljsc_cookie"
        static let cookieSavedAt = "ljsc_cookie_saved_at"
        static let jitter = "ljsc_jitter"
        static let dailyEnabled = "ljsc_daily_enabled"
        static let dailyHour = "ljsc_daily_hour"
        static let dailyMinute = "ljsc_daily_minute"
    }

    var cookie: String {
        get { d.string(forKey: K.cookie) ?? "" }
        set { d.set(newValue, forKey: K.cookie) }
    }
    var cookieSavedAt: Date {
        get { d.object(forKey: K.cookieSavedAt) as? Date ?? Date.distantPast }
        set { d.set(newValue, forKey: K.cookieSavedAt) }
    }
    /// 随机抖动间隔开关（默认开，2~6 秒随机）
    var isJitter: Bool {
        get { d.object(forKey: K.jitter) as? Bool ?? true }
        set { d.set(newValue, forKey: K.jitter) }
    }
    /// 每日自动领券开关
    var dailyEnabled: Bool {
        get { d.bool(forKey: K.dailyEnabled) }
        set { d.set(newValue, forKey: K.dailyEnabled) }
    }
    var dailyHour: Int {
        get { d.object(forKey: K.dailyHour) as? Int ?? 0 }
        set { d.set(newValue, forKey: K.dailyHour) }
    }
    var dailyMinute: Int {
        get { d.object(forKey: K.dailyMinute) as? Int ?? 5 }
        set { d.set(newValue, forKey: K.dailyMinute) }
    }
    var dailyTimeText: String {
        String(format: "%02d:%02d", dailyHour, dailyMinute)
    }
}
