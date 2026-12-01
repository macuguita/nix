{
  lib,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
  zlib,
  gcc,
  ncurses,
  nix-ld,
}:
let
  inherit (lib.licenses) unfree;
  inherit (lib.sourceTypes) binaryNativeCode;

  isLinux = stdenvNoCC.hostPlatform.isLinux;
  # Platform naming from JetBrains' install.sh:
  # linux-x64, linux-arm64, macos-x64, macos-arm64
  platform =
    "${if isLinux then "linux" else "macos"}-${
      if stdenvNoCC.hostPlatform.isAarch64 then "arm64" else "x64"
    }";

  # One hash per platform; ./update.sh refreshes these automatically.
  hashes = {
    "linux-x64" = "sha256-j+2homiTfmHiwATrAzZ3sMn5mEfX1IPFN4oKI/9H8hU=";
    "linux-arm64" = "sha256-Q49Qd+iICPip/IutipOWuqCRNvnGQoxaoXzSzFje2DI=";
    "macos-x64" = "sha256-tOTS51J8aA6E4MGoFI6ZmRXa3/Fe0zqeGgtbzBrz2D8=";
    "macos-arm64" = "sha256-8WWOWt7TPz8v5Ox6bvVgL2yA4RwRxmzKIHl4ZiEQY1Q=";
  };
in
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "jbcontext";
  version = "0.9.23.1883";

  src = fetchurl {
    url = "https://download.jetbrains.com/jetbrains-context/builds/v${finalAttrs.version}/context-native-${platform}-${finalAttrs.version}";
    hash = hashes.${platform};
  };

  nativeBuildInputs = [ makeWrapper ];
  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 "$src" "$out/opt/jbcontext/jbcontext"
    ${
      if isLinux then ''
        # Linux: the binary is a dynamic glibc GraalVM image (it dlopens
        # sqlite-jdbc/JNA), so on NixOS it needs a real loader via nix-ld.
        makeWrapper "$out/opt/jbcontext/jbcontext" "$out/bin/jbcontext" \
          --set NIX_LD "${nix-ld}/libexec/nix-ld" \
          --set NIX_LD_LIBRARY_PATH "${lib.makeLibraryPath [ zlib gcc.cc.lib ncurses ]}"
      '' else ''
        # macOS: links against system frameworks, works as-is.
        makeWrapper "$out/opt/jbcontext/jbcontext" "$out/bin/jbcontext"
      ''
    }
    runHook postInstall
  '';

  meta = {
    description = "JetBrains Air Context CLI - semantic code indexing for AI agents";
    homepage = "https://www.jetbrains.com/help/air/air-context.html";
    license = unfree;
    sourceProvenance = [ binaryNativeCode ];
    platforms = [
      "x86_64-linux"
      "aarch64-linux"
      "x86_64-darwin"
      "aarch64-darwin"
    ];
  };

  # nix-update convention, same as packages/docker-desktop:
  # Run directly with: ./packages/jbcontext/update.sh
  passthru.updateScript = ./update.sh;
})
