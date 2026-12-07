import Foundation
import AEFoundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// `ae` — the Audio Experience mastering, inspection and analysis tool.
@main
struct AECLI {
    static func main() async {
        let exitCode = await run(arguments: Array(CommandLine.arguments.dropFirst()))
        exit(exitCode)
    }

    static func run(arguments: [String]) async -> Int32 {
        guard let command = arguments.first else {
            printUsage()
            return CLIExitCode.usage.rawValue
        }
        let args = CLIArguments(Array(arguments.dropFirst()))
        do {
            switch command {
            case "version", "--version", "-v":
                return CoreCommands.version()
            case "capabilities":
                return try CoreCommands.capabilities(args)
            case "inspect":
                return try await CoreCommands.inspect(args)
            case "encode":
                return try await CoreCommands.encode(args)
            case "decode":
                return try await CoreCommands.decode(args)
            case "convert":
                return try await CoreCommands.convert(args)
            case "verify":
                return try await CoreCommands.verify(args)
            case "repair":
                return try await CoreCommands.repair(args)
            case "diff-pcm":
                return try await CoreCommands.diffPCM(args)
            case "analyze":
                return try await AnalysisCommands.analyze(args)
            case "optimize":
                return try await AnalysisCommands.optimize(args)
            case "benchmark":
                return try await AnalysisCommands.benchmark(args)
            case "extract-metadata":
                return try MediaCommands.extractMetadata(args)
            case "extract-stems":
                return try await MediaCommands.extractStems(args)
            case "pack-immersive":
                return try await MediaCommands.packImmersive(args)
            case "render-binaural":
                return try await MediaCommands.renderBinaural(args)
            case "signal-path":
                return try await MediaCommands.signalPath(args)
            case "help", "--help", "-h":
                printUsage()
                return CLIExitCode.ok.rawValue
            default:
                FileHandle.standardError.write(Data("Unknown command '\(command)'.\n\n".utf8))
                printUsage(to: .standardError)
                return CLIExitCode.usage.rawValue
            }
        } catch let error as CLIError {
            FileHandle.standardError.write(Data("ae: \(error.message)\n".utf8))
            return error.code.rawValue
        } catch let error as AEError {
            let code: CLIExitCode
            switch error.code {
            case .cancelled:
                code = .generic
            case .unsupportedFormat, .capabilityUnavailable:
                code = .unsupported
            case .malformedContainer, .integrityFailure, .verificationFailed, .invalidArgument, .limitExceeded:
                code = .validation
            default:
                code = .generic
            }
            FileHandle.standardError.write(Data("ae: \(error.message)\n".utf8))
            return code.rawValue
        } catch {
            FileHandle.standardError.write(Data("ae: \(error)\n".utf8))
            return CLIExitCode.generic.rawValue
        }
    }

    static func printUsage(to handle: FileHandle = .standardOutput) {
        let text = """
        ae — Audio Experience command-line tool

        Usage: ae <command> [options]

        Commands:
          inspect <file> [--json] [--chunks]          Inspect a source or .ae container
          encode <in> -o <out.ae> [--profile P]       Encode lossless AELC into .ae
          decode <in.ae> -o <out.wav> [--verify]      Decode .ae to bit-exact PCM
          convert <in> -o <out> [--format F]          Convert with provenance preserved
          verify <file.ae> [--json]                   Verify CRCs, frames and Merkle tree
          repair <corrupted.ae> -o <out.ae>           Verify and rewrite a recoverable container
          analyze <file> [--json] [--write-sidecar]   Run the local MIR pipeline
          optimize <file> [--json]                    Build a verified optimization profile
          extract-metadata <in.ae> [--lyrics] …       Extract chunks and metadata
          extract-stems <in.ae> -o <dir>              Extract native stems to WAV
          pack-immersive --manifest <scene.json>      Author an immersive .ae container
          render-binaural <in.ae> -o <out.wav>        Render stereo to synthetic-HRTF binaural
          diff-pcm <a> <b> [--json]                   Compare two files sample by sample
          signal-path [--device <id>]                 List audio output devices (macOS)
          benchmark [--codec] [--dsp] [--mir]         Measured codec and MIR throughput
          capabilities [--json]                       Report compiled capabilities
          version                                     Print SDK and spec versions

        Exit codes: 0 ok · 1 error · 2 usage · 3 validation · 4 unsupported · 5 PCM mismatch
        """
        handle.write(Data((text + "\n").utf8))
    }
}
