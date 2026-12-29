{
  den,
  inputs,
  ...
}: {
  flake-file.inputs.sops-nix = {
    url = "github:mic92/sops-nix";
    inputs.nixpkgs.follows = "nixpkgs";
  };

  den.aspects.security.sops = {
    vmSmoke = [
      {
        name = "sops-identity-absent";
        description = "Home Manager sops-nix stays inert without a VM identity";
        phase = "boot";
        # Hosts without Home Manager (frostmourne) have no home-manager option.
        module = {
          lib,
          options,
          ...
        }: {
          config = lib.optionalAttrs (options ? home-manager) {
            home-manager.sharedModules = [
              {
                systemd.user.services.sops-nix.Unit.ConditionPathExists = lib.mkForce "/run/vm-smoke-sops-identity";
              }
            ];
          };
        };
      }
    ];

    nixos = {
      host,
      lib,
      ...
    }: let
      # Secrets can be decrypted before impermanence mounts the persisted key at /etc/ssh.
      hostKey = lib.optionalString (host.hasAspect den.aspects.platform.impermanence) "/persist" + "/etc/ssh/ssh_host_ed25519_key";
    in {
      imports = [inputs.sops-nix.nixosModules.sops];
      # sshKeyPaths converts the host key to an age1 identity, which cannot open ssh-ed25519
      # stanzas; a host whose recipient is its raw ssh key decrypts with age's native ssh support.
      # When sshKeyFile is set, sops-install-secrets skips the converted sshKeyPaths keys (main.go).
      sops.age.sshKeyPaths = [hostKey];
      sops.age.sshKeyFile = lib.mkIf (lib.hasPrefix "ssh-ed25519 " (host.sopsRecipient or "")) hostKey;
    };

    homeManager = {
      config,
      lib,
      host,
      pkgs,
      ...
    }: {
      imports =
        [inputs.sops-nix.homeManagerModules.sops]
        # Several aspects include this one; the key keeps a single copy of the list entry.
        ++ lib.optional (host.hasAspect den.aspects.platform.impermanence) {
          key = "sops-persistence";
          home.persistence."/persist".directories = [".config/sops"];
        };
      home.packages = [pkgs.sops];
      home.sessionVariables.SOPS_AGE_KEY_CMD = lib.getExe (pkgs.writeShellApplication {
        name = "sops-ssh-age-key";
        runtimeInputs = [pkgs.ssh-to-age];
        text = ''
          key="$HOME/.ssh/id_ed25519"
          [[ -f "$key" && -f "$key.pub" ]] || exit 0
          recipient=$(ssh-to-age -i "$key.pub")
          [[ "''${SOPS_AGE_RECIPIENT:-}" == "$recipient" ]] || exit 0

          # ssh-to-age errors can contain the private key.
          if ssh-to-age -private-key -i "$key" 2>/dev/null; then
            exit 0
          fi

          IFS= read -r -s -p "SOPS SSH key passphrase: " SSH_TO_AGE_PASSPHRASE </dev/tty 2>/dev/tty
          printf '\n' >/dev/tty
          export SSH_TO_AGE_PASSPHRASE
          ssh-to-age -private-key -i "$key" 2>/dev/null
        '';
      });

      sops.age = {
        generateKey = true;
        keyFile = "${config.home.homeDirectory}/.config/sops/age/home-manager.txt";
      };
    };
  };
}
