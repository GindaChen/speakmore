import Foundation

enum DetachedProcessLauncher {
    private static let inFlightLock = NSLock()
    private static var inFlightProcesses: [String: Process] = [:]

    static func debugInvocation(
        executablePath: String,
        arguments: [String],
        workingDirectory: String,
        logURL: URL?,
        claudeLogURL: URL? = nil
    ) -> String {
        let renderedArgs = arguments.enumerated().map { index, argument in
            "[\(index)] \(shellEscape(argument))"
        }.joined(separator: "\n")
        let scriptPath = logURL.map { scriptURL(for: $0).path } ?? "<derived at runtime>"

        var lines = [
            "launcher: /bin/bash <script-file>",
            "workingDirectory: \(workingDirectory)",
            "executable: \(executablePath)",
            "manualRun: bash \(shellEscape(scriptPath))"
        ]

        if let logURL {
            lines.append("logFile: \(logURL.path)")
            lines.append("scriptFile: \(scriptURL(for: logURL).path)")
            lines.append("claudeLogFile: \((claudeLogURL ?? defaultClaudeLogURL(for: logURL)).path)")
        }

        lines.append("arguments:")
        lines.append(renderedArgs)
        lines.append("scriptTemplate: executable + argv array")
        return lines.joined(separator: "\n")
    }

    static func launch(
        executablePath: String,
        arguments: [String],
        workingDirectory: String,
        logURL: URL,
        claudeLogURL: URL? = nil,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        let scriptURL = scriptURL(for: logURL)
        let effectiveClaudeLogURL = claudeLogURL ?? defaultClaudeLogURL(for: logURL)

        do {
            _ = try ShellScriptTemplate.writeExecutableScript(
                named: "detached-launcher",
                fileExtension: "sh.template",
                replacements: [
                    "EXECUTABLE": shellEscape(executablePath),
                    "ARGS": renderShellArray(arguments),
                    "WORKDIR": shellEscape(workingDirectory),
                    "LOG": shellEscape(logURL.path),
                    "CLAUDE_LOG": shellEscape(effectiveClaudeLogURL.path),
                    "TIMESTAMP": ISO8601DateFormatter().string(from: Date()),
                ],
                to: scriptURL
            )
        } catch {
            completion(.failure(error))
            return
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [scriptURL.path]

        let processKey = scriptURL.path
        process.terminationHandler = { terminatedProcess in
            unregisterProcess(forKey: processKey)

            let text = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
            if terminatedProcess.terminationStatus == 0 {
                completion(.success(text))
            } else {
                completion(.failure(LaunchError.processFailed(text.isEmpty ? "Detached process failed." : text)))
            }
        }

        do {
            try process.run()
            registerProcess(process, forKey: processKey)
        } catch {
            completion(.failure(error))
        }
    }

    static func buildScript(
        executablePath: String,
        arguments: [String],
        workingDirectory: String,
        logURL: URL,
        claudeLogURL: URL? = nil
    ) -> String {
        let effectiveClaudeLogURL = claudeLogURL ?? defaultClaudeLogURL(for: logURL)
        do {
            return try ShellScriptTemplate.render(
                named: "detached-launcher",
                fileExtension: "sh.template",
                replacements: [
                    "EXECUTABLE": shellEscape(executablePath),
                    "ARGS": renderShellArray(arguments),
                    "WORKDIR": shellEscape(workingDirectory),
                    "LOG": shellEscape(logURL.path),
                    "CLAUDE_LOG": shellEscape(effectiveClaudeLogURL.path),
                    "TIMESTAMP": ISO8601DateFormatter().string(from: Date()),
                ]
            )
        } catch {
            assertionFailure("Unable to render detached launcher template: \(error.localizedDescription)")
            return ""
        }
    }

    static func wrappedCommand(executablePath: String, arguments: [String]) -> String {
        ([executablePath] + arguments).map(shellEscape).joined(separator: " ")
    }

    static func renderShellArray(_ values: [String]) -> String {
        values.map { "  \(shellEscape($0))" }.joined(separator: "\n")
    }

    static func scriptURL(for logURL: URL) -> URL {
        logURL.deletingPathExtension().appendingPathExtension("sh")
    }

    static func defaultClaudeLogURL(for logURL: URL) -> URL {
        logURL.deletingPathExtension().appendingPathExtension("claude.jsonl")
    }

    static func shellEscape(_ value: String) -> String {
        if value.isEmpty {
            return "''"
        }
        let escaped = value.replacingOccurrences(of: "'", with: "'\"'\"'")
        return "'\(escaped)'"
    }

    private static func registerProcess(_ process: Process, forKey key: String) {
        inFlightLock.lock()
        inFlightProcesses[key] = process
        inFlightLock.unlock()
    }

    private static func unregisterProcess(forKey key: String) {
        inFlightLock.lock()
        inFlightProcesses.removeValue(forKey: key)
        inFlightLock.unlock()
    }

    enum LaunchError: LocalizedError {
        case processFailed(String)

        var errorDescription: String? {
            switch self {
            case .processFailed(let message):
                return message
            }
        }
    }
}
