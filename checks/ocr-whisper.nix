# What ocr's whisper server has to keep true. The asserts hold under
# `nix flake check --no-build`; the run of the real binary needs a build.
{
  lib,
  pkgs,
  inputs,
  ocr,
  media,
}:
let
  config = ocr.config;
  unit = config.systemd.services.whisper-server;
  service = unit.serviceConfig;
  firewall = config.networking.firewall;
  exec = service.ExecStart;
  cudaPkgs = ocr._module.args.cudaPkgs;
  cudaServer = lib.getExe' cudaPkgs.whisper-cpp "whisper-server";
  llamaCpp = config.services.llama-cpp.package;
  # splitString hands the source string's context to every piece, so it has to
  # go first: the flags would otherwise carry the CUDA build into the run below.
  flags = lib.filter (lib.hasPrefix "--") (
    lib.splitString " " (builtins.unsafeDiscardStringContext exec)
  );

  # The receipt reader's llama.cpp as it was built before the instance moved to
  # a file of its own.
  readerLlamaCpp =
    (import inputs.nixpkgs {
      inherit (pkgs.stdenv.hostPlatform) system;
      config = {
        allowUnfree = true;
        cudaSupport = true;
        cudaCapabilities = [ "6.1" ];
      };
      overlays = [ (final: prev: { cudaPackages = final.cudaPackages_12; }) ];
    }).llama-cpp;

  # The lines of a firewall script that mention the port.
  portLines = script: lib.filter (lib.hasInfix "8178") (lib.splitString "\n" script);
  rule = "-s 10.0.20.5 -p tcp --dport 8178 -j nixos-fw-accept";

  opened =
    ports: ranges:
    lib.elem 8178 ports || lib.any (r: r.from <= 8178 && 8178 <= r.to) ranges;
  openedAnywhere =
    fw:
    opened fw.allowedTCPPorts fw.allowedTCPPortRanges
    || lib.any (i: opened i.allowedTCPPorts i.allowedTCPPortRanges) (lib.attrValues fw.interfaces);

  # A build cannot reach a GPU, so this runs the stock package on the CPU. The
  # CUDA build must not become a dependency of it: its store path is replaced,
  # and dropped from the string's context.
  server = lib.getExe' pkgs.whisper-cpp "whisper-server";
  context = removeAttrs (builtins.getContext exec) [
    (builtins.unsafeDiscardStringContext cudaPkgs.whisper-cpp.drvPath)
  ];
  args = builtins.appendContext (builtins.unsafeDiscardStringContext (
    lib.replaceStrings [ cudaServer "--host 10.2.10.20 " ] [ "" "--host 127.0.0.1 " ] exec
  )) context;

  # Every flag of the unit has to be in the server's --help, and a real request,
  # on loopback, must leave no transcript on stderr, which is what reaches the
  # journal. `nix flake check --no-build` only evaluates this; build it with
  # `nix build -L .#checks.x86_64-linux.ocr-whisper`.
  script = ''
    ${server} --help > help.txt 2>&1 || true
    cat help.txt
    for flag in ${lib.escapeShellArgs flags}; do
      if ! grep -qE -- "(^|[[:space:]])$flag([[:space:],]|$)" help.txt; then
        echo "whisper-server does not list $flag"
        exit 1
      fi
    done

    ${server} ${args} --no-gpu > stdout.log 2> stderr.log &
    pid=$!
    curl -sS -o /dev/null --retry 120 --retry-delay 1 --retry-connrefused http://127.0.0.1:8178/ \
      || { cat stderr.log; exit 1; }
    before=$(wc -l < stderr.log)
    curl -sS --fail-with-body -F file=@${pkgs.whisper-cpp.src}/samples/jfk.wav -F response_format=json \
      http://127.0.0.1:8178/inference > response.json || { cat stderr.log; exit 1; }
    kill $pid
    wait $pid || true

    echo "--- response"
    cat response.json
    echo "--- stderr written for the request"
    tail -n +$((before + 1)) stderr.log
    echo "--- end of stderr"
    grep -qi country response.json
    if grep -qiE "country|fellow americans" stderr.log; then
      echo "transcript text on stderr"
      exit 1
    fi
    cp stderr.log $out
  '';
  run = pkgs.runCommand "ocr-whisper-run" { nativeBuildInputs = [ pkgs.curl ]; } script;
  scriptInputs = builtins.getContext script;
  isScriptInput =
    package: scriptInputs ? ${builtins.unsafeDiscardStringContext package.drvPath};
in
# The run must not build anything with CUDA.
assert !(isScriptInput cudaPkgs.whisper-cpp);
assert !(isScriptInput llamaCpp);
# whisper-cpp from the CUDA instance, built for this card on CUDA 12, with its
# ggml coming from the same llama.cpp the receipt reader runs.
assert lib.hasPrefix "${cudaServer} --model " exec;
assert cudaPkgs.config.cudaSupport;
assert cudaPkgs.config.cudaCapabilities == [ "6.1" ];
assert lib.versions.major cudaPkgs.cudaPackages.cudaMajorMinorVersion == "12";
assert cudaPkgs.whisper-cpp.drvPath != pkgs.whisper-cpp.drvPath;
assert lib.any (p: p.drvPath == llamaCpp.drvPath) cudaPkgs.whisper-cpp.propagatedBuildInputs;
assert llamaCpp.drvPath == readerLlamaCpp.drvPath;

assert builtins.match ".*-ggml-small\\.en\\.bin --language en --host 10\\.2\\.10\\.20 --port 8178 --threads [1-9][0-9]* --no-flash-attn" exec != null;
assert lib.elem "network-online.target" unit.after;
assert lib.elem "network-online.target" unit.wants;
assert lib.elem "multi-user.target" unit.wantedBy;

assert portLines firewall.extraCommands == [ "iptables -A nixos-fw ${rule}" ];
assert portLines firewall.extraStopCommands == [ "iptables -D nixos-fw ${rule} || true" ];
assert !(openedAnywhere firewall);

assert !(service.PrivateDevices or false);
assert service.DevicePolicy == "closed";
assert
  service.DeviceAllow == map (node: "/dev/${node} rw") [
    "nvidia0"
    "nvidiactl"
    "nvidia-uvm"
    "nvidia-uvm-tools"
    "nvidia-modeset"
  ];
# The driver's libcuda, in /run/opengl-driver/lib.
assert config.hardware.graphics.enable;

assert service.DynamicUser;
assert service.ProtectSystem == "strict";
assert service.ProtectHome;
assert service.PrivateTmp;
assert service.NoNewPrivileges;
assert service.CapabilityBoundingSet == [ "" ];
assert service.AmbientCapabilities == [ "" ];
# AF_UNIX is for the CUDA driver; services.llama-cpp allows the same three.
assert service.RestrictAddressFamilies == [ "AF_INET" "AF_INET6" "AF_UNIX" ];
assert service.SystemCallFilter == [ "@system-service" ];
assert service.Restart == "on-failure";
assert service.CPUWeight < 100;
assert service.StandardOutput == "null";

# Gone from media.
assert !(media.systemd.services ? whisper-server);
assert portLines media.networking.firewall.extraCommands == [ ];
assert portLines media.networking.firewall.extraStopCommands == [ ];
assert !(openedAnywhere media.networking.firewall);

run
