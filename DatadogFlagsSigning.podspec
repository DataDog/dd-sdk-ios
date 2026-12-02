Pod::Spec.new do |s|
  s.name         = "DatadogFlagsSigning"
  s.version      = "3.23.0"
  s.summary      = "Optional response signing verifier for the Datadog Feature Flags module of the Swift SDK."

  s.homepage     = "https://www.datadoghq.com"
  s.social_media_url   = "https://twitter.com/datadoghq"

  s.license            = { :type => "Apache", :file => 'LICENSE' }
  s.authors            = "Datadog, Inc."

  s.swift_version = '5.9'
  s.ios.deployment_target = '15.0'
  s.tvos.deployment_target = '15.0'
  s.watchos.deployment_target = '9.0'
  s.visionos.deployment_target = '1.0'

  s.source = { :git => "https://github.com/DataDog/dd-sdk-ios.git", :tag => s.version.to_s }

  s.source_files = "DatadogFlagsSigning/Sources/**/*.swift"

  s.dependency 'DatadogInternal', s.version.to_s
  s.dependency 'DatadogFlags', s.version.to_s

end
