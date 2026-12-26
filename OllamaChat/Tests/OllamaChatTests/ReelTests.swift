import XCTest
@testable import OllamaChat

final class ReelNoteTests: XCTestCase {
    func testNoteWithObsidianProperties() {
        let note = ReelNoteParser.parse("""
        ---
        title: "Crêpes sans gluten"
        auteur: "@chef_lina"
        date: 2025-03-04
        tags:
          - cuisine
          - rapide
        url: https://www.instagram.com/reel/DAbc123_x/?igsh=MWQ1
        cssclasses: [note]
        ---

        # Crêpes sans gluten

        ## Légende
        Des **crêpes** prêtes en [10 minutes](https://example.com) #recette

        ## Transcription
        > [!quote] Voix
        > Mélangez 200 g de farine de riz avec [[œufs|trois œufs]].

        ![[miniature.jpg]]
        %% note privée %%
        """, fileName: "reel-42.md")

        XCTAssertEqual(note.title, "Crêpes sans gluten")
        XCTAssertEqual(note.details, ["auteur : @chef_lina", "date : 2025-03-04", "tags : cuisine, rapide"])
        XCTAssertEqual(note.sections.count, 1)
        XCTAssertEqual(note.sections.first?.link, "https://www.instagram.com/reel/DAbc123_x/", "sans le paramètre de suivi")
        XCTAssertEqual(note.sections.first?.text, """
        Légende
        Des crêpes prêtes en 10 minutes #recette

        Transcription
        Voix
        Mélangez 200 g de farine de riz avec trois œufs.
        """)
    }

    func testNoteWithoutProperties() {
        let note = ReelNoteParser.parse(
            "Super astuce rangement !\r\n\r\ninstagram.com/p/XYZ-9/\r\n\r\nPlier les draps en trois.",
            fileName: "Rangement des draps.md"
        )
        XCTAssertEqual(note.title, "Rangement des draps", "à défaut, le nom du fichier")
        XCTAssertEqual(note.sections, [.init(
            text: "Super astuce rangement !\n\nPlier les draps en trois.", link: "https://instagram.com/p/XYZ-9/"
        )])
    }

    func testLinkFromTheShortcodeOrNoLink() {
        let code = ReelNoteParser.parse("---\ntitre: Étirements\nshortcode: Cxyz\n---\nCinq minutes.", fileName: "a.md")
        XCTAssertEqual(code.sections.first?.link, "https://www.instagram.com/reel/Cxyz/")

        let profile = ReelNoteParser.parse("Vu chez https://www.instagram.com/chef_lina/", fileName: "b.md")
        XCTAssertNil(profile.sections.first?.link, "un profil n’est pas un réel")
        XCTAssertEqual(profile.sections.first?.text, "Vu chez @chef_lina")
    }

    func testTitleWhenTheFileNameOrHeadingSaysNothing() {
        let code = ReelNoteParser.parse("""
        ---
        source: https://www.instagram.com/reel/DAbc123_x/
        ---
        # Légende
        Un compost sans odeur sur le balcon, même en ville
        Recette sur https://www.jardin-exemple.fr/compost?utm=ig
        """, fileName: "DAbc123_x.md")
        XCTAssertEqual(code.title, "Un compost sans odeur sur le balcon, même en ville")
        XCTAssertTrue(code.sections[0].text.hasSuffix("Recette sur jardin-exemple.fr"), code.sections[0].text)

        let headings = ReelNoteParser.parse("# Légende\nTexte.\n# Transcription\nTexte.", fileName: "Compost de balcon.md")
        XCTAssertEqual(headings.title, "Compost de balcon")
    }

    func testLongPropertyBecomesText() {
        let caption = String(repeating: "Une longue légende de réel. ", count: 12)
        let note = ReelNoteParser.parse("---\nlégende: \"\(caption)\"\n---\n", fileName: "c.md")
        XCTAssertTrue(note.details.isEmpty)
        XCTAssertTrue(note.sections.first?.text.contains("Une longue légende de réel.") ?? false)
    }

    func testNoteGroupingSeveralReels() {
        let note = ReelNoteParser.parse("""
        # Mes réels de voyage

        ## Lisbonne
        https://www.instagram.com/reel/AAA111/
        Le tram 28 et les miradouros.

        ### Transcription
        Prenez le tram tôt le matin.

        ## Rome
        Lien : https://www.instagram.com/reel/BBB222/
        Le Colisée sans file d’attente.
        """, fileName: "voyages.md")

        XCTAssertEqual(note.title, "Mes réels de voyage")
        XCTAssertEqual(note.sections.map(\.title), ["Lisbonne", "Rome"])
        XCTAssertEqual(note.sections.map(\.link), ["https://www.instagram.com/reel/AAA111/", "https://www.instagram.com/reel/BBB222/"])
        XCTAssertTrue(note.sections[0].text.contains("tôt le matin"))
        XCTAssertFalse(note.sections[1].text.contains("tôt le matin"))
    }

    func testListOfReels() {
        let note = ReelNoteParser.parse("""
        - [Lisbonne](https://www.instagram.com/reel/AAA111/)
        - [Rome](https://www.instagram.com/reel/BBB222/)
        """, fileName: "Index.md")
        XCTAssertEqual(note.sections.map(\.text), ["- Lisbonne", "- Rome"])
        XCTAssertEqual(note.sections.map(\.title), ["Lisbonne", "Rome"])
        XCTAssertEqual(note.sections.compactMap(\.link).map(InstagramLink.identity), ["AAA111", "BBB222"])
    }

    /// En-tête écrit par un script : lettres et emojis codés, guillemets protégés, texte sur plusieurs lignes.
    func testEncodedProperties() {
        let caption = "Crêpes sans gluten 🥞 :\n- 200 g de farine de riz\n- 3 œufs, dit \"Lina\""
        let headers = [
            // PyYAML, qui coupe les longues lignes.
            #"""
            description: "Cr\xEApes sans gluten \U0001F95E\_:\n- 200 g de farine de riz\n- 3\
              \ \u0153ufs, dit \"Lina\""
            title: 'L''astuce : laisser reposer'
            """#,
            // JSON.
            #"""
            description: "Cr\u00eapes sans gluten \ud83e\udd5e :\n- 200 g de farine de riz\n- 3 \u0153ufs, dit \"Lina\""
            title: "L'astuce : laisser reposer"
            """#,
            // Lignes en retrait.
            """
            description: |-
              Crêpes sans gluten 🥞 :
              - 200 g de farine de riz
              - 3 œufs, dit "Lina"
            title: L'astuce : laisser
              reposer
            """,
        ]
        for header in headers {
            let note = ReelNoteParser.parse("---\n\(header)\nurl: https://www.instagram.com/reel/AAA111/\n---\n", fileName: "a.md")
            XCTAssertEqual(note.title, "L'astuce : laisser reposer")
            XCTAssertEqual(note.details, ["description : " + caption.replacingOccurrences(of: "\n", with: " ")])
            XCTAssertEqual(note.sections.first?.link, "https://www.instagram.com/reel/AAA111/")
        }
    }

    func testCaptionUsedAsTitleIsShortenedAndKept() {
        let caption = "Crêpes sans gluten : la recette de ma grand-mère\nAvec de la farine de riz, trois œufs et une heure de repos avant la cuisson."
        let header = caption.replacingOccurrences(of: "\n", with: "\\n")
        let note = ReelNoteParser.parse("---\ntitle: \"\(header)\"\n---\n", fileName: "a.md")
        XCTAssertEqual(note.title, "Crêpes sans gluten : la recette de ma grand-mère")
        XCTAssertEqual(note.sections.first?.text, caption)

        // Légende présente aussi dans le texte : le modèle ne la lit qu’une fois.
        let clipped = ReelNoteParser.parse("---\ntitle: \"Lina on Instagram: \(header)\"\n---\n\(caption)\n", fileName: "a.md")
        XCTAssertEqual(clipped.title, "Lina on Instagram: Crêpes sans gluten : la recette de ma…")
        XCTAssertEqual(clipped.sections.first?.text, caption)
    }

    /// Champs du module Dataview : propriétés d’une note, mais chacun avec son réel si elle en regroupe plusieurs.
    func testInlineFields() {
        let note = ReelNoteParser.parse("""
        **Auteur**:: [[@lina]]
        lien:: https://www.instagram.com/reel/AAA111/?igsh=x
        Flocons, miel et noix.
        """, fileName: "Granola.md")
        XCTAssertEqual(note.details, ["auteur : @lina"])
        XCTAssertEqual(note.sections, [.init(text: "Flocons, miel et noix.", link: "https://www.instagram.com/reel/AAA111/")])

        let group = ReelNoteParser.parse("""
        ## Réel 1
        lien:: https://www.instagram.com/reel/AAA111/
        Un pot de yaourt sert de mesure.

        ## Réel 2
        lien:: https://www.instagram.com/reel/BBB222/
        Trois planches et une équerre.
        """, fileName: "Réels.md")
        XCTAssertEqual(group.sections.compactMap(\.link).map(InstagramLink.identity), ["AAA111", "BBB222"])
        XCTAssertEqual(group.sections.map(\.title), ["Un pot de yaourt sert de mesure.", "Trois planches et une équerre."])
    }

    func testTableOfReels() {
        let note = ReelNoteParser.parse("""
        | Réel | Lien |
        |---|---|
        | Riz au lait | https://www.instagram.com/reel/AAA111/ |
        | Pliage de serviettes | [voir](https://www.instagram.com/reel/BBB222/) |
        """, fileName: "Liste.md")
        XCTAssertEqual(note.sections.map(\.text), ["Riz au lait", "Pliage de serviettes"])
        XCTAssertEqual(note.sections.compactMap(\.link).map(InstagramLink.identity), ["AAA111", "BBB222"])
    }

    func testEmbeddedReel() {
        let note = ReelNoteParser.parse("""
        # Gâteau au yaourt
        <iframe src="https://www.instagram.com/reel/A_b-1/embed/captioned/?cr=1" width="400"></iframe>
        <a href="https://www.instagram.com/reel/A_b-1/">Voir cette publication sur Instagram</a>
        L&#39;astuce : un pot sert de mesure, dit @chef\\_lina.<br>Four si T < 200.
        """, fileName: "a.md")
        XCTAssertEqual(note.sections, [.init(
            text: "L’astuce : un pot sert de mesure, dit @chef_lina.\nFour si T < 200.", link: "https://www.instagram.com/reel/A_b-1/"
        )])
    }

    func testEachTextKeepsItsOwnLinkWithoutHeadings() {
        let after = ReelNoteParser.parse("""
        https://www.instagram.com/reel/AAA111/
        Le tram 28 à Lisbonne.

        https://www.instagram.com/reel/BBB222/
        Le Colisée tôt le matin.
        """, fileName: "Voyages.md")
        let before = ReelNoteParser.parse("""
        Le tram 28 à Lisbonne.
        https://www.instagram.com/reel/AAA111/

        Le Colisée tôt le matin.

        https://www.instagram.com/reel/BBB222/
        """, fileName: "Voyages.md")
        for note in [after, before] {
            XCTAssertEqual(note.sections.map(\.text), ["Le tram 28 à Lisbonne.", "Le Colisée tôt le matin."])
            XCTAssertEqual(note.sections.compactMap(\.link).map(InstagramLink.identity), ["AAA111", "BBB222"])
        }
    }
}

final class ReelSearchTests: XCTestCase {
    private func note(_ path: String, _ title: String, _ text: String, link: String?, vector: [Float]) -> ReelIndex.Note {
        ReelIndex.Note(path: path, size: 1, modified: .distantPast, title: title, details: [], passages: [
            ReelIndex.Passage(text: text, link: link, vector: ReelVector.pack(vector)),
        ])
    }

    func testBestNotesComeFirstAndTheSameReelIsNotRepeated() {
        let index = ReelIndex(folder: "/x", model: "bge-m3", notes: [
            note("a.md", "Crêpes", "Farine de riz et trois œufs.", link: "https://www.instagram.com/reel/AAA/", vector: [1, 0, 0]),
            note("b.md", "Yoga", "Étirements du matin.", link: "https://www.instagram.com/reel/BBB/", vector: [0.2, 1, 0]),
            note("Index.md", "Index", "Crêpes", link: "https://www.instagram.com/lina/reel/AAA", vector: [0.9, 0.1, 0]),
        ])
        let hits = ReelSearch.hits(for: [.init(text: "recette de crêpes", vector: [2, 0, 0])], in: index)
        XCTAssertEqual(hits.map(\.tag), ["R1", "R2"])
        XCTAssertEqual(hits.compactMap(\.link).map(InstagramLink.identity), ["AAA", "BBB"])
        XCTAssertTrue(hits[0].text.contains("Farine de riz"))

        let prompt = ReelSearch.format(hits, total: 3)
        XCTAssertTrue(prompt.contains("(2 notes sur 3)"))
        XCTAssertTrue(prompt.contains("[R1]"))
        XCTAssertFalse(prompt.contains("instagram.com"), "le modèle ne voit aucun lien")
    }

    func testLimitsOnNotesAndLength() {
        let notes = (0..<30).map { note("\($0).md", "Note \($0)", String(repeating: "mot ", count: 300), link: "https://www.instagram.com/reel/N\($0)/", vector: [1, Float($0) / 100]) }
        let hits = ReelSearch.hits(for: [.init(text: "mot", vector: [1, 0])], in: ReelIndex(folder: "/x", model: "m", notes: notes))
        XCTAssertGreaterThan(hits.count, 1)
        XCTAssertLessThanOrEqual(hits.count, ReelSearch.maxNotes)
        // Titres et propriétés compris ; restent les repères et la phrase d’introduction.
        XCTAssertLessThanOrEqual(ReelSearch.format(hits, total: 30).count, ReelSearch.characterBudget + 100 + 20 * hits.count)
    }

    /// Une question précise retient peu de notes, une question large davantage.
    func testOnlyNotesCloseToTheBestAreKept() {
        let notes = (0..<10).map { note("\($0).md", "Note \($0)", "Texte.", link: nil, vector: $0 == 0 ? [1, 0, 0] : [0.3, 1, 0]) }
        let index = ReelIndex(folder: "/x", model: "bge-m3", notes: notes)
        func count(_ vector: [Float]) -> Int { ReelSearch.hits(for: [.init(text: "?", vector: vector)], in: index).count }
        XCTAssertEqual(count([1, 0, 0]), ReelSearch.usualNotes, "une note bien plus proche que les autres")
        XCTAssertEqual(count([0.3, 1, 0]), 9, "neuf notes aussi proches les unes que les autres")
        XCTAssertEqual(count([0.2, 0.2, 1]), ReelSearch.usualNotes, "hors sujet : elles se valent, mais aucune n’est proche")
    }

    /// Ollama n’a pas pu calculer le vecteur de la question : les mots servent seuls.
    func testSearchByWordsAlone() {
        let notes = [
            note("a.md", "Crêpes", "Farine de riz et trois œufs.", link: nil, vector: [1, 0]),
            note("b.md", "Yoga", "Respirer avant de dormir.", link: nil, vector: [0, 1]),
        ]
        let index = ReelIndex(folder: "/x", model: "bge-m3", notes: notes)
        XCTAssertEqual(ReelSearch.hits(for: [.init(text: "farine de riz")], in: index).map(\.title), ["Crêpes"])
        XCTAssertTrue(ReelSearch.hits(for: [.init(text: "plomberie")], in: index).isEmpty, "aucun mot en commun")
    }

    func testTopicOfAQuestion() {
        XCTAssertEqual(ReelSearch.topic(of: "Résume ce que j’ai enregistré sur l’Italie"), "Italie")
        XCTAssertEqual(ReelSearch.topic(of: "Que disent mes réels sur le pain sans pétrissage ?"), "pain sans pétrissage")
        XCTAssertNil(ReelSearch.topic(of: "Quelle farine pour les crêpes ?"), "rien à écarter")
        XCTAssertNil(ReelSearch.topic(of: "Donne-moi plus de détails"), "aucun sujet")
    }

    func testFollowUpIsUnderstoodWithThePreviousQuestions() {
        XCTAssertEqual(ReelSearch.queries(for: ["Recettes de crêpes ?"]).map(\.text), ["Recettes de crêpes ?"])
        XCTAssertEqual(
            ReelSearch.queries(for: ["Recettes de crêpes ?", "Donne plus de détails"]).map(\.text),
            ["Donne plus de détails", "Recettes de crêpes ?\nDonne plus de détails"]
        )

        let index = ReelIndex(folder: "/x", model: "bge-m3", notes: [
            note("a.md", "Crêpes", "Farine de riz et trois œufs.", link: nil, vector: [1, 0, 0]),
            note("b.md", "Yoga", "Étirements du matin.", link: nil, vector: [0, 1, 0]),
        ])
        // Relance vague : seule la question jointe à la précédente désigne une note.
        var queries = ReelSearch.queries(for: ["Recettes de crêpes ?", "Donne plus de détails"])
        queries[0].vector = [0.3, 0.3, 0.9]
        queries[1].vector = [0.8, 0.2, 0.5]
        XCTAssertEqual(ReelSearch.hits(for: queries, in: index).first?.title, "Crêpes")
        // Changement de sujet : la question seule l’emporte.
        queries = ReelSearch.queries(for: ["Recettes de crêpes ?", "Du yoga ?"])
        queries[0].vector = [0, 1, 0]
        queries[1].vector = [0.7, 0.7, 0]
        XCTAssertEqual(ReelSearch.hits(for: queries, in: index).first?.title, "Yoga")
    }

    func testCitations() {
        XCTAssertEqual(ReelCitations.tags(in: "Pliez en trois [R2], puis [R1, R3]. Encore [R2]."), ["R2", "R1", "R3"])
        XCTAssertEqual(ReelCitations.tags(in: "Selon R4, trois œufs (R5)."), ["R4", "R5"])
        XCTAssertEqual(ReelCitations.clean("Trois œufs [R1](https://www.instagram.com/reel/FAUX/).", known: ["R1"]), "Trois œufs [R1].")
        XCTAssertEqual(
            ReelCitations.clean("Farine de riz [R1, R9] et œufs [R12]. Voir https://www.instagram.com/reel/FAUX/ ou [ici](https://instagram.com/x).", known: ["R1"]),
            "Farine de riz [R1] et œufs. Voir ou ici."
        )
    }

    func testOnlyCitedNotesAreKept() {
        var message = ChatMessage(role: .assistant, content: "Trois œufs [R2].")
        let consulted = [
            Source(tag: "R1", title: "Yoga", score: 0.28), Source(tag: "R2", title: "Crêpes", score: 0.7), Source(tag: "D1", title: "menu.pdf"),
        ]
        message.sources = consulted
        message.keepCitedReels()
        XCTAssertEqual(message.sources.map(\.tag), ["R2", "D1"])

        message.sources = consulted
        message.content = "Il faut trois œufs."
        message.keepCitedReels()
        XCTAssertEqual(message.sources.map(\.tag), ["R2", "D1"], "rien de cité : restent les notes qui parlent du sujet")
    }
}

/// Dossier de notes inventées, et index réel sur le disque.
@MainActor
final class ReelLibraryTests: XCTestCase {
    private var folder: URL!
    private var directory: URL!

    override func setUp() async throws {
        AppDefaults.register()
        directory = FileManager.default.temporaryDirectory.appending(path: "ReelTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        folder = directory.appending(path: "Mes réels", directoryHint: .isDirectory)
        for name in ["", "Cuisine", ".obsidian"] {
            try FileManager.default.createDirectory(at: folder.appending(path: name), withIntermediateDirectories: true)
        }
        try write("Cuisine/crepes.md", "---\nurl: https://www.instagram.com/reel/AAA/\n---\n# Crêpes sans gluten\nFarine de riz et trois œufs.")
        try write("yoga.md", "# Yoga du matin\nhttps://www.instagram.com/reel/BBB/\nCinq postures pour le dos.")
        try write("sans-lien.md", "# Idée de vidéo\nParler du compost.")
        try write(".obsidian/modele.md", "# Modèle")
        try write("photo.png", "pas une note")
    }

    override func tearDown() async throws {
        for key in [SettingsKey.reelsFolder, SettingsKey.reelsThinking, SettingsKey.serverURL, SettingsKey.defaultModel] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        try? FileManager.default.removeItem(at: directory)
    }

    private func write(_ path: String, _ text: String) throws {
        try text.write(to: folder.appending(path: path), atomically: true, encoding: .utf8)
    }

    /// Contenu et date de chaque fichier du dossier.
    private func snapshot() throws -> [String: String] {
        let paths = try FileManager.default.subpathsOfDirectory(atPath: folder.path(percentEncoded: false))
        return try paths.reduce(into: [:]) { result, path in
            let url = folder.appending(path: path)
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
            result[path] = "\(attributes[.modificationDate] ?? "") \((try? Data(contentsOf: url).base64EncodedString()) ?? "dossier")"
        }
    }

    /// Vecteurs jouets : un texte ressemble à un autre quand ils partagent des mots.
    nonisolated private static func vector(_ text: String) -> [Float] {
        var values = [Float](repeating: 0.01, count: 64)
        for term in DocumentService.terms(text) {
            values[term.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } % 64] += 1
        }
        return values
    }

    nonisolated private static func query(_ text: String) -> ReelSearch.Query { .init(text: text, vector: vector(text)) }

    func testIndexingReadsOnlyWhatChangedAndNeverTouchesTheNotes() async throws {
        let before = try snapshot()
        var embedded = 0
        let embed: @MainActor ([String]) async throws -> [[Float]] = { texts in
            embedded += texts.count
            return texts.map(Self.vector)
        }
        let library = ReelLibrary(url: directory.appending(path: "reels.index"))
        library.setFolder(folder)
        library.startUpdate(model: "bge-m3", embed: embed)
        try await library.waitForUpdate {}
        XCTAssertEqual(library.noteCount, 3, "ni dossier caché, ni image")
        XCTAssertEqual(embedded, 3)
        XCTAssertEqual(try snapshot(), before, "aucune note modifiée, créée ou supprimée")

        // Relancée, l’app retrouve son index : rien à relire.
        await library.finishWriting()
        let reopened = ReelLibrary(url: directory.appending(path: "reels.index"))
        reopened.startUpdate(model: "bge-m3", embed: embed)
        try await reopened.waitForUpdate {}
        XCTAssertEqual(embedded, 3)

        // Une note modifiée, une nouvelle, une retirée par l’utilisateur.
        try write("yoga.md", "# Yoga du soir\nhttps://www.instagram.com/reel/BBB/\nRespiration lente avant de dormir.")
        try write("velo.md", "# Vélo\nhttps://www.instagram.com/reel/CCC/\nRégler la selle.")
        try FileManager.default.removeItem(at: folder.appending(path: "sans-lien.md"))
        reopened.startUpdate(model: "bge-m3", embed: embed)
        try await reopened.waitForUpdate {}
        XCTAssertEqual(embedded, 5)
        XCTAssertEqual(reopened.noteCount, 3)
        let hits = await reopened.search([Self.query("respiration avant de dormir")])
        XCTAssertEqual(hits.first?.title, "Yoga du soir")
    }

    func testForgettingTheFolderDuringIndexingLeavesNothingInTheApp() async throws {
        let before = try snapshot()
        let index = directory.appending(path: "reels.index")
        let library = ReelLibrary(url: index)
        library.setFolder(folder)
        library.startUpdate(model: "bge-m3") { texts in
            try? await Task.sleep(for: .milliseconds(200))
            return texts.map(Self.vector)
        }
        try await Task.sleep(for: .milliseconds(80))
        library.setFolder(nil)
        try await Task.sleep(for: .milliseconds(400))
        await library.finishWriting()

        XCTAssertFalse(FileManager.default.fileExists(atPath: index.path(percentEncoded: false)))
        XCTAssertNil(library.noteCount)
        let hits = await library.search([Self.query("crêpes")])
        XCTAssertTrue(hits.isEmpty)
        XCTAssertEqual(try snapshot(), before)
    }

    func testFolderProblemsAreExplained() async throws {
        let library = ReelLibrary(url: directory.appending(path: "reels.index"))
        library.setFolder(directory.appending(path: "absent"))
        library.startUpdate(model: "bge-m3") { $0.map { _ in [1] } }
        do {
            try await library.waitForUpdate {}
            XCTFail("le dossier n’existe pas")
        } catch {
            guard case .folderMissing = error as? ReelError else { return XCTFail("\(error)") }
        }
    }

    func testTextRefusedByOllamaDoesNotBlockTheIndex() async throws {
        let library = ReelLibrary(url: directory.appending(path: "reels.index"))
        library.setFolder(folder)
        library.startUpdate(model: "bge-m3") { texts in
            if texts.contains(where: { $0.contains("compost") }) { throw OllamaError.server("unsupported value: NaN") }
            return texts.map(Self.vector)
        }
        try await library.waitForUpdate {}
        XCTAssertEqual(library.noteCount, 3)
        let hits = await library.search([Self.query("compost")])
        XCTAssertTrue(hits.contains { $0.title == "Idée de vidéo" }, "encore trouvée par ses mots")
    }

    // MARK: - De la question à la réponse

    private func makeStore(models: [String] = ["qwen3:8b", "bge-m3:latest", "qwen3.5:9b"]) -> ChatStore {
        let store = ChatStore(directory: directory)
        store.models = models.map { OllamaModel(name: $0, size: 1_000_000, digest: nil, details: nil) }
        store.connection = .connected
        store.draftModel = "qwen3:8b"
        store.reels.setFolder(folder)
        store.draftUsesReels = true
        return store
    }

    private func startStub(answer: String) {
        StubOllama.start(["/api/ps": #"{"models":[]}"#]) { path, body in
            switch path {
            case "/api/embed":
                let vectors = (body["input"] as? [String] ?? []).map(Self.vector)
                return try? String(decoding: JSONEncoder().encode(["embeddings": vectors]), as: UTF8.self)
            case "/api/chat":
                let message = ["role": "assistant", "content": body["stream"] as? Bool == true ? answer : "Crêpes"]
                let reply: [String: Any] = ["message": message, "done": true]
                return try? String(decoding: JSONSerialization.data(withJSONObject: reply), as: UTF8.self) + "\n"
            default:
                return nil
            }
        }
    }

    /// Attend une erreur, ou la réponse puis le titre qui la suit (« Crêpes » chez le faux serveur).
    private func waitForReply(_ store: ChatStore) async throws {
        for _ in 0..<200 {
            if !store.isGenerating, let conversation = store.conversations.first,
               conversation.title == "Crêpes" || conversation.messages.last?.errorText != nil { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("pas de réponse")
    }

    func testAnswerComesFromTheNotesWithTheInstagramLink() async throws {
        startStub(answer: "De la farine de riz et trois œufs [R1]. Voir https://www.instagram.com/reel/INVENTE/ [R7]")
        let store = makeStore()

        store.send("Quelle farine pour les crêpes sans gluten ?")
        try await waitForReply(store)

        let reply = try XCTUnwrap(store.conversations.first?.messages.last)
        XCTAssertNil(reply.errorText)
        XCTAssertEqual(reply.content, "De la farine de riz et trois œufs [R1]. Voir")
        XCTAssertEqual(reply.sources.map(\.tag), ["R1"])
        XCTAssertEqual(reply.sources.first?.title, "Crêpes sans gluten")
        XCTAssertEqual(reply.sources.first?.url, "https://www.instagram.com/reel/AAA/")
        XCTAssertEqual(reply.model, "qwen3.5:9b")

        let chat = try XCTUnwrap(StubOllama.calls(to: "/api/chat").first)
        XCTAssertEqual(chat.body["model"] as? String, "qwen3.5:9b")
        XCTAssertNil(chat.body["tools"], "pas de recherche web")
        XCTAssertEqual((chat.body["options"] as? [String: Any])?["temperature"] as? Double, ReelLibrary.temperature)
        let prompt = (chat.body["messages"] as? [[String: Any]] ?? []).compactMap { $0["content"] as? String }.joined(separator: "\n")
        XCTAssertTrue(prompt.contains("Réponds en français"))
        XCTAssertTrue(prompt.contains("Farine de riz et trois œufs."))
        XCTAssertFalse(prompt.contains("instagram.com"))
        XCTAssertEqual(Set(StubOllama.calls(to: "/api/embed").compactMap { $0.body["model"] as? String }), ["bge-m3:latest"])
        XCTAssertEqual(Set(StubOllama.calls.map(\.host)), ["localhost"], "rien ne sort du Mac")
        XCTAssertEqual(store.conversations.first?.model, "qwen3:8b", "le modèle habituel ne change pas")
    }

    func testDownloadMessageWarnsWhenTheMacIsTooSmall() {
        let gigabyte: Int64 = 1 << 30
        let both = [ReelLibrary.indexModel, ReelLibrary.answerModel]
        XCTAssertTrue(ChatStore.downloadMessage(for: both, installedMemory: 8 * gigabyte).contains("trop gros pour la mémoire de ce Mac"))
        XCTAssertFalse(ChatStore.downloadMessage(for: both, installedMemory: 16 * gigabyte).contains("trop gros"))
        XCTAssertFalse(ChatStore.downloadMessage(for: [ReelLibrary.indexModel], installedMemory: 8 * gigabyte).contains("trop gros"))
    }

    func testNothingIsSentWhenOllamaRunsElsewhere() async throws {
        startStub(answer: "…")
        let store = makeStore()
        UserDefaults.standard.set("http://192.168.1.20:11434", forKey: SettingsKey.serverURL)
        XCTAssertEqual(store.reelsProblem, .notLocal("http://192.168.1.20:11434"))

        store.send("Quelle farine pour les crêpes ?")
        try await waitForReply(store)

        XCTAssertTrue(StubOllama.calls(to: "/api/chat").isEmpty)
        XCTAssertTrue(StubOllama.calls(to: "/api/embed").isEmpty)
        XCTAssertTrue(store.conversations.first?.messages.last?.errorText?.contains("ne quittent pas ce Mac") ?? false)
    }

    /// Le mode coupé, la conversation garde les réponses tirées des notes : elles ne partent pas non plus.
    func testPassagesAlreadyQuotedNeverReachACloudModel() async throws {
        startStub(answer: "De la farine de riz [R1].")
        let store = makeStore()
        store.send("Quelle farine pour les crêpes ?")
        try await waitForReply(store)
        store.setUsesReels(false)
        store.models.append(OllamaModel(name: "gpt-oss:120b-cloud", size: 1, digest: nil, details: nil))
        store.models.append(OllamaModel(name: "copie", size: 1, digest: nil, details: nil, remoteHost: "https://ollama.com:443"))

        for model in ["gpt-oss:120b-cloud", "copie"] {
            store.selectModel(model)
            store.send("Et pour douze personnes ?")
            XCTAssertFalse(store.isGenerating)
            XCTAssertTrue(store.conversations.first?.messages.last?.errorText?.contains("ne quittent pas ce Mac") ?? false)
        }
        XCTAssertEqual(StubOllama.calls(to: "/api/chat").filter { $0.body["model"] as? String != "qwen3.5:9b" }.count, 0)

        XCTAssertNil(store.leakProblem(for: Conversation(title: "Autre", model: "copie"), model: "copie"), "les autres conversations restent libres")
    }

    /// La réflexion ralentit beaucoup qwen3.5:9b : ce mode a son propre réglage, coupé au départ.
    func testThinkingHasItsOwnSettingInThisMode() async throws {
        startStub(answer: "De la farine de riz [R1].")
        let store = makeStore()
        store.draftThinking = .on
        XCTAssertEqual(store.currentThinking, .off)

        store.send("Quelle farine pour les crêpes ?")
        try await waitForReply(store)
        XCTAssertEqual(StubOllama.calls(to: "/api/chat").first?.body["think"] as? Bool, false)

        store.setThinking(.on)
        XCTAssertEqual(store.currentThinking, .on)
        XCTAssertEqual(ChatStore(directory: directory).reelsThinking, .on, "retenu au prochain lancement")
        store.setThinking(.off)
        store.setUsesReels(false)
        XCTAssertEqual(store.currentThinking, .on, "hors de ce mode, la conversation garde le réglage habituel")
    }

    func testWebSearchIsCutAndCloudModelsAreRefused() {
        let store = makeStore(models: ["bge-m3:latest", "qwen3.5:9b-cloud"])
        XCTAssertEqual(store.missingReelModels, ["qwen3.5:9b"], "un modèle « cloud » n’est pas local")

        var conversation = Conversation(title: "Test", model: "qwen3:8b", webSearch: true, usesReels: true)
        XCTAssertFalse(store.usesWebSearch(conversation))
        var reply = ChatMessage(role: .assistant, content: "Farine de riz [R1].")
        reply.steps = [ToolStep(kind: .reels, detail: "1 note de réels consultée", resultCount: 1)]
        conversation.messages = [reply]
        conversation.usesReels = false
        XCTAssertFalse(store.usesWebSearch(conversation), "cette conversation contient déjà des extraits")
        conversation.messages = []
        XCTAssertTrue(store.usesWebSearch(conversation))
    }
}
