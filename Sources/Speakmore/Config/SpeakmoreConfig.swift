import Foundation

enum SpeakmoreConfig {
    private static let dictationApiKeyDefaultsKey = "dictationApiKey"
    private static let selectedLanguageDefaultsKey = "selectedLanguage"
    private static let audioFormatDefaultsKey = "audioStorageFormat"

    static var audioStorageFormat: AudioStorageFormat {
        get {
            let raw = UserDefaults.standard.string(forKey: audioFormatDefaultsKey) ?? ""
            return AudioStorageFormat(rawValue: raw) ?? .wav
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: audioFormatDefaultsKey)
        }
    }

    static var dictationApiKey: String {
        get {
            let stored = (UserDefaults.standard.string(forKey: dictationApiKeyDefaultsKey) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !stored.isEmpty { return stored }
            return envValue(named: "ELEVENLABS_API_KEY") ?? ""
        }
        set {
            UserDefaults.standard.set(newValue, forKey: dictationApiKeyDefaultsKey)
        }
    }

    static var selectedLanguage: String {
        get {
            let stored = (UserDefaults.standard.string(forKey: selectedLanguageDefaultsKey) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return stored.isEmpty ? "auto" : stored
        }
        set {
            UserDefaults.standard.set(newValue, forKey: selectedLanguageDefaultsKey)
        }
    }

    static func bootstrapFromEnvironmentIfNeeded() {
        if dictationApiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let value = envValue(named: "ELEVENLABS_API_KEY") {
            dictationApiKey = value
        }

        if SecretaryService.apiKey.isEmpty,
           let value = envValue(named: "ANTHROPIC_API_KEY") {
            SecretaryService.apiKey = value
        }

        if SecretaryService.openAIApiKey.isEmpty,
           let value = envValue(named: "OPENAI_API_KEY") {
            SecretaryService.openAIApiKey = value
        }
    }

    static func writeEnvValue(named key: String, value: String) {
        let envPath = DataDirectory.root + "/.env"
        var lines: [String] = []
        var found = false

        if let contents = try? String(contentsOfFile: envPath, encoding: .utf8) {
            for line in contents.components(separatedBy: .newlines) {
                if line.trimmingCharacters(in: .whitespaces).hasPrefix("\(key)=") {
                    lines.append("\(key)=\(value)")
                    found = true
                } else {
                    lines.append(line)
                }
            }
        }

        if !found {
            lines.append("\(key)=\(value)")
        }

        try? lines.joined(separator: "\n").write(toFile: envPath, atomically: true, encoding: .utf8)
    }

    static func envValue(named key: String) -> String? {
        for path in envSearchPaths {
            guard let contents = try? String(contentsOfFile: path, encoding: .utf8) else { continue }
            for line in contents.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("\(key)=") else { continue }
                let value = String(trimmed.dropFirst(key.count + 1))
                    .trimmingCharacters(in: .init(charactersIn: "\"'"))
                if !value.isEmpty {
                    return value
                }
            }
        }

        let processValue = (ProcessInfo.processInfo.environment[key] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return processValue.isEmpty ? nil : processValue
    }

    private static var envSearchPaths: [String] {
        [
            DataDirectory.root + "/.env",
            FileManager.default.currentDirectoryPath + "/.env",
            NSHomeDirectory() + "/.env",
        ]
    }
}
