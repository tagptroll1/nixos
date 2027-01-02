# private's restic job refuses to run without the data disk or forgejo's
# database. The asserts hold under `nix flake check --no-build`.
{
  lib,
  pkgs,
  private,
}:
let
  unit = private.config.systemd.services.restic-backups-private;
  prepare = private.config.services.restic.backups.private.backupPrepareCommand;
  # Everything the prepare script runs before its first sqlite3 call.
  beforeSqlite = lib.head (lib.splitString "/bin/sqlite3 " prepare);
in
assert lib.elem "/mnt/data" (lib.toList (unit.unitConfig.RequiresMountsFor or [ ]));
assert private.config.fileSystems ? "/mnt/data";
# The module's own unit: it still has its backup command and prepare step.
assert lib.any (lib.hasInfix " backup ") (lib.toList unit.serviceConfig.ExecStart);
assert lib.hasInfix "backupPrepareCommand" unit.preStart;
assert lib.hasInfix "if [ ! -f /mnt/data/forgejo/data/forgejo.db ]; then" beforeSqlite;
assert lib.hasInfix ''echo "forgejo database missing: /mnt/data/forgejo/data/forgejo.db" >&2'' beforeSqlite;
assert lib.hasInfix "exit 1" beforeSqlite;
# A missing financio ledger is tolerated.
assert lib.hasInfix ''[ -f "$db" ] || continue'' prepare;
pkgs.emptyFile
