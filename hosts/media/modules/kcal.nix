{
  lib,
  pkgs,
  ...
}:
let
  # kcal is a calorie tracker: Go, pure, no cgo, SQLite, SvelteKit UI embedded in
  # the binary. It has no auth and its /mcp endpoint writes data, so it listens
  # on loopback only and the one way in is Caddy's trusted matcher
  # (caddy.nix, kcal.ybmn.no).
  #
  # The binary is built by the Forgejo runner on private and pushed here, the
  # same shape as financio-ocr (hosts/ocr/modules/ocr.nix). This host cannot
  # fetch from private, so the binary travels the allowed direction.
  #
  # A NixOS generation rollback does NOT roll kcal back. To undo a bad deploy,
  # point `current` at the previous release and restart:
  #
  #   ln -sfn <sha> /var/lib/kcal-releases/current.tmp
  #   mv -T /var/lib/kcal-releases/current.tmp /var/lib/kcal-releases/current
  #   systemctl restart kcal
  releases = "/var/lib/kcal-releases";
  binary = "${releases}/current/kcal";
  port = 8095;

  # The data lives on the tagp virtiofs share so it is backed up.
  dataDir = "/mnt/tagp/appdata/kcal";

  # The runner's whole vocabulary on this host. Its key is bound to this script
  # with an authorized_keys `command=`, so nothing else can be run with it.
  #
  # Three verbs: put the binary somewhere, say so, and ask whether it came up.
  # The say-so is what the path unit below watches, so the runner needs no sudo
  # and no root unit.
  deployShell = pkgs.writeShellApplication {
    name = "kcal-deploy-shell";
    runtimeInputs = with pkgs; [
      coreutils
      rsync
      curl
    ];
    text = ''
      cmd=''${SSH_ORIGINAL_COMMAND:-}

      case "$cmd" in
        # rsync's own server side. The destination is checked below, because
        # rsync will happily write wherever it is pointed.
        "rsync --server "*)
          case "$cmd" in
            *" ${releases}/"*) ;;
            *) echo "kcal-deploy: rsync outside ${releases} refused" >&2; exit 1 ;;
          esac
          case "$cmd" in
            *..*) echo "kcal-deploy: .. in path refused" >&2; exit 1 ;;
            *) ;;
          esac
          exec $cmd
          ;;

        # publish <sha>: make an uploaded release the current one. The symlink
        # is swapped by rename, so a half-written upload is never what systemd
        # starts.
        "publish "*)
          sha=''${cmd#publish }
          case "$sha" in
            *[!0-9a-f]* | "") echo "kcal-deploy: not a commit sha" >&2; exit 1 ;;
            *) ;;
          esac
          if [ ! -x "${releases}/$sha/kcal" ]; then
            echo "kcal-deploy: no binary at ${releases}/$sha" >&2
            exit 1
          fi
          ln -sfn "$sha" "${releases}/current.tmp"
          mv -T "${releases}/current.tmp" "${releases}/current"
          touch "${releases}/.stamp"
          echo "published $sha"
          ;;

        # health: lets CI see that the new release is answering. Loopback only,
        # so the runner learns nothing it could not get from Caddy.
        "health")
          curl -sf --max-time 2 http://127.0.0.1:${toString port}/api/health
          ;;

        *)
          echo "kcal-deploy: refused" >&2
          exit 1
          ;;
      esac
    '';
  };
in
{
  # A static user: it owns the releases directory, which a dynamic uid cannot.
  users.users.kcal-deploy = {
    isSystemUser = true;
    group = "kcal-deploy";
    home = releases;
    # Needs a real shell for sshd to run the forced command through it.
    shell = pkgs.bashInteractive;
    openssh.authorizedKeys.keys = [
      # The Forgejo runner on private. `restrict` turns off every forwarding
      # and tty feature; `command=` means the key can do nothing but the verbs
      # in deployShell above.
      ''command="${lib.getExe deployShell}",restrict ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPlWQSn0kHWPeP/caBPsF2xuEpogiGHi4GPJpyz8qbFz forgejo-runner@private''
    ];
  };
  users.groups.kcal-deploy = { };

  # Static ids: kcal owns files on the virtiofs share, and a dynamic uid would
  # not match them across rebuilds.
  users.users.kcal = {
    isSystemUser = true;
    group = "kcal";
    uid = 990;
  };
  users.groups.kcal.gid = 990;

  # 0755 on releases: the runner writes there and root reads it. Nothing secret
  # is in it, only built binaries.
  systemd.tmpfiles.rules = [
    "d ${releases} 0755 kcal-deploy kcal-deploy - -"
    "d ${dataDir} 0750 kcal kcal - -"
  ];

  systemd.services.kcal = {
    description = "kcal - calorie tracker";
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];

    environment = {
      # Loopback: no auth, Caddy is the only way in.
      BIND_ADDR = "127.0.0.1";
      PORT = toString port;
      DATA_DIR = dataDir;
    };

    unitConfig = {
      # Before the first deploy there is no binary; without this the unit
      # fail-loops on 203/EXEC. kcal-deploy starts it once a release exists.
      ConditionPathExists = binary;
      RequiresMountsFor = "/mnt/tagp";
    };

    serviceConfig = {
      ExecStart = binary;
      User = "kcal";
      Group = "kcal";
      Restart = "on-failure";
      RestartSec = 5;

      NoNewPrivileges = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      PrivateDevices = true;
      ReadWritePaths = [ dataDir ];
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
        "AF_UNIX"
      ];
      RestrictNamespaces = true;
      LockPersonality = true;
      MemoryDenyWriteExecute = true;
      SystemCallFilter = [ "@system-service" ];
    };
  };

  # CI touches .stamp as the last thing a green build does. Watching a file the
  # runner writes keeps the runner privilege-free: it can put a binary in a
  # directory and say so, and this host decides what that means.
  systemd.paths.kcal-deploy = {
    description = "kcal release watcher";
    wantedBy = [ "multi-user.target" ];

    pathConfig.PathModified = "${releases}/.stamp";
  };

  systemd.services.kcal-deploy = {
    description = "kcal deploy";

    path = with pkgs; [
      coreutils
      systemd
    ];

    serviceConfig.Type = "oneshot";

    script = ''
      set -euo pipefail

      rev=$(readlink ${releases}/current || true)
      if [ -z "$rev" ]; then
        echo "no current release to deploy" >&2
        exit 1
      fi

      # Logged on every deploy so `journalctl -u kcal-deploy` answers "what is
      # running" on its own.
      echo "deploying kcal $rev"
      systemctl restart kcal.service
    '';
  };
}
