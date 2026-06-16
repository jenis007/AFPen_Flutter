Pod::Spec.new do |s|
  s.name             = 'af_pen_flutter'
  s.version          = '1.0.0'
  s.summary          = 'Flutter plugin for the AFPen Smart Pen SDK (iOS)'
  s.description      = <<-DESC
    Wraps AFPenSDK.framework for use in Flutter applications.
    Supports BLE scanning, connection, real-time dot streaming,
    offline data sync, OTA firmware update, and more.
  DESC
  s.homepage         = 'https://github.com/your-org/af_pen_flutter'
  s.license          = { :type => 'Proprietary' }
  s.author           = { 'Your Org' => 'dev@yourorg.com' }
  s.source           = { :path => '.' }

  s.source_files     = 'Classes/**/*'
  s.public_header_files = 'Classes/**/*.h'

  # Embed the AFPenSDK.framework
  s.vendored_frameworks = 'Frameworks/AFPenSDK.framework'

  s.ios.deployment_target = '12.0'
  s.dependency 'Flutter'

  # Required system frameworks for BLE
  s.frameworks = 'CoreBluetooth'

  # AFPenSDK requires these linker flags
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386 x86_64 arm64'
  }
end
