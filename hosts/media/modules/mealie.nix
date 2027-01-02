{ config, lib, pkgs, ... }: {
  # Mealie's files live under the `tagp` virtiofs share so they get backed up
  # alongside photos. The bind mount does not cover the database: recipes, users
  # and meal plans are in the local PostgreSQL server on the VM's own disk, so
  # the nightly dump below puts a copy on the share too.
  #
  # Upstream's mealie module uses DynamicUser=true, which is
  # incompatible with bind-mounting /var/lib/mealie directly (systemd manages
  # the StateDirectory under /var/lib/private and bind-mounts it back). We
  # pin a static uid/gid instead, and force
  # DynamicUser off below.
  users.users.mealie = {
    isSystemUser = true;
    group = "mealie";
    uid = 992;
    home = "/var/lib/mealie";
  };
  users.groups.mealie.gid = 992;

  fileSystems."/var/lib/mealie" = {
    device = "/mnt/tagp/appdata/mealie";
    fsType = "none";
    options = [ "bind" "x-systemd.requires-mounts-for=/mnt/tagp" ];
  };

  services.mealie = {
    enable = true;
    listenAddress = "127.0.0.1";
    port = 9925;
    database.createLocally = true;
    settings = {
      ALLOW_SIGNUP = "false";
      BASE_URL = "https://recipe.ybmn.no";
    };
  };

  systemd.services.mealie.serviceConfig = {
    DynamicUser = lib.mkForce false;
    User = "mealie";
    Group = "mealie";
  };

  systemd.services.mealie-db-dump = {
    description = "Dump the Mealie database to the backed-up share";
    # The share is `nofail`: without this, a boot without it would put the dump
    # on the VM's own disk.
    unitConfig.RequiresMountsFor = "/mnt/tagp";
    requires = [ "postgresql.service" ];
    after = [ "postgresql.service" ];
    path = [
      config.services.postgresql.package
      pkgs.util-linux
      pkgs.gzip
      pkgs.coreutils
      pkgs.findutils
    ];

    # Root writes the file, so `postgres` needs no access to the share.
    serviceConfig = {
      Type = "oneshot";
      UMask = "0077";
    };

    # The directory is made here rather than by tmpfiles, which can run while
    # the share is unmounted.
    script = ''
      set -euo pipefail

      dumps=/mnt/tagp/appdata/mealie-dumps
      install -d -m 0700 "$dumps"

      stamp=$(date +%Y-%m-%d)
      tmp="$dumps/.mealie-$stamp.sql.gz.partial"
      out="$dumps/mealie-$stamp.sql.gz"

      runuser -u postgres -- pg_dumpall --clean --if-exists | gzip -6 > "$tmp"
      mv -f "$tmp" "$out"

      find "$dumps" -maxdepth 1 -name 'mealie-*.sql.gz' -mtime +14 -delete
      find "$dumps" -maxdepth 1 -name '.mealie-*.partial' -mtime +1 -delete
    '';
  };

  # Done before home02's backup starts at 03:30.
  systemd.timers.mealie-db-dump = {
    description = "Nightly Mealie database dump";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "03:00";
      Persistent = true;
      RandomizedDelaySec = "5m";
    };
  };
}
