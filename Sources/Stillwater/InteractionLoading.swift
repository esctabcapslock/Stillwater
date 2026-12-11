import Foundation

extension StillwaterInteraction {
    /// Reads an interaction file. Entries that cannot be used are skipped and listed in `warnings`.
    static func load(from file: URL) throws -> StillwaterInteraction {
        var interaction = try decode(Data(contentsOf: file))
        interaction.baseURL = file.deletingLastPathComponent()
        interaction.removeMissingSounds(in: file.deletingLastPathComponent())
        return interaction
    }

    static func decode(_ data: Data) throws -> StillwaterInteraction {
        let warnings = InteractionWarnings()
        let decoder = JSONDecoder()
        decoder.userInfo[.interactionWarnings] = warnings
        var interaction = try decoder.decode(StillwaterInteraction.self, from: data)
        interaction.warnings = warnings.messages
        interaction.resolveAudioTypes()
        return interaction
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// The interaction file that belongs to a skeleton: `<skeleton name>.stillwater.json` beside it.
    static func fileURL(besides skeletonURL: URL) -> URL {
        skeletonURL.deletingPathExtension().appendingPathExtension(fileExtension)
    }

    /// Rewrites every action, including the ones inside cycles; `transform` returns nil to drop an action.
    mutating func rewriteActions(_ transform: (InteractionAction) -> InteractionAction?) {
        func rewrite(_ action: InteractionAction) -> InteractionAction? {
            guard var changed = transform(action) else { return nil }
            if case var .cycle(cycle) = changed.kind {
                cycle.items = cycle.items.map { ActionList($0.actions.compactMap(rewrite)) }
                changed.kind = .cycle(cycle)
            }
            return changed
        }
        start = start.compactMap(rewrite)
        for index in interactions.indices {
            interactions[index].events = interactions[index].events.compactMap { event in
                rewrite(event.action).map { InteractionEvent(type: event.type, action: $0) }
            }
        }
    }

    /// Drops sound actions whose file does not exist, so playback never has to deal with them.
    mutating func removeMissingSounds(in folder: URL) {
        var missing: [String] = []
        rewriteActions { action in
            guard case let .sound(sound) = action.kind else { return action }
            if FileManager.default.fileExists(atPath: folder.appendingPathComponent(sound.file).path) { return action }
            missing.append(sound.file)
            return nil
        }
        warnings += missing.map { "Skipped a sound that does not exist: \($0)" }
    }

    /// A sound that names an audio type the file does not define plays untyped, with a warning.
    mutating func resolveAudioTypes() {
        let known = Set(audioTypes.map(\.id))
        var unknown: [String] = []
        rewriteActions { action in
            guard case var .sound(sound) = action.kind, let type = sound.audioType, !known.contains(type) else {
                return action
            }
            unknown.append(type)
            sound.audioType = nil
            return InteractionAction(kind: .sound(sound), lock: action.lock)
        }
        warnings += Set(unknown).sorted().map { "A sound uses the undefined audio type \"\($0)\"." }
    }

    /// The definition of an audio type by id.
    func audioType(_ id: String?) -> AudioTypeDefinition? {
        id.flatMap { id in audioTypes.first { $0.id == id } }
    }

    // MARK: - Derived values

    /// The animation to show when nothing is selected: the first one the start actions play.
    var defaultAnimationName: String? {
        startPlays.first?.clip ?? defaultAnimation
    }

    /// The animation the character settles into after any intro.
    var idleAnimationName: String? {
        startPlays.first.flatMap { $0.allPlays.last(where: \.loop)?.clip } ?? defaultAnimation
    }

    private var startPlays: [PlayAction] {
        start.compactMap {
            if case let .play(play) = $0.kind { play } else { nil }
        }
    }

    /// The visible region in skeleton coordinates for a viewport, or nil when the file gives no camera.
    func cameraBounds(viewportSize: CGSize) -> CGRect? {
        guard let camera = scene?.camera else { return nil }
        let aspect = max(0.01, viewportSize.width / max(1, viewportSize.height))
        let scale = scene?.aspectScale?.scale(for: aspect) ?? 1
        // The camera is defined in scene units, so the framing must not depend on the window size.
        let height = CGFloat(camera.height) / scale
        let width = height * aspect
        return CGRect(
            x: CGFloat(camera.centerX) - width / 2,
            y: CGFloat(camera.centerY) - height / 2,
            width: width,
            height: height
        )
    }

    /// A background drawn as its own skeleton beside the character. Nil when the scene root is the character
    /// itself or the files are missing.
    func backgroundFiles(besides skeletonURL: URL) -> (skeleton: URL, atlas: URL)? {
        guard let name = scene?.background?.lowercased(), !name.isEmpty,
              name != skeletonURL.deletingPathExtension().lastPathComponent.lowercased() else { return nil }
        let folder = skeletonURL.deletingLastPathComponent()
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        func file(_ extensions: [String]) -> URL? {
            files.first { candidate in
                extensions.contains(candidate.pathExtension.lowercased())
                    && candidate.deletingPathExtension().lastPathComponent.lowercased() == name
            }
        }
        guard let skeleton = file(["skel", "json"]), let atlas = file(["atlas"]) else { return nil }
        return (skeleton, atlas)
    }
}

/// Finds the interaction data of a skeleton and turns exported lobby folders into interaction files.
enum InteractionDiscovery {
    /// The skeleton's own `.stillwater.json`, or else an exported lobby folder nearby. Writes nothing.
    static func find(for skeletonURL: URL) -> URL? {
        let own = StillwaterInteraction.fileURL(besides: skeletonURL)
        if FileManager.default.fileExists(atPath: own.path) { return own }
        return LobbyInteractionProfile.discover(for: skeletonURL)
    }

    /// Like `find`, but an exported folder is converted into an interaction file first, beside the skeleton or,
    /// when that folder cannot be written, in Application Support. If neither works the folder itself is returned
    /// and read through the converter each time.
    static func prepare(for skeletonURL: URL) -> URL? {
        guard let found = find(for: skeletonURL) else { return nil }
        guard (try? found.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
              let profile = try? LobbyInteractionProfile.load(from: found),
              let data = try? profile.converted().encoded()
        else { return found }
        for target in [StillwaterInteraction.fileURL(besides: skeletonURL), fallbackURL(for: skeletonURL)] {
            do {
                try FileManager.default.createDirectory(
                    at: target.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                try data.write(to: target, options: .atomic)
                return target
            } catch {
                continue
            }
        }
        return found
    }

    private static func fallbackURL(for skeletonURL: URL) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let name = skeletonURL.deletingPathExtension().lastPathComponent
        let key = String(UInt(bitPattern: skeletonURL.standardizedFileURL.path.hashValue), radix: 16)
        return support.appendingPathComponent("Stillwater/Interactions/\(name)-\(key).stillwater.json")
    }
}

extension StillwaterInteraction {
    /// Reads an interaction file, or converts an exported lobby folder on the fly.
    static func loadResolved(from url: URL) throws -> StillwaterInteraction {
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            return try LobbyInteractionProfile.load(from: url).converted()
        }
        return try load(from: url)
    }
}
