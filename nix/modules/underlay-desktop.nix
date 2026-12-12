# The desktop the app's first run chose (setup-desktop in the Arch guest):
# what a laptop is expected to have whatever the desktop, the desktop with a
# few companions, a display manager that logs the user in, and starting
# files in the user's home where the desktop's own defaults do not fit
# this machine. Set in /etc/nixos/local.nix, which firstboot writes.
{ config, lib, pkgs, ... }:

let
  cfg = config.underlay;
  desktop = cfg.desktop;
  files = ../../guest/underlay-guest/desktop;
  graphical = desktop != "none";

  # WebGL and the compositor through ANGLE on Vulkan, the Mac's GPU through
  # Venus (guest/underlay-guest/chromium-flags.conf says why each). A script
  # in front of the cached package rather than chromium.override, whose
  # wrapper the guest would build, with a compiler it would download first.
  flags = lib.escapeShellArgs [
    "--use-angle=vulkan"
    "--enable-features=Vulkan,VulkanFromANGLE,DefaultANGLEVulkan"
    "--disable-angle-features=supportsIncrementalPresent"
    "--ignore-gpu-blocklist"
  ];
  chromium = pkgs.runCommand "chromium-underlay" { } ''
    mkdir -p $out/bin $out/share/applications
    for d in ${pkgs.chromium}/share/*; do
      [ "''${d##*/}" = applications ] || ln -s "$d" $out/share/
    done
    printf '#!${pkgs.runtimeShell}\nexec ${pkgs.chromium}/bin/chromium %s "$@"\n' ${lib.escapeShellArg flags} > $out/bin/chromium
    chmod +x $out/bin/chromium
    ln -s chromium $out/bin/chromium-browser
    for f in ${pkgs.chromium}/share/applications/*.desktop; do
      sed "s|${pkgs.chromium}/bin/chromium|$out/bin/chromium|g" "$f" > $out/share/applications/''${f##*/}
    done
  '';

  # Hyprland's starting file, with its Polkit agent left to the user
  # service below: the path it names is Arch's.
  hyprlandLua = pkgs.runCommand "hyprland.lua" { } ''
    sed '/polkit-gnome-authentication-agent-1/s|^\( *\)|\1-- Started by systemd (polkit-gnome-agent.service): |' \
      ${files}/hyprland/hyprland.lua > $out
  '';

  # What the user gets once per desktop: FILE in the home, from SOURCE.
  given = {
    hyprland = {
      ".config/hypr/hyprland.lua" = hyprlandLua;
      ".config/waybar/config.jsonc" = "${files}/hyprland/waybar.jsonc";
      ".config/waybar/style.css" = "${files}/hyprland/waybar.css";
      ".config/kitty/kitty.conf" = "${files}/hyprland/kitty.conf";
      ".config/fuzzel/fuzzel.ini" = "${files}/hyprland/fuzzel.ini";
      ".config/mako/config" = "${files}/hyprland/mako";
    };
    plasma = {
      ".config/kcminputrc" = "${files}/plasma/kcminputrc";
      ".config/kwinrc" = "${files}/plasma/kwinrc";
      ".config/powerdevilrc" = "${files}/plasma/powerdevilrc";
      ".config/kscreenlockerrc" = "${files}/plasma/kscreenlockerrc";
      ".config/kwalletrc" = "${files}/plasma/kwalletrc";
    };
    gnome = { };
    none = { };
  }.${desktop};

  giveScript = pkgs.writeShellScript "underlay-home-defaults" ''
    set -u
    user=${lib.escapeShellArg cfg.autologin}
    home=$(getent passwd "$user" | cut -d: -f6)
    [ -n "$home" ] || exit 0
    group=$(id -gn "$user")
    # give FILE SOURCE: unless the user has the file.
    give() {
      [ -e "$home/$1" ] && return
      install -Dm644 -o "$user" -g "$group" "$2" "$home/$1"
      # The directories install made on the way are root's.
      d=''${1%/*}
      while [ "$d" != "$1" ] && [ -n "$d" ]; do
        chown "$user:$group" "$home/$d"
        case $d in */*) d=''${d%/*} ;; *) break ;; esac
      done
    }
    ${lib.concatStrings (lib.mapAttrsToList (f: src: "give ${lib.escapeShellArg f} ${src}\n") given)}
  '';
in
{
  options.underlay = {
    desktop = lib.mkOption {
      type = lib.types.enum [ "none" "plasma" "hyprland" "gnome" ];
      default = "none";
      description = "The desktop: none for the console alone.";
    };
    autologin = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "A user logged in without a password, on the desktop or else the first console.";
    };
  };

  config = lib.mkMerge [
    {
      services.getty.autologinUser = lib.mkIf (!graphical) cfg.autologin;
    }

    (lib.mkIf graphical {
      # Sound, with the priority rtkit gives its threads.
      services.pipewire = {
        enable = true;
        pulse.enable = true;
        alsa.enable = true;
      };
      security.rtkit.enable = true;
      security.polkit.enable = true;
      fonts.packages = with pkgs; [ noto-fonts noto-fonts-color-emoji jetbrains-mono ];
      environment.systemPackages = [ chromium pkgs.xdg-user-dirs ];

      services.displayManager.autoLogin = lib.mkIf (cfg.autologin != null) {
        enable = true;
        user = cfg.autologin;
      };

      # The starting files, once for each user and desktop: a file the user
      # deletes stays deleted.
      systemd.services.underlay-home-defaults = lib.mkIf (cfg.autologin != null && given != { }) {
        description = "Give the user the desktop's starting files";
        wantedBy = [ "multi-user.target" ];
        before = [ "display-manager.service" ];
        after = [ "local-fs.target" ];
        unitConfig.ConditionPathExists = "!/var/lib/underlay/home-defaults/${cfg.autologin}-${desktop}";
        path = with pkgs; [ coreutils getent shadow ];
        serviceConfig.Type = "oneshot";
        script = ''
          ${giveScript}
          mkdir -p /var/lib/underlay/home-defaults
          touch /var/lib/underlay/home-defaults/${cfg.autologin}-${desktop}
        '';
      };
    })

    (lib.mkIf (desktop == "plasma" || desktop == "hyprland") {
      services.displayManager.sddm = {
        enable = true;
        wayland.enable = true;
      };
    })

    (lib.mkIf (desktop == "plasma") {
      services.desktopManager.plasma6.enable = true;
      services.desktopManager.plasma6.enableQt5Integration = false;
      services.displayManager.defaultSession = "plasma";
      # The Arch guest's set: Plasma with a terminal, files, archives and
      # screenshots, not KDE's every application.
      environment.plasma6.excludePackages = with pkgs.kdePackages; [
        elisa gwenview okular kate ktexteditor khelpcenter krdp plasma-keyboard
        qtvirtualkeyboard union qrca discover plasma-workspace-wallpapers
      ];
      environment.systemPackages = with pkgs.kdePackages; [
        konsole dolphin ark spectacle plasma-systemmonitor kwalletmanager
      ];
    })

    (lib.mkIf (desktop == "hyprland") {
      programs.hyprland = {
        enable = true;
        withUWSM = true;
      };
      services.displayManager.defaultSession = "hyprland-uwsm";
      xdg.portal.extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
      environment.systemPackages = with pkgs; [
        kitty fuzzel waybar mako grim slurp wl-clipboard brightnessctl nautilus libnotify
      ];
      # A Polkit agent for the session, which Hyprland has none of.
      systemd.user.services.polkit-gnome-agent = {
        description = "Polkit authentication agent";
        wantedBy = [ "graphical-session.target" ];
        partOf = [ "graphical-session.target" ];
        after = [ "graphical-session.target" ];
        serviceConfig = {
          ExecStart = "${pkgs.polkit_gnome}/libexec/polkit-gnome-authentication-agent-1";
          Restart = "on-failure";
        };
      };
    })

    (lib.mkIf (desktop == "gnome") {
      services.desktopManager.gnome.enable = true;
      services.displayManager.gdm.enable = true;
      # GNOME's own small set, as the Arch guest installs it, not every app.
      services.gnome.core-apps.enable = false;
      # No welcome tour at the first login, as in the Arch guest.
      environment.gnome.excludePackages = [ pkgs.gnome-tour ];
      environment.systemPackages = with pkgs; [ gnome-console nautilus gnome-text-editor gnome-backgrounds ];
      # guest/underlay-guest/desktop/gnome/00-underlay, as the system's.
      programs.dconf.profiles.user.databases = [{
        settings = {
          "org/gnome/desktop/peripherals/touchpad" = {
            tap-to-click = true;
            natural-scroll = true;
            click-method = "fingers";
          };
          "org/gnome/mutter".experimental-features = [ "scale-monitor-framebuffer" ];
          # When the screen blanks and the machine sleeps is the Mac's to
          # decide: a timer here would count time in macOS as idle, and lock.
          "org/gnome/desktop/session".idle-delay = lib.gvariant.mkUint32 0;
          "org/gnome/settings-daemon/plugins/power" = {
            sleep-inactive-ac-type = "nothing";
            sleep-inactive-battery-type = "nothing";
            idle-dim = false;
          };
        };
      }];
    })
  ];
}
