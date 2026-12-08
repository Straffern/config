{den, ...}: {
  den.aspects.ai.claude-code.homeManager = {
    config,
    pkgs,
    inputs',
    ...
  }: let
    dir = "${config.xdg.configHome}/claude";
  in {
    home.sessionVariables.CLAUDE_CONFIG_DIR = dir;
    dotfiles.ai.skillRoots = [".config/claude/skills"];
    dotfiles.ai.ruleDirs = [".config/claude/rules"];
    home.packages = [
      ((import ./_wrap.nix) {inherit pkgs;} {
        name = "claude";
        pkg = inputs'.llm-agents.packages.claude-code;
        env.CLAUDE_CONFIG_DIR = dir;
      })
    ];
  };
}
