import Foundation

public enum CloudIdentifierError: Error, Equatable, Sendable {
    case malformed(kind: String, value: String)
}

public struct OpenTunesUserID: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public static let prefix = "otu_"

    public let rawValue: String

    public init(validating rawValue: String) throws {
        guard Self.isValid(rawValue) else {
            throw CloudIdentifierError.malformed(kind: "OpenTunesUserID", value: rawValue)
        }
        self.rawValue = rawValue
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        try self.init(validating: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static func isValid(_ rawValue: String) -> Bool {
        guard rawValue.hasPrefix(prefix) else { return false }
        let body = String(rawValue.dropFirst(prefix.count))
        return UUID(uuidString: body) != nil
    }

    public static func < (lhs: OpenTunesUserID, rhs: OpenTunesUserID) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var description: String { rawValue }
}

public struct DeviceID: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public static let prefix = "dev_"

    public let rawValue: String

    public init(validating rawValue: String) throws {
        guard Self.isValid(rawValue) else {
            throw CloudIdentifierError.malformed(kind: "DeviceID", value: rawValue)
        }
        self.rawValue = rawValue
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        try self.init(validating: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static func isValid(_ rawValue: String) -> Bool {
        guard rawValue.hasPrefix(prefix) else { return false }
        let body = String(rawValue.dropFirst(prefix.count))
        return UUID(uuidString: body) != nil
    }

    public static func generate() -> DeviceID {
        try! DeviceID(validating: prefix + UUID().uuidString.lowercased())
    }

    public static func < (lhs: DeviceID, rhs: DeviceID) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var description: String { rawValue }
}

public struct SessionID: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public static let prefix = "ses_"

    public let rawValue: String

    public init(validating rawValue: String) throws {
        guard Self.isValid(rawValue) else {
            throw CloudIdentifierError.malformed(kind: "SessionID", value: rawValue)
        }
        self.rawValue = rawValue
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        try self.init(validating: raw)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static func isValid(_ rawValue: String) -> Bool {
        guard rawValue.hasPrefix(prefix) else { return false }
        let body = String(rawValue.dropFirst(prefix.count))
        return UUID(uuidString: body) != nil
    }

    public static func < (lhs: SessionID, rhs: SessionID) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var description: String { rawValue }
}

public struct Auth0SubjectID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(validating rawValue: String) throws {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 255, !trimmed.contains(" ") else {
            throw CloudIdentifierError.malformed(kind: "Auth0SubjectID", value: rawValue)
        }
        self.rawValue = trimmed
    }

    public init(from decoder: Decoder) throws {
        try self.init(validating: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String { rawValue }
}

public struct FirebaseUID: Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(validating rawValue: String) throws {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let forbidden = CharacterSet(charactersIn: ".$#[]/\u{7F}")
        guard !trimmed.isEmpty,
              trimmed.count <= 128,
              trimmed.rangeOfCharacter(from: forbidden) == nil else {
            throw CloudIdentifierError.malformed(kind: "FirebaseUID", value: rawValue)
        }
        self.rawValue = trimmed
    }

    public init(from decoder: Decoder) throws {
        try self.init(validating: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String { rawValue }
}

public struct CloudRevision: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    public let value: Int64

    public init(_ value: Int64) {
        self.value = max(0, value)
    }

    public init(from decoder: Decoder) throws {
        self.init(try decoder.singleValueContainer().decode(Int64.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }

    public static let zero = CloudRevision(0)
    public static func next(after revision: CloudRevision) -> CloudRevision { CloudRevision(revision.value + 1) }

    public static func < (lhs: CloudRevision, rhs: CloudRevision) -> Bool { lhs.value < rhs.value }
    public var description: String { String(value) }
}
