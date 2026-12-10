import Foundation
import OSLog
import SpineiOS

enum SpineFileDiagnostics {
    private static let logger = Logger(subsystem: "Stillwater", category: "Spine")

    static var runtimeVersion: String {
        "\(SpineiOS.majorVersion).\(SpineiOS.minorVersion)"
    }

    private static var supportedExportVersions: Set<String> {
        [runtimeVersion, "4.2"]
    }

    static func runtimeFamily(at url: URL) throws -> String? {
        guard let version = try exportedVersion(at: url) else { return nil }
        return majorMinor(of: version)
    }

    static func validateVersion(at url: URL) throws {
        guard let fileVersion = try exportedVersion(at: url),
              let fileMajorMinor = majorMinor(of: fileVersion),
              !supportedExportVersions.contains(fileMajorMinor) else { return }

        let message = """
        Spine export version \(fileVersion) is not supported by this build.
        Supported exports: \(supportedExportVersions.sorted().joined(separator: ", ")).
        Skeleton: \(url.path)
        Use an export version supported by the configured Spine runtime.
        """
        throw SpineVersionMismatch(
            message: message,
            userFacingMessage: "Spine \(fileVersion) data is not supported by this build. See Console for details."
        )
    }

    static func logLoadFailure(
        _ error: Error,
        skeletonURL: URL,
        atlasURL: URL,
        runtimeVersion: String? = nil
    ) -> SpineDiagnosticError {
        let nsError = error as NSError
        let message = """
        Spine load failed.
        Runtime: \(runtimeVersion ?? self.runtimeVersion)
        Skeleton: \(fileSummary(skeletonURL))
        Atlas: \(fileSummary(atlasURL))
        Error: \(String(reflecting: error))
        NSError domain: \(nsError.domain)
        NSError code: \(nsError.code)
        NSError userInfo: \(String(reflecting: nsError.userInfo))
        """
        logger.error("\(message, privacy: .public)")
        return SpineDiagnosticError(
            message: message,
            userFacingMessage: "Could not load this Spine wallpaper. Detailed diagnostics were written to Console."
        )
    }

    private static func exportedVersion(at url: URL) throws -> String? {
        let data = try Data(contentsOf: url)
        if url.pathExtension.lowercased() == "json" {
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let skeleton = root["skeleton"] as? [String: Any]
            else { return nil }
            return skeleton["spine"] as? String
        }

        return binaryVersion(in: data)
    }

    private static func binaryVersion(in data: Data) -> String? {
        guard data.count > 9 else { return nil }
        var cursor = 8
        guard let encodedLength = readVarint(from: data, cursor: &cursor),
              encodedLength > 1
        else { return nil }

        let versionLength = encodedLength - 1
        guard cursor + versionLength <= data.count else { return nil }
        return String(data: data[cursor ..< cursor + versionLength], encoding: .utf8)
    }

    private static func readVarint(from data: Data, cursor: inout Int) -> Int? {
        var value = 0
        var shift = 0
        for _ in 0 ..< 5 {
            guard cursor < data.count else { return nil }
            let byte = data[cursor]
            cursor += 1
            value |= Int(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return value }
            shift += 7
        }
        return nil
    }

    private static func majorMinor(of version: String) -> String? {
        let components = version.split(separator: ".")
        guard components.count >= 2 else { return nil }
        return "\(components[0]).\(components[1])"
    }

    private static func fileSummary(_ url: URL) -> String {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(String.init) ?? "unknown"
        let header = (try? Data(contentsOf: url).prefix(24).map { String(format: "%02x", $0) }.joined()) ?? "unreadable"
        return "\(url.path) (\(size) bytes, header: \(header))"
    }
}

struct SpineVersionMismatch: LocalizedError {
    let message: String
    let userFacingMessage: String

    var errorDescription: String? { message }
}

struct SpineDiagnosticError: LocalizedError {
    let message: String
    let userFacingMessage: String

    var errorDescription: String? { message }
}
