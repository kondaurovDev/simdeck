# Releasing

A tag `v<version>` on `main` releases (`.github/workflows/release.yml`):

1. the version is stamped into `Sources/simdeck/Version.swift`;
2. the universal binary (arm64 + x86_64) is built and the tests run;
3. `simdeck-<version>-macos.tar.gz` (the binary, license, readme) becomes a GitHub
   release;
4. `npm/build.mjs` assembles the npm package — a Node launcher with the binary
   beside it, `"os": ["darwin"]` — and publishes it as `simdeck`;
5. `packaging/homebrew/simdeck.rb` is filled with the version and the tarball's
   SHA-256 and pushed to `kondaurovDev/homebrew-tap` as `Formula/simdeck.rb`.

Secrets the repository needs: `NPM_TOKEN` (publish rights on `simdeck`) and
`HOMEBREW_TAP_TOKEN` (push to the tap). `install.sh` takes the latest release
into `~/.local/bin` (`SIMDECK_INSTALL_DIR` moves it).

CI (`build.yml`) builds and tests on every push. It cannot drive a simulator of
the Xcode simdeck is checked on — GitHub's macOS images lag Xcode betas — so a
release is first checked by hand on the newest Xcode: `simdeck tree`, `tap`,
`type`, `web start`.

The binary is not notarized: Homebrew and npm install it without a quarantine
flag; a tarball downloaded in a browser needs `xattr -d com.apple.quarantine`.
