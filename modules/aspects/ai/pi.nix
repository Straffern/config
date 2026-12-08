_: {
  den.aspects.ai.pi.homeManager = {
    config,
    inputs',
    lib,
    pkgs,
    ...
  }: {
    # The wrapped pi, read by cli.jj.assistant for jj-revset-ai. Only defined where ai.pi is enabled.
    options.dotfiles.ai.packages.pi = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      description = "The wrapped pi harness.";
    };

    config = {
      dotfiles.ai.packages.pi = import ./_pi-package.nix {inherit inputs' pkgs;};
      home.packages = [config.dotfiles.ai.packages.pi];
    };
  };
}
