@testable import Stillwater

// swiftlint:disable identifier_name
import XCTest

/// Temporary: checks that data/convert_to_stillwater.py writes what the in-app converter produces.
final class PythonConverterParityTests: XCTestCase {
    private func differences(_ a: Any, _ b: Any, path: String) -> [String] {
        switch (a, b) {
        case let (a as [String: Any], b as [String: Any]):
            return Set(a.keys).union(b.keys).sorted().flatMap { key -> [String] in
                guard let x = a[key], let y = b[key] else { return ["\(path)/\(key): present on one side only"] }
                return differences(x, y, path: "\(path)/\(key)")
            }
        case let (a as [Any], b as [Any]):
            guard a.count == b.count else { return ["\(path): \(a.count) vs \(b.count) items"] }
            return zip(a, b).enumerated().flatMap {
                differences($0.element.0, $0.element.1, path: "\(path)[\($0.offset)]")
            }
        case let (a as NSNumber, b as NSNumber):
            return abs(a.doubleValue - b.doubleValue) < 1e-6 ? [] : ["\(path): \(a) vs \(b)"]
        case let (a as String, b as String):
            return a == b ? [] : ["\(path): \(a) vs \(b)"]
        default:
            return ["\(path): \(type(of: a)) vs \(type(of: b))"]
        }
    }

    private func sortedByID(_ object: Any) -> Any {
        guard var document = object as? [String: Any], let list = document["interactions"] as? [[String: Any]] else {
            return object
        }
        document["interactions"] = list.sorted { ($0["id"] as? String ?? "") < ($1["id"] as? String ?? "") }
        return document
    }

    func testPythonOutputMatchesTheInAppConverter() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("data")
        let legacy = root.appendingPathComponent("legacy")
        let sources = (try? FileManager.default.contentsOfDirectory(atPath: legacy.path)) ?? []
        let converted = root.appendingPathComponent("stillwater")
        let outputs = ((try? FileManager.default.contentsOfDirectory(atPath: converted.path)) ?? []).filter {
            !$0.hasPrefix(".")
        }
        struct Pair {
            let name: String
            let source: String
            let json: URL
        }
        var files: [Pair] = []
        for folder in outputs.sorted() {
            let directory = converted.appendingPathComponent(folder)
            let json = (try? FileManager.default.contentsOfDirectory(atPath: directory.path))?
                .first { $0.hasSuffix(".stillwater.json") }
            // The character folder drops a trailing `_home` from the exported folder's name.
            let lowered = folder.lowercased()
            let source = sources.first { [lowered, lowered + "_home"].contains($0.lowercased()) }
            if let json, let source {
                files.append(Pair(name: folder, source: source, json: directory.appendingPathComponent(json)))
            }
        }
        if files.isEmpty { throw XCTSkip("Run data/convert_to_stillwater.py first.") }
        var problems: [String] = []
        for pair in files {
            let (name, source, file) = (pair.name, pair.source, pair.json)
            let swift = try LobbyInteractionProfile.load(from: legacy.appendingPathComponent(source)).converted()
            // Colliders of equal depth and size have no defined order in the app, so compare by id.
            let swiftObject = try sortedByID(JSONSerialization.jsonObject(with: swift.encoded()))
            let pythonObject = try sortedByID(JSONSerialization.jsonObject(with: Data(contentsOf: file)))
            problems += differences(swiftObject, pythonObject, path: name).prefix(3)
            // The file must also load as a normal interaction file without warnings.
            let loaded = try StillwaterInteraction.load(from: file)
            if !loaded.warnings.isEmpty { problems.append("\(name): \(loaded.warnings)") }
        }
        XCTAssertEqual(files.count, 40, "Every converted character should have been compared.")
        XCTAssertTrue(problems.isEmpty, problems.joined(separator: "\n"))
    }
}

// swiftlint:enable identifier_name
