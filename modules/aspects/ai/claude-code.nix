{den, ...}: {
  den.aspects.ai.claude-code.homeManager = {
    pkgs,
    inputs',
    ...
  }: {
    home.packages = [
      ((import ./_wrap.nix) {inherit pkgs;} {
        name = "claude";
        pkg = inputs'.llm-agents.packages.claude-code;
        var = "CLAUDE_CONFIG_DIR";
        sub = "claude";
      })
    ];
  };
}
