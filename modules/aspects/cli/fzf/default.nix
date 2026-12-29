{den, ...}: {
  den.aspects.cli.fzf.homeManager = {
    programs.fzf = {
      enable = true;
      enableZshIntegration = true;
    };
  };
}
