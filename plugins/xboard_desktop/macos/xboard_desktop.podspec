Pod::Spec.new do |s|
  s.name             = 'xboard_desktop'
  s.version          = '0.0.1'
  s.summary          = 'XFlclash startup and borrowed window operations.'
  s.homepage         = 'https://github.com/wvjh3z/XFlClash'
  s.license          = { :type => 'GPL-3.0', :file => '../../../LICENSE' }
  s.author           = 'XFlclash'
  s.source           = { :path => '.' }
  s.source_files     = 'xboard_desktop/Sources/xboard_desktop/**/*.swift'
  s.dependency 'FlutterMacOS'
  s.platform         = :osx, '12.0'
  s.swift_version    = '5.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
end
