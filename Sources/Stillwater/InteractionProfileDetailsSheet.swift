import SwiftUI

/// What the details sheet shows about an interaction file.
struct InteractionProfileDetails {
    struct Entry: Identifiable {
        let id: String
        let area: String
        let events: [String]
    }

    let fileName: String
    let start: [String]
    let entries: [Entry]
    let warnings: [String]
}

extension StillwaterInteraction {
    func details(fileName: String) -> InteractionProfileDetails {
        InteractionProfileDetails(
            fileName: fileName,
            start: start.map(\.summary),
            entries: interactions.map { interaction in
                let area = interaction.area.map {
                    "\($0.polygon.count) points · depth \($0.depth)"
                } ?? String(localized: "No hit area")
                let hold = interaction.holdDelay > 0 ? " · hold \(interaction.holdDelay)s" : ""
                return InteractionProfileDetails.Entry(
                    id: interaction.id,
                    area: area + hold + (interaction.enabled ? "" : " · disabled"),
                    events: interaction.events.map { "\($0.type.rawValue) → \($0.action.summary)" }
                )
            },
            warnings: warnings
        )
    }
}

private extension InteractionAction {
    var summary: String {
        let suffix = lock ? " · lock" : ""
        switch kind {
        case let .play(play): return "play \(play.clip) (track \(play.track))" + suffix
        case let .sound(sound): return "sound \(sound.file)" + suffix
        case let .follow(follow): return "follow \(follow.bone) (\(follow.mode.rawValue))" + suffix
        case let .cycle(cycle): return "cycle of \(cycle.items.count)" + suffix
        }
    }
}

struct InteractionProfileDetailsSheet: View {
    @Environment(\.dismiss) private var dismiss

    let details: InteractionProfileDetails?
    let error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Interaction data")
                    .font(.title2.weight(.semibold))
                Spacer()
                Label(status, systemImage: symbol)
                    .foregroundStyle(color)
            }
            if let details {
                Text("File: \(details.fileName)")
                Text("Interactions: \(details.entries.count)")
                    .foregroundStyle(.secondary)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !details.start.isEmpty {
                            Text("Start").font(.headline)
                            ForEach(details.start, id: \.self) { Text($0).font(.caption.monospaced()) }
                            Divider()
                        }
                        ForEach(details.entries) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.id).font(.headline)
                                Text(entry.area).font(.caption).foregroundStyle(.secondary)
                                ForEach(Array(entry.events.enumerated()), id: \.offset) { _, event in
                                    Text(event).font(.caption.monospaced())
                                }
                            }
                            Divider()
                        }
                        if !details.warnings.isEmpty {
                            Text("Skipped").font(.headline)
                            ForEach(details.warnings, id: \.self) {
                                Label($0, systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }
            } else {
                Text(error ?? "The interaction data could not be read.")
                    .foregroundStyle(.secondary)
                Text("Expected a .stillwater.json file beside the skeleton, or an exported lobby folder nearby.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
    }

    private var isClean: Bool { details?.warnings.isEmpty == true }

    private var status: String {
        guard let details else { return "Not loaded" }
        return details.warnings.isEmpty ? "Loaded" : "Loaded with skipped entries"
    }

    private var symbol: String { isClean ? "checkmark.circle.fill" : "exclamationmark.triangle" }
    private var color: Color { isClean ? .green : .orange }
}
