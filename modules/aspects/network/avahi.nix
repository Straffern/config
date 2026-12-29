{den, ...}: {
  den.aspects.network.avahi.nixos = {
    services.avahi = {
      enable = true;
      nssmdns4 = true;
      nssmdns6 = true; # Apple devices often prefer IPv6 for discovery
      openFirewall = true;
      settings.publish = {
        disable-publishing = false;
        disable-user-service-publishing = false;
        publish-addresses = true;
        publish-domain = true;
        publish-hinfo = true;
        publish-workstation = true;
      };
    };
  };
}
