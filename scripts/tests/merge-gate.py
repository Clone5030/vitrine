#!/usr/bin/env python3
"""The merge guard: .claude/hooks/merge-gate.py and scripts/merge-gate.sh, against a gh that only pretends. Nothing is merged
and GitHub is not asked."""
import itertools
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
with open(os.path.join(ROOT, '.claude', 'settings.json')) as f:
    HOOK = json.load(f)['hooks']['PreToolUse'][0]['hooks'][0]
R = 'My-Name-Is-Jeff/vitrine'

# Answers as `gh ... --jq` does. $CHECKS is GitHub's state, and pull request 7 is the one whose own check passed.
GH = '''#!/bin/sh
echo "$*" >> "$GH_CALLS"
case "$CHECKS $*" in
    offline*) echo "error connecting to api.github.com, token gho_secret" >&2; exit 1 ;;
    slow*) echo $$ > "$GH_CALLS"; exec sleep 60 ;;
    *"pr view"*" -- 7") echo sha7 ;;
    *"pr view"*) echo sha1 ;;
    runs*) file=newest; case "$*" in *head_sha=*) file=own ;; esac
        while [ "$1" != --jq ]; do shift; done
        exec jq -r "$2" "$(dirname "$0")/$file.json" ;;
    *head_sha=sha7*) echo success ;;
    *head_sha=*) echo failure ;;
    green*) echo "success https://github.com/run/2" ;;
    red*) echo "failure https://github.com/run/1" ;;
esac
'''

# The three typed on 2026-12-24, shortened, and the forms next to them.
MERGES = [
    f'S=/tmp/s; export GH_TOKEN=$(gh auth token --user My-Name-Is-Jeff); R={R}; cd $S/correct; gh pr merge 528 -R $R --squash '
    '--match-head-commit a3329d4 --subject "fix: alerts stay dark (#528)" --body-file $S/prtext/correct-squash.txt 2>&1 | tail -2; git log -1',
    f'''S=/tmp/s; cd $S/customize; R={R}
python3 -I -c "
p='$S/prtext/pr.md'; t=open(p).read().replace('@a','a'); open(p,'w').write(t)"
gh pr edit 541 -R $R --body-file $S/prtext/pr.md 2>&1 | grep -v 'hint\\|^  '
gh pr merge 541 -R $R --squash --subject "feat(player): change the player's look (#541)" 2>&1 | grep -v hint''',
    f'''S=/tmp/s; R={R}; export GH_TOKEN=$(gh auth token --user My-Name-Is-Jeff); cd $S/intelci
cat > $S/body.md <<'E'
Homebrew has no `dpkg` for Intel Macs, it's compiled "for half an hour.
E
N=$(gh pr create -R $R --title "ci: Intel Macs" --body-file $S/body.md | grep -oE '[0-9]+$')
sleep 4; gh pr merge $N -R $R --squash --subject "ci: build on Intel Macs (#$N)"; sleep 2''',
    'gh pr merge 12 --squash',
    'gh pr merge',
    f'gh pr merge https://github.com/{R}/pull/12 --auto',
    f'GH_REPO={R} gh pr -R{R} merge 12',
    f'for n in 1 2; do if true; then gh pr merge "$n" --repo={R}; fi; done',
    f'gh api -X PUT repos/{R}/pulls/12/merge -f merge_method=squash',
    f'out="$(gh api --method=put /repos/{R}/pulls/12/merge)" # done',
    f'timeout -k 5 60 gh pr merge 12 -sR {R}',
    'time -p gh pr merge -dst "fix: x" 12',
]
OTHERS = [
    'grep -rn "gh pr merge" scripts | head',
    "git commit -m 'chore: gh pr merge 5 waits for a green check; gh pr merge 6'",
    f'''cat > notes.md <<'E'
gh pr merge 12 -R {R}
E
git add notes.md && git commit -q -F notes.md''',
    f'echo ok # then: gh pr merge 12 -R {R}',
    'scripts/phone.py state',
    'PHONE_PORT=8086 scripts/phone.py gain 0 && PHONE_PORT=8086 scripts/phone.py play',
    'git merge -q refs/remotes/origin/main',
    f'gh pr view 12 -R {R} --json mergeable -q .mergeable',
    f'gh pr create -R {R} --title "fix: a merge" --body "Then gh pr merge 5"',
    f'gh api repos/{R}/pulls/12/merge',
    f'gh pr merge 12 -R {R} --disable-auto',
    'gh pr merge --help',
    'gh pr merge 12 -R someone/else',
    'gh pr merge 12 -sR someone/else',
    "cat > n <<'END!'\ngh pr merge 12\nEND!",
    'gh pr merge 12 -R $UNKNOWN',
    'cd /nowhere && gh pr merge 12',
    f'gh pr merge 12 -R {R} "unfinished',
]

failed = []


def check(true, what):
    if not true:
        failed.append(what)


with tempfile.TemporaryDirectory() as folder:
    fake, calls, here = (os.path.join(folder, name) for name in ('gh', 'calls', 'clone'))
    with open(fake, 'w') as f:
        f.write(GH)
    os.chmod(fake, 0o755)
    subprocess.run(['git', 'init', '-q', here], check=True)
    subprocess.run(['git', '-C', here, 'remote', 'add', 'origin', f'https://github.com/{R}.git'], check=True)

    sessions = itertools.count()
    told = []   # what the hook showed the user

    def ask(command, checks, project=ROOT, cwd=None, session=None):
        """Why the hook stops the command, or None, and what it asked GitHub. In a session of its own unless one is given."""
        open(calls, 'w').close()
        environment = dict(os.environ, PATH=folder + os.pathsep + os.environ['PATH'], CHECKS=checks, GH_CALLS=calls, TMPDIR=folder)
        call = {'hook_event_name': 'PreToolUse', 'tool_name': 'Bash', 'cwd': cwd or here,
                'session_id': session or f'session {next(sessions)}', 'tool_input': {'command': command}}
        hook = [HOOK['command']] + [arg.replace('${CLAUDE_PROJECT_DIR}', project) for arg in HOOK['args']]   # as Claude Code starts it
        ran = subprocess.run(hook, input=json.dumps(call), capture_output=True, text=True, env=environment)
        check(not ran.returncode and not ran.stderr, f'the hook itself failed on {command!r}: {ran.stderr}')
        answer = json.loads(ran.stdout) if ran.stdout else {}
        told.append(answer.get('systemMessage'))
        decision = answer.get('hookSpecificOutput', {})
        with open(calls) as f:
            return decision.get('permissionDecision') == 'deny' and decision['permissionDecisionReason'] or None, f.read().splitlines()

    for command in MERGES:
        check('run/1' in (ask(command, 'red')[0] or ''), f'red, and this merge went through: {command}')
        why, asked = ask(command, 'green')
        check(why is None and len(asked) == 1, f'green, and this merge was stopped or not looked at: {command}')
    for command in OTHERS:
        check(ask(command, 'red') == (None, []), f'no merge of Vitrine, but stopped or GitHub was asked: {command}')
    check(ask(f'gh pr merge 7 -R {R}', 'red')[0] is None, 'the pull request whose own check passed was stopped')
    check(ask(f'gh pr merge 7 -R {R}; gh pr merge 8 -R {R}', 'red')[0], 'a second merge went through behind one that may')
    offline = ask(f'gh pr merge 7 -R {R}', 'offline')[0] or ''
    check('could not read' in offline and 'secret' not in offline, f'gh cannot answer: {offline!r}')

    # The third try of a merge goes through and tells the user, and only that merge in that session.
    again = [ask(f'gh pr merge 12 -R {R}', 'red', session='one')[0] for _ in range(2)]
    check(all(again) and 'try 1' in again[0] and 'try 2' in again[1], f'the first two tries: {again}')
    check(ask(f'gh pr merge 8 -R {R}', 'red', session='one')[0], 'the tries of one merge let another through')
    check(ask(f'gh pr merge 12 -R {R}', 'red', session='two')[0], 'the tries of one session let another through')
    check(ask(f'gh pr merge 12 -R {R}', 'offline', session='one')[0], 'the tries for one reason let another through')
    check(ask(f'gh pr merge 12 -R {R} --squash', 'red', session='one')[0] is None and 'run/1' in (told[-1] or ''), f'the third try: {told[-1]!r}')
    check(ask(f'gh pr merge 12 -R {R}', 'red', session='one')[0], 'the count did not start again after the try that went through')

    many = '; '.join(f'gh pr merge {n} -R {R}' for n in range(20))
    check(len(ask(many, 'green')[1]) == 1, 'GitHub is asked again for each of several merges')
    check(ask('gh pr merge 12', 'red', os.path.join(folder, 'older'))[0] is None, 'a checkout without the hook file blocks')

    # A contributor's fork, with gh repo set-default pointing to it and then to Vitrine.
    fork = os.path.join(folder, 'fork')
    subprocess.run(['git', 'init', '-q', fork], check=True)
    for name, repo in (('origin', 'dev/vitrine'), ('upstream', R)):
        subprocess.run(['git', '-C', fork, 'remote', 'add', name, f'git@github.com:{repo}.git'], check=True)
    check(ask('gh pr merge 3', 'red', cwd=fork)[0], 'a merge went through in a fork whose upstream is Vitrine')
    subprocess.run(['git', '-C', fork, 'config', 'remote.origin.gh-resolved', 'base'], check=True)
    check(ask('gh pr merge 3', 'red', cwd=fork) == (None, []), "a merge in the contributor's own fork was stopped")
    subprocess.run(['git', '-C', fork, 'config', 'remote.origin.gh-resolved', R], check=True)
    check(ask('gh pr merge 3', 'red', cwd=fork)[0], 'a merge went through with Vitrine as the default repository')

    # The filters of merge-gate.sh, on runs as GitHub gives them.
    def runs(*conclusions):
        return {'workflow_runs': [{'conclusion': c, 'html_url': f'https://github.com/run/{i}',
                                   'head_repository': {'full_name': 'dev/vitrine' if fork else R}} for i, (c, fork) in enumerate(conclusions)]}
    ours, theirs = False, True
    red, none = [('cancelled', ours), ('success', theirs), ('failure', ours), ('success', ours)], [('action_required', ours), ('cancelled', ours)]
    for newest, own, stopped in (
            (red, none, 'run/2'), (red, [(None, theirs), ('success', theirs), ('failure', theirs)], None), (red, [('failure', ours), ('success', ours)], 'run/2'),
            ([('action_required', ours), ('failure', theirs), ('success', ours), ('failure', ours)], none, None), (none, none, None)):
        if not shutil.which('jq'):
            print('tests: scripts/tests/merge-gate.py: no jq, so the filters of scripts/merge-gate.sh are not tested')
            break
        for name, conclusions in (('newest', newest), ('own', own)):
            with open(os.path.join(folder, name + '.json'), 'w') as f:
                json.dump(runs(*conclusions), f)
        why = ask(f'gh pr merge 12 -R {R}', 'runs')[0]
        check(stopped in why if stopped and why else stopped == why, f'newest {newest}, own {own}: {why}')

    # A gh that hangs, with a limit of 1 s in a copy of the hook.
    impatient = os.path.join(folder, '.claude', 'hooks', 'merge-gate.py')
    os.makedirs(os.path.dirname(impatient))
    os.mkdir(os.path.join(folder, 'scripts'))
    shutil.copy(os.path.join(ROOT, 'scripts', 'merge-gate.sh'), os.path.join(folder, 'scripts'))
    with open(os.path.join(ROOT, '.claude', 'hooks', 'merge-gate.py')) as source, open(impatient, 'w') as copy:
        copy.write(source.read().replace('SECONDS = 20', 'SECONDS = 1'))
    start = time.monotonic()
    why, asked = ask(f'gh pr merge 7 -R {R}', 'slow', folder)
    check('did not answer in 1 s' in (why or '') and time.monotonic() - start < 10, f'gh hangs: {why!r} after {time.monotonic() - start:.0f} s')
    for _ in range(20):
        left = asked and not subprocess.run(['kill', '-0', asked[0]], capture_output=True).returncode
        if not left:
            break
        time.sleep(0.1)
    check(asked and not left, 'the gh that hangs was left running')

for what in failed:
    print('tests: ' + what, file=sys.stderr)
print(f'tests: scripts/tests/merge-gate.py {"failed" if failed else "passed"}')
sys.exit(bool(failed))
