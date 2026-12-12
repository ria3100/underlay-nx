# The guest agent, from the Rust workspace at the top of the repository
# (crates/underlay-agent), as guest/underlay-agent/PKGBUILD builds it.
{ lib, rustPlatform }:

let
  root = ../.;
  # The workspace and nothing else, so a change to the app or the docs
  # does not make a new agent.
  src = lib.fileset.toSource {
    inherit root;
    fileset = lib.fileset.unions [
      (root + "/Cargo.toml")
      (root + "/Cargo.lock")
      (root + "/rustfmt.toml")
      (root + "/crates")
    ];
  };
  workspace = lib.importTOML (root + "/Cargo.toml");
in
rustPlatform.buildRustPackage {
  pname = "underlay-agent";
  inherit (workspace.workspace.package) version;
  inherit src;
  cargoLock.lockFile = root + "/Cargo.lock";
  cargoBuildFlags = [ "-p" "underlay-agent" ];
  cargoTestFlags = [ "-p" "underlay-agent" ];

  # Where PKGBUILD puts it, with mac-open beside it in bin: the same program
  # under the name that has the Mac open something.
  postInstall = ''
    mkdir -p $out/lib/underlay
    mv $out/bin/underlay-agent $out/lib/underlay/underlay-agent
    ln -s ../lib/underlay/underlay-agent $out/bin/underlay-agent
    ln -s ../lib/underlay/underlay-agent $out/bin/mac-open
    install -Dm644 ${root + "/guest/underlay-agent/org.underlay.Host.conf"} \
      $out/share/dbus-1/system.d/org.underlay.Host.conf
  '';

  meta = {
    description = "Underlay's guest agent";
    license = lib.licenses.gpl3Only;
    mainProgram = "underlay-agent";
    platforms = lib.platforms.linux;
  };
}
