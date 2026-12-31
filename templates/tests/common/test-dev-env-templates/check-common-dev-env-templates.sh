#!/usr/bin/env bash
set -uo pipefail
# Full stderr of every failing nix call goes into the test log (CI artifact + local
# ~/.local/state/nix-tests/); a no-op unless run via run-test.py. See the file.
source "$(dirname "${BASH_SOURCE[0]}")/../../lib/evidence.sh"
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../../../.." && pwd)"
TPL="$ROOT/templates/krit/dev-environments"

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BOLD='\033[1m'; DIM='\033[2m'; NC='\033[0m'

PASS=0
FAIL=0
declare -a FAILURES=()

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

REV="$(jq -r '. as $l | $l.nodes.root.inputs.nixpkgs
  | if type == "array" then reduce .[] as $k ("root"; $l.nodes[.].inputs[$k]) else . end
  | $l.nodes[.].locked.rev // empty' "$ROOT/flake.lock")"
if [[ -z "$REV" || "$REV" == "null" ]]; then
  echo "FAIL: cannot resolve the root nixpkgs input rev from flake.lock" >&2
  exit 1
fi
NIXPKGS="github:NixOS/nixpkgs/$REV"
SUMMARY_EXPR="$(cat "$DIR/01-scenario-dev-env-templates.nix")"
SUPPORTED=(x86_64-linux aarch64-linux aarch64-darwin)

TEMPLATES=(
  language-combined/cs-cheat-sheets
  language-combined/cs-notes
  language-combined/sql
  language-combined/web-development/fullstack
  language-specific/c-cpp
  language-specific/go
  language-specific/haskell
  language-specific/java
  language-specific/jupyter
  language-specific/latex
  language-specific/nix
  language-specific/node
  language-specific/php
  language-specific/python
  language-specific/r
  language-specific/rust
  language-specific/shell
  language-specific/swift
  language-specific/typst
)

# No associative arrays: macOS runners have bash 3.2.
url_of() {
  case "$1" in
    language-combined/web-development/fullstack) echo "github:nixos/nixpkgs/nixos-unstable" ;;
    *) echo "https://flakehub.com/f/NixOS/nixpkgs/0.1" ;;
  esac
}

shells_of() {
  case "$1" in
    language-specific/java) echo "default jdk25" ;;
    *) echo "default" ;;
  esac
}

pkgs_of() {
  case "$1" in
    language-combined/cs-cheat-sheets) echo "typst typstyle tinymist tectonic-wrapped pandoc-cli pandoc-crossref poppler-utils imagemagick qpdf graphviz gnuplot python3" ;;
    language-combined/cs-notes) echo "typst typstyle tinymist tectonic-wrapped pandoc-cli pandoc-crossref graphviz plantuml gnuplot poppler-utils python3" ;;
    language-combined/sql) echo "python3 sqlite postgresql litecli pgcli usql sqlfluff csvkit jq duckdb dbmate pspg" ;;
    language-combined/web-development/fullstack) echo "nodejs typescript python3 openjdk|zulu-ca-jdk kotlin maven gradle composer ruby dotnet-sdk|dotnet-sdk-wrapped go gopls postgresql mongosh sqlite prettier" ;;
    language-specific/c-cpp) echo "clang-tools cmake cppcheck doxygen gtest lcov vcpkg ninja" ;;
    language-specific/go) echo "go gopls gotools golangci-lint delve" ;;
    language-specific/haskell) echo "cabal-install ghc haskell-language-server ormolu hlint" ;;
    language-specific/java) echo "openjdk|zulu-ca-jdk gradle maven lombok jdt-language-server google-java-format" ;;
    language-specific/jupyter) echo "poetry python3 ruff ipykernel pip venv-shell-hook nbstripout" ;;
    language-specific/latex) echo "pandoc-cli texlive texlab tectonic-wrapped" ;;
    language-specific/nix) echo "nixd nixfmt statix nix-tests deadnix" ;;
    language-specific/node) echo "eslint nodejs pnpm prettier typescript typescript-language-server" ;;
    language-specific/php) echo "php-with-extensions composer phpactor phpstan" ;;
    language-specific/python) echo "python3 numpy venv-shell-hook pyright ruff pytest" ;;
    language-specific/r) echo "R pandoc-cli texlive" ;;
    language-specific/rust) echo "rust-mixed openssl pkg-config-wrapper cargo-deny cargo-nextest cargo-watch rust-analyzer" ;;
    language-specific/shell) echo "ShellCheck shfmt bash-language-server bats" ;;
    language-specific/swift) echo "swift swiftpm sourcekit-lsp swiftlint" ;;
    language-specific/typst) echo "typst typstyle typstwriter tinymist prettypst utpm" ;;
  esac
}

systems_of() { echo "${SUPPORTED[*]}"; }

# lint_hook <text>: prints problems, empty output means clean
lint_hook() {
  local text="$1" f="$WORK/hook.sh" err
  printf '%s' "$text" > "$f"
  err="$(bash -n "$f" 2>&1)" || true
  [[ -n "$err" ]] && printf '%s\n' "$err"
  local line delim
  local re='<<-?[[:space:]]*['\''"]?([A-Za-z_][A-Za-z0-9_]*)'
  while IFS= read -r line; do
    if [[ "$line" =~ $re ]]; then
      delim="${BASH_REMATCH[1]}"
      grep -qxF "$delim" "$f" || printf "heredoc terminator '%s' never appears at column 0\n" "$delim"
    fi
  done < "$f"
}

record() {
  local label="$1" detail="$2"
  printf "  %-66s " "$label"
  if [[ -z "$detail" ]]; then
    printf "${GREEN}PASS${NC}\n"
    PASS=$((PASS + 1))
  else
    printf "${RED}FAIL${NC}\n"
    FAIL=$((FAIL + 1))
    FAILURES+=("$label|$detail")
  fi
}

eval_template() {
  local t="$1" out="$WORK/$(echo "$t" | tr '/' '_').json" err="$WORK/$(echo "$t" | tr '/' '_').err"
  nix eval --json --no-write-lock-file --override-input nixpkgs "$NIXPKGS" \
    "path:$TPL/$t#devShells" --apply "$SUMMARY_EXPR" > "$out" 2> "$err" || rm -f "$out"
}
json_of() { echo "$WORK/$(echo "$1" | tr '/' '_').json"; }
err_of() { echo "$WORK/$(echo "$1" | tr '/' '_').err"; }

sys_json() { systems_of "$1" | tr ' ' '\n' | jq -R . | jq -sc .; }

echo ""
echo -e "${BOLD}=== dev-environment template flakes (nixpkgs ${REV:0:12}) ===${NC}"

echo -e "\n${BOLD}registry${NC}"
found="$(cd "$TPL" && find . -name flake.nix | sed 's|^\./||; s|/flake.nix$||' | sort)"
registered="$(printf '%s\n' "${TEMPLATES[@]}" | sort)"
detail=""
[[ "$found" == "$registered" ]] || detail="$(diff <(echo "$registered") <(echo "$found") | grep '^[<>]' | tr '\n' ' ')"
record "every template flake on disk is covered (and vice versa)" "$detail"

echo -e "\n${BOLD}nixpkgs input url${NC}"
for t in "${TEMPLATES[@]}"; do
  want="$(url_of "$t")"
  got="$(grep -oE 'nixpkgs\.url = "[^"]+"' "$TPL/$t/flake.nix" | head -1 | sed -E 's/.*"([^"]+)"/\1/')"
  detail=""
  [[ "$got" == "$want" ]] || detail="nixpkgs url is '$got', expected '$want'"
  record "$t" "$detail"
done

echo -e "\n${BOLD}evaluating templates (override nixpkgs with locked rev)${NC}"
for t in "${TEMPLATES[@]}"; do
  eval_template "$t"
  if [[ -f "$(json_of "$t")" ]]; then
    echo -e "  ${DIM}evaluated $t${NC}"
  else
    echo -e "  ${DIM}evaluation FAILED $t${NC}"
  fi
done

echo -e "\n${BOLD}devShells instantiate on supported systems${NC}"
for t in "${TEMPLATES[@]}"; do
  j="$(json_of "$t")"
  if [[ ! -f "$j" ]]; then
    record "$t" "template eval error: $(grep -E 'error:' "$(err_of "$t")" | head -2 | tr '\n' ' ')"
    continue
  fi
  bad="$(jq -r --argjson s "$(sys_json "$t")" '. as $r | $s[] as $sys | ($r[$sys] // {}) | to_entries[] | select(.value.drv.ok | not) | "\($sys)/\(.key)"' "$j" | tr '\n' ' ')"
  empty="$(jq -r --argjson s "$(sys_json "$t")" '. as $r | $s[] | select(($r[.] // {}) == {})' "$j" | tr '\n' ' ')"
  extra="$(jq -r --argjson s "$(sys_json "$t")" 'keys[] | select(. as $k | $s | index($k) | not)' "$j" | tr '\n' ' ')"
  detail=""
  [[ -n "$bad" ]] && detail="not instantiable: $bad"
  [[ -n "$empty" ]] && detail="$detail no devShells for: $empty"
  [[ -n "$extra" ]] && detail="$detail unexpected systems: $extra"
  record "$t" "$detail"
done

echo -e "\n${BOLD}systems advertised by templates${NC}"
detail=""
for t in "${TEMPLATES[@]}"; do
  grep -q 'x86_64-darwin' "$TPL/$t/flake.nix" && detail="$detail $t"
  j="$(json_of "$t")"
  [[ -f "$j" ]] || continue
  jq -e 'has("x86_64-darwin") | not' "$j" > /dev/null || detail="$detail $t(devShells)"
done
record "no template advertises x86_64-darwin" "${detail:+x86_64-darwin still present in:$detail}"

echo -e "\n${BOLD}expected tools present (x86_64-linux, aarch64-linux, aarch64-darwin)${NC}"
for t in "${TEMPLATES[@]}"; do
  j="$(json_of "$t")"
  [[ -f "$j" ]] || { record "$t" "template eval error"; continue; }
  for shell in $(shells_of "$t"); do
    missing="$(jq -r --arg want "$(pkgs_of "$t")" --arg sh "$shell" --argjson s "$(sys_json "$t")" '
      . as $r | ($want | split(" ")) as $w
      | $s[] as $sys
      | ($r[$sys][$sh].pkgs.v // []) as $have
      | $w[] | select(. as $n | ($n | split("|")) as $alts | any($alts[]; . as $a | $have | index($a)) | not) | "\($sys):\(.)"' "$j" | tr '\n' ' ')"
    label="$t"
    [[ "$shell" == default ]] || label="$t ($shell)"
    record "$label" "${missing:+missing: $missing}"
  done
done

echo -e "\n${BOLD}shellHook / postShellHook are valid bash (x86_64-linux)${NC}"
for t in "${TEMPLATES[@]}"; do
  j="$(json_of "$t")"
  [[ -f "$j" ]] || { record "$t" "template eval error"; continue; }
  detail=""
  while IFS= read -r shell; do
    for attr in shellHook postShellHook; do
      text="$(jq -r --arg sh "$shell" --arg a "$attr" '.["x86_64-linux"][$sh][$a].v // ""' "$j")"
      [[ -z "$text" ]] && continue
      probs="$(lint_hook "$text")"
      [[ -n "$probs" ]] && detail="$detail [$shell.$attr: $(echo "$probs" | head -2 | tr '\n' ' ')]"
    done
  done < <(jq -r '.["x86_64-linux"] | keys[]' "$j")
  record "$t" "$detail"
done

echo -e "\n${BOLD}hook lint controls${NC}"
good=$'f() {\n  cat <<EOF\nx\nEOF\n}\nf\n'
bad=$'f() {\n  cat <<EOF\n  x\n  EOF\n}\nf\n'
record "lint accepts a heredoc closed at column 0" "$(lint_hook "$good")"
detail=""
[[ -n "$(lint_hook "$bad")" ]] || detail="lint did not flag an indented heredoc terminator"
record "lint flags an indented heredoc terminator" "$detail"

echo -e "\n${BOLD}python${NC}"
pj="$(json_of language-specific/python)"
if [[ -f "$pj" ]]; then
  for pair in default:3.15 py314:3.14 py313:3.13 py312:3.12; do
    shell="${pair%%:*}" want="${pair##*:}"
    got="$(jq -r --arg sh "$shell" '.["x86_64-linux"][$sh].postShellHook.v // "" | capture("rebuild for version (?<v>[^\\s]+)").v // ""' "$pj")"
    detail=""
    [[ "$got" == "$want"* && -n "$got" ]] || detail="version in hook is '$got', expected prefix $want"
    record "devShells.$shell targets python $want" "$detail"
  done
  for shell in py314 py313; do
    detail=""
    jq -e --arg sh "$shell" '.["x86_64-linux"][$sh].pkgs.v | index("pip")' "$pj" > /dev/null || detail="pip missing"
    record "devShells.$shell ships pip" "$detail"
  done
  detail="$(jq -r '.["x86_64-linux"] | keys | map(select(test("311"))) | join(",")' "$pj")"
  record "no py311 shell" "${detail:+unexpected shell: $detail}"
else
  record "python template" "template eval error"
fi

echo -e "\n${BOLD}sql${NC}"
sj="$(json_of language-combined/sql)"
if [[ -f "$sj" ]]; then
  detail="$(jq -r '.["x86_64-linux"].default as $d
    | if (($d.firstPkg.v.name != "python3") or ($d.firstPkg.v.paths | index("pandas") | not)) then "first package is not the python env with pandas (first: \($d.firstPkg.v.name))" else empty end' "$sj")"
  record "python env with pandas is first in packages" "$detail"
  detail="$(jq -r '.["x86_64-linux"].default.pkgs.v as $p
    | if ($p | index("litecli")) == null or ($p | index("pgcli")) == null then "litecli/pgcli (which drag in bare python3) no longer present, ordering contract is moot" else empty end' "$sj")"
  record "control: tools that propagate bare python3 still follow the env" "$detail"
else
  record "sql template" "template eval error"
fi

echo -e "\n${BOLD}gdb guard (c-cpp, rust)${NC}"
for t in language-specific/c-cpp language-specific/rust; do
  j="$(json_of "$t")"
  [[ -f "$j" ]] || { record "$t" "template eval error"; continue; }
  detail=""
  jq -e '.["aarch64-darwin"].default.pkgs.v | index("gdb") | not' "$j" > /dev/null || detail="gdb present on aarch64-darwin"
  jq -e '.["x86_64-linux"].default.pkgs.v | index("gdb")' "$j" > /dev/null || detail="$detail gdb missing on x86_64-linux"
  jq -e '.["aarch64-linux"].default.pkgs.v | index("gdb")' "$j" > /dev/null || detail="$detail gdb missing on aarch64-linux"
  record "$t" "$detail"
done
j="$(json_of language-specific/c-cpp)"
if [[ -f "$j" ]]; then
  detail=""
  jq -e '.["aarch64-darwin"].default.pkgs.v | index("valgrind") | not' "$j" > /dev/null || detail="valgrind present on aarch64-darwin"
  for sys in x86_64-linux aarch64-linux; do
    jq -e --arg s "$sys" '.[$s].default.pkgs.v | index("valgrind")' "$j" > /dev/null || detail="$detail valgrind missing on $sys"
  done
  record "language-specific/c-cpp valgrind is Linux-only" "$detail"
fi

echo -e "\n${BOLD}go${NC}"
gj="$(json_of language-specific/go)"
if [[ -f "$gj" ]]; then
  for sys in "${SUPPORTED[@]}"; do
    got="$(jq -r --arg s "$sys" '.[$s].default.goVersion.v | join(",")' "$gj")"
    detail=""
    [[ "$got" == 1.27.* ]] || detail="go version is '$got', expected 1.27.*"
    record "go on $sys is 1.27" "$detail"
  done
else
  record "go template" "template eval error"
fi

echo -e "\n${BOLD}java${NC}"
jj="$(json_of language-specific/java)"
if [[ -f "$jj" ]]; then
  for sys in "${SUPPORTED[@]}"; do
    got="$(jq -r --arg s "$sys" '.[$s] // {} | keys | join(",")' "$jj")"
    detail=""
    [[ "$got" == "default,jdk25" ]] || detail="shells are '$got', expected 'default,jdk25'"
    record "shell set is exactly {default, jdk25} on $sys" "$detail"
  done
  for sys in x86_64-linux aarch64-darwin; do
    for pair in default:jdk27 jdk25:jdk25; do
      shell="${pair%%:*}" jdk="${pair##*:}"
      want="$(nix eval --raw --no-write-lock-file "$NIXPKGS#legacyPackages.$sys.$jdk.home" 2>/dev/null)"
      got="$(jq -r --arg s "$sys" --arg sh "$shell" '.[$s][$sh].javaHome.v // ""' "$jj")"
      detail=""
      [[ -n "$want" && "$got" == "$want" ]] || detail="JAVA_HOME '$got' != $jdk.home '$want'"
      record "devShells.$shell JAVA_HOME == $jdk.home on $sys" "$detail"
      opts="$(jq -r --arg s "$sys" --arg sh "$shell" '.[$s][$sh].javaToolOptions.v // ""' "$jj")"
      lombok="$(jq -r --arg s "$sys" --arg sh "$shell" '.[$s][$sh].lombokOut.v[0] // ""' "$jj")"
      detail=""
      [[ "$opts" == -javaagent:*lombok.jar ]] || detail="JAVA_TOOL_OPTIONS lacks -javaagent:...lombok.jar ('$opts')"
      [[ -n "$lombok" && "$opts" == "-javaagent:$lombok/share/java/lombok.jar" ]] || detail="$detail agent does not point at the lombok package in packages"
      record "devShells.$shell JAVA_TOOL_OPTIONS loads its lombok on $sys" "$detail"
    done
  done
  for sys in x86_64-linux aarch64-darwin; do
    for shell in default jdk25; do
      line="$(jq -r --arg s "$sys" --arg sh "$shell" '.[$s][$sh].shellHook.v // ""' "$jj" | grep -E '^[[:space:]]*export CLASSPATH=')"
      detail=""
      for before in unset "" "/a.jar:/b c.jar"; do
        got="$(
          if [[ "$before" == unset ]]; then unset CLASSPATH; else export CLASSPATH="$before"; fi
          eval "$line"
          bash -c 'printf %s "${CLASSPATH-}"'
        )"
        want="."
        [[ "$before" == unset || -z "$before" ]] || want=".:$before"
        [[ "$got" == "$want" ]] || detail="$detail [before='$before': got '$got', want '$want']"
      done
      record "devShells.$shell shellHook prepends . to CLASSPATH on $sys" "$detail"
    done
  done
else
  record "java template" "template eval error"
fi

echo -e "\n${BOLD}rust${NC}"
rj="$(json_of language-specific/rust)"
if [[ -f "$rj" ]]; then
  for sys in "${SUPPORTED[@]}"; do
    got="$(jq -r --arg s "$sys" '.[$s].default.rustSrcPath.v' "$rj")"
    detail=""
    [[ "$got" == /nix/store/*/lib/rustlib/src/rust/library ]] || detail="RUST_SRC_PATH is '$got'"
    record "RUST_SRC_PATH layout on $sys" "$detail"
  done
fi
detail=""
jq -e '.nodes.fenix.inputs.nixpkgs | type == "array"' "$TPL/language-specific/rust/flake.lock" > /dev/null 2>&1 || detail="fenix does not follow the template's nixpkgs in flake.lock"
record "fenix input follows nixpkgs (lock)" "$detail"
detail=""
jq -e '.nodes."nix-tests".inputs.nixpkgs | type == "array"' "$TPL/language-specific/nix/flake.lock" > /dev/null 2>&1 || detail="nix-tests does not follow the template's nixpkgs in flake.lock"
record "nix template: nix-tests input follows nixpkgs (lock)" "$detail"

echo -e "\n${BOLD}direnv helpers (krit.programs.direnv stdlib)${NC}"
cat > "$WORK/probe.sh" <<'PROBE'
set -eu
direnv_layout_dir() { echo "${direnv_layout_dir:-$PWD/.direnv}"; }
use() { printf 'use|%s %s|%s\n' "$1" "$2" "$(direnv_layout_dir)"; }
[ -z "$PRESET" ] || direnv_layout_dir="$PRESET"
source "$1"
for call in "use_dev_env go" "use_dev_env java" "use_dev_env java#jdk25" \
  "use_combined_env web-development/fullstack" "use_combined_env sql" "use_dev_env go"; do
  $call
  printf 'after|%s\n' "${direnv_layout_dir-unset}"
done
PROBE

# probe_helpers <stdlib file> <preset layout dir or ""> <flake dir>: sets P_REFS P_DIRS P_STABLE P_KEPT
probe_helpers() {
  local out base want got n bad d kept
  P_REFS="" P_DIRS="" P_STABLE="" P_KEPT=""
  if ! out="$(cd "$WORK" && PRESET="$2" bash "$WORK/probe.sh" "$1" 2>&1)"; then
    P_REFS="helpers failed: $(echo "$out" | tail -2 | tr '\n' ' ')"
    P_DIRS="$P_REFS" P_STABLE="$P_REFS" P_KEPT="$P_REFS"
    return
  fi
  base="${2:-$(cd "$WORK" && pwd)/.direnv}"
  want="$(printf "flake $3/templates/krit/dev-environments/%s\n" language-specific/go language-specific/java \
    'language-specific/java#jdk25' language-combined/web-development/fullstack language-combined/sql language-specific/go)"
  got="$(echo "$out" | awk -F'|' '$1 == "use" { print $2 }')"
  [[ "$got" == "$want" ]] || P_REFS="got: $(echo "$got" | tr '\n' ' ')"
  n=0 bad=""
  while IFS= read -r d; do
    n=$((n + 1))
    case "$d" in
      "$base"/envs/*)
        case "${d#"$base"/envs/}" in "" | */* | *'#'*) bad="$bad $d" ;; esac ;;
      *) bad="$bad $d" ;;
    esac
  done < <(echo "$out" | awk -F'|' '$1 == "use" { print $3 }')
  got="$(echo "$out" | awk -F'|' '$1 == "use" { print $3 }' | head -5 | sort -u | wc -l | tr -d ' ')"
  [[ "$n" == 6 && -z "$bad" ]] || P_DIRS="not one folder under $base/envs ($n calls):$bad"
  [[ "$got" == 5 ]] || P_DIRS="$P_DIRS only $got distinct layout dirs for 5 shells"
  got="$(echo "$out" | awk -F'|' '$1 == "use" { print $3 }' | sed -n '1p;6p' | sort -u | wc -l | tr -d ' ')"
  [[ "$n" == 6 && "$got" == 1 ]] || P_STABLE="the same shell got different layout dirs on two calls"
  kept="${2:-unset}"
  got="$(echo "$out" | awk -F'|' -v k="$kept" '$1 == "after" && $2 != k { print $2 }' | tr '\n' ' ')"
  [[ -z "$got" ]] || P_KEPT="direnv_layout_dir changed from '$kept' to: $got"
}

if helpers="$(nix eval --json --file "$DIR/02-scenario-direnv-helpers.nix" 2> "$WORK/helpers.err")"; then
  for plat in nixos:/home/fixtureuser/fixture-flake darwin:/Users/fixtureuser/fixture-flake; do
    sys="${plat%%:*}" flakedir="${plat#*:}"
    echo "$helpers" | jq -r --arg s "$sys" '.[$s]' > "$WORK/stdlib-$sys.sh"
    for preset in "" "$WORK/custom layout"; do
      mode=default
      [[ -z "$preset" ]] || mode=user-set
      probe_helpers "$WORK/stdlib-$sys.sh" "$preset" "$flakedir"
      record "$sys, $mode layout: flake refs" "$P_REFS"
      record "$sys, $mode layout: one layout dir per shell under it" "$P_DIRS"
      record "$sys, $mode layout: same shell, same dir" "$P_STABLE"
      record "$sys, $mode layout: direnv_layout_dir unchanged after" "$P_KEPT"
    done
  done

  detail=""
  for ref in language-specific/go language-specific/java language-combined/web-development/fullstack language-combined/sql; do
    [[ -f "$TPL/$ref/flake.nix" ]] || detail="$detail $ref"
  done
  for sub in language-specific language-combined; do
    grep -q "/templates/krit/dev-environments/$sub/" "$WORK/stdlib-nixos.sh" || detail="$detail no-$sub-path"
  done
  record "helper paths and probed names exist in the templates tree" "$detail"

  shared="$WORK/stdlib-shared.sh"
  base='/home/fixtureuser/fixture-flake/templates/krit/dev-environments'
  printf 'use_dev_env() { use flake %s/language-specific/$1; }\nuse_combined_env() { use flake %s/language-combined/$1; }\n' "$base" "$base" > "$shared"
  probe_helpers "$shared" "" /home/fixtureuser/fixture-flake
  detail=""
  [[ -z "$P_REFS" && "$P_DIRS" == *"only 1 distinct"* ]] || detail="shared layout dir not flagged (refs='$P_REFS' dirs='$P_DIRS')"
  record "control: helpers sharing one layout dir are flagged" "$detail"

  leaky="$WORK/stdlib-leaky.sh"
  sed 's/local direnv_layout_dir=/direnv_layout_dir=/' "$WORK/stdlib-nixos.sh" > "$leaky"
  probe_helpers "$leaky" "" /home/fixtureuser/fixture-flake
  detail=""
  [[ -n "$P_KEPT" ]] || detail="a non-local direnv_layout_dir was not flagged"
  record "control: a leaked layout dir is flagged" "$detail"
else
  record "direnv stdlib evaluation" "$(grep -E 'error' "$WORK/helpers.err" | head -3 | tr '\n' ' ')"
fi

echo ""
if [[ $FAIL -eq 0 ]]; then
  echo -e "${GREEN}${BOLD}All $PASS checks passed.${NC}"
  exit 0
fi

echo -e "${RED}${BOLD}FAILURES ($FAIL of $((PASS + FAIL))):${NC}"
for entry in "${FAILURES[@]}"; do
  IFS="|" read -r label err <<< "$entry"
  echo -e "  ${RED}x${NC} ${BOLD}$label${NC}"
  echo -e "      ${DIM}$err${NC}"
done
exit 1
