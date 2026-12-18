# The Homebrew formula for Tandem. It goes in the tap repository (sayinkoAI/homebrew-tap)
# as Formula/tandem.rb. After each release, set the version in `url` and paste the
# sha256 that Scripts/release.sh prints.
#
# A formula, not a cask, on purpose: Tandem is not notarised by Apple, and a cask download
# would be quarantined and blocked by Gatekeeper. A formula download is not.
class Tandem < Formula
  desc "Lets the Skydive agent quit while it waits and reopens it with a note"
  homepage "https://github.com/sayinkoAI/Tandem"
  url "https://github.com/sayinkoAI/Tandem/releases/download/v0.1.1/Tandem-0.1.1.zip"
  sha256 "3145b952cfd44374ba3e581b860c970e223abedb353c462bacf0c6ae8f235728"

  depends_on macos: :sonoma

  def install
    # Some ZIP extractors leave AppleDouble metadata inside the signed bundle.
    Dir.glob("**/._*").each { |path| File.delete(path) if File.file?(path) }
    # Homebrew steps inside a zip's only top folder, so the app's contents may be here directly.
    if File.directory?("Contents")
      (prefix/"Tandem.app").install "Contents"
    else
      prefix.install "Tandem.app"
    end
    (bin/"tandem").write <<~SH
      #!/bin/sh
      exec open "#{opt_prefix}/Tandem.app"
    SH
  end

  def caveats
    <<~EOS
      Start Tandem with:
        tandem

      It lives in the menu bar (the parachute icon) and walks you through
      granting Accessibility and Screen Recording the first time.

      Tandem is signed by its author but not notarised by Apple.
    EOS
  end

  test do
    assert_path_exists prefix/"Tandem.app/Contents/MacOS/Tandem"
    system "/usr/bin/codesign", "--verify", "--strict", "--all-architectures", prefix/"Tandem.app"
  end
end
