#!/bin/bash
# 在 macOS 上本地打未签名 ipa 的脚本：./build_ipa.sh
set -euo pipefail
cd "$(dirname "$0")"

command -v xcodegen >/dev/null || { echo "缺 xcodegen：brew install xcodegen"; exit 1; }
xcodegen generate

if [ -f Podfile ]; then
  command -v pod >/dev/null || { echo "缺 cocoapods：sudo gem install cocoapods"; exit 1; }
  pod install --repo-update || echo "pod install 失败，继续按无 VLC 内核编译"
fi

if [ -d MyPlayer.xcworkspace ]; then
  TARGET_ARGS=(-workspace MyPlayer.xcworkspace -scheme MyPlayer)
else
  TARGET_ARGS=(-project MyPlayer.xcodeproj -scheme MyPlayer)
fi

xcodebuild "${TARGET_ARGS[@]}" \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build \
  CODE_SIGN_IDENTITY="" CODE_SIGNING_REQUIRED=NO CODE_SIGNING_ALLOWED=NO \
  build

APP=$(find build/Build/Products/Release-iphoneos -maxdepth 1 -name "*.app" | head -n 1)
rm -rf Payload MyPlayer.ipa
mkdir -p Payload
cp -R "$APP" Payload/
zip -qr MyPlayer.ipa Payload
echo "✅ 生成：$(pwd)/MyPlayer.ipa"
