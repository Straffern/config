{den, ...}: {
  den.aspects.profiles.development-core = {
    includes = [
      den.aspects.development.mutable-source
      den.aspects.development.ai-harness
      den.aspects.development.state
      den.aspects.cli.neovim
      den.aspects.cli.bat
      den.aspects.cli.btop
      den.aspects.cli.direnv
      den.aspects.cli.devenv
      den.aspects.cli.eza
      den.aspects.cli.fzf
      den.aspects.cli.gh
      den.aspects.cli.git
      den.aspects.cli.jj
      den.aspects.cli.hunk
      den.aspects.cli.js
      den.aspects.cli.nix-index
      den.aspects.cli.ssh
      den.aspects.cli.starship
      den.aspects.cli.toolbox
      den.aspects.cli.zoxide
    ];
  };

  den.aspects.profiles.development = {
    includes = [
      den.aspects.profiles.development-core
      # Not in development-core: Palantir uses Rex as its multiplexer.
      den.aspects.cli.tmux
      den.aspects.cli.bottom
      den.aspects.cli.database
      den.aspects.cli.htop
      den.aspects.cli.network-tools
      den.aspects.cli.nix-search-tv
      den.aspects.cli.television
      den.aspects.cli.go-suite
      den.aspects.cli.sourcegraph
      den.aspects.cli.yazi
      den.aspects.cli.snitch
      den.aspects.cli.lazyjournal
    ];
  };
}
