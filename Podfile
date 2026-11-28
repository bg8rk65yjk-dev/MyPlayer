# 用 CocoaPods 安装 VLC 内核（解决 MKV/AVI/RMVB 等格式）
#
#   cd MyPlayer
#   xcodegen generate          # 先生成 .xcodeproj
#   pod install                # 安装 MobileVLCKit（约 300MB 下载，耐心等）
#   open MyPlayer.xcworkspace  # 注意：之后要开 .xcworkspace，不是 .xcodeproj
#
# 没装过 CocoaPods 的话：sudo gem install cocoapods
# Intel 芯片的 Mac 如果 pod install 报错，先执行：arch -x86_64 pod install

platform :ios, '16.0'
use_frameworks!

target 'MyPlayer' do
  pod 'MobileVLCKit'
end

post_install do |installer|
  installer.pods_project.targets.each do |t|
    t.build_configurations.each do |config|
      config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '16.0'
      config.build_settings['ENABLE_BITCODE'] = 'NO'
      config.build_settings['EXCLUDED_ARCHS[sdk=iphonesimulator*]'] = 'arm64' if false
    end
  end
end
