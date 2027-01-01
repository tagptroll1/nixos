# Failed backups and syncs on private are reported to Discord. The asserts hold
# under `nix flake check --no-build`.
{
  lib,
  pkgs,
  private,
}:
let
  services = private.config.systemd.services;
  webhook = private.config.sops.secrets."discord/mail_webhook".path;
  alerts = unit: lib.elem "notify-discord@%n.service" services.${unit}.onFailure;
  notify = services."notify-discord@";
  sends = text: lib.hasInfix text notify.script;
in
assert alerts "restic-backups-private";
assert alerts "financio-sync";
assert notify.serviceConfig.LoadCredential == "webhook:${webhook}";
assert notify.scriptArgs == "%i";
assert sends "${private.config.networking.hostName}: $1 failed";
assert sends "\${MONITOR_SERVICE_RESULT:-unknown}";
# Journals may hold bank data, so none of their content may reach Discord:
# `journalctl` appears only as the escaped hint, never as a command.
assert sends "\\`journalctl -u $1\\`";
assert lib.length (lib.splitString "journalctl" notify.script) == 2;
assert !sends "systemctl";
pkgs.emptyFile
