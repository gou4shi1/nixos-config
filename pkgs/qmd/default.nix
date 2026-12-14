# Vendored from upstream flake.nix (github:tobi/qmd, tag v2.9.0).
# Upstream package: https://github.com/tobi/qmd/blob/v2.9.0/flake.nix
# The node_modules hash may need updating after bun/nixpkgs upgrades:
# build once, read the "got: sha256-..." line, and paste it below.
{ lib, stdenv, stdenvNoCC, fetchFromGitHub, makeWrapper
, bun, nodejs, node-gyp, python3, sqlite
, darwin
}:

let
  version = "2.9.0";

  src = fetchFromGitHub {
    owner = "tobi";
    repo = "qmd";
    # tag v2.9.0
    rev = "aa247d0ee2e5dc3b83e1270714c0f06ca94e2514";
    hash = "sha256-EMBy/6UJQhp0C/kTwnxc0eXnb4iDH6TEK/FaZH4fhRU=";
  };

  nodeModulesHashes = {
    x86_64-linux = "sha256-kJxkCAZSLpOnocrhhV+8MK1m+U1WMtp0YGINCgZIts8=";
    aarch64-darwin = "sha256-qQHOGudhNNgQM10JHEWqz8lXG27g7F3bPReLQLpMRK0=";

    # Populate these on first build for additional hosts if/when needed.
    aarch64-linux = lib.fakeHash;
    x86_64-darwin = lib.fakeHash;
  };

  nodeModules = stdenvNoCC.mkDerivation {
    pname = "qmd-node-modules";
    inherit version src;

    impureEnvVars = lib.fetchers.proxyImpureEnvVars ++ [
      "GIT_PROXY_COMMAND"
      "SOCKS_SERVER"
    ];

    nativeBuildInputs = [ bun ];

    dontConfigure = true;

    buildPhase = ''
      export HOME=$(mktemp -d)

      bun install \
        --backend copyfile \
        --frozen-lockfile \
        --ignore-scripts \
        --no-progress \
        --production
    '';

    installPhase = ''
      mkdir -p $out
      cp -R node_modules $out/
    '';

    dontFixup = true;

    outputHash = nodeModulesHashes.${stdenv.hostPlatform.system};
    outputHashAlgo = "sha256";
    outputHashMode = "recursive";
  };
in
stdenv.mkDerivation {
  pname = "qmd";
  inherit version src;

  nativeBuildInputs = [
    bun
    makeWrapper
    nodejs
    node-gyp
    python3 # needed by node-gyp to compile better-sqlite3
  ] ++ lib.optionals stdenv.hostPlatform.isDarwin [
    darwin.cctools # provides libtool needed by node-gyp on macOS
  ];

  buildInputs = [ sqlite ];

  buildPhase = ''
    export HOME=$(mktemp -d)

    cp -R ${nodeModules}/node_modules ./
    chmod -R u+w node_modules

    (cd node_modules/better-sqlite3 && node-gyp rebuild --release)
  '';

  installPhase = ''
    mkdir -p $out/lib/qmd
    mkdir -p $out/bin

    cp -r node_modules $out/lib/qmd/
    cp -r src $out/lib/qmd/
    cp -r skills $out/lib/qmd/
    cp package.json $out/lib/qmd/

    # The wrapper runs `bun src/cli/qmd.ts` directly, so bin/qmd never runs.
    # Mirror upstream's pre-import env (#723): quiet llama/ggml native logs for
    # `qmd mcp` (stdio is JSON-RPC), and disable Metal residency sets on Darwin
    # so ggml's process-static destructor does not dump a stack trace after a
    # successful query (ggml-org/llama.cpp#22593). `--run` fires before bun
    # starts, so the env is in place before the native binding loads. Preserve
    # explicit user values; QMD_METAL_KEEP_RESIDENCY=1 opts back in. Bun already
    # links Nix libc; LD_LIBRARY_PATH only adds sqlite (and glibc on Linux so
    # sqlite finds it).
    makeWrapper ${bun}/bin/bun $out/bin/qmd \
      --add-flags "$out/lib/qmd/src/cli/qmd.ts" \
      --set DYLD_LIBRARY_PATH "${sqlite.out}/lib" \
      --set LD_LIBRARY_PATH "${sqlite.out}/lib${lib.optionalString stdenv.hostPlatform.isLinux ":${stdenv.cc.cc.lib}/lib"}" \
      --run 'if [ "$1" = mcp ]; then export LLAMA_LOG_LEVEL="''${LLAMA_LOG_LEVEL:-error}"; export GGML_LOG_LEVEL="''${GGML_LOG_LEVEL:-error}"; export GGML_BACKEND_SILENT="''${GGML_BACKEND_SILENT:-1}"; fi; if [ "${if stdenv.hostPlatform.isDarwin then "1" else "0"}" = 1 ] && [ "''${QMD_METAL_KEEP_RESIDENCY:-}" != 1 ]; then export GGML_METAL_NO_RESIDENCY="''${GGML_METAL_NO_RESIDENCY:-1}"; fi'
  '';

  meta = with lib; {
    description = "On-device search engine for markdown notes, meeting transcripts, and knowledge bases";
    homepage = "https://github.com/tobi/qmd";
    license = licenses.mit;
    platforms = platforms.unix;
    mainProgram = "qmd";
  };
}
