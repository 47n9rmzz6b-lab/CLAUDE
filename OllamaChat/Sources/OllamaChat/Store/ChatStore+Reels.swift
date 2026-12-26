import AppKit
import Foundation

/// Mode « Mes réels » : les réponses s’appuient sur les notes du dossier de l’utilisateur, sans quitter le Mac.
extension ChatStore {
    // MARK: - Mode

    func usesReels(_ conversation: Conversation?) -> Bool { conversation?.usesReels ?? draftUsesReels }

    var currentUsesReels: Bool { usesReels(selectedConversation) }

    /// Recherche web coupée tant que des notes de réels sont en jeu : le modèle pourrait en recopier
    /// des passages dans ses requêtes. Une conversation qui en a consulté reste donc hors ligne.
    func mustStayLocal(_ conversation: Conversation?) -> Bool {
        usesReels(conversation) || conversation?.messages.contains(where: \.consultedReels) == true
    }

    func usesWebSearch(_ conversation: Conversation?) -> Bool {
        (conversation?.webSearch ?? draftWebSearch) && !mustStayLocal(conversation)
    }

    /// Ce qui ferait sortir du Mac des passages de réels repris dans la conversation, ou `nil`.
    func leakProblem(for conversation: Conversation, model: String) -> ReelError? {
        guard mustStayLocal(conversation) else { return nil }
        if !ollamaRunsOnThisMac { return .notLocal(serverAddress) }
        let runsInCloud = models.first { $0.name == model }?.runsInCloud ?? model.hasSuffix("cloud")
        return runsInCloud ? .cloudModel(model) : nil
    }

    /// Modèle qui répond : qwen3.5:9b pour les réels, sinon celui de la conversation.
    func answeringModel(for conversation: Conversation?) -> String {
        guard usesReels(conversation) else { return conversation?.model ?? draftModel }
        return installedModel(ReelLibrary.answerModel) ?? ReelLibrary.answerModel
    }

    func thinking(for conversation: Conversation?) -> ThinkingSetting {
        usesReels(conversation) ? reelsThinking : conversation?.thinking ?? draftThinking
    }

    func setUsesReels(_ enabled: Bool) {
        // Premier usage : on demande où sont les notes.
        if enabled, reels.folder == nil, !chooseReelsFolder() { return }
        if selectedConversation == nil {
            draftUsesReels = enabled
        } else {
            updateSelected { $0.usesReels = enabled }
        }
        refreshReels()
    }

    // MARK: - Modèles

    /// Nom complet d’un modèle installé sur ce Mac (« bge-m3 » : « bge-m3:latest »), ou `nil`.
    func installedModel(_ wanted: String) -> String? {
        let local = models.filter { !$0.runsInCloud }.map(\.name)
        return local.first { $0 == wanted || $0 == wanted + ":latest" }
            ?? local.first { $0.hasPrefix(wanted + "-") || $0.hasPrefix(wanted + ":") }
    }

    var missingReelModels: [String] {
        [ReelLibrary.indexModel, ReelLibrary.answerModel].filter { installedModel($0) == nil }
    }

    /// Ce qu’il reste à télécharger, et un avertissement si le modèle qui répond est trop gros pour ce Mac.
    static func downloadMessage(for names: [String], installedMemory: Int64 = MacMemory.installed) -> String {
        let list = names.map { "\($0) (\(ReelLibrary.downloadSizes[$0] ?? ""))" }.joined(separator: " et ")
        let message = "Pour interroger vos réels sur ce Mac, il faut encore télécharger \(list)."
        guard names.contains(ReelLibrary.answerModel),
              MacMemory.isTooLarge(ReelLibrary.answerModelMemory, installed: installedMemory) else { return message }
        return message + " Attention : \(ReelLibrary.answerModel) est trop gros pour la mémoire de ce Mac "
            + "(\(MacMemory.text(installed: installedMemory))). Il risque d’être très lent et de ralentir vos autres apps."
    }

    /// Ce qui empêche encore d’interroger les réels, ou `nil` si tout est prêt.
    var reelsProblem: ReelError? {
        if !ollamaRunsOnThisMac { return .notLocal(serverAddress) }
        if reels.folder == nil { return .noFolder }
        if !missingReelModels.isEmpty { return .missingModels(missingReelModels) }
        return nil
    }

    // MARK: - Dossier

    /// Demande le dossier des notes. Renvoie `false` si l’utilisateur annule.
    @discardableResult
    func chooseReelsFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.title = "Dossier de vos réels"
        panel.message = "Choisissez le dossier « Mes réels ». Vos notes seront lues, jamais modifiées."
        panel.prompt = "Choisir"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = reels.folder ?? Self.usualReelsFolder
        guard panel.runModal() == .OK, let folder = panel.url else { return false }
        reels.setFolder(folder)
        refreshReels()
        return true
    }

    /// « Mes réels » dans Téléchargements, sinon Téléchargements.
    private static var usualReelsFolder: URL? {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard let folder = downloads?.appending(path: "Mes réels", directoryHint: .isDirectory),
              FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) else { return downloads }
        return folder
    }

    /// Met l’index à jour en arrière-plan, quand le mode est activé et que tout est prêt.
    func refreshReels() {
        guard currentUsesReels, ollamaRunsOnThisMac, reels.folder != nil else { return }
        startReelsUpdate()
    }

    /// Relit le dossier. Ne charge bge-m3 que s’il y a des notes nouvelles ou modifiées.
    func startReelsUpdate() {
        guard let model = installedModel(ReelLibrary.indexModel), let client = try? makeClient() else { return }
        reels.startUpdate(model: model) { try await client.embed(model: model, inputs: $0) }
    }

    // MARK: - Réponse

    /// Cherche les notes utiles à la question et renvoie leurs extraits pour le modèle.
    func reelContext(for request: ReplyRequest, conversationID: UUID, messageID: UUID) async throws -> String {
        if let reelsProblem { throw reelsProblem }
        guard let model = installedModel(ReelLibrary.indexModel) else { throw ReelError.missingModels(missingReelModels) }
        let client = try makeClient()
        let title = "Recherche dans vos réels"
        let stepID = addStep(.reels, detail: title, in: conversationID, messageID: messageID)

        startReelsUpdate()
        try await reels.waitForUpdate {
            guard case .indexing(let done, let total) = reels.status else { return }
            updateStep(stepID, detail: "Indexation de vos réels : \(done) sur \(total)", in: conversationID, messageID: messageID)
        }
        updateStep(stepID, detail: title, in: conversationID, messageID: messageID)

        // Si bge-m3 échoue sur cette question, la recherche se fait par les mots seulement.
        var queries = ReelSearch.queries(for: request.questions)
        let vectors = (try? await client.embed(model: model, inputs: queries.map(\.text))) ?? []
        try Task.checkCancellation()
        let byMeaning = vectors.count == queries.count
        if byMeaning { for index in queries.indices { queries[index].vector = vectors[index] } }
        let hits = await reels.search(queries)
        updateMessage(messageID, in: conversationID) { message in
            message.sources = hits.map { hit in
                Source(
                    tag: hit.tag, title: hit.title, url: hit.link,
                    detail: hit.link.map(InstagramLink.short) ?? "pas de lien Instagram dans cette note",
                    score: hit.score
                )
            } + message.sources
        }
        let plural = hits.count > 1 ? "s" : ""
        let summary = "\(hits.count) note\(plural) de réels consultée\(plural)" + (byMeaning ? "" : " (par mots-clés)")
        finishStep(
            stepID, detail: hits.isEmpty ? "Aucune note trouvée" : summary,
            count: hits.count, in: conversationID, messageID: messageID
        )
        return ReelSearch.format(hits, total: reels.noteCount ?? 0)
    }

    private func updateStep(_ id: UUID, detail: String, in conversationID: UUID, messageID: UUID) {
        updateMessage(messageID, in: conversationID) { message in
            guard let index = message.steps.firstIndex(where: { $0.id == id }) else { return }
            message.steps[index].detail = detail
        }
    }
}

extension ChatMessage {
    /// Des notes de réels ont été données au modèle pour cette réponse.
    var consultedReels: Bool { steps.contains { $0.kind == .reels && ($0.resultCount ?? 0) > 0 } }

    /// Repères des notes citées dans la réponse, par leur repère ou par leur titre.
    var citedReels: [String] {
        let reels = sources.filter { $0.tag.hasPrefix("R") }
        guard !reels.isEmpty else { return [] }
        let answer = ThinkingParser.split(content).answer
        let tags = ReelCitations.tags(in: answer)
        let titles = ReelCitations.titles(reels.map(\.title), in: answer)
        return reels.filter { tags.contains($0.tag) || titles.contains($0.title) }.map(\.tag)
    }

    /// Garde les notes citées dans la réponse et retire les repères ou liens que le modèle aurait inventés.
    /// S’il n’a rien cité, restent celles qui parlent clairement du sujet.
    mutating func keepCitedReels() {
        content = ReelCitations.clean(content, known: Set(sources.map(\.tag)))
        let cited = citedReels
        sources.removeAll { source in
            guard source.tag.hasPrefix("R") else { return false }
            return cited.isEmpty ? (source.score ?? 0) < ReelSearch.clearMatch : !cited.contains(source.tag)
        }
    }
}
