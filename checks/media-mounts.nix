# media's virtiofs mounts are nofail: each container that keeps data on one must
# require it, and the opencloud stack must require its podman network. The
# asserts hold under `nix flake check --no-build`.
{
  lib,
  pkgs,
  media,
}:
let
  services = media.config.systemd.services;
  needs =
    unit: deps:
    lib.all (dep: lib.elem dep services.${unit}.after && lib.elem dep services.${unit}.requires) deps;
  cloud = "mnt-cloud.mount";
  network = "podman-network-opencloud.service";
in
assert needs "podman-opencloud" [ cloud network ];
assert needs "podman-opencloud-collaboration" [ cloud network ];
assert needs "podman-collabora" [ network ];
assert needs "podman-factorio" [ "mnt-games.mount" ];
assert services.podman-factorio.startLimitBurst == 1;
assert services.podman-factorio.startLimitIntervalSec == 3600;
pkgs.emptyFile
