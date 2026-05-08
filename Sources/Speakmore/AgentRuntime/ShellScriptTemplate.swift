import Foundation

enum ShellScriptTemplate {
    enum TemplateError: LocalizedError {
        case missingTemplate(name: String, fileExtension: String)

        var errorDescription: String? {
            switch self {
            case .missingTemplate(let name, let fileExtension):
                return "Missing script template: \(name).\(fileExtension)"
            }
        }
    }

    static func render(
        named name: String,
        fileExtension: String,
        subdirectory: String? = nil,
        replacements: [String: String]
    ) throws -> String {
        let template = try loadTemplate(
            named: name,
            fileExtension: fileExtension,
            subdirectory: subdirectory
        )
        return replacements.reduce(template) { partialResult, replacement in
            partialResult.replacingOccurrences(
                of: "{{\(replacement.key)}}",
                with: replacement.value
            )
        }
    }

    @discardableResult
    static func writeExecutableScript(
        named name: String,
        fileExtension: String,
        subdirectory: String? = nil,
        replacements: [String: String],
        to outputURL: URL
    ) throws -> String {
        let script = try render(
            named: name,
            fileExtension: fileExtension,
            subdirectory: subdirectory,
            replacements: replacements
        )
        try script.write(to: outputURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: outputURL.path
        )
        return script
    }

    private static func loadTemplate(
        named name: String,
        fileExtension: String,
        subdirectory: String?
    ) throws -> String {
        let scriptsSubdirectory = subdirectory.map { "Scripts/\($0)" } ?? "Scripts"
        let candidateURLs = [
            Bundle.module.url(
                forResource: name,
                withExtension: fileExtension,
                subdirectory: scriptsSubdirectory
            ),
            Bundle.module.url(
                forResource: name,
                withExtension: fileExtension
            )
        ]

        guard let templateURL = candidateURLs.compactMap({ $0 }).first else {
            throw TemplateError.missingTemplate(name: name, fileExtension: fileExtension)
        }

        return try String(contentsOf: templateURL, encoding: .utf8)
    }
}
