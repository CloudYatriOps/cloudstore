# GitHub Setup, Branch Protection & CI Workflow

Repository: **`https://github.com/CloudYatriOps/cloudstore`** (public, default branch `main`, MIT License).

## Cross-Platform GitHub Actions CI

`.github/workflows/ci.yml` runs on pull requests to `main` and pushes to `main`, `feature/**`, `fix/**`, and `docs/**`:
- **`ubuntu-verify`** (`ubuntu-latest`): installs `fuse3`, installs `rclone`, validates Bash syntax, validates the Linux systemd user unit template, runs secret scan, doc validation, Python tests, and isolated E2E tests (local backend).
- **`macos-arm64-verify`** (`macos-latest`): Apple Silicon (`arm64`) full verification + LaunchAgent `plutil -lint`.
- **`macos-intel-verify`** (`macos-15-intel`): Intel (`x86_64`) full verification + LaunchAgent `plutil -lint`.

*CI never uses personal Google credentials; all remote tests run against an isolated local backend.*

## Single-Owner `main` Branch Protection Policy

For a solo-owner repository, `main` uses PR-only merging with **required CI checks** and **no mandatory human approval** (so you can merge your own PRs once CI passes, without getting blocked waiting for a second reviewer):

- Pull request required before merging (`required_approving_review_count: 0`).
- Required CI status checks (`strict: true`): `ubuntu-verify`, `macos-arm64-verify`, `macos-intel-verify`.
- Conversation resolution required (`required_conversation_resolution: true`).
- Enforced for administrators (`enforce_admins: true`).
- Force pushes disabled (`allow_force_pushes: false`).
- Branch deletions disabled (`allow_deletions: false`).
- Zero unauthorized collaborators.

### Enabling Mandatory Human Review Later (When Collaborators Join)

Once you have a trusted external reviewer, turn on 1 approving review + stale review dismissal + last-push approval:

```bash
gh api -X PUT repos/CloudYatriOps/cloudstore/branches/main/protection/required_pull_request_reviews \
  -f dismiss_stale_reviews=true \
  -f require_last_push_approval=true \
  -F required_approving_review_count=1
```

## Honest Security Boundary Note

On a single-owner personal GitHub repository, `enforce_admins: true` prevents accidental direct pushes, force-pushes, and failing-CI merges for everyone (including the owner). However, GitHub still lets the repository owner modify or remove branch protection settings in GitHub Settings/API. Ordinary collaborators cannot bypass protection rules.

## Feature Branch & PR Workflow

```bash
git checkout -b feature/my-change
git add <files>
git commit -m "Describe change"
python3 cloudstore.py github-pr --title "Describe change" --body "Test summary"
```

Inspect live repository and protection status anytime:
```bash
python3 cloudstore.py github-status --repo CloudYatriOps/cloudstore
```
