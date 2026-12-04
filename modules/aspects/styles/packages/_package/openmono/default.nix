{
  stdenvNoCC,
  fetchurl,
  unzip,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "openmono";
  version = "1.001";

  # OpenMono, OpenMono Kinky and OpenMono Nerd in every weight, width and slope.
  src = fetchurl {
    url = "https://github.com/anomalyco/openmono/releases/download/v${finalAttrs.version}/OpenMonoAll-${finalAttrs.version}.zip";
    hash = "sha256-lCTswIYVC5q++nyJJ7R08ridjVaFpeBnuJMygJwjDmY=";
  };

  nativeBuildInputs = [unzip];
  sourceRoot = ".";

  installPhase = ''
    find . -name '*.ttf' -exec install -Dm644 -t $out/share/fonts/truetype {} +
  '';
})
