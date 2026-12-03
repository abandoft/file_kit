Pod::Spec.new do |s|
  s.name = 'file_kit'
  s.version = '1.0.0'
  s.summary = 'System file and directory pickers for Flutter.'
  s.description = 'Native authorized document selection and streaming IO.'
  s.homepage = 'https://abandoft.com'
  s.license = { :type => 'MIT', :file => '../LICENSE' }
  s.author = { 'Abandoft' => 'https://abandoft.com' }
  s.source = { :path => '.' }
  s.source_files = 'file_kit/Sources/file_kit/**/*.swift'
  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'
  s.ios.deployment_target = '13.0'
  s.osx.deployment_target = '10.15'
  s.swift_version = '5.0'
end
