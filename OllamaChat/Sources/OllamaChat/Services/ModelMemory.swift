import Foundation

/// Un modèle chargé en mémoire par Ollama (`/api/ps`).
struct RunningModel: Identifiable, Equatable {
    var name: String
    /// Mémoire occupée : le modèle et son contexte.
    var size: Int64
    /// « gguf » pour le moteur habituel, qui réserve tout le contexte au chargement.
    var format: String?
    var contextLength: Int?
    /// Moment où Ollama le déchargera s’il ne sert plus.
    var expiresAt: Date?

    var id: String { name }

    /// « libéré dans 4 min », ou `nil` tant qu’Ollama ne le sait pas (chargement en cours).
    func expiryText(now: Date = Date()) -> String? {
        guard let expiresAt else { return nil }
        let seconds = expiresAt.timeIntervalSince(now)
        guard seconds > 0 else { return nil }
        if seconds > 24 * 3600 { return "gardé en mémoire" }
        if seconds < 60 { return "libéré dans moins d’une minute" }
        return "libéré dans \(Int((seconds / 60).rounded())) min"
    }
}

extension RunningModel: Decodable {
    private enum CodingKeys: String, CodingKey {
        case name, size, details
        case contextLength = "context_length"
        case expiresAt = "expires_at"
    }

    private struct Details: Decodable {
        let format: String?
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        format = try container.decodeIfPresent(Details.self, forKey: .details)?.format
        size = try container.decodeIfPresent(Int64.self, forKey: .size) ?? 0
        let length = try container.decodeIfPresent(Int.self, forKey: .contextLength) ?? 0
        contextLength = length > 0 ? length : nil
        expiresAt = try container.decodeIfPresent(String.self, forKey: .expiresAt).flatMap(Self.date(from:))
    }

    /// Ollama écrit jusqu’à neuf décimales de seconde, que `ISO8601DateFormatter` n’accepte pas : on les retire.
    static func date(from text: String) -> Date? {
        let withoutFraction = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: withoutFraction)
    }
}

/// Combien de temps Ollama garde un modèle en mémoire après une réponse.
enum KeepAliveSetting: String, CaseIterable, Identifiable {
    case ollama
    case oneMinute
    case fiveMinutes
    case thirtyMinutes
    case always

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ollama: return "Réglage d’Ollama (5 min par défaut)"
        case .oneMinute: return "1 minute"
        case .fiveMinutes: return "5 minutes"
        case .thirtyMinutes: return "30 minutes"
        case .always: return "Tant qu’Ollama est ouvert"
        }
    }

    /// Valeur du paramètre `keep_alive`, ou `nil` pour laisser Ollama décider.
    var parameter: String? {
        switch self {
        case .ollama: return nil
        case .oneMinute: return "1m"
        case .fiveMinutes: return "5m"
        case .thirtyMinutes: return "30m"
        case .always: return "-1m"
        }
    }

    static var current: KeepAliveSetting {
        KeepAliveSetting(rawValue: UserDefaults.standard.string(forKey: SettingsKey.keepAlive) ?? "") ?? .ollama
    }
}

/// Mémoire vive de ce Mac, comparée à ce que demandent les modèles.
enum MacMemory {
    static var installed: Int64 { Int64(ProcessInfo.processInfo.physicalMemory) }

    /// Au-delà des deux tiers de la mémoire, macOS et les autres apps en manquent. Sur Apple Silicon,
    /// le modèle ne tient alors plus entièrement sur le processeur graphique et devient très lent.
    static func isTooLarge(_ bytes: Int64, installed: Int64 = MacMemory.installed) -> Bool {
        Double(bytes) > Double(installed) * 2 / 3
    }

    /// Taille d’un modèle, en unités décimales comme `ollama ps` : « 5,2 Go ».
    static func text(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Mémoire installée, comptée comme dans « À propos de ce Mac » : « 16 Go ».
    static var installedText: String { text(installed: installed) }

    static func text(installed: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: installed, countStyle: .memory)
    }

    private static let amount = NSRegularExpression(constant: #"[0-9.]+ [KMGT]iB"#)

    /// Explique en français le refus d’Ollama quand un modèle ne tient pas en mémoire. Selon le moteur :
    /// « model requires 7.1 GiB but only 4.2 GiB are available » ou
    /// « model requires more system memory (7.1 GiB) than is available (4.2 GiB) ».
    static func refusal(in message: String) -> String? {
        guard message.contains("model requires") else { return nil }
        let amounts = message.matches(ofRegex: amount).compactMap { text -> Int64? in
            let parts = text.split(separator: " ")
            guard let value = Double(parts[0]), let power = "KMGT".firstIndex(of: parts[1].first!) else { return nil }
            return Int64(value * pow(1024, Double("KMGT".distance(from: "KMGT".startIndex, to: power) + 1)))
        }
        guard amounts.count >= 2 else { return nil }
        return "Ce modèle demande \(text(amounts[0])) de mémoire, et Ollama n’en a que \(text(amounts[1])) de disponibles. "
            + "Libérez les modèles chargés et fermez des applications, puis réessayez. "
            + "Si le message revient, ce modèle est trop gros pour ce Mac."
    }
}

/// Choix de la taille de contexte. Un grand contexte coûte cher en mémoire (environ 1,2 Go de plus
/// pour qwen3:8b entre 8 192 et 16 384 jetons) : on ne l’agrandit que si c’est nécessaire.
enum ContextPlanner {
    static let sizes = [4096, 8192, 16384, 32768, 65536, 131072]
    /// Jusqu’où l’app agrandit d’elle-même le contexte pour les documents et la recherche web.
    static let automaticLimit = 16384
    /// Place gardée pour la réponse, et pour la réflexion qui la précède.
    static let replyReserve = 2048
    static let thinkingReserve = 2048

    /// `needed` : jetons à faire tenir (échanges, documents, résultats de recherche, réponse), ou 0
    /// pour une simple conversation, à laquelle la taille des réglages s’applique telle quelle.
    static func length(setting: Int, needed: Int = 0, modelMaximum: Int? = nil) -> Int {
        var length = setting
        if needed > setting, setting < automaticLimit {
            length = sizes.first { $0 >= needed && $0 <= automaticLimit } ?? automaticLimit
        }
        if let modelMaximum, modelMaximum > 0 { length = min(length, modelMaximum) }
        return length
    }
}
