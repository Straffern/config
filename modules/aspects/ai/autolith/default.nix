{den, ...}: {
  # Config is mutable; the binary is installed and self-updated with `nix profile` from the autolith repo.
  den.aspects.ai.autolith = {
    includes = [den.aspects.development.mutable-source den.aspects.security.sops];

    homeManager = {
      config,
      lib,
      pkgs,
      ...
    }: let
      siteDir = "${config.xdg.configHome}/autolith/site";
      env = {
        AUTOLITH_SITE_CONFIG_ROOT = siteDir;
        AUTOLITH_WEB_SEARCH = "disabled";
      };
      providers = lib.filterAttrs (_: p: p.apis.openai-chat != null) config.dotfiles.ai.providers;
      ordinaryProviders = lib.filterAttrs (id: _: id != "cliproxy") providers;
      registration = id: p: ''
        (register-openai-compatible-provider
         :name ${builtins.toJSON id}
         :description ${builtins.toJSON id}
         :endpoint ${builtins.toJSON "${p.apis.openai-chat}/chat/completions"}
         :models-endpoint ${builtins.toJSON "${p.apis.openai-chat}/models"})
      '';
      cliproxy = providers.cliproxy or null;
      cliproxyExtension =
        lib.replaceStrings
        ["@OPENAI_ENDPOINT@" "@ANTHROPIC_ENDPOINT@" "@MODELS_ENDPOINT@"]
        (map builtins.toJSON [
          "${cliproxy.apis.openai-chat}/chat/completions"
          "${cliproxy.apis.anthropic}/v1/messages"
          "${cliproxy.apis.openai-chat}/models"
        ])
        (builtins.readFile ./_config/cliproxy.lisp);
    in {
      home.sessionVariables = env;
      sops.secrets.octen_api_key.sopsFile = ../../../../secrets/shared/octen.yaml;
      # Octen's tools only read the web. :approval :allow lets child agents, which cannot prompt
      # for approval, call them; the default :prompt denies every child call.
      sops.templates."autolith-mcp.sexp" = {
        path = "${config.xdg.configHome}/autolith/mcp.sexp";
        mode = "0600";
        content = ''
          (:version 1 :servers ((:name "octen" :approval :allow :transport (:type :http :url "https://mcp.octen.ai/mcp?octenApiKey=${config.sops.placeholder.octen_api_key}"))))
        '';
      };
      xdg.configFile = {
        "autolith/init.lisp".source = config.lib.mutableSources.source ./_config/init.lisp;
        "autolith/knowledge".source = config.lib.mutableSources.source ./_config/knowledge;
        "autolith/tui.lisp".source = config.lib.mutableSources.source ./_config/tui.lisp;
        "autolith/pstack-models.md".source = config.lib.mutableSources.source ./_config/pstack-models.md;
        "autolith/pstack.lisp".source = config.lib.mutableSources.source ./_config/pstack.lisp;
        # cl-skills rejects skill files that resolve outside their root, so link the root itself.
        "autolith/site/skills".source = config.lib.mutableSources.source ./_config/skills;
        "autolith/providers.lisp".text = ''
          ${lib.optionalString (cliproxy != null) cliproxyExtension}
          ${lib.concatStrings (lib.mapAttrsToList registration ordinaryProviders)}
        '';
      };
      # Autolith keeps each provider's key in its private credential store. `auth <id>` reads the key
      # from stdin when it is not a terminal, so systemd feeds it from the key file (never argv or the
      # environment). sops-nix decrypts in its own user unit, so the key may not exist yet at activation:
      # each oneshot waits for sops-nix and runs only once the key file is present.
      systemd.user.services = lib.mapAttrs' (id: p:
        lib.nameValuePair "autolith-auth-${id}" {
          Unit = {
            Description = "Store the autolith key for provider ${id}";
            After = ["sops-nix.service"];
            Wants = ["sops-nix.service"];
            ConditionPathExists = p.apiKeyFile;
          };
          Service = {
            Type = "oneshot";
            RemainAfterExit = true;
            # Use the self-updating autolith from `nix profile`: ~/.nix-profile, or ~/.local/state/nix/profile
            # with use-xdg-base-directories.
            Environment = "PATH=${config.home.homeDirectory}/.nix-profile/bin:${config.home.homeDirectory}/.local/state/nix/profile/bin";
            ExecStart = "${pkgs.runtimeShell} -c 'exec autolith auth ${id}'";
            StandardInput = "file:${p.apiKeyFile}";
          };
          Install.WantedBy = ["default.target"];
        })
      providers;
    };
  };
}
