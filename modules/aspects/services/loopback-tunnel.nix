{inputs, ...}: {
  # Client side of the restricted SSH local forward to loopback ports on a server host. Services that
  # need a remote loopback port set services.loopback-tunnel.ports; one SSH session forwards them all.
  # The server half is services.loopback-tunnel-server. Sonic (over Tailscale) and standalone server
  # homes (over the public SSH host from SOPS) include this homeManager class and share one tunnel key.
  den.aspects.services.loopback-tunnel = {
    homeManager = {
      config,
      lib,
      pkgs,
      ...
    }: let
      cfg = config.services.loopback-tunnel;
      identityPath = config.sops.secrets.${cfg.identitySecretKey}.path;
      hostPath =
        if cfg.host == null
        then config.sops.secrets.${cfg.hostSecretKey}.path
        else null;
      forwardArgs = lib.concatMap (port: ["-L" "127.0.0.1:${toString port}:127.0.0.1:${toString port}"]) cfg.ports;
      tunnelCmd = pkgs.writeShellApplication {
        name = "loopback-tunnel";
        runtimeInputs = [pkgs.coreutils pkgs.openssh];
        text = ''
          identity_file=${lib.escapeShellArg identityPath}

          if [ ! -r "$identity_file" ]; then
            echo "loopback-tunnel: SOPS identity key not readable at $identity_file" >&2
            exit 78
          fi

          if [ "$(tr -d '[:space:]' < "$identity_file")" = "REPLACE_ME" ]; then
              echo "loopback-tunnel: set ${cfg.identitySecretKey} in secrets/shared/tunnel.yaml" >&2
            exit 78
          fi

          ${
            if cfg.host != null
            then ''
              host=${lib.escapeShellArg cfg.host}
            ''
            else ''
              host_file=${lib.escapeShellArg hostPath}
              if [ ! -r "$host_file" ]; then
                echo "loopback-tunnel: SOPS host secret not readable at $host_file" >&2
                exit 78
              fi

              host=$(tr -d '[:space:]' < "$host_file")
              if [ -z "$host" ] || [ "$host" = "REPLACE_ME" ]; then
                  echo "loopback-tunnel: set ${cfg.hostSecretKey} in secrets/shared/tunnel.yaml" >&2
                exit 78
              fi
            ''
          }

          exec ssh -F /dev/null -N \
            -o BatchMode=yes \
            -o ExitOnForwardFailure=yes \
            -o ServerAliveInterval=15 \
            -o ServerAliveCountMax=3 \
            -o IdentitiesOnly=yes \
            -o StrictHostKeyChecking=accept-new \
            -i "$identity_file" \
            ${lib.escapeShellArgs forwardArgs} \
            "loopback-tunnel@$host"
        '';
      };
    in {
      options.services.loopback-tunnel = {
        enable = lib.mkEnableOption "a systemd user SSH local forward to loopback ports on a server host";
        ports = lib.mkOption {
          type = lib.types.listOf lib.types.port;
          default = [];
          description = "Loopback ports on the server host to forward to the same port on this machine. Services merge their ports here.";
        };
        host = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Direct SSH hostname of the server host (e.g. \"palantir\" over Tailscale). Null reads hostSecretKey from SOPS.";
        };
        sopsFile = lib.mkOption {
          type = lib.types.path;
          default = inputs.self + "/secrets/shared/tunnel.yaml";
          description = "SOPS file holding the shared tunnel secrets.";
        };
        hostSecretKey = lib.mkOption {
          type = lib.types.str;
          default = "tunnel_host";
          description = "Key name in sopsFile holding the server host's public SSH hostname or IP (used when host is null).";
        };
        identitySecretKey = lib.mkOption {
          type = lib.types.str;
          default = "tunnel_key";
          description = "Key name in sopsFile holding the shared SSH private key for the tunnel user on the server host.";
        };
      };

      config = lib.mkIf cfg.enable {
        assertions = [
          {
            assertion = cfg.ports != [];
            message = "services.loopback-tunnel.enable needs at least one port in services.loopback-tunnel.ports";
          }
        ];

        sops.secrets =
          {
            ${cfg.identitySecretKey} = {
              inherit (cfg) sopsFile;
              mode = "0600";
            };
          }
          // lib.optionalAttrs (cfg.host == null) {
            ${cfg.hostSecretKey}.sopsFile = cfg.sopsFile;
          };

        systemd.user.services.loopback-tunnel = {
          Unit = {
            Description = "SSH local forward to loopback ports on the tunnel server host";
            After = ["network-online.target" "sops-nix.service"];
            Wants = ["sops-nix.service"];
            ConditionPathExists =
              [identityPath]
              ++ lib.optional (hostPath != null) hostPath;
          };
          Service = {
            ExecStart = lib.getExe tunnelCmd;
            Restart = "always";
            RestartSec = 5;
            # Exit 78 (EX_CONFIG) means the placeholder secret has not been filled in yet.
            RestartPreventExitStatus = [78];
          };
          Install.WantedBy = ["default.target"];
        };
      };
    };
  };
}
