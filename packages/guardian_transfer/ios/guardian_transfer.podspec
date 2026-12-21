Pod::Spec.new do |s|
  s.name = 'guardian_transfer'
  s.version = '0.1.0'
  s.summary = 'Offline Guardian exchange'
  s.homepage = 'https://github.com/afterlife0x/cake_wallet'
  s.author = 'afterlife0x and contributors'
  s.license = 'MIT'
  s.source = { :path => '.' }
  s.source_files = 'Classes/*.swift'
  s.dependency 'Flutter'
  s.platform = :ios, '13.0'
  s.swift_version = '5.0'
end
