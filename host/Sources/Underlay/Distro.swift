// Which Linux a machine runs: Arch Linux ARM, as Underlay has it, or NixOS.
// Chosen when the machine is first set up and kept in its machine.json;
// what the app does differently for each is here (docs/nixos-port-plan.md,
// 2.7).
import Foundation

enum Distro: String, Codable, CaseIterable, Identifiable {
    case arch
    case nixos

    var id: String { rawValue }

    var title: String {
        switch self {
        case .arch: "Arch Linux ARM"
        case .nixos: "NixOS"
        }
    }

    var line: String {
        switch self {
        case .arch: "Rolling releases, set up with pacman."
        case .nixos: "The whole system in one configuration, built with Nix."
        }
    }

    /// The package manager, for what the first run says.
    var packageTool: String {
        switch self {
        case .arch: "pacman"
        case .nixos: "Nix"
        }
    }

    /// The bundle's packed disk image of this system, if it has one.
    var packedImage: URL {
        switch self {
        case .arch: Bundled.contents.appendingPathComponent("Resources/disk.img.lzfse")
        case .nixos: Bundled.contents.appendingPathComponent("Resources/nixos/disk.img.lzfse")
        }
    }

    /// Whether the bundle can build this system from the network on first
    /// run. NixOS has no builder yet.
    var buildable: Bool { self == .arch && ImageBuild.available }

    /// Whether this bundle can set a machine of this system up at all.
    var available: Bool { FileManager.default.fileExists(atPath: packedImage.path) || buildable }

    /// Whether the first run downloads the system rather than unpacking it.
    var downloads: Bool { !FileManager.default.fileExists(atPath: packedImage.path) && buildable }

    /// Whether the app can encrypt this system's disk (DiskLock): the Arch
    /// guest's initramfs asks the agent for the key; NixOS's does not yet.
    var encrypts: Bool { self == .arch }

    /// Account names the system has for itself.
    func reserves(_ name: String) -> Bool {
        let common = ["root", "bin", "daemon", "mail", "ftp", "http", "nobody", "dbus", "polkitd", "git", "avahi"]
        if common.contains(name) || name.hasPrefix("systemd-") { return true }
        switch self {
        case .arch:
            return name == "alpm"
        case .nixos:
            let own = ["messagebus", "nscd", "sddm", "gdm", "rtkit", "geoclue", "pipewire", "polkituser", "sshd", "nm-openvpn"]
            return own.contains(name) || name.hasPrefix("nixbld")
        }
    }
}
