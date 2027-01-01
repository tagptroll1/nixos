# The private restic job skips hubd's worktrees, cache and clones but keeps its
# task store, and skips the live forgejo and financio databases. The paths are
# literals, so the asserts don't just compare restic.nix with itself. The asserts
# hold under `nix flake check --no-build`.
{
  lib,
  pkgs,
  private,
}:
let
  backup = private.config.services.restic.backups.private;
  excluded = path: lib.elem path backup.exclude;
in
assert lib.elem "/var/lib/hubd" backup.paths;
assert excluded "/var/lib/hubd/state/worktrees";
assert excluded "/var/lib/hubd/clones";
assert excluded "/var/lib/hubd/cache";
assert !excluded "/var/lib/hubd/worktrees";
assert lib.all excluded [
  "/mnt/data/forgejo/data/forgejo.db"
  "/mnt/data/forgejo/data/forgejo.db-wal"
  "/mnt/data/forgejo/data/forgejo.db-shm"
  "/mnt/data/forgejo/log"
  "/mnt/data/forgejo/data/tmp"
  "/var/lib/financio/tenants/*/database.db"
  "/var/lib/financio/tenants/*/database.db-wal"
  "/var/lib/financio/tenants/*/database.db-shm"
  "/var/lib/financio/database.db"
  "/var/lib/financio/database.db-wal"
  "/var/lib/financio/database.db-shm"
];
assert !excluded "/var/lib/hubd";
assert !excluded "/var/lib/hubd/state";
pkgs.emptyFile
