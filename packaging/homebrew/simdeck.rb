# The template the release workflow fills (@VERSION@, @SHA256@) into kondaurovDev/homebrew-tap.
class Simdeck < Formula
  desc "Drive the iOS simulator from the command line: tap, type, read the screen, Safari"
  homepage "https://github.com/kondaurovDev/simdeck"
  url "https://github.com/kondaurovDev/simdeck/releases/download/v@VERSION@/simdeck-@VERSION@-macos.tar.gz"
  sha256 "@SHA256@"
  license "MIT"

  depends_on :macos

  def install
    bin.install "simdeck"
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/simdeck --version")
  end
end
