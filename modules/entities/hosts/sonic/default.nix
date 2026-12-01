{
  den,
  inputs,
  ...
}: {
  flake-file.inputs = {
    nixos-hardware.url = "github:nixos/nixos-hardware";
    nixos-facter-modules.url = "github:numtide/nixos-facter-modules";
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  den.hosts.x86_64-linux.sonic.users.alex = {};

  den.hosts.x86_64-linux.sonic = {
    deployment = {
      enable = true;
      sshUser = "alex";
    };

    vmSmoke = {
      waitForUnit = "graphical.target";
      loginUser = "alex";
      sessionCommand = "niri-session";
      memorySize = 4096;
      cores = 4;
      diskSize = 16384;
      graphics = true;
      overrides = [
        {
          reason = "The VM uses deterministic 2D virtio-gpu instead of Sonic's physical AMD GPU";
          module = _: {
            environment.sessionVariables.QT_QUICK_BACKEND = "software";
            virtualisation.qemu.options = [
              "-vga none"
              "-device virtio-gpu-pci"
            ];
          };
        }
      ];
    };
  };

  den.aspects.sonic = {
    includes = [
      den.aspects.profiles.desktop
      den.aspects.profiles.development
      den.aspects.virtualization.podman
      den.aspects.apps.desktop-utilities
      den.aspects.gaming.niri-session
      den.aspects.gaming.amd-graphics
      den.aspects.apps.discord
      den.aspects.apps.helium
      den.aspects.cli.chrome-devtools
      den.aspects.apps.slack
      den.aspects.apps.shotwell
      # Desktop shell: select exactly one of desktop.noctalia or desktop.dms.
      den.aspects.desktop.noctalia
      # den.aspects.desktop.dms
      den.aspects.desktop.hyprland
      den.aspects.services.tailscale
      den.aspects.services.rex
      den.aspects.services.omniroute
      den.aspects.services.agent-host
      den.aspects.services.orb
      den.aspects.network.wireguard
      den.aspects.virtualization.kvm
      den.aspects.hardware.hidraw
      den.aspects.hardware.printing
      den.aspects.hardware.v4l2loopback
      den.aspects.platform.battery
      den.aspects.platform.environment
      den.aspects.platform.boot
    ];
    provides.alex = {
      includes = [
        den.aspects.hardware.amd-monitoring
        den.aspects.cli.alacritty
        den.aspects.cli.autolith
        den.aspects.cli.pi
        den.aspects.cli.ji
        den.aspects.cli.romm-add
        den.aspects.cli.ai-shell
        den.aspects.apps.waldl
        den.aspects.apps.voxtype
        den.aspects.apps.clipy
        den.aspects.apps.nwg-displays
        den.aspects.apps.guvcview
      ];
      homeManager = {config, ...}: {
        programs.zsh.sessionVariables.PATH = "$XDG_BIN_HOME:$HOME/go/bin:$HOME/.npm-global/bin:$PATH:$XDG_CACHE_HOME/.bun/bin";
        programs.ssh.includes = [config.sops.secrets.ssh_config.path];
        sops.secrets.ssh_config.sopsFile = ../../../../secrets/homes/sonic.yaml;
        # Read by ~/.omp/agent/extensions/octen-web-search.ts (user-managed omp).
        sops.secrets.octen_api_key.sopsFile = ../../../../secrets/homes/sonic.yaml;
        # Rootless podman; the rootful Docker-API socket is not enabled on sonic.
        home.sessionVariables.DOCKER_HOST = "unix://$XDG_RUNTIME_DIR/podman/podman.sock";
      };
    };

    nixos = {pkgs, ...}: {
      # Mutable Tern in ~/.local/share/tern (self-updates; Nix module cli.tern unused):
      # libs it dlopens via nix-ld, gdbus for theme detection, glib-networking
      # (GIO_EXTRA_MODULES) for TLS in its WebKit web panes.
      programs.nix-ld.libraries = with pkgs; [libGL libxkbcommon linux-pam vulkan-loader wayland webkitgtk_4_1];
      services.gnome.glib-networking.enable = true;
      environment.systemPackages = [pkgs.glib];
      # Official AppImages (T3 Code desktop) self-update and register t3code:// to run themselves.
      programs.appimage = {
        enable = true;
        binfmt = true;
      };

      # hardware.printers = {
      #   ensurePrinters = [
      #     {
      #       name = "Canon-TS3300-series";
      #       description = "Canon TS3300 series";
      #       location = "home";
      #       deviceUri = "ipp://33A649000000.local:631/ipp/print";
      #       model = "everywhere";
      #       ppdOptions.PageSize = "A4";
      #     }
      #   ];
      #   ensureDefaultPrinter = "Canon-TS3300-series";
      # };

      home-manager = {
        useUserPackages = true;
        backupFileExtension = "pre-home-manager";
        overwriteBackup = true;
      };
      imports = [
        inputs.disko.nixosModules.disko
        ./_/hardware-configuration.nix
        ./_/disko.nix
        ./_/nixos.nix
        inputs.nixos-hardware.nixosModules.framework-13-7040-amd
        inputs.nixos-facter-modules.nixosModules.facter
        {config.facter.reportPath = ./_/facter.json;}
      ];
      system.stateVersion = "26.05";
      services.agentHost = {
        enable = true;
        profile = "workstation";
        users = ["alex"];
        cacheReclaim.roots = [
          "/var/lib/agent-host/workspaces"
          "/home/alex/.t3/worktrees"
          "/home/alex/.local/share/omp/wt"
        ];
        workspaces.sandbox = {
          subnetIndex = 1;
          networkMode = "nat";
          hostOwner = "alex";
        };
      };
      # Set true when you want the Orb Linux desktop client (builds Lean 4 + WebKit/GTK UI from source).
      services.orb.desktop.enable = false;
    };
  };
}
