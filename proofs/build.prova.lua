-- Proofs for scripts/dotnet-build.sh and the steps in action.yml that run it.
--
-- Each proof runs one phase of the script in a scratch repository with a fake `dotnet` first on
-- PATH. The fake records every command it's given, one argument per field, and for `dotnet test`
-- writes the .trx results and cobertura coverage reports a real run would, as the proof asks.
--
-- BUILD_SCRIPT points the suite at another copy of the script (to see a proof go red against the
-- version before a fix).

local SCRIPT = os.getenv("BUILD_SCRIPT") or (prova.root .. "/scripts/dotnet-build.sh")
local D = "docs/design/build.md#"

-- The fake dotnet. Each call appends one line to $FAKE_LOG: its arguments joined by the unit
-- separator (\31), so an argument with spaces or quotes stays one field. For `test`:
--   FAKE_TRX       space-separated "total:passed:failed" triples, one .trx file each
--   FAKE_COBERTURA space-separated "covered:valid" pairs, one coverage.cobertura.xml each
--   FAKE_TEST_EXIT the exit code `dotnet test` returns (default 0)
local FAKE = [=[#!/usr/bin/env bash
( IFS=$'\037'; printf '%s\n' "$*" ) >> "$FAKE_LOG"
if [ "$1" = "test" ]; then
  results=""
  prev=""
  for a in "$@"; do
    [ "$prev" = "--results-directory" ] && results="$a"
    prev="$a"
  done
  mkdir -p "$results"
  i=0
  for triple in ${FAKE_TRX:-}; do
    i=$((i + 1))
    IFS=: read -r total passed failed <<< "$triple"
    printf '<TestRun>\n  <ResultSummary outcome="Completed">\n    <Counters total="%s" executed="%s" passed="%s" failed="%s" error="0" />\n  </ResultSummary>\n</TestRun>\n' \
      "$total" "$total" "$passed" "$failed" > "$results/run$i.trx"
  done
  j=0
  for pair in ${FAKE_COBERTURA:-}; do
    j=$((j + 1))
    IFS=: read -r covered valid <<< "$pair"
    mkdir -p "$results/guid$j"
    printf '<?xml version="1.0"?>\n<coverage line-rate="0.5" branch-rate="0" lines-covered="%s" lines-valid="%s" version="1.9">\n</coverage>\n' \
      "$covered" "$valid" > "$results/guid$j/coverage.cobertura.xml"
  done
  exit "${FAKE_TEST_EXIT:-0}"
fi
exit 0
]=]

local function lines(s)
  local out = {}
  for l in (s or ""):gmatch("[^\n]+") do out[#out + 1] = l end
  return out
end

local function split(s, sep)
  local out = {}
  for field in (s .. sep):gmatch("(.-)" .. sep) do out[#out + 1] = field end
  return out
end

-- A scratch repository with the fake dotnet on PATH.
local function world(t)
  local root = t:tempdir("world")
  local w = { root = root, repo = root .. "/repo", bin = root .. "/bin", log = root .. "/dotnet.log" }
  fs.mkdir(w.repo)
  fs.mkdir(w.bin)
  fs.write(w.bin .. "/dotnet", FAKE)
  shell.run({ "chmod", "+x", w.bin .. "/dotnet" }, { check = true })
  fs.write(w.log, "")

  -- Run one phase. env: INPUT_* and FAKE_* overrides.
  function w.run(phase, env)
    local output = root .. "/github_output"
    fs.write(output, "")
    local e = {
      PATH = w.bin .. ":" .. (os.getenv("PATH") or "/usr/bin:/bin"),
      GITHUB_OUTPUT = output,
      FAKE_LOG = w.log,
    }
    for k, v in pairs(env or {}) do e[k] = v end
    local r = shell.run({ "bash", SCRIPT, phase }, { cwd = w.repo, env = e, merge_stderr = true, timeout = "30s" })
    local out = {}
    for _, l in ipairs(lines(fs.read(output))) do
      local k, v = l:match("^([%w_%-]+)=(.*)$")
      if k then out[k] = v end
    end
    return { code = r.code, log = r.stdout, out = out }
  end

  -- Every dotnet command so far, each a list of its arguments.
  function w.calls()
    local out = {}
    for _, l in ipairs(lines(fs.read(w.log))) do out[#out + 1] = split(l, "\31") end
    return out
  end

  return w
end

local function has_seq(list, seq)
  for i = 1, #list - #seq + 1 do
    local ok = true
    for j = 1, #seq do
      if list[i + j - 1] ~= seq[j] then ok = false break end
    end
    if ok then return true end
  end
  return false
end

local function joined(list) return table.concat(list, " ") end

local function opts(covers)
  return { requires = { "bash" }, covers = covers }
end

-- ── the steps ────────────────────────────────────────────────────────────────────────────────

prova.test("action.yml runs each phase, in order, under its condition", opts({ D .. "steps-wired" }), function(t)
  local action = fs.read(prova.root .. "/action.yml")
  local order = {}
  for phase in action:gmatch('scripts/dotnet%-build%.sh" (%a+)') do order[#order + 1] = phase end
  t:expect(joined(order)):equals("restore build version test coverage publish")

  -- Each run line hands nothing but the phase to the script: no input is interpolated into bash.
  for run in action:gmatch("run: ([^\n]+)") do
    t:expect(run, "a run line interpolates an expression"):never():contains("${{")
  end

  local function block(phase)
    local s = action:find('scripts/dotnet%-build%.sh" ' .. phase)
    local start = 1
    for i in action:gmatch("()    %- name:") do
      if i < s then start = i end
    end
    return action:sub(start, s)
  end
  t:expect(block("test")):contains("if: inputs.run-tests == 'true'")
  t:expect(block("coverage")):contains("if: inputs.collect-coverage == 'true' && inputs.run-tests == 'true'")
  t:expect(block("publish")):contains("if: inputs.publish-artifacts == 'true'")
  for _, phase in ipairs({ "restore", "build", "version" }) do
    t:expect(block(phase), phase .. " runs unconditionally"):never():contains("if:")
  end
  for _, phase in ipairs(order) do
    local b = block(phase)
    for _, var in ipairs({ "INPUT_SOLUTION_PATH: ${{ inputs.solution-path }}",
      "INPUT_CONFIGURATION: ${{ inputs.configuration }}", "INPUT_VERBOSITY: ${{ inputs.verbosity }}",
      "INPUT_COLLECT_COVERAGE: ${{ inputs.collect-coverage }}", "INPUT_TEST_FILTER: ${{ inputs.test-filter }}" }) do
      t:expect(b, phase .. " passes " .. var):contains(var)
    end
  end
end)

-- ── inputs are data ──────────────────────────────────────────────────────────────────────────

prova.test("a filter carrying quotes and $(...) is one argument, never run", opts({ D .. "inputs-are-data" }), function(t)
  local w = world(t)
  local marker = w.root .. "/pwned"
  local filter = "Category!=Integration\" && $(touch " .. marker .. ") && 'x"
  local r = w.run("test", { INPUT_TEST_FILTER = filter, FAKE_TRX = "1:1:0" })
  t:expect(r.code, r.log):equals(0)
  t:expect(fs.exists(marker), "the filter ran as shell code"):is_false()
  local call = w.calls()[1]
  t:expect(has_seq(call, { "--filter", filter }), joined(call)):is_true()
end)

prova.test("a solution path with spaces is one argument", opts({ D .. "inputs-are-data" }), function(t)
  local w = world(t)
  t:expect(w.run("restore", { INPUT_SOLUTION_PATH = "src/My App.sln" }).code):equals(0)
  t:expect(w.calls()[1][2]):equals("src/My App.sln")
end)

-- ── restore, build and publish ───────────────────────────────────────────────────────────────

prova.test("restore, then build without restoring, with the defaults", opts({ D .. "restore-then-build" }), function(t)
  local w = world(t)
  t:expect(w.run("restore").code):equals(0)
  t:expect(w.run("build").code):equals(0)
  local calls = w.calls()
  t:expect(joined(calls[1])):equals("restore . --verbosity minimal")
  t:expect(joined(calls[2])):equals("build . --configuration Release --no-restore --verbosity minimal")
end)

prova.test("restore and build take the solution, configuration and verbosity", opts({ D .. "restore-then-build" }), function(t)
  local w = world(t)
  local env = { INPUT_SOLUTION_PATH = "src/App.sln", INPUT_CONFIGURATION = "Debug", INPUT_VERBOSITY = "detailed" }
  w.run("restore", env)
  w.run("build", env)
  local calls = w.calls()
  t:expect(joined(calls[1])):equals("restore src/App.sln --verbosity detailed")
  t:expect(joined(calls[2])):equals("build src/App.sln --configuration Debug --no-restore --verbosity detailed")
end)

prova.test("publish writes ./publish without rebuilding", opts({ D .. "publish-without-rebuilding" }), function(t)
  local w = world(t)
  t:expect(w.run("publish", { INPUT_CONFIGURATION = "Debug" }).code):equals(0)
  t:expect(joined(w.calls()[1])):equals("publish . --configuration Debug --no-build --output ./publish --verbosity minimal")
  local action = fs.read(prova.root .. "/action.yml")
  t:expect(action):contains("name: ${{ inputs.artifact-name }}\n        path: ./publish")
end)

-- ── the version ──────────────────────────────────────────────────────────────────────────────

prova.test("the version is the first VersionPrefix in Directory.Build.props", opts({ D .. "version-from-props" }), function(t)
  local w = world(t)
  fs.write(w.repo .. "/Directory.Build.props",
    "<Project>\n  <PropertyGroup>\n    <VersionPrefix>2.7.1</VersionPrefix>\n  </PropertyGroup>\n" ..
    "  <PropertyGroup Condition=\"x\"><VersionPrefix>9.9.9</VersionPrefix></PropertyGroup>\n</Project>\n")
  local r = w.run("version")
  t:expect(r.code, r.log):equals(0)
  t:expect(r.out.version):equals("2.7.1")
  t:expect(#w.calls(), "reading the version runs no dotnet"):equals(0)
end)

prova.test("without a props file or a VersionPrefix, the version is 1.0.0", opts({ D .. "version-default" }), function(t)
  local w = world(t)
  t:expect(w.run("version").out.version):equals("1.0.0")
  fs.write(w.repo .. "/Directory.Build.props", "<Project><PropertyGroup /></Project>\n")
  t:expect(w.run("version").out.version):equals("1.0.0")
end)

-- ── tests ────────────────────────────────────────────────────────────────────────────────────

prova.test("the test command, and what coverage and a filter add", opts({ D .. "test-command" }), function(t)
  local w = world(t)
  w.run("test", { FAKE_TRX = "1:1:0" })
  w.run("test", { INPUT_COLLECT_COVERAGE = "true", INPUT_TEST_FILTER = "Category!=Slow", FAKE_TRX = "1:1:0" })
  local calls = w.calls()
  t:expect(joined(calls[1])):equals(
    "test . --configuration Release --no-build --verbosity minimal --logger trx --results-directory ./TestResults")
  t:expect(has_seq(calls[1], { "--collect" }), "coverage off adds no --collect"):is_false()
  t:expect(has_seq(calls[2], { "--collect", "XPlat Code Coverage" }), joined(calls[2])):is_true()
  t:expect(has_seq(calls[2], { "--filter", "Category!=Slow" }), joined(calls[2])):is_true()
end)

prova.test("results are summed over every test project's .trx", opts({ D .. "results-summed" }), function(t)
  local w = world(t)
  local r = w.run("test", { FAKE_TRX = "5:5:0 3:3:0 2:2:0" })
  t:expect(r.code, r.log):equals(0)
  t:expect(r.out.results):equals("Total: 10, Passed: 10, Failed: 0")
end)

prova.test("with no .trx, the results say so", opts({ D .. "no-results" }), function(t)
  local w = world(t)
  local r = w.run("test", {})
  t:expect(r.code, r.log):equals(0)
  t:expect(r.out.results):equals("No test results found")
end)

prova.test("failed tests report their results, then fail the step", opts({ D .. "failed-tests-fail-the-step" }), function(t)
  local w = world(t)
  local r = w.run("test", { FAKE_TRX = "4:3:1", FAKE_TEST_EXIT = "1" })
  t:expect(r.code):equals(1)
  t:expect(r.out.results):equals("Total: 4, Passed: 3, Failed: 1")
end)

-- ── coverage ─────────────────────────────────────────────────────────────────────────────────

prova.test("coverage is lines covered over lines valid, across reports", opts({ D .. "coverage-measured" }), function(t)
  local w = world(t)
  w.run("test", { INPUT_COLLECT_COVERAGE = "true", FAKE_TRX = "1:1:0", FAKE_COBERTURA = "50:100 30:50" })
  local r = w.run("coverage", {})
  t:expect(r.code, r.log):equals(0)
  -- (50 + 30) / (100 + 50) = 53.3%, not the mean of 50% and 60%.
  t:expect(r.out.percentage):equals("53.3%")
end)

prova.test("a single report's coverage, to one decimal", opts({ D .. "coverage-measured" }), function(t)
  local w = world(t)
  w.run("test", { FAKE_COBERTURA = "853:1000" })
  t:expect(w.run("coverage", {}).out.percentage):equals("85.3%")
end)

prova.test("no report, or nothing to cover, is unavailable, never a number", opts({ D .. "coverage-never-invented" }), function(t)
  local w = world(t)
  t:expect(w.run("coverage", {}).out.percentage):equals("unavailable")
  w.run("test", { FAKE_COBERTURA = "0:0" })
  t:expect(w.run("coverage", {}).out.percentage):equals("unavailable")
end)
