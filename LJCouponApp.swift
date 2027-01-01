//  LJCouponApp.swift — App 入口（BGTask 必须在启动完成前注册）
import SwiftUI
import BackgroundTasks

@main
struct LJCouponApp: App {
    init() {
        DailyScheduler.register()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
