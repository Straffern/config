_: {
  # Server half of the restricted SSH forward to loopback ports. Every service that exposes a loopback
  # port on this host sets services.loopback-tunnel-server.ports; the tunnel user may forward to those
  # ports and nothing else. Clients (services.loopback-tunnel) hold the shared private key.
  den.aspects.services.loopback-tunnel-server.nixos = {
    config,
    lib,
    ...
  }: let
    cfg = config.services.loopback-tunnel-server;
    tunnelUser = "loopback-tunnel";
    targets = map (port: "127.0.0.1:${toString port}") cfg.ports;
  in {
    options.services.loopback-tunnel-server = {
      ports = lib.mkOption {
        type = lib.types.listOf lib.types.port;
        default = [];
        description = "Loopback ports on this host that the tunnel user may forward to. Services merge their ports here.";
      };
      authorizedKeys = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "SSH public keys allowed to forward to this host's declared loopback ports.";
      };
    };

    config = lib.mkIf (cfg.ports != []) {
      users.groups.${tunnelUser} = {};
      # Shell defaults to nologin; ssh -N needs none.
      users.users.${tunnelUser} = {
        isSystemUser = true;
        group = tunnelUser;
        openssh.authorizedKeys.keys =
          map (
            key: "restrict,port-forwarding,${lib.concatMapStringsSep "," (target: ''permitopen="${target}"'') targets} ${key}"
          )
          cfg.authorizedKeys;
      };

      # Keep Match at the end of sshd_config: a Match block runs to the end of the file.
      services.openssh.extraConfig = lib.mkAfter ''
        Match User ${tunnelUser}
          AllowTcpForwarding local
          PermitOpen ${lib.concatStringsSep " " targets}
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
