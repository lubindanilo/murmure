import Foundation

enum CloudProvider: String, CaseIterable, Codable, Identifiable {
    case openAI, groq, elevenLabs, deepgram, xAI, assemblyAI, cartesia, mistral, custom

    var id: String { rawValue }

    var name: String {
        switch self {
        case .openAI: return "OpenAI"
        case .groq: return "Groq"
        case .elevenLabs: return "ElevenLabs"
        case .deepgram: return "Deepgram"
        case .xAI: return "xAI"
        case .assemblyAI: return "AssemblyAI"
        case .cartesia: return "Cartesia"
        case .mistral: return "Mistral AI"
        case .custom: return tr("Serveur compatible OpenAI", "OpenAI-compatible server")
        }
    }

    var keyURL: URL? {
        switch self {
        case .openAI: return URL(string: "https://platform.openai.com/api-keys")
        case .groq: return URL(string: "https://console.groq.com/keys")
        case .elevenLabs: return URL(string: "https://elevenlabs.io/app/settings/api-keys")
        case .deepgram: return URL(string: "https://console.deepgram.com")
        case .xAI: return URL(string: "https://console.x.ai")
        case .assemblyAI: return URL(string: "https://www.assemblyai.com/dashboard")
        case .cartesia: return URL(string: "https://play.cartesia.ai/keys")
        case .mistral: return URL(string: "https://console.mistral.ai/api-keys")
        case .custom: return nil
        }
    }
}

enum ModelKind: Hashable {
    case whisper(variant: String)
    case parakeet(version: String)
    case parakeetUnified
    case nemotronLite
    case appleSpeech
    case cloud(provider: CloudProvider, model: String)
}

struct SpeechModel: Identifiable, Hashable {
    let id: String
    let name: String
    let kind: ModelKind
    /// Taille approximative du téléchargement, en Mo (0 = rien à télécharger).
    let sizeMB: Int
    let languages: String
    /// Notes publiées par Spokenly (1 à 5), pour comparer.
    let accuracy: Double
    let speed: Double
    let note: String?
    /// Système minimum requis, si plus récent que macOS 14.
    let minMacOS: Int?

    init(_ id: String, _ name: String, _ kind: ModelKind, size: Int = 0, languages: String,
         accuracy: Double, speed: Double, note: String? = nil, minMacOS: Int? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.sizeMB = size
        self.languages = languages; self.accuracy = accuracy; self.speed = speed
        self.note = note; self.minMacOS = minMacOS
    }

    var isLocal: Bool {
        if case .cloud = kind { return false }
        return true
    }

    var needsDownload: Bool {
        switch kind {
        case .cloud, .appleSpeech: return false
        default: return true
        }
    }

    var provider: CloudProvider? {
        if case .cloud(let p, _) = kind { return p }
        return nil
    }

    var isEnglishOnly: Bool { languages == tr("Anglais", "English") }

    var sizeLabel: String {
        guard sizeMB > 0 else { return "" }
        return sizeMB >= 1000 ? String(format: tr("%.1f Go", "%.1f GB"), Double(sizeMB) / 1000) : tr("\(sizeMB) Mo", "\(sizeMB) MB")
    }

    var isSupportedOnThisMac: Bool {
        guard let min = minMacOS else { return true }
        return ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= min
    }
}

enum ModelCatalog {
    static let local: [SpeechModel] = [
        SpeechModel("parakeet-ultra", "Parakeet Ultra", .parakeet(version: "ultra"), size: 632,
                    languages: tr("25 langues", "25 languages"), accuracy: 4.5, speed: 4.5),
        SpeechModel("parakeet-v3", "Parakeet TDT 0.6B V3", .parakeet(version: "v3"), size: 496,
                    languages: tr("25 langues", "25 languages"), accuracy: 4.0, speed: 4.5, note: tr("Recommandé pour le français", "Recommended for French")),
        SpeechModel("parakeet-redux", "Parakeet Redux", .parakeet(version: "redux"), size: 220,
                    languages: tr("25 langues", "25 languages"), accuracy: 4.0, speed: 4.5),
        SpeechModel("parakeet-v2", "Parakeet TDT 0.6B V2", .parakeet(version: "v2"), size: 496,
                    languages: tr("Anglais", "English"), accuracy: 4.5, speed: 4.5),
        SpeechModel("parakeet-unified", "Parakeet Unified 0.6B", .parakeetUnified, size: 1200,
                    languages: tr("Anglais", "English"), accuracy: 4.5, speed: 4.5),
        SpeechModel("bark-3", "Bark 3.0", .parakeet(version: "bark3"), size: 436,
                    languages: tr("Anglais", "English"), accuracy: 4.5, speed: 4.5, minMacOS: 15),
        SpeechModel("phonon-2", "Phonon-2", .parakeet(version: "phonon2"), size: 358,
                    languages: tr("Anglais", "English"), accuracy: 4.0, speed: 4.5, minMacOS: 15),
        SpeechModel("nemotron-lite", "Nemotron Transcribe Lite", .nemotronLite, size: 1300,
                    languages: tr("Multilingue", "Multilingual"), accuracy: 4.0, speed: 4.5, minMacOS: 15),
        SpeechModel("whisper-large-v3", "Whisper Large v3", .whisper(variant: "openai_whisper-large-v3"), size: 2900,
                    languages: tr("99 langues", "99 languages"), accuracy: 3.5, speed: 2.5),
        SpeechModel("whisper-large-v3-turbo", "Whisper Large v3 Turbo",
                    .whisper(variant: "openai_whisper-large-v3-v20240930"), size: 1500,
                    languages: tr("99 langues", "99 languages"), accuracy: 3.0, speed: 3.0),
        SpeechModel("whisper-large-v3-turbo-q", tr("Whisper Large v3 Turbo (quantifié)", "Whisper Large v3 Turbo (quantized)"),
                    .whisper(variant: "openai_whisper-large-v3-v20240930_547MB"), size: 547,
                    languages: tr("99 langues", "99 languages"), accuracy: 2.5, speed: 3.5),
        SpeechModel("whisper-large-v2", "Whisper Large v2", .whisper(variant: "openai_whisper-large-v2"), size: 2900,
                    languages: tr("99 langues", "99 languages"), accuracy: 3.0, speed: 3.5),
        SpeechModel("distil-whisper-large-v3", "Distil-Whisper Large v3",
                    .whisper(variant: "distil-whisper_distil-large-v3"), size: 1500,
                    languages: tr("Anglais", "English"), accuracy: 3.5, speed: 3.0),
        SpeechModel("whisper-small", "Whisper Small", .whisper(variant: "openai_whisper-small"), size: 465,
                    languages: tr("99 langues", "99 languages"), accuracy: 3.0, speed: 4.0),
        SpeechModel("whisper-base", "Whisper Base", .whisper(variant: "openai_whisper-base"), size: 141,
                    languages: tr("99 langues", "99 languages"), accuracy: 2.0, speed: 4.5),
        SpeechModel("whisper-tiny", "Whisper Tiny", .whisper(variant: "openai_whisper-tiny"), size: 75,
                    languages: tr("99 langues", "99 languages"), accuracy: 1.0, speed: 5.0),
        SpeechModel("whisper-tiny-en", tr("Whisper Tiny (anglais)", "Whisper Tiny (English)"), .whisper(variant: "openai_whisper-tiny.en"), size: 75,
                    languages: tr("Anglais", "English"), accuracy: 1.0, speed: 5.0),
        SpeechModel("apple-speech", "Apple Speech Recognition", .appleSpeech,
                    languages: tr("Langues du système", "System languages"), accuracy: 3.0, speed: 4.5,
                    note: tr("Moteur intégré à macOS, rien à télécharger", "Built into macOS, nothing to download")),
    ]

    static let cloud: [SpeechModel] = [
        SpeechModel("elevenlabs-scribe", "ElevenLabs Scribe", .cloud(provider: .elevenLabs, model: "scribe_v2"),
                    languages: tr("99 langues", "99 languages"), accuracy: 5.0, speed: 4.0),
        SpeechModel("xai-grok-stt", "Grok STT", .cloud(provider: .xAI, model: "grok-voice-transcribe-2.0"),
                    languages: tr("38 langues", "38 languages"), accuracy: 5.0, speed: 5.0),
        SpeechModel("assemblyai-stt", "AssemblyAI STT-3.7", .cloud(provider: .assemblyAI, model: "assemblyai-stt-3-7"),
                    languages: tr("Multilingue", "Multilingual"), accuracy: 5.0, speed: 1.5),
        SpeechModel("openai-gpt-transcribe", "GPT Transcribe", .cloud(provider: .openAI, model: "gpt-transcribe"),
                    languages: tr("Multilingue", "Multilingual"), accuracy: 4.5, speed: 3.5),
        SpeechModel("openai-gpt-4o-mini", "GPT-4o mini Transcribe",
                    .cloud(provider: .openAI, model: "gpt-4o-mini-transcribe"),
                    languages: tr("Multilingue", "Multilingual"), accuracy: 4.0, speed: 4.0, note: tr("Arrêt annoncé par OpenAI le 26 février 2027", "OpenAI plans to retire it on February 26, 2027")),
        SpeechModel("deepgram-nova-3", "Nova-3", .cloud(provider: .deepgram, model: "nova-3"),
                    languages: tr("Multilingue", "Multilingual"), accuracy: 3.5, speed: 5.0),
        SpeechModel("groq-whisper-large-v3", "Whisper Large v3 (Groq)",
                    .cloud(provider: .groq, model: "whisper-large-v3"),
                    languages: tr("99 langues", "99 languages"), accuracy: 3.5, speed: 4.5),
        SpeechModel("groq-whisper-turbo", "Whisper v3 Turbo (Groq)",
                    .cloud(provider: .groq, model: "whisper-large-v3-turbo"),
                    languages: tr("99 langues", "99 languages"), accuracy: 3.0, speed: 4.5),
        SpeechModel("mistral-voxtral", "Voxtral Mini Transcribe",
                    .cloud(provider: .mistral, model: "voxtral-mini-latest"),
                    languages: tr("Multilingue", "Multilingual"), accuracy: 4.5, speed: 4.0),
        SpeechModel("cartesia-ink", "Cartesia Ink Whisper", .cloud(provider: .cartesia, model: "ink-whisper"),
                    languages: tr("Multilingue", "Multilingual"), accuracy: 3.0, speed: 5.0),
        SpeechModel("custom-openai", tr("Serveur compatible OpenAI", "OpenAI-compatible server"), .cloud(provider: .custom, model: ""),
                    languages: tr("Selon le serveur", "Depends on the server"), accuracy: 0, speed: 0,
                    note: tr("Par exemple un serveur Whisper local, ou un fournisseur non listé", "For example, a local Whisper server or a provider not listed here")),
    ]

    static var all: [SpeechModel] { local + cloud }

    static func model(_ id: String) -> SpeechModel? { all.first { $0.id == id } }
}

/// LLM locaux pour le post-traitement (fichiers GGUF, exécutés par llama.cpp).
struct LocalLLM: Identifiable, Hashable {
    let id: String
    let name: String
    let repo: String
    let file: String
    let sizeBytes: Int64
    let note: String
    /// Adresse de téléchargement directe (modèle maison publié sur GitHub), sinon Hugging Face.
    var directURL: URL? = nil

    var url: URL { directURL ?? URL(string: "https://huggingface.co/\(repo)/resolve/main/\(file)")! }
    var sizeLabel: String { String(format: tr("%.1f Go", "%.1f GB"), Double(sizeBytes) / 1_000_000_000) }

    static let all: [LocalLLM] = [
        LocalLLM(id: "gemma-3-1b", name: "Gemma 3 1B", repo: "unsloth/gemma-3-1b-it-GGUF",
                 file: "gemma-3-1b-it-Q4_K_M.gguf", sizeBytes: 806_058_272,
                 note: tr("Le plus rapide. Correct pour la ponctuation et les hésitations.", "The fastest. Fine for punctuation and filler words.")),
        LocalLLM(id: "qwen2.5-1.5b", name: "Qwen 2.5 1.5B", repo: "Qwen/Qwen2.5-1.5B-Instruct-GGUF",
                 file: "qwen2.5-1.5b-instruct-q4_k_m.gguf", sizeBytes: 1_117_320_736,
                 note: tr("Bon compromis vitesse et qualité. Recommandé.", "Good balance of speed and quality. Recommended.")),
        LocalLLM(id: "qwen2.5-3b", name: "Qwen 2.5 3B", repo: "Qwen/Qwen2.5-3B-Instruct-GGUF",
                 file: "qwen2.5-3b-instruct-q4_k_m.gguf", sizeBytes: 2_104_932_768,
                 note: tr("Meilleures reformulations, un peu plus lent.", "Better rewording, a little slower.")),
        LocalLLM(id: "gemma-3-4b", name: "Gemma 3 4B", repo: "unsloth/gemma-3-4b-it-GGUF",
                 file: "gemma-3-4b-it-Q4_K_M.gguf", sizeBytes: 2_489_894_016,
                 note: tr("Très bon en français. Pour les modes e-mail et traduction.", "Very good in French. For the email and translation modes.")),
        LocalLLM(id: "qwen3-4b", name: "Qwen3 4B Instruct", repo: "unsloth/Qwen3-4B-Instruct-2507-GGUF",
                 file: "Qwen3-4B-Instruct-2507-Q4_K_M.gguf", sizeBytes: 2_497_281_120,
                 note: tr("Le plus capable de la liste. Demande 16 Go de mémoire pour rester fluide.", "The most capable in the list. Needs 16 GB of memory to stay smooth.")),
    ]

    static func model(_ id: String) -> LocalLLM? { all.first { $0.id == id } }

    /// Ramage Cleanup 3 : Qwen 2.5 0.5B affiné pour nettoyer la dictée simple (training/cleanup-1, cleanup-2 puis cleanup-3).
    /// Il n'apparaît pas dans la liste des LLM des modes : il ne sait faire que ça.
    static let cleanup = LocalLLM(
        id: "murmure-cleanup-3", name: "Ramage Cleanup 3", repo: "", file: "murmure-cleanup-3.gguf",
        sizeBytes: CleanupModelFile.sizeBytes, note: tr("Nettoyage de la dictée.", "Dictation cleanup."),
        directURL: URL(string: "https://github.com/lubindanilo/murmure-releases/releases/download/models-cleanup-3/murmure-cleanup-3.gguf"))

    /// Tous les fichiers GGUF que Murmure peut télécharger.
    static var downloadable: [LocalLLM] { all + [cleanup] }
}

/// Taille du fichier publié (affichée pendant l'installation).
enum CleanupModelFile {
    static let sizeBytes: Int64 = 505_736_384
}
