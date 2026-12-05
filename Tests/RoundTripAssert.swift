import XCTest

/// Where two values differ after a trip through JSON, or nil when they are the same. iOS 16's JSON reader can be off
/// in the last digit of a decimal (0.07000000000000003 comes back as 0.07), so there numbers are compared within a
/// hair; elsewhere exactly.
func jsonRoundTripDifference<T: Encodable & Equatable>(_ result: T, _ expected: T) -> String? {
    if result == expected { return nil }
    if #available(iOS 17.0, *) { return ": values differ" }
    do {
        let a = try JSONSerialization.jsonObject(with: JSONEncoder().encode(result), options: [.fragmentsAllowed])
        let b = try JSONSerialization.jsonObject(with: JSONEncoder().encode(expected), options: [.fragmentsAllowed])
        return firstDifference(a, b, at: "")
    } catch {
        return ": could not compare (\(error))"
    }
}

private func firstDifference(_ x: Any, _ y: Any, at path: String) -> String? {
    if let a = x as? [String: Any], let b = y as? [String: Any] {
        guard Set(a.keys) == Set(b.keys) else { return "\(path): keys \(a.keys.sorted()) against \(b.keys.sorted())" }
        return a.keys.sorted().lazy.compactMap { firstDifference(a[$0]!, b[$0]!, at: "\(path).\($0)") }.first
    }
    if let a = x as? [Any], let b = y as? [Any] {
        guard a.count == b.count else { return "\(path): \(a.count) items against \(b.count)" }
        return a.indices.lazy.compactMap { firstDifference(a[$0], b[$0], at: "\(path)[\($0)]") }.first
    }
    if let a = x as? NSNumber, let b = y as? NSNumber {
        return abs(a.doubleValue - b.doubleValue) <= 1e-9 * max(1, abs(a.doubleValue)) ? nil : "\(path): \(a) against \(b)"
    }
    if let a = x as? NSObject, let b = y as? NSObject, a == b { return nil }
    return "\(path): \(x) against \(y)"
}
