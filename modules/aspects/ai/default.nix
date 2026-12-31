{den, ...}: {
  # AI harness packages come prebuilt from numtide's cache. Following our
  # nixpkgs would change every derivation hash and force source builds, so
  # llm-agents keeps its own nixpkgs pin.
  flake-file.inputs.llm-agents.url = "github:numtide/llm-agents.nix";

  # The default harness set. Each harness is its own aspect so hosts and users can include a subset.
  den.aspects.ai.includes = [
    den.aspects.ai.agents
    den.aspects.ai.claude-code
    den.aspects.ai.codex
    den.aspects.ai.pi
    den.aspects.ai.opencode
    den.aspects.ai.autolith
    den.aspects.ai.omp
  ];
  den.default.includes = [den.aspects.ai];

  # Shared options the harnesses fill in. Declared on every entity rather than inside `ai`, so an
  # entity that excludes `ai` still evaluates the settings other modules write (a proxy client's providers).
  den.default.homeManager = {
    lib,
    pkgs,
    ...
  }: {
    # Wraps a harness so its state lives under XDG (see _wrap.nix).
    config.lib.harness.wrap = import ./_wrap.nix {inherit pkgs;};
    options.dotfiles.ai = {
      # Providers are described by the APIs they serve; each harness maps the flavours it speaks.
      providers = lib.mkOption {
        type = lib.types.lazyAttrsOf (lib.types.submodule {
          options = {
            apiKeyFile = lib.mkOption {
              type = lib.types.str;
              description = "File holding the provider's API key.";
            };
            ownedBy = lib.mkOption {
              type = lib.types.str;
              description = "`owned_by` value of this provider's models in the endpoint's model list.";
            };
            prefix = lib.mkOption {
              type = lib.types.str;
              default = "";
              description = "Prefix the endpoint expects before this provider's model names.";
            };
            apis = {
              openai-chat = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "OpenAI Chat Completions base URL, ending in /v1.";
              };
              openai-responses = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "OpenAI Responses base URL, ending in /v1.";
              };
              anthropic = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "Anthropic Messages base URL, without /v1.";
              };
              gemini = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "Gemini base URL, without /v1beta.";
              };
            };
          };
        });
        default = {};
        description = "Model providers, keyed by id, that the AI harnesses can route to.";
      };
      # Models by omp role name, as `<provider>/<model>` with omp's provider ids. Every harness takes its
      # defaults from here; `codex` is codex's own default, since codex speaks only OpenAI.
      roles = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = {};
        description = "Model for each role, keyed by omp role name.";
      };
      # pstack setting -> the roles behind it, as the lines of pstack-models.md.
      pstack = lib.mkOption {
        type = lib.types.attrsOf (lib.types.listOf lib.types.str);
        default = {};
        description = "Roles behind each pstack model setting.";
      };
      skillRoots = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [];
        description = "Home-relative directories each skill is linked into, one per harness that scans it.";
      };
      pstackFiles = lib.mkOption {
        type = lib.types.attrsOf (lib.types.enum ["roles" "models"]);
        default = {};
        description = "Home-relative pstack-models.md files, rewritten from `pstack` on every switch: `roles` lists omp `@role`s, `models` the model ids behind them.";
      };
      skills = lib.mkOption {
        type = lib.types.attrsOf lib.types.path;
        default = {};
        description = "Skills other aspects add to the shared tree, keyed by skill name. Mutable mode links the checkout tree as it is, so these appear in ~/.agents/skills only in immutable mode; the per-root links, e.g. claude's, carry them in both modes.";
      };
    };
    config.dotfiles.ai = {
      roles = lib.mapAttrs (_: lib.mkDefault) {
        default = "cc/claude-opus-5-6";
        plan = "cc/claude-opus-5-6";
        slow = "cc/claude-opus-5-6";
        task = "cc/claude-sonnet-5-6";
        smol = "go/deepseek-v4.1-flash";
        commit = "cx/gpt-6-luna";
        tiny = "cx/gpt-6-luna";
        advisor = "cx/gpt-6.3-astra";
        vision = "cx/gpt-5.6-sol";
        web = "web/exa";
        pstack_panel_b = "cx/gpt-6.3-astra";
        pstack_panel_c = "cx/gpt-6.2-sol";
        codex = "cx/gpt-6.2-sol";
      };
      pstack = lib.mapAttrs (_: lib.mkDefault) {
        "feature, refactoring" = ["task"];
        bug-fix = ["task"];
        perf-issue = ["task"];
        hillclimb = ["task"];
        "judgment and prose" = ["slow"];
        "arena runners" = ["slow" "pstack_panel_b" "pstack_panel_c"];
        "arena cross-judge pool" = ["advisor" "pstack_panel_b"];
        "swarm workers" = ["default"];
        "interrogate reviewers" = ["slow" "pstack_panel_b" "pstack_panel_c"];
      };
    };
  };
}
