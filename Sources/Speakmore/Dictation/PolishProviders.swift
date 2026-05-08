import Foundation

/// Curated registry of OpenAI-compatible providers and models for the Polish step.
/// Each `PolishProvider` owns a base URL, a header style, and a list of recommended
/// models. Users can also pick `.custom` and fill in any URL/model/key combination.
enum PolishProvider: String, CaseIterable, Identifiable {
    case openai
    case anthropic
    case deepinfra
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openai: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .deepinfra: return "DeepInfra"
        case .custom: return "Custom (OpenAI-compatible)"
        }
    }

    /// Default base URL for the provider. The full request URL is `{baseURL}/chat/completions`.
    var defaultBaseURL: String {
        switch self {
        case .openai: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .deepinfra: return "https://api.deepinfra.com/v1/openai"
        case .custom: return "http://localhost:8000/v1"
        }
    }

    /// Marketing URL where users can grab an API key.
    var apiKeyURL: String {
        switch self {
        case .openai: return "https://platform.openai.com/api-keys"
        case .anthropic: return "https://console.anthropic.com/settings/keys"
        case .deepinfra: return "https://deepinfra.com/dash/api_keys"
        case .custom: return ""
        }
    }
}

struct PolishModelOption: Identifiable, Hashable {
    /// Exact model ID sent to the API.
    let id: String
    /// Short human label for the picker row.
    let label: String
    /// One-line tier description (latency / size).
    let blurb: String
}

enum PolishCatalog {
    static func models(for provider: PolishProvider) -> [PolishModelOption] {
        switch provider {
        case .openai:
            return [
                .init(id: "gpt-5.4-mini",   label: "GPT-5.4 mini",   blurb: "Smart + fast — recommended default"),
                .init(id: "gpt-5.4-nano",   label: "GPT-5.4 nano",   blurb: "Cheapest GPT-5.4-class, lowest latency"),
                .init(id: "gpt-5-mini",     label: "GPT-5 mini",     blurb: "Near-frontier, low latency, high volume"),
                .init(id: "gpt-5-nano",     label: "GPT-5 nano",     blurb: "Fastest, most cost-efficient GPT-5"),
                .init(id: "gpt-5.4",        label: "GPT-5.4",        blurb: "Affordable frontier (slower than mini)"),
                .init(id: "gpt-5.5",        label: "GPT-5.5",        blurb: "Most capable; use for tricky polishing only"),
                .init(id: "gpt-4.1-mini",   label: "GPT-4.1 mini",   blurb: "Older but cheap, very low latency"),
                .init(id: "gpt-4o-mini",    label: "GPT-4o mini",    blurb: "Legacy fast model, reliable"),
            ]
        case .anthropic:
            return [
                .init(id: "claude-haiku-4-5",  label: "Claude Haiku 4.5",  blurb: "Fastest Claude — recommended for polish"),
                .init(id: "claude-sonnet-4-6", label: "Claude Sonnet 4.6", blurb: "Best speed/intelligence balance"),
                .init(id: "claude-opus-4-7",   label: "Claude Opus 4.7",   blurb: "Most capable; slower"),
            ]
        case .deepinfra:
            return [
                .init(id: "zai-org/GLM-4.7-Flash",                       label: "GLM-4.7 Flash",        blurb: "3B active MoE, very cheap + fast"),
                .init(id: "stepfun-ai/Step-3.5-Flash",                   label: "Step-3.5 Flash",       blurb: "11B active, 256K context"),
                .init(id: "google/gemma-4-26B-A4B-it",                   label: "Gemma 4 26B",          blurb: "4B active MoE, balanced"),
                .init(id: "Qwen/Qwen3.6-35B-A3B",                        label: "Qwen 3.6 35B",         blurb: "3B active MoE, capable"),
                .init(id: "deepseek-ai/DeepSeek-V4-Flash",               label: "DeepSeek V4 Flash",    blurb: "13B active, 1M context"),
                .init(id: "Qwen/Qwen3.5-122B-A10B",                      label: "Qwen 3.5 122B",        blurb: "10B active MoE, 262K context"),
                .init(id: "nvidia/NVIDIA-Nemotron-3-Super-120B-A12B",    label: "Nemotron-3 Super 120B", blurb: "12B active, strong reasoning"),
                .init(id: "Qwen/Qwen3.5-397B-A17B",                      label: "Qwen 3.5 397B",        blurb: "17B active MoE, frontier-tier"),
                .init(id: "deepseek-ai/DeepSeek-V3.2",                   label: "DeepSeek V3.2",        blurb: "671B params, 160K context"),
                .init(id: "meta-llama/Llama-3.3-70B-Instruct",           label: "Llama 3.3 70B",        blurb: "Classic open-weights, well-tested"),
            ]
        case .custom:
            return []
        }
    }

    static func defaultModel(for provider: PolishProvider) -> String {
        switch provider {
        case .openai:    return "gpt-5.4-mini"
        case .anthropic: return "claude-haiku-4-5"
        case .deepinfra: return "zai-org/GLM-4.7-Flash"
        case .custom:    return ""
        }
    }
}
