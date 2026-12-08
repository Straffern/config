{den, ...}: {
  den.aspects.ai.instructions = {
    includes = [den.aspects.development.mutable-source];
    homeManager = {config, ...}: {
      home.file.".agents/AGENTS.md".source = config.lib.mutableSources.source ./_data/AGENTS.md;
    };
  };
}
