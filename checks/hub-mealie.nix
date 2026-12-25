# Hub chat's Mealie tools: the root hub on private, its token, and the one hole
# in media's allowlist that lets it in. The asserts hold under
# `nix flake check --no-build`.
{
  lib,
  pkgs,
  inputs,
  private,
  media,
}:
let
  hosts = import ../lib/hosts.nix;
  mealie = private.config.services.hubd-hub.mealie;
  secret = private.config.sops.secrets."hub-mealie-token";
  package = inputs.hub.packages.x86_64-linux.mealie-mcp-server;
  vhosts = media.config.services.caddy.virtualHosts;
  allow = "@trusted client_ip 10.2.0.0/24 10.2.10.0/24 192.168.0.0/24 100.64.0.0/10 127.0.0.1/8 10.89.0.0/16";
  allows = extra: vhost: lib.hasInfix "${allow}${extra}\n" vhost.extraConfig;
in
assert mealie.url == "https://recipe.ybmn.no";
assert toString mealie.keyFile == secret.path;
assert toString mealie.mcp == "${package}/bin/mealie-mcp-server";
assert baseNameOf secret.sopsFile == "hubSecret.yaml";
assert lib.elem secret.owner [ null "root" ];
assert secret.mode == "0400";
assert secret.restartUnits == [ "hubd-hub.service" ];
assert hosts.private.ip == "10.0.20.5";
assert allows " ${hosts.private.ip}" vhosts."recipe.ybmn.no";
# Every other vhost has the plain allowlist, nothing appended.
assert lib.all (allows "") (lib.attrValues (removeAttrs vhosts [ "recipe.ybmn.no" ]));
pkgs.emptyFile
