import Foundation

// Finding a stop by Latin letters ("jeju sicheong", "terminal").
//
// The catalog has only Korean stop names (TAGO's `nodenm`); there is no
// official English name to search. Two search-only aids are derived here, on
// the phone, as pure functions of the Korean name:
//
//   1. A romanised key by the Revised Romanization of Korean (국립국어원 고시
//      제2000-8호, 2000-07-07): the letter table of 제2장, and the sound changes
//      of 제3장 제1항 that the notice itself lists (liaison, nasalisation,
//      ㄴㄹ/ㄹㄴ → ll). Both the letter-by-letter key and the sound-changed key
//      are indexed, because a sign reader may type either.
//   2. A glossary of facility words (airport → 공항). It turns a query word
//      into the Korean term to look for. It never produces a name.
//
// Neither is ever displayed: a result row shows the official Korean name.
// Chinese and Japanese queries are not served here (no dictionary-free mapping
// from Hangul exists); they stay on the curated `TouristStopGuides`.

public enum StopNameRomanizer {
    private static let initials = ["g", "kk", "n", "d", "tt", "r", "m", "b", "pp", "s", "ss", "", "j", "jj", "ch", "k", "t", "p", "h"]
    private static let medials = ["a", "ae", "ya", "yae", "eo", "e", "yeo", "ye", "o", "wa", "wae", "oe", "yo", "u", "wo", "we", "wi", "yu", "eu", "ui", "i"]
    /// Final consonants as pronounced at the end of a syllable (제2장 제2항).
    private static let finals = ["", "k", "k", "k", "n", "n", "n", "t", "l", "k", "m", "l", "l", "l", "p", "l", "m", "p", "p", "t", "t", "ng", "t", "t", "k", "t", "p", "t"]
    /// A final consonant carried over to a following vowel (liaison), by final index.
    /// Compound finals carry their second letter; ㅇ (21) and ㅎ (27) are not carried.
    private static let carried: [Int: (stays: String, moves: String)] = [
        1: ("", "g"), 2: ("", "kk"), 3: ("k", "s"), 4: ("", "n"), 5: ("n", "j"), 7: ("", "d"), 8: ("", "r"),
        9: ("l", "g"), 10: ("l", "m"), 11: ("l", "b"), 12: ("l", "s"), 13: ("l", "t"), 14: ("l", "p"),
        16: ("", "m"), 17: ("", "b"), 18: ("p", "s"), 19: ("", "s"), 20: ("", "ss"), 22: ("", "j"),
        23: ("", "ch"), 24: ("", "k"), 25: ("", "t"), 26: ("", "p"),
    ]

    private struct Syllable {
        let initial: Int
        let medial: Int
        let final: Int
    }

    private enum Unit {
        case syllable(Syllable)
        case other(String)
    }

    private static func units(_ text: String) -> [Unit] {
        StopNameMatcher.normalized(text).unicodeScalars.map { scalar in
            guard (0xAC00...0xD7A3).contains(scalar.value) else { return .other(String(scalar)) }
            let offset = Int(scalar.value - 0xAC00)
            return .syllable(Syllable(initial: offset / 588, medial: (offset % 588) / 28, final: offset % 28))
        }
    }

    /// Letter by letter, no sound change: 한라 → "hanra", 독립 → "dokrip".
    public static func plain(_ text: String) -> String {
        units(text).map { unit in
            switch unit {
            case let .syllable(s): initials[s.initial] + medials[s.medial] + finals[s.final]
            case let .other(text): text
            }
        }.joined()
    }

    /// With the notice's sound changes between adjacent syllables:
    /// 한라 → "halla", 종로 → "jongno", 독립 → "dongnip", 백마 → "baengma",
    /// 월정 stays "woljeong". Each change touches only one syllable's final and
    /// the next one's initial, so one pass left to right is enough.
    /// Palatalisation (해돋이) and aspiration need morphology and are left out.
    public static func pronounced(_ text: String) -> String {
        struct Part {
            var initial: String
            let medial: String
            var final: String
            let finalIndex: Int
            let startsWithVowel: Bool
            let isSyllable: Bool
        }
        var parts: [Part] = units(text).map { unit in
            switch unit {
            case let .syllable(s):
                Part(initial: initials[s.initial], medial: medials[s.medial], final: finals[s.final],
                     finalIndex: s.final, startsWithVowel: s.initial == 11, isSyllable: true)
            case let .other(text):
                Part(initial: "", medial: text, final: "", finalIndex: 0, startsWithVowel: false, isSyllable: false)
            }
        }
        for index in parts.indices.dropLast() {
            guard parts[index].isSyllable, parts[index + 1].isSyllable, parts[index].finalIndex != 0 else { continue }
            let next = parts[index + 1].initial
            if parts[index + 1].startsWithVowel {
                // Liaison: the final moves onto the following vowel.
                if let carry = carried[parts[index].finalIndex] {
                    parts[index].final = carry.stays
                    parts[index + 1].initial = carry.moves
                }
            } else if next == "r" {
                switch parts[index].final {
                case "n", "l": parts[index].final = "l"; parts[index + 1].initial = "l"   // 신라 silla
                case "k": parts[index].final = "ng"; parts[index + 1].initial = "n"        // 독립 dongnip
                case "p": parts[index].final = "m"; parts[index + 1].initial = "n"         // 십리 simni
                case "m", "ng": parts[index + 1].initial = "n"                             // 종로 jongno
                default: break
                }
            } else if next == "n" || next == "m" {
                switch parts[index].final {
                case "k": parts[index].final = "ng"                                        // 백마 baengma
                case "t": parts[index].final = "n"
                case "p": parts[index].final = "m"
                case "l" where next == "n": parts[index + 1].initial = "l"                 // 별내 byeollae
                default: break
                }
            }
        }
        return parts.map { $0.initial + $0.medial + $0.final }.joined()
    }
}

/// Facility words a visitor types, and the Korean term in stop names.
/// Source: the ordinary dictionary sense of each word, written by hand
/// (2026-12-02). A test requires every Korean term to occur in the catalog.
public enum StopFacilityGlossary {
    /// Longest English phrase first, so "elementary school" wins over "school".
    public static let terms: [(english: String, korean: String)] = [
        ("elementary school", "초등학교"), ("middle school", "중학교"), ("high school", "고등학교"),
        ("community center", "주민센터"), ("health center", "보건소"), ("police station", "경찰서"),
        ("post office", "우체국"), ("city hall", "시청"), ("university", "대학교"), ("intersection", "교차로"),
        ("gymnasium", "체육관"), ("apartment", "아파트"), ("waterfall", "폭포"), ("hospital", "병원"),
        ("terminal", "터미널"), ("entrance", "입구"), ("library", "도서관"), ("stadium", "경기장"),
        ("airport", "공항"), ("village", "마을"), ("museum", "박물관"), ("church", "교회"),
        ("market", "시장"), ("school", "학교"), ("beach", "해수욕장"), ("hotel", "호텔"), ("park", "공원"),
    ].map { (StopNameMatcher.normalized($0.0), $0.1) }

    /// The Korean term named by the query, and what is left of the query without
    /// the English word ("jeju airport" → 공항, "jeju"). `nil` when no term is named.
    public static func term(in normalizedQuery: String) -> (korean: String, rest: String)? {
        for term in terms {
            if let range = normalizedQuery.range(of: term.english) {
                var rest = normalizedQuery
                rest.removeSubrange(range)
                return (term.korean, rest)
            }
        }
        return nil
    }
}

extension DestinationSearchIndex {
    /// Places found by Latin letters: a romanised stop name ("sicheong",
    /// "halla"), or a facility word with an optional romanised rest ("jeju
    /// airport"). Empty for a query with any non-ASCII letter or fewer than
    /// three letters. Exact romanised names first, then prefixes, then names
    /// containing it, then glossary matches; ties by routes, then name.
    public func latinSearch(_ query: String, limit: Int = 40) -> [DestinationPlace] {
        let needle = StopNameMatcher.normalized(query)
        guard needle.count >= 3, needle.unicodeScalars.allSatisfy({ $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains(Character($0))) }) else { return [] }
        let glossary = StopFacilityGlossary.term(in: needle)
        var scored: [(rank: Int, place: DestinationPlace)] = []
        for (index, place) in places.enumerated() {
            let keys = latinKeys[index]
            var rank: Int?
            if keys.contains(needle) { rank = 0 }
            else if keys.contains(where: { $0.hasPrefix(needle) }) { rank = 1 }
            else if keys.contains(where: { $0.contains(needle) }) { rank = 2 }
            if rank == nil, let glossary, place.name.contains(glossary.korean),
               glossary.rest.isEmpty || (glossary.rest.count >= 2 && keys.contains { $0.contains(glossary.rest) }) {
                rank = 3
            }
            if let rank { scored.append((rank, place)) }
        }
        return scored
            .sorted { left, right in
                if left.rank != right.rank { return left.rank < right.rank }
                if left.place.routeCount != right.place.routeCount { return left.place.routeCount > right.place.routeCount }
                return left.place.name < right.place.name
            }
            .prefix(limit)
            .map(\.place)
    }

    /// Both romanised spellings of a place name, without duplicates.
    static func romanKeys(_ name: String) -> [String] {
        let plain = StopNameRomanizer.plain(name)
        let pronounced = StopNameRomanizer.pronounced(name)
        return plain == pronounced ? [plain] : [plain, pronounced]
    }
}
