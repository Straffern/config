{
  den,
  inputs,
  ...
}: let
  port = 8317;
  stateDir = "/var/lib/cliproxyapi";
in {
  flake-file.inputs.cliproxy-antigravity = {
    url = "github:adeebahmad01/cliproxy-antigravity/main";
    flake = false;
  };

  # Served on loopback only; the tunnel carries it to clients. Each upstream is a provider of its own on the
  # clients: `ownedBy` selects its models in /v1/models, `prefix` is what the gateway puts before their names,
  # and flavours are path suffixes under the base URL.
  den.aspects.services.ai-gateway.cliproxy = {
    includes = [den.aspects.services.ai-gateway.server];
    gateway = {
      inherit port;
      upstreams = let
        chat = ownedBy: prefix: {
          inherit ownedBy prefix;
          flavours.openai-chat = "/v1";
        };
      in {
        cc = {
          ownedBy = "anthropic";
          prefix = "";
          flavours.anthropic = "";
        };
        cx = {
          ownedBy = "openai";
          prefix = "";
          flavours = {
            openai-chat = "/v1";
            openai-responses = "/v1";
          };
        };
        agy = chat "google-antigravity-cli" "agy/";
        go = chat "opencode-go" "opencode-go/";
        zen = chat "opencode-zen" "opencode-zen/";
        fw = chat "fireworks" "fireworks/";
      };
    };
  };

  # The CLIProxyAPI backend of the AI gateway (see default.nix). It holds the provider logins, run as the
  # cliproxyapi user, or as services.ai-gateway.loginUser when that is set.
  den.aspects.services.ai-gateway.cliproxy.nixos = {
    config,
    inputs',
    lib,
    pkgs,
    ...
  }: let
    llmAgents = inputs'.llm-agents.packages;
    agy = "${llmAgents.antigravity-cli}/bin/agy";
    plugin = pkgs.callPackage ./_plugin.nix {src = inputs.cliproxy-antigravity;};
    loginUser = config.services.ai-gateway.loginUser;
    shared = loginUser != null;
    unitUser =
      if shared
      then loginUser
      else "cliproxyapi";
    agyHome = config.users.users.${loginUser}.home;
    agyLoginDir = config.home-manager.users.${loginUser}.dotfiles.ai.agy.loginDir;
    agyAccount = pkgs.writeText "cliproxy-agy-account.json" (builtins.toJSON {
      type = "agy";
      label = loginUser;
      disabled = false;
      home = agyHome;
    });
    clientKeys = map (dir: config.sops.placeholder."gateway_client_${dir}") config.services.ai-gateway.clients;
    catalog = builtins.fromJSON (builtins.readFile ./_opencode.json);
    opencode = plan: path: {
      name = "opencode-${plan}";
      prefix = "opencode-${plan}";
      base-url = "https://opencode.ai/inference${path}/openai/v1";
      headers.User-Agent = "CLIProxyAPI/${llmAgents.cli-proxy-api.version}";
      headers.X-OpenCode-Session = "$CPA-SESSION-ID";
      keys = [{api-key = config.sops.placeholder.opencode_api_key;}];
      models = map (name: {inherit name;}) catalog.${plan};
    };
    # Model IDs: https://docs.fireworks.ai/nexus/open-models.md
    fireworks = {
      name = "fireworks";
      prefix = "fireworks";
      base-url = "https://api.fireworks.ai/inference/v1";
      headers.x-session-affinity = "$CPA-SESSION-ID";
      keys = [{api-key = config.sops.placeholder.fireworks_api_key;}];
      models = map (name: {inherit name;}) [
        "auto"
        "deepseek-v4p1-flash"
        "deepseek-v4p1-flash-1017"
        "deepseek-v4p1-flash-1214"
        "deepseek-v4p1-flash-1214-ultrafast"
        "ember-1"
        "glm-5p3"
        "glm-5p3-flash"
        "kimi-k3"
        "kimi-k3p1-pro"
        "minimax-m3"
        "minimax-m3p1-flash"
        "minimax-m4"
        "muse-spark-open"
      ];
    };
    # Stable server id: CLIProxyAPI keys its persisted state by it, so it must not change per deploy.
    serverId = let
      hash = builtins.hashString "sha256" "cliproxy-server:${config.networking.hostName}";
      s = builtins.substring;
    in "${s 0 8 hash}-${s 8 4 hash}-4${s 13 3 hash}-8${s 17 3 hash}-${s 20 12 hash}";
  in {
    config = {
      users.groups.cliproxyapi = lib.mkIf (!shared) {};
      users.users.cliproxyapi = lib.mkIf (!shared) {
        isSystemUser = true;
        group = "cliproxyapi";
        home = stateDir;
        description = "CLIProxyAPI server";
      };

      sops.secrets.opencode_api_key.sopsFile = inputs.self + "/secrets/${config.networking.hostName}/opencode.yaml";
      sops.secrets.fireworks_api_key.sopsFile = inputs.self + "/secrets/${config.networking.hostName}/fireworks.yaml";
      sops.templates."cliproxy-config" = {
        owner = unitUser;
        restartUnits = ["cliproxyapi.service"];
        content = ''
          config-version: 8
          server:
            server-id: "${serverId}"
            host: "127.0.0.1"
            port: ${toString port}
          management:
            allow-remote: false
            secret-key: ""
            disable-control-panel: true
            disable-auto-update-panel: true
          access:
            api-keys: [${lib.concatMapStringsSep ", " (key: "\"${key}\"") clientKeys}]
          # Under the service HOME (stateDir), this is the default auth dir the plugin uses at
          # registration, so accounts_dir signed-in homes are imported on start.
          oauth:
            auth-dir: "${stateDir}/.cli-proxy-api"
            # Hide unused OAuth models from /v1/models; '*' matches any substring.
            excluded-models: ${builtins.toJSON {
            codex = ["codex-auto-review" "gpt-image-*" "gpt-6-sol" "gpt-6-astra" "gpt-6-chat-thinking" "gpt-6.1-*" "gpt-5.6-luna" "gpt-5.6-terra" "gpt-6.2-astra"];
            agy = ["*claude-*" "*default" "*gemini-4-carbon*" "*gemini-4-hydrogen*" "*gemini-pro-orchestrator*" "*gemini-3.8-flash*" "*-low" "*-medium" "*-high" "*-xhigh"];
            claude = ["claude-3-*" "claude-*-4-*" "claude-fable-5" "claude-fable-5-1" "claude-opus-5" "claude-sonnet-5" "claude-sonnet-5-5"];
          }}
          routing:
            strategy: "round-robin"
            force-model-prefix: true
          api-keys:
            openai-compatibility: ${builtins.toJSON [(opencode "go" "/go") (opencode "zen" "") fireworks]}
          plugins:
            enabled: true
            dir: "${plugin}/lib"
            configs:
              cliproxy-antigravity:
                enabled: true
                binary_path: "${agy}"
                workdir: "${stateDir}/antigravity"
                accounts_dir: "${stateDir}/agy-accounts"
                mode: "print"
                sandbox: true
                dangerously_skip_permissions: false
        '';
      };

      systemd.services.cliproxyapi = {
        description = "CLIProxyAPI";
        # Without a client key, api-keys would be empty and the proxy could be used unauthenticated: stay down.
        wantedBy = lib.optional (clientKeys != []) "multi-user.target";
        wants = ["network-online.target"];
        after = ["network-online.target"];
        serviceConfig = {
          User = unitUser;
          Group =
            if shared
            then config.users.users.${loginUser}.group
            else "cliproxyapi";
          # Shared mode's home stands in for agy's HOME: its .gemini is the mount parent of the login bind.
          StateDirectory =
            ["cliproxyapi"]
            ++ lib.optionals shared ["cliproxyapi/home" "cliproxyapi/home/.gemini"];
          StateDirectoryMode =
            if shared
            then "0700"
            else "0755";
          WorkingDirectory = stateDir;
          ExecStartPre =
            [
              "${pkgs.coreutils}/bin/install -d -m 0700 ${stateDir}/.cli-proxy-api ${stateDir}/agy-accounts ${stateDir}/antigravity"
              "${pkgs.coreutils}/bin/install -m 0600 ${config.sops.templates."cliproxy-config".path} ${stateDir}/config.yaml"
            ]
            ++ lib.optionals shared [
              "${pkgs.coreutils}/bin/install -m 0600 ${agyAccount} ${stateDir}/.cli-proxy-api/antigravity-${loginUser}.json"
            ];
          ExecStart = "${llmAgents.cli-proxy-api}/bin/cli-proxy-api --config ${stateDir}/config.yaml";
          Restart = "always";
          RestartSec = 5;
          # Provider logins run as this user with remote prompts driving agy: keep the filesystem closed.
          # Shared mode replaces the home with a persistent state dir and binds only the agy login directory
          # over it, read-write because agy refreshes its token. Other homes stay unreachable through read-only /home.
          ProtectHome =
            if shared
            then "read-only"
            else true;
          BindPaths = lib.optionals shared [
            "${stateDir}/home:${agyHome}"
            "-${agyLoginDir}:${agyHome}/.gemini/antigravity-cli"
          ];
          ProtectSystem = "strict";
          PrivateTmp = true;
        };
      };
    };
  };
}
