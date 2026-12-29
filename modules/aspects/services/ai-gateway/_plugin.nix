{
  buildGoModule,
  src,
}:
# CLIProxyAPI loads plugins as C shared objects.
buildGoModule {
  pname = "cliproxy-antigravity";
  version = "unstable-${src.shortRev}";
  inherit src;
  vendorHash = "sha256-k8jFpsYhIGF14JPQ7Q9sKdk7t1p4d/x/LPeOWbvSpM8=";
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
