{
  den,
  inputs,
  ...
}: {
  flake-file.inputs.voxtype = {
    url = "github:peteonrails/voxtype";
    inputs.nixpkgs.follows = "unstable";
  };

  den.aspects.apps.voxtype.homeManager = {pkgs, ...}: let
    packages = inputs.voxtype.packages.${pkgs.stdenv.hostPlatform.system};
    unwrapped = packages.voxtype-unwrapped.overrideAttrs (old: {
      buildInputs = (old.buildInputs or []) ++ [pkgs.sqlite];
    });
    package = packages.default.overrideAttrs {paths = [unwrapped];};
  in {
    home.packages = [package];
    systemd.user.services.voxtype = {
      Unit = {
        Description = "VoxType push-to-talk voice-to-text daemon";
        Documentation = "https://voxtype.io";
        ConditionPathExists = "%h/.config/voxtype/config.toml";
        PartOf = ["graphical-session.target"];
        After = [
          "graphical-session.target"
          "pipewire.service"
          "pipewire-pulse.service"
        ];
      };
      Service = {
        Type = "simple";
        ExecStart = "${package}/bin/voxtype daemon";
        Restart = "on-failure";
        RestartSec = 5;
      };
      Install.WantedBy = ["graphical-session.target"];
    };
  };
}
