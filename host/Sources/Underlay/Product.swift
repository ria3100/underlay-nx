// What this build is called and where it keeps its things, so that it and
// Underlay can be on the same Mac (docs/nixos-port-plan.md, 2.8).
enum Product {
    /// The app's name, on screen and for its folders.
    static let name = "Underlay NX"
    static let identifier = "io.github.ria3100.underlay-nx"
    /// Temporary files and sockets begin with it; also the command's name.
    static let prefix = "underlay-nx"
}
