class LinkRouter < Formula
  desc "Menu bar app that opens links in the browser window you choose"
  homepage "https://github.com/egecavusoglu/link-router"
  url "https://github.com/egecavusoglu/link-router/archive/refs/tags/v0.1.3.tar.gz"
  sha256 "c6cef8417c2919b14fd6e64f3064532f9939c6e3eb1d99cd71c897a97f6f4786"
  license "MIT"
  head "https://github.com/egecavusoglu/link-router.git", branch: "main"

  depends_on xcode: ["26.0", :build]
  depends_on macos: :ventura

  def install
    args = %W[
      -project LinkRouter.xcodeproj
      -scheme LinkRouter
      -configuration Release
      -destination platform=macOS,arch=#{Hardware::CPU.arch}
      -derivedDataPath #{buildpath}/DerivedData
      SYMROOT=#{buildpath}/build
    ]
    args << "MARKETING_VERSION=#{version}" if build.stable?
    xcodebuild(*args, "build")
    prefix.install "build/Release/Link Router.app"
  end

  def caveats
    <<~TEXT
      To put Link Router in your Applications folder and open it:
        rm -rf "/Applications/Link Router.app"
        ditto "#{opt_prefix}/Link Router.app" "/Applications/Link Router.app"
        open "/Applications/Link Router.app"

      After an upgrade, quit Link Router and run these commands again.
    TEXT
  end

  test do
    system "codesign", "--verify", "--strict", prefix/"Link Router.app"
  end
end
