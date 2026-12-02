{den, ...}: {
  den.aspects.cli.zoxide.homeManager = {
    lib,
    host,
    ...
  }:
    lib.mkMerge [
      {
        programs.zoxide = {
          enable = true;
          enableZshIntegration = true;
        };
      }
      (lib.optionalAttrs ((host.hasAspect or (_: false)) den.aspects.platform.impermanence) {
        home.persistence."/persist".directories = [".local/share/zoxide"];
      })
    ];
}
