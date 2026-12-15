# Releasing

An annotated tag `v<version>` on `main` releases (`.github/workflows/release.yml`). Its
message is the release notes, for the people who use simdeck, in Markdown; git drops
lines that start with `#` (headings) unless told not to:

```sh
git tag -a v<version> --cleanup=verbatim -F notes.md
```

The workflow refuses a lightweight tag. Then:

1. the version is stamped into `Sources/simdeck/Version.swift`;
2. the binary is built for Apple silicon (arm64) with the newest Xcode on the image,
   and the tests run;
3. the binary is signed with the Developer ID (hardened runtime, a secure timestamp)
   and notarized by Apple; a rejected submission fails the release and prints Apple's log;
4. `simdeck-<version>-macos-arm64.tar.gz` (the binary, license, readme) becomes a GitHub
   release;
5. `npm/build.mjs` assembles the npm package — a Node launcher with the binary
   beside it and the TypeScript API compiled from `npm/simdeck/src`, `"os": ["darwin"]`, `"cpu": ["arm64"]` — and publishes it as `simdeck-cli`
   (`simdeck` on npm is NativeScript's; the command is still `simdeck`);
6. `packaging/homebrew/simdeck.cask.rb` is filled with the version and the tarball's
   SHA-256 and pushed to `kondaurovDev/homebrew-tap` as `Casks/simdeck.rb`.

## Signing and notarization

A cask sets the quarantine flag, and Gatekeeper lets a quarantined binary run only when
it is notarized — so is a tarball downloaded in a browser. Homebrew has been retiring
casks that fail Gatekeeper since 5.0; a formula skips the flag, which is why 0.1.x was
one. The binary needs no entitlements: under the hardened runtime it still loads the
simulator's private frameworks, injects touches, types through testmanagerd and reaches
Safari's Web Inspector (checked 2026-11-28). A bare binary cannot carry a stapled
ticket: Gatekeeper asks Apple online, and for a minute or two after `Accepted` the
answer may still be «Unnotarized».

| Name                     | Kind     | What                                                       |
| ------------------------ | -------- | ---------------------------------------------------------- |
| `MACOS_SIGN_P12`         | secret   | the Developer ID Application certificate and key, base64   |
| `MACOS_SIGN_PASSWORD`    | secret   | the `.p12`'s password                                      |
| `MACOS_NOTARY_KEY`       | secret   | the App Store Connect API key (`AuthKey_<id>.p8`), base64  |
| `MACOS_NOTARY_KEY_ID`    | variable | that key's id — not secret, useless without the `.p8`      |
| `MACOS_NOTARY_ISSUER_ID` | variable | the App Store Connect issuer id                            |
| `HOMEBREW_TAP_TOKEN`     | secret   | a token with contents write access to the tap              |

```sh
base64 -i kondaurov-dev-id.p12 | gh secret set MACOS_SIGN_P12
gh secret set MACOS_SIGN_PASSWORD
base64 -i AuthKey_<id>.p8 | gh secret set MACOS_NOTARY_KEY
```

The same certificate and key sign procdeck (its GoReleaser `notarize` block).

## The cask replaced the formula

0.1.0 and 0.1.1 shipped as `Formula/simdeck.rb`. The release that brought the cask
removed the formula from the tap and mapped `simdeck` to `kondaurovdev/tap/simdeck`
in its `tap_migrations.json`: on the next `brew update` Homebrew (7.0,
`update_report/reporter.rb`) reads the formula as migrated to a cask of the same tap.
It installs the cask by itself only where that cask is trusted; otherwise it names the
two commands, and the formula's link stays in the way until the formula goes (seen on
0.2.0, 2026-11-28):

```sh
brew trust --cask kondaurovdev/tap/simdeck
brew uninstall --formula --force simdeck
brew install --cask kondaurovdev/tap/simdeck
```

## npm

npm needs no secret: `simdeck-cli` trusts this workflow (npm trusted publishing over
OIDC, set on npmjs.com under the package's Settings → Trusted Publisher, or
`npm trust github simdeck-cli --file release.yml --repo kondaurovDev/simdeck`;
`npm trust list simdeck-cli` shows it). The trusted publisher must allow `npm publish`
— new ones allow only `npm stage` — its fields are exact and case-sensitive
(`release.yml`), `repository.url` in `npm/simdeck/package.json` must name this
repository, and a new trusted publisher expires unless a publish uses it within 2 days.
`publishConfig.provenance` makes a publish without provenance fail instead of
slipping through (as 0.1.0 did, published while the repository was private).

`install.sh` takes the latest release into `~/.local/bin` (`SIMDECK_INSTALL_DIR`
moves it).

## Checks

Apple silicon only: simdeck works with Xcode 27's private frameworks, and the Macs
that run it are Apple silicon — macOS 26 was Intel's last. CI (`build.yml`) builds
and tests on every push, on the image's newest Xcode. It cannot drive a simulator of
the Xcode simdeck is checked on — GitHub's macOS images lag Xcode betas — so a
release is first checked by hand on the newest Xcode: `simdeck tree`, `tap`,
`type`, `web start`.
