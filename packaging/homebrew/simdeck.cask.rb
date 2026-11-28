# Filled with the version and the tarball's SHA-256 by the release workflow, pushed to
# kondaurovDev/homebrew-tap as Casks/simdeck.rb. The binary is signed and notarized:
# the quarantine a cask sets lets it run.
cask "simdeck" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/kondaurovDev/simdeck/releases/download/v#{version}/simdeck-#{version}-macos-arm64.tar.gz"
  name "simdeck"
  desc "Command-line driver for the iOS simulator: tap, type, read the screen, Safari"
  homepage "https://github.com/kondaurovDev/simdeck"

  livecheck do
    skip "Written by simdeck's release workflow"
  end

  depends_on arch: :arm64
  depends_on macos: ">= :sequoia"

  binary "simdeck"
end
