import Foundation

/// Murmure Cleanup 2 : petit modèle maison (Qwen 2.5 0.5B affiné, voir training/cleanup-1, training/cleanup-2,
/// docs/cleanup-1.md et docs/cleanup-2.md) qui nettoie la dictée simple : hésitations, répétitions, corrections dites
/// à voix haute, ponctuation, nombres en chiffres, adresses mail et sites. Il garde les mots dictés.
///
/// Repli sûr, comme Spokenly : si le modèle n'est pas installé, dépasse le délai, tronque sa sortie
/// ou s'éloigne trop du texte dicté, on garde le nettoyage par règles.
@MainActor
final class CleanupModel {
    static let shared = CleanupModel()

    /// Le prompt système vu à l'entraînement : il ne faut pas le changer sans réentraîner.
    static let systemPrompt = "Nettoie cette dictée."
    /// Au-delà, on garde les règles : la dictée ne doit jamais attendre.
    static var timeout: TimeInterval = 1.5
    /// Chemin imposé (tests : Murmure --cleanuptest … --cleanup-model fichier.gguf).
    static var overridePath: String?

    struct Result {
        let text: String
        let usedModel: Bool
        /// Pourquoi le modèle n'a pas été utilisé (vide sinon).
        let fallbackReason: String
        let seconds: TimeInterval
        /// Sortie du modèle après réparation, avant les passages remis (bancs de test).
        var modelOutput: String?
        /// Mots dictés que le modèle avait supprimés sans raison et qu'on a remis.
        var restored: [String] = []
    }

    private let runner = LlamaRunner()
    private let ai = PostProcessor.shared
    private var loading: Task<Void, Error>?
    /// Modèle chargé en mémoire et prêt à répondre.
    private var ready = false

    private init() {}

    var modelPath: String { Self.overridePath ?? ai.path(for: .cleanup).path }

    var isInstalled: Bool {
        Self.overridePath.map { FileManager.default.fileExists(atPath: $0) } ?? ai.installed.contains(LocalLLM.cleanup.id)
    }

    /// Charge le modèle en mémoire (environ 0,5 Go) dès le lancement : la première dictée n'attend pas.
    func warmUp() {
        guard isInstalled, loading == nil else { return }
        let path = modelPath
        let runner = runner
        let task = Task { try await runner.load(path: path, contextSize: 2048) }
        loading = task
        Task { [weak self] in
            do { try await task.value; self?.ready = true } catch { self?.loading = nil }
        }
    }

    /// Attend la fin du chargement (bancs de test). Faux si le modèle ne se charge pas.
    func waitUntilReady() async -> Bool {
        warmUp()
        guard let loading else { return false }
        do { try await loading.value; ready = true; return true } catch { self.loading = nil; return false }
    }

    func unload() {
        loading = nil
        ready = false
        let runner = runner
        Task { await runner.unload() }
    }

    /// Nettoie une transcription brute. Ne lève jamais d'erreur : au pire, renvoie le résultat des règles.
    func clean(_ raw: String) async -> Result {
        let started = Date()
        let rules = TextProcessing.removeFillers(raw)
        func fallback(_ reason: String, modelOutput: String? = nil) -> Result {
            NSLog("Murmure Cleanup 2 : repli sur les règles (\(reason))")
            return Result(text: rules, usedModel: false, fallbackReason: reason, seconds: Date().timeIntervalSince(started),
                          modelOutput: modelOutput)
        }
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return fallback("texte vide") }
        // Au-delà d'environ 600 mots, le contexte de 2 048 tokens ne suffit plus.
        guard input.count < 3_500 else { return fallback("texte trop long") }
        guard isInstalled else { return fallback("modèle absent") }
        // Encore en chargement (premier lancement) : on n'attend pas, les règles suffisent cette fois.
        guard ready else { warmUp(); return fallback("modèle en cours de chargement") }
        let deadline = Date().addingTimeInterval(Self.timeout)
        let messages: [(role: String, content: String)] = [("system", Self.systemPrompt), ("user", input)]
        // La sortie est au plus aussi longue que l'entrée (les nombres et adresses raccourcissent).
        let maxTokens = Int(Double(input.count) / 2.2) + 24
        let output: String
        do {
            output = try await runner.generateCopying(messages: messages, maxTokens: maxTokens, deadline: deadline)
        } catch {
            return fallback(error.localizedDescription)
        }
        if await runner.lastIncomplete { return fallback("sortie tronquée") }
        let repaired = Self.repair(output: output.trimmingCharacters(in: .whitespacesAndNewlines), input: input)
        let (cleaned, restored) = Self.restoreDropped(output: repaired, input: input)
        if let problem = Self.guardProblem(output: cleaned, input: input) { return fallback(problem, modelOutput: repaired) }
        if !restored.isEmpty { NSLog("Murmure Cleanup 2 : passages remis (\(restored.joined(separator: " | ")))") }
        return Result(text: cleaned, usedModel: true, fallbackReason: "", seconds: Date().timeIntervalSince(started),
                      modelOutput: repaired, restored: restored)
    }

    // MARK: Garde-fou (identique à training/cleanup-2/evaluate.py)

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Suites de lettres de `s` qui ne suivent pas un chiffre (« 15h », « 1er » ne comptent pas),
    /// avec leur position dans la chaîne.
    static func letterRuns(_ s: String) -> [(word: String, range: Range<String.Index>)] {
        var runs: [(String, Range<String.Index>)] = []
        var start: String.Index?
        var afterDigit = false
        var i = s.startIndex
        var previous: Character?
        while i < s.endIndex {
            let ch = s[i]
            if ch.isLetter {
                if start == nil { start = i; afterDigit = previous?.isNumber == true }
            } else if let st = start {
                if !afterDigit { runs.append((String(s[st..<i]), st..<i)) }
                start = nil
            }
            previous = ch
            i = s.index(after: i)
        }
        if let st = start, !afterDigit { runs.append((String(s[st..<s.endIndex]), st..<s.endIndex)) }
        return runs
    }

    /// Mots de lettres, en minuscules et sans accents.
    static func letterWords(_ s: String) -> [String] { letterRuns(s).map { fold($0.word) } }

    static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        var prev = Array(0...b.count)
        for i in 1...max(1, a.count) where !a.isEmpty {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in stride(from: 1, through: b.count, by: 1) {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return a.isEmpty ? b.count : prev[b.count]
    }

    private static func joinedWords(_ a: [String]) -> Set<String> {
        var set = Set(a)
        for i in a.indices.dropLast() { set.insert(a[i] + a[i + 1]) }
        for i in a.indices.dropLast(2) { set.insert(a[i] + a[i + 1] + a[i + 2]) }
        return set
    }

    /// Un mot de sortie absent de la dictée mais à une ou deux lettres d'un mot dicté est une coquille du
    /// modèle (« Envoye » pour « envoie ») : on remet le mot dicté, avec la majuscule de la sortie.
    static func repair(output: String, input: String) -> String {
        var originals: [String: String] = [:]
        var order: [String] = []
        for run in letterRuns(input) {
            let f = fold(run.word)
            if originals[f] == nil { originals[f] = run.word; order.append(f) }
        }
        let known = joinedWords(letterWords(input))
        var result = output
        for run in letterRuns(output).reversed() {
            let f = fold(run.word)
            guard f.count >= 3, !known.contains(f) else { continue }
            let fc = Array(f)
            var best: String?
            var bestDistance = 3
            for c in order {
                let cc = Array(c)
                let similar = (abs(cc.count - fc.count) <= 2 && cc.first == fc.first)
                    || (fc.count > 3 && cc.count > 3 && cc[1...2] == fc[1...2])
                guard similar else { continue }
                let d = editDistance(fc, cc)
                if d < bestDistance, d <= max(1, cc.count / 3) { best = c; bestDistance = d }
            }
            guard let best, let original = originals[best] else { continue }
            let replacement = run.word.first?.isUppercase == true ? original.prefix(1).uppercased() + original.dropFirst() : original
            result.replaceSubrange(run.range, with: replacement)
        }
        return result
    }

    // Mots-nombres (sans accents). « un », « une » sont aussi des articles : l'ensemble des valeurs permises
    // est volontairement large, on veut attraper « 15 000 » devenu « 1 500 ».
    static let units: [String: Int] = [
        "zero": 0, "un": 1, "une": 1, "deux": 2, "trois": 3, "quatre": 4, "cinq": 5, "six": 6, "sept": 7,
        "huit": 8, "neuf": 9, "dix": 10, "onze": 11, "douze": 12, "treize": 13, "quatorze": 14, "quinze": 15,
        "seize": 16, "vingt": 20, "vingts": 20, "trente": 30, "quarante": 40, "cinquante": 50, "soixante": 60,
        "premier": 1, "premiere": 1, "midi": 12, "minuit": 0, "demie": 30, "demi": 30, "quart": 15,
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
        "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90, "oh": 0, "noon": 12, "midnight": 0,
        "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8,
        "ninth": 9, "tenth": 10, "eleventh": 11, "twelfth": 12, "thirteenth": 13, "fourteenth": 14,
        "fifteenth": 15, "sixteenth": 16, "seventeenth": 17, "eighteenth": 18, "nineteenth": 19,
        "twentieth": 20, "thirtieth": 30, "half": 30, "quarter": 15,
    ]
    static let scales: [String: Int] = [
        "cent": 100, "cents": 100, "hundred": 100, "mille": 1_000, "thousand": 1_000, "k": 1_000,
        "million": 1_000_000, "millions": 1_000_000, "milliard": 1_000_000_000, "milliards": 1_000_000_000,
        "billion": 1_000_000_000,
    ]
    /// Mots qu'on retire légitimement : hésitations, marqueurs de correction, unités devenues symboles.
    static let droppable: Set<String> = [
        "euh", "heu", "hum", "hmm", "bah", "ben", "genre", "hein", "um", "uh", "uhm", "er", "erm", "like",
        "enfin", "non", "pardon", "plutot", "attends", "veux", "dire", "trompe", "fait", "mean", "sorry",
        "no", "wait", "actually", "rather", "scratch", "that", "heures", "heure", "euros", "euro", "pour",
        "percent", "dollars", "dollar", "pounds", "virgule", "point", "dot", "arobase", "at", "slash",
        "tiret", "dash", "hyphen", "underscore", "bas", "pm", "am", "clock", "vois", "know", "you", "tu",
    ]

    /// Toutes les valeurs que la dictée peut désigner : chiffres écrits et suites de mots-nombres.
    static func spokenNumbers(_ input: String) -> Set<Int> {
        var values = Set<Int>()
        for m in digitGroups(input, thousandsWithDot: true) {
            values.insert(m.value)
            for part in m.parts {
                values.insert(part)
            }
        }
        // Numéro dicté d'un bloc : « 0612345678 » → 06 12 34 56 78.
        for run in input.split(whereSeparator: { !$0.isNumber }) where run.count >= 7 {
            let digits = Array(run)
            for k in 1...4 {
                for i in 0...(digits.count - k) { if let v = Int(String(digits[i..<i + k])) { values.insert(v) } }
            }
        }
        // Une hésitation au milieu d'un nombre ne le coupe pas : « one hundred, uh, and forty ».
        let text = input.replacingOccurrences(
            of: "(?i)[,\\s]*(?<![\\p{L}])(euh+|heu+|hum+|hmm+|bah|ben|uh+|um+|uhm|er)(?![\\p{L}])[,\\s]*",
            with: " ", options: .regularExpression)
        // Mots et ponctuation (la ponctuation coupe les suites).
        var tokens: [String] = []
        var word = ""
        for ch in fold(text) {
            if ch.isLetter || ch.isNumber { word.append(ch); continue }
            if !word.isEmpty { tokens.append(word); word = "" }
            if ",.;:!?".contains(ch) { tokens.append(String(ch)) }
        }
        if !word.isEmpty { tokens.append(word) }
        var total = 0, current = 0, active = false
        func flush() {
            if active { values.insert(total + current) }
            total = 0; current = 0; active = false
        }
        for w in tokens {
            if let v = units[w] {
                values.insert(v)
                let r = current % 100
                if (w == "vingt" || w == "vingts"), r == 4 {
                    current += 76                       // quatre-vingt
                } else if !active || r == 0 || (r % 10 == 0 && v < 10) || ((r == 60 || r == 80) && (10...19).contains(v)) {
                    current += v                        // vingt et un, soixante-dix, cent deux…
                } else {
                    flush()                             // « trente-quatre cinquante-six » : deux nombres
                    current = v
                }
                active = true
                values.insert(total + current)
            } else if let scale = scales[w] {
                values.insert(scale)
                if scale == 100 {
                    current = max(current, 1) * 100
                } else {
                    total += max(current, 1) * scale
                    current = 0
                }
                active = true
                values.insert(total + current)
            } else if (w == "et" || w == "and"), active {
                continue
            } else {
                flush()
            }
        }
        flush()
        return values
    }

    /// Nombres écrits en chiffres : « 12 000 », « 15,000 » et « 1 500 » comptent pour un seul nombre.
    static func digitGroups(_ s: String, thousandsWithDot: Bool = false) -> [(value: Int, parts: [Int])] {
        let seps = thousandsWithDot ? " ,.\u{202F}\u{00A0}" : " ,\u{202F}\u{00A0}"
        let pattern = "\\d{1,3}(?:[\(seps)]\\d{3})+(?!\\d)|\\d+"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { m in
            guard let r = Range(m.range, in: s) else { return nil }
            let text = String(s[r])
            let parts = text.split { !$0.isNumber }.compactMap { Int($0) }
            guard let value = Int(text.filter(\.isNumber).prefix(15)) else { return nil }
            return (value, parts)
        }
    }

    /// Nil si la sortie est un nettoyage plausible de l'entrée ; sinon, la raison du refus.
    static func guardProblem(output: String, input: String) -> String? {
        if output.isEmpty { return "sortie vide" }
        let a = letterWords(input), b = letterWords(output)
        // Un mot nouveau signale une réponse, une traduction ou une reformulation. Deux ou trois mots
        // dictés recollés (« git hub » → « GitHub ») ne sont pas nouveaux.
        let source = joinedWords(a)
        let novel = b.filter { !source.contains($0) }
        if novel.count > b.count / 20 { return "mots nouveaux : " + novel.prefix(5).joined(separator: " ") }
        // Chaque nombre écrit doit venir de la dictée, en chiffres ou en lettres.
        let allowed = spokenNumbers(input)
        let wrong = digitGroups(output).map(\.value).filter { !allowed.contains($0) }
        if !wrong.isEmpty { return "nombre inventé : " + wrong.prefix(3).map(String.init).joined(separator: " ") }
        if Double(output.count) > Double(input.count) * 1.25 + 12 { return "sortie trop longue" }
        let content = a.filter { !droppable.contains($0) && units[$0] == nil && scales[$0] == nil && $0.count > 1 }
        let kept = b.filter { units[$0] == nil && scales[$0] == nil }
        if content.count >= 4, Double(kept.count) < Double(content.count) * 0.5 { return "sortie trop courte" }
        // La fin de la dictée ne doit pas disparaître (sortie coupée trop tôt).
        if let last = content.last, !b.contains(last), !b.joined().contains(last) { return "fin perdue : \(last)" }
        // Un passage dicté entier ne doit pas disparaître (le modèle saute parfois d'une reprise à l'autre).
        if let lost = lostPassage(input: a, output: b) { return "passage perdu : " + String(lost.prefix(60)) }
        return nil
    }

    // MARK: Passages perdus (identique à lost_passage dans training/cleanup-2/evaluate.py)

    /// Marqueurs de correction orale : le passage corrigé les précède (« vendredi, enfin non, jeudi »).
    static let correctionMarkers: Set<String> = [
        "non", "pardon", "plutot", "attends", "dire", "trompe", "mean", "sorry", "no", "wait",
        "actually", "rather", "scratch", "that", "fait", "enfin",
    ]
    static let fillerWords: Set<String> = [
        "euh", "heu", "hum", "hmm", "bah", "ben", "genre", "hein", "um", "uh", "uhm", "er", "erm", "like",
        "enfin", "bon", "voila", "quoi", "ouais", "vois", "tu", "know", "you", "so", "well", "fin",
    ]

    /// Passages de `a` absents de `b` selon la plus longue sous-suite commune, en intervalles [début, fin).
    static func missingRuns(_ a: [String], _ b: [String]) -> [Range<Int>] {
        let n = a.count, m = b.count
        guard n > 0 else { return [] }
        var dp = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                dp[i][j] = a[i] == b[j] ? dp[i + 1][j + 1] + 1 : max(dp[i + 1][j], dp[i][j + 1])
            }
        }
        var runs: [Range<Int>] = []
        var i = 0, j = 0
        var start: Int?
        while i < n {
            if j < m, a[i] == b[j] {
                if let s = start { runs.append(s..<i); start = nil }
                i += 1; j += 1
            } else if j < m, dp[i][j + 1] >= dp[i + 1][j] {
                j += 1
            } else {
                if start == nil { start = i }
                i += 1
            }
        }
        if let s = start { runs.append(s..<n) }
        return runs
    }

    /// Au moins quatre mots porteurs de sens d'affilée ont disparu, sans être une hésitation, une répétition
    /// collée, un faux départ ni une correction orale. Renvoie le passage perdu.
    static func lostPassage(input a: [String], output b: [String], limit: Int = 4) -> String? {
        var kept = Set(b)
        for k in b.indices.dropLast() { kept.insert(b[k] + b[k + 1]) }
        for run in missingRuns(a, b) {
            let seg = Array(a[run])
            if seg.suffix(3).contains(where: correctionMarkers.contains) { continue }
            let before = a[max(0, run.lowerBound - seg.count - 2)..<run.lowerBound]
            let after = a[run.upperBound..<min(a.count, run.upperBound + seg.count + 4)]
            let near = Set(before).union(after)
            let core = seg.filter {
                !fillerWords.contains($0) && units[$0] == nil && scales[$0] == nil && !droppable.contains($0)
                    && !near.contains($0) && !kept.contains($0) && $0.count > 1
            }
            if core.count >= limit { return seg.joined(separator: " ") }
        }
        return nil
    }

    // MARK: Passages remis (identique à training/cleanup-2/restore.py)

    // Rejoué sur 452 vraies dictées (27 novembre - 2 décembre 2026), Cleanup 2 supprimait des mots qui portent le
    // sens sans que le garde-fou le voie (il ne regarde que les passages de quatre mots et plus) : l'un de deux
    // éléments d'une liste (« une couleur pour manquant, une couleur pour bloquant »), « non » d'une négation
    // (« des MCP non officiels »), un sigle pris pour « du » (« le vrai DU actuel »), un mot isolé (« ban »,
    // « Brua »). On garde la ponctuation et les suppressions justifiées du modèle ; tout autre passage supprimé
    // est remis tel que dicté.

    struct Token {
        var word: String
        /// Ce qui suit le mot jusqu'au mot suivant : espaces et ponctuation.
        var sep: String
    }

    static let wordPattern = try! NSRegularExpression(pattern: "[\\p{L}\\p{N}]+['’]|[\\p{L}\\p{N}]+")

    /// Texte avant le premier mot, puis chaque mot avec ce qui le suit.
    static func tokens(_ s: String) -> (lead: String, words: [Token]) {
        let ranges = wordPattern.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range, in: s) }
        guard let first = ranges.first else { return (s, []) }
        var words: [Token] = []
        for (k, r) in ranges.enumerated() {
            let end = k + 1 < ranges.count ? ranges[k + 1].lowerBound : s.endIndex
            words.append(Token(word: String(s[r]), sep: String(s[r.upperBound..<end])))
        }
        return (String(s[..<first.lowerBound]), words)
    }

    static func foldWord(_ s: String) -> String { fold(s).replacingOccurrences(of: "’", with: "'") }

    static let restoreFillers: Set<String> = [
        "euh", "heu", "hum", "hmm", "bah", "ben", "genre", "hein", "ouais", "quoi", "voila", "vois", "um", "uh",
        "like", "bon", "machin", "truc", "trucs", "etc", "bref", "mec", "capte",
    ]
    static let restoreMarkers: Set<String> = [
        "enfin", "non", "pardon", "plutot", "attends", "fait", "dire", "trompe", "mean", "sorry", "no", "wait",
        "actually", "rather",
    ]
    /// Mots outils : le modèle peut les retirer (« l'app elle est », « je il ne croit »).
    static let functionWords: Set<String> = Set("""
        le la les l' un une des de d' du au aux a à et ou que qu' qui il elle ils elles je j' tu t' on nous vous \
        ce c' ça ca cet cette ces se s' en y est mon ma mes ton ta tes son sa ses leur pour par sur dans avec me \
        m' lui moi toi te mais donc si the an of to and or it i you we he she they that this is in at for with but \
        so as
        """.split(separator: " ").map(String.init))
    /// Mots qui inversent le sens : jamais retirés sans être repris juste après.
    static let protectedWords: Set<String> = [
        "pas", "ne", "n'", "non", "jamais", "sans", "aucun", "aucune", "rien", "not", "don'", "never", "no",
    ]
    static let hesitations: Set<String> = ["euh", "heu", "hum", "hmm", "um", "uh", "uhm", "erm", "er"]
    /// Mots dits devenus symboles (« lubin arobase gmail point com », « 200 euros » → « 200 € »).
    static let symbolWords: [String: String] = [
        "arobase": "@", "arrobase": "@", "at": "@", "point": ".", "dot": ".", "tiret": "-", "dash": "-", "hyphen": "-",
        "underscore": "_", "slash": "/", "euros": "€", "euro": "€", "dollars": "$", "dollar": "$", "pounds": "£",
        "pourcent": "%", "percent": "%", "virgule": ",",
    ]
    /// Mots-nombres et unités d'heure : remplacés par des chiffres.
    static let numberWords: Set<String> = Set(units.keys).union(scales.keys).union(["heures", "heure", "pm", "am", "clock"])

    static func similarWord(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        if a.count >= 4, b.count >= 4, a.prefix(4) == b.prefix(4) || editDistance(Array(a), Array(b)) <= 1 { return true }
        return min(a.count, b.count) >= 5 && (b.contains(a) || a.contains(b))
    }

    static func isAllCaps(_ w: String) -> Bool { w.count >= 2 && w.uppercased() == w && w.lowercased() != w }
    static func isDigits(_ w: String) -> Bool { !w.isEmpty && w.allSatisfy(\.isNumber) }
    static func hasPunctuation(_ s: String) -> Bool { s.contains { ",.;!?…".contains($0) } }

    /// Marqueur de correction orale. « non » / « no » seulement ponctué ou collé à une hésitation ou un autre
    /// marqueur (« enfin non », « euh non », « no sorry »), pas dans « des MCP non officiels ».
    static func isMarker(_ a: [String], _ raw: [Token], _ k: Int) -> Bool {
        let w = a[k]
        guard restoreMarkers.contains(w) else { return false }
        switch w {
        case "non", "no":
            return hasPunctuation(raw[k].sep) || (k > 0 && hasPunctuation(raw[k - 1].sep))
                || (k > 0 && (restoreFillers.contains(a[k - 1]) || restoreMarkers.contains(a[k - 1]) || hesitations.contains(a[k - 1])))
                || (k + 1 < a.count && restoreMarkers.contains(a[k + 1]) && !["non", "no"].contains(a[k + 1]))
        case "fait": return k > 0 && a[k - 1] == "en"
        case "dire": return k > 0 && a[k - 1] == "veux"
        default: return true
        }
    }

    /// Mots dictés que le modèle a supprimés (a[i1..<i2], remplacés par out[j1..<j2]) sans raison : ni
    /// hésitation, ni reprise, ni correction orale, ni mot outil, ni mise en forme. Vide si la suppression est
    /// un nettoyage.
    static func unexplained(_ a: [String], _ raw: [Token], _ i1: Int, _ i2: Int,
                            _ out: [Token], _ j1: Int, _ j2: Int) -> [String] {
        let span = Array(a[i1..<i2])
        let n = i2 - i1
        let replacement = out[j1..<j2].map { foldWord($0.word) }
        let joined = replacement.joined().replacingOccurrences(of: "'", with: "")
        // Ce que le modèle a écrit à cet endroit : mots voisins et ponctuation (« @ », « € », « 15h »).
        let local = out[max(0, j1 - 2)..<min(out.count, j2 + 2)].map { $0.word + $0.sep }.joined()
        // « hyper stack » → « Hyperstack »
        if !replacement.isEmpty, span.joined().replacingOccurrences(of: "'", with: "") == joined { return [] }
        // Reprise mot pour mot juste avant ou juste après.
        if Array(a[max(0, i1 - n)..<i1]) == span || Array(a[i2..<min(a.count, i2 + n)]) == span { return [] }
        // Correction orale : ce qui précède le dernier marqueur est corrigé. « non » ne compte que ponctué
        // (« vendredi, non, jeudi »), pas dans « des MCP non officiels ».
        var cut = -1
        for k in i1..<i2 where isMarker(a, raw, k) { cut = k }
        if (i2..<min(a.count, i2 + 2)).contains(where: { isMarker(a, raw, $0) }) { cut = i2 - 1 }
        let after = Array(a[i2..<min(a.count, i2 + n + 8)])
        let before = Array(a[max(0, i1 - n - 3)..<i1])
        let hasDigits = local.contains(where: \.isNumber)
        func slice(_ lo: Int, _ hi: Int) -> [String] { Array(a[max(0, min(lo, a.count))..<max(0, min(hi, a.count))]) }
        var bad: [String] = []
        for k in i1..<i2 {
            let w = a[k]
            if k <= cut || restoreFillers.contains(w) || hesitations.contains(w)
                || (restoreMarkers.contains(w) && w != "non" && w != "no") { continue }
            if w == "tout", k > 0, a[k - 1] == "et" { continue }                                  // « et tout »
            if w == "tu", k + 1 < a.count, ["vois", "sais"].contains(a[k + 1]) { continue }       // « tu vois »
            if w == "sais", k > 0, a[k - 1] == "tu" || slice(k - 1, k + 2) == ["je", "sais", "pas"] { continue }
            if w == "je", slice(k + 1, k + 3) == ["sais", "pas"] { continue }                     // « je sais pas »
            if w == "pas", slice(k - 2, k) == ["je", "sais"] { continue }
            if w == "trop", slice(k - 2, k) == ["sais", "pas"] { continue }
            if ["t'", "as"].contains(w), slice(k, k + 3).contains("capte") { continue }          // « t'as capté »
            if (w == "va" && slice(k + 1, k + 2) == ["dire"]) || (w == "dire" && slice(k - 1, k) == ["va"]) { continue }
            if w.count == 1, !isDigits(w) { continue }                                           // « l l'utilise »
            if numberWords.contains(w), hasDigits { continue }                                    // « trois » → « 3 »
            if let symbol = symbolWords[w], local.contains(symbol) { continue }                  // « arobase » → « @ »
            if isDigits(w) {
                if slice(k - 2, k).contains(w) || slice(k + 1, k + 3).contains(w) { continue }
                bad.append(raw[k].word)
                continue
            }
            let caps = isAllCaps(raw[k].word)
            let bare = w.replacingOccurrences(of: "'", with: "")
            if bare.count >= 2, !caps, joined.contains(bare) { continue }
            if !caps, functionWords.contains(w) { continue }
            if (after + before).contains(where: { similarWord(w, $0) }),
               !protectedWords.contains(w) || after.prefix(n + 2).contains(w) || before.contains(w) { continue }
            bad.append(raw[k].word)
        }
        return bad
    }

    /// Remet dans la sortie du modèle les passages dictés qu'il a supprimés sans raison. Renvoie la sortie
    /// inchangée si rien n'est à remettre, et les mots remis.
    static func restoreDropped(output: String, input: String) -> (text: String, restored: [String]) {
        let (rawLead, raw) = tokens(input)
        let (outLead, out) = tokens(output)
        let a = raw.map { foldWord($0.word) }, b = out.map { foldWord($0.word) }
        // Mot, séparateur, vient de la dictée, mot dicté aligné.
        var result: [(word: String, sep: String, fromInput: Bool, rawWord: String?)] = []
        var restored: [String] = []
        for op in opcodes(a, b) {
            switch op.tag {
            case .equal:
                for k in 0..<(op.j2 - op.j1) {
                    result.append((out[op.j1 + k].word, out[op.j1 + k].sep, false, raw[op.i1 + k].word))
                }
            case _ where (op.j2 - op.j1) - (op.i2 - op.i1) >= 3:
                // Le modèle a écrit au moins trois mots de plus que la dictée à cet endroit : il invente ou recopie
                // un autre passage (« I » → « I'm going to go to the gym »). On garde ce qui a été dicté.
                restored.append("+" + out[op.j1..<op.j2].map(\.word).joined(separator: " "))
                if !result.isEmpty, op.i1 > 0 { result[result.count - 1].sep = raw[op.i1 - 1].sep }
                for k in op.i1..<op.i2 where !hesitations.contains(a[k]) {
                    result.append((raw[k].word, raw[k].sep, true, raw[k].word))
                }
            case .insert:
                for k in op.j1..<op.j2 { result.append((out[k].word, out[k].sep, false, nil)) }
            case .delete, .replace:
                let bad = unexplained(a, raw, op.i1, op.i2, out, op.j1, op.j2)
                if bad.isEmpty {
                    for k in op.j1..<op.j2 { result.append((out[k].word, out[k].sep, false, nil)) }
                } else {
                    restored.append(bad.joined(separator: " "))
                    if !result.isEmpty, op.i1 > 0 { result[result.count - 1].sep = raw[op.i1 - 1].sep }
                    for k in op.i1..<op.i2 where !hesitations.contains(a[k]) {
                        result.append((raw[k].word, raw[k].sep, true, raw[k].word))
                    }
                }
            }
        }
        guard !restored.isEmpty else { return (output, []) }
        var text = !outLead.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || rawLead.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? outLead : rawLead
        var previousEnds = true, previousFromInput = false
        for (idx, item) in result.enumerated() {
            var word = item.word
            if idx == 0 {
                if word.first?.isLowercase == true, output.first?.isUppercase == true || input.first?.isUppercase == true {
                    word = word.prefix(1).uppercased() + word.dropFirst()
                }
            } else if previousFromInput, !item.fromInput, let rawWord = item.rawWord, !previousEnds,
                      word.first?.isUppercase == true, rawWord.first?.isLowercase == true {
                word = rawWord  // le modèle avait mis un point à la place du passage remis
            }
            previousFromInput = item.fromInput
            text += word + item.sep
            previousEnds = item.sep.range(of: "[.!?…]\\s*$", options: .regularExpression) != nil
        }
        text = text.replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
        return (text.trimmingCharacters(in: .whitespacesAndNewlines), restored)
    }

    // MARK: Alignement (difflib.SequenceMatcher de Python, sans éléments ignorés)

    enum OpTag { case equal, insert, delete, replace }

    static func opcodes(_ a: [String], _ b: [String]) -> [(tag: OpTag, i1: Int, i2: Int, j1: Int, j2: Int)] {
        var b2j: [String: [Int]] = [:]
        for (j, w) in b.enumerated() { b2j[w, default: []].append(j) }
        func longestMatch(_ alo: Int, _ ahi: Int, _ blo: Int, _ bhi: Int) -> (i: Int, j: Int, size: Int) {
            var besti = alo, bestj = blo, bestsize = 0
            var j2len: [Int: Int] = [:]
            for i in alo..<ahi {
                var next: [Int: Int] = [:]
                for j in b2j[a[i]] ?? [] {
                    if j < blo { continue }
                    if j >= bhi { break }
                    let k = (j2len[j - 1] ?? 0) + 1
                    next[j] = k
                    if k > bestsize { besti = i - k + 1; bestj = j - k + 1; bestsize = k }
                }
                j2len = next
            }
            return (besti, bestj, bestsize)
        }
        var queue = [(0, a.count, 0, b.count)]
        var blocks: [(i: Int, j: Int, size: Int)] = []
        while let (alo, ahi, blo, bhi) = queue.popLast() {
            let m = longestMatch(alo, ahi, blo, bhi)
            guard m.size > 0 else { continue }
            blocks.append(m)
            if alo < m.i, blo < m.j { queue.append((alo, m.i, blo, m.j)) }
            if m.i + m.size < ahi, m.j + m.size < bhi { queue.append((m.i + m.size, ahi, m.j + m.size, bhi)) }
        }
        blocks.sort { ($0.i, $0.j, $0.size) < ($1.i, $1.j, $1.size) }
        var merged: [(i: Int, j: Int, size: Int)] = []
        for m in blocks {
            if let last = merged.last, last.i + last.size == m.i, last.j + last.size == m.j {
                merged[merged.count - 1].size += m.size
            } else {
                merged.append(m)
            }
        }
        merged.append((a.count, b.count, 0))
        var ops: [(tag: OpTag, i1: Int, i2: Int, j1: Int, j2: Int)] = []
        var i = 0, j = 0
        for m in merged {
            if i < m.i, j < m.j { ops.append((.replace, i, m.i, j, m.j)) }
            else if i < m.i { ops.append((.delete, i, m.i, j, m.j)) }
            else if j < m.j { ops.append((.insert, i, m.i, j, m.j)) }
            i = m.i + m.size
            j = m.j + m.size
            if m.size > 0 { ops.append((.equal, m.i, i, m.j, j)) }
        }
        return ops
    }
}
