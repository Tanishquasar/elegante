cask "elegante" do
  version "1.0"
  sha256 "fd204559e50f4febaf1c383c93bb38341c7f59b593019db2c134b6d039f9db42"

  url "https://github.com/Tanishquasar/elegante/releases/download/v#{version}.0/Elegante-#{version}.dmg"
  name "Élégante"
  name "Elegante"
  desc "Wallpaper picker with six layouts and color themes"
  homepage "https://github.com/Tanishquasar/elegante"

  # Release tags add ".0" to the version in the file name.
  livecheck do
    url :url
    regex(/^v?(\d+\.\d+)(?:\.0)?$/i)
    strategy :github_latest
  end

  depends_on macos: :sonoma

  app "Elegante.app"

  uninstall quit: "app.elegante.picker"

  zap trash: [
    "~/Library/Application Support/Elegante",
    "~/Library/Caches/elegante",
    "~/Library/Preferences/app.elegante.picker.plist",
  ]

  caveats <<~EOS
    Élégante isn't notarized by Apple, so macOS blocks it the first time you
    open it. Go to System Settings > Privacy & Security and click Open Anyway.
  EOS
end
