import Foundation

/// X's weighted post length, from twitter-text's config v3
/// (https://github.com/twitter/twitter-text/blob/master/config/v3.json):
/// - text is NFC-normalized before counting;
/// - `ranges` give a weight of 1 (100 / `scale` 100) to U+0000–U+10FF,
///   U+2000–U+200D, U+2010–U+201F and U+2032–U+2037, and `defaultWeight` 2 to
///   every other Unicode scalar (CJK, most emoji, combining marks outside Latin);
/// - an emoji sequence counts as one emoji of weight 2 (`emojiParsingEnabled`,
///   `defaultWeight`), however many scalars or joiners it uses;
/// - each URL X recognises counts 23 (`transformedURLLength`);
/// - the limit is 280 (`maxWeightedTweetLength`).
///
/// URL shapes follow twitter-text's `extractUrlsWithIndices` (protocol or bare
/// domain, optional port/path/query/fragment, trailing punctuation excluded).
/// The TLD check is the one simplification: two or more Latin letters or a
/// punycode label, instead of twitter-text's full IANA list.
public enum PostLength {
    public static let limit = 280

    private static let urlLength = 23
    private static let defaultWeight = 2
    private static let weightOneRanges: [ClosedRange<UInt32>] = [
        0...4351,      // U+0000–U+10FF
        8192...8205,   // U+2000–U+200D
        8208...8223,   // U+2010–U+201F
        8242...8247,   // U+2032–U+2037
    ]

    /// The sequence pattern from twitter-text's generated `TwitterTextEmojiRegex`
    /// (java/src/main/java/com/twitter/twittertext/TwitterTextEmojiRegex.java), with
    /// its UTF-16 escapes decoded to Unicode scalars. It covers ZWJ sequences,
    /// skin-tone modifiers, keycaps, flags and tag sequences as one emoji each.
    private static let emojiPattern = #"(?:👨🏻‍🤝‍👨[🏼-🏿]|👨🏼‍🤝‍👨[🏻🏽-🏿]|👨🏽‍🤝‍👨[🏻🏼🏾🏿]|👨🏾‍🤝‍👨[🏻-🏽🏿]|👨🏿‍🤝‍👨[🏻-🏾]|👩🏻‍🤝‍👨[🏼-🏿]|👩🏻‍🤝‍👩[🏼-🏿]|👩🏼‍🤝‍👨[🏻🏽-🏿]|👩🏼‍🤝‍👩[🏻🏽-🏿]|👩🏽‍🤝‍👨[🏻🏼🏾🏿]|👩🏽‍🤝‍👩[🏻🏼🏾🏿]|👩🏾‍🤝‍👨[🏻-🏽🏿]|👩🏾‍🤝‍👩[🏻-🏽🏿]|👩🏿‍🤝‍👨[🏻-🏾]|👩🏿‍🤝‍👩[🏻-🏾]|🧑🏻‍🤝‍🧑[🏻-🏿]|🧑🏼‍🤝‍🧑[🏻-🏿]|🧑🏽‍🤝‍🧑[🏻-🏿]|🧑🏾‍🤝‍🧑[🏻-🏿]|🧑🏿‍🤝‍🧑[🏻-🏿]|🧑‍🤝‍🧑|👫[🏻-🏿]|👬[🏻-🏿]|👭[🏻-🏿]|[👫-👭])|[👨👩🧑][🏻-🏿]?‍(?:⚕️|⚖️|✈️|[🌾🍳🎓🎤🎨🏫🏭💻💼🔧🔬🚀🚒🦯-🦳🦼🦽])|[⛹🏋🏌🕴🕵]([️🏻-🏿]‍[♀♂]️)|[🏃🏄🏊👮👱👳👷💁💂💆💇🙅-🙇🙋🙍🙎🚣🚴-🚶🤦🤵🤷-🤹🤽🤾🦸🦹🧍-🧏🧖-🧝][🏻-🏿]?‍[♀♂]️|(?:👨‍❤️‍💋‍👨|👩‍❤️‍💋‍[👨👩]|👨‍👨‍👦‍👦|👨‍👨‍👧‍[👦👧]|👨‍👩‍👦‍👦|👨‍👩‍👧‍[👦👧]|👩‍👩‍👦‍👦|👩‍👩‍👧‍[👦👧]|👨‍❤️‍👨|👩‍❤️‍[👨👩]|🏳️‍⚧️|👨‍👦‍👦|👨‍👧‍[👦👧]|👨‍👨‍[👦👧]|👨‍👩‍[👦👧]|👩‍👦‍👦|👩‍👧‍[👦👧]|👩‍👩‍[👦👧]|🏳️‍🌈|🏴‍☠️|👯‍♀️|👯‍♂️|🤼‍♀️|🤼‍♂️|🧞‍♀️|🧞‍♂️|🧟‍♀️|🧟‍♂️|🐕‍🦺|👁‍🗨|👨‍[👦👧]|👩‍[👦👧])|[#*0-9]️?⃣|(?:[©®™♟]️)|[‼⁉ℹ↔-↙↩↪⌚⌛⌨⏏⏭-⏯⏱⏲⏸-⏺Ⓜ▪▫▶◀◻-◾☀-☄☎☑☔☕☘☠☢☣☦☪☮☯☸-☺♀♂♈-♓♠♣♥♦♨♻♿⚒-⚗⚙⚛⚜⚠⚡⚧⚪⚫⚰⚱⚽⚾⛄⛅⛈⛏⛑⛓⛔⛩⛪⛰-⛵⛸⛺⛽✂✈✉✏✒✔✖✝✡✳✴❄❇❗❣❤➡⤴⤵⬅-⬇⬛⬜⭐⭕〰〽㊗㊙🀄🅰🅱🅾🅿🈂🈚🈯🈷🌡🌤-🌬🌶🍽🎖🎗🎙-🎛🎞🎟🏍🏎🏔-🏟🏳🏵🏷🐿👁📽🕉🕊🕯🕰🕳🕶-🕹🖇🖊-🖍🖥🖨🖱🖲🖼🗂-🗄🗑-🗓🗜-🗞🗡🗣🗨🗯🗳🗺🛋🛍-🛏🛠-🛥🛩🛰🛳](?:️|(?!︎))|(?:[☝⛷⛹✌✍🏋🏌🕴🕵🖐](?:️|(?!︎))|[✊✋🎅🏂-🏄🏇🏊👂👃👆-👐👦-👩👮👰-👸👼💁-💃💅-💇💪🕺🖕🖖🙅-🙇🙋-🙏🚣🚴-🚶🛀🛌🤏🤘-🤜🤞🤟🤦🤰-🤹🤽🤾🦵🦶🦸🦹🦻🧍-🧏🧑-🧝])[🏻-🏿]?|(?:🏴󠁧󠁢󠁥󠁮󠁧󠁿|🏴󠁧󠁢󠁳󠁣󠁴󠁿|🏴󠁧󠁢󠁷󠁬󠁳󠁿|🇦[🇨-🇬🇮🇱🇲🇴🇶-🇺🇼🇽🇿]|🇧[🇦🇧🇩-🇯🇱-🇴🇶-🇹🇻🇼🇾🇿]|🇨[🇦🇨🇩🇫-🇮🇰-🇵🇷🇺-🇿]|🇩[🇪🇬🇯🇰🇲🇴🇿]|🇪[🇦🇨🇪🇬🇭🇷-🇺]|🇫[🇮-🇰🇲🇴🇷]|🇬[🇦🇧🇩-🇮🇱-🇳🇵-🇺🇼🇾]|🇭[🇰🇲🇳🇷🇹🇺]|🇮[🇨-🇪🇱-🇴🇶-🇹]|🇯[🇪🇲🇴🇵]|🇰[🇪🇬-🇮🇲🇳🇵🇷🇼🇾🇿]|🇱[🇦-🇨🇮🇰🇷-🇻🇾]|🇲[🇦🇨-🇭🇰-🇿]|🇳[🇦🇨🇪-🇬🇮🇱🇴🇵🇷🇺🇿]|🇴🇲|🇵[🇦🇪-🇭🇰-🇳🇷-🇹🇼🇾]|🇶🇦|🇷[🇪🇴🇸🇺🇼]|🇸[🇦-🇪🇬-🇴🇷-🇹🇻🇽-🇿]|🇹[🇦🇨🇩🇫-🇭🇯-🇴🇷🇹🇻🇼🇿]|🇺[🇦🇬🇲🇳🇸🇾🇿]|🇻[🇦🇨🇪🇬🇮🇳🇺]|🇼[🇫🇸]|🇽🇰|🇾[🇪🇹]|🇿[🇦🇲🇼]|[⏩-⏬⏰⏳♾⛎✅✨❌❎❓-❕➕-➗➰➿🃏🆎🆑-🆚🇦-🇿🈁🈲-🈶🈸-🈺🉐🉑🌀-🌠🌭-🌵🌷-🍼🍾-🎄🎆-🎓🎠-🏁🏅🏆🏈🏉🏏-🏓🏠-🏰🏴🏸-🐾👀👄👅👑-👥👪👯👹-👻👽-💀💄💈-💩💫-📼📿-🔽🕋-🕎🕐-🕧🖤🗻-🙄🙈-🙊🚀-🚢🚤-🚳🚷-🚿🛁-🛅🛐-🛒🛕🛫🛬🛴-🛺🟠-🟫🤍🤎🤐-🤗🤝🤠-🤥🤧-🤯🤺🤼🤿-🥅🥇-🥱🥳-🥶🥺-🦢🦥-🦪🦮-🦴🦷🦺🦼-🧊🧐🧞-🧿🩰-🩳🩸-🩺🪀-🪂🪐-🪕])|️"#

    /// Protocol URLs (including IPv4 hosts), plus bare domains twitter-text extracts
    /// without a protocol. The trailing lookahead keeps a bare domain out of e-mail
    /// addresses and longer words; paths stop at whitespace or quotes.
    private static let urlPattern = #"(?i)(?<![\p{L}\p{N}@_\-./＠＃$])(?:(?:https?://(?:(?:[A-Za-z0-9](?:[A-Za-z0-9_\-]*[A-Za-z0-9])?\.)+(?:[A-Za-z]{2,}|xn--[A-Za-z0-9\-]+)|(?:\d{1,3}\.){3}\d{1,3})|(?:[A-Za-z0-9](?:[A-Za-z0-9_\-]*[A-Za-z0-9])?\.)+(?:[A-Za-z]{2,}|xn--[A-Za-z0-9\-]+))(?![A-Za-z0-9_\-@])(?::\d+)?(?:[/?#][^\s<>"]*)?)"#

    private static let emojiRegex = try? NSRegularExpression(pattern: emojiPattern)
    private static let urlRegex = try? NSRegularExpression(pattern: urlPattern)

    /// The tweet length X enforces for this text, in characters where Latin text
    /// is 1, CJK and emoji are 2, and a link is 23.
    public static func weightedLength(of text: String) -> Int {
        let normalized = text.precomposedStringWithCanonicalMapping
        let ns = normalized as NSString
        let length = ns.length
        guard length > 0 else { return 0 }

        let urls = entityLengths(in: normalized, regex: urlRegex, trailing: trimURL)
        let emojis = entityLengths(in: normalized, regex: emojiRegex, trailing: { $0 })
        var weighted = 0
        var offset = 0
        while offset < length {
            if let urlLength = urls[offset] {
                weighted += Self.urlLength
                offset += max(urlLength, 1)
                continue
            }
            if let emojiLength = emojis[offset] {
                weighted += defaultWeight
                offset += max(emojiLength, 1)
                continue
            }
            let unit = ns.character(at: offset)
            let scalar: UInt32
            var step = 1
            if unit >= 0xD800, unit <= 0xDBFF, offset + 1 < length {
                let next = ns.character(at: offset + 1)
                if next >= 0xDC00, next <= 0xDFFF {
                    scalar = 0x10000 + (UInt32(unit - 0xD800) << 10) + UInt32(next - 0xDC00)
                    step = 2
                } else {
                    scalar = UInt32(unit)
                }
            } else {
                scalar = UInt32(unit)
            }
            weighted += weightOneRanges.contains { $0.contains(scalar) } ? 1 : defaultWeight
            offset += step
        }
        return weighted
    }

    /// "main.swift" and "package.json" look like bare domains but end in no real one: X
    /// counts their letters. (Not listed: .py, .md, .rs and others that are countries.)
    private static let fileEndings: Set<String> = ["json", "js", "jsx", "tsx", "swift", "txt", "html", "css", "jpg", "jpeg",
                                                   "png", "gif", "pdf", "cpp", "java", "yml", "yaml", "xml", "csv", "exe", "apk", "ipa"]
    private static func isFileName(_ match: String) -> Bool {
        guard !match.contains("/"), let ending = match.split(separator: ".").last else { return false }
        return fileEndings.contains(ending.lowercased())
    }

    /// Start (UTF-16 offset) to length of every non-overlapping match. URLs win over
    /// an emoji at the same offset, as in twitter-text's `parseTweet`.
    private static func entityLengths(in text: String, regex: NSRegularExpression?,
                                      trailing: (String) -> String) -> [Int: Int] {
        guard let regex else { return [:] }
        let ns = text as NSString
        var out: [Int: Int] = [:]
        let whole = NSRange(location: 0, length: ns.length)
        for match in regex.matches(in: text, range: whole) {
            let raw = ns.substring(with: match.range)
            let kept = trailing(raw)
            guard !kept.isEmpty, !isFileName(kept) else { continue }
            out[match.range.location] = (kept as NSString).length
        }
        return out
    }

    /// Drops trailing punctuation and unbalanced closing brackets, so
    /// "see (https://example.com/a)." counts the URL, not the sentence around it.
    private static func trimURL(_ raw: String) -> String {
        var s = raw
        while let last = s.last {
            if [".", ",", "!", "?", ";", ":", "'", "\"", "…"].contains(last) {
                s.removeLast()
                continue
            }
            if last == ")" || last == "]" {
                let open: Character = last == ")" ? "(" : "["
                let opens = s.reduce(0) { $0 + ($1 == open ? 1 : 0) }
                let closes = s.reduce(0) { $0 + ($1 == last ? 1 : 0) }
                if closes > opens {
                    s.removeLast()
                    continue
                }
            }
            break
        }
        return s
    }
}
