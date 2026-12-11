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

  den.hosts.x86_64-linux.sonic.users.alex = {
    # Home Manager age key (security/sops.nix), not the host's: sonic's secrets are home-scoped.
    sopsRecipient = "age1yng8uexat0xqyk0u7z0g85jgsta48tx9m87x7vmuq62wawcktpmsxdaxxu";
  };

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
      den.aspects.apps.rex-rune
      # Desktop shell: select exactly one of desktop.noctalia or desktop.dms.
      den.aspects.desktop.noctalia
      # den.aspects.desktop.dms
      den.aspects.desktop.hyprland
      den.aspects.services.tailscale
      den.aspects.services.rex
      den.aspects.network.wireguard
      den.aspects.virtualization.kvm
      den.aspects.hardware.hidraw
      den.aspects.hardware.printing
      den.aspects.hardware.v4l2loopback
      den.aspects.platform.battery
      den.aspects.platform.environment
      den.aspects.platform.boot
      den.aspects.platform.bootvine
    ];
    provides.alex = {
      includes = [
        den.aspects.hardware.amd-monitoring
        den.aspects.cli.alacritty
        den.aspects.cli.ji
        den.aspects.cli.romm-add
        den.aspects.apps.waldl
        den.aspects.apps.voxtype
        den.aspects.apps.clipy
        den.aspects.apps.nwg-displays
        den.aspects.apps.guvcview
        den.aspects.services.ai-gateway.client
      ];
      homeManager = {config, ...}: {
        # Palantir serves the AI gateway; Sonic reaches its loopback port over Tailscale.
        services.loopback-tunnel.host = "palantir";
        programs.zsh.sessionVariables.PATH = "$XDG_BIN_HOME:$HOME/go/bin:$HOME/.npm-global/bin:$PATH:${config.xdg.cacheHome}/.bun/bin";
        programs.ssh.includes = [config.sops.secrets.ssh_config.path];
        sops.secrets.ssh_config.sopsFile = ../../../../secrets/sonic/default.yaml;
        sops.secrets.octen_api_key.sopsFile = ../../../../secrets/sonic/default.yaml;
        sops.templates."autolith-mcp.sexp" = {
          path = "${config.xdg.configHome}/autolith/mcp.sexp";
          mode = "0600";
          content = ''
            (:version 1 :servers ((:name "octen" :transport (:type :http :url "https://mcp.octen.ai/mcp?octenApiKey=${config.sops.placeholder.octen_api_key}"))))
          '';
        };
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
    };
  };
}
