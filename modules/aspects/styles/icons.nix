{den, ...}: {
  den.aspects.styles.icons.homeManager = {pkgs, ...}: let
    package = pkgs.catppuccin-papirus-folders.override {
      flavor = "mocha";
      accent = "lavender";
    };
  in {
    home.packages = [package];
    gtk = {
      enable = true;
      iconTheme = {
        name = "Papirus-Dark";
        inherit package;
      };
    };
  };
}
