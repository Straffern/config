# Mandatory parent-boundary agent host containment & cache hygiene:
# - Bounds `user.slice` unconditionally (zero user/agent opt-in) so runaway builds
#   yield CPU/IO to `system.slice` and hit kernel per-process OOM inside `user.slice`.
# - Reclaims stale reconstructible build caches and Nix `result*` GC roots in idle worktrees.
{
  den,
  lib,
  ...
}: {
  den.aspects.services.agent-host = {
    vmSmoke = [
      {
        name = "agent-host-runtime";
        description = "mandatory user.slice cgroup limits and cache reclaimer work";
        phase = "health";
        script = ''
          machine.succeed("systemctl show user.slice -p MemoryAccounting --value | grep -Fx yes")
          machine.succeed("systemctl show user.slice -p CPUWeight --value | grep -Fx 20")
          machine.succeed("systemctl show user.slice -p IOWeight --value | grep -Fx 20")
          machine.succeed("test \"$(systemctl show user.slice -p MemoryMax --value)\" != infinity")
          machine.succeed("systemctl start agent-host-cache-reclaim.service")
        '';
      }
    ];

    nixos = {
      config,
      pkgs,
      ...
    }: let
      cfg = config.services.agentHost;

      cacheReclaimPkg = pkgs.writeShellApplication {
        name = "agent-host-cache-reclaim";
        runtimeInputs = [pkgs.python3];
        text = ''
          exec python3 ${./_}/cache-reclaim.py "$@"
        '';
        checkPhase = ''
          runHook preCheck
          ${pkgs.stdenv.shellDryRun} "$target"
          ${pkgs.shellcheck}/bin/shellcheck "$target"
          ${pkgs.python3}/bin/python3 ${./_}/test_cache_reclaim.py
          runHook postCheck
        '';
      };
    in {
      options.services.agentHost = {
        enable = lib.mkEnableOption "mandatory parent-boundary agent containment and cache hygiene";

        userSlice = {
          memoryHigh = lib.mkOption {
            type = lib.types.str;
            default = "65%";
            description = "Soft memory throttle ceiling on user.slice.";
          };
          memoryMax = lib.mkOption {
            type = lib.types.str;
            default = "78%";
            description = "Hard memory ceiling on user.slice (kernel OOMs largest offender without freezing system.slice).";
          };
          memorySwapMax = lib.mkOption {
            type = lib.types.str;
            default = "1G";
            description = "Swap ceiling on user.slice.";
          };
          cpuWeight = lib.mkOption {
            type = lib.types.ints.between 1 10000;
            default = 20;
            description = "Relative CPU weight for user.slice (100% when idle, yields 5:1 to system.slice under contention).";
          };
          ioWeight = lib.mkOption {
            type = lib.types.ints.between 1 10000;
            default = 20;
            description = "Relative I/O weight for user.slice.";
          };
        };

        cacheReclaim = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Enable periodic low-priority build cache reclamation for idle agent worktrees.";
          };
          apply = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = "Pass --apply to the scheduled reclaimer (false = dry-run audit only).";
          };
          roots = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [];
            description = "Workspace root directories scanned for reconstructible build caches.";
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
            default = 720;
            description = "Minimum idle age in minutes before a cache directory or Nix result symlink is eligible.";
          };
          interval = lib.mkOption {
            type = lib.types.str;
            default = "2h";
            description = "Timer OnUnitInactiveSec interval.";
          };
        };
      };

      config = lib.mkIf cfg.enable {
        systemd.slices.user = {
          description = "Mandatory aggregate cgroup ceiling for user and agent workloads";
          sliceConfig = {
            MemoryAccounting = true;
            IOAccounting = true;
            TasksAccounting = true;
            MemoryHigh = cfg.userSlice.memoryHigh;
            MemoryMax = cfg.userSlice.memoryMax;
            MemorySwapMax = cfg.userSlice.memorySwapMax;
            CPUWeight = cfg.userSlice.cpuWeight;
            IOWeight = cfg.userSlice.ioWeight;
          };
        };

        environment.systemPackages = lib.optional cfg.cacheReclaim.enable cacheReclaimPkg;

        systemd.services.agent-host-cache-reclaim = lib.mkIf cfg.cacheReclaim.enable {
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

        systemd.timers.agent-host-cache-reclaim = lib.mkIf cfg.cacheReclaim.enable {
          description = "Periodic reclamation of reconstructible build caches in idle agent workspaces";
          wantedBy = ["timers.target"];
          timerConfig = {
            OnBootSec = "15min";
            OnUnitInactiveSec = cfg.cacheReclaim.interval;
            RandomizedDelaySec = "10min";
            Persistent = true;
          };
        };
      };
    };
  };
}
