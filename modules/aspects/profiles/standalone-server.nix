{
  den,
  inputs,
  config,
  ...
}: let
  inherit (config.repository) flake;
in {
  # Alex's standalone Home Manager for servers whose NixOS config lives elsewhere: the shell and
  # tools of Sonic, without the desktop. AI harnesses arrive through den.default (aspects/ai).
  # Homes in modules/entities/homes include it.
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
      den.aspects.cli.ji
      den.aspects.cli.gh
      # The rest matches Sonic so a session here feels the same.
      den.aspects.cli.starship
      den.aspects.cli.zoxide
      den.aspects.cli.direnv
      den.aspects.cli.television
      den.aspects.development.mutable-source
      den.aspects.cli.neovim
      den.aspects.services.rex
      den.aspects.services.tern.remote
      den.aspects.services.ai-gateway.client
    ];

    homeManager = {
      config,
      lib,
      pkgs,
      ...
    }: {
      # Keep the home-manager CLI on PATH and aligned with this flake after the first bootstrap.
      programs.home-manager.enable = true;

      # The login shell here is bash, and changing it needs root. Bash hands interactive sessions
      # (ssh, Rex terminals) to zsh, where ji, direnv and the rest of the shell config live.
      # HM now owns ~/.profile and ~/.bashrc, so it also sources a single-user Nix install.
      programs.bash = {
        enable = true;
        profileExtra = ''
          [ -e "$HOME/.nix-profile/etc/profile.d/nix.sh" ] && . "$HOME/.nix-profile/etc/profile.d/nix.sh"
        '';
        initExtra = ''
          # Not for `bash -ic CMD`, which would lose CMD.
          if [[ $- == *i* && -z ''${BASH_EXECUTION_STRING-} && -z ''${NO_ZSH-} ]]; then
            SHELL=${lib.getExe config.programs.zsh.package} exec ${lib.getExe config.programs.zsh.package} -l
          fi
        '';
      };

      # Daily switch from the published flake; no local clone needed. Without `#name`,
      # home-manager picks `$USER@$(hostname)`, else `$USER`.
      systemd.user.services.home-manager-auto-upgrade = {
        Unit = {
          Description = "Switch Home Manager to ${flake}";
          # A switch must not restart the service running it.
          X-SwitchMethod = "keep-old";
        };
        Service = {
          Type = "oneshot";
          # User services get a minimal PATH; home-manager calls nix, nix fetches with git, and git's
          # insteadOf rewrites GitHub https URLs (rex's private fetchGit inputs) to SSH.
          Environment = "PATH=${lib.makeBinPath [pkgs.nix pkgs.git pkgs.openssh]}";
          # --refresh skips Nix's cached resolution of the branch. -b renames a pre-existing file
          # at a newly managed path to <file>.hm-backup; without it one such file fails every run.
          ExecStart = "${lib.getExe config.programs.home-manager.package} switch --refresh -b hm-backup --flake ${flake}";
        };
      };
      systemd.user.timers.home-manager-auto-upgrade = {
        Timer = {
          OnCalendar = "daily";
          Persistent = true;
          RandomizedDelaySec = "1h";
        };
        Install.WantedBy = ["timers.target"];
      };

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
        secrets.gh_token.sopsFile = inputs.self + "/secrets/shared/standalone-server.yaml";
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
