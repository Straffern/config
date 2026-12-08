{den, ...}: {
  den.aspects.ai.codex = {
    includes = [den.aspects.development.mutable-source];
    homeManager = {
      config,
      pkgs,
      inputs',
      ...
    }: {
      home.packages = [
        ((import ./_wrap.nix) {inherit pkgs;} {
          name = "codex";
          pkg = inputs'.llm-agents.packages.codex;
          var = "CODEX_HOME";
          sub = "codex";
        })
      ];
      xdg.configFile."codex/AGENTS.md".source = config.lib.mutableSources.source ./_data/AGENTS.md;
    };
  };
}
