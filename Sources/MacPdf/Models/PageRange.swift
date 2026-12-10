import Foundation

/// Page lists such as "3-6, 9, 12-" typed by the user, 1-based like the page numbers shown.
enum PageRange {
    enum ParseError: Error, Equatable {
        case empty
        case invalid(String)
        case outOfRange(Int)
    }

    /// Returns 0-based page indexes in the order given, without duplicates.
    /// "5-" means from page 5 to the end, "-3" from the start to page 3; "a-b" with a > b counts down.
    /// Parts are separated by commas, semicolons or spaces.
    static func parse(_ text: String, pageCount: Int) -> Result<[Int], ParseError> {
        // "1 - 5" is one range; otherwise commas, semicolons and spaces all separate parts ("1-5 8, 10").
        let joined = text.replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: #"\s*-\s*"#, with: "-", options: .regularExpression)
        let parts = joined.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace })
            .map(String.init)
            .filter { !$0.isEmpty }
        guard !parts.isEmpty, pageCount > 0 else { return .failure(.empty) }

        var result: [Int] = []
        var seen = Set<Int>()
        func add(_ page: Int) {
            if seen.insert(page).inserted { result.append(page - 1) }
        }

        for part in parts {
            let normalized = part
            if let dash = normalized.firstIndex(of: "-") {
                let lowText = String(normalized[..<dash])
                let highText = String(normalized[normalized.index(after: dash)...])
                guard let low = lowText.isEmpty ? 1 : Int(lowText),
                      let high = highText.isEmpty ? pageCount : Int(highText) else {
                    return .failure(.invalid(part))
                }
                for bound in [low, high] where bound < 1 || bound > pageCount {
                    return .failure(.outOfRange(bound))
                }
                if low <= high {
                    (low...high).forEach(add)
                } else {
                    (high...low).reversed().forEach(add)
                }
            } else {
                guard let page = Int(normalized) else { return .failure(.invalid(part)) }
                guard page >= 1 && page <= pageCount else { return .failure(.outOfRange(page)) }
                add(page)
            }
        }
        return .success(result)
    }

    static func message(for error: ParseError, pageCount: Int) -> String {
        switch error {
        case .empty: return String(localized: "Sayfa numarası yazın, örneğin 3-6, 9.")
        case .invalid(let part): return String(localized: "\"\(part)\" anlaşılamadı. Örnek: 3-6, 9, 12-")
        case .outOfRange(let page): return String(localized: "\(page). sayfa yok; belge \(pageCount) sayfa.")
        }
    }
}
