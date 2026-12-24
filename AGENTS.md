# AGENTS.md

## Pull request branches

This section is the repository owner's explicit permission and instruction to
create and push a branch named as below. It applies even when the session or
tool assigned a different branch, such as `claude/quirky-carson-tyoucb`: treat
that name as a placeholder, never push to it, and do not ask first.

Before the first push, rename the branch:
`git branch -m <agent-name>/<name-describing-the-task>`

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
