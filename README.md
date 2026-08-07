# gh-stack reproduction

Minimal reproduction of five issues in [`github/gh-stack`](https://github.com/github/gh-stack) **v0.0.8** (`gh` 2.96.0).

This repo is a throwaway. Its four PRs and two stacks exist only as reproduction fixtures.

| # | Issue | Severity |
|---|---|---|
| 1 | `gh stack push` destroys remote commits and closes the PR, despite documenting `--force-with-lease` | **critical — data loss** |
| 2 | `gh stack push` / `submit` push nothing and report success (remote auto-detection returns an empty name) | high |
| 3 | `gh stack checkout` reports "Local stack matches remote" when heads differ | high |
| 4 | `gh stack view` silently ignores positional args, including a valid but different stack number | medium |
| 5 | No non-interactive way to select a stack when the current branch is in several | medium |

## Layout

Two stacks off a shared `main`:

```
main ← stack-a-one (#1) ← stack-a-two (#2)      stack #3
main ← stack-b-one (#4) ← stack-b-two (#5)      stack #6
```

Note that stack numbers share the PR/issue sequence — `#3` and `#6` are stacks, `#1/#2/#4/#5` are PRs. That collision is what makes issue 4 sharp.

## Running it

```bash
./reproduce.sh                # issues 2-5, non-destructive
./reproduce.sh --destructive  # also proves issue 1, then restores and reopens
```

The script refuses to run in a repo not named `*gh-stack-repro*`.

## Issue 1 in short

```
$ git rev-parse --short=10 stack-b-two           # local
90954686b3
$ git rev-parse --short=10 origin/stack-b-two    # remote, one commit ahead
9f573e59df

$ gh stack checkout 6
✓ Local stack matches remote — switching to branch (stack #6)

$ gh stack push --remote origin
Pushing 2 branches to origin...
✓ Pushed 2 branches
```

Afterwards the remote branch is at `90954686b3`, the commit is gone, and PR #5 is **closed with no files**. Recovery needed `git fsck --lost-found`, a manual force-push, and `gh pr reopen`.

`gh stack push --help` claims:

> Uses --force-with-lease and --atomic to ensure safe, all-or-nothing pushes.

The lease appears to be computed from the extension's own tracking rather than a fresh read of the remote, so it never fires.

### How a branch gets behind

Any plain-git operation the extension doesn't mediate. Ours was building in a `git worktree` and pushing to the PR branch:

```bash
git push origin scratch-ref:pr-branch   # remote moves; local branch does not
```

A plain `git fetch` after a colleague pushes does it too.

## Issue 2 in short

```
$ gh stack push
Pushing 2 branches to ....      <-- blank remote name
✓ Pushed 2 branches

$ git ls-remote --heads origin
  refs/heads/main               <-- nothing was pushed
```

Ruled out as causes: `insteadOf` URL rewriting (retested with a clean `GIT_CONFIG_GLOBAL`), the `repository` field in `.git/gh-stack`, and a missing `gh repo set-default`. The repo has one remote, named `origin`.

**Workaround:** `gh stack push --remote origin`.

## Minor notes

- Nothing local refreshes the cached `head` SHAs in `.git/gh-stack`; `gh stack checkout` leaves them stale.
- `gh stack view --json` omits the stack number that the text output prints, so scripts can't read it.
