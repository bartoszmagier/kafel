import Common
import Foundation
import OrderedCollections
import TOMLDecoder

/// The TOML text as data, as the config parser sees it, or the decoder's error
func decodedToml(_ text: String) -> ResOrStr<OrderedJson.JsonDict> {
    do {
        let dict: [String: Any] = try .init(try TOMLTable(source: text))
        var ignoredErrors: [ConfigParseDiagnostic] = []
        return .success(tomlAnyToOrderedJsonRecursive(any: dict, .emptyRoot, &ignoredErrors)?.asDictOrNil ?? [:])
    } catch {
        return .failure(String(describing: error))
    }
}

/// A9: `new` holds the same data as `old` with `change` applied, and nothing else changed
func tomlEditKeepsEverythingElse(old: String, new: String, change: (inout OrderedJson.JsonDict) -> Void) -> Bool {
    guard case .success(var expected) = decodedToml(old), case .success(let actual) = decodedToml(new) else { return false }
    change(&expected)
    return OrderedJson.dict(expected).withSortedKeys == OrderedJson.dict(actual).withSortedKeys
}

/// Parser errors of `new` that `old` doesn't have. Compared as a multiset with array indices ignored,
/// because deleting an array element shifts the indices of the elements after it
func introducedConfigErrors(old: [ConfigParseDiagnostic], new: [ConfigParseDiagnostic]) -> [String] {
    func key(_ error: ConfigParseDiagnostic) -> String {
        error.description(.error).replacingOccurrences(of: "\\[[0-9]+\\]", with: "[]", options: .regularExpression)
    }
    var remaining = Dictionary(old.map { (key($0), 1) }, uniquingKeysWith: +)
    return new.filter { error in
        guard let count = remaining[key(error)], count > 0 else { return true }
        remaining[key(error)] = count - 1
        return false
    }.map { $0.description(.error) }
}

/// The value of a TOML literal such as `8`, `'tiles'` or `[{ monitor.main = 8 }, 1]`
func decodedTomlLiteral(_ literal: String) -> OrderedJson? {
    try? decodedToml("value = " + literal).get()["value"]
}

extension OrderedJson {
    /// TOML tables have no order, but `OrderedDictionary` equality depends on it
    fileprivate var withSortedKeys: OrderedJson {
        switch self {
            case .dict(let dict):
                .dict(OrderedJson.JsonDict(uniqueKeysWithValues: dict.sorted { $0.key < $1.key }.map { ($0.key, $0.value.withSortedKeys) }))
            case .array(let array): .array(array.map(\.withSortedKeys))
            default: self
        }
    }
}

extension OrderedJson.JsonDict {
    mutating func setValue(_ value: OrderedJson, at path: [String]) {
        guard let key = path.first else { return }
        guard path.count > 1 else {
            self[key] = value
            return
        }
        var child = self[key]?.asDictOrNil ?? [:]
        child.setValue(value, at: Array(path.dropFirst()))
        self[key] = .dict(child)
    }

    /// A missing array is created, and an array left empty is removed, as TOML can't write an empty `[[key]]` array
    mutating func updateArray(_ key: String, _ update: (inout OrderedJson.JsonArray) -> Void) {
        var array = self[key]?.asArrayOrNil ?? []
        update(&array)
        self[key] = array.isEmpty ? nil : .array(array)
    }
}
