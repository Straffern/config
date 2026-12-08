{
  inputs',
  pkgs,
}:
(import ./_wrap.nix) {inherit pkgs;} {
  name = "pi";
  pkg = inputs'.llm-agents.packages.pi;
  var = "PI_CODING_AGENT_DIR";
  sub = "pi/agent";
}
