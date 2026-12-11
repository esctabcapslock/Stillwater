import SpineC

/// Version of the linked runtime core, for example "4.3".
public enum SpineRuntimeVersion {
    public static var current: String {
        "\(spine_major_version()).\(spine_minor_version())"
    }
}
