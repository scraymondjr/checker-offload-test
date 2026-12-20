#!/bin/bash
# Mirrors job `record-pr` of upstream .github/workflows/ci.yml (cwd = upstream tree with the drafts copied in).
# Drift guard: every command mirrored below must still appear in that sha's ci.yml, else "drift" is reported.
req=../job/request.json
out=../extra.json
steps='[]'
drift=()
for needle in 'bun install --frozen-lockfile --ignore-scripts' 'bun run validate ${IC_ARG' "graph seed" 'baseline-r4.test.ts' 'implementer/context-index'; do
  grep -qF -- "$needle" .github/workflows/ci.yml || drift+=("$needle")
done
grep -qE '^  record-pr:' .github/workflows/ci.yml || drift+=("job record-pr")
mapfile -t paths < <(jq -r '.paths[]' $req)
# ids and paths of the draft, for the runner-side attribution lines
ids=$(find ../job/drafts -type f -exec cat {} + 2>/dev/null | grep -ohE '^id:[[:space:]]*"?[A-Z]{2,5}-[0-9]{1,12}' | grep -oE '[A-Z]{2,5}-[0-9]{1,12}' | sort -u)
tasks=true; graph=false
for p in "${paths[@]}"; do
  [[ $p =~ ^tasks/TASK-[0-9]{6,}\.md$ ]] || tasks=false
  [[ $p =~ ^graph/code/COD-[a-z0-9-]+\.md$ ]] && graph=true
done
[[ ${#paths[@]} -eq 0 ]] && tasks=false
run_step() { # name, command...
  local name=$1; shift
  local t=$(date +%s) log; log=$(mktemp)
  "$@" >"$log" 2>&1; local rc=$?
  sed -i 's/\x1b\[[0-9;]*[A-Za-z]//g' "$log"
  local m=$(mktemp)
  { for p in "${paths[@]}"; do grep -F -- "$p" "$log"; done; for i in $ids; do grep -E -- "(^|[^A-Za-z0-9-])$i([^0-9]|$)" "$log"; done; } | awk '!s[$0]++' | head -40 | cut -c1-400 > "$m"
  steps=$(jq -c --arg n "$name" --argjson ok "$([ $rc -eq 0 ] && echo true || echo false)" --argjson s "$(( $(date +%s)-t ))" \
    --rawfile o <(tail -c 3000 "$log") --rawfile m "$m" '. + [{name:$n, ok:$ok, seconds:$s, output:$o, matched:$m}]' <<<"$steps")
  echo "== $name rc=$rc $(( $(date +%s)-t ))s"
}
flush() { jq -n --argjson steps "$steps" --arg drift "${drift[*]}" '{steps:$steps, drift:$drift}' > $out; }
trap flush EXIT
run_step install bun install --frozen-lockfile --ignore-scripts
if curl -fsS --max-time 20 -o "$RUNNER_TEMP/implementer-context.json" https://shrincs.review/api/v1/implementer/context-index; then
  IC_ARG="--implementer-context=$RUNNER_TEMP/implementer-context.json"
else
  IC_ARG=""
  echo "implementer context index unavailable"
fi
run_step validate bash -c "bun run validate $IC_ARG"
if [[ $graph == true && $tasks != true ]]; then run_step graph-consistency bunx vitest run scripts/test/seed.test.ts -t 'graph seed'; fi
if [[ $tasks == true ]]; then run_step task-proposal-invariants bunx vitest run scripts/test/seed.test.ts scripts/test/baseline-r1.test.ts scripts/test/baseline-r3.test.ts scripts/test/baseline-r4.test.ts; fi
exit 0
