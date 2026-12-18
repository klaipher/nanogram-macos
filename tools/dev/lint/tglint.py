#!/usr/bin/env python3
"""Lint and test guardrails for changed code.

  tglint.py install                    download the pinned SwiftLint (checksum verified)
  tglint.py lint [--base REV]          lint changed Swift lines (default: working tree vs HEAD)
  tglint.py lint --commits A..B        lint the lines B changes relative to A, as committed in B
  tglint.py affected-packages [--base REV] [paths]
                                       packages `tg test` runs: NanogramKit plus changed packages with Tests/
  tglint.py default-base               the merge-base with the branch's upstream or origin/<branch> (else HEAD)
  tglint.py pre-push REMOTE URL        git pre-push hook (reads refs on stdin): lint the pushed lines, then tg check
  tglint.py install-hook [--uninstall]

Ported from Telegram-iOS 5ac4d079 (tools/dev/lint/tglint.py). macOS changes: tools in
~/.cache/nanogram-macos/tools, submodules/ and core-xprojects/ are vendored, affected_packages (SwiftPM
packages with a Tests/ folder) replaces the Bazel affected_tests, and pre-push runs `tg check`.
See docs/local-development.md.
"""

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import zipfile

import changelog_reminder

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..', '..'))
LINT_DIR = os.path.join(ROOT, 'tools', 'dev', 'lint')
CONFIG = os.path.join(LINT_DIR, 'swiftlint.yml')

SWIFTLINT_VERSION = '0.65.1'
SWIFTLINT_URL = 'https://github.com/realm/SwiftLint/releases/download/{v}/portable_swiftlint.zip'.format(v=SWIFTLINT_VERSION)
# GitHub's asset digest for portable_swiftlint.zip (macOS universal binary).
SWIFTLINT_SHA256 = 'c1e429b0599cf1b516f369a2d9ec04eaf0e436f3c12b637df8851fa52ff694d0'

ZERO_SHA = '0' * 40

# Not ours to lint: vendored code and build outputs.
EXCLUDED_PREFIXES = ('submodules/', 'third-party/', 'core-xprojects/', 'build-output/')

# Force operations in tests crash only the test run; report them, don't block on them.
TEST_DOWNGRADED_RULES = {'force_unwrapping', 'force_try', 'force_cast', 'implicitly_unwrapped_optional'}

WIDE_TYPES = r'(?:Int|Int64|UInt64|Double|Float|Float64|CGFloat|TimeInterval|CFAbsoluteTime|CFTimeInterval|Date)'

# Tested on every `tg test`, whatever changed.
ALWAYS_TESTED = ('NanogramKit',)


def tools_dir():
    return os.environ.get('TG_TOOLS_DIR', os.path.join(os.path.expanduser('~'), '.cache', 'nanogram-macos', 'tools'))


def swiftlint_path():
    return os.path.join(tools_dir(), 'swiftlint-' + SWIFTLINT_VERSION, 'swiftlint')


def git(*args, cwd=None, check=True, input=None):
    result = subprocess.run(['git'] + list(args), cwd=cwd or ROOT, input=input, capture_output=True, text=True,
                            encoding='utf-8', errors='replace')
    if check and result.returncode != 0:
        raise RuntimeError('git {} failed: {}'.format(' '.join(args), result.stderr.strip()))
    return result.stdout


# --- SwiftLint install -------------------------------------------------------

def sha256_of(path):
    digest = hashlib.sha256()
    with open(path, 'rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            digest.update(chunk)
    return digest.hexdigest()


def cmd_install(_args):
    target = swiftlint_path()
    if os.path.exists(target):
        print('SwiftLint {} already installed: {}'.format(SWIFTLINT_VERSION, target))
        return 0
    directory = os.path.dirname(target)
    os.makedirs(os.path.dirname(directory), exist_ok=True)
    work = tempfile.mkdtemp(prefix='swiftlint-', dir=os.path.dirname(directory))
    try:
        archive = os.path.join(work, 'portable_swiftlint.zip')
        print('Downloading ' + SWIFTLINT_URL)
        with urllib.request.urlopen(SWIFTLINT_URL) as response, open(archive, 'wb') as out:
            shutil.copyfileobj(response, out)
        actual = sha256_of(archive)
        if actual != SWIFTLINT_SHA256:
            print('error: checksum mismatch for portable_swiftlint.zip: got {}, want {}'.format(actual, SWIFTLINT_SHA256), file=sys.stderr)
            return 1
        unpacked = os.path.join(work, 'unpacked')
        with zipfile.ZipFile(archive) as z:
            member = z.getinfo('swiftlint')
            z.extract(member, unpacked)
        binary = os.path.join(unpacked, 'swiftlint')
        os.chmod(binary, 0o755)
        os.makedirs(directory, exist_ok=True)
        os.replace(binary, target)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    print('Installed SwiftLint {} to {}'.format(SWIFTLINT_VERSION, target))
    return 0


# --- Changed lines -------------------------------------------------------------

HUNK_RE = re.compile(r'^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@')


def parse_unified_diff(text):
    """Maps each new-side path in a `git diff -U0` to the set of added/changed line numbers."""
    changed = {}
    path = None
    for line in text.splitlines():
        if line.startswith('+++ '):
            target = line[4:].rstrip('\t')
            if target == '/dev/null':
                path = None
            else:
                path = target[2:] if target.startswith('b/') else target
                changed.setdefault(path, set())
            continue
        match = HUNK_RE.match(line)
        if match and path is not None:
            start = int(match.group(1))
            count = 1 if match.group(2) is None else int(match.group(2))
            changed[path].update(range(start, start + count))
    return {p: lines for p, lines in changed.items()}


# A symlink's diff is its target path, not Swift, and the target may not exist (Telegram's tools/duck-lab
# links to files it no longer has); the file a symlink points at is linted under its own path.
def is_committed_symlink(rev, path):
    return git('ls-tree', rev, '--', path, check=False).startswith('120000 ')


def is_lintable(path):
    return (path.endswith('.swift') and not path.startswith(EXCLUDED_PREFIXES)
            and not os.path.isabs(path) and '..' not in path.split('/'))


def changed_lines_worktree(base):
    diff = git('-c', 'core.quotePath=false', 'diff', '-U0', '--no-color', '--no-ext-diff', '--no-textconv', '--diff-filter=AMR', '-M', base, '--', '*.swift')
    changed = parse_unified_diff(diff)
    for path in git('ls-files', '--others', '--exclude-standard', '-z', '--', '*.swift').split('\0'):
        if not is_lintable(path):
            continue
        full = os.path.join(ROOT, path)
        if os.path.islink(full):
            continue
        with open(full, encoding='utf-8', errors='replace') as f:
            count = sum(1 for _ in f)
        changed[path] = set(range(1, count + 1))
    changed = {p: l for p, l in changed.items() if is_lintable(p) and not os.path.islink(os.path.join(ROOT, p))}
    changed = drop_upstream_lines(changed, upstream_merge_parents(base, 'HEAD'), None)
    return {p: l for p, l in changed.items() if is_lintable(p)}


def changed_lines_commits(base, head):
    diff = git('-c', 'core.quotePath=false', 'diff', '-U0', '--no-color', '--no-ext-diff', '--no-textconv', '--diff-filter=AMR', '-M', base, head, '--', '*.swift')
    changed = {p: l for p, l in parse_unified_diff(diff).items() if is_lintable(p) and not is_committed_symlink(head, p)}
    changed = drop_upstream_lines(changed, upstream_merge_parents(base, head), head)
    return {p: l for p, l in changed.items() if is_lintable(p)}


# Where Telegram's own history lives: the `upstream` branch tg sync-upstream fast-forwards, its pushed copy,
# and the telegram remote.
UPSTREAM_REFS = ('refs/heads/upstream', 'refs/remotes/origin/upstream', 'refs/remotes/telegram/master')


def is_ancestor(commit, ref):
    return subprocess.run(['git', 'merge-base', '--is-ancestor', commit, ref], cwd=ROOT, capture_output=True).returncode == 0


def upstream_merge_parents(base, head):
    """The merged-in parents of merges in base..head that are upstream commits."""
    refs = [r for r in UPSTREAM_REFS if git('rev-parse', '--verify', '-q', r, check=False).strip()]
    if not refs:
        return []
    parents = []
    for line in git('rev-list', '--merges', '--parents', '{}..{}'.format(base, head), check=False).splitlines():
        for parent in line.split()[2:]:
            if any(is_ancestor(parent, r) for r in refs):
                parents.append(parent)
    return parents


def drop_upstream_lines(changed, parents, head):
    """Drops changed lines whose text is in the merged upstream version of the file: upstream's code, not ours."""
    if not parents:
        return changed
    kept = {}
    for path, lines in changed.items():
        theirs = set()
        for parent in parents:
            theirs.update(git('show', '{}:{}'.format(parent, path), check=False).split('\n'))
        if head is None:
            ours = read_lines(os.path.join(ROOT, path))
        else:
            ours = git('show', '{}:{}'.format(head, path), check=False).split('\n')
        kept[path] = {n for n in lines if not (0 < n <= len(ours) and ours[n - 1] in theirs)}
    return kept


# --- Violations ------------------------------------------------------------------

def is_test_path(path):
    return '/Tests/' in '/' + path or path.startswith('Tests/')


def declared_wide_before(source_lines, name, line):
    """True when `name` is declared with a 64-bit or floating type before `line` (1-based)."""
    escaped = re.escape(name)
    patterns = [
        re.compile(r'\b' + escaped + r'\s*:\s*' + WIDE_TYPES + r'\b(?!\.)'),
        re.compile(r'\b(?:let|var)\s+' + escaped + r'\s*=\s*' + WIDE_TYPES + r'\('),
    ]
    for text in source_lines[:max(0, line - 1)]:
        if any(p.search(text) for p in patterns):
            return True
    return False


def load_reviews():
    """Only lint operations need the review helper from the pinned core."""
    import importlib.util
    path = os.path.join(LINT_DIR, '../../../submodules/telegram-ios/tools/dev/lint/reviews.py')
    if not os.path.isfile(path):
        raise RuntimeError('Missing review helper. Initialize submodules/telegram-ios at its committed pin.')
    spec = importlib.util.spec_from_file_location('nanogram_lint_reviews', path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def filter_violations(violations, changed, sources, entries=None):
    """Keeps violations on changed lines and applies the repo's adjustments.

    violations: dicts with path (repo-relative), line, character, severity ('error'/'warning'), rule_id, reason.
    sources: path -> list of source lines.
    """
    reviews = load_reviews()
    if entries is None:
        entries = reviews.read(os.path.join(LINT_DIR, "reviewed.json"))
    expired = {p: reviews.expired(entries, p, lines) for p, lines in sources.items()}
    kept = []
    for v in violations:
        path = v['path']
        if path not in changed:
            continue
        if v['line'] not in changed[path] and v['rule_id'] not in expired.get(path, set()):
            continue
        if reviews.reviewed(entries, path, v['rule_id'], v['line'], sources.get(path, [])):
            continue
        v = dict(v)
        if v['rule_id'] == 'int32_timestamp_arithmetic':
            text = sources.get(v['path'], [])
            if 0 < v['line'] <= len(text):
                start = max(0, (v.get('character') or 1) - 1)
                match = re.match(r'\w+', text[v['line'] - 1][start:])
                if match and match.group(0) != 'Int32' and declared_wide_before(text, match.group(0), v['line']):
                    continue
        if v['severity'] == 'error' and is_test_path(v['path']) and v['rule_id'] in TEST_DOWNGRADED_RULES:
            v['severity'] = 'warning'
        kept.append(v)
    kept.sort(key=lambda v: (v['path'], v['line'], v.get('character') or 0))
    return kept


def run_swiftlint(files, cwd):
    binary = os.environ.get('TG_SWIFTLINT', swiftlint_path())
    if not os.path.exists(binary):
        raise FileNotFoundError(binary)
    violations = []
    for i in range(0, len(files), 200):
        chunk = ['./' + path for path in files[i:i + 200]]
        result = subprocess.run(
            [binary, 'lint', '--quiet', '--no-cache', '--reporter', 'json', '--config', CONFIG] + chunk,
            cwd=cwd, capture_output=True, text=True)
        if result.returncode not in (0, 2):
            raise RuntimeError('swiftlint failed ({}): {}'.format(result.returncode, result.stderr.strip()))
        for item in json.loads(result.stdout or '[]'):
            path = os.path.relpath(os.path.realpath(item['file']), os.path.realpath(cwd))
            violations.append({
                'path': path,
                'line': item.get('line') or 0,
                'character': item.get('character'),
                'severity': (item.get('severity') or '').lower(),
                'rule_id': item.get('rule_id'),
                'reason': item.get('reason'),
            })
    return violations


def read_lines(path):
    with open(path, encoding='utf-8', errors='replace') as f:
        return f.read().splitlines()


def lint_changed(changed, commit=None):
    """Returns the kept violations. With `commit`, lints the files as committed there."""
    if not changed:
        return []
    reviews = load_reviews()
    if commit is None:
        entries = reviews.read(os.path.join(LINT_DIR, 'reviewed.json'))
    else:
        committed_config = git('cat-file', 'blob', f'{commit}:tools/dev/lint/swiftlint.yml')
        with open(CONFIG, encoding='utf-8') as config:
            if config.read() != committed_config:
                raise RuntimeError('swiftlint.yml differs from the pushed commit. Check out the reviewed configuration.')
        entries = reviews.committed(git, commit)
    review_paths = {entry['path'] for entry in entries}
    files = sorted(p for p, lines in changed.items() if lines or p in review_paths)
    if not files:
        return []
    if commit is None:
        cwd = ROOT
        for path in files:
            full = os.path.join(ROOT, path)
            if os.path.islink(full) or os.path.commonpath([os.path.realpath(ROOT), os.path.realpath(full)]) != os.path.realpath(ROOT):
                raise RuntimeError('Swift lint source must be a regular file within the checkout')
        sources = {p: read_lines(os.path.join(ROOT, p)) for p in files}
        return filter_violations(run_swiftlint(files, cwd), changed, sources, entries)
    work = tempfile.mkdtemp(prefix='tglint-')
    try:
        sources = {}
        for p in files:
            content = git('show', '{}:{}'.format(commit, p))
            dest = os.path.join(work, p)
            os.makedirs(os.path.dirname(dest), exist_ok=True)
            with open(dest, 'w', encoding='utf-8') as f:
                f.write(content)
            sources[p] = content.splitlines()
        return filter_violations(run_swiftlint(files, work), changed, sources, entries)
    finally:
        shutil.rmtree(work, ignore_errors=True)


def report(violations, strict):
    errors = 0
    for v in violations:
        if v['severity'] == 'error' or strict:
            errors += 1
        print('{}:{}:{}: {}: {} ({})'.format(v['path'], v['line'], v.get('character') or 1, v['severity'], v['reason'], v['rule_id']))
    return errors


def missing_swiftlint_message():
    return 'SwiftLint {} is not installed. Run: python3 tools/dev/lint/tglint.py install'.format(SWIFTLINT_VERSION)


def cmd_lint(args):
    if args.commits:
        if '...' in args.commits or '..' not in args.commits:
            print('error: --commits takes A..B', file=sys.stderr)
            return 2
        base, _, head = args.commits.partition('..')
        changed = changed_lines_commits(base, head or 'HEAD')
        commit = head or 'HEAD'
    else:
        changed = changed_lines_worktree(args.base)
        commit = None
    try:
        violations = lint_changed(changed, commit)
    except FileNotFoundError:
        print('error: ' + missing_swiftlint_message(), file=sys.stderr)
        return 2
    errors = report(violations, args.strict)
    print('tglint: {} changed Swift file(s), {} finding(s), {} blocking'.format(len(changed), len(violations), errors))
    return 1 if errors else 0


# --- Build flags -------------------------------------------------------------------

# Swift traps on overflow, failed force unwraps and bad casts unless these are set.
TRAP_REMOVING_FLAGS = r'-Ounchecked|-remove-runtime-asserts|-enforce-exclusivity=unchecked|-assert-config +Unchecked'


def find_trap_removing_flags(root=None):
    result = subprocess.run(
        ['git', 'grep', '-n', '-E', '-e', TRAP_REMOVING_FLAGS, '--', '*Package.swift', '*.xcconfig', '*.pbxproj',
         'tools/dev/tg', 'tools/dev/nanogram/*.py', ':!submodules', ':!third-party', ':!core-xprojects'],
        cwd=root or ROOT, capture_output=True, text=True)
    return result.stdout.splitlines()


# --- Affected packages -----------------------------------------------------------

PACKAGE_PATH_RE = re.compile(r'^packages/([^/]+)/.')


def affected_packages(paths, root=None):
    """SwiftPM packages under packages/ that have a Tests/ folder and whose files changed, sorted."""
    root = root or ROOT
    packages = set()
    for path in paths:
        match = PACKAGE_PATH_RE.match(path)
        if not match:
            continue
        directory = os.path.join(root, 'packages', match.group(1))
        if os.path.isfile(os.path.join(directory, 'Package.swift')) and os.path.isdir(os.path.join(directory, 'Tests')):
            packages.add(match.group(1))
    return sorted(packages)


def packages_to_test(paths, root=None):
    """ALWAYS_TESTED, then the affected packages."""
    affected = affected_packages(paths, root)
    return list(ALWAYS_TESTED) + [p for p in affected if p not in ALWAYS_TESTED]


def worktree_changed_paths(base='HEAD'):
    paths = git('diff', '--name-only', '--no-renames', base).splitlines()
    paths += git('ls-files', '--others', '--exclude-standard').splitlines()
    return sorted(set(paths))


def default_base():
    """Where unpushed work starts: the merge-base with the branch's upstream (else origin/<branch>), or HEAD."""
    upstream = git('rev-parse', '--abbrev-ref', '--symbolic-full-name', '@{upstream}', check=False).strip()
    if not upstream:
        branch = git('symbolic-ref', '--quiet', '--short', 'HEAD', check=False).strip()
        if branch and git('rev-parse', '--verify', '--quiet', 'refs/remotes/origin/' + branch, check=False).strip():
            upstream = 'origin/' + branch
    if upstream:
        base = git('merge-base', 'HEAD', upstream, check=False).strip()
        if base:
            return base
    return 'HEAD'


def cmd_affected_packages(args):
    paths = args.paths or worktree_changed_paths(args.base or default_base())
    for package in packages_to_test(paths):
        print(package)
    return 0


def cmd_default_base(_args):
    print(default_base())
    return 0


# --- pre-push ----------------------------------------------------------------------

def push_base(remote, local_sha, remote_sha):
    """The commit the pushed range starts from, or None when it cannot be found."""
    if remote_sha != ZERO_SHA and subprocess.run(['git', 'cat-file', '-e', remote_sha + '^{commit}'],
                                                 cwd=ROOT, capture_output=True).returncode == 0:
        return git('merge-base', remote_sha, local_sha, check=False).strip() or remote_sha
    # New branch: start where it leaves what the remote already has.
    first = git('rev-list', '--reverse', local_sha, '--not', '--remotes=' + remote, check=False).split()
    if not first:
        return None
    parent = git('rev-parse', '--verify', '--quiet', first[0] + '^', check=False).strip()
    return parent or None


def parse_push_refs(text):
    refs = []
    for line in text.splitlines():
        parts = line.split()
        if len(parts) == 4:
            refs.append(tuple(parts))
    return refs


def scrub_git_hook_environment(environ=os.environ):
    for name in [name for name in environ if name.startswith('GIT_')]:
        del environ[name]


def run_quality(base, tip):
    quality = os.path.join(ROOT, 'submodules/telegram-ios/tools/dev/lint/quality.py')
    return subprocess.run([sys.executable, '-B', quality, '--base', base, '--tip', tip, '--require-tools'], cwd=ROOT).returncode


def cmd_pre_push(args):
    if os.environ.get('TG_PRE_PUSH') == '0':
        return 0
    pushed = sys.stdin.read()
    scrub_git_hook_environment()
    refs = parse_push_refs(pushed)
    parity_script = os.path.join(ROOT, 'tools', 'dev', 'parity', 'parity.py')
    if os.path.exists(parity_script) and subprocess.run([sys.executable, parity_script, 'push', '--root', ROOT, args.remote],
                                                        input=pushed, text=True).returncode != 0:
        return 1
    shared_script = os.path.join(ROOT, 'tools', 'dev', 'native', 'check_shared.py')
    if os.path.exists(shared_script):
        # Check each pushed commit (not whatever HEAD is), against the manifest of the core commit that commit pins.
        pushed_shas = []
        for _local_ref, local_sha, _remote_ref, _remote_sha in refs:
            if local_sha != ZERO_SHA and local_sha not in pushed_shas:
                pushed_shas.append(local_sha)
        for local_sha in pushed_shas or ['HEAD']:
            pinned = git('rev-parse', '--verify', '--quiet', local_sha + ':submodules/telegram-ios', check=False).strip()
            checked_out = subprocess.run(['git', '-C', os.path.join(ROOT, 'submodules', 'telegram-ios'), 'rev-parse', 'HEAD'],
                                         capture_output=True, text=True).stdout.strip()
            if pinned and checked_out and pinned != checked_out:
                print(f'tglint: submodules/telegram-ios is checked out at {checked_out[:10]} but {local_sha[:10]} pins {pinned[:10]}; '
                      'the manifest in shared/ would be the wrong one. Run `git submodule update --init` and push again', file=sys.stderr)
                return 1
            if subprocess.run([sys.executable, shared_script, '--side', 'mac', '--quiet', '--ref', local_sha], cwd=ROOT).returncode != 0:
                print(f'tglint: shared library pins of {local_sha[:10]} differ from shared/shared-libraries.json; push stopped (see the lines above)', file=sys.stderr)
                return 1
    head = git('rev-parse', 'HEAD', check=False).strip()
    check_base = None
    blocking = 0
    range_paths = []
    for local_ref, local_sha, remote_ref, remote_sha in refs:
        if local_sha == ZERO_SHA:
            continue  # deleting a ref
        base = push_base(args.remote, local_sha, remote_sha)
        if base is None:
            print('tglint: {}: nothing new to check'.format(local_ref))
            continue
        if check_base is None or local_sha == head:
            check_base = base
        print('tglint: checking {} ({}..{})'.format(local_ref, base[:10], local_sha[:10]))
        range_paths += git('diff', '--name-only', '--no-renames', base, local_sha, check=False).splitlines()
        try:
            violations = lint_changed(changed_lines_commits(base, local_sha), local_sha)
        except FileNotFoundError:
            print('error: ' + missing_swiftlint_message(), file=sys.stderr)
            return 1
        blocking += report(violations, os.environ.get('TG_LINT_STRICT') == '1')
        if run_quality(base, local_sha):
            return 1
    if blocking:
        print('tglint: {} blocking lint finding(s); push stopped. Fix the reported findings.'.format(blocking), file=sys.stderr)
        return 1
    note = changelog_reminder.reminder(range_paths)
    if note:
        print('tglint: ' + note, file=sys.stderr)
        if os.environ.get('TG_CHANGELOG_STRICT') == '1':
            return 1
    if os.environ.get('TG_PRE_PUSH_CHECK') == '0' or check_base is None:
        return 0
    if git('status', '--porcelain', '--untracked-files=no', check=False).strip():
        print('tglint: warning: the working tree has uncommitted changes; tg check runs on the working tree, not the pushed commits')
    tg = os.path.join(ROOT, 'tools', 'dev', 'tg')
    print('tglint: tools/dev/tg check --base ' + check_base[:10], flush=True)
    if subprocess.call([tg, 'check', '--base', check_base], cwd=ROOT) != 0:
        print('tglint: tg check failed; push stopped', file=sys.stderr)
        return 1
    return 0


HOOK_MARKER = '# installed by tools/dev/lint/tglint.py'
HOOK_SCRIPT = '''#!/bin/sh
{marker}
# Runs the pre-push checks of the checkout being pushed from.
root="$(git rev-parse --show-toplevel)" || exit 1
if [ ! -x "$root/tools/dev/lint/pre-push" ]; then
  exit 0
fi
exec "$root/tools/dev/lint/pre-push" "$@"
'''.format(marker=HOOK_MARKER)


def cmd_install_hook(args):
    hooks = git('rev-parse', '--git-path', 'hooks').strip()
    hooks = hooks if os.path.isabs(hooks) else os.path.join(ROOT, hooks)
    path = os.path.join(hooks, 'pre-push')
    existing = None
    if os.path.exists(path):
        with open(path, encoding='utf-8', errors='replace') as f:
            existing = f.read()
    ours = existing is not None and HOOK_MARKER in existing
    if args.uninstall:
        if ours:
            os.remove(path)
            print('Removed ' + path)
        else:
            print('No tglint pre-push hook at ' + path)
        return 0
    if existing is not None and not ours:
        print('error: {} exists and is not ours; not replacing it'.format(path), file=sys.stderr)
        return 1
    os.makedirs(hooks, exist_ok=True)
    with open(path, 'w', encoding='utf-8') as f:
        f.write(HOOK_SCRIPT)
    os.chmod(path, 0o755)
    print('Installed ' + path)
    return 0


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest='command', required=True)
    sub.add_parser('install')
    lint = sub.add_parser('lint')
    lint.add_argument('--base', default='HEAD', help='compare the working tree with this revision')
    lint.add_argument('--commits', help='A..B: lint what B changes relative to A, as committed')
    lint.add_argument('--strict', action='store_true', help='warnings block too')
    affected = sub.add_parser('affected-packages')
    affected.add_argument('--base', help='compare the working tree with this revision (default: default-base)')
    affected.add_argument('paths', nargs='*')
    sub.add_parser('default-base')
    push = sub.add_parser('pre-push')
    push.add_argument('remote')
    push.add_argument('url', nargs='?')
    hook = sub.add_parser('install-hook')
    hook.add_argument('--uninstall', action='store_true')
    args = parser.parse_args(argv)
    return {
        'install': cmd_install,
        'lint': cmd_lint,
        'affected-packages': cmd_affected_packages,
        'default-base': cmd_default_base,
        'pre-push': cmd_pre_push,
        'install-hook': cmd_install_hook,
    }[args.command](args)


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
