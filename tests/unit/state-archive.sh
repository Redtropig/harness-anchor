#!/usr/bin/env bash
# Unit test for scripts/state-archive.mjs — checkpoint archival of hot state files.
#
# Pins the safety contract from the v0.9.0 design:
#   1. under-window files are untouched ("nothing to archive", byte-identical)
#   2. progress.md: keep newest 20 sections, move the rest (verbatim) to progress-archive.md
#   3. feature_list.json: keep non-pass + 10 newest pass, move the rest with evidence intact
#   4. --dry-run reports but writes nothing
#   5. idempotent: a second run is a no-op
#   6. malformed JSON -> exit 1, no writes
#   7. same id in archive with DIFFERENT content -> abort, no writes
#   8. crash residue (features archived already) -> converges (hot shrinks)
#   9. repeat archival prepends newer block above older archive content
# shellcheck disable=SC2086  # every $PYBIN call site word-splits intentionally ("py -3")
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLUGIN_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
ARCHIVE="$PLUGIN_ROOT/scripts/state-archive.mjs"
# Python oracles via the shared chain (python3→python→py); all paths argv-passed. (v0.13.0)
# shellcheck disable=SC1091
. "$PLUGIN_ROOT/scripts/lib/portable.sh" 2>/dev/null || true
PYBIN=""
command -v ha_python >/dev/null 2>&1 && PYBIN=$(ha_python || true)

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }

command -v node >/dev/null 2>&1 || { echo "SKIP: node not found"; exit 0; }
[ -n "$PYBIN" ] || { echo "SKIP: needs python (python3/python/py)"; exit 0; }

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# make_progress <dir> <n-sections>  — newest-first: Session <n> at top ... Session 1 at bottom
make_progress() {
    local dir="$1" n="$2"
    {
        echo '# Progress Log'
        echo ''
        echo '> Append-only history of agent sessions. Most-recent first.'
        echo ''
        echo '---'
        local i="$n"
        while [ "$i" -ge 1 ]; do
            printf '\n## 2026-06-%02d 10:00 — Session %d\n\n**Active feature**: f\n\n### Accomplished\n- work item %d\n' "$(( (i % 28) + 1 ))" "$i" "$i"
            i=$((i-1))
        done
    } > "$dir/progress.md"
}

# make_features <dir> <n-pass>  — plus 1 in-progress + 1 planned; pass completedAt ascending by index
make_features() {
    local dir="$1" npass="$2"
    N="$npass" $PYBIN - "$dir/feature_list.json" <<'PY'
import json, os, sys
n = int(os.environ['N'])
feats = [
  {"id": "live-core", "name": "L", "description": "d", "status": "in-progress",
   "done_criteria": ["x"], "evidence": None, "createdAt": "2026-01-01T00:00:00Z", "completedAt": None},
  {"id": "todo-next", "name": "P", "description": "d", "status": "planned",
   "done_criteria": ["x"], "evidence": None, "createdAt": "2026-01-02T00:00:00Z", "completedAt": None},
]
for i in range(1, n + 1):
    feats.append({
        "id": f"done-{i:02d}", "name": f"D{i}", "description": "d", "status": "pass",
        "done_criteria": ["x"],
        "evidence": {"timestamp": f"2026-02-{(i % 28) + 1:02d}T00:00:00Z", "commit": "abc123",
                     "artifacts": [f"logs/run-{i}.txt"], "notes": f"n{i}"},
        "createdAt": "2026-01-01T00:00:00Z",
        "completedAt": f"2026-03-01T{i:02d}:00:00Z" if i <= 23 else f"2026-03-02T{i - 23:02d}:00:00Z",
    })
json.dump({"project": "t", "features": feats}, open(sys.argv[1], "w"), indent=2)
open(sys.argv[1], "a").write("\n")
PY
}

sha() { shasum "$1" | awk '{print $1}'; }

echo "=== 1. under window -> nothing to archive, byte-identical ==="
D="$TMP/u"; mkdir -p "$D"; make_progress "$D" 5; make_features "$D" 3
b1=$(sha "$D/progress.md"); b2=$(sha "$D/feature_list.json")
out=$(node "$ARCHIVE" --target "$D" 2>&1); rc=$?
[ "$rc" -eq 0 ] && ok "exit 0" || bad "exit $rc: $out"
grep -q 'nothing to archive' <<< "$out" && ok "reports nothing to archive" || bad "missing marker: $out"
[ "$(sha "$D/progress.md")" = "$b1" ] && ok "progress.md untouched" || bad "progress.md changed"
[ "$(sha "$D/feature_list.json")" = "$b2" ] && ok "feature_list.json untouched" || bad "feature_list.json changed"
[ ! -f "$D/progress-archive.md" ] && ok "no archive created" || bad "archive created under window"

echo "=== 2+3. over window -> correct split, verbatim move ==="
D="$TMP/o"; mkdir -p "$D"; make_progress "$D" 25; make_features "$D" 15
out=$(node "$ARCHIVE" --target "$D" 2>&1); rc=$?
[ "$rc" -eq 0 ] && ok "exit 0" || bad "exit $rc: $out"
grep -q '## .*Session 6$' "$D/progress.md" && ok "hot keeps Session 6 (20th newest)" || bad "Session 6 missing from hot"
grep -q '## .*Session 5$' "$D/progress.md" && bad "Session 5 still hot" || ok "Session 5 moved out"
grep -q '## .*Session 5$' "$D/progress-archive.md" && ok "archive has Session 5" || bad "archive missing Session 5"
grep -q '## .*Session 1$' "$D/progress-archive.md" && ok "archive has Session 1" || bad "archive missing Session 1"
grep -q 'work item 3' "$D/progress-archive.md" && ok "section bodies moved verbatim" || bad "section body lost"
grep -q 'progress-archive.md' "$D/progress.md" && ok "hot header gained pointer line" || bad "no pointer line"
$PYBIN - "$D/feature_list.json" "$D/feature_archive.json" <<'PY' && ok "feature split correct" || bad "feature split wrong"
import json, sys
hot = json.load(open(sys.argv[1])); arch = json.load(open(sys.argv[2]))
hot_ids = [f["id"] for f in hot["features"]]
arch_ids = [f["id"] for f in arch["features"]]
assert "live-core" in hot_ids and "todo-next" in hot_ids, "non-pass lost"
assert sum(1 for f in hot["features"] if f["status"] == "pass") == 10, "hot pass != 10"
assert sorted(arch_ids) == [f"done-{i:02d}" for i in range(1, 6)], f"archived wrong set: {arch_ids}"
assert all(f["evidence"] is not None for f in arch["features"]), "evidence stripped"
assert arch["$schema"] == "./feature_list.schema.json" and arch["project"] == "t", "archive top-level shape"
PY

echo "=== 5. idempotent second run ==="
a1=$(sha "$D/progress.md"); a2=$(sha "$D/progress-archive.md"); a3=$(sha "$D/feature_list.json"); a4=$(sha "$D/feature_archive.json")
out=$(node "$ARCHIVE" --target "$D" 2>&1); rc=$?
if [ "$rc" -eq 0 ] && grep -q 'nothing to archive' <<< "$out"; then ok "second run is a no-op"; else bad "second run not clean: rc=$rc $out"; fi
[ "$(sha "$D/progress.md")" = "$a1" ] && [ "$(sha "$D/progress-archive.md")" = "$a2" ] \
  && [ "$(sha "$D/feature_list.json")" = "$a3" ] && [ "$(sha "$D/feature_archive.json")" = "$a4" ] \
  && ok "all four files byte-stable" || bad "second run produced a diff"

echo "=== 9. repeat archival prepends newer block above older ==="
# grow hot again: prepend 6 newer sections (Sessions 26..31) after the header
$PYBIN - "$D/progress.md" <<'PY'
import sys
p = sys.argv[1]
text = open(p).read().split('\n')
sep = next(i for i, l in enumerate(text) if l.strip() == '---')
block = []
for s in range(31, 25, -1):
    block += [f'## 2026-07-01 10:00 — Session {s}', '', f'- newer work {s}', '']
out = text[:sep + 1] + [''] + block + text[sep + 1:]
open(p, 'w').write('\n'.join(out))
PY
node "$ARCHIVE" --target "$D" >/dev/null 2>&1
# now Sessions 6..11 (oldest of the 26 hot ones) moved; archive must have Session 6 ABOVE Session 5
l_new=$(grep -n 'Session 6$' "$D/progress-archive.md" | head -1 | cut -d: -f1)
l_old=$(grep -n 'Session 5$' "$D/progress-archive.md" | head -1 | cut -d: -f1)
if [ -n "$l_new" ] && [ -n "$l_old" ] && [ "$l_new" -lt "$l_old" ]; then
    ok "newer archived block sits above older (newest-archived-first)"
else
    bad "archive ordering wrong (Session 6 at ${l_new:-?}, Session 5 at ${l_old:-?})"
fi

echo "=== 4. --dry-run writes nothing ==="
D="$TMP/d"; mkdir -p "$D"; make_progress "$D" 25; make_features "$D" 15
b1=$(sha "$D/progress.md"); b2=$(sha "$D/feature_list.json")
out=$(node "$ARCHIVE" --dry-run --target "$D" 2>&1); rc=$?
[ "$rc" -eq 0 ] && ok "dry-run exit 0" || bad "dry-run exit $rc"
grep -q 'dry-run: no files written' <<< "$out" && ok "dry-run marker" || bad "no dry-run marker: $out"
grep -q 'keep 20' <<< "$out" && ok "dry-run reports progress backlog" || bad "no progress report: $out"
[ "$(sha "$D/progress.md")" = "$b1" ] && [ "$(sha "$D/feature_list.json")" = "$b2" ] \
  && [ ! -f "$D/progress-archive.md" ] && [ ! -f "$D/feature_archive.json" ] \
  && ok "dry-run wrote nothing" || bad "dry-run mutated files"

echo "=== 6. malformed JSON -> exit 1, no writes ==="
D="$TMP/bad"; mkdir -p "$D"; make_progress "$D" 25
printf '{ not json' > "$D/feature_list.json"
b1=$(sha "$D/progress.md")
out=$(node "$ARCHIVE" --target "$D" 2>&1); rc=$?
[ "$rc" -eq 1 ] && ok "exit 1 on bad JSON" || bad "expected exit 1, got $rc"
[ "$(sha "$D/progress.md")" = "$b1" ] && [ ! -f "$D/progress-archive.md" ] \
  && ok "nothing written on bad JSON (progress untouched too)" || bad "wrote despite bad JSON"

echo "=== 7. id conflict with different content -> abort ==="
D="$TMP/c"; mkdir -p "$D"; make_features "$D" 15
printf '{ "project": "t", "features": [ { "id": "done-01", "name": "DIFFERENT", "description": "d", "status": "pass", "done_criteria": ["x"], "evidence": {"timestamp": "2026-01-01T00:00:00Z", "commit": "zzz", "artifacts": ["a"]}, "createdAt": "2026-01-01T00:00:00Z", "completedAt": "2026-01-01T00:00:00Z" } ] }\n' > "$D/feature_archive.json"
b1=$(sha "$D/feature_list.json"); b2=$(sha "$D/feature_archive.json")
out=$(node "$ARCHIVE" --target "$D" 2>&1); rc=$?
[ "$rc" -eq 1 ] && ok "exit 1 on content conflict" || bad "expected exit 1, got $rc: $out"
grep -q 'done-01' <<< "$out" && ok "conflict names the id" || bad "id not named: $out"
[ "$(sha "$D/feature_list.json")" = "$b1" ] && [ "$(sha "$D/feature_archive.json")" = "$b2" ] \
  && ok "no writes on conflict" || bad "conflict run mutated files"

echo "=== 8. crash residue (identical copy already archived) -> converges ==="
D="$TMP/r"; mkdir -p "$D"; make_features "$D" 15
node "$ARCHIVE" --target "$D" >/dev/null 2>&1          # normal archival
# simulate crash: restore the PRE-archival hot file (movers present in BOTH files now)
make_features "$D" 15
out=$(node "$ARCHIVE" --target "$D" 2>&1); rc=$?
[ "$rc" -eq 0 ] && ok "recovery run exits 0" || bad "recovery exit $rc: $out"
$PYBIN - "$D/feature_list.json" "$D/feature_archive.json" <<'PY' && ok "converged: hot shrunk, archive single-copy" || bad "recovery did not converge"
import json, sys
hot = json.load(open(sys.argv[1])); arch = json.load(open(sys.argv[2]))
assert sum(1 for f in hot["features"] if f["status"] == "pass") == 10
ids = [f["id"] for f in arch["features"]]
assert len(ids) == len(set(ids)) == 5, f"archive not single-copy: {ids}"
PY

echo "=== 10. duplicate-id ledger -> refuse (never operate on corrupt input) ==="
# Both copies of 'dup-x' are the oldest pass entries (=> both would move); unguarded
# archival would write a duplicate id into the archive. The tool must refuse instead.
D="$TMP/dup"; mkdir -p "$D"
$PYBIN - "$D/feature_list.json" <<'PY'
import json, sys
feats = []
for i in range(1, 13):
    fid = "dup-x" if i in (1, 2) else f"done-{i:02d}"
    feats.append({"id": fid, "name": f"D{i}", "description": "d", "status": "pass",
                  "done_criteria": ["x"],
                  "evidence": {"timestamp": f"2026-02-{i:02d}T00:00:00Z", "commit": "c", "artifacts": ["a.log"]},
                  "createdAt": "2026-01-01T00:00:00Z", "completedAt": f"2026-03-01T{i:02d}:00:00Z"})
json.dump({"project": "adv", "features": feats}, open(sys.argv[1], "w"), indent=2)
PY
b1=$(sha "$D/feature_list.json")
out=$(node "$ARCHIVE" --target "$D" 2>&1); rc=$?
[ "$rc" -eq 1 ] && ok "exit 1 on duplicate-id ledger" || bad "expected exit 1, got $rc: $out"
grep -q 'dup-x' <<< "$out" && ok "refusal names the duplicated id" || bad "id not named: $out"
[ "$(sha "$D/feature_list.json")" = "$b1" ] && [ ! -f "$D/feature_archive.json" ] \
  && ok "no writes on duplicate-id ledger" || bad "wrote despite corrupt ledger"

echo "=== 11. --target argument hardening (missing/empty/flag-like -> refuse, cwd untouched) ==="
# The decoy cwd holds an over-window ledger: with lax parsing, a missing/empty --target value
# silently falls back to cwd and ARCHIVES THE WRONG PROJECT. All three forms must exit 1
# and leave the decoy byte-identical.
D="$TMP/argv"; mkdir -p "$D"; make_features "$D" 15
b1=$(sha "$D/feature_list.json")
out=$( cd "$D" && node "$ARCHIVE" --target 2>&1 ); rc=$?
[ "$rc" -eq 1 ] && ok "missing value exits 1" || bad "missing value: expected exit 1, got $rc ($out)"
grep -q -- '--target requires' <<< "$out" && ok "missing value names the problem" || bad "no clear error: $out"
out=$( cd "$D" && node "$ARCHIVE" --target "" 2>&1 ); rc=$?
[ "$rc" -eq 1 ] && ok "empty value (unset shell var) exits 1" || bad "empty value: expected exit 1, got $rc ($out)"
out=$( cd "$D" && node "$ARCHIVE" --target --dry-run 2>&1 ); rc=$?
[ "$rc" -eq 1 ] && ok "flag-like value exits 1 (does not eat --dry-run)" || bad "flag-like value: expected exit 1, got $rc ($out)"
[ "$(sha "$D/feature_list.json")" = "$b1" ] && [ ! -f "$D/feature_archive.json" ] \
  && ok "cwd decoy untouched by all three" || bad "argv mishandling wrote into the cwd"

echo "=== 12. a log whose lines separate entries, not the header ==="
D="$TMP/lines"; mkdir -p "$D"
{ printf '# Log\n'; for i in $(seq 22 -1 1); do printf '\n## Session %d\n\n- work item %d\n\n---\n' "$i" "$i"; done; } > "$D/progress.md"
out=$(node "$ARCHIVE" --target "$D" 2>&1)
if grep -q '22 sections → keep 20, archive 2$' <<< "$out"; then ok "every entry is counted, the first one too"; else bad "miscounted: $out"; fi
if [ "$(sed '/^$/d' "$D/progress.md" | sed -n '1p;3p')" = $'# Log\n## Session 22' ]; then ok "the title stays on top"; else bad "the file starts with: $(head -5 "$D/progress.md")"; fi
if [ "$(grep -c '^## Session' "$D/progress.md")" = 20 ] && [ "$(grep '^## ' "$D/progress-archive.md" | paste -sd ' ' -)" = "## Session 2 ## Session 1" ]; then
    ok "the two oldest moved"; else bad "archive has: $(grep '^## ' "$D/progress-archive.md")"; fi

echo "=== 13. what looks like a heading in a code block is part of its entry ==="
D="$TMP/quoted"; mkdir -p "$D"
quoted() { printf '\n## 2026-06-01 — Session %d\n\n```\n## main...origin/main\n M a.c\n```\n' "$1"; }
{ printf '# Log\n'; for i in $(seq 22 -1 1); do quoted "$i"; done; } > "$D/progress.md"
out=$(node "$ARCHIVE" --target "$D" 2>&1)
if grep -q '22 sections → keep 20, archive 2$' <<< "$out"; then ok "it does not count"; else bad "miscounted: $out"; fi
if [ "$(sed -n '/Session 1$/,$p' "$D/progress-archive.md")" = "$(quoted 1 | sed 1d)" ]; then ok "and is moved as it was"; else bad "changed on the way: $(sed -n '/Session 1$/,$p' "$D/progress-archive.md")"; fi
{ printf '# Log\n'; quoted 23; sed 1d "$D/progress.md"; } > "$D/p" && mv "$D/p" "$D/progress.md"
out=$(node "$ARCHIVE" --target "$D" 2>&1); rc=$?
if [ "$rc" -eq 0 ] && grep -q '21 sections → keep 20, archive 1$' <<< "$out"; then ok "nor does it get in the way of the next time"; else bad "exit $rc: $out"; fi
{ printf '# Log\n'; for i in $(seq 22 -1 1); do quoted "$i"; done; } | sed $'s/$/\r/' > "$D/progress.md"; rm "$D/progress-archive.md"
out=$(node "$ARCHIVE" --target "$D" 2>&1)
if grep -q '22 sections → keep 20, archive 2$' <<< "$out"; then ok "with the line ends of Windows, too"; else bad "miscounted with CRLF: $out"; fi
# One entry that never closes its block must not hide all the older ones.
{ printf '# Log\n\n## 2026-06-01 — Session 23\n\n```\nnpm test\n'; for i in $(seq 22 -1 1); do printf '\n## 2026-06-01 — Session %d\n\n- work\n' "$i"; done; } > "$D/progress.md"; rm "$D/progress-archive.md"
out=$(node "$ARCHIVE" --target "$D" 2>&1)
if grep -q '23 sections → keep 20, archive 3$' <<< "$out"; then ok "a block that is never closed hides nothing"; else bad "miscounted: $out"; fi

echo "=== 14. entries have no key: two may have the same heading, or the same text ==="
D="$TMP/same"; mkdir -p "$D"
entry() { printf '\n## %s\n\n%s\n' "$1" "$2"; }
{ printf '# Log\n'; for i in $(seq 20 -1 3); do entry "2026-11-$i — other" "- work $i"; done
  entry "2026-11-01 — checkout" "- afternoon"; entry "2026-11-01 — checkout" "- morning"; } > "$D/progress.md"
for i in 21 22 23; do   # one more session each time, so that the two leave in two runs
    { printf '# Log\n'; entry "2026-12-$i — later" "- work"; sed 1d "$D/progress.md"; } > "$D/p" && mv "$D/p" "$D/progress.md"
    out=$(node "$ARCHIVE" --target "$D" 2>&1) || bad "run $i: $out"
done
if [ "$(grep -h 'afternoon\|morning' "$D/progress-archive.md" | paste -sd ' ' -)" = "- afternoon - morning" ]; then ok "two sessions of one day are both moved, the newer one on top"; else bad "of the two, the archive has: $(grep -h 'afternoon\|morning' "$D/progress-archive.md" | paste -sd ' ' -)"; fi
D="$TMP/parts"; mkdir -p "$D"
{ printf '# Log\n'; for i in $(seq 24 -1 13); do entry "2026-11-$i — work" "- done $i"; entry "Open" "None."; done; } > "$D/progress.md"
before=$(grep -c '^None\.$' "$D/progress.md")
node "$ARCHIVE" --target "$D" >/dev/null 2>&1
if [ "$(cat "$D/progress.md" "$D/progress-archive.md" | grep -c '^None\.$')" = "$before" ]; then ok "a part that is the same in every entry is not lost"; else bad "of $before parts $(cat "$D/progress.md" "$D/progress-archive.md" | grep -c '^None\.$') are left"; fi

echo "=== 15. a ledger that is too long: fewer than ten stay ==="
# hooks/session-start calls it too long above this many bytes, and sends people here.
limit=$(sed -nE 's/.*feature_list\.json:([0-9]+).*/\1/p' "$PLUGIN_ROOT/hooks/session-start")
D="$TMP/long"; mkdir -p "$D"
$PYBIN - "$D/feature_list.json" <<'PY'
import json, sys
feats = [{"id": f"open-{i}", "name": "O", "status": "planned", "done_criteria": ["x"]} for i in range(3)]
feats += [{"id": f"done-{i:02d}", "name": "D", "status": "pass", "done_criteria": ["x"], "completedAt": f"2026-03-{i:02d}T00:00:00Z",
           "evidence": {"notes": "n" * 4000}} for i in range(1, 11)]
json.dump({"project": "t", "features": feats}, open(sys.argv[1], "w"), indent=2)
PY
out=$(node "$ARCHIVE" --target "$D" 2>&1)
size=$(wc -c < "$D/feature_list.json" | tr -d ' ')
if [ -n "$limit" ] && [ "$size" -le "$limit" ]; then ok "it is short enough for hooks/session-start afterwards"; else bad "$size bytes, and the limit is ${limit:-not found}: $out"; fi
if grep -q '"done-10"' "$D/feature_list.json" && grep -q '"done-01"' "$D/feature_archive.json" && [ "$(grep -c '"open-' "$D/feature_list.json")" = 3 ]; then ok "the oldest have moved, and no open feature"; else bad "$(grep -h '"id"' "$D/feature_list.json" | tr -d '\n')"; fi
if grep -q 'nothing to archive' <<< "$(node "$ARCHIVE" --target "$D" 2>&1)"; then ok "a second run is a no-op"; else bad "a second run has moved more"; fi
$PYBIN - "$D/feature_list.json" <<'PY'
import json, sys
feats = [{"id": f"done-{i}", "name": "D", "status": "pass", "done_criteria": ["x"], "completedAt": f"2026-04-0{i}T00:00:00Z",
          "evidence": {"notes": "n" * 30000}} for i in range(1, 6)]
json.dump({"project": "t", "features": feats}, open(sys.argv[1], "w"), indent=2)
PY
node "$ARCHIVE" --target "$D" >/dev/null 2>&1
if [ "$(grep -c '"id"' "$D/feature_list.json")" = 3 ]; then ok "the three newest always stay"; else bad "$(grep -c '"id"' "$D/feature_list.json") stay"; fi

echo "=== 16. how it writes ==="
D="$TMP/write"; mkdir -p "$D"; make_progress "$D" 25; make_features "$D" 15
$PYBIN - "$D/feature_list.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); json.dump(d, open(sys.argv[1], "w"), indent="\t")
PY
mkdir -p "$D/.harness-anchor/progress.md.new"   # the last file cannot be written, as if the disk were full
out=$(node "$ARCHIVE" --target "$D" 2>&1); rc=$?
if [ "$rc" -eq 1 ] && [ -f "$D/progress-archive.md" ] && grep -q 'Session 5$' "$D/progress.md"; then ok "the archive comes first, so an interrupted run has lost nothing"; else bad "exit $rc: $out"; fi
rmdir "$D/.harness-anchor/progress.md.new"
node "$ARCHIVE" --target "$D" >/dev/null 2>&1
if grep -q '^	"features"' "$D/feature_list.json"; then ok "the ledger keeps its indentation"; else bad "$(sed -n 2p "$D/feature_list.json")"; fi
make_features "$D" 15; rm -f "$D/feature_archive.json"; mkdir -p "$D/.harness-anchor/ledger.lock"
( sleep 1; [ ! -e "$D/feature_archive.json" ] || touch "$D/early"; rmdir "$D/.harness-anchor/ledger.lock" ) &
node "$ARCHIVE" --target "$D" >/dev/null 2>&1; wait
if [ -f "$D/feature_archive.json" ] && [ ! -e "$D/early" ]; then ok "it waits for evidence.mjs to be done with the ledger"; else bad "it did not wait"; fi

echo ""
echo "==================================="
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
