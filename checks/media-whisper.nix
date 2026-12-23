# What media's whisper server has to keep true. The asserts hold under
# `nix flake check --no-build`; the run of the real binary needs a build.
{ lib, pkgs, media }:
let
  unit = media.systemd.services.whisper-server;
  service = unit.serviceConfig;
  firewall = media.networking.firewall;
  exec = service.ExecStart;
  server = lib.getExe' pkgs.whisper-cpp "whisper-server";
  flags = lib.filter (lib.hasPrefix "--") (lib.splitString " " exec);

  # The lines of a firewall script that mention the port.
  portLines = script: lib.filter (lib.hasInfix "8178") (lib.splitString "\n" script);
  rule = "-s 10.0.20.5 -p tcp --dport 8178 -j nixos-fw-accept";

  opened =
    ports: ranges:
    lib.elem 8178 ports || lib.any (r: r.from <= 8178 && 8178 <= r.to) ranges;

  # Runs the pinned server. Every flag of the unit has to be in its --help, and
  # a real request, on loopback, must leave no transcript on stderr, which is
  # what reaches the journal. `nix flake check --no-build` only evaluates this;
  # build it with `nix build -L .#checks.x86_64-linux.media-whisper`.
  run = pkgs.runCommand "media-whisper-run" { nativeBuildInputs = [ pkgs.curl ]; } ''
    ${server} --help > help.txt 2>&1 || true
    cat help.txt
    for flag in ${lib.escapeShellArgs flags}; do
      if ! grep -qE -- "(^|[[:space:]])$flag([[:space:],]|$)" help.txt; then
        echo "whisper-server does not list $flag"
        exit 1
      fi
    done

    ${lib.replaceStrings [ "--host 10.2.10.10 " ] [ "--host 127.0.0.1 " ] exec} > stdout.log 2> stderr.log &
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
in
# The stock package: an override for CUDA would have another store path.
assert lib.hasPrefix "${server} --model " exec;
assert builtins.match ".*-ggml-small\\.en\\.bin --language en --host 10\\.2\\.10\\.10 --port 8178 --threads [1-9][0-9]*" exec != null;
assert !(lib.hasInfix "0.0.0.0" exec);
assert lib.elem "network-online.target" unit.after;
assert lib.elem "network-online.target" unit.wants;

assert portLines firewall.extraCommands == [ "iptables -A nixos-fw ${rule}" ];
assert portLines firewall.extraStopCommands == [ "iptables -D nixos-fw ${rule} || true" ];
assert !(opened firewall.allowedTCPPorts firewall.allowedTCPPortRanges);
assert lib.all (i: !(opened i.allowedTCPPorts i.allowedTCPPortRanges)) (
  lib.attrValues firewall.interfaces
);

assert service.DynamicUser;
assert service.ProtectSystem == "strict";
assert service.ProtectHome;
assert service.PrivateTmp;
assert service.PrivateDevices;
assert service.CapabilityBoundingSet == [ "" ];
assert service.AmbientCapabilities == [ "" ];
assert service.RestrictAddressFamilies == [ "AF_INET" "AF_INET6" ];
assert service.Restart == "on-failure";
assert service.CPUWeight < 100;

assert service.StandardOutput == "null";
assert !(media.nixpkgs.config.cudaSupport or false);

run
