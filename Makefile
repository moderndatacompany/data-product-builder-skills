.PHONY: release release-check

# Verify the monthly release is ready. Does not create anything.
release-check:
	bash scripts/github-release.sh --check

# Create the GitHub release for the version already tagged on main.
# Run once a month, after npm and PyPI publishes are already done.
release: release-check
	bash scripts/github-release.sh
