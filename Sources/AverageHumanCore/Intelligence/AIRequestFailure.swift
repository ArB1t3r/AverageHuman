import Foundation

/// Show bounded machine-readable diagnostics, never server messages that could echo mail or keys.
public enum AIRequestFailure {
    public static func error(provider: String, status: Int, data: Data) -> WritingError {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let error = json?["error"] as? [String: Any] ?? [:]
        func identifier(_ name: String) -> String? {
            guard let value = error[name] as? String, !value.isEmpty, value.count <= 80,
                  value.range(of: #"^[a-zA-Z0-9_.\[\]-]+$"#, options: .regularExpression) != nil,
                  !value.hasPrefix("sk-") else { return nil }
            return value
        }
        let code = identifier("code") ?? identifier("type")
        let param = identifier("param")
        let details = [code, param.map { "parameter: " + $0 }].compactMap { $0 }.joined(separator: "; ")
        let advice: String
        switch status {
        case 401: advice = "The API key was rejected. Check the saved key and provider."
        case 403: advice = "This account is not allowed to use the selected model or service."
        case 404: advice = "The selected model or endpoint is unavailable. Refresh the account model list and check the model ID."
        case 429: advice = code == "insufficient_quota" ? "The API account has insufficient quota. Check API billing." : "The provider rate limit was reached. Retry later."
        case 400:
            if code == "unsupported_parameter" || code == "unsupported_value" {
                advice = "The selected model rejected a request parameter. Check model compatibility."
            } else { advice = "The provider rejected the request format or model configuration; this does not by itself mean the key is invalid." }
        default: advice = status >= 500 ? "The provider is temporarily unavailable. Retry later." : "The provider rejected the request. Check the account and model configuration."
        }
        return .message("\(provider) HTTP \(status)" + (details.isEmpty ? ". " : " (\(details)). ") + advice)
    }
}
