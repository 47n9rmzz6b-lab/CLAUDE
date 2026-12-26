import Foundation

/// Faux serveur Ollama : répond à la place du réseau et note chaque requête, avec sa destination.
final class StubOllama: URLProtocol {
    struct Call {
        let host: String
        let path: String
        let body: [String: Any]
    }

    typealias Handler = (_ path: String, _ body: [String: Any]) -> String?

    private static let lock = NSLock()
    private static var responses: [String: String] = [:]
    private static var handler: Handler?
    private static var recorded: [Call] = []

    static var calls: [Call] { lock.withLock { recorded } }

    /// `handler` répond en premier ; sinon la réponse fixe de ce chemin, ou un objet vide.
    static func start(_ newResponses: [String: String], handler newHandler: Handler? = nil) {
        URLProtocol.registerClass(StubOllama.self)
        lock.withLock {
            responses = newResponses
            handler = newHandler
            recorded = []
        }
    }

    static func calls(to path: String) -> [Call] { calls.filter { $0.path == path } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let object = try? JSONSerialization.jsonObject(with: Self.body(of: request)) as? [String: Any]
        let body = object ?? [:]
        let text: String = Self.lock.withLock {
            Self.recorded.append(Call(host: url.host() ?? "", path: url.path, body: body))
            return Self.handler?(url.path, body) ?? Self.responses[url.path] ?? "{}"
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
