#!/usr/bin/env bash
# Unit test for scripts/lib/fingerprint.mjs: one id for each state of a project's code. The
# same code has the same id wherever it is and whether it is committed or not, and what a
# check itself leaves behind, or somebody writes down after it, does not change the id.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
LIB="$SCRIPT_DIR/../../scripts/lib/fingerprint.mjs"
command -v node >/dev/null 2>&1 || { echo "SKIP: node not found"; exit 0; }

PASS=0; FAIL=0
ok()  { echo "  OK   $*"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $*"; FAIL=$((FAIL+1)); }

T=$(mktemp -d); T=$(cd "$T" && pwd -P); trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@e GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@e
cat > "$T/id.mjs" <<'JS'
import { pathToFileURL } from 'node:url';
const [lib, dir, limit, ...scope] = process.argv.slice(2);
const { codeFiles, fingerprint } = await import(pathToFileURL(lib));
const files = codeFiles(dir, Number(limit) || undefined);
console.log((files && fingerprint(files, scope.length ? scope : undefined)) ?? 'none');
JS
id()   { node "$T/id.mjs" "$LIB" "$P" 0 "$@"; }
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) WINDOWS=1 ;; *) WINDOWS=0 ;; esac
now=""
same()    { local new; new=$(id); if [ -n "$new" ] && [ "$new" = "$now" ]; then ok "the same: $1"; else bad "changes the id: $1 ($now, $new)"; fi; now=$new; }
differs() { local new; new=$(id); if [ -n "$new" ] && [ "$new" != none ] && [ "$new" != "$now" ]; then ok "another one: $1"; else bad "is not noticed: $1 ($now, $new)"; fi; now=$new; }

P="$T/shop & co"; mkdir -p "$P/src" "$P/docs"
g() { git -C "$P" "$@"; }
g init -q -b main; g config core.autocrlf false
printf 'one\n' > "$P/src/pay.py"; printf '*.log\n.harness-anchor/\n' > "$P/.gitignore"
printf 'Shop\n' > "$P/README.md"; printf '{}\n' > "$P/feature_list.json"

# ---- the same code, the same id ----
now=$(id)
if [[ "$now" =~ ^[0-9a-f]{16}$ ]]; then ok "an id before the first commit: $now"; else bad "no id before the first commit: $now"; fi
g add -A;           same "staging"
g commit -qm start; same "committing"
first=$now
touch "$P/src/pay.py"; same "a file written again with the same content"

# ---- what counts ----
printf 'two\n' > "$P/src/pay.py";      differs "an edit"
printf 'new\n' > "$P/src/a b 新'.py";  differs "a new file, whatever its name"
printf 'nEw\n' > "$P/src/a b 新'.py";  differs "an edit of a file git does not track yet"
g add -A; g commit -qm two; same "committing all of it"
g mv src/pay.py src/paid.py; differs "a new name"
rm "$P/src/paid.py"; differs "a file that is gone"
g checkout -q --force "$(g rev-list --max-parents=0 HEAD)" 2>/dev/null
if [ "$(id)" = "$first" ]; then ok "back to the first state, back to the first id"; else bad "the first state has another id now"; fi
g checkout -q --force main; now=$(id)

# ---- what does not ----
printf '{ "features": [] }\n' > "$P/feature_list.json"; same "the ledger"
printf '{ "features": [] }\n' > "$P/feature_archive.json"; printf '{}\n' > "$P/feature_list.schema.json"; same "its archive and its schema"
printf '# Progress\n' > "$P/progress.md"; printf 'Shop!\n' > "$P/README.md"; same "notes and other prose"
printf 'x\n' > "$P/run.log"; mkdir -p "$P/.harness-anchor" "$P/src/.harness-anchor"
printf 'x\n' > "$P/.harness-anchor/tests"; same "files that git ignores"
printf '*.log\n' > "$P/.gitignore"; now=$(id); printf 'y\n' > "$P/src/.harness-anchor/tests"; same "our own logs, although git does not ignore them"
mkdir -p "$P/src/__pycache__" "$P/web/node_modules/x"; printf 'x\n' > "$P/src/__pycache__/pay.cpython-314.pyc"; printf 'x\n' > "$P/web/node_modules/x/i.js"
same "what a build or a test run leaves behind"
mkdir "$P/build"; printf 'x\n' > "$P/build/make.sh"; same "a build folder that git does not track"
: > "$P/.gitignore"; now=$(id)
for f in .build-build.log compile_commands.json total.dSYM/Contents/Info.plist CMakeFiles/x/build.make; do mkdir -p "$(dirname "$P/$f")"; echo x > "$P/$f"; same "$f"; done
g add -f build/make.sh; differs "a build folder that it does"
mkdir "$P/src/build"; printf 'x\n' > "$P/src/build/plan.py"; differs "a folder with that name further down, which can hold source"
g add src/build; g commit -qm plan; same "committing it"
if dd if=/dev/zero of="$P/weights.bin" bs=1 count=0 seek=60000000 2>/dev/null; then same "60 MB of data that git does not track"; rm "$P/weights.bin"
else echo "  SKIP a large file: dd cannot make one here"; fi

# ---- a part of the project ----
one() { local i; i=$(id "$@"); echo "${i:-no answer to $RANDOM}"; }   # so that two failures are not equal
a=$(one 'src/**'); printf 'z\n' > "$P/web/index.js"
if [ "$(one 'src/**')" = "$a" ]; then ok "a part has an id of its own, which other files do not change"; else bad "a file outside changes the id of src/**"; fi
printf 'z\n' > "$P/src/z.py"; if [ "$(one 'src/**')" != "$a" ]; then ok "and those inside do"; else bad "a file inside does not change the id of src/**"; fi
a=$(one src); for spec in src/ ./src 'src/*' 'src/**'; do
    if [ "$(one "$spec")" = "$a" ]; then ok "'$spec' means the folder and all below it"; else bad "'$spec' is something else than 'src'"; fi
done
a=$(one README.md); printf 'Shop?\n' > "$P/README.md"; if [ "$(one README.md)" != "$a" ]; then ok "prose counts if it is asked for by name"; else bad "README.md does not count although it is asked for"; fi
for spec in . ./ /; do
    if [ "$spec$WINDOWS" = /1 ]; then echo "  SKIP '/' for the whole project: Git Bash would make its own folder of that"; continue; fi
    if [ "$(one "$spec")" != none ] && [ "$(one "$spec")" = "$(one .)" ]; then ok "'$spec' is the whole project"; else bad "'$spec' is not the whole project: $(one "$spec")"; fi
done
if [ "$(one 'no/such/place')" = "none" ]; then ok "a part without a file has no id"; else bad "a part without a file has an id: $(one 'no/such/place')"; fi

# ---- a project below the top of its repository ----
g add -A; g commit -qm three; whole="$P"; P="$whole/web"; now=$(id)
printf 'more\n' >> "$whole/src/z.py"; same "a change outside the folder of the project"
printf 'more\n' >> "$P/index.js"; differs "a change in it"
P="$whole"; g add -A; g commit -qm four; now=$(id)

# ---- the same project somewhere else ----
git clone -q "$P" "$T/clone"; git -c core.autocrlf=true clone -q "$P" "$T/crlf"; git -C "$T/crlf" config core.autocrlf true
here="$P"; P="$T/clone"; same "a clone"; P="$T/crlf"; same "a clone with the line endings of Windows"
printf 'more\r\n' >> "$P/web/index.js"; edited=$(id); P="$T/clone"; printf 'more\n' >> "$P/web/index.js"
if [ "$(id)" = "$edited" ]; then ok "and the same edit in both"; else bad "the same edit has two ids"; fi
P="$here"
# Git leaves a file with CRLF in it alone, whatever it does with a new one.
for how in core.autocrlf text=auto text; do
    git init -q -b main "$T/$how"; P="$T/$how"; g config core.autocrlf false; printf 'a\r\nb\r\n' > "$P/app.cs"; echo x > "$P/x"; g add -A; g commit -qm start
    if [ "$how" = core.autocrlf ]; then g config core.autocrlf true; else echo "* $how" > "$P/.gitattributes"; g add .gitattributes; g commit -qm how; fi
    printf 'a\r\nb\r\nc\r\n' > "$P/app.cs"; echo y > "$P/x"; printf 'n\r\n' > "$P/new.cs"; now=$(id); g add -A 2>/dev/null; g commit -qm edit; same "committing a file that has CRLF in the repository, with $how"
done
P="$here"

# ---- it only looks ----
printf 'an edit\n' >> "$P/src/z.py"; cp "$P/.git/index" "$T/index"; objects=$(find "$P/.git/objects" -type f | wc -l); id > /dev/null
if cmp -s "$T/index" "$P/.git/index" && [ "$(find "$P/.git/objects" -type f | wc -l)" = "$objects" ]; then ok "the repository stays as it was"; else bad "it writes to the repository"; fi

# ---- links and repositories inside ----
now=$(id)
if ln -s src/z.py "$P/link" 2>/dev/null && [ -L "$P/link" ]; then
    differs "a new link"; a=$now; g add -A; g commit -qm link; same "committing it"
    ln -sfn README.md "$P/link"; differs "a link that leads somewhere else"
    ln -sfn src/z.py "$P/link"; now=$(id); [ "$now" = "$a" ] && ok "and back" || bad "a link has two ids"
else echo "  SKIP links: there are none here"; fi
mkdir "$P/tool"; echo t > "$P/tool/main.sh"; echo c > "$P/conf"; g add -A; g commit -qm tool; now=$(id)
rm -r "$P/tool"; echo t > "$P/tool"; differs "a folder that has become a file"; g add -A; same "staging it"
rm "$P/conf"; mkdir "$P/conf"; echo c > "$P/conf/a.yml"; differs "a file that has become a folder"; g add -A; same "staging that"; g commit -qm both
git init -q -b main "$T/lib"; echo l > "$T/lib/l.c"; git -C "$T/lib" add -A; git -C "$T/lib" commit -qm l
g -c protocol.file.allow=always submodule --quiet add "$T/lib" vendored 2>/dev/null; g add -A; g commit -qm sub; now=$(id)
echo l2 > "$P/vendored/l.c"; git -C "$P/vendored" commit -qam l2; differs "a submodule at another commit"
cp -R "$T/lib" "$P/nested"; same "a repository that is just lying there"

# ---- when there is no telling ----
none() { local label="$1"; shift; if [ "$("$@")" = none ]; then ok "no id: $label"; else bad "an id: $label ($("$@"))"; fi; }
printf '%05000d' 0 > "$P/large"; none "more to read than the limit" node "$T/id.mjs" "$LIB" "$P" 1000
if [ "$(node "$T/id.mjs" "$LIB" "$P" 6000)" != none ]; then ok "and enough within it"; else bad "no id within the limit"; fi
g switch -qc other; echo a > "$P/src/z.py"; g commit -qam a; g switch -q main; echo b > "$P/src/z.py"; g commit -qam b; g merge -q other >/dev/null 2>&1
none "a merge conflict" id
git init -q -b main "$T/names"; P="$T/names"; echo x > "$P/x"
if [ "$WINDOWS" -eq 0 ] && (printf x > "$P/two"$'\n'"lines.py") 2>/dev/null; then none "a name with a line break in it" id
else echo "  SKIP a name with a line break in it: there is no such thing here"; fi
mkdir "$T/plain"; echo x > "$T/plain/x"; P="$T/plain"; none "outside git" id

# ---- a program that is at work in the project meanwhile ----
git init -q -b main "$T/busy"; P="$T/busy"; echo x > "$P/x"; now=$(id); echo going > "$P/going.txt"; mkdir "$T/bin"
printf '#!/bin/sh\ncase " $* " in *" hash-object "*) rm -f "%s" ;; esac\nexec "%s" "$@"\n' "$P/going.txt" "$(command -v git)" > "$T/bin/git"; chmod +x "$T/bin/git"
if [ "$(PATH="$T/bin:$PATH" id)" != none ]; then ok "a file that goes away while it is read is no reason to give up"; else bad "no id, because a file has gone away"; fi

# ---- a repository with the longer ids ----
if git init -q -b main --object-format=sha256 "$T/long" 2>/dev/null; then
    P="$T/long"; echo x > "$P/x"; ln -s x "$P/link" 2>/dev/null; now=$(id); g add -A; g commit -qm start; same "committing, in a repository with sha256"
else echo "  SKIP a repository with sha256: this git cannot make one"; fi

echo ""
echo " Pass: $PASS    Fail: $FAIL"
if [ "$FAIL" -eq 0 ]; then echo " STATUS: PASSED"; exit 0; else echo " STATUS: FAILED"; exit 1; fi
