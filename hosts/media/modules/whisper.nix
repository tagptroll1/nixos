{
  lib,
  pkgs,
  hostConfig,
  ...
}:
let
  # Speech-to-text for the hub on private, on the CPU: nothing is passed through
  # to this VM (memory.nix), so this is stock whisper-cpp without CUDA.

  # The one client.
  clientHost = (import ../../../lib/hosts.nix).private.ip;
  port = 8178;

  # Can be raised as far as the VM's vCPU count allows.
  threads = 4;

  # The same model the hub uses.
  model = pkgs.fetchurl {
    url = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.en.bin";
    hash = "sha256-xhONbVjsyDIgl+D5h8MvG+i7ChhTKj+I9zTRu/nEHl0=";
  };
in
{
  # POST /inference with a 16 kHz mono WAV. No --convert, so no ffmpeg runs on
  # what a client sends.
  systemd.services.whisper-server = {
    description = "whisper.cpp server - speech to text";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];

    serviceConfig = {
      # The LAN address only: the server has no authentication, and everything
      # arriving on tailscale0 is trusted by the firewall here.
      ExecStart = toString [
        (lib.getExe' pkgs.whisper-cpp "whisper-server")
        "--model ${model}"
        "--language en"
        "--host ${hostConfig.ip}"
        "--port ${toString port}"
        "--threads ${toString threads}"
      ];
      Restart = "on-failure";
      RestartSec = 10;

      # The server prints every transcribed segment on stdout, and has no flag
      # that stops it. Errors and model loading go to stderr, which is kept.
      StandardOutput = "null";
      StandardError = "journal";

      # Game servers and OpenCloud win under load. The default weight is 100.
      CPUWeight = 20;

      DynamicUser = true;
      PrivateDevices = true;
      AmbientCapabilities = [ "" ];
      CapabilityBoundingSet = [ "" ];
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectControlGroups = true;
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
      ];
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = [ "@system-service" ];
    };
  };

  # The port is not opened generally, one source address is let through.
  networking.firewall.extraCommands = ''
    iptables -A nixos-fw -s ${clientHost} -p tcp --dport ${toString port} -j nixos-fw-accept
  '';
  networking.firewall.extraStopCommands = ''
    iptables -D nixos-fw -s ${clientHost} -p tcp --dport ${toString port} -j nixos-fw-accept || true
  '';

  # No Caddy vhost: private uses public resolvers and cannot resolve the
  # split-DNS *.ybmn.no names, so it connects by address.
}
