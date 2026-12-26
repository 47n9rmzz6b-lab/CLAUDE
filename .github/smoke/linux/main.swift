// Essai temporaire : le vrai code des réels (lecture, index, recherche, consignes) avec les vrais modèles.
//
//   essai <dossier de notes> recherche         ressemblances de chaque question avec chaque passage, en JSON
//   essai <dossier de notes> reponses 0 3      répond à une question sur trois à partir de la première
//   essai <dossier de notes> consignes 5,18 consignes.json 2
//                                              compare des rédactions des consignes sur ces questions, deux fois chacune
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import OllamaChat

struct Question {
    var texts: [String]
    var expected: [String]
    var answer = false
}

let questions: [Question] = [
    .init(texts: ["Quelle farine pour des crêpes sans gluten, et combien de temps de repos ?"], expected: ["EXcrepes01"]),
    .init(texts: ["J'ai mal au dos le matin, qu'est-ce que je peux faire ?"], expected: ["EXyoga09", "EXhanch13"]),
    .init(texts: ["Que disent mes réels sur la plomberie ?"], expected: [], answer: true),
    .init(texts: ["Résume ce que j'ai enregistré sur l'Italie"], expected: ["EXrome15", "EXnaple42"], answer: true),
    .init(texts: ["Combien de mois d'épargne de précaution, et où la garder ?"], expected: ["EXeparg31"]),
    .init(texts: ["Comment sauver une nappe tachée de vin ?", "Et si ça ne suffit pas ?"], expected: ["EXtache20"], answer: true),
    .init(texts: ["What should I do to sleep better?"], expected: ["EXsomme12"]),
    .init(texts: ["Donne-moi la recette du tiramisu"], expected: [], answer: true),
    .init(texts: ["Comment avoir une belle bosse sur les madeleines ?"], expected: ["EXmadele02"]),
    .init(texts: ["Que faire à Lisbonne ?"], expected: ["EXlisbo14"]),
    .init(texts: ["Comment éviter la queue au Colisée ?"], expected: ["EXrome15"]),
    .init(texts: ["Des idées de dîner végétarien rapide ?"], expected: ["EXcurry07", "EXpates03", "EXhoumo05"], answer: true),
    .init(texts: ["Quels conseils pour filmer avec mon téléphone ?"], expected: ["EXfilme28", "EXaccro29"]),
    .init(texts: ["RECHERCHEX"], expected: ["EXexcel35"]),
    .init(texts: ["Quelles plantes sont increvables ?"], expected: ["EXplant24"]),
    .init(texts: ["Comment réparer une fuite sous l'évier ?"], expected: [], answer: true),
    .init(texts: ["Qui a gagné la Coupe du monde 2018 ?"], expected: [], answer: true),
    .init(texts: ["Quelles recettes ai-je enregistrées ?"], expected: ["EXcrepes01", "EXmadele02", "EXpates03", "EXbatch04", "EXhoumo05", "EXpain06", "EXcurry07"], answer: true),
    .init(texts: ["Qu'est-ce que j'ai de @chef_lina_demo ?"], expected: ["EXcrepes01", "EXmadele02", "EXpates03"], answer: true),
    .init(texts: ["Comment sauver une nappe tachée de vin ?", "Donne-moi plus de détails"], expected: ["EXtache20"]),
    .init(texts: ["Comment sauver une nappe tachée de vin ?", "Et pour régler ma selle de vélo ?"], expected: ["EXvelo38"]),
    .init(texts: ["Quelle farine pour des crêpes sans gluten ?", "Combien de temps au frais ?"], expected: ["EXcrepes01"]),
    .init(texts: ["Quelle farine pour des crêpes sans gluten ?", "Merci ! Et sinon, comment négocier mon salaire ?"], expected: ["EXsalai32"]),
    .init(texts: ["J'ai mal aux genoux quand je pédale"], expected: ["EXvelo38"]),
    .init(texts: ["Mon chien ne revient pas quand je l'appelle"], expected: ["EXchien39"]),
    .init(texts: ["Comment faire un bon café ?"], expected: ["EXcafe08"]),
    .init(texts: ["Quel temps fait-il à Paris demain ?"], expected: []),
    .init(texts: ["Comment changer une roue de voiture ?"], expected: []),
    .init(texts: ["Combien de réels ai-je enregistrés sur le jardinage ?"], expected: ["EXcompo21", "EXtomat22", "EXbout23", "EXplant24"], answer: true),
    .init(texts: ["Donne-moi le lien du réel sur les madeleines"], expected: ["EXmadele02"], answer: true),
    .init(texts: ["Quels sont mes réels de voyage ?"], expected: ["EXlisbo14", "EXrome15", "EXjapon16", "EXcabin17", "EXporto41", "EXnaple42", "EXsevil43"], answer: true),
    .init(texts: ["Trouve-moi le réel qui parle de poterie"], expected: ["Idées à tourner"], answer: true),
    .init(texts: ["Que dit le docteur sur le sommeil ?"], expected: ["EXsomme12"]),
    .init(texts: ["Combien de protéines dans un œuf ?"], expected: []),
    .init(texts: ["Comment investir en bourse ?"], expected: []),
    .init(texts: ["¿Qué puedo hacer en Lisboa?"], expected: ["EXlisbo14"]),
    .init(texts: ["How do I negotiate my salary?"], expected: ["EXsalai32"]),
]

/// Ce que doit contenir la réponse : une expression régulière par fait.
let facts: [Int: [String]] = [
    0: ["riz", "trente|30"], 1: ["chat|vache|enfant|cobra"], 3: ["Colis", "Naples"], 5: ["bicarbonate"],
    6: ["caf[ée]|écran|heure"], 19: ["bicarbonate|sel|gazeuse"], 20: ["talon|pédale|genou|hanche"], 21: ["trente|30"],
    22: ["silence|chiffre|fourchette|marché"], 35: ["Alfama|Bel[ée]m|tram"], 36: ["silence|chiffre|fourchette|marché"],
]

let session: URLSession = {
    let configuration = URLSessionConfiguration.default
    configuration.timeoutIntervalForRequest = 3600
    configuration.timeoutIntervalForResource = 3600
    return URLSession(configuration: configuration)
}()
let server = ProcessInfo.processInfo.environment["OLLAMA"] ?? "http://localhost:11434"

func call(_ path: String, _ body: [String: Any]) async throws -> [String: Any] {
    var request = URLRequest(url: URL(string: server + path)!)
    request.httpMethod = "POST"
    request.httpBody = try JSONSerialization.data(withJSONObject: body)
    let (data, response) = try await session.data(for: request)
    let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200 else { throw OllamaError.http(status: status, message: "\(json)") }
    return json
}

func embed(_ texts: [String]) async throws -> [[Float]] {
    let reply = try await call("/api/embed", ["model": "bge-m3", "input": texts])
    return (reply["embeddings"] as? [[NSNumber]] ?? []).map { $0.map(\.floatValue) }
}

/// Contenu et dates de tout le dossier.
func snapshot(_ folder: URL) -> [String: String] {
    var files: [String: String] = [:]
    let path = folder.path
    for item in FileManager.default.enumerator(atPath: path)?.allObjects as? [String] ?? [] {
        let full = path + "/" + item
        let attributes = (try? FileManager.default.attributesOfItem(atPath: full)) ?? [:]
        files[item] = "\(attributes[.modificationDate] ?? "") \(FileManager.default.contents(atPath: full)?.hashValue ?? 0)"
    }
    return files
}

/// Réponse déjà donnée à la première question d’un échange.
let previousAnswers = [
    "Comment sauver une nappe tachée de vin ?": "Tamponnez sans frotter, versez de l'eau gazeuse, puis couvrez de sel et attendez dix minutes.",
    "Quelle farine pour des crêpes sans gluten ?": "Deux cents grammes de farine de riz, avec un peu de fécule de maïs.",
]

/// Rédaction à comparer, avec d'éventuels réglages du modèle.
struct Version: Decodable {
    var texte: String
    var options: [String: Double]?
    var essais: Int?
}

@MainActor
func answer(_ question: Question, text: String, system: String, seed: Int?, extra: [String: Double] = [:]) async throws -> (reply: [String: Any], content: String) {
    var messages: [[String: Any]] = [["role": "system", "content": system]]
    for previous in question.texts.dropLast() {
        messages.append(["role": "user", "content": previous])
        messages.append(["role": "assistant", "content": previousAnswers[previous]!])
    }
    messages.append(["role": "user", "content": text + "\n\nQuestion de l’utilisateur :\n" + question.texts.last!])
    var options: [String: Any] = ["num_ctx": 8192, "temperature": ReelLibrary.temperature]
    if let seed { options["seed"] = seed }
    for (name, value) in extra { options[name] = value }
    let reply = try await call("/api/chat", ["model": "qwen3.5:9b", "messages": messages, "stream": false, "think": false, "options": options])
    return (reply, (reply["message"] as? [String: Any])?["content"] as? String ?? "")
}

func identity(_ hit: ReelHit) -> String { hit.link.map(InstagramLink.identity) ?? hit.title }

@MainActor
func run() async throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    let arguments = CommandLine.arguments
    let folder = URL(fileURLWithPath: arguments[1], isDirectory: true)
    let before = snapshot(folder)
    let indexURL = FileManager.default.temporaryDirectory.appendingPathComponent("reels-\(UUID().uuidString).index")
    let library = ReelLibrary(url: indexURL)
    library.setFolder(folder)
    let start = Date()
    library.startUpdate(model: "bge-m3") { try await embed($0) }
    try await library.waitForUpdate {}
    await library.finishWriting()
    let index = try PropertyListDecoder().decode(ReelIndex.self, from: Data(contentsOf: indexURL))
    let passages = index.notes.flatMap { note in note.passages.map { (note: note, passage: $0) } }
    print("Index : \(index.notes.count) notes, \(passages.count) passages, \(String(format: "%.1f", Date().timeIntervalSince(start))) s, \(try Data(contentsOf: indexURL).count / 1024) Ko")
    print("Vecteurs manquants :", passages.filter { $0.passage.vector.isEmpty }.count)

    var context = PromptContext(profile: .balanced)
    context.usesReels = true
    let system = PromptBuilder.systemPrompt(context) ?? ""
    if arguments[2] == "consignes" {
        let numbers = arguments[3].split(separator: ",").compactMap { Int($0) }
        let versions = try JSONDecoder().decode([String: Version].self, from: Data(contentsOf: URL(fileURLWithPath: arguments[4])))
        let date = system.components(separatedBy: "\n\n")[0]
        for number in numbers {
            let question = questions[number]
            var queries = ReelSearch.queries(for: question.texts)
            let vectors = try await embed(queries.map(\.text))
            for index in queries.indices { queries[index].vector = vectors[index] }
            let hits = await library.search(queries)
            let text = ReelSearch.format(hits, total: library.noteCount ?? 0)
            let given = question.expected.filter { expected in hits.contains { identity($0) == expected } }
            print("\n######## \(number) | \(question.texts.joined(separator: " ⟶ ")) | attendu : \(given) | donné : \(hits.map(identity))")
            for (name, version) in versions.sorted(by: { $0.key < $1.key }) {
                for seed in 1...(version.essais ?? Int(arguments[5])!) {
                    let started = Date()
                    let (reply, content) = try await answer(question, text: text, system: date + "\n\n" + version.texte, seed: seed, extra: version.options ?? [:])
                    var message = ChatMessage(role: .assistant, content: content)
                    message.steps = [ToolStep(kind: .reels, detail: "", resultCount: hits.count)]
                    message.sources = hits.map { Source(tag: $0.tag, title: $0.title, url: $0.link, detail: nil, score: $0.score) }
                    message.keepCitedReels()
                    let cited = hits.filter { message.citedReels.contains($0.tag) }.map(identity)
                    let missing = (facts[number] ?? []).filter { content.range(of: $0, options: [.regularExpression, .caseInsensitive]) == nil }
                    let row: [String: Any] = [
                        "question": number, "version": name, "essai": seed, "attendu": given, "cite": cited, "affiche": message.sources.count,
                        "manque": missing, "jetons": reply["eval_count"] ?? 0, "secondes": Int(Date().timeIntervalSince(started)), "texte": message.content,
                    ]
                    print("RESULTAT", String(decoding: try JSONSerialization.data(withJSONObject: row), as: UTF8.self))
                }
            }
        }
        print("\nNotes identiques avant et après :", snapshot(folder) == before)
        return
    }
    let answers = arguments[2] == "reponses"
    let selection = questions.enumerated().filter { !answers || $0.element.answer }
    let offset = answers ? Int(arguments[3])! : 0
    let step = answers ? Int(arguments[4])! : 1
    let search = KeywordSearch(passages.map { ReelFolder.searchableText($0.passage, of: $0.note) })
    if !answers {
        let rows = passages.map { [$0.passage.link.map(InstagramLink.identity) ?? $0.passage.title ?? $0.note.title, $0.note.path, String($0.passage.text.count)] }
        print("PASSAGES", String(decoding: try JSONSerialization.data(withJSONObject: rows), as: UTF8.self))
    }

    for position in stride(from: offset, to: selection.count, by: step) {
        let (number, question) = selection[position]
        var queries = ReelSearch.queries(for: question.texts)
        let vectors = try await embed(queries.map(\.text))
        for index in queries.indices { queries[index].vector = vectors[index] }
        let hits = await library.search(queries)
        let text = ReelSearch.format(hits, total: library.noteCount ?? 0)
        print("\n######## \(number) | \(question.texts.joined(separator: " ⟶ "))")
        print("attendu : \(question.expected) | trouvé :", hits.map { "\(question.expected.contains(identity($0)) ? "*" : "")\(identity($0)) \(String(format: "%.2f", $0.score))" }.joined(separator: ", "), "| \(text.count) caractères")
        if !answers {
            for query in queries {
                let vector = ReelVector.unit(query.vector)
                let row: [String: Any] = [
                    "n": number, "texte": query.text, "poids": query.weight,
                    "sens": passages.map { (Double(ReelVector.similarity($0.passage.vector, vector)) * 1000).rounded() / 1000 },
                    "mots": search.scores(for: query.text).map { ($0 * 1000).rounded() / 1000 },
                ]
                print("REQUETE", String(decoding: try JSONSerialization.data(withJSONObject: row), as: UTF8.self))
            }
            continue
        }

        let started = Date()
        let (reply, content) = try await answer(question, text: text, system: system, seed: nil)
        print("--- \(Int(Date().timeIntervalSince(started))) s | lus : \(reply["prompt_eval_count"] ?? 0) jetons, écrits : \(reply["eval_count"] ?? 0), fin : \(reply["done_reason"] ?? "?")")
        print(content)
        var message = ChatMessage(role: .assistant, content: content)
        message.steps = [ToolStep(kind: .reels, detail: "", resultCount: hits.count)]
        message.sources = hits.map { Source(tag: $0.tag, title: $0.title, url: $0.link, detail: nil, score: $0.score) }
        message.keepCitedReels()
        if message.content != content { print("--- affiché après nettoyage :\n\(message.content)") }
        print("--- notes \(message.citedReels.isEmpty ? "consultées" : "citées") :", message.sources.map { "[\($0.tag)] \($0.title) \($0.url ?? "sans lien")" }.joined(separator: " | "))
    }
    print("\nNotes identiques avant et après :", snapshot(folder) == before)
}

try await run()
