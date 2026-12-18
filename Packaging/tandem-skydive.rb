# The Homebrew formula for Tandem. It goes in the tap repository (sayinkoAI/homebrew-tap)
# as Formula/tandem-skydive.rb. After each release, set the version in `url` and paste the
# sha256 that Scripts/release.sh prints.
#
# A formula, not a cask, on purpose: Tandem is not notarised by Apple, and a cask download
# would be quarantined and blocked by Gatekeeper. A formula download is not.
class TandemSkydive < Formula
  desc "Lets the Skydive agent quit while it waits and reopens it with a note"
  homepage "https://github.com/sayinkoAI/tandem"
  url "https://github.com/sayinkoAI/tandem/releases/download/v0.1/Tandem-0.1.zip"
  sha256 "8d5423f385c612442392329a8f36e3315d4ea0d56dc46898a684e0ef391ea997"

  depends_on macos: :sonoma

  def install
    # Homebrew steps inside a zip's only top folder, so the app's contents may be here directly.
    if File.directory?("Contents")
      (prefix/"Tandem.app").install "Contents"
    else
      prefix.install "Tandem.app"
    end
    (bin/"tandem-skydive").write <<~SH
      #!/bin/sh
      exec open "#{opt_prefix}/Tandem.app"
    SH
  end

  def caveats
    <<~EOS
      Start Tandem with:
        tandem-skydive

      It lives in the menu bar (the parachute icon) and walks you through
      granting Accessibility and Screen Recording the first time.

      Tandem is signed by its author but not notarised by Apple.
    EOS
  end

  test do
    assert_path_exists prefix/"Tandem.app/Contents/MacOS/Tandem"
  end
end
