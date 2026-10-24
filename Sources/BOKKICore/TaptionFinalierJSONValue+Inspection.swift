import FinalierProjectFormatKit

/// Reading the documents the kit hands back.
///
/// `TaptionFinalierDocument` keeps timeline/subtitles/settings/translations as opaque `TaptionFinalierJSONValue` — the kit
/// deliberately does not know BOKKI's clip shape — so a reader has to walk the JSON. These are the five accessors the
/// import path and the template tests need; they are `internal` rather than `private` so the tests can assert on the same
/// view of the data the importer sees, instead of re-serialising it to compare.
extension TaptionFinalierJSONValue {
    var object: [String: TaptionFinalierJSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    var array: [TaptionFinalierJSONValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    var string: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    /// `nil` for a number that does not fit an `Int` rather than trapping: a damaged document is a read failure, not a crash.
    var int: Int? {
        if case .int(let value) = self { return Int(exactly: value) }
        return nil
    }

    var bool: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }

    subscript(key: String) -> TaptionFinalierJSONValue? { object?[key] }
}
