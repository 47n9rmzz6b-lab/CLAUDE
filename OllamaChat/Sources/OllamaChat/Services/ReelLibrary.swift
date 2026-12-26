import Accelerate
import Foundation
import Observation

enum ReelError: LocalizedError, Equatable {
    case noFolder
    case folderMissing(String)
    case notReadable(String)
    case noNotes(String)
    case notLocal(String)
    case cloudModel(String)
    case missingModels([String])
    case indexing

    var errorDescription: String? {
        switch self {
        case .noFolder:
            return "Choisissez d’abord le dossier de vos réels, dans Réglages › Mes réels."
        case .folderMissing(let path):
            return "Le dossier de vos réels est introuvable : \(path). S’il a changé de place, choisissez-le à nouveau dans Réglages › Mes réels."
        case .notReadable(let path):
            return "macOS bloque l’accès au dossier \(path). Autorisez Ollama Chat dans Réglages Système › Confidentialité et sécurité › Fichiers et dossiers."
        case .noNotes(let path):
            return "Aucune note Markdown (.md) dans \(path)."
        case .notLocal(let address):
            return "Vos réels ne quittent pas ce Mac : il faut qu’Ollama tourne ici, pas à l’adresse \(address)."
        case .cloudModel(let name):
            return "Vos réels ne quittent pas ce Mac : cette conversation en contient des passages, et \(name) s’exécute sur les serveurs d’Ollama. Choisissez un modèle installé sur ce Mac, ou commencez une nouvelle conversation."
        case .missingModels(let names):
            return "Il manque \(names.joined(separator: " et ")) pour interroger vos réels : téléchargez-le\(names.count > 1 ? "s" : "") depuis « Gérer les modèles »."
        case .indexing:
            return "Ollama n’a pas pu indexer vos notes de réels."
        }
    }
}

/// Index des notes, rangé dans le dossier de l’app. Les notes elles-mêmes ne sont jamais modifiées.
struct ReelIndex: Codable, Equatable {
    struct Passage: Codable, Equatable {
        /// Titre propre au réel, quand la note en regroupe plusieurs.
        var title: String?
        var text: String
        var link: String?
        /// Vecteur de longueur 1 (valeurs Float32), vide si Ollama n’a pas pu le calculer.
        var vector = Data()
    }

    struct Note: Codable, Equatable {
        var path: String
        var size: Int
        var modified: Date
        var title: String
        var details: [String]
        var passages: [Passage]
    }

    /// À augmenter quand la lecture ou le découpage des notes change : l’index est alors refait.
    static let currentVersion = 1

    var version = ReelIndex.currentVersion
    var folder: String
    var model: String
    var notes: [Note]
}

/// Lecture du dossier, sans jamais y écrire.
enum ReelFolder {
    struct File: Equatable {
        var path: String
        var size: Int
        var modified: Date
    }

    static let passageSize = 1500
    static let passageOverlap = 150

    /// Notes Markdown du dossier et de ses sous-dossiers, sans les dossiers cachés (« .obsidian », « .trash »).
    static func files(in folder: URL) throws -> [File] {
        let path = folder.path(percentEncoded: false)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ReelError.folderMissing(path)
        }
        // Sans autorisation de macOS, le parcours ci-dessous paraîtrait seulement vide.
        guard (try? FileManager.default.contentsOfDirectory(atPath: path)) != nil,
              let enumerator = FileManager.default.enumerator(atPath: path) else {
            throw ReelError.notReadable(path)
        }
        var files: [File] = []
        while let item = enumerator.nextObject() as? String {
            let attributes = enumerator.fileAttributes
            let type = attributes?[.type] as? FileAttributeType
            let name = (item as NSString).lastPathComponent
            if name.hasPrefix(".") {
                if type == .typeDirectory { enumerator.skipDescendants() }
                continue
            }
            guard type == .typeRegular, ["md", "markdown"].contains((name as NSString).pathExtension.lowercased()) else { continue }
            files.append(File(
                path: item,
                size: (attributes?[.size] as? NSNumber)?.intValue ?? 0,
                modified: attributes?[.modificationDate] as? Date ?? .distantPast
            ))
        }
        guard !files.isEmpty else { throw ReelError.noNotes(path) }
        return files.sorted { $0.path < $1.path }
    }

    /// Lit et découpe une note ; ses vecteurs restent à calculer. `nil` si elle est illisible.
    static func read(_ file: File, in folder: URL) -> ReelIndex.Note? {
        let path = (folder.path(percentEncoded: false) as NSString).appendingPathComponent(file.path)
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        let note = ReelNoteParser.parse(String(decoding: data, as: UTF8.self), fileName: (file.path as NSString).lastPathComponent)
        let passages = note.sections.flatMap { section -> [ReelIndex.Passage] in
            let chunks = DocumentService.chunk(pages: [section.text], size: passageSize, overlap: passageOverlap).map(\.text)
            // Une note réduite à son titre et à son lien reste trouvable.
            return (chunks.isEmpty ? [""] : chunks).map {
                ReelIndex.Passage(title: section.title, text: $0, link: section.link)
            }
        }
        return ReelIndex.Note(
            path: file.path, size: file.size, modified: file.modified,
            title: note.title, details: note.details, passages: passages
        )
    }

    /// Texte donné à bge-m3 : le titre et les propriétés aident à retrouver un passage qui ne les répète pas.
    static func searchableText(_ passage: ReelIndex.Passage, of note: ReelIndex.Note) -> String {
        ([note.title, passage.title ?? ""] + note.details + [passage.text])
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

/// Note retenue pour répondre, avec ses passages utiles.
struct ReelHit: Equatable {
    var tag: String
    var title: String
    var link: String?
    var details: [String]
    var text: String
    var score: Double
}

enum ReelSearch {
    static let maxNotes = 12
    static let maxPassagesPerNote = 3
    /// Au-delà de ce nombre, seules restent les notes presque aussi proches de la question que la meilleure :
    /// une question précise en retient peu, une question large (« mes recettes ») davantage.
    static let usualNotes = 3
    /// Seuils mesurés avec bge-m3, qui donne à deux textes sans rapport un score d’environ 0,25.
    static let maxGapToBest = 0.15
    static let weakMatch = 0.27
    /// À partir de ce score, une note parle clairement du sujet.
    static let clearMatch = 0.4
    /// Longueur maximale des extraits donnés au modèle, titres et propriétés compris, en caractères.
    static let characterBudget = 11_000

    /// Une façon de chercher la réponse. Chaque passage garde son meilleur score parmi elles.
    struct Query: Equatable {
        var text: String
        /// Vecteur calculé par bge-m3, vide s’il n’a pas pu l’être : la recherche se fait alors par les mots.
        var vector: [Float] = []
        var weight = 1.0
    }

    /// La question telle quelle ; son sujet seul, si elle parle de la demande (« Résume ce que j’ai enregistré
    /// sur l’Italie » : « Italie ») ; et la question à la suite des précédentes, car « Donne-moi plus de
    /// détails » n’a de sens qu’avec elles. À égalité, la question du moment l’emporte.
    static func queries(for questions: [String]) -> [Query] {
        guard let question = questions.last, !question.isEmpty else { return [] }
        var queries = [Query(text: question)]
        if let topic = topic(of: question) { queries.append(Query(text: topic)) }
        if questions.count > 1 {
            let recent = questions.suffix(3).map { String($0.prefix(500)) }
            queries.append(Query(text: recent.joined(separator: "\n"), weight: 0.9))
        }
        return queries
    }

    /// Mots qui décrivent la demande, pas son sujet (sans accents).
    private static let requestWords: Set<String> = [
        "reel", "reels", "note", "notes", "video", "videos", "instagram", "insta", "post", "posts",
        "enregistre", "enregistres", "enregistree", "enregistrees", "sauvegarde", "sauvegardes", "sauvegardee", "sauvegardees",
        "garde", "gardes", "gardee", "gardees", "resume", "resumer", "liste", "lister", "donne", "donner", "montre", "montrer",
        "trouve", "trouver", "retrouve", "retrouver", "cherche", "chercher", "parle", "parlent", "parler",
        "dit", "dis", "disent", "dire", "explique", "expliquer", "rappelle", "rappeler", "veux", "voudrais", "aimerais",
        "quoi", "tout", "tous", "toute", "toutes", "sujet", "propos", "detail", "details", "stp", "svp", "plait", "merci",
        "idee", "idees", "conseil", "conseils", "astuce", "astuces",
    ]

    /// Sujet d’une question, ou `nil` si elle ne contient rien d’autre, ou pas de mot à écarter.
    static func topic(of question: String) -> String? {
        let words = question.split { !$0.isLetter && !$0.isNumber && !"_-@".contains($0) }.map(String.init)
        var hasRequest = false
        let subject = words.filter { word in
            let terms = DocumentService.terms(word)
            guard terms.contains(where: requestWords.contains) else { return !terms.isEmpty }
            hasRequest = true
            return false
        }
        return hasRequest && !subject.isEmpty ? subject.joined(separator: " ") : nil
    }

    /// Mots de tous les passages de l’index, dans leur ordre.
    static func words(of index: ReelIndex) -> KeywordSearch {
        KeywordSearch(index.notes.flatMap { note in note.passages.map { ReelFolder.searchableText($0, of: note) } })
    }

    /// Notes les plus utiles, par le sens (bge-m3) et par les mots (noms propres, nombres).
    /// `words` : ceux de l’index, s’ils sont déjà découpés.
    static func hits(for queries: [Query], in index: ReelIndex, words: KeywordSearch? = nil) -> [ReelHit] {
        let candidates = index.notes.flatMap { note in note.passages.map { (note: note, passage: $0) } }
        guard !candidates.isEmpty else { return [] }
        let words = words ?? Self.words(of: index)
        var scores = [Double](repeating: 0, count: candidates.count)
        for query in queries {
            let keywords = words.scores(for: query.text)
            let vector = ReelVector.unit(query.vector)
            for position in candidates.indices {
                let meaning = Double(ReelVector.similarity(candidates[position].passage.vector, vector))
                let score = vector.isEmpty ? keywords[position] : 0.7 * meaning + 0.3 * keywords[position]
                scores[position] = max(scores[position], query.weight * score)
            }
        }

        // Passages regroupés par réel : une page qui les liste et la note d’un réel portent le même lien.
        let keys = candidates.map { note, passage in passage.link.map(InstagramLink.identity) ?? "\(note.path)#\(passage.title ?? "")" }
        var ownNotes: [String: (path: String, length: Int)] = [:]
        for (key, (note, passage)) in zip(keys, candidates) where passage.text.utf8.count > ownNotes[key]?.length ?? -1 {
            ownNotes[key] = (note.path, passage.text.utf8.count)
        }
        var groups: [(key: String, positions: [Int], score: Double)] = []
        var length = 0
        let ranking = candidates.indices.filter { scores[$0] > 0 }.sorted { scores[$0] > scores[$1] }
        guard let topScore = ranking.first.map({ scores[$0] }) else { return [] }
        // Les mots seuls donnent des scores plus bas : ce minimum ne vaut que pour la recherche par le sens.
        let minimum = queries.contains { !$0.vector.isEmpty } ? weakMatch : 0
        for position in ranking {
            if groups.count >= usualNotes, scores[position] < max(topScore - maxGapToBest, minimum) { break }
            let key = keys[position]
            if let known = groups.firstIndex(where: { $0.key == key }) {
                let added = candidates[position].passage.text.count
                if groups[known].positions.count == maxPassagesPerNote || groups[known].positions.contains(position) { continue }
                guard length + added <= characterBudget else { break }
                length += added
                groups[known].positions.append(position)
            } else if groups.count < maxNotes {
                // Le titre d’un réel dans une liste peut être plus proche de la question que sa note : elle l’accompagne.
                let own = ranking.first { keys[$0] == key && candidates[$0].note.path == ownNotes[key]?.path } ?? position
                let positions = own == position ? [position] : [own, position]
                let added = ReelFolder.searchableText(candidates[own].passage, of: candidates[own].note).count
                    + positions.dropFirst().reduce(0) { $0 + candidates[$1].passage.text.count }
                guard length + added <= characterBudget || groups.isEmpty else { break }
                length += added
                groups.append((key, positions, scores[position]))
            }
        }
        return groups.enumerated().map { rank, group in
            // La note du réel donne le titre ; les extraits reprennent son ordre, sans les passages qui ne font que le répéter.
            let (note, passage) = candidates[group.positions[0]]
            let title = passage.title ?? note.title
            let titleWords = Set(DocumentService.terms(title))
            return ReelHit(
                tag: "R\(rank + 1)",
                title: title,
                link: passage.link,
                details: note.details,
                text: group.positions.sorted().map { candidates[$0].passage.text }
                    .filter { !titleWords.isSuperset(of: DocumentService.terms($0)) }
                    .joined(separator: "\n[…]\n"),
                score: group.score
            )
        }
    }

    /// Extraits tels qu’ils sont donnés au modèle. `total` : nombre de notes du dossier, pour qu’il sache
    /// qu’il n’en voit qu’une partie.
    static func format(_ hits: [ReelHit], total: Int) -> String {
        guard !hits.isEmpty else { return "Aucune note de réel ne correspond à cette question." }
        let count = "\(hits.count) note\(hits.count > 1 ? "s" : "") sur \(max(total, hits.count))"
        return hits.reduce(into: "Extraits des notes de réels les plus proches de la question (\(count)) :\n") { text, hit in
            let details = hit.details.isEmpty ? "" : " (\(hit.details.joined(separator: " ; ")))"
            text += "\n[\(hit.tag)] « \(hit.title) »\(details)\n\(hit.text)\n"
        }
    }
}

/// Vecteurs rangés dans l’index, ramenés à une longueur de 1 : leur produit donne directement la ressemblance.
enum ReelVector {
    static func unit(_ values: [Float]) -> [Float] {
        guard !values.isEmpty else { return [] }
        let length = vDSP.dot(values, values).squareRoot()
        return length > 0 ? vDSP.divide(values, length) : values
    }

    static func pack(_ values: [Float]) -> Data {
        unit(values).withUnsafeBufferPointer { Data(buffer: $0) }
    }

    static func similarity(_ packed: Data, _ unit: [Float]) -> Float {
        let size = MemoryLayout<Float>.size
        guard !unit.isEmpty, packed.count == unit.count * size else { return 0 }
        let values = packed.withUnsafeBytes { raw in
            unit.indices.map { raw.loadUnaligned(fromByteOffset: $0 * size, as: Float.self) }
        }
        return vDSP.dot(values, unit)
    }
}

/// Repères [R1], [R2]… écrits par le modèle dans sa réponse.
enum ReelCitations {
    /// « [R1] », « [R1, R2] », « [note R3] ».
    private static let citation = NSRegularExpression(constant: #"\[\s*(?:notes?\s+)?R\s?\d+(?:\s*(?:,|;|et|-|–)\s*R?\s?\d+)*\s*\]"#)
    private static let number = NSRegularExpression(constant: #"\d+"#)
    /// Repère isolé, avec ou sans crochets : « (R1) », « selon R2 ».
    private static let mark = NSRegularExpression(constant: #"\bR\s?\d+\b"#)
    private static let linkedCitation = NSRegularExpression(constant: #"\[(R\s?\d+)\]\(\s*<?(?:https?://)?(?:www\.)?instagram\.com[^)]*\)"#)
    private static let namedLink = NSRegularExpression(constant: #"\[([^\]]*)\]\(\s*<?(?:https?://)?(?:www\.)?instagram\.com[^)]*\)"#)
    private static let bareLink = NSRegularExpression(constant: #"[ \t]?<?(?:https?://)?(?:www\.)?instagram\.com/[^\s)>\]]+>?"#)

    /// Repères cités, dans l’ordre et sans doublon.
    static func tags(in text: String) -> [String] {
        let marks = text.matches(ofRegex: citation) + text.matches(ofRegex: mark)
        return marks.flatMap(numbers).reduce(into: []) { tags, tag in
            if !tags.contains(tag) { tags.append(tag) }
        }
    }

    /// Titres que la réponse reprend en entier : le modèle nomme parfois une note sans écrire son repère.
    /// Un titre d’un ou deux mots peut n’être qu’une expression du texte.
    static func titles(_ titles: [String], in text: String) -> Set<String> {
        func plain(_ text: String) -> String {
            text.replacingOccurrences(of: "’", with: "'").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        }
        let text = plain(text)
        return Set(titles.filter { $0.split(separator: " ").count > 2 && text.contains(plain($0)) })
    }

    /// Retire les repères qui ne correspondent à aucune note, et les adresses Instagram que le modèle
    /// aurait écrites : seuls les liens des notes, ajoutés par l’app, sont sûrs.
    static func clean(_ text: String, known: Set<String>) -> String {
        var result = text.replacing(regex: linkedCitation, with: "[$1]")
        for found in Set(result.matches(ofRegex: citation)) {
            let valid = numbers(found).filter(known.contains)
            if valid.isEmpty {
                result = result.replacingOccurrences(of: " " + found, with: "").replacingOccurrences(of: found, with: "")
            } else {
                result = result.replacingOccurrences(of: found, with: valid.map { "[\($0)]" }.joined(separator: " "))
            }
        }
        return result.replacing(regex: namedLink, with: "$1").replacing(regex: bareLink, with: "")
    }

    private static func numbers(_ text: String) -> [String] {
        text.matches(ofRegex: number).map { "R\($0)" }
    }
}

/// Dossier de réels de l’utilisateur et son index.
@MainActor
@Observable
final class ReelLibrary {
    enum Status: Equatable {
        case idle
        case reading
        case indexing(done: Int, total: Int)
        case failed(String)
    }

    /// Modèles demandés pour ce mode : l’un retrouve les notes, l’autre répond.
    static let indexModel = "bge-m3"
    static let answerModel = "qwen3.5:9b"
    static let downloadSizes = [indexModel: "1,2 Go", answerModel: "6,6 Go"]
    /// Mémoire vive qu’Ollama demande sur un Mac pour charger `answerModel` (7,1 Gio), pour prévenir avant le téléchargement.
    static let answerModelMemory: Int64 = 7_620_000_000
    /// Sauf si le profil de réponse ou les réglages en fixent une autre.
    static let temperature = 0.3

    private(set) var status = Status.idle
    private(set) var folderPath: String?
    private(set) var noteCount: Int?
    private(set) var updatedAt: Date?

    private let url: URL
    @ObservationIgnored private var index: ReelIndex? {
        didSet {
            words = nil
            revision += 1
        }
    }
    /// Mots de l’index, gardés d’une question à l’autre : les découper prend plus d’une seconde pour 3 000 notes.
    @ObservationIgnored private var words: KeywordSearch?
    /// Change avec l’index : des mots découpés avant ce changement ne lui correspondent plus.
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var updateTask: Task<Void, Never>?
    @ObservationIgnored private var updateError: Error?
    @ObservationIgnored private var writeTask: Task<Void, Never>?

    init(url: URL) {
        self.url = url
        folderPath = UserDefaults.standard.string(forKey: SettingsKey.reelsFolder)
    }

    var folder: URL? { folderPath.map { URL(fileURLWithPath: $0, isDirectory: true) } }
    var isUpdating: Bool { updateTask != nil }

    func setFolder(_ folder: URL?) {
        var path = folder?.path(percentEncoded: false)
        while let current = path, current.count > 1, current.hasSuffix("/") { path = String(current.dropLast()) }
        guard path != folderPath else { return }
        stopUpdate()
        folderPath = path
        UserDefaults.standard.set(path, forKey: SettingsKey.reelsFolder)
        index = nil
        noteCount = nil
        updatedAt = nil
        status = .idle
        // L’index seulement : le dossier et ses notes restent intacts.
        write(nil)
    }

    // MARK: - Mise à jour de l’index

    /// Met l’index à jour en arrière-plan : seules les notes nouvelles ou modifiées sont relues.
    func startUpdate(model: String, embed: @escaping @MainActor ([String]) async throws -> [[Float]]) {
        guard updateTask == nil else { return }
        updateError = nil
        updateTask = Task { [weak self] in
            do {
                try await self?.update(model: model, embed: embed)
                self?.status = .idle
            } catch {
                guard !Task.isCancelled, let self else { return }
                updateError = error
                status = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
            if !Task.isCancelled { self?.updateTask = nil }
        }
    }

    /// Attend la fin de la mise à jour. Arrêter la réponse n’attend pas, et l’indexation continue.
    func waitForUpdate(onProgress: () -> Void) async throws {
        while updateTask != nil {
            onProgress()
            try await Task.sleep(for: .milliseconds(200))
        }
        if let updateError { throw updateError }
    }

    func stopUpdate() {
        updateTask?.cancel()
        updateTask = nil
        status = .idle
    }

    private func update(model: String, embed: @MainActor ([String]) async throws -> [[Float]]) async throws {
        guard let folder, let folderPath else { throw ReelError.noFolder }
        try Task.checkCancellation()
        status = .reading
        let previous = await currentIndex()
        let isCurrent = previous?.model == model
        let known = isCurrent ? previous?.notes ?? [] : []
        let files = try await Task.detached(priority: .userInitiated) { try ReelFolder.files(in: folder) }.value

        // Dernière version lue de chaque note encore présente dans le dossier.
        let paths = Set(files.map(\.path))
        var notes = Dictionary(known.filter { paths.contains($0.path) }.map { ($0.path, $0) }) { first, _ in first }
        let changed = files.filter { notes[$0.path]?.size != $0.size || notes[$0.path]?.modified != $0.modified }
        if !changed.isEmpty || notes.count != known.count || !isCurrent {
            // Enregistré au fur et à mesure : une indexation interrompue reprend où elle s’était arrêtée.
            func save() { store(ReelIndex(folder: folderPath, model: model, notes: notes.values.sorted { $0.path < $1.path })) }
            defer { save() }
            // Un passage inchangé garde son vecteur, même si sa note a été réexportée, renommée ou complétée.
            var vectors = await Task.detached(priority: .userInitiated) {
                Dictionary(known.flatMap { note in
                    note.passages.filter { !$0.vector.isEmpty }.map { (ReelFolder.searchableText($0, of: note), $0.vector) }
                }) { first, _ in first }
            }.value
            for start in stride(from: 0, to: changed.count, by: 8) {
                try Task.checkCancellation()
                if start > 0, start.isMultiple(of: 80) { save() }
                status = .indexing(done: start, total: changed.count)
                let batch = Array(changed[start..<min(start + 8, changed.count)])
                var read = await Task.detached(priority: .userInitiated) {
                    batch.compactMap { ReelFolder.read($0, in: folder) }
                }.value
                let texts = read.flatMap { note in note.passages.map { ReelFolder.searchableText($0, of: note) } }.filter { vectors[$0] == nil }
                for (text, vector) in zip(texts, try await Self.vectors(for: texts, embed: embed)) { vectors[text] = ReelVector.pack(vector) }
                for note in read.indices {
                    for passage in read[note].passages.indices {
                        read[note].passages[passage].vector = vectors[ReelFolder.searchableText(read[note].passages[passage], of: read[note])] ?? Data()
                    }
                }
                for file in batch { notes[file.path] = nil }
                for note in read { notes[note.path] = note }
            }
        }
        try Task.checkCancellation()
        noteCount = notes.count
        updatedAt = Date()
    }

    /// Vecteurs des textes, par lots. Ollama refuse parfois un texte isolé avec bge-m3 : il est alors laissé
    /// sans vecteur (la recherche par mots le trouve encore) au lieu de bloquer tout l’index.
    private static func vectors(for texts: [String], embed: @MainActor ([String]) async throws -> [[Float]]) async throws -> [[Float]] {
        var result: [[Float]] = []
        for start in stride(from: 0, to: texts.count, by: 16) {
            let batch = Array(texts[start..<min(start + 16, texts.count)])
            do {
                let vectors = try await embed(batch)
                guard vectors.count == batch.count else { throw ReelError.indexing }
                result.append(contentsOf: vectors)
            } catch let error as OllamaError {
                var single: [[Float]] = []
                for text in batch { single.append((try? await embed([text]).first) ?? []) }
                guard single.contains(where: { !$0.isEmpty }) else { throw error }
                result.append(contentsOf: single)
            }
        }
        return result
    }

    // MARK: - Recherche

    func search(_ queries: [ReelSearch.Query]) async -> [ReelHit] {
        guard await currentIndex() != nil, let index else { return [] }
        let known = words
        let searched = revision
        let result = await Task.detached(priority: .userInitiated) {
            let words = known ?? ReelSearch.words(of: index)
            return (hits: ReelSearch.hits(for: queries, in: index, words: words), words: words)
        }.value
        if revision == searched { words = result.words }
        return result.hits
    }

    // MARK: - Fichier de l’index

    /// Attend que l’index soit écrit sur le disque.
    func finishWriting() async { await writeTask?.value }

    /// Nombre de notes déjà indexées, pour les réglages.
    func loadSummary() async {
        guard noteCount == nil, let index = await currentIndex() else { return }
        noteCount = index.notes.count
        updatedAt = (try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)))?[.modificationDate] as? Date
    }

    /// Index du dossier actuel, relu depuis le disque au premier usage.
    private func currentIndex() async -> ReelIndex? {
        if index == nil {
            let url = url
            let saved = await Task.detached(priority: .userInitiated) {
                (try? Data(contentsOf: url)).flatMap { try? PropertyListDecoder().decode(ReelIndex.self, from: $0) }
            }.value
            if index == nil { index = saved }
        }
        guard let index, index.version == ReelIndex.currentVersion, index.folder == folderPath else { return nil }
        return index
    }

    private func store(_ newIndex: ReelIndex) {
        // Dossier changé ou oublié entre-temps : ses notes ne doivent plus rester dans l’app.
        guard newIndex.folder == folderPath else { return }
        index = newIndex
        write(newIndex)
    }

    /// Enregistre l’index, ou l’efface (`nil`). L’un après l’autre : une écriture ancienne ne doit pas
    /// passer après une plus récente.
    private func write(_ newIndex: ReelIndex?) {
        let url = url
        let previousWrite = writeTask
        writeTask = Task.detached(priority: .utility) {
            await previousWrite?.value
            do {
                if let newIndex {
                    let encoder = PropertyListEncoder()
                    encoder.outputFormat = .binary
                    try encoder.encode(newIndex).write(to: url, options: .atomic)
                } else if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
                    try FileManager.default.removeItem(at: url)
                }
            } catch {
                NSLog("OllamaChat : index des réels non enregistré : \(error)")
            }
        }
    }
}
