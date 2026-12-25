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
  whisper = name: ocr.config.systemd.services.${name}.serviceConfig.ExecStart;
in
assert hosts.ocr.ip == "10.2.10.20";
assert lib.hasInfix " -whisper-url http://${hosts.ocr.ip}:8178 " script;
assert lib.hasInfix " -whisper-url-no http://${hosts.ocr.ip}:8179 " script;
# Each URL is where ocr's server for that language listens.
assert lib.hasInfix " --language en --host ${hosts.ocr.ip} --port 8178 " (whisper "whisper-server");
assert lib.hasInfix " --language no --host ${hosts.ocr.ip} --port 8179 " (whisper "whisper-server-no");
# Unset means the package's own model on the CPU, which is what the hub falls
# back to. "Unset" is no flag at all: nothing overrides the package.
assert hub.whisperModel == null;
assert hub.whisperModelNo == null;
assert !(lib.hasInfix " -whisper-model " script);
assert !(lib.hasInfix " -whisper-model-no " script);
pkgs.emptyFile
