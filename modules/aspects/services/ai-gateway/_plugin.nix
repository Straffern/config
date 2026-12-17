{
  buildGoModule,
  src,
}:
# CLIProxyAPI loads plugins as C shared objects.
# The module has no dependencies, so there is nothing to vendor.
buildGoModule {
  pname = "cliproxy-antigravity";
  version = "unstable-${src.shortRev}";
  inherit src;
  vendorHash = null;
  env.CGO_ENABLED = "1";
  buildPhase = ''
    runHook preBuild
    go build -buildmode=c-shared -o cliproxy-antigravity.so .
    runHook postBuild
  '';
  doCheck = false;
  installPhase = ''
    runHook preInstall
    install -Dm644 cliproxy-antigravity.so $out/lib/cliproxy-antigravity.so
    runHook postInstall
  '';
}
