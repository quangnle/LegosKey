import Foundation

/// Giả lập ô nhập: "<" là phím xoá lùi, chữ/số là phím gõ, còn lại là phân cách.
func run(_ keys: String, _ opt: EngineOptions = EngineOptions()) -> String {
    var s = TypingSession(); s.options = opt
    var buf: [Character] = []
    func apply(_ e: Edit) {
        precondition(e.deletes <= buf.count, "xoá quá tay: \(keys)")
        buf.removeLast(e.deletes); buf += Array(e.insert)
    }
    for k in keys {
        if k == "<" {
            s.backspace(); if !buf.isEmpty { buf.removeLast() }
        } else if k.isLetter || k.isNumber {
            if let e = s.type(k) { apply(e) } else { buf.append(k) }
        } else {
            if let e = s.separator() { apply(e) }
            buf.append(k)
        }
    }
    return String(buf)
}

var failed = 0, total = 0
func check(_ keys: String, _ want: String, _ opt: EngineOptions = EngineOptions()) {
    total += 1
    let got = run(keys, opt)
    if got != want { failed += 1; print("FAIL  \(keys)  →  \(got)   (mong đợi \(want))") }
}
let vni = EngineOptions(method: .vni)
let modern = EngineOptions(modernTone: true)

// Câu thường gặp
check("tieengs Vieetj ", "tiếng Việt ")
check("tieesng Vieejt ", "tiếng Việt ")
check("tiengse vietej ", "tiếng việt ")
check("ddaay laf booj gox ", "đây là bộ gõ ")
check("toi ddang dungf bafn phims ", "toi đang dùng bàn phím ")
check("nguwowif dduwowcj truwowngf huwowngs ", "người được trường hướng ")
check("nguowif dduowcj truowngf ruwouj ", "người được trường rượu ")
check("truwongf nhwng twf thw ", "trường nhưng từ thư ")
check("khuyur khuya khuyeens nguyeenx thuyeenf ", "khuỷu khuya khuyến nguyễn thuyền ")
check("quyeets quoocs quys quaf quar quynhf quets quaan ", "quyết quốc quý quà quả quỳnh quét quân ")
check("gif giaf gieengs giuwax gieets ginf gioos giwax ", "gì già giếng giữa giết gìn giố giữa ")
check("ngoeof khoer ngoaif loanhj hoawcj xoayf ", "ngoèo khỏe ngoài loạnh hoặc xoày ")
check("hoaf thuys hoafn toanf ", "hòa thúy hoàn toàn ")
check("hoaf thuys khoer ", "hoà thuý khoẻ ", modern)
check("muaf cuar mias nghiax muwa ", "mùa của mía nghĩa mưa ")
check("yeeu yeen yeeus kyx lys ", "yêu yên yếu kỹ lý ")
check("uwu tieen uwowts thuowr ", "ưu tiên ướt thuở ")
check("ddawsk lawsk Kroong ", "đắk lắk Krông ")
check("VIEETJ NAM DDAIJ Dduwowngf Uwu ", "VIỆT NAM ĐẠI Đường Ưu ")
check("ddc ddt dangd dungs ", "đc đt đang dúng ")
check("vieetj, ddepj. ", "việt, đẹp. ")
check("oo aa ee ", "ô â ê ")

check("banj bajn thanhf thafnh thanfh ", "bạn bạn thành thành thành ")

// Đổi, xoá, huỷ dấu
check("hoafs hoafz masf ", "hóa hoa mà ")
check("ass aaa ooo ddd aww ww uww ", "as aa oo dd aw w uw ")
check("xooong tesst ", "xoong test ")
check("maftj ", "mạt ")

// Từ tiếng Anh trả về nguyên bản
for w in ["window", "user", "process", "class", "software", "google", "facebook", "banana",
          "canada", "hello", "with", "what", "want", "write", "string", "windows", "after",
          "first", "soft", "email", "world", "wow", "new", "view", "swift", "code",
          "docker", "tweet", "print", "exit", "server", "address", "mp3s", "2w", "center"] {
    check(w + " ", w + " ")
}

// Quy ước Telex: "ss" huỷ dấu sắc, muốn "ss" thì gõ "sss"
check("password passsword ", "pasword password ")

// Xoá lùi
check("vieetj<", "việ")
check("hoans<", "hoá")
check("hoans< ", "hóa ")
check("hoans<n", "hoán")
check("vieetj<<<<<", "")
check("vieetjf<", "viề")   // f đổi nặng thành huyền
check("vieet <j", "việt")
check("user <s", "users")
check("tieen  <<gs", "tiếng")
check("dduwowcj<c", "được")

// VNI
check("tie6ng1 Vie6t5 d9u7o7c5 ngu7o7i2 d9uo7c5 ", "tiếng Việt được người được ", vni)
check("a8n uo6ng1 nuo7c1 hoa8c5 thu73 d9a6y ", "ăn uống nước hoặc thử đây ", vni)
check("was user a11 b12 2026 ", "was user a1 b12 2026 ", vni)

// Gõ sai, xoá rồi gõ lại
check("bajj<jn banjj<<nj thaff<fnh ", "bạn bạn thành ")
check("aaa<an ddd<d", "ân đ")
check("thafnhh<", "thành")
check("bajnn<", "bạn")
check("gioox<uwax", "giữa")
check("user <", "user")
check("ddkis ", "đkis ")

// Ngẫu nhiên: gõ bừa rồi xoá, chữ gõ lại phải giống hệt như gõ mới.
let pool = Array("aaeoouiwsfrxjzddnhgtcmbp")
let words = ["banj", "thanhf", "tieengs", "vieetj", "dduwowcj", "nguwowif", "ddang", "hoaf", "quyeets", "giuwax"]
let lock = NSLock()
let chunks = 4, perChunk = 50_000
DispatchQueue.concurrentPerform(iterations: chunks) { _ in
    var rng = SystemRandomNumberGenerator()
    var bad: [String] = []
    for _ in 0..<perChunk {
        let junk = String((0..<Int.random(in: 1...9, using: &rng)).map { _ in pool.randomElement(using: &rng)! })
        let shown = run(junk)
        let target = words.randomElement(using: &rng)!
        // Phím xoá luôn xoá đúng một ký tự.
        let one = run(junk + "<")
        // Xoá sạch rồi gõ lại.
        let all = run(junk + String(repeating: "<", count: shown.count) + target)
        // Xoá tới khi chỉ còn phần đầu của từ muốn gõ, rồi gõ tiếp ("dd" đã hiện ra thì giữ nguyên).
        var keep = zip(shown, target).prefix { $0 == $1 }.count
        if run(String(target.prefix(keep))) != String(target.prefix(keep)) { keep = 0 }
        let part = run(junk + String(repeating: "<", count: shown.count - keep) + target.dropFirst(keep))
        let want = run(target)
        if one != String(shown.dropLast()) || all != want || (keep < shown.count && part != want) {
            bad.append("FAIL  \(junk) (\(shown)) + \(target): \(one) | \(all) | \(part)")
        }
    }
    lock.lock(); total += perChunk; failed += bad.count; bad.prefix(5).forEach { print($0) }; lock.unlock()
}

print("\(total - failed)/\(total) test đạt")
exit(failed == 0 ? 0 : 1)
