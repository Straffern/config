{
  config,
  den,
  inputs,
  lib,
  ...
}: let
  enabledHosts =
    lib.concatMapAttrs (
      _system: hosts: lib.filterAttrs (_: host: host.class == "nixos" && host.deployment.enable) hosts
    )
    config.den.hosts;

  mkNode = name: host: let
    inherit (host) deployment;
    inherit (host) system;
  in
    {
      hostname = host.hostName;
      inherit (deployment) sshUser;
      profiles.system = {
        path = inputs.deploy-rs.lib.${system}.activate.nixos config.flake.nixosConfigurations.${name};
        user = "root";
      };
    }
    // lib.optionalAttrs (deployment.activationTimeout != null) {
      inherit (deployment) activationTimeout;
    }
    // lib.optionalAttrs (deployment.confirmTimeout != null) {
      inherit (deployment) confirmTimeout;
    };

  # Build on the target: deploy-rs then copies only derivations, which an untrusted
  # sshUser may add; pushing locally built closures needs Nix trust there.
  deploy.remoteBuild = true;
  # deploy-rs opens several ssh sessions, two at once; one short-lived shared connection
  # keeps that to a single server-key passphrase prompt.
  deploy.sshOpts = ["-o" "ControlMaster=auto" "-o" "ControlPath=~/.ssh/cm-%C" "-o" "ControlPersist=60"];
  deploy.nodes =
    lib.mapAttrs mkNode enabledHosts
    // {
      # Standalone home on external host: `deploy .#gronkilous` == `home-manager switch -b backup`.
      gronkilous = {
        hostname = "gronkilous";
        sshUser = "alex";
        user = "alex";
        profiles.home.path =
          inputs.deploy-rs.lib.x86_64-linux.activate.custom
          config.flake.homeConfigurations."alex@gronkilous".activationPackage
          "HOME_MANAGER_BACKUP_EXT=backup $PROFILE/activate";
      };
    };
in {
  config = {
    den.schema.host = {lib, ...}: {
      options.deployment = {
        enable = lib.mkEnableOption "deploy-rs node";
        sshUser = lib.mkOption {type = lib.types.str;};
        activationTimeout = lib.mkOption {
          type = lib.types.nullOr lib.types.int;
          default = null;
        };
        confirmTimeout = lib.mkOption {
          type = lib.types.nullOr lib.types.int;
          default = null;
        };
      };
    };

    flake.deploy = deploy;

    flake-file.inputs.deploy-rs = {
      url = "github:serokell/deploy-rs";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
}
