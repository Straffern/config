{den, ...}: let
  ghForkCleanup = pkgs: pkgs.callPackage ./_package/gh-fork-cleanup.nix {};
in {
  den.aspects.cli.gh = {
    homeManager = {
      config,
      lib,
      host,
      pkgs,
      ...
    }:
      lib.mkMerge [
        {
          programs.gh = {
            enable = true;
            settings = {
              git_protocol = "ssh";
              prompt = "enabled";
            };
            gitCredentialHelper.enable = true;
            extensions = with pkgs; [
              gh-dash
              gh-eco
              gh-stack
              (ghForkCleanup pkgs)
            ];
          };
        }
        (lib.optionalAttrs ((host.hasAspect or (_: false)) den.aspects.platform.impermanence) {
          home.persistence."/persist".directories = [".config/gh"];
        })
      ];
    packages = {pkgs, ...}: {
      gh-fork-cleanup = ghForkCleanup pkgs;
    };
  };
}
