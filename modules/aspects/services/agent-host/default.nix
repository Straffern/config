# Harness-agnostic AI agent host runtime (Option C foundation):
# - Hierarchical cgroup slices (`agent-jobs.slice`) + `agent-run` transient scopes (`OOMPolicy=continue`)
# - Deploy-resilient daemon drop-ins (`KillMode=process`, opt-in `Type=notify` watchdog)
# - Host-wide `build-slot` / `check-slot` flock concurrency gate
# - Tier 1 (`agent-bwrap` + `0700` env-scrubbed `agent-mcp-exec`) and Tier 2 (declarative `systemd-nspawn`
#   NixOS containers with `privateUsers = "pick"`, private veth, RFC1918/Tailscale egress isolation, `:idmap`)
# - Low-priority mount-safe cache reclaimer, 48h scratch TTL, and stateful disk/PSI/unit monitor
#
# Extension seam for `github:Th0rgal/orb`: a sibling `services.orb` aspect can include this aspect and wire
# `orb-core`/`sandboxed-node` into `services.agentHost.{slice,resilientUnits,notifyWatchdogUnits,cacheReclaim,monitor}`.
{
  den,
  lib,
  ...
}: {
  den.aspects.services.agent-host = {
    vmSmoke = [
      {
        name = "agent-host-runtime";
        description = "agent-host slice, agent-run scope, build-slot, bwrap, mcp-exec, reclaim, monitor, and nspawn sandbox work";
        phase = "health";
        # QEMU NixOS VM tests mount /nix/store over 9p+overlayfs, which rejects
        # systemd-nspawn's MOUNT_ATTR_IDMAP on /nix/store under privateUsers="pick".
        # Real ext4/btrfs hosts keep privateUsers="pick" + :idmap.
        module = {
          config,
          lib,
          ...
        }: let
          enabledWs = lib.filterAttrs (_: ws: ws.enable) config.services.agentHost.workspaces;
        in {
          containers = lib.mkIf config.services.agentHost.enable (
            lib.mapAttrs (_: _: {
              privateUsers = lib.mkForce "no";
              bindMounts."/workspace".mountPoint = lib.mkForce "/workspace";
            })
            enabledWs
          );
        };
        script = ''
          machine.succeed("systemctl show agent-jobs.slice -p MemoryAccounting --value | grep -Fx yes")
          machine.succeed("agent-run --system --strict -- true")
          machine.succeed("build-slot --list | grep -q '^elixir='")
          machine.succeed("build-slot --pool elixir -- true")
          machine.succeed("check-slot --pool js -- true")
          machine.succeed("SECRET_LEAK=boom agent-mcp-exec -- env | (! grep -q SECRET_LEAK)")
          machine.succeed("test -d /var/tmp/agent-scratch")
          machine.succeed("systemctl start agent-host-monitor.service")
          machine.succeed("test -s /var/lib/agent-host-monitor/state.json")
          machine.succeed("systemctl start agent-host-cache-reclaim.service")
          machine.succeed("agent-sandbox list")
          if "sandbox" in machine.succeed("agent-sandbox list"):
              machine.succeed("agent-sandbox start sandbox")
              machine.wait_until_succeeds("agent-sandbox run sandbox -- id -un | grep -Fx agent", timeout=60)
              machine.succeed("agent-sandbox run sandbox -- sh -c 'touch /workspace/.smoke-ok && rm /workspace/.smoke-ok'")
              machine.succeed("systemctl show container@sandbox.service -p Slice --value | grep -Fx agent-jobs.slice")
              machine.succeed("agent-sandbox stop sandbox")
        '';
      }
    ];

    nixos = {
      config,
      host,
      pkgs,
      ...
    }: let
      cfg = config.services.agentHost;
      slotDir = "/run/agent-host/slots";
      slotGroup = "agent-host";
      scratchDir = "/var/tmp/agent-scratch";
      mcpDir = "/run/agent-host/mcp";
      stateRoot = "/var/lib/agent-host";

      profileDefaults = {
        compact-server = {
          slice = {
            memoryHigh = "60%";
            memoryMax = "72%";
            memorySwapMax = "1G";
            cpuWeight = 80;
            ioWeight = 80;
          };
          jobDefaults = {
            memoryHigh = "1800M";
            memoryMax = "2500M";
            memorySwapMax = "0";
            tasksMax = 512;
          };
          buildSlots = {
            default = 1;
            elixir = 1;
            js = 1;
            nix = 1;
          };
          workspaceMemoryHigh = "1800M";
          workspaceMemoryMax = "2500M";
          workspaceAutoStart = false;
          minIdleMinutes = 720;
          enforcePrivateHomes = false;
          userSliceEnable = false;
        };

        workstation = {
          slice = {
            memoryHigh = "60%";
            memoryMax = "75%";
            memorySwapMax = "0";
            cpuWeight = 50;
            ioWeight = 50;
          };
          jobDefaults = {
            memoryHigh = "4G";
            memoryMax = "8G";
            memorySwapMax = "0";
            tasksMax = 1024;
          };
          buildSlots = {
            default = 2;
            elixir = 2;
            js = 2;
            nix = 2;
          };
          workspaceMemoryHigh = "4G";
          workspaceMemoryMax = "6G";
          workspaceAutoStart = false;
          minIdleMinutes = 1440;
          enforcePrivateHomes = false;
          userSliceEnable = false;
        };

        dedicated-worker = {
          slice = {
            memoryHigh = "75%";
            memoryMax = "85%";
            memorySwapMax = "4G";
            cpuWeight = 90;
            ioWeight = 90;
          };
          jobDefaults = {
            memoryHigh = "12G";
            memoryMax = "16G";
            memorySwapMax = "0";
            tasksMax = 2048;
          };
          buildSlots = {
            default = 4;
            elixir = 4;
            js = 4;
            nix = 4;
          };
          workspaceMemoryHigh = "12G";
          workspaceMemoryMax = "16G";
          workspaceAutoStart = true;
          minIdleMinutes = 360;
          enforcePrivateHomes = true;
          userSliceEnable = true;
        };
      };

      preset = profileDefaults.${cfg.profile};

      enabledWorkspaces = lib.filterAttrs (_: ws: ws.enable) cfg.workspaces;
      natWorkspaces = lib.filterAttrs (_: ws: ws.networkMode != "isolated") enabledWorkspaces;
      ownerControlledWorkspaces = lib.filterAttrs (_: ws: ws.allowOwnerControl && ws.hostOwner != "root") enabledWorkspaces;

      polkitWorkspaceRules = lib.concatStringsSep "\n" (
        lib.mapAttrsToList (name: ws: ''
          polkit.addRule(function(action, subject) {
            if (subject.user !== ${builtins.toJSON ws.hostOwner}) {
              return;
            }
            if (
              action.id === "org.freedesktop.systemd1.manage-units" &&
              action.lookup("unit") === ${builtins.toJSON "container@${name}.service"} &&
              ["start", "stop", "restart"].indexOf(action.lookup("verb")) !== -1
            ) {
              return polkit.Result.YES;
            }
            if (
              (
                action.id === "org.freedesktop.machine1.shell" ||
                action.id === "org.freedesktop.machine1.open-pty" ||
                action.id === "org.freedesktop.machine1.login"
              ) &&
              action.lookup("machine") === ${builtins.toJSON name}
            ) {
              return polkit.Result.YES;
            }
          });
        '')
        ownerControlledWorkspaces
      );

      agentRunPkg = pkgs.writeShellApplication {
        name = "agent-run";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.systemd
        ];
        text =
          lib.replaceStrings
          [
            "@defaultSlice@"
            "@defaultMemoryHigh@"
            "@defaultMemoryMax@"
            "@defaultMemorySwapMax@"
            "@defaultTasksMax@"
          ]
          [
            cfg.slice.name
            cfg.jobDefaults.memoryHigh
            cfg.jobDefaults.memoryMax
            cfg.jobDefaults.memorySwapMax
            (toString cfg.jobDefaults.tasksMax)
          ]
          (builtins.readFile ./_/agent-run.sh);
      };

      poolMapLiteral = lib.concatStringsSep " " (
        lib.mapAttrsToList (name: count: "[${lib.escapeShellArg name}]=${toString count}") cfg.buildSlots.pools
      );

      buildSlotPkg = pkgs.writeShellApplication {
        name = "build-slot";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.util-linux
        ];
        text =
          lib.replaceStrings
          [
            "@slotDir@"
            "@defaultTimeout@"
            "@poolMap@"
            "@slotGroup@"
          ]
          [
            slotDir
            (toString cfg.buildSlots.timeoutSeconds)
            poolMapLiteral
            slotGroup
          ]
          (builtins.readFile ./_/build-slot.sh);
      };

      checkSlotPkg = pkgs.runCommand "check-slot" {} ''
        mkdir -p "$out/bin"
        ln -s "${buildSlotPkg}/bin/build-slot" "$out/bin/check-slot"
      '';

      agentMcpExecPkg = pkgs.writeShellApplication {
        name = "agent-mcp-exec";
        runtimeInputs = [pkgs.coreutils];
        text =
          lib.replaceStrings
          ["@defaultPath@"]
          ["/run/current-system/sw/bin"]
          (builtins.readFile ./_/agent-mcp-exec.sh);
      };

      agentBwrapPkg = pkgs.writeShellApplication {
        name = "agent-bwrap";
        runtimeInputs = [
          pkgs.bubblewrap
          pkgs.coreutils
        ];
        text = builtins.readFile ./_/agent-bwrap.sh;
      };

      workspaceNamesLiteral = lib.concatStringsSep " " (
        map lib.escapeShellArg (builtins.attrNames enabledWorkspaces)
      );

      agentSandboxPkg = pkgs.writeShellApplication {
        name = "agent-sandbox";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.systemd
        ];
        text =
          lib.replaceStrings
          ["@workspaces@"]
          [workspaceNamesLiteral]
          (builtins.readFile ./_/agent-sandbox.sh);
      };

      cacheReclaimPkg = pkgs.writeShellApplication {
        name = "agent-host-cache-reclaim";
        runtimeInputs = [pkgs.python3];
        text = ''
          exec python3 ${./_/cache-reclaim.py} "$@"
        '';
      };

      hostMonitorPkg = pkgs.writeShellApplication {
        name = "agent-host-monitor";
        runtimeInputs = [
          pkgs.python3
          pkgs.systemd
        ];
        text = ''
          exec python3 ${./_/host-monitor.py} "$@"
        '';
      };

      slotTmpfilesRules =
        [
          "d /run/agent-host 0755 root root -"
          "d ${slotDir} 2770 root ${slotGroup} -"
          "d ${scratchDir} 1770 root ${slotGroup} ${cfg.scratch.maxAge}"
          "d ${stateRoot} 0755 root root -"
          "d ${stateRoot}/workspaces 0755 root root -"
        ]
        ++ lib.concatLists (
          lib.mapAttrsToList (
            pool: count:
              lib.genList (i: "f ${slotDir}/${pool}-${toString i}.lock 0660 root ${slotGroup} -") count
          )
          cfg.buildSlots.pools
        )
        ++ lib.mapAttrsToList (
          _: ws: "d ${ws.hostWorkdir} 0755 ${ws.hostOwner} ${ws.hostGroup} -"
        )
        enabledWorkspaces
        ++ lib.optional (cfg.mcpLaunchers != {}) "d ${mcpDir} 0711 root root -";

      # Declarative 0700 env-scrubbed MCP launchers created at activation / tmpfiles time.
      mcpLauncherActivation = lib.concatStringsSep "\n" (
        lib.mapAttrsToList (
          name: launcher: let
            args =
              (map (ef: "--env-file ${lib.escapeShellArg ef}") launcher.envFiles)
              ++ (lib.mapAttrsToList (k: p: "--secret ${lib.escapeShellArg "${k}=${p}"}") launcher.secretFiles)
              ++ (map (v: "--pass-env ${lib.escapeShellArg v}") launcher.passEnv)
              ++ (lib.mapAttrsToList (k: v: "--set-env ${lib.escapeShellArg "${k}=${v}"}") launcher.extraEnv)
              ++ lib.optional (launcher.workingDirectory != null) "--chdir ${lib.escapeShellArg launcher.workingDirectory}";
            scriptContent = pkgs.writeText "agent-mcp-launcher-${name}" ''
              #!/usr/bin/env bash
              set -euo pipefail
              exec ${agentMcpExecPkg}/bin/agent-mcp-exec ${lib.concatStringsSep " " args} -- ${lib.escapeShellArgs launcher.command} "$@"
            '';
          in ''
            mkdir -p ${mcpDir}
            install -m 0700 -o ${lib.escapeShellArg launcher.user} -g ${lib.escapeShellArg launcher.group} ${scriptContent} ${mcpDir}/${lib.escapeShellArg name}
          ''
        )
        cfg.mcpLaunchers
      );

      mkWorkspaceContainer = _: ws: let
        hostAddress = "10.233.${toString ws.subnetIndex}.1";
        localAddress = "10.233.${toString ws.subnetIndex}.2";
      in {
        inherit (ws) autoStart privateUsers;
        privateNetwork = true;
        inherit hostAddress localAddress;
        enableTun = ws.networkMode == "tailscale";
        additionalCapabilities = lib.optional (ws.networkMode == "tailscale") "CAP_NET_ADMIN";

        bindMounts =
          {
            "/workspace" = {
              hostPath = ws.hostWorkdir;
              mountPoint =
                if ws.privateUsers == "pick"
                then "/workspace:idmap"
                else "/workspace";
              isReadOnly = false;
            };
          }
          // lib.optionalAttrs ws.allowHostNixDaemon {
            "/nix/var/nix/daemon-socket" = {
              hostPath = "/nix/var/nix/daemon-socket";
              isReadOnly = false;
            };
          };

        config = {pkgs, ...}: {
          system.stateVersion = config.system.stateVersion;

          nix = lib.mkIf ws.allowHostNixDaemon {
            enable = true;
            settings.experimental-features = ["nix-command" "flakes"];
          };

          environment.variables = lib.mkIf ws.allowHostNixDaemon {
            NIX_REMOTE = "daemon";
          };

          networking = {
            useHostResolvConf = false;
            nameservers = lib.mkIf (ws.networkMode != "isolated") [
              "1.1.1.1"
              "9.9.9.9"
            ];
            firewall = {
              enable = true;
              allowPing = false;
              allowedTCPPorts = map (fp: fp.containerPort) ws.forwardPorts;
            };
          };

          services.tailscale.enable = ws.networkMode == "tailscale";

          users.users.agent = {
            isNormalUser = true;
            uid = 1000;
            group = "users";
            shell = pkgs.bashInteractive;
          };

          environment.systemPackages =
            (with pkgs; [
              bashInteractive
              cacert
              coreutils
              curl
              fd
              findutils
              git
              gnugrep
              gnused
              gnutar
              gzip
              jq
              openssh
              ripgrep
            ])
            ++ ws.extraPackages;
        };
      };

      mkWorkspaceFirewallStart = name: ws: let
        veth = "ve-${name}";
        hostAddr = "10.233.${toString ws.subnetIndex}.1";
        localAddr = "10.233.${toString ws.subnetIndex}.2";
        portForwards =
          lib.concatMapStringsSep "\n" (fp: ''
            iptables -t nat -A OUTPUT -p tcp -d 127.0.0.1 --dport ${toString fp.hostPort} \
              -j DNAT --to-destination ${localAddr}:${toString fp.containerPort}
            iptables -t nat -A POSTROUTING -o ${veth} -p tcp -s 127.0.0.0/8 -d ${localAddr} --dport ${toString fp.containerPort} \
              -j SNAT --to-source ${hostAddr}
          '')
          ws.forwardPorts;
        egressRules =
          if ws.networkMode == "isolated"
          then ''
            ip46tables -w -I FORWARD 1 -i ${veth} -j DROP
          ''
          else ''
            # Allow public internet egress while blocking host LAN, RFC1918, and Tailscale CGNAT ranges.
            iptables -w -I FORWARD 1 -i ${veth} -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
            iptables -w -I FORWARD 2 -i ${veth} -d 10.0.0.0/8 -j DROP
            iptables -w -I FORWARD 3 -i ${veth} -d 172.16.0.0/12 -j DROP
            iptables -w -I FORWARD 4 -i ${veth} -d 192.168.0.0/16 -j DROP
            iptables -w -I FORWARD 5 -i ${veth} -d 100.64.0.0/10 -j DROP
            iptables -w -I FORWARD 6 -i ${veth} -d 169.254.0.0/16 -j DROP
            ip6tables -w -I FORWARD 1 -i ${veth} -d fc00::/7 -j DROP
            ip6tables -w -I FORWARD 2 -i ${veth} -d fe80::/10 -j DROP
          '';
      in ''
        ip46tables -w -I nixos-fw 1 -i ${veth} -m conntrack --ctstate ESTABLISHED,RELATED -j nixos-fw-accept
        ip46tables -w -I nixos-fw 2 -i ${veth} -j nixos-fw-refuse
        ${egressRules}
        ${portForwards}
      '';

      mkWorkspaceFirewallStop = name: ws: let
        veth = "ve-${name}";
        hostAddr = "10.233.${toString ws.subnetIndex}.1";
        localAddr = "10.233.${toString ws.subnetIndex}.2";
        portForwards =
          lib.concatMapStringsSep "\n" (fp: ''
            iptables -t nat -D POSTROUTING -o ${veth} -p tcp -s 127.0.0.0/8 -d ${localAddr} --dport ${toString fp.containerPort} \
              -j SNAT --to-source ${hostAddr} 2>/dev/null || true
            iptables -t nat -D OUTPUT -p tcp -d 127.0.0.1 --dport ${toString fp.hostPort} \
              -j DNAT --to-destination ${localAddr}:${toString fp.containerPort} 2>/dev/null || true
          '')
          ws.forwardPorts;
        egressRules =
          if ws.networkMode == "isolated"
          then ''
            ip46tables -w -D FORWARD -i ${veth} -j DROP 2>/dev/null || true
          ''
          else ''
            iptables -w -D FORWARD -i ${veth} -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || true
            iptables -w -D FORWARD -i ${veth} -d 10.0.0.0/8 -j DROP 2>/dev/null || true
            iptables -w -D FORWARD -i ${veth} -d 172.16.0.0/12 -j DROP 2>/dev/null || true
            iptables -w -D FORWARD -i ${veth} -d 192.168.0.0/16 -j DROP 2>/dev/null || true
            iptables -w -D FORWARD -i ${veth} -d 100.64.0.0/10 -j DROP 2>/dev/null || true
            iptables -w -D FORWARD -i ${veth} -d 169.254.0.0/16 -j DROP 2>/dev/null || true
            ip6tables -w -D FORWARD -i ${veth} -d fc00::/7 -j DROP 2>/dev/null || true
            ip6tables -w -D FORWARD -i ${veth} -d fe80::/10 -j DROP 2>/dev/null || true
          '';
      in ''
        ${portForwards}
        ${egressRules}
        ip46tables -w -D nixos-fw -i ${veth} -m conntrack --ctstate ESTABLISHED,RELATED -j nixos-fw-accept 2>/dev/null || true
        ip46tables -w -D nixos-fw -i ${veth} -j nixos-fw-refuse 2>/dev/null || true
      '';

      mkWorkspaceNftInput = name: _: ''
        iifname "ve-${name}" ct state established,related accept
        iifname "ve-${name}" reject
      '';

      mkWorkspaceNftForward = name: ws:
        if ws.networkMode == "isolated"
        then ''
          iifname "ve-${name}" drop
        ''
        else ''
          iifname "ve-${name}" ct state established,related accept
          iifname "ve-${name}" ip daddr { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 100.64.0.0/10, 169.254.0.0/16 } drop
          iifname "ve-${name}" ip6 daddr { fc00::/7, fe80::/10 } drop
        '';

      mkWorkspaceNftNatOutput = _: ws: let
        localAddr = "10.233.${toString ws.subnetIndex}.2";
      in
        lib.concatMapStringsSep "\n" (fp: ''
          ip daddr 127.0.0.1 tcp dport ${toString fp.hostPort} dnat to ${localAddr}:${toString fp.containerPort}
        '')
        ws.forwardPorts;

      mkWorkspaceNftNatPost = name: ws: let
        hostAddr = "10.233.${toString ws.subnetIndex}.1";
        localAddr = "10.233.${toString ws.subnetIndex}.2";
      in
        lib.concatMapStringsSep "\n" (fp: ''
          oifname "ve-${name}" ip saddr 127.0.0.0/8 ip daddr ${localAddr} tcp dport ${toString fp.containerPort} snat to ${hostAddr}
        '')
        ws.forwardPorts;

      hasForwardedPorts = lib.any (ws: ws.forwardPorts != []) (builtins.attrValues enabledWorkspaces);

      workspaceSubmodule = lib.types.submodule ({name, ...}: {
        options = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Enable this Tier 2 declarative systemd-nspawn workspace container.";
          };
          autoStart = lib.mkOption {
            type = lib.types.bool;
            default = preset.workspaceAutoStart;
            description = "Boot the workspace container automatically on host startup (false = start on demand via agent-sandbox).";
          };
          privateUsers = lib.mkOption {
            type = lib.types.enum ["pick" "no" "identity"];
            default = "pick";
            description = "systemd-nspawn user namespace isolation mode ('pick' uses dynamic UID shift + :idmap on ext4/btrfs).";
          };
          subnetIndex = lib.mkOption {
            type = lib.types.ints.between 1 250;
            description = "Unique /24 third octet in 10.233.<subnetIndex>.{1,2} for this workspace's private veth.";
          };
          networkMode = lib.mkOption {
            type = lib.types.enum ["isolated" "nat" "tailscale"];
            default = "nat";
            description = "isolated: no egress; nat: public internet egress with host/LAN/Tailscale ranges dropped; tailscale: nat + /dev/net/tun + tailscaled inside container.";
          };
          hostWorkdir = lib.mkOption {
            type = lib.types.str;
            default = "${stateRoot}/workspaces/${name}";
            description = "Host directory idmap-mounted into the container at /workspace.";
          };
          hostOwner = lib.mkOption {
            type = lib.types.str;
            default = "root";
            description = "Host user owning hostWorkdir (mapped into container uid 1000 via :idmap).";
          };
          hostGroup = lib.mkOption {
            type = lib.types.str;
            default = "users";
            description = "Host group owning hostWorkdir.";
          };
          allowOwnerControl = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Install scoped polkit rules so non-root hostOwner can start/stop/shell ONLY their own container@<name>.service without sudo.";
          };
          allowHostNixDaemon = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = "Bind-mount /nix/var/nix/daemon-socket and enable Nix CLI inside the container so `nix develop` / `nix build` work inside the sandbox.";
          };
          memoryHigh = lib.mkOption {
            type = lib.types.str;
            default = preset.workspaceMemoryHigh;
            description = "Soft memory throttle ceiling for container@<name>.service.";
          };
          memoryMax = lib.mkOption {
            type = lib.types.str;
            default = preset.workspaceMemoryMax;
            description = "Hard memory ceiling for container@<name>.service.";
          };
          memorySwapMax = lib.mkOption {
            type = lib.types.str;
            default = "0";
            description = "Swap ceiling for container@<name>.service.";
          };
          cpuQuota = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "Optional systemd CPUQuota (e.g. '200%') for container@<name>.service.";
          };
          extraPackages = lib.mkOption {
            type = lib.types.listOf lib.types.package;
            default = [];
            description = "Additional Nix packages exposed inside the container via shared read-only /nix/store.";
          };
          forwardPorts = lib.mkOption {
            type = lib.types.listOf (lib.types.submodule {
              options = {
                hostPort = lib.mkOption {type = lib.types.port;};
                containerPort = lib.mkOption {type = lib.types.port;};
              };
            });
            default = [];
            description = "Optional loopback-only host TCP ports DNAT'd into the container.";
          };
        };
      });

      mcpLauncherSubmodule = lib.types.submodule {
        options = {
          user = lib.mkOption {
            type = lib.types.str;
            default = "root";
            description = "Owner of the 0700 launcher script under /run/agent-host/mcp/<name>.";
          };
          group = lib.mkOption {
            type = lib.types.str;
            default = "root";
            description = "Group of the 0700 launcher script.";
          };
          command = lib.mkOption {
            type = lib.types.nonEmptyListOf lib.types.str;
            description = "Exact argv executed inside the scrubbed environment.";
          };
          envFiles = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [];
            description = "0400/0600 KEY=VALUE files loaded at launch (e.g. SOPS template paths).";
          };
          secretFiles = lib.mkOption {
            type = lib.types.attrsOf lib.types.str;
            default = {};
            description = "Map of ENV_VAR -> single-secret file path (e.g. config.sops.secrets.<key>.path).";
          };
          passEnv = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [];
            description = "Caller env vars explicitly allowlisted across `env -i`.";
          };
          extraEnv = lib.mkOption {
            type = lib.types.attrsOf lib.types.str;
            default = {};
            description = "Literal non-secret environment variables.";
          };
          workingDirectory = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
          };
        };
      };

      subnetIndices = lib.mapAttrsToList (_: ws: ws.subnetIndex) enabledWorkspaces;
      sliceBaseName = lib.removeSuffix ".slice" cfg.slice.name;
    in {
      options.services.agentHost = {
        enable = lib.mkEnableOption "the harness-agnostic NixOS AI agent host runtime";

        profile = lib.mkOption {
          type = lib.types.enum [
            "compact-server"
            "workstation"
            "dedicated-worker"
          ];
          default = "compact-server";
          description = "Host sizing profile controlling default slice caps, build-slot counts, and workspace defaults.";
        };

        users = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "Host users granted access to build-slot pools, scratch storage, and lingering user cgroup scopes.";
        };

        enforcePrivateHomes = lib.mkOption {
          type = lib.types.bool;
          default = preset.enforcePrivateHomes;
          description = "Set homeMode = '0700' for every user in services.agentHost.users (keeps ~/.claude, ~/.codex, ~/.ssh, and worktrees private on multi-user boxes).";
        };

        userSlice = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = preset.userSliceEnable;
            description = "Apply a work-conserving aggregate ceiling on user.slice across all teammates (100% CPU/IO when idle, yields 5:1 to system.slice under contention, leaves 10% emergency RAM cushion).";
          };
          memoryHigh = lib.mkOption {
            type = lib.types.str;
            default = "80%";
          };
          memoryMax = lib.mkOption {
            type = lib.types.str;
            default = "90%";
          };
          cpuWeight = lib.mkOption {
            type = lib.types.ints.between 1 10000;
            default = 20;
          };
          ioWeight = lib.mkOption {
            type = lib.types.ints.between 1 10000;
            default = 20;
          };
        };

        perUserSlice = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = preset.userSliceEnable;
            description = "Install a systemd user-.slice.d drop-in giving every Linux user elastic burst up to memoryMax when solo, while protecting active users' working sets via memoryLow and fair CPU/IO weights under contention.";
          };
          memoryLow = lib.mkOption {
            type = lib.types.str;
            default = "20%";
            description = "Soft reclaim protection floor per active user (does not reserve RAM when idle).";
          };
          memoryHigh = lib.mkOption {
            type = lib.types.str;
            default = "75%";
          };
          memoryMax = lib.mkOption {
            type = lib.types.str;
            default = "85%";
          };
          memorySwapMax = lib.mkOption {
            type = lib.types.str;
            default = "4G";
          };
          cpuWeight = lib.mkOption {
            type = lib.types.ints.between 1 10000;
            default = 100;
            description = "Equal relative CPU share per user within user.slice.";
          };
          ioWeight = lib.mkOption {
            type = lib.types.ints.between 1 10000;
            default = 100;
            description = "Equal relative IO share per user within user.slice.";
          };
          tasksMax = lib.mkOption {
            type = lib.types.ints.positive;
            default = 2048;
          };
        };

        slice = {
          name = lib.mkOption {
            type = lib.types.str;
            default = "agent-jobs.slice";
            description = "Shared systemd slice (both system and user managers) bounding aggregate agent workloads.";
          };
          memoryHigh = lib.mkOption {
            type = lib.types.str;
            default = preset.slice.memoryHigh;
          };
          memoryMax = lib.mkOption {
            type = lib.types.str;
            default = preset.slice.memoryMax;
          };
          memorySwapMax = lib.mkOption {
            type = lib.types.str;
            default = preset.slice.memorySwapMax;
          };
          cpuWeight = lib.mkOption {
            type = lib.types.ints.between 1 10000;
            default = preset.slice.cpuWeight;
          };
          ioWeight = lib.mkOption {
            type = lib.types.ints.between 1 10000;
            default = preset.slice.ioWeight;
          };
        };

        jobDefaults = {
          memoryHigh = lib.mkOption {
            type = lib.types.str;
            default = preset.jobDefaults.memoryHigh;
            description = "Default per-job MemoryHigh for `agent-run` transient scopes.";
          };
          memoryMax = lib.mkOption {
            type = lib.types.str;
            default = preset.jobDefaults.memoryMax;
            description = "Default per-job MemoryMax for `agent-run` transient scopes (child hits exit 137 under OOMPolicy=continue).";
          };
          memorySwapMax = lib.mkOption {
            type = lib.types.str;
            default = preset.jobDefaults.memorySwapMax;
          };
          tasksMax = lib.mkOption {
            type = lib.types.ints.positive;
            default = preset.jobDefaults.tasksMax;
          };
        };

        resilientUnits = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "Systemd system services (without .service) given KillMode=process drop-ins so deploys/restarts do not kill active child missions.";
        };

        resilientUserUnits = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "Systemd user services (without .service) given KillMode=process drop-ins under /etc/systemd/user/.";
        };

        notifyWatchdogUnits = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "Systemd system services whose binaries implement sd_notify READY=1/WATCHDOG=1 (e.g. orb-core); installs Type=notify + NotifyAccess=all + WatchdogSec=90 drop-in.";
        };

        buildSlots = {
          timeoutSeconds = lib.mkOption {
            type = lib.types.ints.positive;
            default = 2700;
            description = "Maximum wait time in seconds for a contested build-slot lock (default 45 min).";
          };
          pools = lib.mkOption {
            type = lib.types.attrsOf lib.types.ints.positive;
            default = preset.buildSlots;
            description = "Named host-wide flock concurrency pools (e.g. elixir, js, nix, default).";
          };
        };

        scratch.maxAge = lib.mkOption {
          type = lib.types.str;
          default = "48h";
          description = "systemd-tmpfiles age limit for /var/tmp/agent-scratch.";
        };

        cacheReclaim = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Enable periodic low-priority build cache reclamation for idle agent workspaces.";
          };
          apply = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Pass --apply to the scheduled reclaimer (false = dry-run audit only).";
          };
          roots = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [];
            description = "Workspace root directories scanned for reconstructible build caches (merged with /var/lib/agent-host/workspaces).";
          };
          cacheDirNames = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [
              "_build"
              "deps"
              "node_modules"
              ".vite"
              ".turbo"
              ".direnv"
            ];
            description = "Reconstructible cache directory names eligible for reclamation in idle workspaces.";
          };
          reclaimNixResultLinks = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Prune stale result / result-* symlinks pointing into /nix/store/ in idle workspaces.";
          };
          minIdleMinutes = lib.mkOption {
            type = lib.types.ints.positive;
            default = preset.minIdleMinutes;
            description = "Minimum idle age in minutes before a cache directory or Nix result symlink is eligible.";
          };
          interval = lib.mkOption {
            type = lib.types.str;
            default = "2h";
            description = "Timer OnUnitInactiveSec interval.";
          };
        };

        monitor = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Enable the 5-minute stateful disk, memory PSI/OOM, and watched-unit monitor.";
          };
          interval = lib.mkOption {
            type = lib.types.str;
            default = "5min";
          };
          diskPaths = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = ["/"];
          };
          diskWarnPct = lib.mkOption {
            type = lib.types.ints.between 1 99;
            default = 80;
          };
          diskCritPct = lib.mkOption {
            type = lib.types.ints.between 1 99;
            default = 90;
          };
          psiWarnSome = lib.mkOption {
            type = lib.types.numbers.positive;
            default = 25;
          };
          psiWarnFull = lib.mkOption {
            type = lib.types.numbers.positive;
            default = 10;
          };
          psiCritFull = lib.mkOption {
            type = lib.types.numbers.positive;
            default = 30;
          };
          watchedUnits = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [];
            description = "Systemd units checked for active state (merged with sshd.service and tailscaled.service).";
          };
          onTransitionCommand = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "Optional executable invoked with transition JSON on stdin (for future webhook/ntfy/Slack alerting).";
          };
        };

        mcpLaunchers = lib.mkOption {
          type = lib.types.attrsOf mcpLauncherSubmodule;
          default = {};
          description = "Declarative 0700 env-scrubbed MCP server launcher wrappers under /run/agent-host/mcp/<name>.";
        };

        workspaces = lib.mkOption {
          type = lib.types.attrsOf workspaceSubmodule;
          default = {};
          description = "Tier 2 declarative NixOS systemd-nspawn agent workspaces.";
        };
      };

      config = lib.mkMerge [
        {
          assertions = [
            {
              assertion = !cfg.enable || lib.hasSuffix ".slice" cfg.slice.name;
              message = "services.agentHost.slice.name must end with '.slice'.";
            }
            {
              assertion = !cfg.enable || cfg.monitor.diskWarnPct < cfg.monitor.diskCritPct;
              message = "services.agentHost.monitor.diskWarnPct must be less than diskCritPct.";
            }
            {
              assertion = !cfg.enable || builtins.length subnetIndices == builtins.length (lib.unique subnetIndices);
              message = "services.agentHost.workspaces entries must have unique subnetIndex values.";
            }
            {
              assertion =
                !cfg.enable
                || lib.all (
                  name: builtins.stringLength name <= 11 && builtins.match "[a-z0-9-]+" name != null
                ) (builtins.attrNames enabledWorkspaces);
              message = "services.agentHost.workspaces names must be lowercase [a-z0-9-] and at most 11 characters (Linux ve-<name> interface limit).";
            }
          ];
        }
        (lib.mkIf cfg.enable {
          services.agentHost = {
            cacheReclaim.roots = ["${stateRoot}/workspaces"];
            monitor.watchedUnits = ["sshd.service" "tailscaled.service"];
          };

          users.groups.${slotGroup} = {};

          users.users = lib.genAttrs cfg.users (_:
            {
              extraGroups = [slotGroup];
              linger = true;
            }
            // lib.optionalAttrs cfg.enforcePrivateHomes {
              homeMode = "0700";
            });

          security.polkit = lib.mkIf (ownerControlledWorkspaces != {}) {
            enable = true;
            extraConfig = polkitWorkspaceRules;
          };

          # System-level aggregate slice (covers root agent-run scopes, Tier 2 nspawn containers, and plugged-in services).
          systemd.slices = lib.mkMerge [
            {
              ${sliceBaseName} = {
                description = "Aggregate cgroup budget for AI agent jobs and workspaces";
                sliceConfig = {
                  MemoryAccounting = true;
                  IOAccounting = true;
                  TasksAccounting = true;
                  MemoryHigh = cfg.slice.memoryHigh;
                  MemoryMax = cfg.slice.memoryMax;
                  MemorySwapMax = cfg.slice.memorySwapMax;
                  CPUWeight = cfg.slice.cpuWeight;
                  IOWeight = cfg.slice.ioWeight;
                };
              };
            }
            (lib.mkIf cfg.userSlice.enable {
              user = {
                description = "Aggregate host-wide user session cgroup ceiling";
                sliceConfig = {
                  MemoryAccounting = true;
                  IOAccounting = true;
                  TasksAccounting = true;
                  MemoryHigh = cfg.userSlice.memoryHigh;
                  MemoryMax = cfg.userSlice.memoryMax;
                  CPUWeight = cfg.userSlice.cpuWeight;
                  IOWeight = cfg.userSlice.ioWeight;
                };
              };
            })
          ];

          # User-level aggregate slice (covers unprivileged `agent-run --user` scopes for T3/Claude/Codex/omp).
          systemd.user.slices.${sliceBaseName} = {
            description = "Aggregate user cgroup budget for AI agent jobs";
            sliceConfig = {
              MemoryAccounting = true;
              IOAccounting = true;
              TasksAccounting = true;
              MemoryHigh = cfg.slice.memoryHigh;
              MemoryMax = cfg.slice.memoryMax;
              MemorySwapMax = cfg.slice.memorySwapMax;
              CPUWeight = cfg.slice.cpuWeight;
              IOWeight = cfg.slice.ioWeight;
            };
          };

          # Deploy-resilient daemon drop-ins, opt-in sd_notify watchdog drop-ins,
          # and per-user predictable slice limits (user-.slice.d applies to every user-<uid>.slice).
          systemd.units = lib.mkMerge [
            (lib.mkIf cfg.perUserSlice.enable {
              "user-.slice.d/agent-host-per-user.conf".text = ''
                [Slice]
                MemoryAccounting=yes
                IOAccounting=yes
                TasksAccounting=yes
                MemoryLow=${cfg.perUserSlice.memoryLow}
                MemoryHigh=${cfg.perUserSlice.memoryHigh}
                MemoryMax=${cfg.perUserSlice.memoryMax}
                MemorySwapMax=${cfg.perUserSlice.memorySwapMax}
                CPUWeight=${toString cfg.perUserSlice.cpuWeight}
                IOWeight=${toString cfg.perUserSlice.ioWeight}
                TasksMax=${toString cfg.perUserSlice.tasksMax}
              '';
            })
            (lib.listToAttrs (map (unit: {
                name = "${unit}.service.d/agent-host-resilience.conf";
                value.text = ''
                  [Service]
                  KillMode=process
                '';
              })
              cfg.resilientUnits))
            (lib.listToAttrs (map (unit: {
                name = "${unit}.service.d/agent-host-watchdog.conf";
                value.text = ''
                  [Service]
                  Type=notify
                  NotifyAccess=all
                  WatchdogSec=90
                  TimeoutStartSec=300
                  Restart=always
                '';
              })
              cfg.notifyWatchdogUnits))
          ];

          systemd.user.units = lib.listToAttrs (map (unit: {
              name = "${unit}.service.d/agent-host-resilience.conf";
              value.text = ''
                [Service]
                KillMode=process
              '';
            })
            cfg.resilientUserUnits);

          environment.systemPackages = [
            agentRunPkg
            buildSlotPkg
            checkSlotPkg
            agentMcpExecPkg
            agentBwrapPkg
            agentSandboxPkg
            cacheReclaimPkg
            hostMonitorPkg
            pkgs.bubblewrap
          ];

          systemd.tmpfiles.rules = slotTmpfilesRules;

          system.activationScripts.agent-host-mcp-launchers = lib.mkIf (cfg.mcpLaunchers != {}) {
            deps = ["users"];
            text = mcpLauncherActivation;
          };

          # Tier 2 declarative systemd-nspawn workspaces.
          boot.enableContainers = lib.mkIf (enabledWorkspaces != {}) true;

          boot.kernel.sysctl = lib.mkIf (enabledWorkspaces != {}) (
            lib.mkMerge [
              {
                "net.ipv4.conf.all.forwarding" = lib.mkDefault 1;
              }
              (lib.mkIf hasForwardedPorts {
                "net.ipv4.conf.all.route_localnet" = 1;
              })
            ]
          );

          networking.nat = lib.mkIf (natWorkspaces != {}) {
            enable = true;
            internalInterfaces = lib.mapAttrsToList (name: _: "ve-${name}") natWorkspaces;
          };

          networking.firewall = lib.mkIf (enabledWorkspaces != {} && !config.networking.nftables.enable) {
            extraCommands = lib.concatStringsSep "\n" (
              lib.mapAttrsToList mkWorkspaceFirewallStart enabledWorkspaces
            );
            extraStopCommands = lib.concatStringsSep "\n" (
              lib.mapAttrsToList mkWorkspaceFirewallStop enabledWorkspaces
            );
          };

          networking.nftables.tables = lib.mkIf (enabledWorkspaces != {} && config.networking.nftables.enable) (
            {
              agent-host-workspaces = {
                family = "inet";
                content = ''
                  chain input {
                    type filter hook input priority filter - 5; policy accept;
                    ${lib.concatStringsSep "\n" (lib.mapAttrsToList mkWorkspaceNftInput enabledWorkspaces)}
                  }
                  chain forward {
                    type filter hook forward priority filter - 5; policy accept;
                    ${lib.concatStringsSep "\n" (lib.mapAttrsToList mkWorkspaceNftForward enabledWorkspaces)}
                  }
                '';
              };
            }
            // lib.optionalAttrs hasForwardedPorts {
              agent-host-workspaces-nat = {
                family = "ip";
                content = ''
                  chain output {
                    type nat hook output priority dstnat; policy accept;
                    ${lib.concatStringsSep "\n" (lib.mapAttrsToList mkWorkspaceNftNatOutput enabledWorkspaces)}
                  }
                  chain postrouting {
                    type nat hook postrouting priority srcnat; policy accept;
                    ${lib.concatStringsSep "\n" (lib.mapAttrsToList mkWorkspaceNftNatPost enabledWorkspaces)}
                  }
                '';
              };
            }
          );

          containers = lib.mapAttrs mkWorkspaceContainer enabledWorkspaces;

          systemd.services = lib.mkMerge [
            {
              # Ensure unprivileged users can enforce MemoryHigh/MemoryMax/MemorySwapMax inside --user scopes.
              "user@".serviceConfig.Delegate = "cpu cpuset io memory pids";
            }
            (lib.mapAttrs' (
                name: ws:
                  lib.nameValuePair "container@${name}" {
                    after = [
                      "systemd-tmpfiles-setup.service"
                      "firewall.service"
                    ];
                    requires = ["systemd-tmpfiles-setup.service"];
                    serviceConfig =
                      {
                        Slice = lib.mkForce cfg.slice.name;
                        OOMPolicy = "continue";
                        MemoryAccounting = true;
                        MemoryHigh = ws.memoryHigh;
                        MemoryMax = ws.memoryMax;
                        MemorySwapMax = ws.memorySwapMax;
                      }
                      // lib.optionalAttrs (ws.cpuQuota != null) {
                        CPUQuota = ws.cpuQuota;
                      };
                  }
              )
              enabledWorkspaces)

            (lib.mkIf cfg.cacheReclaim.enable {
              agent-host-cache-reclaim = {
                description = "Reclaim reconstructible build caches in idle agent workspaces";
                serviceConfig = {
                  Type = "oneshot";
                  User = "root";
                  UMask = "0077";
                  TimeoutStartSec = "3600";
                  Nice = 10;
                  IOSchedulingClass = "best-effort";
                  IOSchedulingPriority = 7;
                  ExecStart = lib.concatStringsSep " " (
                    [
                      "${cacheReclaimPkg}/bin/agent-host-cache-reclaim"
                      "--min-idle-minutes"
                      (toString cfg.cacheReclaim.minIdleMinutes)
                    ]
                    ++ (map (r: "--root ${lib.escapeShellArg r}") (lib.unique cfg.cacheReclaim.roots))
                    ++ (map (d: "--cache-dir ${lib.escapeShellArg d}") cfg.cacheReclaim.cacheDirNames)
                    ++ lib.optional (!cfg.cacheReclaim.reclaimNixResultLinks) "--no-nix-result-links"
                    ++ lib.optional cfg.cacheReclaim.apply "--apply"
                  );
                };
              };
            })

            (lib.mkIf cfg.monitor.enable {
              agent-host-monitor = {
                description = "Stateful agent-host disk, memory PSI, and unit monitor";
                serviceConfig = {
                  Type = "oneshot";
                  StateDirectory = "agent-host-monitor";
                  Nice = 10;
                  NoNewPrivileges = true;
                  ProtectHome = true;
                  ProtectSystem = "strict";
                  ReadWritePaths = ["/var/lib/agent-host-monitor"];
                  ExecStart = lib.concatStringsSep " " (
                    [
                      "${hostMonitorPkg}/bin/agent-host-monitor"
                      "--state-file"
                      "/var/lib/agent-host-monitor/state.json"
                      "--disk-warn-pct"
                      (toString cfg.monitor.diskWarnPct)
                      "--disk-crit-pct"
                      (toString cfg.monitor.diskCritPct)
                      "--slice-name"
                      (lib.escapeShellArg cfg.slice.name)
                      "--psi-warn-some"
                      (toString cfg.monitor.psiWarnSome)
                      "--psi-warn-full"
                      (toString cfg.monitor.psiWarnFull)
                      "--psi-crit-full"
                      (toString cfg.monitor.psiCritFull)
                    ]
                    ++ (map (d: "--disk ${lib.escapeShellArg d}") cfg.monitor.diskPaths)
                    ++ (map (u: "--unit ${lib.escapeShellArg u}") (lib.unique cfg.monitor.watchedUnits))
                    ++ lib.optional (cfg.monitor.onTransitionCommand != null) "--on-transition ${lib.escapeShellArg cfg.monitor.onTransitionCommand}"
                  );
                };
              };
            })
          ];

          systemd.timers = lib.mkMerge [
            (lib.mkIf cfg.cacheReclaim.enable {
              agent-host-cache-reclaim = {
                description = "Periodic reclamation of reconstructible build caches in idle agent workspaces";
                wantedBy = ["timers.target"];
                timerConfig = {
                  OnBootSec = "15min";
                  OnUnitInactiveSec = cfg.cacheReclaim.interval;
                  RandomizedDelaySec = "10min";
                  Persistent = true;
                };
              };
            })

            (lib.mkIf cfg.monitor.enable {
              agent-host-monitor = {
                description = "Run agent-host-monitor periodically";
                wantedBy = ["timers.target"];
                timerConfig = {
                  OnBootSec = "3min";
                  OnUnitActiveSec = cfg.monitor.interval;
                  AccuracySec = "30s";
                };
              };
            })
          ];
        })
        (lib.optionalAttrs (host.hasAspect den.aspects.platform.impermanence) {
          environment.persistence."/persist".directories = lib.mkIf cfg.enable [
            stateRoot
            "/var/lib/agent-host-monitor"
          ];
        })
      ];
    };
  };
}
