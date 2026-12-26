import Foundation

/// Note de réel Instagram, lue dans le dossier de l’utilisateur (Markdown exporté pour Obsidian).
struct ReelNote: Equatable {
    /// Partie de la note qui parle d’un seul réel. Il n’y en a qu’une, sauf si la note en regroupe plusieurs.
    struct Section: Equatable {
        var title: String?
        var text: String
        var link: String?
    }

    var title: String
    /// Propriétés utiles de l’en-tête (« auteur : @compte », « tags : cuisine »), pour la recherche et le modèle.
    var details: [String]
    var sections: [Section]
}

/// Liens Instagram.
enum InstagramLink {
    /// Réel, publication ou lien de partage. Un simple profil ou une page de musique ne comptent pas.
    static let pattern = #"(?:https?://)?(?:www\.|m\.)?(?:instagram\.com|instagr\.am)/(?:[A-Za-z0-9_.]+/)?(?:reels?/(?!audio/)|p/|tv/|share/)[A-Za-z0-9_/\-]*[A-Za-z0-9_\-]/?"#
    private static let regex = NSRegularExpression(constant: pattern)

    /// Liens distincts du texte, dans l’ordre, sans leurs paramètres de suivi (« ?igsh=… »).
    static func all(in text: String) -> [String] {
        var links: [String] = []
        for match in text.matches(ofRegex: regex) {
            let link = match.contains("://") ? match : "https://" + match
            if !links.contains(where: { identity($0) == identity(link) }) { links.append(link) }
        }
        return links
    }

    /// Code du réel : deux adresses du même réel ne diffèrent parfois que par le compte ou la barre finale.
    static func identity(_ link: String) -> String {
        link.split(separator: "/").last.map(String.init) ?? link
    }

    /// « instagram.com/reel/ABC », pour l’affichage.
    static func short(_ link: String) -> String {
        var text = link
        for prefix in ["https://", "http://", "www."] where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }
}

/// Lit une note, quelle que soit la façon dont elle a été exportée : avec ou sans propriétés Obsidian,
/// lien Instagram dans l’en-tête, dans le texte ou sous un titre.
enum ReelNoteParser {
    private struct Property {
        var key: String
        var values: [String]
        /// Liste de mots-clés sur une ligne, texte sur plusieurs lignes.
        var text: String { values.joined(separator: values.contains { $0.count > 60 } ? "\n" : ", ") }
    }

    private static let titleKeys: Set<String> = ["title", "titre"]
    private static let codeKeys: Set<String> = ["shortcode", "short_code"]
    /// Propriétés sans intérêt pour répondre à une question.
    private static let ignoredKeys: Set<String> = ["id", "cssclass", "cssclasses", "alias", "aliases", "position", "publish"]
    /// Titres de rubriques, qui ne disent pas de quoi parle la note.
    private static let genericHeadings: Set<String> = [
        "légende", "description", "transcription", "texte", "contenu", "résumé", "notes", "note", "lien", "liens",
        "réel", "reel", "commentaires", "métadonnées", "caption", "transcript", "summary", "content", "link", "metadata",
    ]
    /// Au-delà, une propriété est un vrai texte (légende, transcription) et rejoint celui de la note.
    private static let longValue = 200

    static func parse(_ content: String, fileName: String) -> ReelNote {
        let lines = content
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
        let (properties, text) = splitProperties(lines)
        var body = text

        // Titre : propriété, sinon grand titre s’il est seul et parle du sujet, sinon nom du fichier.
        var title = properties.first { titleKeys.contains($0.key) }.map { plainText($0.text) } ?? ""
        let headings = body.indices.filter { body[$0].hasPrefix("# ") }
        if headings.count == 1, let line = headings.first {
            let heading = plainText(body[line])
            if title.isEmpty, !genericHeadings.contains(heading.lowercased()) { title = heading }
            if heading == title, InstagramLink.all(in: body[line]).isEmpty { body.remove(at: line) }
        }

        var details: [String] = []
        for property in properties where !titleKeys.contains(property.key) && !codeKeys.contains(property.key) && !ignoredKeys.contains(property.key) {
            let value = plainText(property.text)
            if value.isEmpty { continue }
            if value.count > longValue {
                body.append(contentsOf: ["", property.key, value])
            } else {
                details.append("\(property.key) : \(value)")
            }
        }

        let code = properties.first { codeKeys.contains($0.key) && !$0.text.isEmpty }?.text
        let headerLink = properties.flatMap { InstagramLink.all(in: $0.text) }.first
            ?? code.map { "https://www.instagram.com/reel/\($0)/" }
        let bodyLinks = InstagramLink.all(in: body.joined(separator: "\n"))
        let sections: [ReelNote.Section]
        if headerLink != nil || bodyLinks.count <= 1 {
            sections = [ReelNote.Section(text: plainText(body.joined(separator: "\n")), link: headerLink ?? bodyLinks.first)]
        } else {
            sections = split(body)
        }
        if title.isEmpty {
            title = (fileName as NSString).deletingPathExtension
            if sections.count == 1, isCode(title) { title = shortTitle(from: sections[0].text) ?? title }
        }
        return ReelNote(title: title, details: details, sections: sections)
    }

    /// Nom de fichier qui n’est qu’un code ou une date : le début du texte fait un titre plus parlant.
    private static func isCode(_ name: String) -> Bool {
        let hasWord = name.split { !$0.isLetter }.contains { $0.count >= 3 }
        return !hasWord || (name.contains { $0.isNumber } && !name.contains { $0.isWhitespace })
    }

    /// Première ligne du texte, raccourcie pour servir de titre.
    private static func shortTitle(from text: String) -> String? {
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t-*•")) }
        guard let line = lines.first(where: { !$0.isEmpty && !genericHeadings.contains($0.lowercased()) }) else { return nil }
        guard line.count > 60 else { return line }
        let words = line.prefix(60).split(separator: " ").dropLast()
        return (words.isEmpty ? String(line.prefix(60)) : words.joined(separator: " ")) + "…"
    }

    // MARK: - Propriétés

    /// Sépare les propriétés d’Obsidian (entre deux lignes « --- » en tête de note) du texte.
    private static func splitProperties(_ lines: [String]) -> (properties: [Property], body: [String]) {
        func isEnd(_ line: String) -> Bool { ["---", "..."].contains(line.trimmingCharacters(in: .whitespaces)) }
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: isEnd) else { return ([], lines) }

        var properties: [Property] = []
        for line in lines[1..<end] {
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty || line.hasPrefix("#") { continue }
            if text.hasPrefix("- "), !properties.isEmpty {
                // Suite d’une liste.
                properties[properties.count - 1].values.append(unquoted(String(text.dropFirst(2))))
            } else if line.first?.isWhitespace == true, !properties.isEmpty {
                // Suite d’un texte écrit sur plusieurs lignes.
                properties[properties.count - 1].values.append(text)
            } else if let colon = text.firstIndex(of: ":") {
                let key = text[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = text[text.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                properties.append(Property(key: unquoted(key), values: values(of: value)))
            }
        }
        return (properties, Array(lines[(end + 1)...]))
    }

    private static func values(of text: String) -> [String] {
        if text.isEmpty || ["|", ">", "|-", ">-"].contains(text) { return [] }
        if text.hasPrefix("["), !text.hasPrefix("[["), text.hasSuffix("]") {
            return text.dropFirst().dropLast().split(separator: ",")
                .map { unquoted($0.trimmingCharacters(in: .whitespaces)) }
        }
        return [unquoted(text)]
    }

    private static func unquoted(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2, let first = text.first, first == text.last, first == "\"" || first == "'" else { return text }
        return String(text.dropFirst().dropLast())
    }

    // MARK: - Note qui regroupe plusieurs réels

    /// Chaque nouveau lien ouvre une partie, à partir du titre qui l’annonce ; ce qui suit lui appartient.
    /// Sans titres, une note qui finit par un lien seul place le texte de chaque réel avant son lien.
    private static func split(_ lines: [String]) -> [ReelNote.Section] {
        let lastLine = lines.last { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        let textComesFirst = !InstagramLink.all(in: lastLine).isEmpty && plainText(lastLine).isEmpty
        var starts: [(line: Int, link: String)] = []
        var previousLinkLine = -1
        for (number, line) in lines.enumerated() {
            for link in InstagramLink.all(in: line)
            where !starts.contains(where: { InstagramLink.identity($0.link) == InstagramLink.identity(link) }) {
                let start = starts.isEmpty ? 0 : heading(before: number, after: previousLinkLine, in: lines)
                    ?? (textComesFirst ? min(previousLinkLine + 1, number) : number)
                starts.append((start, link))
                previousLinkLine = number
            }
        }
        return starts.enumerated().compactMap { position, start in
            let end = position + 1 < starts.count ? starts[position + 1].line : lines.count
            // Plusieurs liens sur une même ligne : elle vaut pour chacun d’eux.
            let part = lines[start.line..<max(end, start.line + 1)]
            let text = plainText(part.joined(separator: "\n"))
            let title = part.first { headingLevel($0) != nil }.map(plainText) ?? shortTitle(from: text)
            return text.isEmpty ? nil : ReelNote.Section(title: title, text: text, link: start.link)
        }
    }

    /// Titre le plus important entre le lien précédent et celui-ci.
    private static func heading(before number: Int, after previous: Int, in lines: [String]) -> Int? {
        var best: (line: Int, level: Int)?
        for line in (previous + 1)..<max(number, previous + 1) {
            guard let level = headingLevel(lines[line]) else { continue }
            if best == nil || level <= best!.level { best = (line, level) }
        }
        return best?.line
    }

    private static func headingLevel(_ line: String) -> Int? {
        let level = line.prefix { $0 == "#" }.count
        guard (1...6).contains(level), line.dropFirst(level).first == " " else { return nil }
        return level
    }

    // MARK: - Texte lisible

    /// Texte sans la syntaxe d’Obsidian ni liens : le modèle n’en voit aucun, il ne peut donc pas en
    /// déformer un. Il reste le nom du compte (« @compte ») ou du site, qui peuvent servir de réponse.
    static func plainText(_ markdown: String) -> String {
        var text = markdown
        for (regex, replacement) in replacements { text = text.replacing(regex: regex, with: replacement) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let replacements = patterns.map { (NSRegularExpression(constant: $0.0), $0.1) }

    private static let patterns: [(String, String)] = [
        // Commentaires et blocs de requêtes.
        (#"(?s)%%.*?%%|<!--.*?-->"#, ""),
        (#"(?ms)^```(?:dataview|dataviewjs|button|tracker)\b.*?^```[ \t]*$"#, ""),
        (#"(?m)^```.*$"#, ""),
        // Images et fichiers insérés, puis liens internes et externes réduits à leur texte.
        (#"!\[\[[^\]]*\]\]|!\[[^\]]*\]\([^)]*\)"#, ""),
        (#"\[\[(?:[^\]|]*\|)?([^\]|]*)\]\]"#, "$1"),
        (#"\[([^\]]*)\]\([^)]*\)"#, "$1"),
        ("<?" + InstagramLink.pattern + #"(?:\?[^\s>)]*)?>?"#, ""),
        (#"<?(?:https?://)?(?:www\.)?instagram\.com/([A-Za-z0-9_.]+)/?(?:\?[^\s>)]*)?(?=[\s>)]|$)>?"#, "@$1"),
        (#"<?(?:https?://)?(?:www\.)?instagram\.com[^\s>)]*>?"#, ""),
        (#"<?https?://(?:www\.)?([^/\s>)]+)[^\s>)]*>?"#, "$1"),
        // Citations, encadrés, titres, cases à cocher, mise en valeur, repères de bloc.
        (#"(?m)^[ \t]*>[ \t]?(?:\[![^\]]*\][+-]?[ \t]*)?"#, ""),
        (#"(?m)^#{1,6}[ \t]+"#, ""),
        (#"(?m)^([ \t]*[-*] )\[[ xX]\] "#, "$1"),
        (#"\*\*|==|~~"#, ""),
        (#"(?m)[ \t]\^[\w-]+$"#, ""),
        // Lignes vidées de leur contenu.
        (#"(?m)^[ \t]*(?:[-*•]|-{3,}|\*{3,})?[ \t]*$"#, ""),
        (#"\n{3,}"#, "\n\n"),
    ]
}

extension NSRegularExpression {
    /// Expression écrite dans le code de l’app, sans distinction entre majuscules et minuscules.
    convenience init(constant pattern: String) {
        try! self.init(pattern: pattern, options: [.caseInsensitive])
    }
}

extension String {
    /// Textes trouvés par une expression régulière.
    func matches(ofRegex regex: NSRegularExpression) -> [String] {
        let text = self as NSString
        return regex.matches(in: self, range: NSRange(location: 0, length: text.length)).map { text.substring(with: $0.range) }
    }

    /// `replacement` peut reprendre un groupe de l’expression : « $1 » pour le premier.
    func replacing(regex: NSRegularExpression, with replacement: String) -> String {
        regex.stringByReplacingMatches(in: self, range: NSRange(location: 0, length: (self as NSString).length), withTemplate: replacement)
    }
}
