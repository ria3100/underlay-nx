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
        modules = [ self.nixosModules.underlay-guest self.nixosModules.underlay-disk self.nixosModules.underlay-desktop ] ++ modules;
      };

      # The guest's /etc/nixos/flake.lock: this flake and its nixpkgs, as
      # the system was built from them. A build from a tree with changes
      # not committed names this flake by its store path.
      github = owner: repo: { type = "github"; inherit owner repo; };
      flakeLock = pkgs.writeText "flake.lock" (builtins.toJSON {
        version = 7;
        root = "root";
        nodes = {
          root.inputs = { underlay = "underlay"; nixpkgs = [ "underlay" "nixpkgs" ]; };
          underlay = {
            inputs.nixpkgs = "nixpkgs";
            locked =
              if self ? rev
              then github "ria3100" "underlay-nx" // { inherit (self) rev narHash lastModified; }
              else { type = "path"; path = self.outPath; inherit (self) narHash lastModified; };
            original = github "ria3100" "underlay-nx";
          };
          nixpkgs = {
            locked = github "NixOS" "nixpkgs" // { inherit (nixpkgs) rev narHash lastModified; };
            original = github "NixOS" "nixpkgs" // { ref = "nixos-26.11"; };
          };
        };
      });
      # Where the builder fetches the system from. The paths no public cache
      # has come with the app (dist/bundle.sh -c) until Underlay NX has a
      # cache of its own.
      nixConf = pkgs.writeText "nix.conf" ''
        substituters = https://cache.nixos.org
        trusted-public-keys = cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=
      '';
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

        # What the app runs to make a NixOS machine's disk (nix/image).
        nixos-builder = pkgs.callPackage ./nix/image {
          kernel = self.packages.${system}.linux-underlay;
          system = self.nixosConfigurations.base.config.system.build.toplevel;
          source = self.outPath;
          inherit flakeLock nixConf;
        };
      };

      # The guest's own flake (nix/guest/flake.nix) builds its system with
      # this: Underlay NX's modules and the guest's.
      lib.nixosSystem = nixos;

      # The Mac's tools and libraries for building underlayd, its native
      # dependencies and the app: `nix develop`.
      devShells.aarch64-darwin.default =
        nixpkgs.legacyPackages.aarch64-darwin.callPackage ./nix/devshell.nix { };

      nixosModules.underlay-guest = import ./nix/modules/underlay-guest.nix self;
      nixosModules.underlay-desktop = import ./nix/modules/underlay-desktop.nix;
      nixosModules.underlay-disk = import ./nix/modules/underlay-disk.nix self;

      nixosConfigurations = {
        # The system a new machine starts from: /etc/nixos as the builder
        # writes it, before the first boot's local.nix.
        base = nixos [ ./nix/guest/configuration.nix ./nix/guest/local.nix ];
        dev = nixos [ ./nix/hosts/dev.nix ];
      };
    };
}
