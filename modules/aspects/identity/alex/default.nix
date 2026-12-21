{den, ...}: let
  key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJhTYisdHd7YcoN8MbBduHSnJthNpEvFum2rmLuS4LwV alex@flensborg.dev";
in {
  # alex is the admin: his identity key reads every secret (see tooling/sops-config.nix).
  # His Tailscale login applies on every host that declares an `alex` user.
  den.schema.user = {
    config,
    lib,
    ...
  }: {
    config = lib.mkIf (config.userName == "alex") {
      sopsAdmin = true;
      sopsAdminKeys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJhTYisdHd7YcoN8MbBduHSnJthNpEvFum2rmLuS4LwV"];
      sshKeys = [key];
      tailscale.login = "Straffern@github";
    };
  };

  den.aspects.alex = {
    includes = [
      den.batteries.primary-user
      den.batteries.host-aspects
      (den.batteries.user-shell "zsh")
    ];

    user.openssh.authorizedKeys.keys = [key];

    homeManager = {
      unfree.packages = [
        "goofcord"
        "keymapp"
      ];
      xdg.dataFile."face.icon".source = ./_assets/pfp.jpg;
      xdg.dataFile."sounds/bell.oga".source = ./_assets/fuck.oga;
    };
  };
}
