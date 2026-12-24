#!/usr/bin/env python3
"""Claude Code asks this before it runs a gh command (.claude/settings.json). It stops one that merges a pull request of
Vitrine while scripts/merge-gate.sh refuses. Whatever it cannot read for certain goes through, and so does a merge
tried again after TRIES refusals: it guards against a habit, not against a decision.

The command is only read, never run or expanded by a shell."""
import hashlib
import json
import os
import re
import signal
import subprocess
import sys
import tempfile

REPO = 'my-name-is-jeff/vitrine'
SECONDS = 20   # for GitHub's answers together, well under the timeout in settings.json, after which a merge would go through
TRIES = 2     # refusals of a merge in one session, for one reason, before the next try goes through
GATE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'scripts', 'merge-gate.sh')
BEFORE_A_COMMAND = {'if', 'then', 'elif', 'else', 'while', 'until', 'do', '!', '{'}
WRAPPERS = {'time', 'command', 'exec', 'env', 'nohup', 'nice', 'timeout'}
ASSIGNMENT = re.compile(r'(\w+)=(.*)', re.S)
# The options of `gh pr merge` and `gh api` that take a value.
TAKES_VALUE = {'-A', '--author-email', '-b', '--body', '-F', '--body-file', '--match-head-commit', '-t', '--subject', '-R', '--repo',
               '-X', '--method', '-f', '--raw-field', '--field', '-H', '--header', '-q', '--jq', '--template', '-p', '--preview',
               '--input', '--hostname', '--cache'}


def commands(text, i=0, nested=False):
    """The simple commands of a shell script as lists of words, and where the script ended. Quoted text, comments and
    here-documents stay text; $(...) is read as commands of its own and leaves '$()' in the word around it."""
    found, words, word, skip, depth, documents = [], [], None, False, 0, []

    def end_word():
        nonlocal word, skip
        if word is not None and not skip:
            words.append(word)
        if word is not None:
            word, skip = None, False

    def end_command():
        nonlocal words, skip
        end_word()
        if words:
            found.append(words)
        words, skip = [], False

    def substitution(start):
        inner, end = commands(text, start, True)
        found.extend(inner)
        return end

    while i < len(text):
        c = text[i]
        if text.startswith('\\\n', i):
            i += 2
        elif c in ' \t\r':
            end_word()
            i += 1
        elif c == '#' and word is None:
            i = (text.find('\n', i) + 1 or len(text) + 1) - 1
        elif c == '\n':
            end_command()
            i += 1
            for tabs, delimiter in documents:
                while i < len(text):
                    line, _, _ = text[i:].partition('\n')
                    i += len(line) + 1
                    if (line.lstrip('\t') if tabs else line) == delimiter:
                        break
            documents = []
        elif text.startswith('$((', i):
            i = text.index('))', i) + 2
            word = (word or '') + '$()'
        elif text.startswith('$(', i):
            i = substitution(i + 2)
            word = (word or '') + '$()'
        elif text.startswith('${', i):
            end = text.index('}', i) + 1
            word = (word or '') + text[i:end]
            i = end
        elif c == "'" or text.startswith("$'", i):
            quoted = re.compile(r"'([^']*)'" if c == "'" else r"\$'((?:\\.|[^'\\])*)'", re.S).match(text, i)
            word = (word or '') + quoted[1]
            i = quoted.end()
        elif c == '"':
            word = word or ''
            i += 1
            while text[i] != '"':
                if text.startswith('$(', i) and not text.startswith('$((', i):
                    i = substitution(i + 2)
                    word += '$()'
                elif text[i] == '\\':
                    word += text[i + 1]
                    i += 2
                else:
                    word += text[i]
                    i += 1
            i += 1
        elif c == '\\':
            word = (word or '') + text[i + 1]
            i += 2
        elif c in '<>' or text.startswith('&>', i):
            if word is not None and word.isdigit():
                word = None   # the 2 of 2>/dev/null
            end_word()
            document = re.compile(r'''<<(-?)[ \t]*(?:'([^'\n]+)'|"([^"\n]+)"|\\?([\w.-]+))''').match(text, i)
            if document and not text.startswith('<<<', i):
                documents.append((document[1], document[2] or document[3] or document[4]))
                i = document.end()
            else:
                i = re.compile(r'&?[<>]+[&|]?').match(text, i).end()
                skip = True
        elif c in ';|&()`':
            end_command()
            i += 1
            if c == '(':
                depth += 1
            elif c == ')':
                if nested and not depth:
                    return found, i
                depth = max(0, depth - 1)
        else:
            word = (word or '') + c
            i += 1
    if nested:
        raise ValueError('no ) for a $(')
    end_command()
    return found, i


def options(words):
    """gh's options by name, and its other arguments."""
    given, others = {}, []
    words = iter(words)
    for word in words:
        if not word.startswith('-') or word == '-':
            others.append(word)
            continue
        name, equals, value = word.partition('=')
        if not word.startswith('--'):
            letters = word[1:].lstrip('dimrsh')   # -sR is -s -R
            name, value = '-' + (letters[:1] or word[1]), letters[1:].lstrip('=')
            equals = len(letters) > 1
        if name in TAKES_VALUE and not equals:
            value = next(words, '')
        given[name] = value
    return given, others


def is_here(directory):
    """Whether gh, called there without a repository, means Vitrine."""
    config = subprocess.run(['git', '-C', directory, 'config', '--get-regexp', r'^remote\..*\.(url|gh-resolved)$'], capture_output=True, text=True).stdout
    remotes, chosen = {}, None
    for name, value in re.findall(r'^remote\.(\S+) (.*)$', config, re.M):
        remote, _, key = name.rpartition('.')
        if key == 'url':
            remotes.setdefault(remote, value)
        else:   # gh repo set-default: this remote, or another repository's name
            chosen = remote if value == 'base' else '/' + value
    chosen = chosen or next((name for name in ('upstream', 'github', 'origin', *remotes) if name in remotes), '')
    return re.search(r'[/:]' + REPO + r'(\.git)?/?$', remotes.get(chosen, chosen), re.I) is not None


def merges(command, directory):
    """The pull requests of Vitrine the command merges: a number, branch or address each, '' where it cannot be told."""
    variables = {}
    for words in commands(command)[0]:
        words = [re.sub(r'\$(?:\{(\w+)\}|(\w+))', lambda m: variables.get(m[1] or m[2], m[0]), word) for word in words]
        own = dict(variables)
        wrapped = False
        while words:
            assigned = ASSIGNMENT.fullmatch(words[0])
            if assigned:
                own[assigned[1]] = assigned[2]
            elif words[0] in WRAPPERS:
                wrapped = True
            elif words[0] not in BEFORE_A_COMMAND and not (wrapped and re.match(r'[-\d]', words[0])):   # timeout -k 5 60
                break
            words.pop(0)
        if not words or words[0] == 'export':
            variables = own
            variables.update(m.groups() for m in map(ASSIGNMENT.fullmatch, words) if m)
        elif words[0] == 'cd' and len(words) > 1:
            directory = os.path.join(directory, os.path.expanduser(words[1]))
        elif words[0] == 'gh':
            given, others = options(words[1:])
            if others[:2] == ['pr', 'merge'] and not given.keys() & {'--help', '-h', '--disable-auto'}:
                pull = others[2] if len(others) > 2 else ''
                address = re.match(r'https://github\.com/([^/]+/[^/]+)/pull/(\d+)', pull)
                repo = address[1] if address else given.get('--repo') or given.get('-R') or own.get('GH_REPO')
                pull = address[2] if address else pull
            elif others[:1] == ['api'] and (given.get('--method') or given.get('-X') or '').upper() == 'PUT':
                call = re.fullmatch(r'(?:https://api\.github\.com)?/?repos/([^/]+/[^/]+)/pulls/([^/]+)/merge', (others + [''])[1])
                if not call:
                    continue
                repo, pull = call.groups()
                if repo == '{owner}/{repo}':
                    repo = own.get('GH_REPO')
            else:
                continue
            repo = re.sub(r'^(https://)?github\.com/|\.git$', '', repo or '').lower()
            if repo == REPO or not repo and is_here(directory):
                yield '' if '$' in pull else pull


def refusals(session, pulls, reason):
    """How often this merge was refused, this time included. Counted in a file, as each call is a process of its own; the
    count starts again once a try went through, and with another reason, such as a newer failed run."""
    name = hashlib.sha256(json.dumps([session, sorted(set(pulls)), reason]).encode()).hexdigest()[:24]
    path = os.path.join(tempfile.gettempdir(), 'vitrine-merge-gate-' + name)
    with open(path, 'a+') as f:
        f.write('.')
        f.seek(0)
        count = len(f.read())
    if count > TRIES:
        os.remove(path)
    return count


def main():
    call = json.load(sys.stdin)
    command = call.get('tool_input', {}).get('command', '')
    if 'merge' not in command:
        return
    try:
        pulls = list(merges(command, call.get('cwd') or '.'))
    except (ValueError, IndexError, TypeError):
        return   # not a script this can read
    if not pulls:
        return
    gate = subprocess.Popen(['sh', GATE, *dict.fromkeys(pulls)], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True, start_new_session=True)
    try:
        said = gate.communicate(timeout=SECONDS)[1].strip()
        refused = gate.returncode and (said or 'merge-gate: scripts/merge-gate.sh failed, so this merge waits.')
    except subprocess.TimeoutExpired:
        os.killpg(gate.pid, signal.SIGKILL)   # the gh it waits for too
        refused = f'merge-gate: GitHub did not answer in {SECONDS} s, so this merge waits. Everything but the merge can go on.'
    if not refused:
        return
    count = refusals(call.get('session_id'), pulls, refused)
    if count > TRIES:
        json.dump({'systemMessage': f'Merge let through on try {count}, against this: {refused}'}, sys.stdout)
    else:
        refused += (f' This was try {count}. Try {TRIES + 1} goes through: use it only once you have read the failed run and know that '
                    'this merge neither caused the failure nor hides it, and tell the user why.')
        json.dump({'hookSpecificOutput': {'hookEventName': 'PreToolUse', 'permissionDecision': 'deny',
                                          'permissionDecisionReason': refused}}, sys.stdout)


main()
