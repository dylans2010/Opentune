import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// MARK: - Exit codes

enum CLIExitCode: Int32 {
    case ok = 0
    case generic = 1
    case usage = 2
    case validation = 3
    case unsupported = 4
    case pcmMismatch = 5
}

struct CLIError: Error, CustomStringConvertible {
    var code: CLIExitCode
    var message: String

    var description: String { message }
}

func usageError(_ message: String) -> CLIError { CLIError(code: .usage, message: message) }
func validationError(_ message: String) -> CLIError { CLIError(code: .validation, message: message) }
func unsupportedError(_ message: String) -> CLIError { CLIError(code: .unsupported, message: message) }

// MARK: - Arguments

/// Minimal, dependency-free argument parser.
///
/// Supports `--name value`, `--name=value`, `-o value`, and boolean `--flag` tokens.
struct CLIArguments {
    var positionals: [String] = []
    var values: [String: String] = [:]
    var flags: Set<String> = []

    init(_ raw: [String]) {
        var index = 0
        var sawTerminator = false
        while index < raw.count {
            let token = raw[index]
            if sawTerminator {
                positionals.append(token)
                index += 1
                continue
            }
            if token == "--" {
                sawTerminator = true
                index += 1
                continue
            }
            if token.hasPrefix("--") {
                let body = String(token.dropFirst(2))
                if let equals = body.firstIndex(of: "=") {
                    let name = String(body[body.startIndex..<equals])
                    let value = String(body[body.index(after: equals)...])
                    values[name] = value
                    index += 1
                    continue
                }
                if index + 1 < raw.count, !raw[index + 1].hasPrefix("-") {
                    values[body] = raw[index + 1]
                    index += 2
                } else {
                    flags.insert(body)
                    index += 1
                }
                continue
            }
            if token.hasPrefix("-"), token.count > 1 {
                let name = String(token.dropFirst())
                if index + 1 < raw.count {
                    values[name] = raw[index + 1]
                    index += 2
                } else {
                    flags.insert(name)
                    index += 1
                }
                continue
            }
            positionals.append(token)
            index += 1
        }
    }

    func value(_ name: String) -> String? { values[name] }
    func has(_ name: String) -> Bool { flags.contains(name) || values[name] != nil }
    func int(_ name: String) throws -> Int? {
        guard let raw = values[name] else { return nil }
        guard let value = Int(raw) else { throw usageError("--\(name) expects an integer, got '\(raw)'.") }
        return value
    }
    func double(_ name: String) throws -> Double? {
        guard let raw = values[name] else { return nil }
        guard let value = Double(raw) else { throw usageError("--\(name) expects a number, got '\(raw)'.") }
        return value
    }
}

// MARK: - Files

enum CLIFiles {
    static func requireReadable(_ path: String) throws -> URL {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw CLIError(code: .validation, message: "No such file: \(url.lastPathComponent)")
        }
        return url
    }

    static func destination(_ path: String, overwrite: Bool) throws -> URL {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        if FileManager.default.fileExists(atPath: url.path), !overwrite {
            throw CLIError(code: .validation, message: "Destination exists: \(url.lastPathComponent). Pass --overwrite to replace it.")
        }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        return url
    }

    static func directory(_ path: String) throws -> URL {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            throw CLIError(code: .generic, message: "Unable to create directory: \(url.lastPathComponent)")
        }
        return url
    }

    /// Writes atomically through a sibling temp file so a crash never leaves a torn output.
    static func writeAtomically(_ data: Data, to url: URL) throws {
        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            try data.write(to: temporary, options: [.atomic])
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            try FileManager.default.moveItem(at: temporary, to: url)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw CLIError(code: .generic, message: "Unable to write \(url.lastPathComponent).")
        }
    }

    static func sanitizedName(_ raw: String, fallback: String = "output") -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        let scalars = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let name = String(scalars).replacingOccurrences(of: "..", with: "_")
        return name.isEmpty ? fallback : name
    }
}

// MARK: - Output

enum CLIOutput {
    static func json<T: Encodable>(_ value: T) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do {
            let data = try encoder.encode(value)
            print(String(decoding: data, as: UTF8.self))
        } catch {
            throw CLIError(code: .generic, message: "Unable to encode JSON output.")
        }
    }

    static func heading(_ text: String) {
        print(text)
        print(String(repeating: "─", count: min(60, max(8, text.count))))
    }

    static func row(_ label: String, _ value: String) {
        print("  \(label.padding(toLength: 22, withPad: " ", startingAt: 0)) \(value)")
    }
}

struct CLIArtworkSummary: Codable {
    var mimeType: String
    var width: UInt32
    var height: UInt32
    var byteCount: Int
}

struct CLIContainerSummary: Codable {
    var containerSpec: String
    var layoutProfile: String
    var provenStreamable: Bool
    var provenance: String?
    var streams: [String]
    var stems: [String]
    var objects: Int
    var automationTracks: Int
    var lyricsLines: Int
    var translationLocales: [String]
    var artwork: CLIArtworkSummary?
    var hasAnalysis: Bool
    var hasLoudness: Bool
    var hasTransition: Bool
    var merkleVerified: Bool
    var unknownChunks: [String]
}
