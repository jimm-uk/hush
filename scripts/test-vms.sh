#!/bin/sh
# test-vms.sh: hush's checks, as far as they go without Docker Sandboxes
# (sbx needs nested virtualisation, which the test beds don't have):
#   - here: bash -n and shellcheck on hush;
#   - macOS (mac1): tests/ with the Mac's /usr/bin/python3, as hush runs
#     pi_models.py, tests/test_paths.sh (where hush keeps data), then hush serve, a question to the MLX server, hush stop,
#     with MODEL (default gemma-3-1b-it-qat-4bit) from tester's ~/models
#     (SKIP if it isn't there);
#   - Debian (deb1), at the same time: tests/ with the sandbox's Python
#     packages (requirements.lock, Linux arm64 like the sandbox), which run
#     hush-anon end to end.
# Python environments stay on the test beds until their inputs change. The
# first Debian run installs the sandbox's packages, about 2 GB.
# Run it in Kylix: it starts the test beds and stops the ones it started.
set -eu
cd "$(dirname "$0")/.."
MAC=${MAC:-mac1} DEB=${DEB:-deb1} MODEL=${MODEL:-gemma-3-1b-it-qat-4bit}
out=$(mktemp -d)

echo "lint: bash -n and shellcheck on hush"
bash -n hush
shellcheck -S warning hush

# The working tree's files, but not ignored ones, and only files and links:
# Claude Code's sandbox puts device files over names such as .bashrc.
mkdir "$out/hush-test"
git ls-files -co --exclude-standard | while IFS= read -r f; do if [ -f "$f" ] || [ -L "$f" ]; then echo "$f"; fi; done |
	tar -cf - -T - | tar -C "$out/hush-test" -xf -
lock=$(sha256sum kit/hush-sandbox/files/requirements.lock | cut -c1-12)

# up NAME starts a test bed unless it's running, and notes that we started it.
up() {
	state=$(kylix-testbed status | awk -v n="$1" '$1 == n {print $3}')
	[ -n "$state" ] || { echo "no test bed $1" >&2; return 1; }
	[ "$state" = Running ] && return 0
	kylix-testbed start "$1" >/dev/null || { echo "couldn't start $1 (at most two test beds run at once)" >&2; return 1; }
	echo "$1" >>"$out/started"
}
down() {
	if grep -qx "$1" "$out/started" 2>/dev/null; then kylix-testbed stop "$1" >/dev/null || true; fi
}
alias_of() { kylix-testbed status | awk -v n="$1" '$1 == n {print $4}'; }

# on NAME COMMAND copies the source to ~/in/hush-test on the test bed, runs
# COMMAND there as tester, and removes it again.
on() {
	up "$1"
	h=$(alias_of "$1")
	tar -C "$out/hush-test" -cf - . | ssh "$h" "rm -rf in/hush-test && mkdir -p in/hush-test && tar -C in/hush-test -xf -"
	rc=0
	ssh "$h" "cd in/hush-test && $2" || rc=$?
	ssh "$h" "rm -rf in/hush-test" || true
	return $rc
}

path='export PATH=/usr/local/bin:$PATH'
mac_unit='/usr/bin/python3 -I -m unittest discover tests'
# The MLX server through hush itself, on a spare port, with mlx-lm in .venv
# and hush's data in a folder of its own.
serve='m=$(find "$HOME/models" -maxdepth 2 -type d -name "'"$MODEL"'" 2>/dev/null | head -n 1); if [ -z "$m" ]; then echo "SKIP server: no '"$MODEL"' in ~/models"; else c=$HOME/.cache/kylix-tests/hush; v=$c/mlx; if [ ! -x $v/bin/python ]; then rm -rf $v && uv venv -q -p 3.12 $v && uv pip install -q -p $v/bin/python mlx-lm; fi; ln -sfn $v .venv && export XDG_DATA_HOME=$PWD/.t/share XDG_STATE_HOME=$PWD/.t/state && mkdir -p .t && (rc=0; HUSH_MODEL=$m HUSH_PORT=18080 ./hush serve </dev/null || rc=1; [ $rc = 1 ] || curl -fsS -m 120 http://127.0.0.1:18080/v1/chat/completions -H "Content-Type: application/json" -d "{\"model\":\"default_model\",\"max_tokens\":20,\"messages\":[{\"role\":\"user\",\"content\":\"Reply with one word: the capital of France?\"}]}" >.t/answer || rc=1; HUSH_PORT=18080 ./hush stop; cat .t/answer 2>/dev/null; echo; [ $rc = 0 ] && grep -qi paris .t/answer); fi'
# The sandbox's packages, by hash, as its image installs them.
anon='c=$HOME/.cache/kylix-tests/hush; v=$c/anon-'"$lock"'; if [ ! -x $v/bin/python ]; then rm -rf $c/anon-'"$lock"' && find $c -maxdepth 1 -name "anon-*" -exec rm -rf {} + 2>/dev/null; uv venv -q -p 3.12 $v && uv pip install -q -p $v/bin/python --require-hashes -r kit/hush-sandbox/files/requirements.lock; fi; $v/bin/python -m unittest discover tests'

names=
job() {
	name=$1
	shift
	("$@") >"$out/$name.log" 2>&1 &
	eval "pid_$name=$!"
	names="$names $name"
}
failed=0
result() {
	pid=
	eval "pid=\$pid_$1"
	if wait "$pid"; then
		echo "PASS $1"
	else
		echo "FAIL $1: see $out/$1.log"
		failed=1
	fi
	grep -h '^SKIP' "$out/$1.log" || true
}

job macos on "$MAC" "$path && $mac_unit && bash tests/test_paths.sh && $serve"
job debian on "$DEB" "$path && $anon"
result macos
result debian
down "$MAC"
down "$DEB"

if [ $failed = 0 ]; then
	rm -rf "$out" # keep the logs only when something failed
fi
exit $failed
