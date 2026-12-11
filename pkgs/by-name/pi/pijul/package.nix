{
  lib,
  stdenv,
  fetchCrate,
  rustPlatform,
  installShellFiles,
  pkg-config,
  aws-lc,
  dbus,
  libsodium,
  openssl,
  xxhash,
  nix-update-script,
  gitImportSupport ? true,
  libgit2 ? null,
}:

rustPlatform.buildRustPackage (finalAttrs: {
  __structuredAttrs = true;

  pname = "pijul";
  version = "1.0.0-beta.26";

  src = fetchCrate {
    inherit (finalAttrs) version pname;
    hash = "sha256-VNmIja07dgfMgB7g8XxugEv8LrsnXNyMCJpfFoijhKY=";
  };

  cargoHash = "sha256-megrqOo2vHUVIv0JtoE3VGwtUMk6oMKbgGoFP0Oswa0=";

  # Enable P-256 (ecdsa-sha2-nistp256) SSH key support.
  #
  # thrussh & thrussh-keys gate this behind the `p256` feature. Nothing in
  # Pijul’s dependency chain enables it. The vendored thrussh-keys 0.44.0
  # p256 impl uses rand 0.9 OsRng, but p256 0.13 (rand_core 0.6) expects
  # rand_core 0.6 OsRng; patch it.
  #
  # TODO: drop when pijul/thrussh-keys enable p256 upstream.
  cargoPatches = [
    ./enable-p256-ssh-keys.patch
  ];

  postPatch = ''
    cargoDepsCopy="$(realpath "../$(stripHash "$cargoDeps")")"
    substituteInPlace "$cargoDepsCopy"/source-registry-0/thrussh-keys-0.44.0/src/key.rs \
      --replace-fail \
        '&mut rand::rngs::OsRng::default(),' \
        '&mut p256::elliptic_curve::rand_core::OsRng,'
  '';

  outputs = [
    "out"
  ]
  ++ lib.optional (stdenv.buildPlatform.canExecute stdenv.hostPlatform) "man";

  # Tests require a TTY, which the Nix sandbox does not provide.
  doCheck = false;
  nativeBuildInputs = [
    installShellFiles
    pkg-config
  ];
  buildInputs = [
    aws-lc
    dbus
    openssl
    libsodium
    xxhash
  ]
  ++ (lib.optionals gitImportSupport [ libgit2 ]);

  buildFeatures = lib.optional gitImportSupport "git";

  postInstall = lib.optionalString (stdenv.buildPlatform.canExecute stdenv.hostPlatform) /* bash */ ''
    manpages=$(mktemp -d)
    $out/bin/pijul docgen man "$manpages"
    installManPage "$manpages"/*.1

    installShellCompletion --cmd pijul \
      --bash <($out/bin/pijul completion bash) \
      --fish <($out/bin/pijul completion fish) \
      --zsh <($out/bin/pijul completion zsh)
  '';

  passthru.updateScript = nix-update-script {
    extraArgs = [ "--version=unstable" ];
  };

  meta = {
    description = "Distributed version control system";
    homepage = "https://pijul.org";
    license = lib.licenses.gpl2Plus;
    maintainers = with lib.maintainers; [
      gal_bolle
      dywedir
      fabianhjr
    ];
    mainProgram = "pijul";
  };
})
