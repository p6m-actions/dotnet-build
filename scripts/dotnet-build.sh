#!/usr/bin/env bash
# The logic of p6m-actions/dotnet-build, one phase per invocation:
#
#   dotnet-build.sh restore | build | version | test | coverage | publish
#
# action.yml runs each phase as its own step. Inputs arrive as INPUT_* environment variables, never
# interpolated into the script, so an input containing a quote or `$(...)` is data, not code:
#
#   INPUT_SOLUTION_PATH     solution file or directory (default ".")
#   INPUT_CONFIGURATION     build configuration (default "Release")
#   INPUT_VERBOSITY         MSBuild verbosity (default "minimal")
#   INPUT_COLLECT_COVERAGE  "true" to collect coverage during the test phase
#   INPUT_TEST_FILTER       a `dotnet test --filter` expression, passed as one argument
#   INPUT_RESULTS_DIR       where the test phase writes results (default "./TestResults")
#   INPUT_PUBLISH_DIR       where the publish phase writes output (default "./publish")
#
# Outputs go to $GITHUB_OUTPUT. The specification is docs/design/build.md.
set -euo pipefail

solution="${INPUT_SOLUTION_PATH:-.}"
configuration="${INPUT_CONFIGURATION:-Release}"
verbosity="${INPUT_VERBOSITY:-minimal}"
results_dir="${INPUT_RESULTS_DIR:-./TestResults}"
publish_dir="${INPUT_PUBLISH_DIR:-./publish}"
output="${GITHUB_OUTPUT:-/dev/null}"

phase="${1:-}"

# Sum one integer attribute over every file given, e.g. `sum_attr total a.trx b.trx`.
# The first occurrence per file only: a trx has one <Counters> element, a cobertura report one
# root <coverage> element.
sum_attr() {
  local attr="$1"; shift
  local total=0 value file
  for file in "$@"; do
    value=$(sed -n "s/.*[[:space:]]${attr}=\"\([0-9][0-9]*\)\".*/\1/p" "$file" | head -n 1)
    total=$((total + ${value:-0}))
  done
  echo "$total"
}

case "$phase" in
  restore)
    echo "Restoring NuGet packages..."
    dotnet restore "$solution" --verbosity "$verbosity"
    ;;

  build)
    echo "Building $solution in $configuration configuration..."
    dotnet build "$solution" --configuration "$configuration" --no-restore --verbosity "$verbosity"
    ;;

  version)
    # Directory.Build.props is the version's source of truth, as in p6m-actions/dotnet-cut-tag.
    # Read the file, never `dotnet run -- --version`: that hangs on web apps (app.Run() never
    # exits) and its "Building..." noise breaks $GITHUB_OUTPUT's one-line value.
    version=""
    if [ -f Directory.Build.props ]; then
      version=$(sed -n 's|.*<VersionPrefix>\([^<]*\)</VersionPrefix>.*|\1|p' Directory.Build.props | head -n 1)
    fi
    version="${version:-1.0.0}"
    echo "version=$version" >> "$output"
    echo "Build version: $version"
    ;;

  test)
    args=(test "$solution" --configuration "$configuration" --no-build --verbosity "$verbosity"
      --logger trx --results-directory "$results_dir")
    if [ "${INPUT_COLLECT_COVERAGE:-false}" = "true" ]; then
      args+=(--collect "XPlat Code Coverage")
    fi
    if [ -n "${INPUT_TEST_FILTER:-}" ]; then
      echo "Applying test filter: $INPUT_TEST_FILTER"
      args+=(--filter "$INPUT_TEST_FILTER")
    fi

    echo "Running tests..."
    # Report the results whether or not the tests passed, then fail the step if they failed.
    status=0
    dotnet "${args[@]}" || status=$?

    trx=()
    if [ -d "$results_dir" ]; then
      while IFS= read -r -d '' f; do trx+=("$f"); done < <(find "$results_dir" -name '*.trx' -print0)
    fi
    if [ "${#trx[@]}" -gt 0 ]; then
      total=$(sum_attr total "${trx[@]}")
      passed=$(sum_attr passed "${trx[@]}")
      failed=$(sum_attr failed "${trx[@]}")
      results="Total: $total, Passed: $passed, Failed: $failed"
    else
      results="No test results found"
    fi
    echo "results=$results" >> "$output"
    echo "Test results: $results"
    exit "$status"
    ;;

  coverage)
    # Line coverage across every cobertura report the test phase wrote: lines covered over lines
    # valid, summed over reports. With no report, or no lines to cover, it's unavailable; a
    # percentage is never reported that wasn't measured.
    reports=()
    if [ -d "$results_dir" ]; then
      while IFS= read -r -d '' f; do reports+=("$f"); done \
        < <(find "$results_dir" -name 'coverage.cobertura.xml' -print0)
    fi
    percentage="unavailable"
    if [ "${#reports[@]}" -gt 0 ]; then
      covered=$(sum_attr lines-covered "${reports[@]}")
      valid=$(sum_attr lines-valid "${reports[@]}")
      if [ "$valid" -gt 0 ]; then
        percentage="$(awk -v c="$covered" -v v="$valid" 'BEGIN { printf "%.1f", 100 * c / v }')%"
      fi
    fi
    echo "percentage=$percentage" >> "$output"
    echo "Line coverage: $percentage"
    ;;

  publish)
    echo "Publishing build artifacts to $publish_dir..."
    dotnet publish "$solution" --configuration "$configuration" --no-build \
      --output "$publish_dir" --verbosity "$verbosity"
    ;;

  *)
    echo "usage: dotnet-build.sh restore|build|version|test|coverage|publish" >&2
    exit 2
    ;;
esac
