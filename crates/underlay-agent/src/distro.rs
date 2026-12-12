//! Where the guest keeps what the agent touches. Arch Linux ARM has its
//! programs in /usr/bin and an /etc of files; NixOS has them under
//! /run/current-system, and an /etc that is the system's build, which the
//! system's configuration changes rather than the agent.

use std::path::{Path, PathBuf};
use std::sync::OnceLock;

/// Whether the guest is NixOS.
pub fn nixos() -> bool {
    static NIXOS: OnceLock<bool> = OnceLock::new();
    *NIXOS.get_or_init(|| Path::new("/etc/NIXOS").exists())
}

/// The user IDs of people's accounts. NixOS gives its build users
/// (nixbld) 30001 and up, and people's accounts IDs below 30000.
pub fn user_ids() -> std::ops::Range<u32> {
    if nixos() { 1000..30000 } else { 1000..60000 }
}

/// PATH for what the agent starts with an environment of its own making.
pub fn path() -> &'static str {
    if nixos() { "/run/wrappers/bin:/run/current-system/sw/bin" } else { "/usr/bin" }
}

/// This program, to run again as another of its commands.
pub fn exe() -> PathBuf {
    std::env::current_exe().unwrap_or_else(|_| PathBuf::from("/usr/lib/underlay/underlay-agent"))
}

/// The time zone database.
pub fn zoneinfo() -> &'static str {
    if nixos() { "/etc/zoneinfo" } else { "/usr/share/zoneinfo" }
}

/// Where the Mac's applications' launcher entries and their icons go: a
/// directory in the desktops' XDG_DATA_DIRS, which on NixOS the system's
/// configuration adds (/usr/local is not in it there).
pub fn mac_apps() -> (&'static str, &'static str) {
    if nixos() {
        ("/var/lib/underlay/share/applications", "/var/lib/underlay/share/underlay/mac-apps")
    } else {
        ("/usr/local/share/applications", "/usr/local/share/underlay/mac-apps")
    }
}
