{
  den,
  inputs,
  ...
}: let
  remotePort = 20128;
  tunnelUser = "omniroute-tunnel";
in {
  # Restricted SSH local-forward tunnel to Palantir's single loopback OmniRoute instance.
  # Palantir includes this aspect for its nixos class (nologin tunnel user + sshd Match block);
  # Sonic (over Tailscale) and standalone server homes (over Palantir's public SSH host from SOPS)
  # include it for its homeManager class, sharing one SOPS-managed tunnel private key.
  den.aspects.services.omniroute-tunnel = {
    nixos = {
      config,
      lib,
      ...
    }: let
      cfg = config.services.omnirouteTunnel;
      target = "127.0.0.1:${toString remotePort}";
    in {
      options.services.omnirouteTunnel.authorizedKeys = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "SSH public keys allowed to forward to Palantir's loopback OmniRoute port.";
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

    homeManager = {
      config,
      lib,
      pkgs,
      ...
    }: let
      cfg = config.services.omnirouteTunnel;
      identityPath = config.sops.secrets.${cfg.identitySecretKey}.path;
      hostPath =
        if cfg.host == null
        then config.sops.secrets.${cfg.hostSecretKey}.path
        else null;
      tunnelCmd = pkgs.writeShellApplication {
        name = "omniroute-tunnel";
        runtimeInputs = [pkgs.coreutils pkgs.openssh];
        text = ''
          identity_file=${lib.escapeShellArg identityPath}

          if [ ! -r "$identity_file" ]; then
            echo "omniroute-tunnel: SOPS identity key not readable at $identity_file" >&2
            exit 78
          fi

          if [ "$(tr -d '[:space:]' < "$identity_file")" = "REPLACE_ME" ]; then
            echo "omniroute-tunnel: set ${cfg.identitySecretKey} in secrets/homes/standalone-server.yaml" >&2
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
                echo "omniroute-tunnel: SOPS host secret not readable at $host_file" >&2
                exit 78
              fi

              host=$(tr -d '[:space:]' < "$host_file")
              if [ -z "$host" ] || [ "$host" = "REPLACE_ME" ]; then
                echo "omniroute-tunnel: set ${cfg.hostSecretKey} in secrets/homes/standalone-server.yaml" >&2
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
            -L "127.0.0.1:${toString cfg.localPort}:127.0.0.1:${toString cfg.remotePort}" \
            "${tunnelUser}@$host"
        '';
      };
    in {
      options.services.omnirouteTunnel = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Run a systemd user SSH local forward to Palantir's OmniRoute.";
        };
        localPort = lib.mkOption {
          type = lib.types.port;
          default = remotePort;
          description = "Loopback port bound on this machine for OmniRoute.";
        };
        remotePort = lib.mkOption {
          type = lib.types.port;
          default = remotePort;
          description = "Loopback port OmniRoute listens on at Palantir.";
        };
        host = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "Direct SSH hostname for Palantir (e.g. \"palantir\" over Tailscale). Null reads hostSecretKey from SOPS.";
        };
        sopsFile = lib.mkOption {
          type = lib.types.path;
          default = inputs.self + "/secrets/homes/standalone-server.yaml";
          description = "SOPS file holding the shared OmniRoute tunnel secrets.";
        };
        hostSecretKey = lib.mkOption {
          type = lib.types.str;
          default = "palantir_omniroute_host";
          description = "Key name in sopsFile holding Palantir's public SSH hostname or IP (used when host is null).";
        };
        identitySecretKey = lib.mkOption {
          type = lib.types.str;
          default = "omniroute_tunnel_key";
          description = "Key name in sopsFile holding the shared SSH private key for omniroute-tunnel on Palantir.";
        };
      };

      config = lib.mkIf cfg.enable {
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

        systemd.user.services.omniroute-tunnel = {
          Unit = {
            Description = "SSH local forward to Palantir OmniRoute";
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
