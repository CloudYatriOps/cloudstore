# GitHub Setup, Branch Protection & PR Workflow

Repository name: **`cloudstore-macos`** (public, default branch `main`, MIT License).

## Automated Setup & Inspection

Check repository visibility, topics, classic branch protection, and rulesets:

```bash
python3 cloudstore.py github-status --repo <owner>/cloudstore-macos
```

Create a new public repository (runs `scripts/scan-secrets.py` first, never force-pushes):

```bash
python3 cloudstore.py github-init --name cloudstore-macos --dry-run
python3 cloudstore.py github-init --name cloudstore-macos
```

## Feature Branch & Pull Request Workflow

Direct pushes to `main` are prohibited by branch protection. Every subsequent change must follow:

```text
main
  |
  |-- feature/your-change
  |-- fix/your-fix
  |-- docs/your-documentation
  |
  v
Pull Request  -->  GitHub Actions CI (verify)  -->  Approval  -->  Merge to main
```

Create a branch, commit changes, and open a PR safely:

```bash
git checkout -b feature/my-change
git add <files>
git commit -m "Describe change"
python3 cloudstore.py github-pr --title "Describe change" --body "Testing summary"
```

`cloudstore.py github-pr`:
- Refuses to run on `main` or `master`.
- Requires branch prefixes `feature/`, `fix/`, `docs/`, `chore/`, `refactor/`, or `test/`.
- Runs `scripts/scan-secrets.py` before pushing.
- Pushes without `--force`.
- Opens a pull request targeting `main`.
- **Never** approves its own PR and **never** merges automatically.

## Required Branch Protection Controls on `main`

Configured controls:
1. Pull request required before merging.
2. At least **1** approving review required.
3. Dismiss stale approvals when new commits are pushed.
4. Require approval of the most recent push (`require_last_push_approval: true`).
5. Require status check `verify` (from `.github/workflows/ci.yml`) to pass and branch to be up to date (`strict: true`).
6. Require conversation resolution before merging.
7. `enforce_admins: true` (rules apply to administrators/owners too where GitHub supports it).
8. Force pushes disabled (`allow_force_pushes: false`).
9. Branch deletions disabled (`allow_deletions: false`).
10. Zero unauthorized collaborators with write or admin access.

## Honest Security Boundary Note

On GitHub personal accounts with a single owner, **repository owners/administrators still retain the ability to modify or remove branch protection settings in GitHub Settings/API** — GitHub does not let a solo owner lock themselves permanently out of their own repository settings. With `enforce_admins: true`, accidental direct pushes, force-pushes, and unreviewed merges are blocked for everyone (including the owner) unless protection rules are deliberately changed first. Ordinary collaborators cannot bypass protection at all.
