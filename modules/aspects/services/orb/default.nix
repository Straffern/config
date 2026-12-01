# Optional Orb (`github:Th0rgal/orb`) control-plane, worker-node, privilege-broker,
# and Linux desktop aspect layered on top of `den.aspects.services.agent-host`.
#
# Keeping `orb-core` / `sandboxed-node` / `orb-desktop` behind explicit `enable`
# flags keeps Lean 4 builds completely lazy on hosts that do not opt in.
{
  den,
  inputs,
  lib,
  ...
}: {
  flake-file.inputs.orb = {
    url = "github:Th0rgal/orb";
    inputs.nixpkgs.follows = "unstable";
  };

  den.aspects.services.orb = {
    includes = [
      den.aspects.services.agent-host
      den.aspects.services.tailscale
    ];

    vmSmoke = [
      {
        name = "orb-tailscale-serve-skipped";
        description = "Orb Tailscale Serve stays off without Tailscale identity";
        phase = "boot";
        module = {lib, ...}: {
          systemd.services.orb-core-tailscale-serve.wantedBy = lib.mkForce [];
        };
      }
    ];

    nixos = {
      config,
      host,
      pkgs,
      ...
    }: let
      cfg = config.services.orb;
      hostCfg = config.services.agentHost;
      system = pkgs.stdenv.hostPlatform.system;
      orbPkgs = inputs.orb.packages.${system};

      scalarType = lib.types.oneOf [
        lib.types.str
        lib.types.int
        lib.types.bool
      ];

      renderValue = value:
        if builtins.isBool value
        then lib.boolToString value
        else toString value;

      renderEnv = attrs:
        lib.concatStringsSep "\n" (
          lib.mapAttrsToList (k: v: "${k}=${lib.escapeShellArg (renderValue v)}") attrs
        )
        + "\n";

      coreUser = "orb-core";
      coreGroup = "orb-core";
      nodeUser = "orb-node";
      nodeGroup = "orb-node";
      privdSocket = "/run/orb-privd.sock";

      remoteNodesList = lib.concatStringsSep "," (
        lib.mapAttrsToList (id: node: "${id}=${node.url}") cfg.core.remoteNodes
      );

      remoteNodeTokenEnv =
        lib.mapAttrs' (
          id: node:
            lib.nameValuePair
            "SANDBOXED_REMOTE_NODE_${lib.toUpper (lib.replaceStrings ["-"] ["_"] id)}_TOKEN"
            config.sops.placeholder.${node.tokenSecretKey}
        )
        cfg.core.remoteNodes;

      coreBaseEnv =
        {
          HOST = cfg.core.listen.address;
          PORT = cfg.core.listen.port;
          DEV_MODE = cfg.core.devMode;
          WORKING_DIR = cfg.core.stateDir;
          LIBRARY_PATH = "${cfg.core.stateDir}/library";
          MISSION_WORKSPACE_ROOT = cfg.core.workspaceRoot;
          SANDBOXED_SH_CONTAINER_TMP_ROOT = cfg.core.containerTmpRoot;
          MAX_PARALLEL_MISSIONS = cfg.core.maxParallelMissions;
          MISSION_MEMORY_HIGH = cfg.core.missionLimits.memoryHigh;
          MISSION_MEMORY_MAX = cfg.core.missionLimits.memoryMax;
          MISSION_MEMORY_SWAP_MAX = cfg.core.missionLimits.memorySwapMax;
          MISSION_CPU_WEIGHT = cfg.core.missionLimits.cpuWeight;
          JWT_TTL_DAYS = cfg.core.jwtTtlDays;
        }
        // lib.optionalAttrs (cfg.core.missionLimits.cpuQuota != null) {
          MISSION_CPU_QUOTA = cfg.core.missionLimits.cpuQuota;
        }
        // lib.optionalAttrs (cfg.core.libraryRemote != null) {
          LIBRARY_REMOTE = cfg.core.libraryRemote;
        }
        // lib.optionalAttrs (!cfg.core.devMode) {
          DASHBOARD_PASSWORD = config.sops.placeholder.${cfg.core.secrets.dashboardPasswordKey};
          JWT_SECRET = config.sops.placeholder.${cfg.core.secrets.jwtSecretKey};
        }
        // lib.optionalAttrs (cfg.core.remoteNodes != {}) (
          {
            SANDBOXED_REMOTE_NODES_ENABLED = true;
            SANDBOXED_REMOTE_NODES = remoteNodesList;
          }
          // remoteNodeTokenEnv
        )
        // cfg.core.extraEnv;

      nodeBaseEnv =
        {
          SANDBOXED_NODE_ID = cfg.node.nodeId;
          SANDBOXED_NODE_BIND = "${cfg.node.listen.address}:${toString cfg.node.listen.port}";
          SANDBOXED_NODE_WORK_DIR = cfg.node.workDir;
          SANDBOXED_NODE_CAPACITY = cfg.node.capacity;
          SANDBOXED_NODE_MAX_JOB_SECS = cfg.node.maxJobSecs;
          SANDBOXED_NODE_TOKEN = config.sops.placeholder.${cfg.node.secrets.tokenKey};
          AGENT_SOFTWARE_STATE_DIR = "${cfg.node.stateDir}/software";
        }
        // lib.optionalAttrs (cfg.node.secrets.previousTokenKey != null) {
          SANDBOXED_NODE_TOKEN_PREVIOUS = config.sops.placeholder.${cfg.node.secrets.previousTokenKey};
        }
        // lib.optionalAttrs cfg.node.adminOnly {
          ORB_NODE_ADMIN_ONLY = 1;
        }
        // lib.optionalAttrs cfg.privd.enable {
          ORB_PRIVD_SOCKET = privdSocket;
        }
        // cfg.node.extraEnv;

      remoteNodeSubmodule = lib.types.submodule {
        options = {
          url = lib.mkOption {
            type = lib.types.str;
            example = "http://100.64.0.11:3088";
            description = "Reachable HTTP URL of the remote sandboxed-node instance (typically over Tailscale).";
          };
          tokenSecretKey = lib.mkOption {
            type = lib.types.str;
            description = "SOPS key in services.orb.core.secrets.sopsFile holding this node's bearer token.";
          };
        };
      };

      tailscaleBin = "${config.services.tailscale.package}/bin/tailscale";
    in {
      options.services.orb = {
        core = {
          enable = lib.mkEnableOption "the Orb Core control plane (orb-core)";

          package = lib.mkOption {
            type = lib.types.package;
            default = orbPkgs.orb-core;
            defaultText = lib.literalExpression "inputs.orb.packages.\${system}.orb-core";
            description = "Orb Core package providing orb-core and companion MCP/node binaries.";
          };

          devMode = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "Allow unauthenticated local dev mode (loopback only; disables SOPS DASHBOARD_PASSWORD/JWT_SECRET requirements).";
          };

          listen = {
            address = lib.mkOption {
              type = lib.types.str;
              default = "127.0.0.1";
              description = "Bind address for orb-core. Keep loopback when exposing via tailscaleServe or a reverse proxy.";
            };
            port = lib.mkOption {
              type = lib.types.port;
              default = 3000;
            };
          };

          tailscaleServe = {
            enable = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Publish orb-core privately on the tailnet via `tailscale serve`.";
            };
            httpsPort = lib.mkOption {
              type = lib.types.port;
              default = 8443;
              description = "Tailnet HTTPS port for `tailscale serve` (avoids colliding with Rex on 443 and Robomp on 10000).";
            };
          };

          stateDir = lib.mkOption {
            type = lib.types.str;
            default = "/var/lib/orb-core";
          };

          workspaceRoot = lib.mkOption {
            type = lib.types.str;
            default = "/var/lib/orb-core/workspaces";
          };

          containerTmpRoot = lib.mkOption {
            type = lib.types.str;
            default = "/var/tmp/agent-scratch/orb-containers-tmp";
            description = "Disk-backed /tmp root for Orb containers so scratch files do not consume RAM tmpfs.";
          };

          libraryRemote = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "Optional Git remote URL for Orb's shared Library (skills/tools/rules).";
          };

          maxParallelMissions = lib.mkOption {
            type = lib.types.ints.positive;
            default =
              if hostCfg.profile == "compact-server"
              then 1
              else if hostCfg.profile == "workstation"
              then 2
              else 4;
          };

          jwtTtlDays = lib.mkOption {
            type = lib.types.ints.positive;
            default = 30;
          };

          missionLimits = {
            memoryHigh = lib.mkOption {
              type = lib.types.str;
              default = hostCfg.jobDefaults.memoryHigh;
            };
            memoryMax = lib.mkOption {
              type = lib.types.str;
              default = hostCfg.jobDefaults.memoryMax;
            };
            memorySwapMax = lib.mkOption {
              type = lib.types.str;
              default = hostCfg.jobDefaults.memorySwapMax;
            };
            cpuWeight = lib.mkOption {
              type = lib.types.ints.between 1 10000;
              default = 40;
            };
            cpuQuota = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
            };
          };

          remoteNodes = lib.mkOption {
            type = lib.types.attrsOf remoteNodeSubmodule;
            default = {};
            description = "Static fleet worker nodes registered with orb-core.";
          };

          secrets = {
            sopsFile = lib.mkOption {
              type = lib.types.path;
              default = inputs.self + "/secrets/hosts/${host.name}-orb.yaml";
              description = "SOPS file holding orb_dashboard_password, orb_jwt_secret, and any remote node tokens.";
            };
            dashboardPasswordKey = lib.mkOption {
              type = lib.types.str;
              default = "orb_dashboard_password";
            };
            jwtSecretKey = lib.mkOption {
              type = lib.types.str;
              default = "orb_jwt_secret";
            };
          };

          extraPackages = lib.mkOption {
            type = lib.types.listOf lib.types.package;
            default = [];
            description = "Additional CLI tools/harnesses added to orb-core's runtime PATH.";
          };

          extraEnv = lib.mkOption {
            type = lib.types.attrsOf scalarType;
            default = {};
            description = "Additional non-secret environment variables for orb-core.";
          };
        };

        node = {
          enable = lib.mkEnableOption "the Orb remote execution worker node (sandboxed-node)";

          package = lib.mkOption {
            type = lib.types.package;
            default = orbPkgs.orb-core;
            defaultText = lib.literalExpression "inputs.orb.packages.\${system}.orb-core";
            description = "Orb package providing the sandboxed-node binary.";
          };

          nodeId = lib.mkOption {
            type = lib.types.str;
            default = host.name;
            description = "Unique node identifier advertised to orb-core.";
          };

          listen = {
            address = lib.mkOption {
              type = lib.types.str;
              default = "0.0.0.0";
              description = "Bind address for sandboxed-node (port is opened only on tailscale0 by default).";
            };
            port = lib.mkOption {
              type = lib.types.port;
              default = 3088;
            };
            openTailscaleFirewall = lib.mkOption {
              type = lib.types.bool;
              default = true;
              description = "Allow TCP access to listen.port on the tailscale0 interface.";
            };
          };

          stateDir = lib.mkOption {
            type = lib.types.str;
            default = "/var/lib/orb-node";
          };

          workDir = lib.mkOption {
            type = lib.types.str;
            default = "/var/lib/orb-node/work";
          };

          capacity = lib.mkOption {
            type = lib.types.ints.positive;
            default =
              if hostCfg.profile == "compact-server"
              then 1
              else if hostCfg.profile == "workstation"
              then 2
              else 4;
          };

          maxJobSecs = lib.mkOption {
            type = lib.types.ints.positive;
            default = 14400;
          };

          adminOnly = lib.mkOption {
            type = lib.types.bool;
            default = cfg.core.enable;
            description = "Set ORB_NODE_ADMIN_ONLY=1 (recommended whenever orb-node is colocated with orb-core).";
          };

          secrets = {
            sopsFile = lib.mkOption {
              type = lib.types.path;
              default = inputs.self + "/secrets/hosts/${host.name}-orb.yaml";
              description = "SOPS file holding the sandboxed-node bearer token.";
            };
            tokenKey = lib.mkOption {
              type = lib.types.str;
              default = "orb_node_token";
            };
            previousTokenKey = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Optional previous token key during zero-downtime bearer-token rotation.";
            };
          };

          extraPackages = lib.mkOption {
            type = lib.types.listOf lib.types.package;
            default = [];
            description = "Additional tools/harnesses added to sandboxed-node's runtime PATH.";
          };

          extraEnv = lib.mkOption {
            type = lib.types.attrsOf scalarType;
            default = {};
          };
        };

        privd = {
          enable = lib.mkEnableOption "the Orb local privileged execution broker (orb-privd; required for multi-user orb-node isolation, and optionally biometric orb-sudo)";

          package = lib.mkOption {
            type = lib.types.package;
            default = orbPkgs.orb-core;
            defaultText = lib.literalExpression "inputs.orb.packages.\${system}.orb-core";
          };

          operatorP256PubkeyHex = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "Optional pinned operator Secure Enclave P-256 public key (hex) for biometric orb-sudo approvals; leave null when using orb-privd solely for multi-user orb-node job isolation.";
          };

          extraEnv = lib.mkOption {
            type = lib.types.attrsOf scalarType;
            default = {};
          };
        };

        desktop = {
          enable = lib.mkEnableOption "the Orb Linux desktop client (orb-desktop)";

          package = lib.mkOption {
            type = lib.types.package;
            default = orbPkgs.orb-desktop;
            defaultText = lib.literalExpression "inputs.orb.packages.\${system}.orb-desktop";
            description = "Orb Linux desktop client package (GTK/WebKit + optional LeanUI).";
          };
        };
      };

      config = lib.mkMerge [
        {
          assertions = [
            {
              assertion = !cfg.core.enable || !cfg.core.devMode || lib.elem cfg.core.listen.address ["127.0.0.1" "::1" "localhost"];
              message = "services.orb.core.devMode may only be enabled when listening on loopback.";
            }
            {
              assertion = !cfg.privd.enable || cfg.node.enable;
              message = "services.orb.privd requires services.orb.node.enable = true.";
            }
          ];
        }

        # Wire enabled Orb daemons cleanly into the agent-host foundation layer.
        (lib.mkIf (cfg.core.enable || cfg.node.enable) {
          # Mirror agent-host's slice caps onto `missions.slice` (targeted by both orb-core and orb-privd worker jobs).
          systemd.slices.missions = {
            description = "Aggregate cgroup budget for Orb missions";
            sliceConfig = {
              MemoryAccounting = true;
              IOAccounting = true;
              TasksAccounting = true;
              MemoryHigh = hostCfg.slice.memoryHigh;
              MemoryMax = hostCfg.slice.memoryMax;
              MemorySwapMax = hostCfg.slice.memorySwapMax;
              CPUWeight = hostCfg.slice.cpuWeight;
              IOWeight = hostCfg.slice.ioWeight;
            };
          };

          services.agentHost = {
            enable = lib.mkDefault true;
            resilientUnits =
              lib.optional cfg.core.enable "orb-core"
              ++ lib.optional cfg.node.enable "orb-node";
            notifyWatchdogUnits = lib.optional cfg.core.enable "orb-core";
            cacheReclaim.roots =
              lib.optional cfg.core.enable cfg.core.workspaceRoot
              ++ lib.optional cfg.node.enable cfg.node.workDir;
            monitor.watchedUnits =
              lib.optional cfg.core.enable "orb-core.service"
              ++ lib.optional cfg.node.enable "orb-node.service";
          };
        })

        # Orb Core control plane
        (lib.mkIf cfg.core.enable {
          users.groups.${coreGroup} = {};
          users.users.${coreUser} = {
            isSystemUser = true;
            group = coreGroup;
            extraGroups = ["agent-host"];
            home = cfg.core.stateDir;
            createHome = false;
          };

          sops.secrets = lib.mkMerge [
            (lib.mkIf (!cfg.core.devMode) {
              "${cfg.core.secrets.dashboardPasswordKey}".sopsFile = cfg.core.secrets.sopsFile;
              "${cfg.core.secrets.jwtSecretKey}".sopsFile = cfg.core.secrets.sopsFile;
            })
            (lib.mapAttrs' (
                _: node:
                  lib.nameValuePair node.tokenSecretKey {
                    sopsFile = cfg.core.secrets.sopsFile;
                  }
              )
              cfg.core.remoteNodes)
          ];

          sops.templates."orb-core-env" = {
            content = renderEnv coreBaseEnv;
            owner = "root";
            group = "root";
            mode = "0400";
            restartUnits = ["orb-core.service"];
          };

          systemd.tmpfiles.rules = [
            "d ${cfg.core.stateDir} 0750 ${coreUser} ${coreGroup} -"
            "d ${cfg.core.stateDir}/library 0750 ${coreUser} ${coreGroup} -"
            "d ${cfg.core.workspaceRoot} 0750 ${coreUser} ${coreGroup} -"
            "d ${cfg.core.containerTmpRoot} 0750 ${coreUser} ${coreGroup} 72h"
          ];

          systemd.services.orb-core = {
            description = "Orb Core Control Plane";
            wantedBy = ["multi-user.target"];
            after = ["network-online.target"];
            wants = ["network-online.target"];
            restartTriggers = [config.sops.templates."orb-core-env".content];
            path =
              [
                cfg.core.package
                pkgs.bash
                pkgs.coreutils
                pkgs.curl
                pkgs.findutils
                pkgs.git
                pkgs.gnugrep
                pkgs.gnused
                pkgs.gnutar
                pkgs.gzip
                pkgs.jq
                pkgs.openssh
                pkgs.python3
                pkgs.ripgrep
                pkgs.systemd
              ]
              ++ cfg.core.extraPackages;
            environment.HOME = cfg.core.stateDir;
            serviceConfig = {
              # Type=notify, NotifyAccess=all, WatchdogSec=90, KillMode=process
              # are applied via agent-host's drop-ins (notifyWatchdogUnits + resilientUnits).
              User = coreUser;
              Group = coreGroup;
              SupplementaryGroups = ["agent-host"];
              WorkingDirectory = cfg.core.stateDir;
              EnvironmentFile = config.sops.templates."orb-core-env".path;
              ExecStart = "${cfg.core.package}/bin/orb-core";
              Restart = "always";
              RestartSec = 3;
              NoNewPrivileges = true;
              ProtectHome = true;
              ProtectSystem = "strict";
              ReadWritePaths = [
                cfg.core.stateDir
                cfg.core.workspaceRoot
                cfg.core.containerTmpRoot
                "/tmp"
                "/var/tmp/agent-scratch"
              ];
            };
          };

          systemd.services.orb-core-tailscale-serve = lib.mkIf cfg.core.tailscaleServe.enable {
            description = "Publish Orb Core privately via Tailscale Serve";
            wantedBy = ["multi-user.target"];
            after = [
              "tailscaled.service"
              "network-online.target"
              "orb-core.service"
            ];
            wants = [
              "tailscaled.service"
              "network-online.target"
            ];
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              ExecStart = "${tailscaleBin} serve --bg --https=${toString cfg.core.tailscaleServe.httpsPort} http://127.0.0.1:${toString cfg.core.listen.port}";
              ExecStop = "${tailscaleBin} serve --https=${toString cfg.core.tailscaleServe.httpsPort} off";
              Restart = "on-failure";
              RestartSec = "15s";
            };
          };
        })

        # Orb Remote Execution Node (sandboxed-node)
        (lib.mkIf cfg.node.enable {
          users.groups.${nodeGroup} = {};
          users.users.${nodeUser} = {
            isSystemUser = true;
            group = nodeGroup;
            extraGroups = ["agent-host"];
            home = cfg.node.stateDir;
            createHome = false;
          };

          sops.secrets =
            {
              "${cfg.node.secrets.tokenKey}".sopsFile = cfg.node.secrets.sopsFile;
            }
            // lib.optionalAttrs (cfg.node.secrets.previousTokenKey != null) {
              "${cfg.node.secrets.previousTokenKey}".sopsFile = cfg.node.secrets.sopsFile;
            };

          sops.templates."orb-node-env" = {
            content = renderEnv nodeBaseEnv;
            owner = "root";
            group = "root";
            mode = "0400";
            restartUnits = ["orb-node.service"];
          };

          systemd.tmpfiles.rules = [
            "d ${cfg.node.stateDir} 0750 ${nodeUser} ${nodeGroup} -"
            "d ${cfg.node.stateDir}/software 0750 ${nodeUser} ${nodeGroup} -"
            "d ${cfg.node.workDir} 0750 ${nodeUser} ${nodeGroup} -"
          ];

          networking.firewall.interfaces.tailscale0.allowedTCPPorts = lib.mkIf cfg.node.listen.openTailscaleFirewall [
            cfg.node.listen.port
          ];

          systemd.services.orb-node = {
            description = "Orb Remote Execution Node (sandboxed-node)";
            wantedBy = ["multi-user.target"];
            after =
              ["network-online.target"]
              ++ lib.optional cfg.privd.enable "orb-privd.service";
            wants =
              ["network-online.target"]
              ++ lib.optional cfg.privd.enable "orb-privd.service";
            restartTriggers = [config.sops.templates."orb-node-env".content];
            path =
              [
                cfg.node.package
                pkgs.bash
                pkgs.coreutils
                pkgs.curl
                pkgs.findutils
                pkgs.git
                pkgs.gnugrep
                pkgs.gnused
                pkgs.gnutar
                pkgs.gzip
                pkgs.jq
                pkgs.openssh
                pkgs.python3
                pkgs.ripgrep
              ]
              ++ cfg.node.extraPackages;
            environment.HOME = cfg.node.stateDir;
            serviceConfig = {
              Type = "simple";
              User = nodeUser;
              Group = nodeGroup;
              SupplementaryGroups = ["agent-host"];
              WorkingDirectory = cfg.node.stateDir;
              EnvironmentFile = config.sops.templates."orb-node-env".path;
              ExecStart = "${cfg.node.package}/bin/sandboxed-node";
              Restart = "always";
              RestartSec = 3;
              NoNewPrivileges = true;
              ProtectHome = true;
              ProtectSystem = "strict";
              ReadWritePaths = [
                cfg.node.stateDir
                cfg.node.workDir
                "/tmp"
                "/var/tmp/agent-scratch"
              ];
            };
          };
        })

        # Optional Orb privileged execution broker (orb-privd)
        (lib.mkIf cfg.privd.enable {
          systemd.services.orb-privd = {
            description = "Orb Local Privileged Execution Broker (orb-privd)";
            wantedBy = ["multi-user.target"];
            after = ["network.target"];
            environment =
              {
                ORB_PRIVD_SOCKET_GROUP = nodeGroup;
                ORB_PRIVD_HOME_ROOT = "/home";
                ORB_PRIVD_STATE_DIR = "/run/orb-privd-jobs";
              }
              // lib.optionalAttrs (cfg.privd.operatorP256PubkeyHex != null && cfg.privd.operatorP256PubkeyHex != "") {
                ORB_OPERATOR_P256_PUBKEY_HEX = cfg.privd.operatorP256PubkeyHex;
              }
              // lib.mapAttrs (_: renderValue) cfg.privd.extraEnv;
            serviceConfig = {
              Type = "simple";
              User = "root";
              Group = "root";
              UMask = "0007";
              NoNewPrivileges = false;
              RuntimeDirectory = "orb-privd-jobs";
              ExecStart = "${cfg.privd.package}/bin/orb-privd";
              Restart = "always";
              RestartSec = 2;
            };
          };
        })

        # Optional Orb Linux Desktop client
        (lib.mkIf cfg.desktop.enable {
          environment.systemPackages = [cfg.desktop.package];
        })

        # Impermanence persistence
        (lib.optionalAttrs (host.hasAspect den.aspects.platform.impermanence) {
          environment.persistence."/persist".directories =
            lib.optional cfg.core.enable cfg.core.stateDir
            ++ lib.optional cfg.node.enable cfg.node.stateDir;
        })
      ];
    };
  };
}
