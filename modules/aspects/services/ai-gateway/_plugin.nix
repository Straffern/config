{
  buildGoModule,
  src,
}:
# CLIProxyAPI loads plugins as C shared objects. Built from the pinned source tag by choice (not the release .so zips).
# The module has no dependencies, so there is nothing to vendor.
buildGoModule {
  pname = "cliproxy-antigravity";
  version = "0.10.0";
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
