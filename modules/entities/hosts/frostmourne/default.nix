{
  den,
  inputs,
  lib,
  ...
}: let
  vmCores = 2;
in {
  den.hosts.x86_64-linux.frostmourne.users = {
    alex.classes = ["user"];
    niko.classes = ["user"];
  };

  den.hosts.x86_64-linux.frostmourne = {
    sopsRecipient = "age1kjqhsyucjhuw6gazjrjqcuavay6pfgpr8fasltft99vzfdkjdsdsvfx4xv";
    deployment = {
      enable = true;
      sshUser = "alex";
    };

    vmSmoke = {
      cores = vmCores;
      allowedKernelErrors =
        lib.genList (
          cpu: "kvm_intel: VMX not supported by CPU ${toString cpu}"
        )
        vmCores;
    };
  };

  den.aspects.frostmourne = {
    includes = [
      den.aspects.profiles.kubernetes
      den.aspects.platform.boot-grub
    ];

    # Per user rather than host-wide: nh points programs.nh.flake at its user's home.
    provides.alex.includes = [den.aspects.platform.nh];

    nixos = {...}: {
      imports = [
        inputs.disko.nixosModules.disko
        ./_/disko.nix
        ./_/hardware-configuration.nix
      ];
      system.stateVersion = "26.05";
    };
  };
}
