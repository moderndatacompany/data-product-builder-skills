# Deploying a new version

Both packages (npm `dataproduct-builder-skills` and PyPI `dataproduct-builder-skills`)
ship from this repo and must always carry the **same version** and the same
GitHub tag.

## 0. Working tree must be clean first

Commit docs, the wheel, and skills before setting the version:

```bash
git status
git add -A
git commit -m "..."
```

## 1. Set the same version in both packages

Put one version in `package.json` and `python/pyproject.toml`. Do not tag that commit yourself. `make release` creates `vX.Y.Z`.

## 2. Publish npm, PyPI, and the GitHub release

`package.json` and `python/pyproject.toml` must be the same version.
`.env` must contain `NPM_TOKEN` and `PYPI_TOKEN`.

```bash
make release-check
make release
```

`make release` publishes that shared version to npm and PyPI, tags `vX.Y.Z` on `HEAD` when the tag is missing, and creates the GitHub release. It does not print the tokens and it does not bump the version.
