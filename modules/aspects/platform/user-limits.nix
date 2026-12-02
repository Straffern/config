# Mandatory parent-boundary cgroup ceiling on `user.slice`:
# bounds interactive/background user workloads unconditionally so runaway builds
# yield CPU/IO to `system.slice` and hit kernel per-process OOM inside `user.slice`.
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
          machine.succeed("test \"$(systemctl show user.slice -p MemoryMax --value)\" != infinity")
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
          MemoryMax = lib.mkDefault "78%";
          MemorySwapMax = lib.mkDefault "1G";
          CPUWeight = lib.mkDefault 20;
          IOWeight = lib.mkDefault 20;
        };
      };
    };
  };
}
