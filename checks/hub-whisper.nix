# The root hub's speech-to-text: ocr's whisper server, with its own CPU as the
# fallback. The asserts hold under `nix flake check --no-build`.
{
  lib,
  pkgs,
  private,
  ocr,
}:
let
  hosts = import ../lib/hosts.nix;
  hub = private.config.services.hubd-hub;
  script = private.config.systemd.services.hubd-hub.script;
  whisper = ocr.config.systemd.services.whisper-server.serviceConfig.ExecStart;
in
assert hosts.ocr.ip == "10.2.10.20";
assert lib.hasInfix " -whisper-url http://${hosts.ocr.ip}:8178 " script;
# The URL is where ocr's server listens.
assert lib.hasInfix " --host ${hosts.ocr.ip} --port 8178 " whisper;
# Unset means the package's own model on the CPU, which is what the hub falls
# back to. "Unset" is no flag at all: nothing overrides the package.
assert hub.whisperModel == null;
assert !(lib.hasInfix " -whisper-model " script);
pkgs.emptyFile
