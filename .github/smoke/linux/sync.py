"""Rassemble la partie sans interface de l'app dans un petit paquet Swift, compilable sous Linux.

  python3 sync.py <dossier de sortie>
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..", "..", "OllamaChat")
SRC = os.path.join(ROOT, "Sources", "OllamaChat")
OUT = sys.argv[1]


def read(path):
    with open(path, encoding="utf-8") as file:
        return file.read()


def write(path, text):
    path = os.path.join(OUT, path)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if os.path.exists(path) and read(path) == text:
        return
    with open(path, "w", encoding="utf-8") as file:
        file.write(text)


def block(text, start):
    """Déclaration qui commence par `start`, jusqu'à son accolade fermante."""
    first, depth = text.index(start), 0
    for position in range(text.index("{", first), len(text)):
        depth += {"{": 1, "}": -1}.get(text[position], 0)
        if depth == 0:
            return text[first:position + 1]


write("Package.swift", """// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "Essai", targets: [
    .target(name: "Accelerate"),
    .target(name: "OllamaChat", dependencies: ["Accelerate"]),
    .executableTarget(name: "essai", dependencies: ["OllamaChat"]),
    .testTarget(name: "OllamaChatTests", dependencies: ["OllamaChat"]),
])
""")
write("Sources/Accelerate/vDSP.swift", """public enum vDSP {
    public static func dot(_ a: [Float], _ b: [Float]) -> Float {
        precondition(a.count == b.count)
        var sum: Float = 0
        for i in 0..<a.count { sum += a[i] * b[i] }
        return sum
    }
    public static func divide(_ a: [Float], _ b: Float) -> [Float] { a.map { $0 / b } }
}
""")
for name in ["Models/ReelNote", "Models/Conversation", "Models/ResponseProfile", "Services/ReelLibrary",
             "Services/MemoryStore", "Services/PromptBuilder", "Models/JSONValue"]:
    write(f"Sources/OllamaChat/{name.split('/')[1]}.swift", read(f"{SRC}/{name}.swift"))
write("Sources/OllamaChat/Settings.swift", "import Foundation\n\n" + block(read(f"{SRC}/App/Settings.swift"), "enum SettingsKey") + """

enum AppDefaults { static func register() {} }
enum AppPaths { static let support = FileManager.default.temporaryDirectory }
""")

document = read(f"{SRC}/Services/DocumentService.swift")
words = document.index("private static let questionWords")
write("Sources/OllamaChat/Extraits.swift", "\n\n".join([
    "import Foundation",
    block(document, "struct DocumentChunk"),
    "enum DocumentService {\n    static let chunkSize = 1_200\n    static let chunkOverlap = 200",
    block(document, "static func chunk(pages"),
    block(document, "static func terms"),
    document[words:document.index("]", document.index("= [", words)) + 1] + "\n}",
    block(document, "struct KeywordSearch"),
    block(read(f"{SRC}/Ollama/OllamaClient.swift"), "enum OllamaError"),
    block(read(f"{SRC}/Services/ModelMemory.swift"), "enum MacMemory"),
    block(read(f"{SRC}/Ollama/OllamaClient.swift"), "struct ModelInfo"),
    block(read(f"{SRC}/Store/ChatStore+Reels.swift"), "extension ChatMessage"),
]) + "\n")
write("Sources/essai/main.swift", read(f"{HERE}/main.swift"))
write("consignes.json", read(f"{HERE}/consignes.json"))

tests = read(f"{ROOT}/Tests/OllamaChatTests/ReelTests.swift")
keywords = block(read(f"{ROOT}/Tests/OllamaChatTests/FeatureTests.swift"), "func testKeywordRankingFindsTheRightPassage")
memory = read(f"{ROOT}/Tests/OllamaChatTests/ModelMemoryTests.swift")
estimates = "\n\n    ".join(block(memory, "func " + name) for name in
                             ["testMemoryEstimateFromTheArchitecture", "testHybridModelKeepsLessContext"])
write("Tests/OllamaChatTests/ReelTests.swift", tests[:tests.index("    // MARK: - De la question à la réponse")]
      + "}\n\nfinal class KeywordTests: XCTestCase {\n    " + keywords + "\n\n    " + estimates + "\n}\n")
