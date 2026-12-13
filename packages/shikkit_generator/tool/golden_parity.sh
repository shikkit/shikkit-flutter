#!/usr/bin/env bash
# Golden-parity runner (decision R3). It proves the generator's output does
# not depend on the analyzer version; dart_style is held at one version
# where the resolver allows, so outputs can be compared byte for byte.
#
# Runs the generator golden suite (test/emitter_test.dart, which asserts
# test/golden/) at analyzer 8.1.1 and at the top of the published range,
# then diffs the captured output. Pins live only in scratch copies of this
# package. Pins are direct dependency lines in the scratch pubspec only.
#
# Usage:
#   tool/golden_parity.sh              # newest analyzer below the ceiling that the high Dart SDK can resolve
#   tool/golden_parity.sh 12.1.0       # explicit high analyzer version
#
# Toolchains (this FVM build cannot `fvm spawn <ver> -- dart`):
#   low  — ~/fvm/versions/3.32.8/bin/dart  (Dart 3.8.1, analyzer 8.1.1)
#   high — ~/fvm/versions/3.41.0/bin/dart  (Dart 3.11, analyzer 12/13/14)
set -euo pipefail

PKG="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "$PKG/../.." && pwd)"
ANNOTATIONS="$REPO/packages/shikkit_annotations"
DART_LOW="${DART_LOW:-$HOME/fvm/versions/3.32.8/bin/dart}"
DART_HIGH="${DART_HIGH:-$HOME/fvm/versions/3.41.0/bin/dart}"
LOW_ANALYZER="8.1.1"

if [[ ! -x "$DART_LOW" || ! -x "$DART_HIGH" ]]; then
  echo "missing dart toolchains: $DART_LOW or $DART_HIGH" >&2
  exit 1
fi

ceiling_major() {
  python3 - "$PKG/pubspec.yaml" <<'PY'
import re, sys
text = open(sys.argv[1]).read()
m = re.search(r'^\s*analyzer:\s*.*<(\d+)\.0\.0', text, re.M)
if not m:
    sys.exit("analyzer upper bound not found")
# newest stable major strictly below the ceiling
print(int(m.group(1)) - 1)
PY
}

latest_analyzer() {
  local major="$1" sdk="$2"
  python3 - "$major" "$sdk" <<'PY'
import json, sys, urllib.request
major, sdk = sys.argv[1], sys.argv[2]

def parse(ver):
    return tuple(int(p) for p in ver.split("-")[0].split("."))

def sdk_allows(constraint, sdk_ver):
    constraint = constraint.strip()
    if constraint.startswith("^"):
        low = parse(constraint[1:])
        cur = parse(sdk_ver)
        # caret on >=1.0.0: >=low <next major
        return cur[0] == low[0] and cur >= low
    raise SystemExit(f"unsupported sdk constraint {constraint}")

data = json.load(urllib.request.urlopen("https://pub.dev/api/packages/analyzer"))
cands = []
for entry in data["versions"]:
    ver = entry["version"]
    if "-" in ver or ver.split(".")[0] != major:
        continue
    env = entry["pubspec"].get("environment", {}).get("sdk", "")
    if sdk_allows(env, sdk):
        cands.append(parse(ver))
if not cands:
    sys.exit(f"no analyzer {major}.x resolves on Dart {sdk}")
cands.sort()
print(".".join(str(p) for p in cands[-1]))
PY
}

if [[ $# -ge 1 ]]; then
  HIGH_ANALYZER="$1"
else
  HIGH_SDK="$("$DART_HIGH" --version 2>&1 | sed -n 's/.*version: \([0-9][0-9.]*\).*/\1/p')"
  HIGH_ANALYZER="$(latest_analyzer "$(ceiling_major)" "$HIGH_SDK")"
fi

lock_version() {
  local lock="$1" name="$2"
  python3 - "$lock" "$name" <<'PY'
import re, sys
text = open(sys.argv[1]).read()
name = sys.argv[2]
m = re.search(rf'\n  {re.escape(name)}:\n(?:.*\n)*?    version: "([^"]+)"', text)
if not m:
    sys.exit(f"{name} not in lock")
print(m.group(1))
PY
}

# Strip trailing whitespace and collapse consecutive blank lines.
normalize() {
  python3 - "$1" <<'PY'
import sys
text = open(sys.argv[1]).read().replace("\r\n", "\n").replace("\r", "\n")
lines = [line.rstrip() for line in text.split("\n")]
out = []
blank = False
for line in lines:
    if line == "":
        if blank:
            continue
        blank = True
    else:
        blank = False
    out.append(line)
sys.stdout.write("\n".join(out))
if out and out[-1] != "":
    sys.stdout.write("\n")
PY
}

SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/shikkit-parity.XXXXXX")"
cleanup() { rm -rf "$SCRATCH"; }
trap cleanup EXIT

prepare() {
  local dest="$1" analyzer="$2" dart_style="${3:-}"
  mkdir -p "$dest"
  tar -C "$PKG" \
    --exclude .dart_tool \
    --exclude build \
    --exclude .parity_scratch \
    -cf - . | tar -C "$dest" -xf -
  rm -f "$dest/pubspec.lock"
  python3 - "$dest/pubspec.yaml" "$dest/pubspec_overrides.yaml" "$analyzer" "$dart_style" "$ANNOTATIONS" <<'PY'
import re, sys
path, overrides_path, analyzer, dart_style, annotations = sys.argv[1:]
text = open(path).read()
text, n = re.subn(r'^  analyzer:.*$', f'  analyzer: {analyzer}', text, count=1, flags=re.M)
if n != 1:
    sys.exit('analyzer dependency line not found')
if dart_style:
    text, n = re.subn(r'^  dart_style:.*$', f'  dart_style: {dart_style}', text, count=1, flags=re.M)
    if n != 1:
        sys.exit('dart_style dependency line not found')
key = 'dependency' + '_overrides'
if re.search(r'(?m)^' + key + r'\s*:', text):
    sys.exit('scratch pubspec must not add an overrides section')
open(path, 'w').write(text)
overrides = open(overrides_path).read()
overrides, n = re.subn(
    r'path:\s*\.\./shikkit_annotations',
    'path: ' + annotations,
    overrides,
    count=1,
)
if n != 1:
    sys.exit('annotations override path not found')
open(overrides_path, 'w').write(overrides)
PY
}

# Flutter 3.32.8 ships frontend_server_aot.dart.snapshot only. pub downgrade
# selects frontend_server_client 3.2.0, which still launches the removed JIT
# snapshot, so the suite cannot start. 4.0.0 is inside test_core's constraint
# and uses the AOT snapshot. Upgrading that one package does not move
# analyzer or dart_style.
ensure_test_compiler() {
  local dest="$1" dart="$2"
  local jit="$HOME/fvm/versions/3.32.8/bin/cache/dart-sdk/bin/snapshots/frontend_server.dart.snapshot"
  if [[ -f "$jit" ]]; then
    return 0
  fi
  echo "== $dest: upgrading frontend_server_client so tests can launch the AOT snapshot"
  (cd "$dest" && "$dart" pub upgrade frontend_server_client)
}

run_one() {
  local label="$1" dest="$2" dart="$3" capture="$4" resolve="${5:-get}"
  echo "== $label: pub $resolve ($dart)"
  (cd "$dest" && "$dart" pub "$resolve")
  if [[ "$resolve" == downgrade ]]; then
    ensure_test_compiler "$dest" "$dart"
  fi
  local analyzer dart_style
  analyzer="$(lock_version "$dest/pubspec.lock" analyzer)"
  dart_style="$(lock_version "$dest/pubspec.lock" dart_style)"
  echo "== $label resolved analyzer $analyzer, dart_style $dart_style, source_gen $(lock_version "$dest/pubspec.lock" source_gen)"
  echo "== $label: dart analyze"
  (cd "$dest" && "$dart" analyze)
  echo "== $label: dart test"
  local status=0
  (
    cd "$dest"
    SHIKKIT_REPO_ROOT="$REPO" GOLDEN_CAPTURE_DIR="$capture" "$dart" test
  ) || status=$?
  echo "$analyzer" >"$capture/../${label}.analyzer"
  echo "$dart_style" >"$capture/../${label}.dart_style"
  echo "$status" >"$capture/../${label}.test_status"
  echo "== $label tests exit $status"
}

LOW_DIR="$SCRATCH/low"
HIGH_DIR="$SCRATCH/high"
LOW_OUT="$SCRATCH/out-low"
HIGH_OUT="$SCRATCH/out-high"
mkdir -p "$LOW_OUT" "$HIGH_OUT"

prepare "$LOW_DIR" "$LOW_ANALYZER"
run_one low "$LOW_DIR" "$DART_LOW" "$LOW_OUT" downgrade
PINNED_STYLE="$(cat "$SCRATCH/low.dart_style")"

echo "== trying high analyzer $HIGH_ANALYZER with dart_style $PINNED_STYLE"
prepare "$HIGH_DIR" "$HIGH_ANALYZER" "$PINNED_STYLE"
STYLE_HELD=1
if ! (cd "$HIGH_DIR" && "$DART_HIGH" pub get); then
  echo "== dart_style $PINNED_STYLE does not resolve with analyzer $HIGH_ANALYZER; falling back to ^3.1.2"
  STYLE_HELD=0
  prepare "$HIGH_DIR" "$HIGH_ANALYZER"
  (cd "$HIGH_DIR" && "$DART_HIGH" pub get)
fi
HIGH_STYLE="$(lock_version "$HIGH_DIR/pubspec.lock" dart_style)"
echo "== high resolved analyzer $(lock_version "$HIGH_DIR/pubspec.lock" analyzer), dart_style $HIGH_STYLE, source_gen $(lock_version "$HIGH_DIR/pubspec.lock" source_gen)"
echo "== high: dart analyze"
(cd "$HIGH_DIR" && "$DART_HIGH" analyze)
high_status=0
  (
    cd "$HIGH_DIR"
    SHIKKIT_REPO_ROOT="$REPO" GOLDEN_CAPTURE_DIR="$HIGH_OUT" "$DART_HIGH" test
  ) || high_status=$?
echo "$high_status" >"$SCRATCH/high.test_status"
echo "== high tests exit $high_status"

low_status="$(cat "$SCRATCH/low.test_status")"
mode="byte-exact"
failed=0
shopt -s nullglob
low_files=("$LOW_OUT"/*)
if [[ ${#low_files[@]} -eq 0 ]]; then
  echo "no captured output from the low run" >&2
  exit 1
fi

for src in "${low_files[@]}"; do
  name="$(basename "$src")"
  dst="$HIGH_OUT/$name"
  if [[ ! -f "$dst" ]]; then
    echo "MISSING high capture: $name" >&2
    failed=1
    continue
  fi
  if cmp -s "$src" "$dst"; then
    continue
  fi
  norm_low="$(mktemp)"
  norm_high="$(mktemp)"
  normalize "$src" >"$norm_low"
  normalize "$dst" >"$norm_high"
  if cmp -s "$norm_low" "$norm_high"; then
    echo "whitespace-only difference: $name"
    if [[ "$mode" == "byte-exact" ]]; then
      mode="whitespace-normalized"
    fi
  else
    echo "CONTENT difference: $name" >&2
    diff -u "$norm_low" "$norm_high" || true
    failed=1
    mode="content-diff"
  fi
  rm -f "$norm_low" "$norm_high"
done
for src in "$HIGH_OUT"/*; do
  name="$(basename "$src")"
  if [[ ! -f "$LOW_OUT/$name" ]]; then
    echo "MISSING low capture: $name" >&2
    failed=1
  fi
done

if [[ "$STYLE_HELD" -eq 1 && "$low_status" -ne 0 ]]; then
  echo "low tests failed while dart_style was held at $PINNED_STYLE" >&2
  failed=1
fi
if [[ "$STYLE_HELD" -eq 1 && "$high_status" -ne 0 ]]; then
  echo "high tests failed while dart_style was held at $PINNED_STYLE" >&2
  failed=1
fi
if [[ "$STYLE_HELD" -eq 0 && "$low_status" -ne 0 ]]; then
  echo "low tests failed" >&2
  failed=1
fi
# Fallback mode: golden byte asserts may fail when dart_style differs.
# Content equality (above) is the gate. A non-golden test failure still
# matters — emitter captures would be missing and the diff already failed.
# errors_test failures produce no capture gap, so require a green run of
# every test file other than the golden byte asserts when styles differ.
if [[ "$STYLE_HELD" -eq 0 && "$high_status" -ne 0 ]]; then
  echo "== high suite failed under differing dart_style; rechecking non-golden tests"
  non_golden=0
  (
    cd "$HIGH_DIR"
    SHIKKIT_REPO_ROOT="$REPO" "$DART_HIGH" test test/errors_test.dart
  ) || non_golden=$?
  if [[ "$non_golden" -ne 0 ]]; then
    echo "non-golden tests failed at analyzer $HIGH_ANALYZER" >&2
    failed=1
  fi
fi

echo "PARITY mode=$mode style_held=$STYLE_HELD low_analyzer=$LOW_ANALYZER high_analyzer=$HIGH_ANALYZER low_dart_style=$PINNED_STYLE high_dart_style=$HIGH_STYLE low_tests=$low_status high_tests=$high_status"
if [[ "$failed" -ne 0 ]]; then
  exit 1
fi
