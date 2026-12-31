{den, ...}: {
  # Config is mutable; the binary comes from llm-agents. `nix profile install` a newer upstream
  # autolith to override it while llm-agents lags.
  den.aspects.ai.autolith = {
    includes = [den.aspects.development.mutable-source den.aspects.security.sops];

    homeManager = {
      config,
      inputs',
      lib,
      pkgs,
      ...
    }: let
      siteDir = "${config.xdg.configHome}/autolith/site";
      env = {
        AUTOLITH_SITE_CONFIG_ROOT = siteDir;
        AUTOLITH_WEB_SEARCH = "disabled";
      };
      autolithPkg = config.lib.harness.wrap {
        name = "autolith";
        pkg = inputs'.llm-agents.packages.autolith;
        inherit env;
      };
      # Run the newest autolith: the configured one, or a `nix profile install` override
      # (~/.nix-profile, or ~/.local/state/nix/profile with use-xdg-base-directories).
      authScript = pkgs.writeShellScript "autolith-auth" ''
        export PATH=${lib.makeBinPath [pkgs.coreutils]}
        newest=$(for c in ${autolithPkg}/bin/autolith "$HOME"/.nix-profile/bin/autolith "$HOME"/.local/state/nix/profile/bin/autolith; do
          [ -x "$c" ] || continue
          v=$("$c" --version 2>/dev/null | tail -n1)
          echo "''${v##* } $c"
        done | sort -V | tail -n1 | cut -d' ' -f2-)
        exec "$newest" auth "$1"
      '';
      # Claude goes over Anthropic Messages, which keeps its prompt caching and thinking.
      providers = lib.filterAttrs (_: p: p.apis.anthropic != null || p.apis.openai-chat != null) config.dotfiles.ai.providers;
      registration = id: p: let
        str = builtins.toJSON;
        api =
          if p.apis.anthropic != null
          then {
            protocol = ":anthropic-messages";
            endpoint = "${p.apis.anthropic}/v1/messages";
            models = "${p.apis.anthropic}/v1/models";
          }
          else {
            protocol = ":chat-completions";
            endpoint = "${p.apis.openai-chat}/chat/completions";
            models = "${p.apis.openai-chat}/models";
          };
        # Role models are declared, so they resolve before the first discovery refresh.
        roleModels =
          lib.unique (map (lib.removePrefix "${id}/")
            (lib.filter (lib.hasPrefix "${id}/") (lib.attrValues config.dotfiles.ai.roles)));
      in ''
        (register-gateway-provider ${str id}
         :protocol ${api.protocol}
         :endpoint ${str api.endpoint}
         :models-endpoint ${str api.models}
         :owned-by ${str p.ownedBy}
         :prefix ${str p.prefix}
         :models '(${lib.concatMapStringsSep " " str roleModels}))
      '';
    in {
      home.packages = [autolithPkg];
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
      dotfiles.ai.pstackFiles.".config/autolith/pstack-models.md" = "models";
      xdg.configFile = {
        "autolith/init.lisp".source = config.lib.mutableSources.source ./_config/init.lisp;
        "autolith/knowledge".source = config.lib.mutableSources.source ./_config/knowledge;
        "autolith/tui.lisp".source = config.lib.mutableSources.source ./_config/tui.lisp;
        "autolith/pstack.lisp".source = config.lib.mutableSources.source ./_config/pstack.lisp;
        # cl-skills rejects skill files that resolve outside their root, so link the root itself.
        "autolith/site/skills".source = config.lib.mutableSources.source ./_config/skills;
        "autolith/providers.lisp".text =
          builtins.readFile ./_config/gateway.lisp
          + lib.concatStrings (lib.mapAttrsToList registration providers);
      };
      # Autolith keeps each provider's key in its private credential store. `auth <id>` reads the key
      # from stdin when it is not a terminal, so systemd feeds it from the key file (never argv or the
      # environment). sops-nix decrypts in its own user unit, so the key may not exist yet at activation:
      # each oneshot waits for sops-nix and runs only once the key file is present.
      systemd.user.services =
        lib.mapAttrs' (id: p: {
          name = "autolith-auth-${id}";
          value = {
            Unit = {
              Description = "Store the autolith key for provider ${id}";
              After = ["sops-nix.service"];
              Wants = ["sops-nix.service"];
              ConditionPathExists = p.apiKeyFile;
            };
            Service = {
              Type = "oneshot";
              RemainAfterExit = true;
              ExecStart = "${authScript} ${id}";
              StandardInput = "file:${p.apiKeyFile}";
            };
            Install.WantedBy = ["default.target"];
          };
        })
        providers;
    };
  };
}
