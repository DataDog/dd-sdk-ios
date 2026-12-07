/*
* Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
* This product includes software developed at Datadog (https://www.datadoghq.com/).
* Copyright 2019-Present Datadog, Inc.
*/

#import <XCTest/XCTest.h>
#include <sys/wait.h>
@import DatadogCore;
@import DatadogTrace;

#import <Foundation/Foundation.h>

@interface MockDelegate : NSObject <NSURLSessionDataDelegate>
@end

@implementation MockDelegate
@end

@interface DDURLSessionInstrumentationTests_apiTests : XCTestCase
@end

@implementation DDURLSessionInstrumentationTests_apiTests

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-value"

- (void)setUp {
    [super setUp];

    DDURLSessionInstrumentationFirstPartyHostsTracing *tracing = [[DDURLSessionInstrumentationFirstPartyHostsTracing alloc] initWithHosts:[NSSet new] sampleRate:20];
    DDURLSessionInstrumentationConfiguration *urlSessionInstrumentation = [[DDURLSessionInstrumentationConfiguration alloc] init];
    [urlSessionInstrumentation setFirstPartyHostsTracing:tracing];
    urlSessionInstrumentation.trackDetailedTimings = YES;

    DDConfiguration *configuration = [[DDConfiguration alloc] initWithClientToken:@"abc" env:@"def"];
    [configuration setURLSessionInstrumentation:urlSessionInstrumentation];
    [DDDatadog initializeWithConfiguration:configuration trackingConsent:[DDTrackingConsent notGranted]];

    DDTraceConfiguration *config = [[DDTraceConfiguration alloc] init];
    DDTraceURLSessionTracking *urlSessionTracking = [[DDTraceURLSessionTracking alloc] init];
    [config setURLSessionTracking:urlSessionTracking];
    [DDTrace enableWith:config];
}

- (void)tearDown {
    [super tearDown];

    [DDDatadog clearAllData];
    [DDDatadog flushAndDeinitialize];
}

- (void)testWorkflow {
    XCTestExpectation *expectation = [self expectationWithDescription:@"task completed"];

    NSURLSession *session = [NSURLSession sessionWithConfiguration:[NSURLSessionConfiguration defaultSessionConfiguration]
                                                          delegate:[MockDelegate new] delegateQueue:nil];
    NSURLSessionTask *task = [session dataTaskWithURL:[NSURL URLWithString:@"https://status.datadoghq.com"]
                                    completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable response, NSError * _Nullable error) {
        [expectation fulfill];
    }];
    [task resume];

    [self waitForExpectationsWithTimeout:10 handler:nil];
}

- (void)testURLSessionInstrumentationConfigurationAPI {
    DDURLSessionInstrumentationConfiguration *config = [[DDURLSessionInstrumentationConfiguration alloc] init];

    DDURLSessionInstrumentationFirstPartyHostsTracing *tracing;
    tracing = [[DDURLSessionInstrumentationFirstPartyHostsTracing alloc] initWithHosts:[NSSet new] sampleRate:20];
    tracing = [[DDURLSessionInstrumentationFirstPartyHostsTracing alloc] initWithHosts:[NSSet new]];
    tracing = [[DDURLSessionInstrumentationFirstPartyHostsTracing alloc] initWithHostsWithHeaderTypes:@{}];
    tracing = [[DDURLSessionInstrumentationFirstPartyHostsTracing alloc] initWithHostsWithHeaderTypes:@{} sampleRate:20];
    [config setFirstPartyHostsTracing:tracing];

    XCTAssertFalse(config.trackDetailedTimings);
    config.trackDetailedTimings = YES;
    XCTAssertTrue(config.trackDetailedTimings);

    DDConfiguration *configuration = [[DDConfiguration alloc] initWithClientToken:@"abc" env:@"def"];
    [configuration setURLSessionInstrumentation:config];
    [configuration setURLSessionInstrumentation:nil];
}

#pragma clang diagnostic pop

@end
