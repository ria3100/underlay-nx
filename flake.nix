{
  description = "Underlay NX: NixOS guests for Underlay, beside its Arch Linux ARM guests";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

  outputs = { self, nixpkgs }:
    let
      system = "aarch64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      lib = nixpkgs.lib;

      # A machine as the app makes it, and one with a password for trying
      # it out by hand.
      nixos = modules: lib.nixosSystem {
        inherit system;
        modules = [ self.nixosModules.underlay-guest ] ++ modules;
      };
    in
    {
      packages.${system} = {
        linux-underlay = pkgs.callPackage ./nix/kernel.nix { };
        underlay-agent = pkgs.callPackage ./nix/agent.nix { };

        # Phase 1a: the kernel and initrd for `underlayd --kernel --initrd`,
        # with the command line that boots this system.
        dev-boot = self.nixosConfigurations.dev.config.system.build.underlayDirectBoot;

        # Phase 1b: a disk that boots through the firmware and systemd-boot.
        dev-image = self.nixosConfigurations.dev.config.system.build.image;
      };

      # The Mac's tools and libraries for building underlayd, its native
      # dependencies and the app: `nix develop`.
      devShells.aarch64-darwin.default =
        nixpkgs.legacyPackages.aarch64-darwin.callPackage ./nix/devshell.nix { };

      nixosModules.underlay-guest = import ./nix/modules/underlay-guest.nix self;

      nixosConfigurations = {
        base = nixos [ ];
        dev = nixos [ ./nix/hosts/dev.nix ];
      };
    };
}
