//  CouponEngine.swift
//  立创领券助手 iOS 版 — 领券核心引擎（纯 HTTP，与 Android 版同一套规则）
//  流程：GET coupon.html -> 解析全部 coupon-item -> 对未领取且有“抢/领取”按钮的券
//        逐个 GET https://www.szlcsc.com/getCoupon/{data-id}

import Foundation

enum CouponEngine {

    static let urlCoupon = "https://www.szlcsc.com/coupon.html"
    static let urlGetCoupon = "https://www.szlcsc.com/getCoupon/"

    // Chrome UA（与 Android 版一致，保持同一请求指纹）
    static let ua = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    // 快速模式 450~700ms；抖动模式 2~6 秒
    static let fastDelayMin: UInt64 = 450_000_000
    static let fastDelayRand: UInt64 = 250_000_000
    static let delayMin: UInt64 = 2_000_000_000
    static let delayMax: UInt64 = 6_000_000_000
    // 限速冷却：抖动 12~18 秒，快速 6 秒
    static let slowDelayMin: UInt64 = 12_000_000_000
    static let slowDelayMax: UInt64 = 18_000_000_000
    static let slowDelayFast: UInt64 = 6_000_000_000

    // MARK: - 数据模型

    struct Card {
        var id = ""
        var name = ""
        var isReceive = ""
        var isInvalid = ""
        var isDone = ""
        var btn = ""
        var money = ""
    }

    struct Resp {
        let status: Int
        let body: String
    }

    final class Summary {
        var time = ""
        var okRun = false
        var error = ""
        var totalCards = 0
        var alreadyReceived = 0
        var todo = 0
        var ok = 0
        var fail = 0
        var processed = 0
        var stopped = false
        var elapsedMs: Int64 = 0
        var msgs: [String: Int] = [:]      // 保持插入顺序用 msgsOrder
        var msgsOrder: [String] = []

        func addMsg(_ m: String) {
            if msgs[m] == nil { msgsOrder.append(m) }
            msgs[m, default: 0] += 1
        }

        func toDisplayText() -> String {
            var sb: [String] = []
            sb.append("运行时间：\(time)（耗时 \(String(format: "%.1f", Double(elapsedMs) / 1000.0)) 秒）")
            if !error.isEmpty { sb.append("结果：\(error)") }
            if totalCards > 0 {
                sb.append("券中心展示 \(totalCards) 张：已领 \(alreadyReceived) · 未领/可抢 \(todo)")
            }
            if todo > 0 {
                var line = "本次成功 \(ok) 张 · 失败 \(fail) 张"
                if stopped { line += " · 已手动停止" }
                sb.append(line)
                var shown = 0
                for m in msgsOrder where shown < 6 {
                    sb.append("  · \(msgs[m]!) 张：\(Summary.shortMsg(m))")
                    shown += 1
                }
            }
            return sb.joined(separator: "\n")
        }

        static func shortMsg(_ m: String) -> String {
            if m.contains("领完") { return "今日已领完（明天可再试）" }
            if m.contains("PLUS") { return "PLUS 会员专享" }
            if m.contains("学生") { return "仅限学生认证" }
            if m.contains("新客") { return "品牌/品类首单新客限制" }
            if m.contains("级别") || m.contains("等级") { return "会员等级不足" }
            return String(m.prefix(40))
        }
    }

    // MARK: - 回调

    struct Listener {
        var onLog: (String) -> Void = { _ in }
        var onProgress: (Int, Int, Int) -> Void = { _, _, _ in }
    }

    // MARK: - Cookie 处理

    /// 支持整段 Cookie 字符串、cookies JSON 数组、或浏览器导出的 {cookies:[...]} JSON
    static func buildCookie(_ raw: String?) -> String {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return "" }
        if s.hasPrefix("[") || s.hasPrefix("{") {
            guard let data = s.data(using: .utf8) else { return "" }
            var arr: [Any] = []
            if let ja = try? JSONSerialization.jsonObject(with: data) as? [Any] {
                arr = ja
            } else if let jo = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let cs = jo["cookies"] as? [Any] { arr = cs }
                else if jo["name"] != nil && jo["value"] != nil { arr = [jo] }
            }
            guard !arr.isEmpty else { return "" }
            let now = Date().timeIntervalSince1970
            var picked: [String: String] = [:]
            var prio: [String: Int] = [:]
            var order: [String] = []
            for c in arr {
                guard let d = c as? [String: Any] else { continue }
                let dom = (d["domain"] as? String) ?? ""
                guard dom.contains("szlcsc.com") else { continue }
                let path = (d["path"] as? String) ?? "/"
                if path != "/" && path != "/coupon.html" { continue }
                if let exp = d["expires"] as? Double, exp > 0, exp < now { continue }
                if let exp = (d["expires"] as? NSNumber)?.doubleValue, exp > 0, exp < now { continue }
                guard let name = d["name"] as? String, !name.isEmpty else { continue }
                let value = (d["value"] as? String) ?? ""
                let pri = dom.hasPrefix(".") ? 1 : 2
                if let old = prio[name] {
                    if pri > old { picked[name] = value; prio[name] = pri }
                } else {
                    picked[name] = value; prio[name] = pri; order.append(name)
                }
            }
            return order.compactMap { k in
                if let v = picked[k] { return "\(k)=\(v)" } else { return nil }
            }.joined(separator: "; ")
        }
        if s.lowercased().hasPrefix("cookie:") { s = String(s.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
        s = s.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        return s.trimmingCharacters(in: .whitespaces)
    }

    static func looksLoggedIn(_ cookie: String) -> Bool {
        cookie.contains("isLoginCustomerFlag")
    }

    // MARK: - HTTP

    static func httpGet(_ urlStr: String, cookie: String, ajax: Bool) async -> Resp {
        guard let url = URL(string: urlStr) else { return Resp(status: 0, body: "") }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 25
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        if !cookie.isEmpty { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
        if ajax {
            req.setValue("application/json, text/javascript, */*; q=0.01", forHTTPHeaderField: "Accept")
            req.setValue(urlCoupon, forHTTPHeaderField: "Referer")
            req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        } else {
            req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        }
        // 允许跳转，跟随 302（iOS URLSession 默认跟随）
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let body = String(data: data, encoding: .utf8) ?? ""
            return Resp(status: code, body: body)
        } catch {
            return Resp(status: 0, body: "")
        }
    }

    // MARK: - 解析

    private static func attr(_ block: String, _ name: String) -> String {
        let pat = NSRegularExpression.escapedPattern(for: name) + "=\"([^\"]*)\""
        guard let re = try? NSRegularExpression(pattern: pat) else { return "" }
        let ns = block as NSString
        if let m = re.firstMatch(in: block, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 {
            return ns.substring(with: m.range(at: 1))
        }
        return ""
    }

    static func parseCards(_ html: String) -> [Card] {
        var cards: [Card] = []
        let ns = html as NSString
        guard let reItem = try? NSRegularExpression(pattern: "<div class=\"coupon-item[ \"]") else { return cards }
        let matches = reItem.matches(in: html, range: NSRange(location: 0, length: ns.length))
        guard let idRe = try? NSRegularExpression(pattern: "data-id=\"([0-9A-Fa-f]{32})\""),
              let btnRe = try? NSRegularExpression(pattern: "coupon-item-btn-text\">\\s*([^<]+?)\\s*<"),
              let moneyRe = try? NSRegularExpression(pattern: "class=\"money[^\"]*\">\\s*([^<]+?)\\s*<")
        else { return cards }

        for (i, m) in matches.enumerated() {
            let start = m.range.location
            let end = i + 1 < matches.count ? matches[i + 1].range.location : ns.length
            let block = ns.substring(with: NSRange(location: start, length: end - start))
            let bid = block as NSString
            guard let mid = idRe.firstMatch(in: block, range: NSRange(location: 0, length: bid.length)) else { continue }
            var c = Card()
            c.id = bid.substring(with: mid.range(at: 1))
            c.name = attr(block, "data-name")
            c.isReceive = attr(block, "data-isReceive")
            c.isInvalid = attr(block, "data-isInvalid")
            c.isDone = attr(block, "data-isDone")
            let bns = block as NSString
            if let mb = btnRe.firstMatch(in: block, range: NSRange(location: 0, length: bns.length)) {
                c.btn = bns.substring(with: mb.range(at: 1)).trimmingCharacters(in: .whitespaces)
            }
            if let mo = moneyRe.firstMatch(in: block, range: NSRange(location: 0, length: bns.length)) {
                c.money = bns.substring(with: mo.range(at: 1)).trimmingCharacters(in: .whitespaces)
            }
            cards.append(c)
        }
        return cards
    }

    static func parseResult(_ txt: String?) -> (String, String) {
        var res = "", msg = ""
        let s = txt ?? ""
        if let d = s.data(using: .utf8),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            res = (j["result"] as? String) ?? ""
            msg = (j["msg"] as? String) ?? (j["message"] as? String) ?? ""
            if msg.isEmpty, let n = j["msg"] as? NSNumber { msg = n.stringValue }
        }
        if msg.isEmpty {
            if let re = try? NSRegularExpression(pattern: "\"msg\"\\s*:\\s*\"([^\"]*)\"") {
                let ns = s as NSString
                if let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) {
                    msg = ns.substring(with: m.range(at: 1))
                }
            }
            if let re2 = try? NSRegularExpression(pattern: "\"result\"\\s*:\\s*\"([^\"]*)\"") {
                let ns = s as NSString
                if let m = re2.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) {
                    res = ns.substring(with: m.range(at: 1))
                }
            }
            if msg.isEmpty { msg = String(s.prefix(160)) }
        }
        return (res, msg)
    }

    static func shortWait(_ minNs: UInt64, _ maxNs: UInt64) -> UInt64 {
        minNs + UInt64.random(in: 0..<(maxNs - minNs))
    }

    static func nowTime() -> String {
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; f.timeZone = .current
        return f.string(from: Date())
    }
    static func nowFull() -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; f.timeZone = .current
        return f.string(from: Date())
    }

    // MARK: - 主流程

    /// 单次领券。cookie 传原始（字符串或 JSON），内部归一化。
    static func runOnce(rawCookie: String, jitter: Bool,
                        listener: Listener = Listener(),
                        stop: @escaping () -> Bool,
                        logFile: LogStore) async -> Summary {
        let sum = Summary()
        let t0 = Date()
        sum.time = nowFull()

        func log(_ s: String) {
            let line = "[\(nowTime())] \(s)"
            logFile.append(line)
            listener.onLog(line)
        }

        let cookie = buildCookie(rawCookie)
        if cookie.isEmpty {
            sum.error = "未配置 Cookie"
            log("!! 没有 Cookie，请在 App 里登录或粘贴 Cookie")
            sum.elapsedMs = Int64(Date().timeIntervalSince(t0) * 1000)
            return sum
        }
        if !looksLoggedIn(cookie) {
            log("!! Cookie 中缺少 isLoginCustomerFlag，可能未登录或 Cookie 不完整")
        }
        log("=== 开始后台领券 ===")
        log(jitter ? "请求间隔: 随机抖动 2~6 秒" : "请求间隔: 快速 450~700ms")
        listener.onProgress(0, 0, 0)

        let page = await httpGet(urlCoupon, cookie: cookie, ajax: false)
        log("coupon.html status=\(page.status) len=\(page.body.count)")
        if page.status == 0 {
            sum.error = "网络请求失败，请检查网络"
            sum.elapsedMs = Int64(Date().timeIntervalSince(t0) * 1000)
            return sum
        }
        if page.body.count < 1000 {
            sum.error = "页面过短（\(page.body.count) 字节），可能被风控或 Cookie 已失效"
            log("!! \(sum.error)")
            sum.elapsedMs = Int64(Date().timeIntervalSince(t0) * 1000)
            return sum
        }
        logFile.saveHtml(page.body)

        let cards = parseCards(page.body)
        var todo: [Card] = []
        for c in cards {
            if c.isReceive.lowercased() == "true" { sum.alreadyReceived += 1 }
            else if !c.id.isEmpty && (c.btn.contains("抢") || c.btn.contains("领取")) { todo.append(c) }
        }
        sum.totalCards = cards.count
        sum.todo = todo.count
        log("CARDS total=\(cards.count) 已领=\(sum.alreadyReceived) 可抢=\(todo.count)")
        if todo.isEmpty {
            sum.okRun = true
            log("== 没有可抢的券（今日已领完或已全部领取） ==")
            sum.elapsedMs = Int64(Date().timeIntervalSince(t0) * 1000)
            return sum
        }

        var okCount = 0
        for (k, x) in todo.enumerated() {
            if stop() { sum.stopped = true; log("!! 用户已停止"); break }
            let rr = await httpGet(urlGetCoupon + x.id, cookie: cookie, ajax: true)
            let pr = parseResult(rr.body)
            let res = pr.0, msg = pr.1
            sum.addMsg(msg.isEmpty ? "HTTP \(rr.status)" : msg)
            if res.lowercased() == "success" {
                okCount += 1
                let nm = String(x.name.prefix(30))
                log("OK \(k + 1)/\(todo.count) \(nm) | \(x.money) | \(msg)")
            }
            if (k + 1) % 10 == 0 { log(".. \(k + 1)/\(todo.count) ok=\(okCount)") }
            let done = k + 1
            await MainActor.run { listener.onProgress(done, todo.count, okCount) }
            logFile.saveResult(time: nowFull(), total: todo.count, ok: okCount, done: done)

            var wait: UInt64
            if jitter { wait = shortWait(delayMin, delayMax) }
            else { wait = shortWait(fastDelayMin, fastDelayMin + fastDelayRand) }
            if msg.contains("频繁") || msg.contains("太快") || msg.contains("稍后再") || msg.contains("异常") {
                wait = jitter ? shortWait(slowDelayMin, slowDelayMax) : slowDelayFast
                log("!! 触发限速: \(msg)，冷却 \(wait / 1_000_000)ms")
            }
            try? await Task.sleep(nanoseconds: wait)
        }
        sum.ok = okCount
        sum.fail = (sum.processed > 0 ? sum.processed : todo.count) - okCount
        sum.fail = max(0, todo.count - okCount - (sum.stopped ? 1 : 0))
        sum.okRun = true
        log("=== 完成: 成功 \(okCount) / 可抢 \(todo.count) ===")
        let sorted = sum.msgsOrder.sorted { (sum.msgs[$0] ?? 0) > (sum.msgs[$1] ?? 0) }
        for m in sorted.prefix(8) {
            log("   \(sum.msgs[m] ?? 0) x \(String(m.prefix(80)))")
        }
        sum.elapsedMs = Int64(Date().timeIntervalSince(t0) * 1000)
        return sum
    }

    /// 校验登录：请求券中心，返回（总数、已领、可抢）
    static func verify(rawCookie: String) async -> (ok: Bool, message: String, total: Int, received: Int, todo: Int) {
        let cookie = buildCookie(rawCookie)
        if cookie.isEmpty { return (false, "未配置 Cookie", 0, 0, 0) }
        let page = await httpGet(urlCoupon, cookie: cookie, ajax: false)
        if page.status == 0 { return (false, "网络请求失败", 0, 0, 0) }
        if page.body.count < 1000 { return (false, "Cookie 已失效或被风控（页面 \(page.body.count) 字节）", 0, 0, 0) }
        let cards = parseCards(page.body)
        var received = 0, todo = 0
        for c in cards {
            if c.isReceive.lowercased() == "true" { received += 1 }
            else if !c.id.isEmpty && (c.btn.contains("抢") || c.btn.contains("领取")) { todo += 1 }
        }
        return (true, "券中心共 \(cards.count) 张，已领 \(received) 张，当前可抢 \(todo) 张", cards.count, received, todo)
    }
}
