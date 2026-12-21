# Link the static archive produced by the adjacent monero_multisig SDK.
Pod::Spec.new do |s|
  s.name             = 'cake_multisig'
  s.version          = '0.1.0'
  s.summary          = 'Threshold (FROST) Monero multisig core.'
  s.homepage         = 'https://github.com/afterlife0x/monero_multisig'
  s.license          = { :type => 'MIT' }
  s.author           = 'afterlife0x and contributors'
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.public_header_files = 'Classes/cake_multisig_native.h'
  s.dependency 'Flutter'
  s.platform         = :ios, '13.0'
  s.swift_version    = '5.0'
  s.frameworks       = 'LocalAuthentication', 'Security'

  s.script_phase = {
    :name => 'Build Monero multisig',
    :script => 'sdk="$(cd -P "$PODS_TARGET_SRCROOT/../../monero_multisig" && pwd -P)" || exit 1
exec /bin/bash "$sdk/tool/build-ios.sh" "$BUILT_PRODUCTS_DIR"',
    :execution_position => :before_compile,
    :show_env_vars_in_log => '0',
    :always_out_of_date => '1',
    :output_files => ['$(BUILT_PRODUCTS_DIR)/libmonero_multisig_ffi.a'],
  }
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386',
    'OTHER_LDFLAGS' => '$(inherited) -force_load "$(BUILT_PRODUCTS_DIR)/libmonero_multisig_ffi.a"',
  }
end
