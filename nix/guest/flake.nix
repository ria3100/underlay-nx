# This machine's system: Underlay NX's guest, with what configuration.nix
# adds. After a change, `sudo nixos-rebuild switch`. `nix flake update`
# moves to the newest Underlay NX and the nixpkgs it was built with, which
# its binary cache holds.
{
  inputs.underlay.url = "github:ria3100/underlay-nx";
  inputs.nixpkgs.follows = "underlay/nixpkgs";

  outputs = { underlay, ... }:
    let
      system = underlay.lib.nixosSystem [ ./configuration.nix ./local.nix ];
      host = (import ./local.nix).networking.hostName or "underlay";
    in
    {
      # By the host name, which nixos-rebuild looks for, and by a name that
      # does not change.
      nixosConfigurations = { underlay = system; } // { ${host} = system; };
    };
}
