# Releasing

A tag `v<version>` on `main` releases (`.github/workflows/release.yml`):

1. the version is stamped into `Sources/simdeck/Version.swift`;
2. the binary is built for Apple silicon (arm64) with the newest Xcode on the image,
   and the tests run;
3. `simdeck-<version>-macos-arm64.tar.gz` (the binary, license, readme) becomes a GitHub
   release;
4. `npm/build.mjs` assembles the npm package — a Node launcher with the binary
   beside it, `"os": ["darwin"]`, `"cpu": ["arm64"]` — and publishes it as `simdeck-cli` (`simdeck` on npm is NativeScript's; the command is still `simdeck`);
5. `packaging/homebrew/simdeck.rb` is filled with the version and the tarball's
   SHA-256 and pushed to `kondaurovDev/homebrew-tap` as `Formula/simdeck.rb`.

npm needs no secret: `simdeck-cli` trusts this workflow (npm trusted publishing over
OIDC, set on npmjs.com under the package's Settings → Trusted Publisher, or
`npm trust github simdeck-cli --file release.yml --repo kondaurovDev/simdeck`;
`npm trust list simdeck-cli` shows it). The trusted publisher must allow `npm publish`
— new ones allow only `npm stage` — its fields are exact and case-sensitive
(`release.yml`), `repository.url` in `npm/simdeck/package.json` must name this
repository, and a new trusted publisher expires unless a publish uses it within 2 days.
`publishConfig.provenance` makes a publish without provenance fail instead of
slipping through (as 0.1.0 did, published while the repository was private). The one repository secret is
`HOMEBREW_TAP_TOKEN`, a token with contents write access to the tap. `install.sh` takes the latest release
into `~/.local/bin` (`SIMDECK_INSTALL_DIR` moves it).

Apple silicon only: simdeck works with Xcode 27's private frameworks, and the Macs
that run it are Apple silicon — macOS 26 was Intel's last. CI (`build.yml`) builds
and tests on every push, on the image's newest Xcode. It cannot drive a simulator of
the Xcode simdeck is checked on — GitHub's macOS images lag Xcode betas — so a
release is first checked by hand on the newest Xcode: `simdeck tree`, `tap`,
`type`, `web start`.

The binary is not notarized: Homebrew and npm install it without a quarantine
flag; a tarball downloaded in a browser needs `xattr -d com.apple.quarantine`.
