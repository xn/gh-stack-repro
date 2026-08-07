#!/usr/bin/env bash
# Reproduction for gh-stack (github/gh-stack v0.0.8) issues.
#
#   1. gh stack push DESTROYS remote commits and closes the PR, despite its help
#      text promising --force-with-lease. (run with --destructive to see it)
#   2. gh stack push / submit silently push NOTHING and report success, because
#      remote auto-detection yields an empty remote name.
#   3. gh stack checkout reports "Local stack matches remote" when heads differ.
#   4. gh stack view silently ignores positional args, including a valid but
#      different stack number -- rendering the WRONG stack with no warning.
#   5. No non-interactive way to select a stack when the branch is in several.
#
# Usage:
#   ./reproduce.sh                # issues 2-5, non-destructive
#   ./reproduce.sh --destructive  # additionally proves the issue 1 data loss,
#                                 # then restores the branch and reopens the PR
#
# Setup, in a throwaway repo you own:
#   gh repo create <you>/gh-stack-repro --public --clone
#   cd gh-stack-repro
#   git commit --allow-empty -m init && git push -u origin main
#   curl -fsSLO https://raw.githubusercontent.com/<you>/gh-stack-repro/main/reproduce.sh
#   chmod +x reproduce.sh && ./reproduce.sh

set -euo pipefail
DESTRUCTIVE=0
[ "${1:-}" = "--destructive" ] && DESTRUCTIVE=1

# --- safety guard -----------------------------------------------------------
REPO="$(gh repo view --json nameWithOwner --jq .nameWithOwner)"
case "$REPO" in
  *gh-stack-repro*) ;;
  *) echo "REFUSING: expected a repo named *gh-stack-repro*, got '$REPO'."
     echo "This script creates branches and PRs, and can destroy commits."
     exit 1 ;;
esac

say() { printf '\n\033[1m######## %s ########\033[0m\n' "$1"; }
TRUNK="$(git symbolic-ref --short HEAD)"
echo "repo: $REPO   trunk: $TRUNK"
echo "gh:       $(gh --version | head -1)"
echo "gh stack: $(gh extension list | awk '/gh-stack/{print $3}')"

mkstack() { # mkstack <prefix> -> echoes the stack number
  local p="$1"
  git switch "$TRUNK" >/dev/null 2>&1
  for n in one two; do
    git switch -c "${p}-${n}" >/dev/null 2>&1
    echo "${p}-${n}" > "${p}-${n}.txt"
    git add "${p}-${n}.txt"; git commit -qm "feat: add ${p}-${n}.txt"
  done
  git switch "${p}-one" >/dev/null 2>&1
  gh stack init "${p}-one" "${p}-two" >/dev/null 2>&1
  # NOTE: --remote origin is required; see ISSUE 2. Without it the push is a
  # silent no-op and every PR creation below fails.
  gh stack push --remote origin >/dev/null 2>&1
  gh stack submit --auto 2>&1 | sed -n 's/.*(stack #\([0-9]*\)).*/\1/p'
}

# --- ISSUE 2 ----------------------------------------------------------------
say "ISSUE 2: push reports success while pushing nothing"
git switch "$TRUNK" >/dev/null 2>&1
git switch -c probe-one >/dev/null 2>&1; echo probe > probe.txt
git add probe.txt; git commit -qm "feat: add probe.txt"
git switch -c probe-two >/dev/null 2>&1; echo probe2 > probe2.txt
git add probe2.txt; git commit -qm "feat: add probe2.txt"
git switch probe-one >/dev/null 2>&1
gh stack init probe-one probe-two >/dev/null 2>&1
echo '$ gh stack push            # no --remote'
gh stack push 2>&1 | sed 's/^/    /' || true
echo '$ git ls-remote --heads origin | grep probe'
git ls-remote --heads origin | grep probe | sed 's/^/    /' || echo "    (nothing -- the branches were never pushed)"
echo
echo "EXPECTED: an error naming the unresolvable remote."
echo "ACTUAL:   'Pushing N branches to ....' (blank remote) then a success line."
echo '          Workaround: gh stack push --remote origin'
gh stack unstack --yes >/dev/null 2>&1 || rm -f .git/gh-stack
git switch "$TRUNK" >/dev/null 2>&1
git branch -D probe-one probe-two >/dev/null 2>&1 || true

# --- build two stacks -------------------------------------------------------
say "Building two stacks off the shared trunk '$TRUNK'"
STACK_A="$(mkstack stack-a)"; echo "stack A = #${STACK_A}"
STACK_B="$(mkstack stack-b)"; echo "stack B = #${STACK_B}"

# --- ISSUE 5 ----------------------------------------------------------------
say "ISSUE 5: no non-interactive stack selection from the shared trunk"
git switch "$TRUNK" >/dev/null 2>&1
echo "\$ gh stack view --short      # on '$TRUNK', trunk of BOTH #$STACK_A and #$STACK_B"
gh stack view --short 2>&1 | sed 's/^/    /' || true
echo "EXPECTED: a --stack <n> flag, or some non-interactive selector."
echo "ACTUAL:   told to use an interactive terminal; no flag exists."

# --- ISSUE 4 ----------------------------------------------------------------
say "ISSUE 4: 'gh stack view' silently ignores positional args"
git switch stack-b-one >/dev/null 2>&1
echo "on stack-b-one, which is in stack #$STACK_B"
echo "\$ gh stack view --short $STACK_A     # asking for the OTHER, real stack"
gh stack view --short "$STACK_A" 2>&1 | sed 's/^/    /' || true
echo "\$ gh stack view --short totalgarbage999"
gh stack view --short totalgarbage999 2>&1 | sed 's/^/    /' || true
echo "EXPECTED: 'unknown argument', or honour it like checkout does."
echo "ACTUAL:   discarded; renders stack #$STACK_B either way, with #$STACK_B in the header."
echo "NOTE:     stack numbers share the PR/issue sequence (#$STACK_A and #$STACK_B here),"
echo "          so a bare number is genuinely ambiguous."

# --- ISSUE 3 ----------------------------------------------------------------
say "ISSUE 3: 'Local stack matches remote' when it does not"
git switch stack-b-two >/dev/null 2>&1
LOST="$(git rev-parse HEAD)"
git reset --hard HEAD~1 >/dev/null 2>&1
echo "  local  stack-b-two = $(git rev-parse --short=10 HEAD)"
echo "  remote stack-b-two = $(git rev-parse --short=10 origin/stack-b-two)"
echo "\$ gh stack checkout $STACK_B"
gh stack checkout "$STACK_B" 2>&1 | sed 's/^/    /' || true
echo "\$ gh stack view --short      # any drift warning?"
gh stack view --short 2>&1 | sed 's/^/    /' || true
echo "EXPECTED: a warning that local heads diverge from remote."
echo "ACTUAL:   '✓ Local stack matches remote'; no warning, no ⚠ Needs rebase."

# --- ISSUE 1 ----------------------------------------------------------------
if [ "$DESTRUCTIVE" -eq 1 ]; then
  say "ISSUE 1: gh stack push DESTROYS the remote commit (data loss)"
  echo "help says: $(gh stack push --help 2>&1 | sed -n '3p')"
  echo "  remote stack-b-two before = $(git rev-parse --short=10 origin/stack-b-two)  (has stack-b-two.txt)"
  echo "\$ gh stack push --remote origin      # local is behind remote"
  gh stack push --remote origin 2>&1 | sed 's/^/    /' || true
  git fetch origin --quiet
  echo "  remote stack-b-two after  = $(git rev-parse --short=10 origin/stack-b-two)"
  if git cat-file -e "origin/stack-b-two:stack-b-two.txt" 2>/dev/null; then
    echo "  VERDICT: remote intact (push rejected) -- issue may be fixed"
  else
    echo "  VERDICT: REMOTE CLOBBERED -- the commit is gone despite --force-with-lease"
    gh pr view 5 --json number,state,files \
      --jq '"  PR #\(.number) is now \(.state); files: \([.files[].path]|join(", ") // "(none)")"' 2>/dev/null || true
  fi
  say "Restoring"
  git switch "$TRUNK" >/dev/null 2>&1
  git branch -f stack-b-two "$LOST"
  git push --force origin stack-b-two:refs/heads/stack-b-two 2>&1 | tail -1
  PR="$(gh pr list --state all --json number,headRefName --jq '.[]|select(.headRefName=="stack-b-two")|.number' | head -1)"
  [ -n "$PR" ] && gh pr reopen "$PR" 2>&1 | tail -1
else
  say "ISSUE 1 skipped (re-run with --destructive to prove the data loss)"
fi

# --- restore ----------------------------------------------------------------
say "Restoring all local branches to remote"
git switch "$TRUNK" >/dev/null 2>&1
git fetch origin --quiet
for b in stack-a-one stack-a-two stack-b-one stack-b-two; do
  git branch -f "$b" "origin/$b" 2>/dev/null && printf '  %-14s %s\n' "$b" "$(git rev-parse --short=10 "$b")"
done
echo
echo "Also worth a look -- nothing local refreshes these cached SHAs:"
echo "  jq '.stacks[].branches[] | {branch, head}' .git/gh-stack"
echo "And 'gh stack view --json' omits the stack number the text output prints."
