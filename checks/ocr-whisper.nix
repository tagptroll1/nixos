# What ocr's whisper servers have to keep true. The asserts hold under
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
  firewall = config.networking.firewall;
  cudaPkgs = ocr._module.args.cudaPkgs;
  cudaServer = lib.getExe' cudaPkgs.whisper-cpp "whisper-server";
  llamaCpp = config.services.llama-cpp.package;

  servers = [
    {
      name = "whisper-server";
      language = "en";
      port = 8178;
      model = pkgs.fetchurl {
        url = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.en-q5_1.bin";
        hash = "sha256-v9/0iU3Ldrv2R9ViY+oqlmRUI/FmkXb0hEob+OR4rTA=";
      };
      # The request leaves the language to the server's flag.
      form = "";
      # The sample is English, so only this model's text is known.
      expect = "grep -qi country whisper-server.json";
    }
    {
      name = "whisper-server-no";
      language = "no";
      port = 8179;
      model = pkgs.fetchurl {
        url = "https://huggingface.co/NbAiLab/nb-whisper-small/resolve/main/ggml-model-q5_0.bin";
        name = "ggml-nb-whisper-small-q5_0.bin";
        hash = "sha256-KpAlr7boJfxK5qRmceDLL0PmLx3shycN7qb+YbUoWiA=";
      };
      form = "-F language=no";
      expect = "";
    }
  ];
  serviceOf = server: config.systemd.services.${server.name}.serviceConfig;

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
  portLines =
    port: script: lib.filter (lib.hasInfix (toString port)) (lib.splitString "\n" script);

  opened =
    port: ports: ranges:
    lib.elem port ports || lib.any (r: r.from <= port && port <= r.to) ranges;
  openedAnywhere =
    port: fw:
    opened port fw.allowedTCPPorts fw.allowedTCPPortRanges
    || lib.any (i: opened port i.allowedTCPPorts i.allowedTCPPortRanges) (
      lib.attrValues fw.interfaces
    );

  # What holds for each server's unit.
  holds =
    server:
    let
      unit = config.systemd.services.${server.name};
      service = serviceOf server;
      exec = service.ExecStart;
      rule = "-s 10.0.20.5 -p tcp --dport ${toString server.port} -j nixos-fw-accept";
    in
    assert lib.hasPrefix "${cudaServer} --model ${server.model} --language ${server.language} --host 10.2.10.20 --port ${toString server.port} --threads " exec;
    assert builtins.match ".* --threads [1-9][0-9]* --no-flash-attn" exec != null;
    assert lib.elem "network-online.target" unit.after;
    assert lib.elem "network-online.target" unit.wants;
    assert lib.elem "multi-user.target" unit.wantedBy;

    assert portLines server.port firewall.extraCommands == [ "iptables -A nixos-fw ${rule}" ];
    assert
      portLines server.port firewall.extraStopCommands == [ "iptables -D nixos-fw ${rule} || true" ];
    assert !(openedAnywhere server.port firewall);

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
    assert !(media.systemd.services ? ${server.name});
    assert portLines server.port media.networking.firewall.extraCommands == [ ];
    assert portLines server.port media.networking.firewall.extraStopCommands == [ ];
    assert !(openedAnywhere server.port media.networking.firewall);
    true;

  # A build cannot reach a GPU, so this runs the stock package on the CPU. The
  # CUDA build must not become a dependency of it: its store path is replaced,
  # and dropped from the string's context.
  stockServer = lib.getExe' pkgs.whisper-cpp "whisper-server";

  # Every flag of the unit has to be in the server's --help, and a real request,
  # on loopback, must leave no transcript on stderr, which is what reaches the
  # journal.
  runServer =
    server:
    let
      exec = (serviceOf server).ExecStart;
      # splitString hands the source string's context to every piece, so it has
      # to go first: the flags would otherwise carry the CUDA build into the run.
      flags = lib.filter (lib.hasPrefix "--") (
        lib.splitString " " (builtins.unsafeDiscardStringContext exec)
      );
      context = removeAttrs (builtins.getContext exec) [
        (builtins.unsafeDiscardStringContext cudaPkgs.whisper-cpp.drvPath)
      ];
      args = builtins.appendContext (builtins.unsafeDiscardStringContext (
        lib.replaceStrings [ cudaServer "--host 10.2.10.20 " ] [ "" "--host 127.0.0.1 " ] exec
      )) context;
      url = "http://127.0.0.1:${toString server.port}";
    in
    ''
      for flag in ${lib.escapeShellArgs flags}; do
        if ! grep -qE -- "(^|[[:space:]])$flag([[:space:],]|$)" help.txt; then
          echo "whisper-server does not list $flag"
          exit 1
        fi
      done

      ${stockServer} ${args} --no-gpu > ${server.name}.stdout 2> ${server.name}.stderr &
      pid=$!
      curl -sS -o /dev/null --retry 120 --retry-delay 1 --retry-connrefused ${url}/ \
        || { cat ${server.name}.stderr; exit 1; }
      before=$(wc -l < ${server.name}.stderr)
      status=$(curl -sS -o ${server.name}.json -w '%{http_code}' \
        -F file=@${pkgs.whisper-cpp.src}/samples/jfk.wav -F response_format=json ${server.form} \
        ${url}/inference) || { cat ${server.name}.stderr; exit 1; }
      kill $pid
      wait $pid || true

      echo "--- ${server.name}: status $status, response"
      cat ${server.name}.json
      echo "--- stderr written for the request"
      tail -n +$((before + 1)) ${server.name}.stderr
      echo "--- end of stderr"
      test "$status" = 200
      jq -e 'has("text")' ${server.name}.json
      ${server.expect}
      # One line of the text per segment; none of them may be in the log.
      jq -r .text ${server.name}.json | sed 's/^ *//; /^$/d' > transcript.txt
      if grep -qiF -f transcript.txt ${server.name}.stderr; then
        echo "transcript text on stderr"
        exit 1
      fi
      cat ${server.name}.stderr >> $out
    '';

  # `nix flake check --no-build` only evaluates this; build it with
  # `nix build -L .#checks.x86_64-linux.ocr-whisper`.
  script = ''
    ${stockServer} --help > help.txt 2>&1 || true
    cat help.txt
  ''
  + lib.concatMapStrings runServer servers;
  run = pkgs.runCommand "ocr-whisper-run" {
    nativeBuildInputs = [
      pkgs.curl
      pkgs.jq
    ];
  } script;
  scriptInputs = builtins.getContext script;
  isScriptInput =
    package: scriptInputs ? ${builtins.unsafeDiscardStringContext package.drvPath};
in
# The run must not build anything with CUDA.
assert !(isScriptInput cudaPkgs.whisper-cpp);
assert !(isScriptInput llamaCpp);
# whisper-cpp from the CUDA instance, built for this card on CUDA 12, with its
# ggml coming from the same llama.cpp the receipt reader runs.
assert cudaPkgs.config.cudaSupport;
assert cudaPkgs.config.cudaCapabilities == [ "6.1" ];
assert lib.versions.major cudaPkgs.cudaPackages.cudaMajorMinorVersion == "12";
assert cudaPkgs.whisper-cpp.drvPath != pkgs.whisper-cpp.drvPath;
assert lib.any (p: p.drvPath == llamaCpp.drvPath) cudaPkgs.whisper-cpp.propagatedBuildInputs;
assert llamaCpp.drvPath == readerLlamaCpp.drvPath;
# The driver's libcuda, in /run/opengl-driver/lib.
assert config.hardware.graphics.enable;

assert lib.all holds servers;
# Identical apart from the command line.
assert
  lib.length (lib.unique (map (server: removeAttrs (serviceOf server) [ "ExecStart" ]) servers)) == 1;

run
