import AEFoundation
import Foundation

// MARK: - Profile

/// A parsed AutoEQ-style parametric profile.
public struct AutoEQProfile: Sendable, Hashable {
    public var preampDB: Double
    public var bands: [AEEQBand]
    public var warnings: [String]

    public init(preampDB: Double = 0, bands: [AEEQBand] = [], warnings: [String] = []) {
        self.preampDB = preampDB
        self.bands = bands
        self.warnings = warnings
    }

    /// Bands with the file's preamp folded into every gain, so the cascade respects headroom.
    public var compensatedBands: [AEEQBand] {
        bands.map { band in
            var copy = band
            copy.gainDB += preampDB
            return copy
        }
    }
}

// MARK: - Parser

/// Strict parser for AutoEQ `ParametricEQ.txt` files.
///
/// Accepted lines:
/// `Preamp: -6.2 dB`
/// `Filter 1: ON PK Fc 105 Hz Gain -1.9 dB Q 0.70`
/// `Filter 2: OFF LSC Fc 60 Hz Gain 2.0 dB Q 0.70`
public enum AutoEQParser {

    public static func parse(_ text: String) throws(AEError) -> AutoEQProfile {
        var preampDB = 0.0
        var bands: [AEEQBand] = []
        var warnings: [String] = []
        var seenIndices = Set<Int>()
        var sawContent = false

        let lines = text.split(whereSeparator: \.isNewline)
        for (lineNumber, rawLine) in lines.enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix("//") else { continue }
            sawContent = true

            let lower = line.lowercased()
            if lower.hasPrefix("preamp:") {
                let remaining = line.dropFirst("Preamp:".count).trimmingCharacters(in: .whitespaces)
                guard let value = parseLeadingNumber(remaining) else {
                    throw .invalid("Line \(lineNumber + 1): invalid preamp value.")
                }
                preampDB = value
                continue
            }

            guard lower.hasPrefix("filter") else {
                warnings.append("Line \(lineNumber + 1): ignored unrecognised line.")
                continue
            }

            let band = try parseFilter(line: line, lineNumber: lineNumber + 1, warnings: &warnings)
            guard seenIndices.insert(band.index).inserted else {
                throw .invalid("Line \(lineNumber + 1): duplicate filter index \(band.index).")
            }
            bands.append(band.band)
        }

        guard sawContent else {
            throw .invalid("The AutoEQ profile is empty.")
        }
        guard !bands.isEmpty else {
            throw .invalid("The AutoEQ profile contains no filters.")
        }
        return AutoEQProfile(preampDB: preampDB, bands: bands, warnings: warnings)
    }

    // MARK: Internals

    private struct ParsedFilter {
        var index: Int
        var band: AEEQBand
    }

    private static func parseFilter(
        line: String,
        lineNumber: Int,
        warnings: inout [String]
    ) throws(AEError) -> ParsedFilter {
        var tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard tokens.count >= 4 else {
            throw .invalid("Line \(lineNumber): filter line is incomplete.")
        }
        guard tokens[0].lowercased() == "filter" else {
            throw .invalid("Line \(lineNumber): expected a Filter declaration.")
        }

        var indexToken = tokens[1]
        if indexToken.hasSuffix(":") { indexToken.removeLast() }
        guard let index = Int(indexToken), index > 0 else {
            throw .invalid("Line \(lineNumber): invalid filter index '\(tokens[1])'.")
        }
        tokens.removeFirst(2)

        var isEnabled = true
        if let first = tokens.first {
            switch first.uppercased() {
            case "ON": isEnabled = true; tokens.removeFirst()
            case "OFF": isEnabled = false; tokens.removeFirst()
            default: break
            }
        }

        guard let typeToken = tokens.first else {
            throw .invalid("Line \(lineNumber): missing filter type.")
        }
        let type = try filterType(typeToken, lineNumber: lineNumber)
        tokens.removeFirst()

        var frequency: Double?
        var gainDB: Double = 0
        var q: Double = 0.707
        var sawGain = false
        var sawQ = false
        var cursor = 0
        while cursor < tokens.count {
            let key = tokens[cursor].lowercased()
            let valueIndex = cursor + 1
            guard valueIndex < tokens.count else {
                throw .invalid("Line \(lineNumber): missing value after '\(tokens[cursor])'.")
            }
            switch key {
            case "fc", "f":
                guard let value = parseLeadingNumber(tokens[valueIndex]), value > 0 else {
                    throw .invalid("Line \(lineNumber): invalid frequency '\(tokens[valueIndex])'.")
                }
                frequency = value
            case "gain", "g":
                guard let value = parseLeadingNumber(tokens[valueIndex]) else {
                    throw .invalid("Line \(lineNumber): invalid gain '\(tokens[valueIndex])'.")
                }
                gainDB = value
                sawGain = true
            case "q":
                guard let value = parseLeadingNumber(tokens[valueIndex]), value > 0 else {
                    throw .invalid("Line \(lineNumber): invalid Q '\(tokens[valueIndex])'.")
                }
                q = value
                sawQ = true
            default:
                // Units such as Hz/dB follow their value; unknown key/value pairs are skipped whole.
                if key == "hz" || key == "db" || key == "khz" {
                    cursor += 1
                } else {
                    cursor += 2
                }
                continue
            }
            cursor += 2
        }

        guard let frequency else {
            throw .invalid("Line \(lineNumber): filter has no Fc value.")
        }
        if !sawGain, type != .lowPass, type != .highPass, type != .notch {
            warnings.append("Line \(lineNumber): filter without Gain defaults to 0 dB.")
        }
        if !sawQ { warnings.append("Line \(lineNumber): filter without Q defaults to 0.707.") }

        let band = AEEQBand(
            type: type,
            frequency: frequency,
            gainDB: gainDB,
            q: q,
            slopeDBPerOctave: type == .lowPass || type == .highPass ? 24 : 12,
            isEnabled: isEnabled
        )
        return ParsedFilter(index: index, band: band)
    }

    private static func filterType(_ token: String, lineNumber: Int) throws(AEError) -> AEEQBand.FilterType {
        switch token.uppercased() {
        case "PK", "PEQ", "PKG": .peaking
        case "LS", "LSC", "LOWSHELF": .lowShelf
        case "HS", "HSC", "HIGHSHELF": .highShelf
        case "LP", "LPQ", "LOWPASS": .lowPass
        case "HP", "HPQ", "HIGHPASS": .highPass
        case "BP": .peaking
        case "NO", "NOTCH": .notch
        case "AP", "ALLPASS": .allPass
        default:
            throw .invalid("Line \(lineNumber): unsupported filter type '\(token)'.")
        }
    }

    /// Parses a numeric prefix, tolerating a trailing unit such as `Hz`, `dB` or `Q`.
    private static func parseLeadingNumber(_ token: String) -> Double? {
        var characters: [Character] = []
        for character in token {
            if character.isNumber || character == "." || character == "-" || character == "+"
                || character == "e" || character == "E" {
                characters.append(character)
            } else {
                break
            }
        }
        guard !characters.isEmpty else { return nil }
        return Double(String(characters))
    }
}
