{den, ...}: {
  den.aspects.gaming.core = {
    includes = [
      (den.batteries.unfree [
        "steam"
        "steam-original"
        "steam-run"
        "steam-unwrapped"
      ])
    ];
    nixos = {pkgs, ...}: {
      hardware = {
        # xpadneo.enable = true;
        # xone.enable = true;
        graphics.enable = true;
      };

      services.ratbagd.enable = true;

      programs = {
        gamemode.enable = true;
        gamescope = {
          enable = true;
          capSysNice = true;
        };
        steam = {
          enable = true;
          package =
            pkgs.steam.override {extraPkgs = p: with p; [mangohud gamemode];};
          dedicatedServer.openFirewall = true;
          remotePlay.openFirewall = true;

          extraCompatPackages = with pkgs; [proton-ge-bin];
        };
      };

      environment.systemPackages = with pkgs; [
        adwsteamgtk
      ];
    };
  };
}
