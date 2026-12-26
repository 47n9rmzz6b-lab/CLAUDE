import Foundation

enum OllamaError: LocalizedError {
    case invalidAddress(String)
    case http(status: Int, message: String?)
    case server(String)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .invalidAddress(let address):
            return "L’adresse du serveur « \(address) » n’est pas valide."
        case .http(let status, let message):
            if let message, !message.isEmpty { return MacMemory.refusal(in: message) ?? message }
            return "Ollama a répondu avec le code HTTP \(status)."
        case .server(let message):
            return MacMemory.refusal(in: message) ?? message
        case .emptyResponse:
            return "Ollama a renvoyé une réponse vide."
        }
    }
}

struct OllamaModel: Identifiable, Decodable, Hashable {
    struct Details: Decodable, Hashable {
        let family: String?
        let parameterSize: String?
        let quantizationLevel: String?

        enum CodingKeys: String, CodingKey {
            case family
            case parameterSize = "parameter_size"
            case quantizationLevel = "quantization_level"
        }
    }

    let name: String
    let size: Int64?
    let digest: String?
    let details: Details?
    /// Serveur qui exécute le modèle, pour ceux qu’Ollama propose « dans le cloud ».
    var remoteHost: String?

    enum CodingKeys: String, CodingKey {
        case name, size, digest, details
        case remoteHost = "remote_host"
    }

    var id: String { name }

    /// Le modèle ne s’exécute pas sur cette machine : les messages partent sur les serveurs d’Ollama.
    var runsInCloud: Bool { remoteHost?.isEmpty == false || name.hasSuffix("cloud") }

    var summary: String {
        var parts: [String] = []
        if let parameters = details?.parameterSize, !parameters.isEmpty { parts.append(parameters) }
        if let quantization = details?.quantizationLevel, !quantization.isEmpty { parts.append(quantization) }
        if let size { parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)) }
        return parts.joined(separator: " · ")
    }
}

/// Ce qu’un modèle sait faire, d’après `/api/show` (ou, pour les anciennes versions d’Ollama,
/// d’après son nom).
struct ModelInfo: Equatable {
    var capabilities: Set<String>
    /// Taille de contexte maximale prévue par le modèle.
    var maxContextLength: Int?
    var family: String?
    var name: String
    /// Mémoire prise par chaque jeton de contexte, d’après l’architecture du modèle.
    var contextBytesPerToken: Int?
    /// Fenêtre glissante (gemma3, gpt-oss…) : une partie des couches ne garde que ces derniers jetons.
    var slidingWindow: Int?

    var supportsThinking: Bool { capabilities.contains("thinking") }
    var supportsTools: Bool { capabilities.contains("tools") }
    var supportsVision: Bool { capabilities.contains("vision") }
    var isEmbeddingModel: Bool { capabilities.contains("embedding") && !capabilities.contains("completion") }
    /// gpt-oss ne désactive pas sa réflexion mais accepte trois niveaux.
    var usesThinkingLevels: Bool {
        name.lowercased().hasPrefix("gpt-oss") || (family?.lowercased().contains("gptoss") ?? false)
    }

    /// Mémoire prise par le contexte (estimation), ou `nil` si l’architecture n’est pas connue.
    func contextMemory(for contextLength: Int?) -> Int64? {
        guard let contextBytesPerToken, let contextLength else { return nil }
        var tokens = contextLength
        if let slidingWindow, slidingWindow > 0, slidingWindow < contextLength {
            // Environ une couche sur deux garde tout le contexte.
            tokens = (contextLength + slidingWindow) / 2
        }
        return Int64(contextBytesPerToken) * Int64(tokens)
    }

    /// Mémoire nécessaire (estimation) : les poids du modèle, plus son contexte. Faute de détails,
    /// on compte un cinquième de plus que les poids.
    func memoryNeeded(weights: Int64, contextLength: Int?) -> Int64 {
        weights + (contextMemory(for: contextLength) ?? weights / 5)
    }

    /// Mémoire réellement occupée par ce modèle chargé. Ollama lit cette taille dans les messages de
    /// son moteur et n’y trouve pas toujours les poids du modèle (constaté sur Mac avec Ollama 0.40) :
    /// une fois le contexte retiré, il ne reste alors presque rien, et on les rajoute.
    func occupiedMemory(reported: Int64, weights: Int64, contextLength: Int?) -> Int64 {
        let withoutContext = reported - (contextMemory(for: contextLength) ?? 0)
        return withoutContext < weights / 3 ? reported + weights : reported
    }

    /// Lit dans `/api/show` ce qu’il faut pour estimer la mémoire et la taille de contexte.
    mutating func readArchitecture(_ details: [String: JSONValue]?) {
        guard let details else { return }
        // Le préfixe exact est nécessaire : un modèle de vision décrit aussi son encodeur d’images
        // (« gemma3.vision.block_count »).
        let prefix = details["general.architecture"]?.stringValue ?? ""
        func value(_ key: String) -> Int? { details["\(prefix).\(key)"]?.intValue }

        maxContextLength = value("context_length")
            ?? details.first { $0.key.hasSuffix(".context_length") }?.value.intValue
        slidingWindow = value("attention.sliding_window")
        guard let layers = value("block_count"), let heads = value("attention.head_count"), heads > 0 else { return }
        let headSize = value("embedding_length").map { $0 / heads }
        guard let keySize = value("attention.key_length") ?? headSize,
              let valueSize = value("attention.value_length") ?? headSize else { return }
        // Modèle hybride (qwen3.5) : ses couches récurrentes ne gardent qu’un résumé du contexte.
        var fullLayers = layers
        if case .array(let recurrent)? = details["\(prefix).attention.recurrent_layers"] {
            fullLayers -= recurrent.filter { $0 == .bool(true) }.count
        }
        // Une clé et une valeur par couche et par tête, sur 16 bits (réglage par défaut d’Ollama).
        let bytes = fullLayers * (value("attention.head_count_kv") ?? heads) * (keySize + valueSize) * 2
        contextBytesPerToken = bytes > 0 ? bytes : nil
    }

    /// Capacités devinées à partir du nom, quand Ollama ne les indique pas.
    static func guessed(for name: String) -> ModelInfo {
        let lower = name.lowercased()
        var capabilities: Set<String> = ["completion"]
        let thinkers = ["qwen3", "deepseek-r1", "gpt-oss", "magistral", "phi4-reasoning", "cogito", "qwq"]
        if thinkers.contains(where: lower.hasPrefix) { capabilities.insert("thinking") }
        let vision = ["llava", "gemma3", "qwen2.5vl", "qwen2.5-vl", "moondream", "minicpm-v", "llama3.2-vision", "granite3.2-vision", "bakllava", "mistral-small3"]
        if vision.contains(where: lower.hasPrefix) || lower.contains("vision") { capabilities.insert("vision") }
        let embedding = ["nomic-embed", "mxbai-embed", "all-minilm", "bge-", "snowflake-arctic-embed", "embeddinggemma", "granite-embedding", "paraphrase-multilingual"]
        if embedding.contains(where: lower.hasPrefix) || lower.contains("embed") {
            capabilities = ["embedding"]
        }
        return ModelInfo(capabilities: capabilities, maxContextLength: nil, family: nil, name: name)
    }
}

struct ToolCall: Codable, Equatable {
    struct Function: Codable, Equatable {
        var name: String
        var arguments: [String: JSONValue]
    }

    var function: Function
}

struct ChatChunk: Decodable {
    struct Message: Decodable {
        let content: String?
        let thinking: String?
        let toolCalls: [ToolCall]?

        enum CodingKeys: String, CodingKey {
            case content, thinking
            case toolCalls = "tool_calls"
        }
    }

    let message: Message?
    let done: Bool?
    let evalCount: Int?
    /// Durée de génération, en nanosecondes.
    let evalDuration: Int64?
    let promptEvalCount: Int?

    enum CodingKeys: String, CodingKey {
        case message, done
        case evalCount = "eval_count"
        case evalDuration = "eval_duration"
        case promptEvalCount = "prompt_eval_count"
    }
}

struct PullProgress: Decodable {
    let status: String?
    let total: Int64?
    let completed: Int64?
}

/// Client de l’API REST d’Ollama (celle qu’utilise aussi la commande `ollama`).
/// Documentation : https://github.com/ollama/ollama/blob/main/docs/api.md
struct OllamaClient {
    struct Message: Encodable, Equatable {
        var role: String
        var content: String
        /// Images encodées en base64 (modèles de vision).
        var images: [String]?
        var toolCalls: [ToolCall]?
        /// Nom de l’outil dont ce message rapporte le résultat (rôle `tool`).
        var toolName: String?

        init(role: String, content: String, images: [String]? = nil, toolCalls: [ToolCall]? = nil, toolName: String? = nil) {
            self.role = role
            self.content = content
            self.images = images
            self.toolCalls = toolCalls
            self.toolName = toolName
        }

        enum CodingKeys: String, CodingKey {
            case role, content, images
            case toolCalls = "tool_calls"
            case toolName = "tool_name"
        }
    }

    struct Options: Encodable, Equatable {
        var temperature: Double?
        var numCtx: Int?
        var numPredict: Int?

        var isEmpty: Bool { temperature == nil && numCtx == nil && numPredict == nil }

        enum CodingKeys: String, CodingKey {
            case temperature
            case numCtx = "num_ctx"
            case numPredict = "num_predict"
        }
    }

    /// Valeur du paramètre `think` : oui/non, ou niveau pour gpt-oss.
    enum Think: Encodable, Equatable {
        case enabled(Bool)
        case level(String)

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .enabled(let value): try container.encode(value)
            case .level(let value): try container.encode(value)
            }
        }
    }

    /// Outil proposé au modèle (appel de fonction).
    struct Tool: Encodable, Equatable {
        struct Function: Encodable, Equatable {
            var name: String
            var description: String
            var parameters: JSONValue
        }

        var type = "function"
        var function: Function

        init(name: String, description: String, parameters: JSONValue) {
            function = Function(name: name, description: description, parameters: parameters)
        }
    }

    private struct ChatRequest: Encodable {
        let model: String
        let messages: [Message]
        let stream: Bool
        let options: Options?
        let think: Think?
        let tools: [Tool]?
        let format: JSONValue?
        let keepAlive: String?

        enum CodingKeys: String, CodingKey {
            case model, messages, stream, options, think, tools, format
            case keepAlive = "keep_alive"
        }
    }

    private struct ChatResponse: Decodable {
        struct Message: Decodable {
            let content: String?
            let thinking: String?
        }

        let message: Message?
    }

    private struct ModelRequest: Encodable {
        let model: String
        let stream: Bool?
    }

    private struct ShowResponse: Decodable {
        struct Details: Decodable {
            let family: String?
        }

        let capabilities: [String]?
        let modelInfo: [String: JSONValue]?
        let details: Details?

        enum CodingKeys: String, CodingKey {
            case capabilities, details
            case modelInfo = "model_info"
        }
    }

    private struct EmbedRequest: Encodable {
        let model: String
        let input: [String]
        let keepAlive: String?

        enum CodingKeys: String, CodingKey {
            case model, input
            case keepAlive = "keep_alive"
        }
    }

    private struct UnloadRequest: Encodable {
        let model: String
        let keepAlive = 0

        enum CodingKeys: String, CodingKey {
            case model
            case keepAlive = "keep_alive"
        }
    }

    private struct RunningResponse: Decodable {
        let models: [RunningModel]
    }

    private struct EmbedResponse: Decodable {
        let embeddings: [[Double]]
    }

    private struct TagsResponse: Decodable {
        let models: [OllamaModel]
    }

    private struct ErrorResponse: Decodable {
        let error: String?
    }

    let baseURL: URL
    /// Durée pendant laquelle Ollama garde le modèle en mémoire après une réponse (`nil` : son réglage).
    var keepAlive: String?

    init(address: String) throws {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { text = AppDefaults.serverURL }
        if !text.contains("://") { text = "http://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), url.host() != nil else {
            throw OllamaError.invalidAddress(address)
        }
        baseURL = url
    }

    func listModels() async throws -> [OllamaModel] {
        let data = try await perform(request("api/tags", timeout: 5))
        return try JSONDecoder().decode(TagsResponse.self, from: data).models
    }

    /// Capacités et taille de contexte d’un modèle.
    func modelInfo(_ name: String) async throws -> ModelInfo {
        let body = try JSONEncoder().encode(ModelRequest(model: name, stream: nil))
        let data = try await perform(request("api/show", method: "POST", body: body, timeout: 10))
        let response = try JSONDecoder().decode(ShowResponse.self, from: data)
        var info = ModelInfo.guessed(for: name)
        if let capabilities = response.capabilities, !capabilities.isEmpty {
            info.capabilities = Set(capabilities)
            info.family = response.details?.family
        }
        info.readArchitecture(response.modelInfo)
        return info
    }

    /// Modèles chargés en mémoire en ce moment.
    func runningModels() async throws -> [RunningModel] {
        let data = try await perform(request("api/ps", timeout: 5))
        return try JSONDecoder().decode(RunningResponse.self, from: data).models
    }

    /// Décharge un modèle tout de suite, comme `ollama stop`.
    func unload(_ name: String) async throws {
        let body = try JSONEncoder().encode(UnloadRequest(model: name))
        _ = try await perform(request("api/generate", method: "POST", body: body, timeout: 15))
    }

    func deleteModel(_ name: String) async throws {
        let body = try JSONEncoder().encode(ModelRequest(model: name, stream: nil))
        _ = try await perform(request("api/delete", method: "DELETE", body: body))
    }

    func chat(
        model: String,
        messages: [Message],
        options: Options?,
        think: Think? = nil,
        tools: [Tool]? = nil
    ) -> AsyncThrowingStream<ChatChunk, Error> {
        stream("api/chat", body: ChatRequest(
            model: model, messages: messages, stream: true, options: options,
            think: think, tools: tools, format: nil, keepAlive: keepAlive
        ))
    }

    /// Réponse complète, sans diffusion progressive : titres, extraction de souvenirs.
    /// `format` peut contenir un schéma JSON que la réponse devra respecter.
    func complete(
        model: String,
        messages: [Message],
        options: Options?,
        think: Think? = nil,
        format: JSONValue? = nil,
        timeout: TimeInterval = 300
    ) async throws -> String {
        let body = try JSONEncoder().encode(ChatRequest(
            model: model, messages: messages, stream: false, options: options,
            think: think, tools: nil, format: format, keepAlive: keepAlive
        ))
        let data = try await perform(request("api/chat", method: "POST", body: body, timeout: timeout))
        let response = try JSONDecoder().decode(ChatResponse.self, from: data)
        guard let content = response.message?.content else { throw OllamaError.emptyResponse }
        return content
    }

    /// Vecteurs (embeddings) des textes, pour retrouver les passages pertinents d’un document.
    /// Ce petit modèle se recharge vite : il ne reste qu’une minute en mémoire à côté du modèle principal,
    /// sauf si l’utilisateur a demandé de tout garder.
    func embed(model: String, inputs: [String]) async throws -> [[Float]] {
        let duration = keepAlive == KeepAliveSetting.always.parameter ? keepAlive : KeepAliveSetting.oneMinute.parameter
        let body = try JSONEncoder().encode(EmbedRequest(model: model, input: inputs, keepAlive: duration))
        let data = try await perform(request("api/embed", method: "POST", body: body, timeout: 300))
        return try JSONDecoder().decode(EmbedResponse.self, from: data).embeddings.map { $0.map(Float.init) }
    }

    func pull(model: String) -> AsyncThrowingStream<PullProgress, Error> {
        stream("api/pull", body: ModelRequest(model: model, stream: true))
    }

    // MARK: - Transport

    /// Envoie une requête POST et décode la réponse en flux (un objet JSON par ligne).
    /// Annuler la tâche qui consomme le flux annule la requête HTTP.
    private func stream<Chunk: Decodable>(_ path: String, body: some Encodable) -> AsyncThrowingStream<Chunk, Error> {
        let urlRequest: URLRequest
        do {
            // Délai long : le premier octet n’arrive qu’une fois le modèle chargé en mémoire.
            urlRequest = request(path, method: "POST", body: try JSONEncoder().encode(body), timeout: 600)
        } catch {
            return AsyncThrowingStream { $0.finish(throwing: error) }
        }

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await URLSession.shared.bytes(for: urlRequest)
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        var data = Data()
                        for try await byte in bytes { data.append(byte) }
                        throw OllamaError.http(status: http.statusCode, message: Self.errorMessage(in: data))
                    }
                    let decoder = JSONDecoder()
                    for try await line in bytes.lines where !line.isEmpty {
                        let data = Data(line.utf8)
                        if let message = (try? decoder.decode(ErrorResponse.self, from: data))?.error {
                            throw OllamaError.server(message)
                        }
                        continuation.yield(try decoder.decode(Chunk.self, from: data))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw OllamaError.http(status: http.statusCode, message: Self.errorMessage(in: data))
        }
        return data
    }

    private func request(_ path: String, method: String = "GET", body: Data? = nil, timeout: TimeInterval = 30) -> URLRequest {
        var request = URLRequest(url: baseURL.appending(path: path))
        request.httpMethod = method
        request.timeoutInterval = timeout
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    static func errorMessage(in data: Data) -> String? {
        if let message = (try? JSONDecoder().decode(ErrorResponse.self, from: data))?.error {
            return message
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : String(text.prefix(300))
    }
}
