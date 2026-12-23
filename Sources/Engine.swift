import Foundation

/// Engine gõ tiếng Việt: không phụ thuộc macOS, không lưu hay gửi gì ra ngoài.

enum InputMethod: Int { case telex = 0, vni = 1 }

struct EngineOptions {
    var method: InputMethod = .telex
    /// true: hoà, thuý. false: hòa, thúy.
    var modernTone = false
    /// Từ không thể là tiếng Việt thì trả lại đúng các phím đã gõ.
    var restoreInvalid = true
}

// MARK: - Bảng âm vị

private enum VN {
    static let toned: [Character: [Character]] = [
        "a": Array("aáàảãạ"), "ă": Array("ăắằẳẵặ"), "â": Array("âấầẩẫậ"),
        "e": Array("eéèẻẽẹ"), "ê": Array("êếềểễệ"), "i": Array("iíìỉĩị"),
        "o": Array("oóòỏõọ"), "ô": Array("ôốồổỗộ"), "ơ": Array("ơớờởỡợ"),
        "u": Array("uúùủũụ"), "ư": Array("ưứừửữự"), "y": Array("yýỳỷỹỵ"),
    ]
    static func isVowel(_ c: Character) -> Bool { toned[c] != nil }

    static func plain(_ c: Character) -> Character {
        switch c {
        case "ă", "â": return "a"
        case "ê": return "e"
        case "ô", "ơ": return "o"
        case "ư": return "u"
        default: return c
        }
    }

    static let initials: Set<String> = [
        "", "b", "c", "ch", "d", "đ", "g", "gh", "gi", "h", "k", "kh", "kr", "l", "m", "n",
        "ng", "ngh", "nh", "p", "ph", "qu", "r", "s", "t", "th", "tr", "v", "x",
    ]

    static let rimes: [[Character]] = """
        a ai ao au ay ac ach am an ang anh ap at
        ăc ăm ăn ăng ăp ăt ăk âu ây âc âm ân âng âp ât
        e eo ec em en eng ep et ê êu êch êm ên ênh êp êt
        i ia iu ich im in inh ip it iêu iêc iêm iên iêng iêp iêt
        o oi oc om on ong op ot ô ôi ôc ôm ôn ông ôp ôt ơ ơi ơm ơn ơp ơt
        oa oai oao oay oac oach oam oan oang oanh oap oat oăc oăm oăn oăng oăp oăt
        oe oeo oem oen oet
        u ua ui uc um un ung up ut uân uâng uât uây uê uêch uên uênh uêt uơ
        uôi uôc uôm uôn uông uôt uy uya uyu uych uyn uynh uyp uyt uyên uyêt
        ư ưa ưi ưu ưc ưm ưng ưt ươi ươu ươc ươm ươn ương ươp ươt
        y yêu yêm yên yêng yêt
        """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(Array.init)

    /// Chỉ đứng sau "qu".
    static let quRimes: [[Character]] = ["ynh", "ych", "yt", "yn", "yp", "yu"].map(Array.init)
}

// MARK: - Trạng thái một từ

struct Word {
    private struct Key { var ch: Character; var seq: Int }
    private struct Letter {
        var base: Character
        var upper: Bool
        var keys: [Key]
        var fromW = false
    }
    private enum Mode {
        case composing
        /// Người dùng đã huỷ dấu (vd "ass" → "as"): gõ nguyên văn cho tới khi xoá lùi hoặc hết từ.
        case literal
        /// Đã kết thúc và không phải tiếng Việt: trả lại đúng phím đã gõ.
        case raw
    }

    private var letters: [Letter] = []
    private var tone = 0
    private var toneKeys: [Key] = []
    private var mode = Mode.composing
    private var seq = 0

    var isEmpty: Bool { letters.isEmpty }

    // MARK: Phân tích âm tiết

    private struct Parts { var nucleus: Range<Int>; var hasCoda: Bool }

    private var parts: Parts {
        let n = letters.count
        var i = 0
        while i < n, !VN.isVowel(letters[i].base) { i += 1 }
        if i == 1, n > 1, letters[0].base == "q", letters[1].base == "u" {
            i = 2
        } else if i == 1, n > 2, letters[0].base == "g", letters[1].base == "i",
                  VN.isVowel(letters[2].base) {
            i = 2
        }
        var j = i
        while j < n, VN.isVowel(letters[j].base) { j += 1 }
        return Parts(nucleus: i..<j, hasCoda: j < n)
    }

    private var hasNucleus: Bool { !parts.nucleus.isEmpty }

    /// final = true: phải là âm tiết trọn vẹn. false: chỉ cần còn gõ tiếp thành âm tiết được.
    private func isValid(final: Bool) -> Bool {
        let split = parts.nucleus.lowerBound
        let bases = letters.map(\.base)
        let initial = String(bases[..<split])
        let rime = Array(bases[split...])

        if rime.isEmpty {
            // Viết tắt kiểu "đc", "đt".
            if bases.first == "đ" { return true }
            return VN.initials.contains(where: { $0.hasPrefix(initial) })
        }
        // Gõ riêng một chữ cái như "ă", "â".
        if final, letters.count == 1 { return true }
        if final, hasIllegalStopTone { return false }
        if Self.matches(initial: initial, rime: rime, final: final) { return true }
        // "giêng" = g + iêng
        if initial == "gi" {
            return Self.matches(initial: "g", rime: ["i"] + rime, final: final)
        }
        return false
    }

    /// Âm cuối tắc (c, ch, p, t) chỉ đi với sắc hoặc nặng.
    private var hasIllegalStopTone: Bool {
        guard (2...4).contains(tone), parts.hasCoda, let last = letters.last?.base else { return false }
        let coda = String(letters[parts.nucleus.upperBound...].map(\.base))
        return coda == "ch" || "cptk".contains(last)
    }

    private static func matches(initial: String, rime: [Character], final: Bool) -> Bool {
        guard VN.initials.contains(initial), let first = rime.first else { return false }
        switch initial {
        case "c": if "eêiy".contains(first) { return false }
        case "g": if "eêy".contains(first) { return false }
        case "ng": if "eêi".contains(first) { return false }
        case "gh", "ngh": if !"eêi".contains(first) { return false }
        case "kr": if !"oô".contains(first) { return false }
        default: break
        }
        if final, rime == ["u", "ơ"], !["h", "th", "kh"].contains(initial) { return false }
        let table = initial == "qu" ? VN.rimes + VN.quRimes : VN.rimes
        if final { return table.contains(rime) }
        return table.contains { full in
            full.count >= rime.count && zip(rime, full).allSatisfy { $0 == $1 || $0 == VN.plain($1) }
        }
    }

    // MARK: Hiển thị

    private var rawKeys: [Character] {
        (letters.flatMap(\.keys) + toneKeys).sorted { $0.seq < $1.seq }.map(\.ch)
    }

    private func toneIndex(modern: Bool) -> Int? {
        let p = parts
        guard !p.nucleus.isEmpty else { return nil }
        let start = p.nucleus.lowerBound
        let bases = letters[p.nucleus].map(\.base)
        if let k = bases.lastIndex(where: { "ăâêôơư".contains($0) }) {
            // "ưu", "ưa": dấu ở ư. "ươ": dấu ở ơ (được đánh dấu sau cùng).
            return start + k
        }
        switch bases.count {
        case 1: return start
        case 2:
            if p.hasCoda { return start + 1 }
            return start + (modern && ["oa", "oe", "uy"].contains(String(bases)) ? 1 : 0)
        default: return start + 1
        }
    }

    func display(_ opt: EngineOptions) -> String {
        let ti = tone == 0 ? nil : toneIndex(modern: opt.modernTone)
        var out = ""
        for (i, l) in letters.enumerated() {
            let c = i == ti ? (VN.toned[l.base]?[tone] ?? l.base) : l.base
            out += l.upper ? String(c).uppercased() : String(c)
        }
        return out
    }

    // MARK: Nhận phím

    mutating func feed(_ ch: Character, _ opt: EngineOptions) {
        seq += 1
        let key = Key(ch: ch, seq: seq)
        // Đã huỷ dấu, hoặc phần đang có không thể là tiếng Việt: giữ nguyên, chỉ thêm chữ.
        guard case .composing = mode, isEmpty || isValid(final: false) else { append(key); return }

        if let c = opt.method == .telex ? telex(key) : vni(key) {
            if case .literal = c.mode { self = c; return }
            if c.isValid(final: false) { self = c; return }
        }
        let abbreviation = letters.first?.base == "đ" && !hasNucleus // "đkí"
        append(key)
        normalizeHorn()
        if abbreviation, !isValid(final: false) { mode = .literal }
    }

    private mutating func append(_ key: Key) {
        let lower = Character(key.ch.lowercased())
        letters.append(Letter(base: lower, upper: lower != key.ch, keys: [key]))
    }

    private func telex(_ key: Key) -> Word? {
        switch Character(key.ch.lowercased()) {
        case "s": return withTone(1, key)
        case "f": return withTone(2, key)
        case "r": return withTone(3, key)
        case "x": return withTone(4, key)
        case "j": return withTone(5, key)
        case "z": return clearingTone(key)
        case "a": return withHat(["a"], key)
        case "e": return withHat(["e"], key)
        case "o": return withHat(["o"], key)
        case "d": return withStroke(key)
        case "w": return withHorn(key, u: true, o: true, a: true) ?? withStandaloneW(key)
        default: return nil
        }
    }

    private func vni(_ key: Key) -> Word? {
        switch key.ch {
        case "1", "2", "3", "4", "5": return withTone(Int(String(key.ch))!, key)
        case "0": return clearingTone(key)
        case "6": return withHat(["a", "e", "o"], key)
        case "7": return withHorn(key, u: true, o: true, a: false)
        case "8": return withHorn(key, u: false, o: false, a: true)
        case "9": return withStroke(key)
        default: return nil
        }
    }

    /// Gõ lặp phím dấu: bỏ dấu, thêm chính phím đó, rồi gõ nguyên văn.
    private func undone(_ key: Key, _ change: (inout Word) -> Void) -> Word {
        var w = self
        change(&w)
        w.append(key)
        w.mode = .literal
        return w
    }

    private func withTone(_ t: Int, _ key: Key) -> Word? {
        guard hasNucleus else { return nil }
        if tone == t { return undone(key) { $0.tone = 0; $0.toneKeys = [] } }
        var w = self
        w.tone = t
        w.toneKeys.append(key)
        return w
    }

    private func clearingTone(_ key: Key) -> Word? {
        guard tone != 0 else { return nil }
        var w = self
        w.tone = 0
        w.toneKeys.append(key)
        return w
    }

    private func withHat(_ family: Set<Character>, _ key: Key) -> Word? {
        guard let i = parts.nucleus.last(where: { family.contains(VN.plain(letters[$0].base)) })
        else { return nil }
        let hats: [Character: Character] = ["a": "â", "e": "ê", "o": "ô"]
        let plain = VN.plain(letters[i].base), hat = hats[plain]!
        if letters[i].base == hat { return undone(key) { $0.letters[i].base = plain } }
        var w = self
        w.letters[i].base = hat
        w.letters[i].keys.append(key)
        // ươ → uô
        if hat == "ô", i > 0, w.letters[i - 1].base == "ư" { w.letters[i - 1].base = "u" }
        return w
    }

    private func withStroke(_ key: Key) -> Word? {
        guard let first = letters.first, letters.count == 1 || hasNucleus else { return nil }
        if first.base == "đ" { return undone(key) { $0.letters[0].base = "d" } }
        guard first.base == "d" else { return nil }
        var w = self
        w.letters[0].base = "đ"
        w.letters[0].keys.append(key)
        return w
    }

    private func withHorn(_ key: Key, u: Bool, o: Bool, a: Bool) -> Word? {
        let nucleus = parts.nucleus
        func family(_ i: Int) -> Character { VN.plain(letters[i].base) }
        func find(_ c: Character) -> Int? { nucleus.first { family($0) == c } }

        // uo → ươ
        if u, o, let i = find("u"), nucleus.contains(i + 1), family(i + 1) == "o" {
            if letters[i + 1].base == "ơ" {
                return undone(key) { $0.letters[i].base = "u"; $0.letters[i + 1].base = "o" }
            }
            var w = self
            w.letters[i + 1].base = "ơ"
            w.letters[i + 1].keys.append(key)
            w.normalizeHorn()
            return w
        }

        let target: Int?, mark: Character
        if u, let i = find("u"), i == nucleus.lowerBound { (target, mark) = (i, "ư") }
        else if a, let i = find("a") { (target, mark) = (i, "ă") }
        else if o, let i = find("o") { (target, mark) = (i, "ơ") }
        else { return nil }

        guard let i = target else { return nil }
        if letters[i].base == mark {
            if letters[i].fromW, i == letters.count - 1 {
                // "ww" → "w"
                var w = self
                w.letters[i].base = "w"
                w.mode = .literal
                return w
            }
            return undone(key) { $0.letters[i].base = VN.plain(mark) }
        }
        var w = self
        w.letters[i].base = mark
        w.letters[i].keys.append(key)
        return w
    }

    /// "tw" → "tư"
    private func withStandaloneW(_ key: Key) -> Word? {
        let isGi = letters.count == 2 && letters[0].base == "g" && letters[1].base == "i"
        guard !hasNucleus || isGi else { return nil }
        var w = self
        w.letters.append(Letter(base: "ư", upper: key.ch == "W", keys: [key], fromW: true))
        return w
    }

    /// "uơ" và "ưo" thành "ươ" khi có chữ theo sau (được, người); đứng cuối thì là "uơ" (thuở).
    private mutating func normalizeHorn() {
        let nucleus = parts.nucleus
        guard let i = nucleus.first(where: { VN.plain(letters[$0].base) == "u" }),
              nucleus.contains(i + 1) else { return }
        let (x, y) = (letters[i].base, letters[i + 1].base)
        guard y == "ơ" || (x == "ư" && y == "o") else { return }
        if i + 2 < letters.count {
            letters[i].base = "ư"
            letters[i + 1].base = "ơ"
        } else if y == "ơ" {
            letters[i].base = "u"
        }
    }

    // MARK: Xoá lùi, kết thúc từ

    /// Bỏ chữ cuối. Phần còn lại được coi như vừa gõ mới: không giữ lại trạng thái huỷ dấu
    /// hay các phím đã mất tác dụng, nhờ vậy gõ lại luôn bỏ dấu được.
    /// `remaining` là phần chữ còn trên màn hình: dấu thanh không còn thấy ở đó thì cũng quên luôn.
    mutating func deleteLast(remaining: String) {
        guard !letters.isEmpty else { return }
        letters.removeLast()
        if letters.isEmpty { self = Word(); return }
        let marks: Set<Unicode.Scalar> = ["\u{301}", "\u{300}", "\u{309}", "\u{303}", "\u{323}"]
        if !remaining.decomposedStringWithCanonicalMapping.unicodeScalars.contains(where: marks.contains) { tone = 0 }
        if tone == 0 { toneKeys = [] }
        for i in letters.indices where letters[i].base.isASCII {
            let l = letters[i]
            letters[i].keys = [Key(ch: l.upper ? Character(l.base.uppercased()) : l.base, seq: l.keys[0].seq)]
        }
        mode = .composing
    }

    /// Gọi khi gặp dấu cách, dấu câu: từ không hợp lệ thì trả lại phím gốc.
    mutating func finish(_ opt: EngineOptions) {
        guard opt.restoreInvalid, case .composing = mode, !letters.isEmpty, !isValid(final: true) else { return }
        let keys = rawKeys
        self = Word()
        for k in keys { seq += 1; append(Key(ch: k, seq: seq)) }
        mode = .raw
    }
}

// MARK: - Phiên gõ

/// Thay đổi cần áp lên ô nhập: xoá `deletes` ký tự rồi chèn `insert`.
struct Edit: Equatable {
    var deletes: Int
    var insert: String
}

/// Theo dõi từ đang gõ và vài từ trước đó, để xoá lùi qua dấu cách vẫn sửa được dấu.
/// `screen` là phần của từ đang thật sự hiện trên màn hình; mọi thay đổi đều tính từ đó.
struct TypingSession {
    var options = EngineOptions() { didSet { reset() } }
    private struct Entry { var word = Word(); var screen = "" }
    private var current = Entry()
    /// nil là một dấu phân cách.
    private var history: [Entry?] = []

    mutating func reset() {
        current = Entry()
        history = []
    }

    /// nil: để phím đi qua bình thường. Có Edit: chặn phím và áp Edit.
    mutating func type(_ ch: Character) -> Edit? {
        let before = current.screen
        current.word.feed(ch, options)
        current.screen = current.word.display(options)
        return current.screen == before + String(ch) ? nil : Self.diff(before, current.screen)
    }

    /// Phím phân cách luôn được đi qua, sau khi áp Edit (nếu có).
    mutating func separator() -> Edit? {
        let before = current.screen
        current.word.finish(options)
        current.screen = current.word.display(options)
        let after = current.screen
        if !current.word.isEmpty { history.append(current) }
        history.append(nil)
        if history.count > 40 { history.removeFirst(history.count - 40) }
        current = Entry()
        return after == before ? nil : Self.diff(before, after)
    }

    /// Phím xoá lùi luôn được đi qua và xoá đúng một ký tự; ở đây chỉ ghi nhận theo.
    mutating func backspace() {
        if !current.word.isEmpty {
            current.screen.removeLast()
            current.word.deleteLast(remaining: current.screen)
            return
        }
        guard let top = history.last, case .none = top else { reset(); return }
        history.removeLast()
        if let entry = history.last, let entry {
            history.removeLast()
            current = entry
        }
    }

    private static func diff(_ a: String, _ b: String) -> Edit {
        let x = Array(a), y = Array(b)
        var i = 0
        while i < x.count, i < y.count, x[i] == y[i] { i += 1 }
        return Edit(deletes: x.count - i, insert: String(y[i...]))
    }
}
