# Build

This document specifies what `dotnet-build` does with its inputs: the `dotnet` commands it runs,
and how it computes its outputs. The logic is `scripts/dotnet-build.sh`, one phase per step of
`action.yml`.

Each normative statement carries a `<!-- claim: id -->` anchor, proven by the proofs in
`proofs/build.prova.lua`. The proofs run the script with a fake `dotnet` on `PATH` that records
every command and writes the test results and coverage reports a real run would.

Two steps are delegated and not proven here: `actions/setup-dotnet` installs the SDK, and
`actions/upload-artifact` uploads the `publish` output. Whether a real `dotnet` builds your solution
is your solution's business; these proofs pin down the commands the action asks for.

## The steps

<!-- claim: steps-wired -->
`action.yml` runs the phases in this order: restore, build, version, then test when `run-tests` is
`true`, coverage when `collect-coverage` and `run-tests` are both `true`, and publish when
`publish-artifacts` is `true`. Each bash step hands every input to the script through the same
`INPUT_*` environment variables and interpolates none into its `run` line.

## Inputs are data

<!-- claim: inputs-are-data -->
Every input reaches the script as an environment variable and is passed to `dotnet` as a single
argument. An input that contains quotes, spaces, or `$(...)` is passed through unchanged and is
never run as shell code.

Before this rule, `test-filter` went through `eval`, so a filter containing `$(...)` ran a command
on the runner.

## Restore, build and publish

<!-- claim: restore-then-build -->
The action runs `dotnet restore SOLUTION --verbosity VERBOSITY`, then
`dotnet build SOLUTION --configuration CONFIGURATION --no-restore --verbosity VERBOSITY`. Without
inputs, `SOLUTION` is `.`, `CONFIGURATION` is `Release`, and `VERBOSITY` is `minimal`.

<!-- claim: publish-without-rebuilding -->
When `publish-artifacts` is `true`, the action runs
`dotnet publish SOLUTION --configuration CONFIGURATION --no-build --output ./publish`, and uploads
`./publish` as the artifact named by `artifact-name`.

## The version

<!-- claim: version-from-props -->
The `build-version` output is the first `<VersionPrefix>` in `Directory.Build.props` at the
repository root, the same source `dotnet-cut-tag` bumps.

<!-- claim: version-default -->
When there is no `Directory.Build.props`, or it has no `<VersionPrefix>`, `build-version` is
`1.0.0`.

## Tests

<!-- claim: test-command -->
When `run-tests` is `true`, the action runs
`dotnet test SOLUTION --configuration CONFIGURATION --no-build --verbosity VERBOSITY --logger trx
--results-directory ./TestResults`. When `collect-coverage` is `true`, it adds
`--collect "XPlat Code Coverage"`, and when `test-filter` is set, it adds `--filter FILTER`.

<!-- claim: results-summed -->
The `test-results` output is `Total: T, Passed: P, Failed: F`, summed over every `.trx` file under
`./TestResults`, so a solution with several test projects reports all of them.

Before this rule, a solution with more than one test project failed the step after its tests had
passed, because the check for a results file couldn't take more than one.

<!-- claim: no-results -->
When the tests write no `.trx` file, `test-results` is `No test results found`.

<!-- claim: failed-tests-fail-the-step -->
When the tests fail, the action still sets `test-results`, then fails the step with the exit code
of `dotnet test`.

## Coverage

<!-- claim: coverage-measured -->
When `collect-coverage` and `run-tests` are both `true`, the `coverage-report` output is the line
coverage measured from every `coverage.cobertura.xml` under `./TestResults`: the lines covered over
the lines valid, summed over the reports, as a percentage with one decimal, such as `85.3%`.

The reports are summed as written, not merged: an assembly that several test projects load, such
as a shared library, is counted once per project that loads it, so its lines weigh more than once.

<!-- claim: coverage-never-invented -->
When there is no coverage report, or the reports have no lines to cover, `coverage-report` is
`unavailable`.

Before this rule, the action reported `85%` whenever a coverage file existed, whatever the
coverage was.
