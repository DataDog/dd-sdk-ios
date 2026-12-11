### What and why?

A short description of what changes this PR introduces and why.

### How?

A brief description of implementation details of this PR.

### Review checklist
- [ ] Feature or bugfix MUST have appropriate tests (unit, integration)
- [ ] Make sure each commit and the PR mention the Issue number or JIRA reference
- [ ] Add Objective-C interface for public APIs - see our [guidelines](https://datadoghq.atlassian.net/wiki/spaces/RUMP/pages/3157787243/RFC+-+Modular+Objective-C+Interface#Recommended-solution) (internal) 
- [ ] Run `make api-surface` when adding new APIs
- [ ] Run `make feature-docs-verify`; if a `*_FEATURE.md` is out of date, refresh it locally with the `/dd-sdk-ios:update-feature-docs` skill

<details><summary>Metadata</summary>

**Changelog:**

<!-- For PRs targeting develop, add one or more FEATURE, IMPROVEMENT, or FIX rows describing
     observable SDK behavior or developer impact. A shared feature's integration PR to develop
     must cover the whole feature. Use concise, factual wording; retain useful API and platform names.
     Omit internal Jira IDs, process details, subjective adjectives, and redundant explanations.
     Optionally append Thanks @handle. Remove this entire Metadata block for other targets
     or if no entry is needed.
     Release preparation collects these messages; no direct CHANGELOG.md edit is required. -->

| Label | Message |
|-------|---------|
| <!-- Label --> | <!-- Message --> |

</details>
