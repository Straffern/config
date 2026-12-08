_: {
  # AI harness packages come prebuilt from numtide's cache. Following our
  # nixpkgs would change every derivation hash and force source builds, so
  # llm-agents keeps its own nixpkgs pin.
  flake-file.inputs.llm-agents.url = "github:numtide/llm-agents.nix";
}
