import XCTest
@testable import OllamaChat

final class ModelMemoryTests: XCTestCase {
    func testRunningModelsDecoding() throws {
        let json = """
        {"name":"qwen3:8b","model":"qwen3:8b","size":6654289920,"size_vram":6654289920,"context_length":8192,
         "expires_at":"2026-12-26T18:04:31.837531123+01:00"}
        """
        let model = try JSONDecoder().decode(RunningModel.self, from: Data(json.utf8))
        XCTAssertEqual(model.name, "qwen3:8b")
        XCTAssertEqual(model.size, 6_654_289_920)
        XCTAssertEqual(model.contextLength, 8192)
        XCTAssertEqual(model.expiresAt, ISO8601DateFormatter().date(from: "2026-12-26T17:04:31Z"))

        // Anciennes versions d’Ollama : pas de taille de contexte.
        let old = try JSONDecoder().decode(RunningModel.self, from: Data(#"{"name":"llama3.2:latest"}"#.utf8))
        XCTAssertNil(old.contextLength)
        XCTAssertNil(old.expiryText())
    }

    func testExpiryText() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func text(_ seconds: TimeInterval) -> String? {
            RunningModel(name: "m", size: 1, expiresAt: now.addingTimeInterval(seconds)).expiryText(now: now)
        }
        XCTAssertEqual(text(250), "libéré dans 4 min")
        XCTAssertEqual(text(20), "libéré dans moins d’une minute")
        XCTAssertEqual(text(200 * 365 * 24 * 3600), "gardé en mémoire")
        XCTAssertNil(text(-5))
    }

    func testMemoryEstimateFromTheArchitecture() {
        var info = ModelInfo.guessed(for: "qwen3:8b")
        info.readArchitecture([
            "general.architecture": "qwen3",
            "qwen3.context_length": 40960,
            "qwen3.block_count": 36,
            "qwen3.embedding_length": 4096,
            "qwen3.attention.head_count": 32,
            "qwen3.attention.head_count_kv": 8,
            "qwen3.attention.key_length": 128,
            "qwen3.attention.value_length": 128,
            // L’encodeur d’images d’un modèle de vision ne doit pas être confondu avec le modèle.
            "qwen3.vision.block_count": 2,
            "qwen3.vision.attention.head_count": 4,
        ])
        XCTAssertEqual(info.maxContextLength, 40960)
        XCTAssertEqual(info.contextBytesPerToken, 147_456)
        XCTAssertEqual(info.memoryNeeded(weights: 5_200_000_000, contextLength: 8192), 6_407_959_552)
        // Sans détail : un cinquième de plus que les poids.
        XCTAssertEqual(ModelInfo.guessed(for: "x").memoryNeeded(weights: 5_000_000_000, contextLength: 8192), 6_000_000_000)
    }

    /// Tailles relevées avec Ollama 0.40.22 sur un Mac : le contexte seul, sans les poids du modèle.
    func testWeightsMissingFromTheReportedSizeAreAdded() {
        var info = ModelInfo.guessed(for: "qwen3:0.6b")
        info.contextBytesPerToken = 114_688
        XCTAssertEqual(info.occupiedMemory(reported: 981_477_621, weights: 522_653_767, contextLength: 8192), 1_504_131_388)
        XCTAssertEqual(info.occupiedMemory(reported: 1_937_778_933, weights: 522_653_767, contextLength: 16384), 2_460_432_700)

        // Taille déjà complète, y compris avec un contexte compressé (OLLAMA_KV_CACHE_TYPE=q8_0) : inchangée.
        info.contextBytesPerToken = 147_456
        XCTAssertEqual(info.occupiedMemory(reported: 6_654_289_920, weights: 5_200_000_000, contextLength: 8192), 6_654_289_920)
        XCTAssertEqual(info.occupiedMemory(reported: 6_600_000_000, weights: 5_200_000_000, contextLength: 16384), 6_600_000_000)
        // Architecture inconnue.
        XCTAssertEqual(ModelInfo.guessed(for: "x").occupiedMemory(reported: 5_500_000_000, weights: 5_000_000_000, contextLength: 8192), 5_500_000_000)
    }

    func testSlidingWindowNeedsLessMemory() {
        var info = ModelInfo.guessed(for: "gemma3:4b")
        info.contextBytesPerToken = 100
        info.slidingWindow = 1024
        XCTAssertEqual(info.memoryNeeded(weights: 0, contextLength: 8192), 460_800)
    }

    func testTooLargeForThisMac() {
        let gigabyte: Int64 = 1 << 30
        XCTAssertTrue(MacMemory.isTooLarge(6_407_959_552, installed: 8 * gigabyte), "qwen3:8b sur un Mac de 8 Go")
        XCTAssertFalse(MacMemory.isTooLarge(6_407_959_552, installed: 16 * gigabyte), "qwen3:8b sur un Mac de 16 Go")
    }

    func testKeepAliveValues() {
        XCTAssertNil(KeepAliveSetting.ollama.parameter, "Ollama décide")
        XCTAssertEqual(KeepAliveSetting.oneMinute.parameter, "1m")
        // Une durée négative garde le modèle ; Ollama refuse « -1 » sans unité dans une chaîne.
        XCTAssertEqual(KeepAliveSetting.always.parameter, "-1m")
    }

    func testContextGrowsOnlyWhenNeeded() {
        XCTAssertEqual(ContextPlanner.length(setting: 8192), 8192)
        XCTAssertEqual(ContextPlanner.length(setting: 8192, needed: 3000), 8192)
        XCTAssertEqual(ContextPlanner.length(setting: 8192, needed: 9000), 16384)
        XCTAssertEqual(ContextPlanner.length(setting: 4096, needed: 5000), 8192)
        XCTAssertEqual(ContextPlanner.length(setting: 8192, needed: 50000), 16384, "jamais au-delà sans l’utilisateur")
        XCTAssertEqual(ContextPlanner.length(setting: 32768, needed: 50000), 32768)
        XCTAssertEqual(ContextPlanner.length(setting: 8192, needed: 9000, modelMaximum: 2048), 2048)
    }
}

/// Faux serveur Ollama : répond à la place de http://localhost:11434 et note les requêtes reçues.
private final class StubOllama: URLProtocol {
    struct Call {
        let path: String
        let body: [String: Any]
    }

    private static let lock = NSLock()
    private static var responses: [String: String] = [:]
    private static var recorded: [Call] = []

    static var calls: [Call] { lock.withLock { recorded } }

    static func start(_ newResponses: [String: String]) {
        URLProtocol.registerClass(StubOllama.self)
        lock.withLock {
            responses = newResponses
            recorded = []
        }
    }

    static func calls(to path: String) -> [Call] { calls.filter { $0.path == path } }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.port == 11434 }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let object = try? JSONSerialization.jsonObject(with: Self.body(of: request)) as? [String: Any]
        let text = Self.lock.withLock {
            Self.recorded.append(Call(path: url.path, body: object ?? [:]))
            return Self.responses[url.path] ?? "{}"
        }
        if let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil) {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        }
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    /// URLSession transmet le corps sous forme de flux aux classes `URLProtocol`.
    private static func body(of request: URLRequest) -> Data {
        guard let stream = request.httpBodyStream else { return request.httpBody ?? Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return data }
            data.append(buffer, count: count)
        }
    }
}

/// Comportement de l’app face à Ollama : ce qu’elle charge, avec quel contexte, et ce qu’elle libère.
@MainActor
final class StoreMemoryTests: XCTestCase {
    private let running = """
    {"models":[{"name":"qwen3:8b","size":7600000000,"context_length":16384,"expires_at":"2126-01-01T00:00:00Z"}]}
    """

    private func makeStore() -> ChatStore {
        AppDefaults.register()
        let directory = FileManager.default.temporaryDirectory.appending(path: "OllamaChatTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }

        let store = ChatStore(directory: directory)
        store.models = [OllamaModel(name: "qwen3:8b", size: 5_200_000_000, digest: nil, details: nil)]
        store.modelInfo = ["qwen3:8b": ModelInfo(
            capabilities: ["completion", "tools", "thinking"], maxContextLength: 40960, family: "qwen3", name: "qwen3:8b"
        )]
        return store
    }

    private func addConversation(to store: ChatStore, question: String) -> UUID {
        var conversation = Conversation(title: "Test", model: "qwen3:8b")
        conversation.messages = [
            ChatMessage(role: .user, content: question),
            ChatMessage(role: .assistant, content: "D’accord.", model: "qwen3:8b"),
        ]
        store.conversations = [conversation]
        store.selectedID = conversation.id
        return conversation.id
    }

    func testMemoriesNeverLoadAModel() async {
        StubOllama.start(["/api/ps": #"{"models":[]}"#])
        let store = makeStore()
        let id = addConversation(to: store, question: "Je travaille comme infirmière de nuit.")

        let done = await store.extractMemories(from: id)

        XCTAssertFalse(done, "à refaire quand un modèle sera chargé")
        XCTAssertTrue(StubOllama.calls(to: "/api/chat").isEmpty, "aucune requête qui chargerait un modèle")
        XCTAssertEqual(store.conversation(id)?.memoryProcessedCount, 0)
    }

    func testMemoriesUseTheLoadedModelAsItIs() async throws {
        StubOllama.start([
            "/api/ps": running,
            "/api/chat": #"{"message":{"role":"assistant","content":"{\"souvenirs\":[\"L'utilisateur est infirmier de nuit.\"]}"},"done":true}"#,
        ])
        let store = makeStore()
        let id = addConversation(to: store, question: "Je travaille comme infirmière de nuit.")

        let done = await store.extractMemories(from: id)

        XCTAssertTrue(done)
        XCTAssertEqual(store.memory.memories.count, 1)
        XCTAssertEqual(store.conversation(id)?.memoryProcessedCount, 2)
        let call = try XCTUnwrap(StubOllama.calls(to: "/api/chat").first)
        XCTAssertEqual((call.body["options"] as? [String: Any])?["num_ctx"] as? Int, 16384, "contexte du modèle chargé : pas de rechargement")
    }

    func testTitleReusesTheContextOfTheReply() async throws {
        StubOllama.start(["/api/chat": #"{"message":{"role":"assistant","content":"Travail de nuit"},"done":true}"#])
        let store = makeStore()
        let id = addConversation(to: store, question: "Je travaille comme infirmière de nuit.")

        await store.generateTitleIfNeeded(id, contextLength: 16384)

        XCTAssertEqual(store.conversation(id)?.title, "Travail de nuit")
        let call = try XCTUnwrap(StubOllama.calls(to: "/api/chat").first)
        XCTAssertEqual((call.body["options"] as? [String: Any])?["num_ctx"] as? Int, 16384)
    }

    func testRunningModelsShowTheirRealSize() async {
        StubOllama.start(["/api/ps": """
        {"models":[
          {"name":"qwen3:8b","size":1300000000,"details":{"format":"gguf"},"context_length":8192},
          {"name":"autre:latest","size":900000000,"details":{"format":"gguf"},"context_length":8192}
        ]}
        """])
        let store = makeStore()
        store.modelInfo["qwen3:8b"]?.contextBytesPerToken = 147_456

        await store.refreshRunningModels()

        XCTAssertEqual(store.runningModels.map(\.name), ["qwen3:8b", "autre:latest"])
        XCTAssertEqual(store.runningModels.map(\.size), [6_500_000_000, 900_000_000], "poids rajoutés quand on les connaît")
    }

    func testUnloadAsksOllamaToFreeTheMemory() async throws {
        StubOllama.start(["/api/ps": #"{"models":[]}"#])
        let store = makeStore()
        store.runningModels = [RunningModel(name: "qwen3:8b", size: 7_600_000_000)]

        await store.unloadAllModels()

        let call = try XCTUnwrap(StubOllama.calls(to: "/api/generate").first)
        XCTAssertEqual(call.body["model"] as? String, "qwen3:8b")
        XCTAssertEqual(call.body["keep_alive"] as? Int, 0)
        XCTAssertTrue(store.runningModels.isEmpty)
    }

    func testContextFollowsTheRealSizeOfDocuments() {
        let store = makeStore()
        var conversation = Conversation(title: "Test", model: "qwen3:8b")
        conversation.messages = [ChatMessage(role: .user, content: "Que dit cette note ?")]
        XCTAssertEqual(store.contextLength(for: conversation), 8192)

        conversation.documents = [DocumentRef(name: "note.txt", characterCount: 300, chunkCount: 1, status: .ready)]
        XCTAssertEqual(store.contextLength(for: conversation), 8192, "une petite note ne double plus la mémoire")

        // Un long document et de longs échanges ne tiennent plus.
        conversation.documents = [DocumentRef(name: "rapport.pdf", characterCount: 90_000, chunkCount: 80, status: .ready)]
        conversation.messages.insert(ChatMessage(role: .user, content: String(repeating: "a", count: 7000)), at: 0)
        XCTAssertEqual(store.contextLength(for: conversation), 16384)
    }

    func testMemoryEstimateStopsAtTheLargestContextOfTheModel() {
        let store = makeStore()
        store.modelInfo["qwen3:8b"]?.contextBytesPerToken = 147_456
        XCTAssertEqual(store.estimatedMemory(for: "qwen3:8b", contextLength: 8192), 6_407_959_552)
        XCTAssertEqual(store.estimatedMemory(for: "qwen3:8b", contextLength: 131_072), 5_200_000_000 + 147_456 * 40_960)
        XCTAssertNil(store.estimatedMemory(for: "absent:latest"))
    }

    func testContextLeavesRoomForWebSearch() {
        let store = makeStore()
        var conversation = Conversation(title: "Test", model: "qwen3:8b", webSearch: true)
        conversation.messages = [ChatMessage(role: .user, content: "Quel temps fait-il ?")]
        XCTAssertEqual(store.contextLength(for: conversation), 16384, "plusieurs pages peuvent être lues")

        // Sans outils, une seule recherche est jointe à la question : la taille des réglages suffit.
        store.modelInfo["qwen3:8b"]?.capabilities = ["completion"]
        XCTAssertEqual(store.contextLength(for: conversation), 8192)
    }
}
