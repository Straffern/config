# Periodic low-priority reclamation of reconstructible build caches and stale
# Nix `result*` GC-root symlinks in idle worktrees.
{
  den,
  lib,
  ...
}: {
  den.aspects.services.cache-reclaim = {
    vmSmoke = [
      {
        name = "cache-reclaim";
        description = "cache-reclaim oneshot service runs cleanly";
        phase = "health";
        script = ''
          machine.succeed("systemctl start cache-reclaim.service")
        '';
      }
    ];

    nixos = {
      config,
      pkgs,
      ...
    }: let
      cfg = config.services.cacheReclaim;

      cacheReclaimPkg = pkgs.writeShellApplication {
        name = "cache-reclaim";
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
      options.services.cacheReclaim = {
        enable = lib.mkEnableOption "periodic build-cache reclamation for idle worktrees";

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
          # `_build` and `deps` are excluded: repositories commonly track them as source.
          default = [
            "node_modules"
            ".vite"
            ".turbo"
            ".direnv"
          ];
          description = "Reconstructible cache directory names eligible for reclamation in idle worktrees.";
        };

        reclaimNixResultLinks = lib.mkOption {
          type = lib.types.bool;
          default = true;
          description = "Prune stale result / result-* symlinks pointing into /nix/store/ in idle worktrees.";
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

      config = lib.mkIf cfg.enable {
        environment.systemPackages = [cacheReclaimPkg];

        systemd.services.cache-reclaim = {
          description = "Reclaim reconstructible build caches in idle worktrees";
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
                "${cacheReclaimPkg}/bin/cache-reclaim"
                "--min-idle-minutes"
                (toString cfg.minIdleMinutes)
              ]
              ++ (map (r: "--root ${lib.escapeShellArg r}") (lib.unique cfg.roots))
              ++ (map (d: "--cache-dir ${lib.escapeShellArg d}") cfg.cacheDirNames)
              ++ lib.optional (!cfg.reclaimNixResultLinks) "--no-nix-result-links"
              ++ lib.optional cfg.apply "--apply"
            );
          };
        };

        systemd.timers.cache-reclaim = {
          description = "Periodic reclamation of reconstructible build caches in idle worktrees";
          wantedBy = ["timers.target"];
          timerConfig = {
            OnBootSec = "15min";
            OnUnitInactiveSec = cfg.interval;
            RandomizedDelaySec = "10min";
            Persistent = true;
          };
        };
      };
    };
  };
}
