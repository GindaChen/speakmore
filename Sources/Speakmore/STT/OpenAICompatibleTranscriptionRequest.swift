import Foundation

/// Shared multipart request builder for the app's non-streaming STT uploads.
///
/// This currently supports two concrete endpoint flavors:
/// - OpenAI-style `/v1/audio/transcriptions`
/// - DeepInfra inference `/v1/inference/{model}`
enum OpenAICompatibleTranscriptionRequest {
    enum Flavor: Equatable {
        case openAITranscriptions
        case deepInfraInference

        var fileFieldName: String {
            switch self {
            case .openAITranscriptions:
                return "file"
            case .deepInfraInference:
                return "audio"
            }
        }
    }

    enum RequestError: LocalizedError {
        case invalidURL

        var errorDescription: String? {
            switch self {
            case .invalidURL:
                return "Invalid STT endpoint URL."
            }
        }
    }

    struct BuiltRequest {
        let request: URLRequest
        let flavor: Flavor
        let body: Data
        let boundary: String
    }

    static func build(
        endpoint: String,
        model: String,
        apiKey: String,
        language: String?,
        fileData: Data,
        filename: String,
        mimeType: String
    ) throws -> BuiltRequest {
        guard let url = URL(string: endpoint) else {
            throw RequestError.invalidURL
        }

        let flavor = flavor(for: url)
        let boundary = UUID().uuidString
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let body = multipartBody(
            flavor: flavor,
            boundary: boundary,
            model: model,
            language: language,
            fileData: fileData,
            filename: filename,
            mimeType: mimeType
        )

        request.httpBody = body
        return BuiltRequest(request: request, flavor: flavor, body: body, boundary: boundary)
    }

    static func parseTranscribedText(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json["text"] as? String
    }

    static func extractErrorMessage(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        if let error = json["error"] as? [String: Any],
           let message = error["message"] as? String,
           !message.isEmpty {
            return message
        }

        if let detail = json["detail"] as? String, !detail.isEmpty {
            return detail
        }

        if let message = json["message"] as? String, !message.isEmpty {
            return message
        }

        return nil
    }

    static func flavor(for endpointURL: URL) -> Flavor {
        let host = endpointURL.host()?.lowercased() ?? ""
        let path = endpointURL.path.lowercased()

        if host.contains("deepinfra.com"), path.contains("/v1/inference/") {
            return .deepInfraInference
        }

        return .openAITranscriptions
    }

    private static func multipartBody(
        flavor: Flavor,
        boundary: String,
        model: String,
        language: String?,
        fileData: Data,
        filename: String,
        mimeType: String
    ) -> Data {
        var body = Data()

        switch flavor {
        case .openAITranscriptions:
            body.append(formField(named: "model", value: model, boundary: boundary))
            if let language, language != "auto" {
                body.append(formField(named: "language", value: language, boundary: boundary))
            }
        case .deepInfraInference:
            break
        }

        body.append(fileField(
            named: flavor.fileFieldName,
            filename: filename,
            mimeType: mimeType,
            data: fileData,
            boundary: boundary
        ))
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        return body
    }

    private static func formField(named name: String, value: String, boundary: String) -> Data {
        "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n"
            .data(using: .utf8) ?? Data()
    }

    private static func fileField(
        named name: String,
        filename: String,
        mimeType: String,
        data: Data,
        boundary: String
    ) -> Data {
        var field = Data()
        field.append("--\(boundary)\r\n".data(using: .utf8)!)
        field.append("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        field.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        field.append(data)
        return field
    }
}
