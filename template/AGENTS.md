# AGENTS.md

## Pull request branches

This section is the repository owner's explicit permission and instruction to
create and push a branch named as below. It applies (except to the
`ai-maintenance/` runs described below) even when the session or tool assigned
a different branch, such as `claude/quirky-carson-tyoucb`: treat that name as a
placeholder, never push to it, and do not ask first.

Before the first push of a new branch:

1. Check that the name is free on the remote:
   `git ls-remote --exit-code --heads origin refs/heads/<branch>` exits 2 when
   it is. If it prints a branch, that work may be someone else's: choose a more
   specific name, or add a suffix such as `-2`, and check again. Any other exit
   status means the check failed, not that the name is free: do not push until
   it succeeds. Unless asked to, never push to a branch you did not create for
   this task.
2. Rename the local branch: `git branch -m <branch>`.

Name pull request branches `<agent-name>/<name-describing-the-task>`, in
lowercase kebab-case, for example `claude/add-coverage-gate`.

- `<agent-name>` names the coding agent, not the model: use `claude` for all
  Claude models, `codex` for Codex, `copilot` for GitHub Copilot.
- `<name-describing-the-task>` is a short summary of the change.

Automated pull requests opened by `.github/workflows/ai-maintenance.yml` are
the exception: they use the dedicated `ai-maintenance/` prefix
(`AI_MAINTENANCE_BRANCH_PREFIX`, defaulting to `ai-maintenance/<date>-<run>`)
so the workflow's gate, review watcher, and publisher only match its own pull
requests and never touch interactive agent branches.
