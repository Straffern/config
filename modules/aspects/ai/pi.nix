{den, ...}: {
  den.aspects.ai.pi = {
    includes = [den.aspects.cli.jj.assistant den.aspects.cli.ai-shell];
    homeManager = {
      inputs',
      pkgs,
      ...
    }: {
      home.packages = [(import ./_packages.nix {inherit inputs' pkgs;}).pi];
    };
  };
}
