{
  den,
  inputs,
  ...
}: {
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
      den.aspects.cli.television
      den.aspects.development.mutable-source
      den.aspects.cli.neovim
      den.aspects.services.rex-user
    ];

    homeManager = {
      config,
      lib,
      ...
    }: {
      # Keep the home-manager CLI on PATH and aligned with this flake after the first bootstrap.
      programs.home-manager.enable = true;

      # The server's own ~/.ssh/id_ed25519, generated there and never copied off, logs in to GitHub,
      # signs git and jj commits (jj reads git's signingkey), and decrypts SOPS home secrets directly
      # via age's native SSH key support (no ssh-to-age conversion or separate age key).
      programs.ssh.settings."github.com" = {
        IdentityFile = lib.mkForce "~/.ssh/id_ed25519";
        # Keep the key out of whichever agent Sonic forwards.
        AddKeysToAgent = lib.mkForce "no";
      };
      programs.git.settings.user.signingkey = lib.mkForce "~/.ssh/id_ed25519";

      sops = {
        age = {
          keyFile = lib.mkForce null;
          generateKey = lib.mkForce false;
          sshKeyFile = "${config.home.homeDirectory}/.ssh/id_ed25519";
        };
        secrets.gh_token.sopsFile = inputs.self + "/secrets/homes/standalone-server.yaml";
        templates."gh-hosts.yml" = {
          path = "${config.xdg.configHome}/gh/hosts.yml";
          mode = "0600";
          content = ''
            github.com:
              user: Straffern
              oauth_token: ${config.sops.placeholder.gh_token}
              git_protocol: ssh
          '';
        };
      };
    };
  };
}
