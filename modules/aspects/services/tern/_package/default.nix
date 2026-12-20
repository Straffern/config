{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  makeDesktopItem,
  copyDesktopItems,
  glib,
  glib-networking,
  alsa-lib,
  libGL,
  libpulseaudio,
  libxcb,
  libxkbcommon,
  linux-pam,
  pipewire,
  vulkan-loader,
  wayland,
  webkitgtk_4_1,
}: let
  # Refresh with ./update.sh.
  source = lib.importJSON ./source.json;
in
  stdenv.mkDerivation {
    pname = "tern";
    inherit (source) version;
    src = fetchurl {inherit (source) url sha256;};

    icon = fetchurl {
      url = "https://raw.githubusercontent.com/stencil-hq/tern/v1.0.0/app/tern/assets/icon/png/tern-256.png";
      hash = "sha256-3fF8i/KpGAO5A5gTHZ9SnDK571HKN3h1DVjqThQuLso=";
    };

    nativeBuildInputs = [autoPatchelfHook makeWrapper copyDesktopItems];
    buildInputs = [stdenv.cc.cc.lib];
    # dlopen'd at runtime, not in DT_NEEDED.
    runtimeDependencies = [alsa-lib libGL libpulseaudio libxcb libxkbcommon linux-pam pipewire vulkan-loader wayland webkitgtk_4_1];

    installPhase = ''
      runHook preInstall
      install -Dm755 tern $out/lib/tern/tern
      install -Dm644 $icon $out/share/icons/hicolor/256x256/apps/tern.png
      # gdbus reads the desktop theme; glib-networking gives web panes TLS.
      makeWrapper $out/lib/tern/tern $out/bin/tern \
        --prefix PATH : ${lib.makeBinPath [glib]} \
        --prefix GIO_EXTRA_MODULES : ${glib-networking}/lib/gio/modules
      runHook postInstall
    '';

    desktopItems = [
      (makeDesktopItem {
        name = "tern";
        desktopName = "Tern";
        exec = "tern %F";
        icon = "tern";
        categories = ["System" "TerminalEmulator"];
      })
    ];

    meta = {
      description = "Tern, a multiplexing terminal by Stencil";
      homepage = "https://github.com/stencil-hq/tern";
      license = lib.licenses.mit;
      platforms = ["x86_64-linux"];
      mainProgram = "tern";
      sourceProvenance = [lib.sourceTypes.binaryNativeCode];
    };
  }
