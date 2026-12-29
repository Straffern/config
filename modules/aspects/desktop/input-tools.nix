{den, ...}: {
  den.aspects.desktop.input-tools = {
    includes = [(den.batteries.unfree ["keymapp"])];
    homeManager = {pkgs, ...}: {
      home.packages = with pkgs; [
        keymapp
        libinput
        showmethekey
      ];
    };
  };
}
