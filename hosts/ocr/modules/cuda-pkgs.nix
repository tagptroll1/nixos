# The nixpkgs instance that builds CUDA programs for this card, handed to the
# modules that import this file as the `cudaPkgs` argument.
#
# The capability list has to be set through a nixpkgs instance, because
# llama-cpp takes its architectures from cudaPackages rather than from a package
# argument: nixpkgs' default list for CUDA 12.9 starts at 7.5 and this GTX 1070
# (GP104) is 6.1, so the stock package finds the card and cannot use it.
# Building the one architecture also keeps the compile small, which matters
# because anything CUDA is unfree and therefore never in the binary cache - this
# host compiles it.
#
# CUDA itself is pinned to the 12.x line. CUDA 13 dropped Pascal, so its
# backendStdenv rejects capability 6.1 outright; 12.9 is the last release that
# still builds for this card. The overlay swaps the default cudaPackages for the
# whole instance, so nothing built from it can bring CUDA 13 back.
{ pkgs, inputs, ... }:
{
  _module.args.cudaPkgs = import inputs.nixpkgs {
    inherit (pkgs.stdenv.hostPlatform) system;
    config = {
      allowUnfree = true;
      cudaSupport = true;
      cudaCapabilities = [ "6.1" ];
    };
    overlays = [ (final: prev: { cudaPackages = final.cudaPackages_12; }) ];
  };
}
