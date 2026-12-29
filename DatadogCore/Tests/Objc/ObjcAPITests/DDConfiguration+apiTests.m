/*
* Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
* This product includes software developed at Datadog (https://www.datadoghq.com/).
* Copyright 2019-Present Datadog, Inc.
*/

#import <XCTest/XCTest.h>
@import DatadogCore;
@import DatadogCrashReporting;

// MARK: - DDDataEncryption

@interface CustomDDDataEncryption: NSObject <DDDataEncryption>
@end

@implementation CustomDDDataEncryption

- (NSData * _Nullable)decryptWithData:(NSData * _Nonnull)data error:(NSError * _Nullable __autoreleasing * _Nullable)error {
    return data;
}

- (NSData * _Nullable)encryptWithData:(NSData * _Nonnull)data error:(NSError * _Nullable __autoreleasing * _Nullable)error {
    return data;
}

@end

// MARK: - Tests

@interface DDConfiguration_apiTests : XCTestCase
@end

/*
 * Objc APIs smoke tests - only check if the interface is available to Objc.
 */
@implementation DDConfiguration_apiTests

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-value"

- (void)testDDSiteAPI {
    [DDSite us1];
    [DDSite us3];
    [DDSite us5];
    [DDSite eu1];
    [DDSite ap1];
    [DDSite ap2];
    [DDSite uk1];
    [DDSite us1_fed];
    [DDSite us2_fed];
}

- (void)testDDBatchSizeAPI {
    DDBatchSizeSmall; DDBatchSizeMedium; DDBatchSizeLarge;
}

- (void)testDDUploadFrequencyAPI {
    DDUploadFrequencyRare; DDUploadFrequencyAverage; DDUploadFrequencyFrequent;
}

- (void)testDDConfigurationBuilderAPI {
    DDConfiguration *configuration = [[DDConfiguration alloc] initWithClientToken:@"abc" env:@"def"];

    configuration.site = [DDSite us1];
    configuration.service = @"";
    configuration.bundle = [NSBundle mainBundle];
    configuration.batchSize = DDBatchSizeMedium;
    configuration.uploadFrequency = DDUploadFrequencyAverage;
    configuration.additionalConfiguration = @{@"additional": @"config"};
    configuration._internal_source = @"flutter";
    configuration._internal_appVersion = @"1.0.0";
    configuration._internal_sdkVersion = @"2.0.0";
    configuration._internal_variant = @"staging";
    configuration._internal_buildId = @"build-id";
    configuration._internal_nativeSourceType = @"ios+il2cpp";
    [configuration setEncryption:[CustomDDDataEncryption new]];
#if !TARGET_OS_OSX
    configuration.backgroundTasksEnabled = true;
#endif
    [configuration setRemoteConfiguration:[[DDRemoteConfiguration alloc] initWithId:@"abc-123"]];
    [configuration setRemoteConfiguration:nil];
}

- (void)testDatadogCrashReporterAPI {
    [DDCrashReporter enable];

    DDCrashReporterConfiguration *configuration = [DDCrashReporterConfiguration new];
    XCTAssertTrue(configuration.appHangBacktraceEnabled, @"App Hang backtraces are enabled by default");
    configuration.appHangBacktraceEnabled = NO;
    XCTAssertFalse(configuration.appHangBacktraceEnabled, @"The setter must write through to the wrapped configuration");

    [DDCrashReporter enableWith:configuration];
}

#pragma clang diagnostic pop

@end
