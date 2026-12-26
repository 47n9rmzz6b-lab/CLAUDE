import Foundation

/// Mémoire vive prise par les modèles : ce qui est chargé, le libérer, et prévoir ce qu’un modèle demandera.
extension ChatStore {
    // MARK: - Modèles chargés

    func refreshRunningModels() async {
        do {
            let running = try await makeClient().runningModels()
                .map { withRealSize($0) }
                .sorted { $0.size > $1.size }
            if runningModels != running { runningModels = running }
        } catch {
            // Vérification interrompue par une réponse : la liste précédente reste bonne.
            if !Task.isCancelled, !runningModels.isEmpty { runningModels = [] }
        }
    }

    /// Complète la taille annoncée par Ollama si les poids du modèle y manquent.
    private func withRealSize(_ running: RunningModel) -> RunningModel {
        guard (running.format ?? "gguf") == "gguf",
              let weights = models.first(where: { $0.name == running.name })?.size else { return running }
        var running = running
        running.size = info(for: running.name).occupiedMemory(
            reported: running.size, weights: weights, contextLength: running.contextLength
        )
        return running
    }

    func runningModel(_ name: String) -> RunningModel? {
        runningModels.first { $0.name == name }
    }

    /// Décharge des modèles. Ils se rechargeront d’eux-mêmes à la prochaine question.
    func unloadModels(_ names: [String]) async {
        guard !names.isEmpty, !isGenerating else { return }
        pauseMemoryExtraction()
        modelError = nil
        do {
            let client = try makeClient()
            for name in names { try await client.unload(name) }
        } catch {
            modelError = describe(error)
        }
        // Ollama répond avant d’avoir fini de libérer la mémoire : on suit la liste un instant.
        for _ in 0..<10 {
            await refreshRunningModels()
            guard runningModels.contains(where: { names.contains($0.name) }) else { return }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    func unloadAllModels() async {
        await unloadModels(runningModels.map(\.name))
    }

    // MARK: - Prévision

    /// Ollama tourne-t-il sur ce Mac ? Sinon, c’est la mémoire d’une autre machine qui compte.
    var ollamaRunsOnThisMac: Bool {
        guard let host = (try? makeClient())?.baseURL.host()?.lowercased() else { return false }
        return ["localhost", "127.0.0.1", "::1", "[::1]", "0.0.0.0"].contains(host)
    }

    /// Mémoire que demandera un modèle installé (estimation), avec la taille de contexte des réglages
    /// ou celle indiquée, sans dépasser celle qu’il accepte.
    func estimatedMemory(for name: String, contextLength: Int? = nil) -> Int64? {
        guard let weights = models.first(where: { $0.name == name })?.size, weights > 0 else { return nil }
        let info = info(for: name)
        let wanted = contextLength ?? UserDefaults.standard.integer(forKey: SettingsKey.contextLength)
        let length = wanted > 0 ? ContextPlanner.length(setting: wanted, modelMaximum: info.maxContextLength) : nil
        return info.memoryNeeded(weights: weights, contextLength: length)
    }

    /// Le modèle est trop gros pour la mémoire de ce Mac : il marchera mal et ralentira tout le reste.
    func isTooLarge(_ name: String) -> Bool {
        guard ollamaRunsOnThisMac, let needed = estimatedMemory(for: name) else { return false }
        return MacMemory.isTooLarge(needed)
    }

    /// Avertissement pendant un téléchargement, dès que la taille du modèle est connue.
    var pullIsTooLarge: Bool {
        guard let pull, pull.weights > 0, ollamaRunsOnThisMac else { return false }
        return MacMemory.isTooLarge(info(for: pull.model).memoryNeeded(weights: pull.weights, contextLength: nil))
    }
}
