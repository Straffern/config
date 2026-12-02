{
  # For hosts Alex reaches with `ssh -A`: no local agent, and everything uses ~/.ssh/agent.sock,
  # which sshd points at the newest terminal login's forwarded agent. A forwarded socket dies with
  # its connection; the link lets tmux panes and agents outlive the login they started under.
  # Logins without a terminal, like deploys, leave the link alone.
  den.aspects.cli.ssh-forwarded-agent.homeManager = {lib, ...}: {
    services.ssh-agent.enable = lib.mkForce false;
    home.file.".ssh/rc".text = ''
      if [ -n "$SSH_TTY" ] && [ -S "$SSH_AUTH_SOCK" ]; then ln -sfn "$SSH_AUTH_SOCK" "$HOME/.ssh/agent.sock"; fi
    '';
    programs.zsh.profileExtra = ''export SSH_AUTH_SOCK="$HOME/.ssh/agent.sock"'';
    systemd.user.sessionVariables.SSH_AUTH_SOCK = lib.mkForce "$HOME/.ssh/agent.sock";
  };
}
