//  ContentView.swift — 主界面（对应 Android 版 MainActivity，功能一一对应）
import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var log = LogStore.shared
    @State private var showLogin = false
    @State private var jitter = Prefs.shared.isJitter
    @State private var dailyEnabled = Prefs.shared.dailyEnabled
    @State private var showTimePicker = false
    @State private var cookieSetAt: Date = Prefs.shared.cookieSavedAt

    @State private var running = false
    @State private var stopFlag = false
    @State private var statusText = "未配置 Cookie"
    @State private var lastSummary = ""
    @Environment(\.scenePhase) var scenePhase

    var body: some View {
        NavigationView {
            List {
                // 状态
                Section("账号") {
                    HStack {
                        Image(systemName: hasCookie ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundColor(hasCookie ? .green : .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(hasCookie ? "已配置 · 已登录" : "未配置")
                                .font(.headline)
                            if hasCookie {
                                Text("保存于 \(fmt(cookieSetAt))，Cookie 过期后重新登录即可")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                    Button {
                        showLogin = true
                    } label: {
                        Text("账号密码 / 短信验证码登录")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.yellow)

                    HStack(spacing: 12) {
                        Button("粘贴剪贴板") { pasteCookie() }
                        Button("校验登录") { Task { await verify() } }
                        Spacer()
                    }
                    .font(.subheadline)
                    Text(statusText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                // 领券
                Section("领券") {
                    Button {
                        if running { stopFlag = true } else { Task { await runNow() } }
                    } label: {
                        Text(running ? "停止" : "立即领券（后台请求）")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(running ? .red : .green)

                    Toggle("随机抖动间隔（2~6 秒）", isOn: $jitter)
                        .onChange(of: jitter) { v in
                            Prefs.shared.isJitter = v
                            log.append("[\(CouponEngine.nowTime())] 随机抖动间隔: \(v ? "开" : "关")")
                        }

                    Toggle("每日自动（\(Prefs.shared.dailyTimeText)）", isOn: $dailyEnabled)
                        .onChange(of: dailyEnabled) { v in
                            Prefs.shared.dailyEnabled = v
                            Notifier.requestAuth()
                            if v { DailyScheduler.schedule() } else { DailyScheduler.cancel() }
                        }
                    if dailyEnabled {
                        Button("修改时间（当前 \(Prefs.shared.dailyTimeText)）") { showTimePicker = true }
                            .font(.subheadline)
                    }
                }

                // 结果
                if !lastSummary.isEmpty {
                    Section("最近一次结果") {
                        Text(lastSummary).font(.caption)
                    }
                }

                // 日志
                Section("日志（\(log.lines.count) 行）") {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                ForEach(Array(log.lines.indices), id: \.self) { idx in
                                    Text(log.lines[idx]).font(.system(size: 10, design: .monospaced))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .frame(height: 220)
                        .onChange(of: log.lines.count) { _ in
                            if let last = log.lines.last { proxy.scrollTo(log.lines.count - 1, anchor: .bottom) }
                        }
                    }
                    HStack {
                        Button("复制日志") { UIPasteboard.general.string = log.readText() }
                        Spacer()
                        Button("清空日志", role: .destructive) { log.clear() }
                    }
                    .font(.subheadline)
                }
            }
            .navigationTitle("立创领券助手")
            .sheet(isPresented: $showLogin) { LoginWebView() }
            .sheet(isPresented: $showTimePicker) { timePicker }
            .onAppear {
                if Prefs.shared.cookie.contains("=") { statusText = "Cookie 已就绪，点「校验登录」确认有效性" }
                Task { await DailyScheduler.catchUpIfNeeded() }
            }
            .onChange(of: scenePhase) { ph in
                if ph == .active { Task { await DailyScheduler.catchUpIfNeeded() } }
            }
        }
        .navigationViewStyle(.stack)
    }

    // 时间选择 sheet
    var timePicker: some View {
        NavigationView {
            VStack {
                Spacer()
                DatePicker("", selection: Binding(
                    get: { DailyScheduler.nextRunDate(hour: Prefs.shared.dailyHour, minute: Prefs.shared.dailyMinute) },
                    set: { d in
                        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                        Prefs.shared.dailyHour = c.hour ?? 0
                        Prefs.shared.dailyMinute = c.minute ?? 0
                    }), displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                Spacer()
            }
            .navigationTitle("每日运行时刻")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        showTimePicker = false
                        DailyScheduler.schedule()
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    var hasCookie: Bool { !Prefs.shared.cookie.isEmpty }

    func fmt(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm"
        return f.string(from: d)
    }

    // MARK: 动作

    func pasteCookie() {
        let s = UIPasteboard.general.string ?? ""
        if CouponEngine.buildCookie(s).isEmpty {
            statusText = "剪贴板里没有可用的 Cookie 内容"
            return
        }
        Prefs.shared.cookie = CouponEngine.buildCookie(s)
        Prefs.shared.cookieSavedAt = Date()
        cookieSetAt = Date()
        statusText = "已保存剪贴板 Cookie，正在校验…"
        Task { await verify() }
    }

    func verify() async {
        statusText = "校验中…"
        let v = await CouponEngine.verify(rawCookie: Prefs.shared.cookie)
        statusText = v.message
        log.append("[\(CouponEngine.nowTime())] [校验] \(v.ok ? "OK" : "失败") \(v.message)")
    }

    func runNow() async {
        running = true
        stopFlag = false
        let p = Prefs.shared
        let sum = await CouponEngine.runOnce(
            rawCookie: p.cookie, jitter: p.isJitter,
            listener: CouponEngine.Listener(onLog: { _ in }, onProgress: { _, _, _ in }),
            stop: { stopFlag }, logFile: log)
        lastSummary = sum.toDisplayText()
        running = false
        await Notifier.notifyResult(sum)
    }
}
