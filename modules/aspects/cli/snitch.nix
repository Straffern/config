{den, ...}: {
  den.aspects.cli.snitch.homeManager = {inputs', ...}: {
    home.packages = [inputs'.unstable.legacyPackages.snitch];
  };
}
