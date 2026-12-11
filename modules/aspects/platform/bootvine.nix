{
  den,
  inputs,
  ...
}: {
  flake-file.inputs.bootvine = {
    url = "git+https://codeberg.org/wvhulle/bootvine";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  den.aspects.platform.bootvine.nixos = {pkgs, ...}: {
    imports = [inputs.bootvine.nixosModules.default];

    services = {
      bootvine = {
        enable = true;
        kmscon.enable = true;
      };
      kmscon = {
        useXkbConfig = true;
        config.font-name = "OpenMono Nerd";
      };
    };
    fonts.packages = [(pkgs.callPackage ../styles/packages/_package/openmono {})];
  };
}
