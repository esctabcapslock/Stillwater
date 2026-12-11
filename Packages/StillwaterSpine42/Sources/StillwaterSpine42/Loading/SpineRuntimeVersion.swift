import SpineCppLite

/// Version of the linked runtime core, for example "4.2".
public enum SpineRuntimeVersion {
    public static var current: String {
        "\(spine_major_version()).\(spine_minor_version())"
    }
}
