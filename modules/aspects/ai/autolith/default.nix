{den, ...}: {
  # Config is mutable; the binary comes from llm-agents, pinned with the rest of the harnesses.
  den.aspects.ai.autolith = {
    includes = [den.aspects.development.mutable-source den.aspects.security.sops];

    homeManager = {
      config,
      inputs',
      lib,
      pkgs,
      ...
    }: let
      # Terminal clients load only the site layer (not init.lisp), so client UI hooks live under site/.
      siteDir = "${config.xdg.configHome}/autolith/site";
      upstreamAutolith = inputs'.llm-agents.packages.autolith;
      patchedAutolith = upstreamAutolith.override ({pkgs, ...}: {
        pkgs = pkgs // {
          sbcl = pkgs.sbcl // {
            buildASDFSystem = args:
              pkgs.sbcl.buildASDFSystem (args
                // lib.optionalAttrs (args.pname == "autolith") {
                  src = pkgs.applyPatches {
                    name = "autolith-claude-cache-source";
                    inherit (args) src;
                    patches = [./_claude-durable-cache.patch];
                  };
                });
          };
        };
      });
      autolithPkg = (import ../_wrap.nix) {inherit pkgs;} {
        name = "autolith";
        pkg = patchedAutolith;
        env.AUTOLITH_SITE_CONFIG_ROOT = siteDir;
        env.AUTOLITH_WEB_SEARCH = "disabled";
      };
      autolith = "${patchedAutolith}/bin/autolith";
      # Autolith speaks OpenAI Chat Completions to custom providers.
      providers = lib.filterAttrs (_: p: p.apis.openai-chat != null) config.dotfiles.ai.providers;
      registration = id: p: ''
        (register-openai-compatible-provider
         :name ${builtins.toJSON id}
         :description ${builtins.toJSON id}
         :endpoint ${builtins.toJSON "${p.apis.openai-chat}/chat/completions"}
         :models-endpoint ${builtins.toJSON "${p.apis.openai-chat}/models"}${lib.optionalString (id == "cliproxy") "\n :claude-durable-cache-p t"})
      '';
    in {
      home.packages = [autolithPkg];
      sops.secrets.octen_api_key.sopsFile = ../../../../secrets/shared/octen.yaml;
      sops.templates."autolith-mcp.sexp" = {
        path = "${config.xdg.configHome}/autolith/mcp.sexp";
        mode = "0600";
        content = ''
          (:version 1 :servers ((:name "octen" :transport (:type :http :url "https://mcp.octen.ai/mcp?octenApiKey=${config.sops.placeholder.octen_api_key}"))))
        '';
      };
      xdg.configFile = {
        "autolith/init.lisp".source = config.lib.mutableSources.source ./_config/init.lisp;
        "autolith/site/init.lisp".source = config.lib.mutableSources.source ./_config/site/init.lisp;
        "autolith/pstack-models.md".source = config.lib.mutableSources.source ./_config/pstack-models.md;
        "autolith/pstack.lisp".source = config.lib.mutableSources.source ./_config/pstack.lisp;
        "autolith/providers.lisp".text = lib.concatStrings (lib.mapAttrsToList registration providers);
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
            ExecStart = "${autolith} auth ${id}";
            StandardInput = "file:${p.apiKeyFile}";
          };
          Install.WantedBy = ["default.target"];
        })
      providers;
    };
  };
}
