{
  den,
  lib,
  ...
}: {
  den.default = {
    includes = [
      den.batteries.define-user
      den.batteries.hostname
      den.batteries.inputs'
    ];
    homeManager.home.stateVersion = "26.05";
  };

  den.migrations.user-host-content.acknowledged = true;
  den.schema.user.classes = lib.mkDefault ["user" "homeManager"];

  den.schema.hm-host.includes = [
    {
      nixos.home-manager = {
        useGlobalPkgs = true;
        useUserPackages = true;
        backupFileExtension = "hm-backup";
        overwriteBackup = true;
      };
    }
  ];
}
