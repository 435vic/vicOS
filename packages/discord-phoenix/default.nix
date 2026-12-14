{
  lib,
  stdenv,
  fetchurl,
  fetchFromGitHub,
  nodejs_24,
  autoPatchelfHook,
  addDriverRunpath,
  makeWrapper,
  makeDesktopItem,
  copyDesktopItems,
  alsa-lib,
  at-spi2-atk,
  at-spi2-core,
  cairo,
  cups,
  curl,
  dbus,
  expat,
  fontconfig,
  freetype,
  glib,
  libdrm,
  libgbm,
  libglvnd,
  libpulseaudio,
  libsecret,
  libva,
  libx11,
  libxcb,
  libxcomposite,
  libxcursor,
  libxdamage,
  libxext,
  libxfixes,
  libxi,
  libxkbcommon,
  libxrandr,
  nspr,
  nss,
  pango,
  pipewire,
  systemd,
  vulkan-loader,
  wayland,
  xdg-utils,
}:

let
  sources = lib.importJSON ./sources.json;

  pname = "discord-phoenix";
  version = sources.version;

  src = fetchurl {
    url = "https://development.dl2.discordapp.net/distro/phoenix/development/linux/x64/${version}/full.distro";
    hash = sources.hash;
  };

  patcherSrc = fetchFromGitHub {
    owner = "Vendicated";
    repo = "DiscordPhoenixPatcher";
    rev = sources.patcher.rev;
    hash = sources.patcher.hash;
  };

  # Libraries directly linked (DT_NEEDED) by DiscordDevelopment, helpers, and libcef.so
  buildInputs = [
    stdenv.cc.cc.lib
    alsa-lib
    at-spi2-atk
    at-spi2-core
    cairo
    cups
    dbus
    expat
    glib
    libgbm
    libpulseaudio
    libx11
    libxcb
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxkbcommon
    libxrandr
    nspr
    nss
    pango
    systemd
  ];

  # Additional libraries loaded at runtime via dlopen (Wayland, Vulkan, VA-API, OpenGL, PipeWire, etc.)
  runtimeLibs = buildInputs ++ [
    curl
    fontconfig
    freetype
    libdrm
    libglvnd
    libsecret
    libva
    libxcursor
    libxi
    pipewire
    vulkan-loader
    wayland
  ];
in
stdenv.mkDerivation {
  inherit
    pname
    version
    src
    buildInputs
    ;

  dontUnpack = true;
  dontConfigure = true;
  dontStrip = true;

  nativeBuildInputs = [
    nodejs_24
    autoPatchelfHook
    addDriverRunpath
    makeWrapper
    copyDesktopItems
  ];

  # Preserve $ORIGIN-relative lookups (e.g. $ORIGIN/../lib/discord-phoenix and libcef's $ORIGIN)
  # while ensuring dlopen'd libraries are also resolvable via RUNPATH.
  appendRunpaths = [
    "${lib.makeLibraryPath runtimeLibs}"
  ];

  desktopItems = [
    (makeDesktopItem {
      name = "com.discord.libdiscord";
      desktopName = "Discord Phoenix";
      genericName = "Internet Messenger";
      comment = "Discord Phoenix (Rust native client)";
      exec = "discord-phoenix %U";
      icon = "com.discord.libdiscord";
      startupWMClass = "com.discord.libdiscord";
      categories = [
        "Network"
        "InstantMessaging"
      ];
      mimeTypes = [
        "x-scheme-handler/discord"
      ];
      startupNotify = true;
      terminal = false;
    })
  ];

  buildPhase = ''
    runHook preBuild
    node "${patcherSrc}/scripts/patchDesktop.ts" \
      --input "$src" \
      --platform linux \
      --architecture x64 \
      --output patched
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    if [ -f patched/bin/DiscordDevelopment ]; then
      binName="DiscordDevelopment"
    elif [ -f patched/bin/discord-phoenix ]; then
      binName="discord-phoenix"
    else
      echo "Could not find Discord Phoenix binary in patched/bin" >&2
      ls -la patched/bin >&2
      exit 1
    fi

    # Keep the exact bin + lib/discord-phoenix relative layout so
    # $ORIGIN/../lib/discord-phoenix and helper lookups resolve properly.
    mkdir -p "$out/libexec/discord-phoenix/bin" \
             "$out/libexec/discord-phoenix/lib" \
             "$out/bin" \
             "$out/share"

    cp -a "patched/bin/$binName" "$out/libexec/discord-phoenix/bin/$binName"
    cp -a patched/lib/discord-phoenix "$out/libexec/discord-phoenix/lib/discord-phoenix"
    if [ -f patched/discord-packaging.json ]; then
      cp -a patched/discord-packaging.json "$out/libexec/discord-phoenix/discord-packaging.json"
    fi
    chmod -R u+w "$out/libexec/discord-phoenix"

    if [ -d patched/share/icons ]; then
      cp -r patched/share/icons "$out/share/icons"
    fi

    makeWrapper "$out/libexec/discord-phoenix/bin/$binName" "$out/bin/discord-phoenix" \
      --prefix PATH : "${lib.makeBinPath [ xdg-utils ]}"

    runHook postInstall
  '';

  preFixup = ''
    # discord-openh264-helper dlopens an embedded libopenh264.so from a memfd
    # which depends on libstdc++.so.6; pre-linking it ensures it's already loaded.
    if [ -f "$out/libexec/discord-phoenix/lib/discord-phoenix/discord-openh264-helper" ]; then
      patchelf --add-needed libstdc++.so.6 "$out/libexec/discord-phoenix/lib/discord-phoenix/discord-openh264-helper"
    fi
  '';

  postFixup = ''
    # Add /run/opengl-driver/lib to RUNPATH for GPU/Vulkan/VA-API/CUDA drivers on NixOS
    for bin in \
      "$out/libexec/discord-phoenix/bin"/* \
      "$out/libexec/discord-phoenix/lib/discord-phoenix/discord_media" \
      "$out/libexec/discord-phoenix/lib/discord-phoenix/video-codec-probe" \
      "$out/libexec/discord-phoenix/lib/discord-phoenix/modules/discord_cef-0/discord_cef/libcef.so"; do
      if [ -f "$bin" ]; then
        addDriverRunpath "$bin"
      fi
    done
  '';

  meta = {
    description = "Discord Phoenix (Rust native client) patched with DiscordPhoenixPatcher";
    homepage = "https://discord-phoenix-patcher.vendicated.workers.dev/";
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "discord-phoenix";
  };
}
