# This machine's own settings: packages, services, users. Then
# `sudo nixos-rebuild switch`. local.nix holds what the app's first run
# chose: the host name, the desktop and who is logged in by it.
{ config, lib, pkgs, ... }:

{
  # environment.systemPackages = with pkgs; [ git vim ];
}
