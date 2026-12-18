/*
* Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
* This product includes software developed at Datadog (https://www.datadoghq.com/).
* Copyright 2019-Present Datadog, Inc.
*/

import Foundation
import ArgumentParser
import CodeGeneration

private struct RootCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Generates RUM models from given schema file and prints it to the standard output.",
        subcommands: [
            GenerateSwift.self,
            GenerateObjc.self
        ]
    )

    /// Convention of decorating generated code.
    /// It impacts naming, visibility and structure of generated code.
    enum Convention: String, ExpressibleByArgument {
        /// Decorate generated code using RUM conventions.
        case rum = "rum"
        /// Decorate generated code using RUM conventions, for the RUM models defined in `DatadogInternal`.
        case rumInternal = "rum-internal"
        /// Decorate generated code using RUM conventions, for the internal RUM models defined in `DatadogRUM`.
        case rumInternalAccess = "rum-internal-access"
        /// Decorate generated code using Session Replay conventions.
        case sessionReplay = "sr"
        /// Decorate generated code using Remote Configuration conventions.
        case remoteConfiguration = "rc"
    }

    struct GenerateSwift: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "generate-swift",
            abstract: "Generates models for Datadog Swift."
        )

        @Option(help: "The path to the JSON schema.")
        var path: String

        @Option(help: "Convention of decorating generated code: 'rum' (default) or 'sr'.")
        var convention: Convention = .rum

        func run() throws {
            let schemaURL = URL(fileURLWithPath: path)
            switch convention {
            case .rum:
                print(try generateRUMSwiftModels(from: schemaURL))
            case .rumInternal:
                print(try generateRUMInternalSwiftModels(from: schemaURL))
            case .rumInternalAccess:
                print(try generateRUMInternalAccessSwiftModels(from: schemaURL))
            case .sessionReplay:
                print(try generateSRSwiftModels(from: schemaURL))
            case .remoteConfiguration:
                print(try generateRCSwiftModels(from: schemaURL))
            }
        }
    }

    struct GenerateObjc: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "generate-objc",
            abstract: "Generates models for Datadog Objc."
        )

        @Option(help: "The path to the JSON schema.")
        var path: String

        @Option(help: "Convention of decorating generated code: 'rum' (default) or 'sr'.")
        var convention: Convention = .rum

        @Option(help: "List of type names to skip from code generation.")
        var skip: [String] = []

        func run() throws {
            let schemaURL = URL(fileURLWithPath: path)
            switch convention {
            case .rum:
                print(try generateRUMObjcInteropModels(from: schemaURL, skip: .init(skip)))
            case .rumInternal, .rumInternalAccess:
                throw Exception.unimplemented("Generating Objc-interop code for internal RUM models is not supported.")
            case .sessionReplay:
                print(try generateSRObjcInteropModels(from: schemaURL, skip: .init(skip)))
            case .remoteConfiguration:
                throw Exception.unimplemented("Generating Objc-interop code for Remote Configuration models is not supported.")
            }
        }
    }
}

RootCommand.main()
