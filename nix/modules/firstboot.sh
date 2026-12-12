# First boot: the image has no user and root locked, so make the user's
# account here, before the console's login prompt. The app asks for it on
# its first run and the agent hands it over in /run/underlay/account
# (account.rs in underlay-agent); without one, from an app that did not
# ask, it is asked for on the console. The host name, the desktop and
# whether the user is logged in by it go into /etc/nixos/local.nix, and the
# system is switched to it here, on this console, where it shows. Does
# nothing if an account already exists (a development image, say).
set -u
done=/var/lib/underlay/user-created
local=/etc/nixos/local.nix
mark() { mkdir -p "${done%/*}"; touch "$done"; }

# People's accounts: NixOS's build users (nixbld) are 30001 and up.
if awk -F: '$3 >= 1000 && $3 < 30000 { found = 1 } END { exit !found }' /etc/passwd; then
    mark
    exit 0
fi

# make_account NAME PASSWORD: with a group of its own, GID 1000 on a new
# guest, the owner underlayd gives the Mac's shared folders.
make_account() {
    useradd -U -m -G wheel,networkmanager -s /run/current-system/sw/bin/bash "$1" || return 1
    printf '%s:%s\n' "$1" "$2" | chpasswd || return 1
    mark
}

# write_local HOST DESKTOP AUTOLOGIN
write_local() {
    local autologin=null
    [[ -n $3 ]] && autologin="\"$3\""
    cat >"$local.new" <<NIX
# What the app's first run chose. underlay.desktop is none, plasma,
# hyprland or gnome; underlay.autologin a user logged in without a
# password, or null.
{
  networking.hostName = "$1";
  underlay.desktop = "$2";
  underlay.autologin = $autologin;
}
NIX
    mv "$local.new" "$local"
}

say() { printf '\n  \033[1m%s\033[0m\n\n' "$1"; }

# The system local.nix describes, from the network: the desktop comes from
# NixOS's binary cache. Built here, and switched to once this service has
# finished: the switch starts the display manager and restarts the first
# console's getty, which wait for this service, and it would wait for them.
switch() {
    say "$1"
    for ((i = 0; i < 60; i++)); do
        getent hosts cache.nixos.org >/dev/null 2>&1 && break
        sleep 0.5
    done
    if ! nixos-rebuild boot --flake /etc/nixos --no-update-lock-file; then
        say "The set-up did not finish. Once the network is back: sudo nixos-rebuild switch"
        sleep 4
        return 1
    fi
    # A switch starts what the targets already reached want: the display
    # manager's graphical.target is not one of them on the first boot.
    systemd-run --no-block --collect --unit=underlay-firstboot-switch "$(command -v bash)" -c \
        '/nix/var/nix/profiles/system/bin/switch-to-configuration switch; systemctl start --no-block default.target'
    # The host name the switch writes to /etc takes effect at the next boot.
    hostname "$host"
    say "Done."
}

host=$(hostname)

# The app's account: wait for the agent (20 s at most), and once it has
# spoken to the host, three seconds more for what it brings.
account=/run/underlay/account
waited=0
for ((i = 0; i < 200; i++)); do
    [[ -e $account ]] && break
    if [[ -e /run/underlay/host-connected ]]; then
        ((waited++ < 30)) || break
    fi
    sleep 0.1
done
if [[ -e $account ]]; then
    { read -r name; read -r autologin; read -r desktop; IFS= read -r pw; read -r newhost; } <"$account"
    rm -f "$account"
    # The machine's name in the app, as the host name.
    [[ $newhost =~ ^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$ ]] && host=$newhost
    case $desktop in plasma | hyprland | gnome) ;; *) desktop=none ;; esac
    if [[ $name =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] && ! getent passwd "$name" >/dev/null && [[ -n $pw ]] &&
        make_account "$name" "$pw"; then
        unset pw
        [[ $autologin == 1 ]] || name=
        write_local "$host" "$desktop" "$name"
        clear
        case $desktop in
            plasma) title="KDE Plasma" ;; hyprland) title="Hyprland" ;; gnome) title="GNOME" ;; *) title="" ;;
        esac
        if [[ -n $title ]]; then
            switch "Setting up $title. This downloads about a gigabyte; a few minutes."
        else
            switch "Setting up the system."
        fi
        exit 0
    fi
    unset pw
    echo "  The account from the app could not be made; make one here."
fi

clear
cat <<'TEXT'

  NixOS, running on Underlay NX.

  Make your account. It can use sudo; root has no password and cannot
  log in. The system is yours to change in /etc/nixos.

TEXT

while :; do
    read -rp "  User name: " name
    if [[ ! $name =~ ^[a-z_][a-z0-9_-]{0,31}$ ]]; then
        echo "  Lower-case letters, digits, - and _, starting with a letter."
    elif getent passwd "$name" >/dev/null; then
        echo "  $name is taken by the system."
    else
        break
    fi
done

while :; do
    IFS= read -rsp "  Password: " pw; echo
    IFS= read -rsp "  Again: " pw2; echo
    if [[ -z $pw ]]; then
        echo "  The password cannot be empty."
    elif [[ $pw != "$pw2" ]]; then
        echo "  They differ; once more."
    else
        break
    fi
done

make_account "$name" "$pw"
unset pw pw2
echo
echo "  Done. Log in as $name."
sleep 1
