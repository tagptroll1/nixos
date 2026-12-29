# The root hub's GitHub App key and Forgejo token on private. The asserts hold
# under `nix flake check --no-build`.
{
  lib,
  pkgs,
  private,
}:
let
  hub = private.config.services.hubd-hub;
  appKey = private.config.sops.secrets."hub-github-app-key";
  forgeToken = private.config.sops.secrets."hub-forge-forgejo";
  rootOnly =
    secret:
    baseNameOf secret.sopsFile == "hubSecret.yaml"
    && lib.elem secret.owner [ null "root" ]
    && secret.mode == "0400"
    && secret.restartUnits == [ "hubd-hub.service" ];
in
assert rootOnly appKey;
assert rootOnly forgeToken;
assert hub.githubApp.id == "Iv23liUnGDYcDCxDgz0o";
assert toString hub.githubApp.keyFile == appKey.path;
assert lib.attrNames hub.forgeTokens == [ "git.ybmn.no" ];
assert toString hub.forgeTokens."git.ybmn.no" == forgeToken.path;
pkgs.emptyFile
