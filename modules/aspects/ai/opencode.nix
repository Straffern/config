{den, ...}: {
  den.aspects.ai.opencode.homeManager = {
    inputs',
    lib,
    ...
  }: let
    opencode = inputs'.llm-agents.packages.opencode2;
  in {
    home.packages = [opencode];
    # `serve --service` registers as opencode's background server, which the TUI and
    # `opencode2 service status` find; systemd keeps it running instead of the first TUI.
    systemd.user.services.opencode2 = {
      Unit.Description = "OpenCode 2 background server";
      Service = {
        ExecStart = "${lib.getExe opencode} serve --service";
        Restart = "on-failure";
      };
      Install.WantedBy = ["default.target"];
    };
  };
}
