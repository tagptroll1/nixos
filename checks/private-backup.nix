# private's restic job covers the Home Assistant and zigbee2mqtt state. The
# asserts hold under `nix flake check --no-build`.
{
  lib,
  pkgs,
  private,
}:
let
  hassDir = private.config.services.home-assistant.configDir;
  zigbee2mqttDir = private.config.services.zigbee2mqtt.dataDir;
  backup = private.config.services.restic.backups.private;
in
assert lib.elem hassDir backup.paths;
assert lib.elem zigbee2mqttDir backup.paths;
assert lib.elem "${hassDir}/home-assistant_v2.db" backup.exclude;
assert lib.elem "${hassDir}/home-assistant_v2.db-wal" backup.exclude;
assert lib.elem "${hassDir}/home-assistant_v2.db-shm" backup.exclude;
assert lib.elem "${hassDir}/home-assistant.log*" backup.exclude;
assert lib.elem "${zigbee2mqttDir}/log" backup.exclude;
pkgs.emptyFile
