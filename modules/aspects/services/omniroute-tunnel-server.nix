_: let
  remotePort = 20128;
  tunnelUser = "omniroute-tunnel";
in {
  # Server half of the restricted SSH tunnel to OmniRoute's loopback port. services.omniroute
  # includes it on Palantir; clients (services.omniroute-tunnel) hold the shared private key.
  den.aspects.services.omniroute-tunnel-server.nixos = {
    config,
    lib,
    ...
  }: let
    cfg = config.services.omnirouteTunnelServer;
    target = "127.0.0.1:${toString remotePort}";
  in {
    options.services.omnirouteTunnelServer.authorizedKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "SSH public keys allowed to forward to this host's loopback OmniRoute port.";
    };

    config = {
      users.groups.${tunnelUser} = {};
      # Shell defaults to nologin; ssh -N needs none.
      users.users.${tunnelUser} = {
        isSystemUser = true;
        group = tunnelUser;
        openssh.authorizedKeys.keys =
          map (
            key: ''restrict,port-forwarding,permitopen="${target}" ${key}''
          )
          cfg.authorizedKeys;
      };

      # Keep Match at the end of sshd_config: a Match block runs to the end of the file.
      services.openssh.extraConfig = lib.mkAfter ''
        Match User ${tunnelUser}
          AllowTcpForwarding local
          PermitOpen ${target}
          PermitListen none
          AllowAgentForwarding no
          AllowStreamLocalForwarding no
          X11Forwarding no
          PermitTTY no
          ClientAliveInterval 30
          ClientAliveCountMax 3
      '';
    };
  };
}
