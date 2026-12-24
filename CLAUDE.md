# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

This is the Datadog SDK for iOS, tvOS, and macOS — a modular Swift/Objective-C library for observability (Logs, Traces, RUM, Session Replay, Crash Reporting, WebView Tracking, and Feature Flags).

**Start with `AGENTS.md`** — it is the entry point to all SDK documentation. These files are loaded into every session, because their rules apply to every code change:

@AGENTS.md
@docs/ARCHITECTURE.md
@docs/CONVENTIONS.md

Follow the pointers in `AGENTS.md` to the other files in `docs/` when your task needs them.

## Available Skills

Use these skills (via `/skill-name`) for common workflows:

| Skill | When to use |
|---|---|
| `dd-sdk-ios:git-branch` | Creating a development or release branch |
| `dd-sdk-ios:setting-up-worktree` | Creating a git worktree ready to build and test |
| `dd-sdk-ios:git-commit` | Committing changes (signed commits, message format) |
| `dd-sdk-ios:open-pr` | Opening development PRs |
| `dd-sdk-ios:generate-changelog` | Generating release notes from author-provided PR metadata |
| `dd-sdk-ios:prepare-release` | Preparing a release through opening PRs to `master` and `develop` |
| `dd-sdk-ios:verify-telemetry` | Verifying end to end that new or changed SDK internal telemetry (any module) arrives in Datadog, or inspecting what telemetry a feature sends, via the Example app and the Datadog MCP |
| `dd-sdk-ios:running-tests` | Running unit, module, or integration tests |
| `dd-sdk-ios:xcode-file-management` | Adding, removing, moving, or renaming Swift source files |
| `dd-sdk-ios:update-feature-docs` | Review and update all `*_FEATURE.md` docs after public API changes |

## CI Environment

The `ENV=ci` flag enables CI-specific behaviors (e.g., different API surface output paths). Set this when debugging CI failures locally.
