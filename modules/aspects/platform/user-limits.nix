# Mandatory parent-boundary cgroup ceiling on `user.slice`:
# bounds interactive/background user workloads unconditionally so runaway builds
# yield CPU/IO to `system.slice` and are throttled into reclaim/swap at MemoryHigh.
# No MemoryMax/MemorySwapMax: a hard cap would OOM-kill agents or T3 inside
# `user.slice` and lock user workloads out of the host's zram and swapfile.
{
  den,
  lib,
  ...
}: {
  den.aspects.platform.user-limits = {
    vmSmoke = [
      {
        name = "user-limits";
        description = "mandatory user.slice cgroup limits are applied";
        phase = "health";
        script = ''
          machine.succeed("systemctl show user.slice -p MemoryAccounting --value | grep -Fx yes")
          machine.succeed("test \"$(systemctl show user.slice -p CPUWeight --value)\" -lt 100")
          machine.succeed("test \"$(systemctl show user.slice -p IOWeight --value)\" -lt 100")
          machine.succeed("test \"$(systemctl show user.slice -p MemoryHigh --value)\" != infinity")
        '';
      }
    ];

    nixos = {
      systemd.slices.user = {
        description = "Aggregate cgroup ceiling for user workloads";
        sliceConfig = {
          MemoryAccounting = lib.mkDefault true;
          IOAccounting = lib.mkDefault true;
          TasksAccounting = lib.mkDefault true;
          MemoryHigh = lib.mkDefault "65%";
          CPUWeight = lib.mkDefault 20;
          IOWeight = lib.mkDefault 20;
        };
      };
    };
  };
}
