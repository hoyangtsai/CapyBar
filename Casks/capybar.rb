# Homebrew cask. This repository is its own tap:
#   brew tap stepn1k/capybar https://github.com/stepn1k/CapyBar
#   brew install --cask stepn1k/capybar/capybar
# The release workflow (.github/workflows/release.yml) sets version and sha256 on
# every release; don't edit them by hand.
cask "capybar" do
  version "0.8.0"
  sha256 "7c83ddfbad0eb63e9873206db75e561506ad2007433882c28cfc81519b47d762"

  url "https://github.com/stepn1k/CapyBar/releases/download/v#{version}/CapyBar.zip"
  name "CapyBar"
  desc "Lightweight menu bar manager"
  homepage "https://github.com/stepn1k/CapyBar"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :golden_gate

  app "CapyBar.app"

  uninstall quit: "app.capybar.CapyBar"

  zap trash: [
    "~/Library/Caches/app.capybar.CapyBar",
    "~/Library/HTTPStorages/app.capybar.CapyBar",
    "~/Library/Preferences/app.capybar.CapyBar.plist",
  ]

  caveats <<~EOS
    CapyBar hides icons only when it runs from /Applications, so don't install it
    with a custom --appdir. Grant Accessibility when it asks.
  EOS
end
