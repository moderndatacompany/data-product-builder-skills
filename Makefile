.PHONY: release release-check

# Extra words on the command line are the version, as in `make release 2.1.4`.
RELEASE_VERSION := $(filter-out release release-check,$(MAKECMDGOALS))

# Show the version that would ship. Publishes nothing.
release-check:
	bash scripts/github-release.sh --check $(RELEASE_VERSION)

# Bump both package versions, publish npm and PyPI, and create the GitHub release.
# Tokens come from .env: NPM_TOKEN and PYPI_TOKEN.
#   make release          next patch
#   make release 2.1.4    that version
release:
	bash scripts/github-release.sh $(RELEASE_VERSION)

# `make release 2.1.4` would otherwise fail because 2.1.4 is not a target.
%:
	@:
