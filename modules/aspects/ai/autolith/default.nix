{den, ...}: {
  # Config is mutable; the binary comes from llm-agents, pinned with the rest of the harnesses.
  den.aspects.ai.autolith = {
    includes = [den.aspects.development.mutable-source];

    homeManager = {
      config,
      inputs',
      ...
    }: {
      home.packages = [inputs'.llm-agents.packages.autolith];
      xdg.configFile."autolith/init.lisp".source = config.lib.mutableSources.source ./_config/init.lisp;
      xdg.configFile."autolith/pstack-models.md".source = config.lib.mutableSources.source ./_config/pstack-models.md;
      xdg.configFile."autolith/pstack.lisp".source = config.lib.mutableSources.source ./_config/pstack.lisp;
    };
  };
}
