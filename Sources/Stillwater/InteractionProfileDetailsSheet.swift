import SwiftUI

struct InteractionProfileDetailsSheet: View {
    @Environment(\.dismiss) private var dismiss

    let details: InteractionProfileDetails?
    let error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Interaction Spine data")
                    .font(.title2.weight(.semibold))
                Spacer()
                Label(
                    profileStatus,
                    systemImage: statusSymbol
                )
                .foregroundStyle(statusColor)
            }
            if let details {
                Text("Folder: \(details.directoryName)")
                Text("Enabled drag rigs: \(details.rigCount) · Clip records: \(details.clipCount)")
                    .foregroundStyle(.secondary)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(details.rigs) { rig in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(rig.objectName) · \(rig.boneName)")
                                    .font(.headline)
                                LabeledContent(
                                    String(localized: "Collider width (profile units)"),
                                    value: String(format: "%.1f", rig.colliderWidth)
                                )
                                LabeledContent(
                                    String(localized: "Collider height (profile units)"),
                                    value: String(format: "%.1f", rig.colliderHeight)
                                )
                                LabeledContent(
                                    String(localized: "Collider transform scale"),
                                    value: String(format: "%.3f×", rig.colliderScaleFactor)
                                )
                                if let colliderCenter = rig.colliderCenter {
                                    LabeledContent(
                                        String(localized: "Collider center (profile units)"),
                                        value: colliderCenter
                                    )
                                }
                                if let colliderState = rig.colliderState {
                                    LabeledContent(
                                        String(localized: "Collider state"),
                                        value: colliderState
                                    )
                                }
                                if let gameObjectActive = rig.gameObjectActive {
                                    LabeledContent(
                                        String(localized: "GameObject active"),
                                        value: gameObjectActive ? "Yes" : "No"
                                    )
                                }
                                if let widgetSummary = rig.widgetSummary {
                                    LabeledContent(
                                        String(localized: "UI widget size / pivot / depth"),
                                        value: widgetSummary
                                    )
                                }
                                LabeledContent(
                                    String(localized: "GameObject transform levels"),
                                    value: String(rig.gameObjectTransformCount)
                                )
                                if !rig.hasColliderTransform {
                                    Label(
                                        "Collider GameObject transform missing",
                                        systemImage: "exclamationmark.triangle.fill"
                                    )
                                    .foregroundStyle(.orange)
                                }
                                LabeledContent("Press clip", value: rig.pressClip ?? "Unresolved")
                                LabeledContent("Release clip", value: rig.releaseClip ?? "Unresolved")
                            }
                            Divider()
                        }
                        Text("Files")
                            .font(.headline)
                        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
                            GridRow {
                                Text("Field").font(.caption.weight(.semibold))
                                Text("Meaning").font(.caption.weight(.semibold))
                                Text("Used by").font(.caption.weight(.semibold))
                            }
                            profileField("boxCollider", "Collider width and height", "Pointer hit area")
                            profileField(
                                "boxColliderCenter",
                                "Collider center in object coordinates",
                                "Hit area position"
                            )
                            profileField("gameObjectChain", "Object parent transforms", "Collider transform")
                            profileField("boneChain", "Bone parent transforms", "Map collider to Spine")
                            profileField("bone", "Target bone", "Collider center and hit region")
                            profileField("localPosition", "Parent-relative position", "Transform chain")
                            profileField("localRotation", "Parent-relative rotation", "Transform chain")
                            profileField("localScale", "Parent-relative scale", "Transform chain")
                            profileField("uiWidget", "Width, height, pivot, depth", "UI metadata")
                            profileField("origLocalPos", "Bone rest position", "Drag return position")
                            profileField("min/maxLocalPos", "Allowed local movement range", "Drag clamp")
                            profileField("followDragSpeed01", "Follow speed while held", "Drag movement")
                            profileField("followReleaseSpeed01", "Return speed after release", "Drag return")
                            profileField("triggerDelay", "Press delay in seconds", "Press animation")
                            profileField(
                                "ingClipRef/endClipRef",
                                "Press and release clip references",
                                "Animation lookup"
                            )
                        }
                        ForEach(details.fileNames, id: \.self) { name in
                            Text(name).font(.caption.monospaced())
                        }
                    }
                }
            } else {
                Text(error ?? "The interaction profile could not be read.")
                    .foregroundStyle(.secondary)
                Text("Expected DragIK_*.json profile files in the skeleton folder or a matching data folder.")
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

    private var profileStatus: String {
        guard let details else { return "Not loaded" }
        return details.hasCompleteColliderTransforms ? "Profile loaded" : "Profile incomplete"
    }

    private func profileField(_ name: String, _ meaning: String, _ usage: String) -> some View {
        GridRow {
            Text(name).font(.caption.monospaced())
            Text(String(localized: String.LocalizationValue(meaning)))
                .font(.caption)
            Text(String(localized: String.LocalizationValue(usage)))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var statusSymbol: String {
        guard let details, details.hasCompleteColliderTransforms else { return "exclamationmark.triangle" }
        return "checkmark.circle.fill"
    }

    private var statusColor: Color {
        guard let details, details.hasCompleteColliderTransforms else { return .orange }
        return .green
    }
}
