import Foundation

/// 轻量级本地运行轨迹记录（仅记录模块步骤名，绝不记录订阅链接、密码或聊天内容）。
/// 写入 Documents/MuseSpaces-trace.log，配合“文件” App 可在无 Xcode 时定位闪退前最后一步。
enum CrashTrace {
    private static let queue = DispatchQueue(label: "com.ling.musespaces.trace")
    private static let logURL: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("MuseSpaces-trace.log")
    }()

    static func log(_ message: String) {
        let ts = ISO8601DateFormatter().string(from: Date())
        let line = "[\(ts)] \(message)\n"
        queue.sync {
            guard let data = line.data(using: .utf8) else { return }
            if FileManager.default.fileExists(atPath: logURL.path),
               let handle = try? FileHandle(forWritingTo: logURL) {
                defer { try? handle.close() }
                if let attrs = try? FileManager.default.attributesOfItem(atPath: logURL.path),
                   let size = attrs[.size] as? NSNumber, size.intValue > 200_000 {
                    try? data.write(to: logURL, options: .atomic)
                    return
                }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                try? data.write(to: logURL, options: .atomic)
            }
        }
    }
}
