import Foundation

enum AppLog {
    private static let queue = DispatchQueue(label: "Speakmore.AppLog", qos: .utility)
    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: "developerModeEnabled")
    }

    static var logDirectoryURL: URL {
        let url = URL(fileURLWithPath: DataDirectory.root)
            .appendingPathComponent("logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var logFileURL: URL {
        logDirectoryURL.appendingPathComponent("speakmore.log")
    }

    static func append(_ text: String) {
        guard isEnabled else { return }
        queue.async {
            let line = text.hasSuffix("\n") ? text : text + "\n"
            let data = Data(line.utf8)
            let url = logFileURL

            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: data)
                return
            }

            do {
                let handle = try FileHandle(forWritingTo: url)
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
                try handle.close()
            } catch {
                Swift.print("[AppLog] Failed to append log: \(error.localizedDescription)")
            }
        }
    }

    static func readTail(maxBytes: Int = 64_000) -> String {
        let url = logFileURL
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let fileSize = attributes[.size] as? NSNumber else {
            return ""
        }

        let size = fileSize.intValue
        let readSize = min(size, maxBytes)

        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return ""
        }

        do {
            if size > readSize {
                try handle.seek(toOffset: UInt64(size - readSize))
            }
            let data = try handle.readToEnd() ?? Data()
            try handle.close()
            return String(decoding: data, as: UTF8.self)
        } catch {
            return "Failed to read log: \(error.localizedDescription)"
        }
    }

    static func clear() {
        queue.async {
            let url = logFileURL
            try? "".write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

func print(_ items: Any..., separator: String = " ", terminator: String = "\n") {
    let text = items.map { String(describing: $0) }.joined(separator: separator)
    Swift.print(text, terminator: terminator)
    AppLog.append(text + (terminator == "\n" ? "" : terminator))
}
