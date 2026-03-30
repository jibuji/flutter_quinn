Pod::Spec.new do |s|
  s.name             = 'rust_quinn'
  s.version          = '0.1.0'
  s.summary          = 'Custom QUIC plugin with full server support using Quinn'
  s.description      = <<-DESC
  Provides QUIC protocol support with server-side accept APIs that flutter_quic lacks.
  Built on the production-grade Quinn Rust library.
                       DESC
  s.homepage         = 'https://github.com/jibuji/localchat'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'LocalChat' => 'localchat@example.com' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.public_header_files = 'Classes/**/*.h'
  s.dependency 'Flutter'
  s.platform         = :ios, '12.0'

  # Flutter does not define a deployment target, so we ensure compatibility.
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386'
  }

  # Link Rust static library
  s.preserve_paths = 'librust_quinn.a'
  s.xcconfig = {
    'OTHER_LDFLAGS' => '-force_load $(PODS_TARGET_SRCROOT)/librust_quinn.a'
  }
end