{
  pkgs,
  config,
  lib,
  ...
}:
let
  factorioData = "/mnt/games/factorio";

  # Factorio Server Manager (FSM) owns the factorio headless process and exposes a
  # web UI for start/stop, saves, mods and server-settings.

  # Replaces the image's /opt/entrypoint.sh, which takes no args, so FSM can get
  # --autostart. A crash mid-autosave leaves a partial *.tmp.zip that FSM's
  # "Load Latest" would pick, so those are removed before starting.
  entrypoint = pkgs.writeText "fsm-entrypoint.sh" ''
    set -e
    rm -f /opt/factorio/saves/*.tmp.zip
    cd /opt
    curl --location "https://www.factorio.com/get-download/''${FACTORIO_VERSION}/headless/linux64" \
         --output /tmp/factorio.tar.xz
    tar -xf /tmp/factorio.tar.xz
    rm /tmp/factorio.tar.xz
    cd /opt/fsm
    exec ./factorio-server-manager --conf /opt/fsm-data/conf.json --dir /opt/factorio --port 80 --autostart true
  '';

in
{
  # /opt/factorio holds the downloaded binary + saves/ mods/ config/; /opt/fsm-data
  # holds conf.json, sqlite.db and logs. Persist both on the games share. Container
  # runs as root (rootful podman → host root) so it can write into these regardless
  # of the games ownership; games:games 2770 keeps tagp able to inspect them.
  options.myServices.factorio-server.enable = lib.mkEnableOption "The factorio dedicated server and web interface";

  config = lib.mkIf config.myServices.factorio-server.enable {
    systemd.tmpfiles.settings."10-factorio" = {
      "${factorioData}".d = {
        user = "games";
        group = "games";
        mode = "2770";
      };
      "${factorioData}/factorio".d = {
        user = "games";
        group = "games";
        mode = "2770";
      };
      "${factorioData}/factorio/mods".d = {
        user = "games";
        group = "games";
        mode = "2770";
      };
      "${factorioData}/factorio/saves".d = {
        user = "games";
        group = "games";
        mode = "2770";
      };
      "${factorioData}/factorio/config".d = {
        user = "games";
        group = "games";
        mode = "2770";
      };
      "${factorioData}/fsm-data".d = {
        user = "games";
        group = "games";
        mode = "2770";
      };
    };

    virtualisation.oci-containers.containers.factorio = {
      image = "docker.io/ofsm/ofsm:latest";
      ports = [
        "34197:34197/udp" # factorio game port — public via Pangolin raw UDP resource (newt tunnel)
        "127.0.0.1:8090:80" # FSM web UI — loopback only, exposed via Caddy
      ];
      environment = {
        FACTORIO_VERSION = "stable";
        # FSM↔factorio RCON, internal to the container only (never exposed).
        RCON_PASS = "factorio-rcon-internal";
      };
      entrypoint = "/bin/sh";
      cmd = [ "/opt/fsm-entrypoint.sh" ];
      # FSM stays up when factorio dies. Healthcheck kills the container once no
      # factorio process exists, or once the crash handler has written to the game
      # log (a crashed factorio can hang instead of exiting), so systemd restarts
      # it (Restart=on-failure). The pattern matches only the crash handler's own
      # line format: chat goes to factorio-server-console.log and mod log() lines
      # start with "Script @". factorio rotates current.log on start.
      extraOptions = [
        "--health-cmd=grep -qx factorio /proc/[0-9]*/comm && ! grep -qaE '^ *[0-9]+\\.[0-9]+ Error CrashHandler\\.cpp' /opt/factorio/factorio-current.log"
        "--health-interval=1m"
        "--health-retries=3"
        "--health-start-period=10m"
        "--health-on-failure=kill"
      ];
      volumes = [
        "${entrypoint}:/opt/fsm-entrypoint.sh:ro"
        "${factorioData}/factorio:/opt/factorio"
        "${factorioData}/factorio/mods:/opt/factorio/mods"
        "${factorioData}/factorio/saves:/opt/factorio/saves"
        "${factorioData}/factorio/config:/opt/factorio/config"
        "${factorioData}/fsm-data:/opt/fsm-data"
      ];
    };

    # One automatic restart per hour. A second crash within the hour leaves the
    # unit failed; `systemctl reset-failed podman-factorio` clears it.
    # /mnt/games is nofail, so without requiring the mount the container would
    # bind empty directories on the root disk.
    systemd.services.podman-factorio = {
      after = [ "mnt-games.mount" ];
      requires = [ "mnt-games.mount" ];
      startLimitBurst = 1;
      startLimitIntervalSec = 3600;
    };
  };
}
