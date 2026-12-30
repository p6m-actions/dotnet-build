# Dotnet Build

![Latest Release](https://img.shields.io/github/v/release/p6m-actions/dotnet-build?style=flat-square&label=Latest%20Release&color=blue)

## Description

A composite GitHub Action for building .NET applications with comprehensive testing and artifact generation capabilities. This action is designed to be part of a suite of reusable GitHub Actions for .NET development workflows, alongside `dotnet-cut-tag` and `dotnet-repository-login`.

The action provides a standardized way to:
- Set up the .NET SDK
- Restore NuGet dependencies
- Build .NET solutions/projects
- Run unit and integration tests
- Collect code coverage (optional)
- Publish build artifacts (optional)

## Usage

```yaml
steps:
  - uses: actions/checkout@v5
  
  - name: Build .NET Application
    uses: p6m-actions/dotnet-build@v1
    with:
      dotnet-version: '8.0'
      solution-path: './src/MyApplication.sln'
      configuration: 'Release'
      run-tests: true
      collect-coverage: true
      publish-artifacts: true
      artifact-name: 'my-app-artifacts'
```

## Inputs

| Input | Description | Required | Default |
|-------|-------------|----------|---------|
| `dotnet-version` | The .NET version to use for building | No | `8.0` |
| `solution-path` | Path to the solution file or directory containing the solution | No | `.` |
| `configuration` | Build configuration (Debug or Release) | No | `Release` |
| `run-tests` | Whether to run tests during build | No | `true` |
| `collect-coverage` | Whether to collect code coverage | No | `false` |
| `publish-artifacts` | Whether to publish build artifacts | No | `false` |
| `artifact-name` | Name for the published artifacts | No | `dotnet-build-artifacts` |
| `verbosity` | MSBuild verbosity level | No | `minimal` |
| `test-filter` | A `dotnet test --filter` expression, passed as one argument | No | `""` |

## Outputs

| Output | Description |
|--------|-------------|
| `build-version` | The version of the built application |
| `test-results` | `Total: T, Passed: P, Failed: F`, summed over every test project's results, or `No test results found`. Empty when `run-tests` is `false` |
| `coverage-report` | Line coverage measured from the cobertura reports, such as `85.3%`, or `unavailable` when no report was written. Empty when `run-tests` or `collect-coverage` is `false` |

## Examples

### Basic Build

```yaml
name: CI Build

on:
  push:
    branches: [ main, develop ]
  pull_request:
    branches: [ main ]

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v5
      
      - name: Build Application
        uses: p6m-actions/dotnet-build@v1
```

### Build with Testing and Coverage

```yaml
name: CI Build with Testing

on:
  push:
    branches: [ main ]

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v5
      
      - name: Build and Test
        id: build
        uses: p6m-actions/dotnet-build@v1
        with:
          dotnet-version: '8.0'
          configuration: 'Release'
          run-tests: true
          collect-coverage: true
          verbosity: 'normal'
      
      - name: Display Results
        run: |
          echo "Build Version: ${{ steps.build.outputs.build-version }}"
          echo "Test Results: ${{ steps.build.outputs.test-results }}"
          echo "Coverage: ${{ steps.build.outputs.coverage-report }}"
```

### Build with Artifact Publishing

```yaml
name: Release Build

on:
  push:
    tags: [ 'v*' ]

jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v5
      
      - name: Build and Publish
        uses: p6m-actions/dotnet-build@v1
        with:
          dotnet-version: '8.0'
          solution-path: './src/MyApp.sln'
          configuration: 'Release'
          run-tests: true
          publish-artifacts: true
          artifact-name: 'release-artifacts'
```

### Multi-Framework Build

```yaml
name: Multi-Framework Build

on:
  push:
    branches: [ main ]

jobs:
  build:
    runs-on: ubuntu-latest
    strategy:
      matrix:
        dotnet-version: ['6.0', '7.0', '8.0']
    steps:
      - uses: actions/checkout@v5
      
      - name: Build with .NET ${{ matrix.dotnet-version }}
        uses: p6m-actions/dotnet-build@v1
        with:
          dotnet-version: ${{ matrix.dotnet-version }}
          run-tests: true
```

## Design

The action's behavior is specified in [Build](docs/design/build.md): the `dotnet` commands it
runs, how it reads the version, and how it computes the test results and coverage. Where this
README and the design document disagree, the design document is the specification.

## Development

The action's logic is `scripts/dotnet-build.sh`, one phase per step of `action.yml`. Its proofs in
`proofs/` run it with a fake `dotnet` on `PATH`, using [Prova](https://github.com/prova-rs/prova),
so nothing is built.

Each normative statement in the design document carries a `<!-- claim: id -->` anchor, and each
proof names the claims it proves with `covers`. The design documents are declared as Prova's spec
source in `.prova/prova.toml`, which links the documents, the claims, and the proofs into one chain.

From the repository root, use the following commands:

- Run the proofs: `prova`
- List claims that no proof covers: `prova owed`
- List proofs that no claim backs: `prova specs backfill`

When you change the action's behavior, update the design document first, then the proof that
covers the claim, then the script. The `Proofs` workflow runs the proofs on every pull request.
