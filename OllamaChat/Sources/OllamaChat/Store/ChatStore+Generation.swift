import Foundation

/// Envoi des messages et génération des réponses.
extension ChatStore {
    // MARK: - Actions

    /// Envoie un message. `images` : pièces jointes à envoyer avec (par défaut, celles en attente).
    func send(_ rawText: String, images: [String]? = nil) {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        let images = images ?? pendingImages
        guard !text.isEmpty || !images.isEmpty, !isGenerating else { return }

        let conversationID: UUID
        if let selectedID, index(of: selectedID) != nil {
            conversationID = selectedID
        } else {
            var conversation = Conversation(
                title: Self.makeTitle(from: text.isEmpty ? "Image" : text),
                model: draftModel,
                profileID: draftProfileID,
                thinking: draftThinking,
                webSearch: draftWebSearch,
                usesReels: draftUsesReels
            )
            conversation.documents = draftDocuments
            draftDocuments = []
            conversations.insert(conversation, at: 0)
            selectionChangedWithKeyboard = false
            selectedID = conversation.id
            conversationID = conversation.id
        }
        guard let index = index(of: conversationID) else { return }
        let message = ChatMessage(role: .user, content: text, images: images)
        conversations[index].messages.append(message)
        conversations[index].updatedAt = Date()
        pendingImages.removeAll { images.contains($0) }
        handleMemoryCommand(in: text, conversationID: conversationID, messageID: message.id)
        save()
        generate(in: conversationID)
    }

    /// Question posée depuis la saisie rapide : une nouvelle conversation, sans les images, les documents
    /// ni le mode « Mes réels » préparés dans la fenêtre principale, qui restent pour la suivante.
    func quickAsk(_ text: String) {
        guard !isGenerating else { return }
        let documents = draftDocuments
        let usesReels = draftUsesReels
        draftDocuments = []
        draftUsesReels = false
        newConversation()
        send(text, images: [])
        draftDocuments = documents
        draftUsesReels = usesReels
    }

    func regenerate() {
        guard canRegenerate, let selectedID, let index = index(of: selectedID) else { return }
        conversations[index].messages.removeLast()
        generate(in: selectedID)
    }

    /// Demande au modèle de relire et vérifier sa dernière réponse.
    func verifyLastAnswer() {
        guard canRegenerate, let selectedID, let index = index(of: selectedID) else { return }
        conversations[index].messages.append(
            ChatMessage(role: .user, content: PromptBuilder.verificationRequest, kind: .verification)
        )
        conversations[index].updatedAt = Date()
        save()
        generate(in: selectedID)
    }

    func stopGeneration() {
        generationTask?.cancel()
    }

    // MARK: - Contexte

    /// Taille de contexte d’une conversation, ou de l’écran « Nouvelle conversation » (`nil` : valeur
    /// par défaut d’Ollama). C’est celle des réglages ; avec des documents, des réels ou la recherche web, elle
    /// s’agrandit seulement si l’ensemble n’y tient pas, car un grand contexte prend beaucoup de mémoire.
    /// `promptTokens` évite de refaire l’estimation quand l’appelant l’a déjà.
    func contextLength(for conversation: Conversation?, promptTokens: Int? = nil) -> Int? {
        let setting = UserDefaults.standard.integer(forKey: SettingsKey.contextLength)
        guard setting > 0 else { return nil }
        let model = answeringModel(for: conversation)
        let maximum = info(for: model).maxContextLength
        let webSearch = usesWebSearch(conversation)
        let documents = conversation?.documents ?? draftDocuments
        guard webSearch || usesReels(conversation) || documents.contains(where: { $0.status != .failed }) else {
            return ContextPlanner.length(setting: setting, modelMaximum: maximum)
        }
        var needed = promptTokens ?? estimatedPromptTokens(for: conversation)
        needed += ContextPlanner.replyReserve
        if info(for: model).supportsThinking, (conversation?.thinking ?? draftThinking) != .off {
            needed += ContextPlanner.thinkingReserve
        }
        if webSearch { needed += WebSearchService.tokenReserve(for: webSearchMode(for: model)) }
        return ContextPlanner.length(setting: setting, needed: needed, modelMaximum: maximum)
    }

    /// Nombre de jetons estimé de ce qui sera envoyé au modèle (hors réponse à venir).
    func estimatedPromptTokens(for conversation: Conversation?, draft: String = "") -> Int {
        let documents = conversation?.documents ?? draftDocuments
        let context = promptContext(
            profileID: conversation?.profileID ?? draftProfileID,
            webSearch: usesWebSearch(conversation),
            model: answeringModel(for: conversation),
            documents: documents,
            usesReels: usesReels(conversation)
        )
        var total = TokenEstimator.tokens(in: PromptBuilder.systemPrompt(context) ?? "")
        for message in conversation?.messages ?? [] {
            let content = message.role == .assistant ? ThinkingParser.split(message.content).answer : message.content
            total += TokenEstimator.tokens(in: content) + TokenEstimator.tokensPerMessage
            total += message.images.count * TokenEstimator.tokensPerImage
        }
        total += DocumentService.excerptBudgetTokens(for: documents)
        if usesReels(conversation) { total += TokenEstimator.tokens(forCharacterCount: ReelSearch.characterBudget) }
        total += TokenEstimator.tokens(in: draft)
        return total
    }

    // MARK: - Génération

    func generate(in conversationID: UUID) {
        guard let index = index(of: conversationID) else { return }
        let conversation = conversations[index]
        let model = answeringModel(for: conversation)
        let assistant = ChatMessage(role: .assistant, content: "", model: model)
        conversations[index].messages.append(assistant)
        let messageID = assistant.id

        guard !model.isEmpty else {
            updateMessage(messageID, in: conversationID) {
                $0.errorText = "Aucun modèle sélectionné. Choisissez-en un dans le menu sous la zone de saisie, ou téléchargez-en un depuis « Gérer les modèles »."
            }
            save()
            return
        }

        let client: OllamaClient
        do {
            if let problem = leakProblem(for: conversation, model: model) { throw problem }
            client = try makeClient()
        } catch {
            let text = describe(error)
            updateMessage(messageID, in: conversationID) { $0.errorText = text }
            save()
            return
        }

        let request = makeRequest(for: conversation)
        pauseMemoryExtraction()
        generatingID = conversationID
        generationTask = Task { [weak self] in
            let contextLength = await self?.streamReply(client: client, request: request, conversationID: conversationID, messageID: messageID)
            await self?.didFinishReply(in: conversationID, contextLength: contextLength)
        }
    }

    /// Tout ce qu’il faut pour interroger le modèle.
    struct ReplyRequest {
        var model: String
        var history: [OllamaClient.Message]
        var options: OllamaClient.Options?
        var think: OllamaClient.Think?
        var webSearch: WebSearchMode
        var documents: [DocumentRef]
        var usesReels: Bool
        /// Questions de l’utilisateur, dans l’ordre.
        var questions: [String]

        /// Celle à laquelle répondre, pour la recherche web préalable, les documents et les réels.
        var question: String { questions.last ?? "" }
    }

    func promptContext(profileID: String, webSearch: Bool, model: String, documents: [DocumentRef], usesReels: Bool = false) -> PromptContext {
        let defaults = UserDefaults.standard
        var context = PromptContext(profile: ResponseProfile.profile(id: profileID))
        context.aboutMe = defaults.string(forKey: SettingsKey.aboutMe) ?? ""
        context.responseStyle = defaults.string(forKey: SettingsKey.responseStyle) ?? ""
        context.memories = memoriesForPrompt()
        context.webSearch = webSearch ? webSearchMode(for: model) : .none
        context.documentNames = documents.filter { $0.status != .failed }.map(\.name)
        context.usesReels = usesReels
        return context
    }

    func makeRequest(for conversation: Conversation) -> ReplyRequest {
        let model = answeringModel(for: conversation)
        let modelInfo = info(for: model)
        // Les documents encore en lecture sont attendus au moment de la réponse (prepareContext).
        let documents = conversation.documents.filter { $0.status != .failed }
        let context = promptContext(
            profileID: conversation.profileID,
            webSearch: usesWebSearch(conversation),
            model: model,
            documents: documents,
            usesReels: conversation.usesReels
        )

        var history: [OllamaClient.Message] = []
        if let system = PromptBuilder.systemPrompt(context) {
            history.append(.init(role: Role.system.rawValue, content: system))
        }
        // Les images coûtent cher à chaque requête : seules les plus récentes sont renvoyées.
        var imageBudget = 4
        var messages: [OllamaClient.Message] = []
        for message in conversation.messages.reversed() {
            var content = message.role == .assistant ? ThinkingParser.split(message.content).answer : message.content
            // Les repères [R1]… d’une ancienne réponse ne désignent pas les notes de la nouvelle question.
            if message.role == .assistant, message.consultedReels { content = ReelCitations.clean(content, known: []) }
            // Une réponse vide (erreur, arrêt immédiat) n’apporte rien au modèle.
            if message.role == .assistant && content.isEmpty { continue }
            var images: [String]?
            if modelInfo.supportsVision, !message.images.isEmpty, imageBudget > 0 {
                let encoded = message.images.prefix(imageBudget).compactMap { AttachmentStore.shared.base64(for: $0) }
                imageBudget -= encoded.count
                images = encoded.isEmpty ? nil : encoded
            }
            messages.append(.init(role: message.role.rawValue, content: content, images: images))
        }
        history.append(contentsOf: messages.reversed())

        var options = OllamaClient.Options()
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: SettingsKey.useCustomTemperature) {
            options.temperature = defaults.double(forKey: SettingsKey.temperature)
        } else {
            // Pour restituer des notes, mieux vaut un modèle précis que créatif.
            options.temperature = context.profile.temperature ?? (conversation.usesReels ? ReelLibrary.temperature : nil)
        }
        options.numCtx = contextLength(for: conversation)

        return ReplyRequest(
            model: model,
            history: history,
            options: options.isEmpty ? nil : options,
            think: thinkParameter(for: model, setting: conversation.thinking),
            webSearch: context.webSearch,
            documents: documents,
            usesReels: conversation.usesReels,
            questions: conversation.messages.filter { $0.role == .user && $0.kind == .normal }.map(\.content)
        )
    }

    /// Valeur du paramètre `think` pour ce modèle, ou `nil` s’il ne sait pas raisonner.
    func thinkParameter(for model: String, setting: ThinkingSetting) -> OllamaClient.Think? {
        let modelInfo = info(for: model)
        guard modelInfo.supportsThinking else { return nil }
        if modelInfo.usesThinkingLevels {
            switch setting {
            case .low, .off: return .level("low")
            case .high: return .level("high")
            case .medium, .on: return .level("medium")
            }
        }
        return .enabled(setting != .off)
    }

    /// Diffuse la réponse du modèle dans le message `messageID`. Gère la réflexion, les outils
    /// de recherche web (plusieurs allers-retours) et les extraits de documents. Renvoie la taille
    /// de contexte utilisée : le titre reprend la même, sinon Ollama rechargerait le modèle.
    func streamReply(client: OllamaClient, request: ReplyRequest, conversationID: UUID, messageID: UUID) async -> Int? {
        var history = request.history
        var options = request.options
        do {
            history = try await prepareContext(history: history, request: request, conversationID: conversationID, messageID: messageID)
            if request.documents.contains(where: { $0.status == .indexing }), let conversation = conversation(conversationID) {
                // La taille des documents n’est connue que maintenant.
                options?.numCtx = contextLength(for: conversation)
            }

            let tools = request.webSearch == .tools ? WebSearchService.tools : nil
            var round = 0
            var thinkingStart: Date?
            var thinkingMeasured = false
            var modelIsLoaded = false

            while true {
                round += 1
                let offerTools = tools != nil && round <= WebSearchService.maxRounds
                var toolCalls: [ToolCall] = []
                var roundContent = ""
                let contentBefore = conversation(conversationID)?.messages.first { $0.id == messageID }?.content ?? ""

                for try await chunk in client.chat(
                    model: request.model,
                    messages: history,
                    options: options,
                    think: request.think,
                    tools: offerTools ? tools : nil
                ) {
                    if !modelIsLoaded {
                        // Premier fragment : le modèle vient d’être chargé, on affiche la mémoire qu’il occupe.
                        modelIsLoaded = true
                        Task { await refreshRunningModels() }
                    }
                    let thinking = chunk.message?.thinking ?? ""
                    let content = chunk.message?.content ?? ""
                    if !thinking.isEmpty, thinkingStart == nil { thinkingStart = Date() }
                    if !content.isEmpty, let start = thinkingStart, !thinkingMeasured {
                        thinkingMeasured = true
                        let seconds = Date().timeIntervalSince(start)
                        updateMessage(messageID, in: conversationID) { $0.thinkingSeconds = seconds }
                    }
                    if !thinking.isEmpty || !content.isEmpty {
                        roundContent += content
                        updateMessage(messageID, in: conversationID) { message in
                            message.thinking += thinking
                            message.content += content
                            // Réflexion écrite entre balises <think> dans le texte.
                            if message.thinkingSeconds == nil, message.content.contains("</think>"), let start = thinkingStart ?? Optional(message.createdAt) {
                                message.thinkingSeconds = Date().timeIntervalSince(start)
                            }
                        }
                    }
                    if let calls = chunk.message?.toolCalls { toolCalls.append(contentsOf: calls) }
                    if chunk.done == true, let tokens = chunk.evalCount, let duration = chunk.evalDuration {
                        updateMessage(messageID, in: conversationID) { message in
                            message.stats = GenerationStats(tokens: tokens, seconds: Double(duration) / 1_000_000_000)
                        }
                    }
                }

                guard !toolCalls.isEmpty, offerTools, !Task.isCancelled else {
                    // Fin normale sans aucun texte de réponse : on le dit, avec un bouton Réessayer.
                    if !Task.isCancelled, let message = conversation(conversationID)?.messages.first(where: { $0.id == messageID }),
                       ThinkingParser.split(message.content).answer.isEmpty {
                        let text = message.thinking.isEmpty && ThinkingParser.split(message.content).thinking.isEmpty
                            ? "Le modèle n’a rien répondu. Réessayez, ou choisissez un autre modèle."
                            : "Le modèle a réfléchi sans donner de réponse. Réessayez, ou choisissez un autre modèle."
                        updateMessage(messageID, in: conversationID) { $0.errorText = text }
                    }
                    break
                }
                // Le texte écrit avant un appel d’outil (« je vais chercher… ») n’est pas conservé.
                updateMessage(messageID, in: conversationID) { $0.content = contentBefore }
                history.append(.init(role: Role.assistant.rawValue, content: roundContent, toolCalls: toolCalls))
                for call in toolCalls {
                    let result = await runTool(call, conversationID: conversationID, messageID: messageID)
                    history.append(.init(role: "tool", content: result, toolName: call.function.name))
                }
            }
        } catch {
            if !Task.isCancelled, !(error is CancellationError) {
                let text = describe(error)
                updateMessage(messageID, in: conversationID) { $0.errorText = text }
            }
        }
        updateMessage(messageID, in: conversationID) { message in
            for index in message.steps.indices { message.steps[index].isRunning = false }
            if request.usesReels { message.keepCitedReels() }
        }
        return options?.numCtx
    }

    /// Fin d’une réponse : enregistrement, titre automatique, mémoire.
    func didFinishReply(in conversationID: UUID, contextLength: Int?) async {
        if let index = index(of: conversationID) {
            conversations[index].updatedAt = Date()
        }
        generatingID = nil
        generationTask = nil
        save()
        await afterReply(in: conversationID, contextLength: contextLength)
    }
}
