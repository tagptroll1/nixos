# Mealie's nightly database dump on media. The asserts hold under
# `nix flake check --no-build`.
{
  lib,
  pkgs,
  media,
}:
let
  inherit (media) config;
  service = config.systemd.services.mealie-db-dump;
  timer = config.systemd.timers.mealie-db-dump;
  inherit (service) script;

  dump = ''runuser -u postgres -- pg_dumpall --clean --if-exists | gzip -6 > "$tmp"'';
  rename = ''mv -f "$tmp" "$out"'';
  prune = ''find "$dumps" -maxdepth 1 -name 'mealie-*.sql.gz' -mtime +14 -delete'';
  prunePartial = ''find "$dumps" -maxdepth 1 -name '.mealie-*.partial' -mtime +1 -delete'';

  tmpfiles = builtins.toJSON {
    inherit (config.systemd.tmpfiles) rules settings;
  };
  bind = config.fileSystems."/var/lib/mealie";
  mealie = config.services.mealie;
in
assert service.unitConfig.RequiresMountsFor == "/mnt/tagp";
assert lib.elem "postgresql.service" service.requires;
assert lib.elem "postgresql.service" service.after;
assert service.serviceConfig.Type == "oneshot";
assert service.serviceConfig.UMask == "0077";
assert !(service.serviceConfig ? User);

assert timer.timerConfig.OnCalendar == "03:00";
assert timer.timerConfig.RandomizedDelaySec == "5m";
assert timer.timerConfig.Persistent;
assert lib.elem "timers.target" timer.wantedBy;

assert lib.hasPrefix "set -euo pipefail\n" script;
assert lib.hasInfix "\ndumps=/mnt/tagp/appdata/mealie-dumps\n" script;
assert lib.hasInfix ''install -d -m 0700 "$dumps"'' script;
assert lib.hasInfix ''tmp="$dumps/.mealie-$stamp.sql.gz.partial"'' script;
assert lib.hasInfix ''out="$dumps/mealie-$stamp.sql.gz"'' script;
# One block, so the rename follows the pipeline and pruning follows the rename.
assert lib.hasInfix "\n${dump}\n${rename}\n\n${prune}\n${prunePartial}\n" script;
# Nothing is deleted before the rename.
assert !(lib.hasInfix "-delete" (lib.head (lib.splitString rename script)));

assert !(lib.hasInfix "mealie-dumps" tmpfiles);
assert bind.device == "/mnt/tagp/appdata/mealie";
assert bind.fsType == "none";
assert bind.options == [ "bind" "x-systemd.requires-mounts-for=/mnt/tagp" ];
assert mealie.enable;
assert mealie.listenAddress == "127.0.0.1";
assert mealie.port == 9925;
assert mealie.database.createLocally;
assert mealie.settings.ALLOW_SIGNUP == "false";
assert mealie.settings.BASE_URL == "https://recipe.ybmn.no";
pkgs.emptyFile
