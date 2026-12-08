{den, ...}: {
  den.aspects.ai.opencode.homeManager = {inputs', ...}: {
    home.packages = [inputs'.llm-agents.packages.opencode2];
  };
}
