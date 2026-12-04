.PHONY: release release-check

# Show whether one make release can publish npm, PyPI, and GitHub.
release-check:
	bash scripts/github-release.sh --check

# Publish the shared version to npm and PyPI, then create the GitHub release.
# Tokens come from .env: NPM_TOKEN and PYPI_TOKEN.
release:
	bash scripts/github-release.sh
