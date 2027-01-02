# Private's restic backup keeps the hub's task store and skips what is rebuilt
# from git. The asserts hold under `nix flake check --no-build`.
{
  lib,
  pkgs,
  private,
}:
let
  hub = private.config.services.hubd-hub;
  backup = private.config.services.restic.backups.private;
  excluded = path: lib.elem path backup.exclude;
  forgejo = private.config.services.forgejo.stateDir;
  financio = "/var/lib/financio";
in
assert lib.elem "/var/lib/hubd" backup.paths;
assert excluded "${hub.stateDir}/worktrees";
assert !excluded "/var/lib/hubd/worktrees";
assert excluded "/var/lib/hubd/cache";
assert excluded hub.clones;
assert !excluded hub.stateDir;
assert lib.all excluded [
  "${forgejo}/data/forgejo.db"
  "${forgejo}/data/forgejo.db-wal"
  "${forgejo}/data/forgejo.db-shm"
  "${forgejo}/log"
  "${forgejo}/data/tmp"
  "${financio}/tenants/*/database.db"
  "${financio}/tenants/*/database.db-wal"
  "${financio}/tenants/*/database.db-shm"
  "${financio}/database.db"
  "${financio}/database.db-wal"
  "${financio}/database.db-shm"
];
pkgs.emptyFile
