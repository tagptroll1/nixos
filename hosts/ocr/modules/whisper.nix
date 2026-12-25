{
  lib,
  pkgs,
  cudaPkgs,
  hostConfig,
  ...
}:
let
  # Speech-to-text for the hub on private, on the card it shares with the
  # receipt reader (ocr.nix) and immich's ML container. The reader comes first:
  # if a server cannot get VRAM, its unit fails and restarts, and the hub uses
  # its own CPU for that language meanwhile.
  #
  # One server holds one model, and neither model can do the other language, so
  # there is one server each. Both models are quantized to leave VRAM for the
  # reader. The hub's own CPU fallback models are the unquantized ones.
  #
  # That does not cover CUDA finding no device at all (a driver/library
  # mismatch, missing device nodes): whisper.cpp then logs "no GPU found" and
  # runs on this CT's CPU, /health still answers ok and the hub keeps using it.
  # Only the journal tells, so check that it names the CUDA device after a
  # deploy or a driver update.

  # The one client.
  clientHost = (import ../../../lib/hosts.nix).private.ip;

  threads = 4;

  servers = {
    whisper-server = {
      language = "en";
      port = 8178;
      model = pkgs.fetchurl {
        url = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.en-q5_1.bin";
        hash = "sha256-v9/0iU3Ldrv2R9ViY+oqlmRUI/FmkXb0hEob+OR4rTA=";
      };
    };
    whisper-server-no = {
      language = "no";
      port = 8179;
      model = pkgs.fetchurl {
        url = "https://huggingface.co/NbAiLab/nb-whisper-small/resolve/main/ggml-model-q5_0.bin";
        name = "ggml-nb-whisper-small-q5_0.bin";
        hash = "sha256-KpAlr7boJfxK5qRmceDLL0PmLx3shycN7qb+YbUoWiA=";
      };
    };
  };

  # POST /inference with a 16 kHz mono WAV. No --convert, so no ffmpeg runs on
  # what a client sends.
  unit = { language, model, port }: {
    description = "whisper.cpp server - speech to text (${language})";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];

    serviceConfig = {
      # The LAN address only: the server has no authentication.
      ExecStart = toString [
        (lib.getExe' cudaPkgs.whisper-cpp "whisper-server")
        "--model ${model}"
        "--language ${language}"
        "--host ${hostConfig.ip}"
        "--port ${toString port}"
        "--threads ${toString threads}"

        # On by default, and its kernels need a newer card than this Pascal one
        # (see flash-attn in ocr.nix).
        "--no-flash-attn"
      ];
      Restart = "on-failure";
      RestartSec = 10;

      # The server prints every transcribed segment on stdout, and has no flag
      # that stops it. Errors and model loading go to stderr, which is kept.
      StandardOutput = "null";
      StandardError = "journal";

      # The receipt reader wins under load. The default weight is 100.
      CPUWeight = 20;

      DynamicUser = true;

      # The card needs the real /dev, so no PrivateDevices. These nodes (the
      # CT's dev0: .. dev4:) and the standard pseudo devices are all it gets.
      DevicePolicy = "closed";
      DeviceAllow = [
        "/dev/nvidia0 rw"
        "/dev/nvidiactl rw"
        "/dev/nvidia-uvm rw"
        "/dev/nvidia-uvm-tools rw"
        "/dev/nvidia-modeset rw"
      ];

      AmbientCapabilities = [ "" ];
      CapabilityBoundingSet = [ "" ];
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      ProtectKernelTunables = true;
      ProtectKernelModules = true;
      ProtectControlGroups = true;
      # AF_UNIX for the CUDA driver, which opens such a socket (cuda-uvmfd)
      # while it initialises.
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
        "AF_UNIX"
      ];
      RestrictNamespaces = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      SystemCallArchitectures = "native";
      SystemCallFilter = [ "@system-service" ];
    };
  };

  ports = map (server: toString server.port) (lib.attrValues servers);
in
{
  imports = [ ./cuda-pkgs.nix ];

  systemd.services = lib.mapAttrs (_: unit) servers;

  # The ports are not opened generally, one source address is let through.
  networking.firewall.extraCommands = lib.concatMapStrings (port: ''
    iptables -A nixos-fw -s ${clientHost} -p tcp --dport ${port} -j nixos-fw-accept
  '') ports;
  networking.firewall.extraStopCommands = lib.concatMapStrings (port: ''
    iptables -D nixos-fw -s ${clientHost} -p tcp --dport ${port} -j nixos-fw-accept || true
  '') ports;

  # No Caddy vhost: private uses public resolvers and cannot resolve the
  # split-DNS *.ybmn.no names, so it connects by address.
}
