{
  den,
  inputs,
  ...
}: {
  flake-file.inputs.impermanence = {
    url = "github:nix-community/impermanence";
    inputs = {
      nixpkgs.follows = "nixpkgs";
      home-manager.follows = "home-manager";
    };
  };
  # Every boot starts from an empty Btrfs `root` subvolume. Earlier roots stay in `old_roots/<epoch>` for 30 days.
  den.aspects.platform.impermanence.nixos = {
    config,
    utils,
    ...
  }: let
    root = config.fileSystems."/";
    rootDevice = "${utils.escapeSystemdPath root.device}.device";
  in {
    imports = [inputs.impermanence.nixosModules.impermanence];
    assertions = [
      {
        assertion = root.fsType == "btrfs" && builtins.elem "subvol=root" root.options;
        message = "platform.impermanence needs / on the Btrfs subvolume `root`.";
      }
    ];
    fileSystems."/home".neededForBoot = true;
    fileSystems."/persist".neededForBoot = true;
    environment.persistence."/persist" = {
      directories = ["/var/lib/nixos"];
      files = ["/etc/machine-id"] ++ builtins.concatMap (key: [key.path "${key.path}.pub"]) config.services.openssh.hostKeys;
    };

    boot.initrd.systemd.services.rollback-root = {
      description = "Replace the Btrfs root subvolume with an empty one";
      requires = [rootDevice];
      # A successful resume never returns, so a hibernated system keeps its root.
      after = [rootDevice "systemd-hibernate-resume.service"];
      before = ["sysroot.mount"];
      requiredBy = ["sysroot.mount"];
      unitConfig.DefaultDependencies = false;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        set -euo pipefail
        export PATH="/bin:${config.boot.initrd.systemd.package.util-linux}/bin"

        top=/run/btrfs-top
        mkdir -p "$top"
        mount -t btrfs -o subvolid=5 ${root.device} "$top"
        trap 'umount "$top"' EXIT

        now=$(date +%s)
        mkdir -p "$top/old_roots"
        if [[ -e $top/root ]]; then
          mv -T "$top/root" "$top/old_roots/$now"
        fi
        btrfs subvolume create "$top/root"

        # The new root is ready: a failed prune must not stop the boot.
        shopt -s nullglob
        for old in "$top"/old_roots/*; do
          stamp=''${old##*/}
          # Only names this script writes are pruned.
          [[ $stamp =~ ^[0-9]{1,10}$ ]] || continue
          if (( now - 10#$stamp > 30 * 24 * 60 * 60 )); then
            btrfs subvolume delete --recursive "$old" || echo "could not delete $old" >&2
          fi
        done
      '';
    };
  };
  den.aspects.platform.impermanence.homeManager.home.persistence."/persist" = {
    directories = [];
    files = [];
  };
}
