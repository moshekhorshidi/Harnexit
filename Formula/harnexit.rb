class Harnexit < Formula
  desc "Explore and manage coding agent files from a native Mac app or Terminal"
  homepage "https://github.com/moshekhorshidi/Harnexit"
  url "https://github.com/moshekhorshidi/Harnexit/archive/e44151fd44657811dd8040a5906100d81b518d64.tar.gz"
  sha256 "0b142fc13875f046f8b2e8b86d255ac4f4b1b46a18da2e13238aa71ea550e611"
  version "0.6.0"
  license "MIT"
  revision 1

  depends_on macos: :sonoma

  resource "Yams" do
    url "https://github.com/jpsim/Yams.git",
        revision: "d41ba4e7164c0838c6d48351f7575f7f762151fe"
    version "6.1.0"
  end

  def install
    swift = Utils.safe_popen_read("swift", "--version")[/Swift version (\d+\.\d+)/, 1]
    unless swift && Version.new(swift) >= Version.new("6.1")
      odie "Harnexit needs Swift 6.1 or newer. Update Xcode Command Line Tools and run swift --version."
    end

    # Homebrew fetches dependencies before entering the offline build sandbox.
    (buildpath/"macos/Yams").install resource("Yams")
    inreplace "macos/Package.swift",
              '.package(url: "https://github.com/jpsim/Yams.git", exact: "6.1.0")',
              '.package(path: "Yams")'
    inreplace "scripts/build-macos", "macos/.build/checkouts/Yams/LICENSE", "macos/Yams/LICENSE"
    # Homebrew already sandboxes the build. macOS rejects nested sandbox-exec.
    inreplace "scripts/build-macos", "swift build --package-path", "swift build --disable-sandbox --package-path"
    ENV["HARNEXIT_SKIP_INSTALL"] = "1"
    system "scripts/build-macos"
    prefix.install "build/Harnexit.app"
    bin.write_exec_script prefix/"Harnexit.app/Contents/Helpers/harnexit"
    pkgshare.install "tests/fixtures/home" => "example"
  end

  def caveats
    <<~EOS
      Open Harnexit with 'harnexit app'. To add a Finder shortcut, run 'brew harnexit install'.
      In Terminal, run 'harnexit context .' inside a project.
      Try sample data with 'harnexit discover #{opt_pkgshare}/example'.
    EOS
  end

  test do
    assert_equal "harnexit #{version}", shell_output("#{bin}/harnexit --version").strip
    assert_match "harnexit app", shell_output("#{bin}/harnexit --help")
    assert_match "review", shell_output("#{bin}/harnexit discover #{pkgshare}/example")
    assert_match "AGENTS.md", shell_output("#{bin}/harnexit context #{pkgshare}/example")
    assert_match "Files inspected:", shell_output("#{bin}/harnexit health #{pkgshare}/example")
    system "/usr/bin/codesign", "--verify", "--deep", "--strict", prefix/"Harnexit.app"
  end
end
