{den, ...}: {
  den.aspects.ai.codex = {
    includes = [den.aspects.development.mutable-source];
    homeManager = {
      config,
      pkgs,
      inputs',
      ...
    }: let
      dir = "${config.xdg.configHome}/codex";
    in {
      home.sessionVariables.CODEX_HOME = dir;
      home.packages = [
        ((import ./_wrap.nix) {inherit pkgs;} {
          name = "codex";
          pkg = inputs'.llm-agents.packages.codex;
          env.CODEX_HOME = dir;
        })
      ];
      xdg.configFile."codex/AGENTS.md".source = config.lib.mutableSources.source ./_data/AGENTS.md;
    };
  };
}
