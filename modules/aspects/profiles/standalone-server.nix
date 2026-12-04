{den, ...}: {
  # Alex's standalone Home Manager for servers whose NixOS config lives elsewhere: the shell and
  # tools of Sonic, without the desktop or AI harness. Homes in modules/entities/homes include it.
  den.aspects.profiles.standalone-server = {
    includes = [
      den.aspects.security.sops
      den.aspects.cli.zsh
      # zsh aliases ls and cat to these and binds fzf's history widget.
      den.aspects.cli.eza
      den.aspects.cli.bat
      den.aspects.cli.fzf
      den.aspects.cli.ssh
      den.aspects.cli.ssh-forwarded-agent
      den.aspects.cli.git
      den.aspects.cli.jj
      den.aspects.cli.gh
      # The rest matches Sonic so a session here feels the same.
      den.aspects.cli.starship
      den.aspects.cli.zoxide
      den.aspects.cli.direnv
      den.aspects.cli.tmux
      den.aspects.cli.television
      den.aspects.development.mutable-source
      den.aspects.cli.neovim
      den.aspects.services.rex-user
    ];

    homeManager = {lib, ...}: {
      # The server's own ~/.ssh/id_ed25519, generated there and never copied off, logs in to GitHub
      # and signs git and jj commits (jj reads git's signingkey), so builds and agents push while
      # Alex is disconnected. Signing reads the private key file because no local agent holds it.
      programs.ssh.settings."github.com" = {
        IdentityFile = lib.mkForce "~/.ssh/id_ed25519";
        # Keep the key out of whichever agent Sonic forwards.
        AddKeysToAgent = lib.mkForce "no";
      };
      programs.git.settings.user.signingkey = lib.mkForce "~/.ssh/id_ed25519";
    };
  };
}
