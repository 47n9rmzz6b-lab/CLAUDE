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
    static let pattern = #"(?:https?://)?(?:www\.|m\.)?(?:instagram\.com|instagr\.am)/(?:[A-Za-z0-9_.]+/)?(?:reels?/(?!audio/)|p/|tv/|share/(?:(?:reels?|r|p)/)?)[A-Za-z0-9_\-]+/?"#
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
        /// Texte écrit sur plusieurs lignes (« description: | »), et non une liste de mots-clés.
        var isText = false
        var text: String { values.joined(separator: isText || values.contains { $0.count > 60 } ? "\n" : ", ") }
    }

    private static let titleKeys: Set<String> = ["title", "titre"]
    private static let codeKeys: Set<String> = ["shortcode", "short_code"]
    /// Propriétés sans intérêt pour répondre à une question.
    private static let ignoredKeys: Set<String> = [
        "id", "cssclass", "cssclasses", "alias", "aliases", "position", "publish",
        "thumbnail", "thumbnail_url", "miniature", "cover", "image", "banner", "icon",
    ]
    /// Propriétés ou rubriques qui contiennent le texte du réel.
    private static let captionKeys: Set<String> = [
        "légende", "legende", "caption", "description", "résumé", "resume", "summary", "texte", "text", "transcription", "transcript",
    ]
    /// Mots des titres de rubriques, qui ne disent pas de quoi parle la note.
    private static let rubrics = captionKeys.union([
        "titre", "title", "contenu", "content", "note", "notes", "lien", "liens", "link", "links", "source", "url", "tags",
        "commentaire", "commentaires", "comments", "métadonnées", "metadata", "infos", "informations", "détails", "details",
    ])
    private static let smallWords: Set<String> = [
        "de", "du", "des", "le", "la", "les", "et", "the", "of", "and", "réel", "réels", "reel", "reels", "vidéo", "video", "instagram", "insta",
    ]
    /// Au-delà, une propriété est un vrai texte (légende, transcription) et rejoint celui de la note.
    private static let longValue = 200
    /// Au-delà, le titre est en fait la légende du réel.
    private static let longTitle = 120

    static func parse(_ content: String, fileName: String) -> ReelNote {
        let lines = content
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
        var (properties, body) = splitProperties(lines)
        // « \_ » : soulignement protégé par certains exports, jusque dans les liens.
        body = body.map { $0.replacingOccurrences(of: "\\_", with: "_") }
        // Dans une note qui regroupe plusieurs réels, les champs restent avec le leur.
        if InstagramLink.all(in: body.joined(separator: "\n")).count <= 1 { properties += takeInlineFields(from: &body) }

        // Titre : propriété, sinon grand titre s’il est seul et parle du sujet, sinon nom du fichier.
        var title = properties.first { titleKeys.contains($0.key) }.map { plainText($0.text) } ?? ""
        let headings = body.indices.filter { body[$0].hasPrefix("# ") }
        if headings.count == 1, let line = headings.first {
            let heading = plainText(body[line])
            if title.isEmpty, !isGeneric(heading) { title = heading }
            if heading == title, InstagramLink.all(in: body[line]).isEmpty { body.remove(at: line) }
        }
        if title.count > longTitle {
            if !repeats(title, in: body) { body.insert(contentsOf: [title, ""], at: 0) }
            title = shortTitle(from: title) ?? title
        }
        title = title.replacingOccurrences(of: "\n", with: " ")

        var details: [String] = []
        for property in properties where !titleKeys.contains(property.key) && !codeKeys.contains(property.key) && !ignoredKeys.contains(property.key) {
            let value = plainText(property.text)
            if value.isEmpty { continue }
            if value.count > longValue {
                if !repeats(value, in: body) { body.append(contentsOf: ["", property.key, value]) }
            } else {
                details.append("\(property.key) : \(value.replacingOccurrences(of: "\n", with: " "))")
            }
        }

        let code = properties.first { codeKeys.contains($0.key) && !$0.text.isEmpty }?.text
        // D’abord une propriété réduite à un lien : une description peut citer celui d’un autre réel.
        let headerLink = (properties.filter { !$0.text.contains(" ") } + properties).flatMap { InstagramLink.all(in: $0.text) }.first
            ?? code.map { "https://www.instagram.com/reel/\($0)/" }
        let bodyLinks = InstagramLink.all(in: body.joined(separator: "\n"))
        let sections: [ReelNote.Section]
        if headerLink != nil || bodyLinks.count <= 1 {
            sections = [ReelNote.Section(text: plainText(body.joined(separator: "\n")), link: headerLink ?? bodyLinks.first)]
        } else {
            // Rien que des liens : la note reste trouvable par son titre.
            let parts = split(body)
            sections = parts.isEmpty ? [ReelNote.Section(text: "", link: bodyLinks.first)] : parts
        }
        if title.isEmpty {
            title = (fileName as NSString).deletingPathExtension
            if sections.count == 1, isCode(title) {
                let captions = properties.filter { captionKeys.contains($0.key) }.map { plainText($0.text) }
                title = ([sections[0].text] + captions).lazy.compactMap(shortTitle).first ?? title
            }
        }
        return ReelNote(title: title, details: details, sections: sections)
    }

    /// Vrai si le texte de la note contient déjà cette légende. Son début ne compte pas : le nom du compte
    /// le précède parfois (« Lina on Instagram: … »).
    private static func repeats(_ caption: String, in body: [String]) -> Bool {
        func words(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        return words(body.joined(separator: " ")).contains(words(caption).dropFirst(40).prefix(40))
    }

    /// Nom de fichier qui n’est qu’un code ou une date : le début du texte fait un titre plus parlant.
    private static func isCode(_ name: String) -> Bool {
        let hasWord = name.split { !$0.isLetter }.contains { $0.count >= 3 }
        return !hasWord || (name.contains { $0.isNumber } && !name.contains { $0.isWhitespace })
    }

    /// « Légende », « 📝 Résumé », « Transcription de la vidéo ».
    private static func isRubric(_ text: String) -> Bool {
        let words = text.lowercased().split { !$0.isLetter }.map(String.init).filter { !smallWords.contains($0) }
        return !words.isEmpty && words.allSatisfy(rubrics.contains)
    }

    /// Rubrique, date, compte, mots-clés ou simple annonce (« Réel 1 ») : rien qui dise de quoi parle le réel.
    private static func isGeneric(_ text: String) -> Bool {
        let words = text.split(separator: " ").filter { !$0.hasPrefix("@") && !$0.hasPrefix("#") }.joined(separator: " ")
        return isRubric(words) || !words.replacing(regex: linkWord, with: "").contains { $0.isLetter }
    }

    private static let listNumber = NSRegularExpression(constant: #"^\s*\d+[.)]\s+"#)
    /// « Compte : @compte », « Date : 12/03/2025 », ou ligne de tableau « Auteur · @compte ».
    private static let shortLabel = NSRegularExpression(constant: #"^[\p{L} ]{1,20}[:·][ \t]*\S+$"#)

    /// Première ligne du texte qui dit de quoi il parle, raccourcie pour servir de titre.
    private static func shortTitle(from text: String) -> String? {
        let lines = text.split(whereSeparator: \.isNewline).map { line in
            var line = String(line).replacing(regex: listNumber, with: "")
            // « Légende : Le tram de Lisbonne » : le titre vient après la rubrique.
            if let colon = line.firstIndex(of: ":"), isRubric(String(line[..<colon])) { line = String(line[line.index(after: colon)...]) }
            return line.trimmingCharacters(in: CharacterSet(charactersIn: " \t-*•:·"))
        }
        guard let line = lines.first(where: { !isGeneric($0) && $0.matches(ofRegex: shortLabel).isEmpty }) else { return nil }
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
            let isIndented = line.first?.isWhitespace == true
            let last = properties.count - 1
            if last >= 0, properties[last].isText, isIndented || text.isEmpty {
                properties[last].values.append(text)
            } else if last >= 0, let value = properties[last].values.last, isOpen(value), isIndented || text.isEmpty {
                properties[last].values[properties[last].values.count - 1] = continued(value, with: text)
            } else if text.isEmpty || line.hasPrefix("#") {
                continue
            } else if last >= 0, text.hasPrefix("- ") {
                properties[last].values.append(String(text.dropFirst(2)))
            } else if last >= 0, isIndented || !text.contains(":") {
                // Suite d’une valeur trop longue pour une seule ligne.
                let value = properties[last].values.popLast()
                properties[last].values.append(value.map { continued($0, with: text) } ?? text)
            } else if let colon = text.firstIndex(of: ":") {
                let key = text[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let value = text[text.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                // « | » ou « > » : le texte occupe les lignes suivantes, en retrait.
                let isText = ["|", ">"].contains(value.prefix(1)) && value.dropFirst().allSatisfy { "+-123456789".contains($0) }
                properties.append(Property(key: unquoted(key), values: isText || value.isEmpty ? [] : [value], isText: isText))
            }
        }
        for index in properties.indices where !properties[index].isText {
            properties[index].values = properties[index].values.flatMap(values)
        }
        return (properties, Array(lines[(end + 1)...]))
    }

    /// Vrai si le guillemet qui ouvre la valeur n’est pas encore refermé : elle continue à la ligne suivante.
    private static func isOpen(_ value: String) -> Bool {
        guard let quote = value.first, quote == "\"" || quote == "'" else { return false }
        let rest = value.dropFirst()
        guard rest.last == quote else { return true }
        // « \" » et « '' » sont des guillemets du texte.
        if quote == "'" { return rest.reversed().prefix { $0 == "'" }.count.isMultiple(of: 2) }
        return !rest.dropLast().reversed().prefix { $0 == "\\" }.count.isMultiple(of: 2)
    }

    /// Entre guillemets, une ligne vide vaut un retour à la ligne, et « \ » en fin de ligne recolle la suite.
    private static func continued(_ value: String, with text: String) -> String {
        if text.isEmpty { return value + "\n" }
        if value.hasPrefix("\""), !value.reversed().prefix(while: { $0 == "\\" }).count.isMultiple(of: 2) { return value.dropLast() + text }
        return value + (value.hasSuffix("\n") ? "" : " ") + text
    }

    /// Champ du module Dataview d’Obsidian, au milieu du texte : « auteur:: @compte », « **Auteur**:: @compte ».
    private static let inlineField = NSRegularExpression(constant: #"^[ \t]*(?:[-*][ \t]+)?(?:\*\*)?([\p{L}_][\p{L}\p{N}_ -]{0,30})(?:\*\*)?::[ \t]*(.*)$"#)

    /// Retire du texte les champs Dataview et les renvoie comme des propriétés.
    private static func takeInlineFields(from body: inout [String]) -> [Property] {
        var properties: [Property] = []
        body.removeAll { line in
            guard line.contains("::"), !line.matches(ofRegex: inlineField).isEmpty else { return false }
            let key = line.replacing(regex: inlineField, with: "$1").trimmingCharacters(in: .whitespaces).lowercased()
            let value = line.replacing(regex: inlineField, with: "$2").trimmingCharacters(in: .whitespaces)
            properties.append(Property(key: key, values: values(of: value)))
            return true
        }
        return properties
    }

    private static func values(of text: String) -> [String] {
        if text.isEmpty { return [] }
        if text.hasPrefix("["), !text.hasPrefix("[["), text.hasSuffix("]") {
            return text.dropFirst().dropLast().split(separator: ",")
                .map { unquoted($0.trimmingCharacters(in: .whitespaces)) }
        }
        return [unquoted(text)]
    }

    private static func unquoted(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2, let quote = text.first, quote == text.last, quote == "\"" || quote == "'" else { return text }
        let inside = String(text.dropFirst().dropLast())
        return quote == "'" ? inside.replacingOccurrences(of: "''", with: "'") : unescaped(inside)
    }

    /// Texte entre guillemets doubles : « \n », « \" », et lettres ou emojis codés (« \xE9 », « \u00e9 », « \U0001F35D »).
    private static func unescaped(_ text: String) -> String {
        guard text.contains("\\") else { return text }
        var units: [UInt16] = []
        var rest = Substring(text)
        while let character = rest.popFirst() {
            guard character == "\\", let code = rest.popFirst() else { units += character.utf16; continue }
            switch code {
            case "n", "N", "L", "P": units += "\n".utf16
            case "t", "_": units += " ".utf16
            case "r", "0", "a", "b", "e", "f", "v": break
            case "x", "u", "U":
                let digits = rest.prefix(code == "x" ? 2 : code == "u" ? 4 : 8)
                guard let value = UInt32(digits, radix: 16) else { units += code.utf16; continue }
                rest = rest.dropFirst(digits.count)
                // Un emoji peut être codé en deux moitiés (« \ud83c\udf5d ») : elles sont réunies à la fin.
                units += UInt16(exactly: value).map { [$0] } ?? Unicode.Scalar(value).map { Array(Character($0).utf16) } ?? []
            default: units += code.utf16
            }
        }
        return String(decoding: units, as: UTF16.self)
    }

    // MARK: - Note qui regroupe plusieurs réels

    private struct Heading {
        var line: Int
        /// De 1 à 6 ; un encadré vient après.
        var level: Int
        /// Mots du titre, pour reconnaître ceux qui se répètent.
        var name: String
        var isRubric: Bool
    }

    /// Chaque nouveau lien ouvre une partie, et ce qui suit lui appartient. Elle commence plus haut si un titre,
    /// un trait ou quelques lignes annoncent le lien : la façon dont le premier est annoncé sert de modèle.
    private static func split(_ lines: [String]) -> [ReelNote.Section] {
        var links: [(link: String, line: Int)] = []
        for (number, line) in lines.enumerated() {
            for link in InstagramLink.all(in: line)
            where !links.contains(where: { InstagramLink.identity($0.link) == InstagramLink.identity(link) }) {
                links.append((link, number))
            }
        }
        guard let first = links.first?.line, let last = links.last?.line else { return [] }

        let headings = headings(in: lines)
        let counts = Dictionary(headings.map { ($0.name, 1) }, uniquingKeysWith: +)
        let titles = headings.filter { !$0.isRubric }
        let opening = titles.filter { $0.line < first }
        // Des titres après chaque lien, même le dernier : ils détaillent les réels, sans les annoncer.
        let titlesFollowLinks = opening.isEmpty && titles.contains { $0.line > last }
        // À défaut, la rubrique qui ouvre le premier réel ouvre aussi les suivants.
        let opener = headings.first { $0.line < first }?.name
        let separators = separators(in: lines)
        let lastLine = lines.last { !isBlank($0) } ?? ""
        let textComesFirst = !InstagramLink.all(in: lastLine).isEmpty && plainText(lastLine).isEmpty

        /// Titre qui annonce un lien : le plus important, de préférence un qui ne revient pas (« Points clés »).
        func heading(in range: Range<Int>) -> Heading? {
            if range.upperBound == first { return opening.last { counts[$0.name] == 1 } ?? opening.last }
            let near = headings.filter { range.contains($0.line) }
            let titles = near.filter { !$0.isRubric && !titlesFollowLinks && $0.level <= opening.last?.level ?? 6 }.reversed()
            return titles.filter { counts[$0.name] == 1 }.min { $0.level < $1.level }
                ?? titles.min { $0.level < $1.level }
                ?? near.last { $0.name == opener }
        }
        /// Sans titre ni trait : la ligne du lien, ou celles qui la précèdent dans son bloc ou dans sa liste.
        func block(of line: Int, in range: Range<Int>) -> Int {
            if textComesFirst { return range.lowerBound }
            guard first > 0, !isBlank(lines[first - 1]) else { return line }
            let indent = indentation(lines[line])
            if indent > 0 { return range.last { !isBlank(lines[$0]) && indentation(lines[$0]) < indent } ?? line }
            return range.last { isBlank(lines[$0]) }.map { $0 + 1 } ?? line
        }

        var starts: [(line: Int, heading: Heading?)] = []
        for (position, link) in links.enumerated() {
            let previous = position == 0 ? -1 : links[position - 1].line
            let range = min(previous + 1, link.line)..<link.line
            let heading = heading(in: range)
            starts.append((position == 0 ? 0 : heading?.line ?? separators.last(where: range.contains) ?? block(of: link.line, in: range), heading))
        }
        return links.enumerated().compactMap { position, link in
            let start = starts[position].line
            // Plusieurs liens sur une même ligne : elle vaut pour chacun d’eux.
            let part = start..<max(position + 1 < starts.count ? starts[position + 1].line : lines.count, start + 1)
            let text = plainText(lines[part].joined(separator: "\n"))
            // Sans titre, ou avec un titre comme « Réel 1 », la ligne du lien dit souvent de quoi il s’agit.
            let heading = starts[position].heading.map { plainText(lines[$0.line]) }
            let details = headings.filter { $0.isRubric || counts[$0.name] != 1 }.map(\.line)
            let title = heading.flatMap { isGeneric($0) ? nil : $0 }
                ?? shortTitle(from: plainText(lines[link.line]))
                ?? shortTitle(from: plainText(part.filter { !details.contains($0) }.map { lines[$0] }.joined(separator: "\n")))
                ?? heading
            return text.isEmpty ? nil : ReelNote.Section(title: title, text: text, link: link.link)
        }
    }

    /// Encadré d’Obsidian avec un titre : « > [!tip]- Étirer ses mollets ».
    private static let callout = NSRegularExpression(constant: #"^[ \t]*>[ \t]*\[![^\]]+\][+-]?[ \t]+\S"#)

    /// Titres de la note. Un encadré en est un s’il contient un lien.
    private static func headings(in lines: [String]) -> [Heading] {
        lines.indices.compactMap { number in
            let line = lines[number]
            var level = line.prefix { $0 == "#" }.count
            if !(1...6).contains(level) || line.dropFirst(level).first != " " {
                guard line.contains("[!"), !line.matches(ofRegex: callout).isEmpty else { return nil }
                let box = lines[number...].prefix { $0.trimmingCharacters(in: .whitespaces).hasPrefix(">") }
                guard !InstagramLink.all(in: box.joined(separator: "\n")).isEmpty else { return nil }
                level = 7
            }
            let text = plainText(line)
            let name = (text.isEmpty ? line : text).lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
            return Heading(line: number, level: level, name: name, isRubric: isRubric(name))
        }
    }

    /// Traits (« --- ») entre les réels : ils comptent si chaque morceau contient un seul lien.
    private static func separators(in lines: [String]) -> [Int] {
        func isRule(_ line: String) -> Bool {
            let line = line.trimmingCharacters(in: .whitespaces)
            return line.count >= 3 && ["-", "*", "_"].contains { mark in line.allSatisfy { $0 == mark } }
        }
        let pieces = lines.split(whereSeparator: isRule).filter { !$0.allSatisfy(isBlank) }
        guard pieces.allSatisfy({ InstagramLink.all(in: $0.joined(separator: "\n")).count == 1 }) else { return [] }
        return lines.indices.filter { isRule(lines[$0]) }
    }

    private static func isBlank(_ line: String) -> Bool { line.allSatisfy(\.isWhitespace) }

    private static func indentation(_ line: String) -> Int { line.prefix(while: \.isWhitespace).count }

    // MARK: - Texte lisible

    /// Texte sans la syntaxe d’Obsidian ni liens : le modèle n’en voit aucun, il ne peut donc pas en
    /// déformer un. Il reste le nom du compte (« @compte ») ou du site, qui peuvent servir de réponse.
    static func plainText(_ markdown: String) -> String {
        var text = markdown
        for (regex, replacement) in replacements { text = text.replacing(regex: regex, with: replacement) }
        if text.contains("|") {
            text = text.components(separatedBy: "\n").map(tableRow).joined(separator: "\n")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Ligne d’un tableau Markdown réduite au contenu de ses cases ; les autres lignes ne changent pas.
    private static func tableRow(_ line: String) -> String {
        let row = line.trimmingCharacters(in: .whitespaces)
        guard row.count > 1, row.hasSuffix("|") else { return line }
        return row.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private static let replacements = patterns.map { (NSRegularExpression(constant: $0.0), $0.1) }

    /// Mots qui ne font qu’annoncer un lien : « Voir sur Instagram », « Lien du réel : ».
    private static let linkWords = #"\b(?:voir|liens?|links?|ouvrir|open|regarder|watch|view|original|source|url|le|la|the|on|sur|du|vers|réels?|reels?|vidéo|video|post|fiche|cette|this|publication|ici|here|instagram|insta)\b"#

    private static let linkWord = NSRegularExpression(constant: linkWords)

    private static let patterns: [(String, String)] = [
        // Commentaires et blocs de requêtes.
        (#"(?s)%%.*?%%|<!--.*?-->"#, ""),
        (#"(?ms)^```(?:dataview|dataviewjs|button|tracker)\b.*?^```[ \t]*$"#, ""),
        (#"(?m)^```.*$"#, ""),
        // Balises et caractères HTML.
        (#"<br[ \t]*/?>"#, "\n"),
        (#"(?s)<(script|style)\b.*?</\1>|</?[a-z][a-z0-9-]*(?:\s[^<>]*)?/?>"#, ""),
        ("&nbsp;", " "), ("&quot;", "\""), ("&(?:#0?39|apos|rsquo);", "’"), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&"),
        // Images et fichiers insérés, puis liens internes et externes réduits à leur texte.
        (#"!\[\[[^\]]*\]\]|!\[[^\]]*\]\([^)]*\)"#, ""),
        (#"\[\[(?:[^\]|]*\|)?([^\]|]*)\]\]"#, "$1"),
        (#"\[(?:[^\p{L}\]]|"# + linkWords + #")+\]\([^)]*instagr[^)]*\)"#, ""),
        (#"\[([^\]]*)\]\([^)]*\)"#, "$1"),
        (#"<?https?://[^\s>)]*(?:cdninstagram|fbcdn)\.[^\s>)]*>?"#, ""),
        ("<?" + InstagramLink.pattern + #"(?:(?:[?#]|(?:embed|c|media|comments|liked_by)\b)[^\s<>)"]*)?>?"#, ""),
        (#"<?(?:https?://)?(?:www\.)?instagram\.com/([A-Za-z0-9_.]+)/?(?:\?[^\s>)]*)?(?=[\s>)]|$)>?"#, "@$1"),
        (#"<?(?:https?://)?(?:www\.)?instagram\.com[^\s>)]*>?"#, ""),
        (#"<?https?://(?:www\.)?([^/\s>)]+)[^\s>)]*>?"#, "$1"),
        // Citations, encadrés, titres, cases à cocher, mise en valeur, repères de bloc.
        (#"(?m)^[ \t]*>[ \t]?(?:\[![^\]]*\][+-]?[ \t]*)?"#, ""),
        (#"(?m)^#{1,6}[ \t]+"#, ""),
        (#"(?m)^([ \t]*[-*] )\[[ xX]\] "#, "$1"),
        (#"\*\*|==|~~"#, ""),
        (#"(?m)[ \t]\^[\w-]+$"#, ""),
        // Signes protégés pour ne pas être pris pour de la mise en forme : « \# », « 1\. ».
        (#"\\([\\`*{}\[\]()#+.!|<>~-])"#, "$1"),
        // « Titre - », dont le lien a été retiré, et lignes sans contenu : traits, tirets seuls, « Lien : ».
        (#"(?m)[ \t]+[-–—→][ \t]*$"#, ""),
        (#"(?m)^(?:[^\p{L}\p{N}\n]|"# + linkWords + ")+$", ""),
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
