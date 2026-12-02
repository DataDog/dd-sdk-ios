# Shared rules evaluation fixtures

These files are copied unchanged from [DataDog/ffe-system-test-data](https://github.com/DataDog/ffe-system-test-data) at commit `fe24ed2c4872bf109b0c71ffb2229152d76b8963`, the commit that the browser SDK (`openfeature-js-client`) uses. Do not edit them. To update them, copy the same paths from a newer commit and update the commit here.

`RulesSystemTestDataTests` runs them against `RulesEvaluator`:

| Path | Use |
| --- | --- |
| `rules-resources/generated/canonical-evaluator/ufc.pb` | The shared `ufc-config.json`, converted to protobuf by the backend converter. The tests decode it with `RulesConfigurationDecoder`. |
| `ufc-config.json` | The shared JSON configuration. At this commit, `ufc.pb` has no randomization activations, so the experimentation opt-out cases run against this file, converted with `UFCTestConverter`. |
| `evaluation-cases/` | The cases for `ufc-config.json`, evaluated against `ufc.pb`. Their `capabilities` give the results with an experimentation opt-out. |
| `evaluation-suites/dependent-flags/` | The dependent-flags suite. It only exists as JSON, so the tests convert it with `UFCTestConverter`. |
| `evaluation-suites/regex/` | The regex suite, converted the same way. |

Three case files are not copied, because none of their cases apply:

- `evaluation-cases/test-case-disabled-flag.json`: the backend converter leaves disabled flags out of the protobuf.
- `evaluation-cases/test-case-null-shard-range-isolation.json`: the converter turns the null range into an empty range, so the protobuf has no error to report.
- `evaluation-suites/regex/cases/backtracking.json`: the suite's README enables these cases only for a linear-time regex engine. `NSRegularExpression` backtracks, so some of these cases would take seconds or more.

The tests list the other cases that they skip, with the reason for each one.
