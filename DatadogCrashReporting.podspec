Pod::Spec.new do |s|
  s.name         = "DatadogCrashReporting"
  s.version      = "3.23.0"
  s.summary      = "Official Datadog Crash Reporting SDK for iOS."

  s.homepage     = "https://www.datadoghq.com"
  s.social_media_url   = "https://twitter.com/datadoghq"

  s.license            = { :type => "Apache", :file => 'LICENSE' }
  s.authors            = {
    "Maciek Grzybowski" => "maciek.grzybowski@datadoghq.com",
    "Maxime Epain" => "maxime.epain@datadoghq.com",
    "Ganesh Jangir" => "ganesh.jangir@datadoghq.com",
    "Maciej Burda" => "maciej.burda@datadoghq.com"
  }

  s.swift_version = '5.9'
  s.ios.deployment_target = '15.0'
  s.tvos.deployment_target = '15.0'
  s.watchos.deployment_target = '9.0'
  s.visionos.deployment_target = '1.0'

  s.source = { :git => 'https://github.com/DataDog/dd-sdk-ios.git', :tag => s.version.to_s }

  s.source_files = ["DatadogCrashReporting/Sources/**/*.swift",
                    "DatadogCrashReporting/Private/**/*.{h,c}"]

  s.private_header_files = ["DatadogCrashReporting/Private/**/*.h"]

  s.preserve_paths = "DatadogCrashReporting/Private/include/module.modulemap"

  s.dependency 'DatadogInternal', s.version.to_s
  s.dependency 'KSCrash/Recording', '2.5.1'
  s.dependency 'KSCrash/Filters', '2.5.1'

  s.pod_target_xcconfig = {
    'SWIFT_INCLUDE_PATHS' => '$(PODS_TARGET_SRCROOT)/DatadogCrashReporting/Private/include'
  }

  s.resource_bundle = {
    "DatadogCrashReporting" => "DatadogCrashReporting/Resources/PrivacyInfo.xcprivacy"
  }
end
