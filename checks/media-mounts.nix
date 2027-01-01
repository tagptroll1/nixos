# Every media container that bind-mounts from a /mnt share must require that
# mount, since the shares are `nofail`. Also checked with palworld enabled, so
# its unit is covered while the host has it off. The asserts hold under
# `nix flake check --no-build`.
{
  lib,
  pkgs,
  media,
}:
let
  sharesOf =
    container:
    lib.unique (
      map (path: "/mnt/${lib.elemAt (lib.splitString "/" path) 2}") (
        lib.filter (lib.hasPrefix "/mnt/") (
          map (volume: lib.head (lib.splitString ":" volume)) container.volumes
        )
      )
    );

  # Holds if each of `names` has a /mnt volume and every container's unit
  # requires the shares it mounts from.
  requiresShares =
    config: names:
    let
      shares = lib.mapAttrs (_: sharesOf) config.virtualisation.oci-containers.containers;
      requires =
        name: lib.toList (config.systemd.services."podman-${name}".unitConfig.RequiresMountsFor or [ ]);
    in
    lib.all (
      name: lib.assertMsg (shares.${name} or [ ] != [ ]) "media container ${name} has no /mnt volume"
    ) names
    && lib.all (
      name:
      lib.all (
        share:
        lib.assertMsg (lib.elem share (requires name))
          "media container ${name} mounts from ${share} but podman-${name} does not require it (RequiresMountsFor)"
      ) shares.${name}
    ) (lib.attrNames shares);

  withPalworld =
    (media.extendModules {
      modules = [ { myServices.palworld.enable = lib.mkForce true; } ];
    }).config;

  factorio = media.config.systemd.services.podman-factorio;
in
assert requiresShares media.config [
  "opencloud"
  "opencloud-collaboration"
  "factorio"
];
assert requiresShares withPalworld [ "palworld" ];
assert lib.assertMsg (
  withPalworld.systemd.services.podman-palworld.serviceConfig.Restart == "always"
) "podman-palworld must keep Restart=always";
assert lib.assertMsg (
  factorio.startLimitBurst == 1 && factorio.startLimitIntervalSec == 3600
) "podman-factorio must keep its start limit of 1 per 3600 s";
pkgs.emptyFile
