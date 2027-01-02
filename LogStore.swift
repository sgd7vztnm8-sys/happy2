//  LogStore.swift — 日志与结果文件（对应 Android 版 CouponEngine 内的文件日志）
import Foundation
import Combine

final class LogStore: ObservableObject {
    static let shared = LogStore()

    @Published var lines: [String] = []

    var logDir: URL {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs
    }
    var logFileURL: URL { logDir.appendingPathComponent("ljsc_backend_log.txt") }
    var resultFileURL: URL { logDir.appendingPathComponent("ljsc_backend_result.json") }
    var htmlFileURL: URL { logDir.appendingPathComponent("last_coupon.html") }

    init() {
        if let s = try? String(contentsOf: logFileURL, encoding: .utf8) {
            lines = s.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        }
    }

    func append(_ line: String) {
        DispatchQueue.main.async { self.lines.append(line) }
        if let data = (line + "\n").data(using: .utf8) {
            if let fh = FileHandle(forWritingAtPath: logFileURL.path) {
                fh.seekToEndOfFile()
                fh.write(data)
                try? fh.close()
            } else {
                try? data.write(to: logFileURL)
            }
        }
    }

    func saveHtml(_ html: String) {
        try? html.data(using: .utf8)?.write(to: htmlFileURL)
    }

    func saveResult(time: String, total: Int, ok: Int, done: Int) {
        let obj: [String: Any] = ["time": time, "total": total, "ok": ok, "done": done]
        if let d = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted]) {
            try? d.write(to: resultFileURL)
        }
    }

    func clear() {
        lines.removeAll()
        try? FileManager.default.removeItem(at: logFileURL)
    }

    func readText() -> String {
        (try? String(contentsOf: logFileURL, encoding: .utf8)) ?? ""
    }
}
