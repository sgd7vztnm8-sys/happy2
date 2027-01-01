//  LoginWebView.swift — 内置官方登录页（对应 Android 版 LoginActivity）
//  打开立创官方登录（passport.jlc.com -> szlcsc.com），
//  登录成功后从 WKWebsiteDataStore 抓取 szlcsc.com 的 Cookie 并保存。
import SwiftUI
import WebKit

struct LoginWebView: View {
    @Environment(\.dismiss) var dismiss
    @State private var showSaved = false
    @State private var savedMsg = ""

    var body: some View {
        NavigationView {
            WebView {
                // 登录成功跳回 szlcsc.com 后，点右上角按钮保存 Cookie
            }
            .ignoresSafeArea(edges: .bottom)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .principal) {
                    Text("立创官方登录").font(.headline)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存登录Cookie") {
                        Task { await captureAndSave() }
                    }
                }
            }
            .alert("Cookie", isPresented: $showSaved) {
                Button("好的", role: .cancel) {
                    if savedMsg.contains("成功") { dismiss() }
                }
            } message: {
                Text(savedMsg)
            }
        }
        .navigationViewStyle(.stack)
    }

    /// 抓取 WKWebView 中 szlcsc.com 的全部 Cookie，拼成 Cookie 串并保存 + 校验
    func captureAndSave() async {
        let store = WKWebsiteDataStore.default()
        let cookies = await store.httpCookieStore.allCookies()
        var picked: [String: String] = [:]
        var prio: [String: Int] = [:]
        var order: [String] = []
        for c in cookies {
            guard c.domain.contains("szlcsc.com") else { continue }
            let pri = c.domain.hasPrefix(".") ? 1 : 2
            if let old = prio[c.name] {
                if pri > old { picked[c.name] = c.value; prio[c.name] = pri }
            } else {
                picked[c.name] = c.value; prio[c.name] = pri; order.append(c.name)
            }
        }
        let cookieStr = order.compactMap { k in picked[k].map { "\(k)=\($0)" } }.joined(separator: "; ")
        if cookieStr.isEmpty {
            savedMsg = "未抓到 szlcsc.com 的 Cookie。请先在页面里完成登录（登录成功后地址栏会跳到 szlcsc.com），再点本按钮。"
            showSaved = true
            return
        }
        Prefs.shared.cookie = cookieStr
        Prefs.shared.cookieSavedAt = Date()
        let v = await CouponEngine.verify(rawCookie: cookieStr)
        LogStore.shared.append("[\(CouponEngine.nowTime())] [登录] 已抓取并保存 Cookie（\(order.count) 项）；校验：\(v.message)")
        savedMsg = v.ok ? "已保存并校验成功\n\(v.message)" : "已保存，但校验未通过：\(v.message)"
        showSaved = true
    }
}

struct WebView: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = WKWebsiteDataStore.default()   // 持久化，保留 passport 登录态
        let wv = WKWebView(frame: .zero, configuration: cfg)
        // 打开官方登录入口（passport 会写 szlcsc.com 域登录态）
        wv.load(URLRequest(url: URL(string: "https://passport.jlc.com/login?redirect=https%3A%2F%2Fwww.szlcsc.com%2Fcoupon.html")!))
        return wv
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
