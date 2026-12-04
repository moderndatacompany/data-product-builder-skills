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

## 1. Publish npm, PyPI, and the GitHub release

`.env` must contain `NPM_TOKEN` and `PYPI_TOKEN`. The command writes the same version into `package.json` and `python/pyproject.toml`, commits it, publishes both packages, and creates the GitHub release.

```bash
make release-check          # next patch, publishes nothing
make release                # 2.1.3 becomes 2.1.4

make release-check 2.1.4
make release 2.1.4          # this exact version
```
