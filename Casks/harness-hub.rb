cask "harness-hub" do
  version "0.2.0"
  sha256 "7d1227d2608a0c271b69b66501b7a4a68a63c26f8bd7d4a611571ff97aa76149"

  url "https://github.com/moshekhorshidi/harnesshub/releases/download/v#{version}/Harness-Hub-#{version}-arm64.zip"
  name "Harness Hub"
  desc "Manage agent skills for Claude Code, Cursor, Codex, Antigravity and OpenCode"
  homepage "https://github.com/moshekhorshidi/harnesshub"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Harness Hub.app"

  zap trash: [
    "~/Library/Preferences/io.github.moshekhorshidi.harnesshub.plist",
    "~/Library/Saved Application State/io.github.moshekhorshidi.harnesshub.savedState",
  ]

  caveats <<~EOS
    This build is not notarized by Apple. Before the first launch, open
    System Settings > Privacy & Security and choose Open Anyway for Harness Hub.
  EOS
end
