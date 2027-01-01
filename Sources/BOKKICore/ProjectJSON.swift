import Foundation

/// Any JSON value. The project file keeps what this build does not understand in it (keys a newer or a merged build
/// wrote, an effect's parameters) and writes it back unchanged, so opening and saving a project never loses another
/// build's data.
public enum ProjectJSON: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([ProjectJSON])
    case object([String: ProjectJSON])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int64.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([ProjectJSON].self) { self = .array(v) }
        else { self = .object(try c.decode([String: ProjectJSON].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    public subscript(key: String) -> ProjectJSON? { if case .object(let o) = self { o[key] } else { nil } }
    public var stringValue: String? { if case .string(let s) = self { s } else { nil } }
    public var doubleValue: Double? {
        switch self { case .double(let d): d; case .int(let i): Double(i); default: nil }
    }
}

/// A coding key made from any string: used to read and write the keys a type does not declare.
struct AnyCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// The keys of a JSON object that the reading type does not know, kept as they were.
enum UnknownKeys {
    /// Every key of the object except `known`.
    static func read(from decoder: Decoder, known: [String]) -> [String: ProjectJSON]? {
        guard let c = try? decoder.container(keyedBy: AnyCodingKey.self) else { return nil }
        let knownSet = Set(known)
        var result: [String: ProjectJSON] = [:]
        for key in c.allKeys where !knownSet.contains(key.stringValue) {
            if let value = try? c.decode(ProjectJSON.self, forKey: key) { result[key.stringValue] = value }
        }
        return result.isEmpty ? nil : result
    }

    /// The raw value of one key (for a known key whose value this build could not read).
    static func raw(_ key: String, from decoder: Decoder) -> ProjectJSON? {
        guard let c = try? decoder.container(keyedBy: AnyCodingKey.self) else { return nil }
        return try? c.decodeIfPresent(ProjectJSON.self, forKey: AnyCodingKey(key))
    }

    /// Writes the kept keys back, except those in `skipping` (the type has written a value of its own for them).
    static func write(_ extra: [String: ProjectJSON]?, to encoder: Encoder, skipping: Set<String> = []) throws {
        guard let extra, !extra.isEmpty else { return }
        var c = encoder.container(keyedBy: AnyCodingKey.self)
        for (key, value) in extra where !skipping.contains(key) { try c.encode(value, forKey: AnyCodingKey(key)) }
    }
}

/// Something applied to a cut's picture or sound that the plain cut model has no field for: a colour look today, and
/// whatever a later build (or FINALiER's features, once merged) adds. A kind this build does not know is kept as it
/// is and not drawn.
public struct CutEffect: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var kind: String
    public var params: ProjectJSON

    public init(id: UUID = UUID(), kind: String, params: ProjectJSON) {
        self.id = id; self.kind = kind; self.params = params
    }

    /// A colour look (`Look`): `params` is `{ "id": <look id>, "intensity": 0…1 }`.
    public static let lookKind = "look"
}

/// A colour look chosen for a cut: which look, and how strongly it is mixed with the original picture.
public struct CutLook: Codable, Hashable, Sendable {
    public var id: String
    /// 0 (the original picture) … 1 (the full look).
    public var intensity: Double
    public var inputLUT: String?
    public var adjustments: [String: Double]?
    public init(id: String, intensity: Double = 1, adjustments: [String: Double]? = nil, inputLUT: String? = nil) {
        self.inputLUT = inputLUT == id ? nil : inputLUT
        self.id = id
        self.intensity = min(max(intensity, 0), 1)
        let values = adjustments?.filter { $0.value.isFinite && $0.value != 0 && abs($0.value) <= 1 }
        self.adjustments = values?.isEmpty == false ? values : nil
    }

    public var renderKey: String {
        let base = inputLUT.map { $0 + ">" + id } ?? id
        guard let adjustments else { return base }
        return base + "|" + adjustments.keys.sorted().map { $0 + "=" + String(adjustments[$0]!.bitPattern) }.joined(separator: ",")
    }

    init?(_ effect: CutEffect) {
        guard effect.kind == CutEffect.lookKind, let id = effect.params["id"]?.stringValue else { return nil }
        var values: [String: Double]?
        if case .object(let raw) = effect.params["adjustments"] { values = raw.compactMapValues { $0.doubleValue } }
        self.init(id: id, intensity: effect.params["intensity"]?.doubleValue ?? 1, adjustments: values, inputLUT: effect.params["inputLUT"]?.stringValue)
    }

    var params: ProjectJSON {
        var raw: [String: ProjectJSON] = ["id": .string(id), "intensity": .double(intensity)]
        if let inputLUT { raw["inputLUT"] = .string(inputLUT) }
        if let adjustments { raw["adjustments"] = .object(adjustments.mapValues(ProjectJSON.double)) }
        return .object(raw)
    }
}

extension Array where Element == CutEffect {
    /// The look among the effects; a look at strength 0 is no look.
    public var look: CutLook? {
        guard let look = lazy.compactMap(CutLook.init).first, look.intensity > 0 else { return nil }
        return look
    }
}
