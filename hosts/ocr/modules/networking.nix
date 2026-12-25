{ hostConfig, ... }: {
  networking = {
    hostName = hostConfig.hostname;
    networkmanager.enable = false;
    useDHCP = false;
    firewall = {
      enable = true;
      # 22 only. The service ports, 8099 (ocr.nix), 8178 and 8179 (whisper.nix),
      # are each opened for exactly one source address, and nothing else on this
      # host listens beyond loopback.
      allowedTCPPorts = [ 22 ];
    };
    interfaces.${hostConfig.interface}.ipv4.addresses = [{
      address = hostConfig.ip;
      prefixLength = hostConfig.prefixLength;
    }];
    defaultGateway = hostConfig.gateway;
    nameservers = hostConfig.nameservers;
  };
}
