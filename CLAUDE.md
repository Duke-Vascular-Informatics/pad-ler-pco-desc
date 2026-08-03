# pad-ler-pco-desc — CLAUDE Instructions (Local Wrapper)

Shared baseline (applies first):

- `../CLAUDE.md`

## Local Overrides

- Study design: **descriptive / cohort characterization** — characterize post-operative
  complications after lower extremity revascularization in PAD patients.
- Primary HADES packages: `FeatureExtraction`, `CohortDiagnostics` (see Rule 2 —
  package selection). This is descriptive only; no model training or causal estimation.
- Repo is **private**.

### Version Control Routing

This repo is an independent repository that lives inside the workspace folder but is not a
submodule of the workspace root.

| Remote | URL | What to push |
|--------|-----|-------------|
| `origin` | `https://github.com/Duke-Vascular-Informatics/pad-ler-pco-desc.git` | Full repository |

Follow the workspace branch strategy: commit and push to your personal working branch
(`$BRANCH` = your GitHub username), then open a PR into `main`. Never push directly to `main`.

```bash
BRANCH=$(gh api user --jq .login)
git push origin "$BRANCH"   # then open a PR into main
```

GitLab (Duke) routing — if/when added — is handled by
`workflow/09_build_portable_analysis_bundle.sh` only. Never use `git subtree push` or a
bare `git push gitlab`.
