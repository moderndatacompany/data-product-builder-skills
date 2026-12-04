#!/usr/bin/env bash
# Create the GitHub release for the version already in package.json.
# Does not bump versions, commit, or publish to npm or PyPI.
# Run this once a month, after those steps are already done.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

MODE="create"
if [[ "${1:-}" == "--check" ]]; then
  MODE="check"
elif [[ -n "${1:-}" ]]; then
  printf 'Unknown argument: %s\n' "$1" >&2
  exit 1
fi

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

ok() {
  printf 'ok: %s\n' "$*"
}

if [[ -n "$(git status --porcelain)" ]]; then
  die "working tree is not clean. Commit the versioned docs, wheel, and skills before releasing."
fi

NPM_VERSION="$(node -p "require('./package.json').version")"
PY_VERSION="$(awk -F'"' '/^version = / { print $2; exit }' python/pyproject.toml)"
[[ -n "${NPM_VERSION}" && -n "${PY_VERSION}" ]] || die "could not read package.json or python/pyproject.toml version"
[[ "${NPM_VERSION}" == "${PY_VERSION}" ]] || die "package.json is ${NPM_VERSION} but python/pyproject.toml is ${PY_VERSION}"
ok "npm and PyPI package versions are both ${NPM_VERSION}"

shopt -s nullglob
WHEELS=(dpbs-docs/vulcan-*.whl)
shopt -u nullglob
[[ "${#WHEELS[@]}" -eq 1 ]] || die "expected exactly one dpbs-docs/vulcan-*.whl, found ${#WHEELS[@]}"
WHEEL="$(basename "${WHEELS[0]}")"
LDK="dpbs-docs/dataos/documentation/references/resources/vulcan/ldk.md"
[[ -f "${LDK}" ]] || die "missing ${LDK}. Check out the dataos submodule first."
grep -q "${WHEEL}" "${LDK}" || die "LDK docs do not mention the bundled wheel ${WHEEL}"
ok "bundled wheel ${WHEEL} matches ldk.md"

TAG="v${NPM_VERSION}"
EXACT="$(git describe --exact-match --tags HEAD 2>/dev/null || true)"
[[ "${EXACT}" == "${TAG}" ]] || die "HEAD is not ${TAG}. Exact tag on HEAD: ${EXACT:-none}. Bump and tag first, then come back."
[[ "$(git rev-parse --abbrev-ref HEAD)" == "main" ]] || die "releases are cut from main"

git fetch origin main --tags
if ! git merge-base --is-ancestor HEAD origin/main; then
  die "HEAD is not on origin/main. Push it first: git push origin main"
fi
LOCAL_TAG="$(git rev-parse "${TAG}")"
REMOTE_TAG="$(git ls-remote --tags origin "refs/tags/${TAG}" | awk 'NR==1 { print $1 }')"
if [[ -z "${REMOTE_TAG}" ]]; then
  printf 'pushing tag %s\n' "${TAG}"
  git push origin "${TAG}"
elif [[ "${REMOTE_TAG}" != "${LOCAL_TAG}" ]]; then
  die "origin tag ${TAG} is ${REMOTE_TAG}, local tag is ${LOCAL_TAG}"
fi
ok "tag ${TAG} is on origin"

NPM_PUBLISHED="$(npm view dataproduct-builder-skills version)"
[[ "${NPM_PUBLISHED}" == "${NPM_VERSION}" ]] || die "npm has ${NPM_PUBLISHED}, this repo is ${NPM_VERSION}. Publish npm first."
ok "npm registry is ${NPM_PUBLISHED}"

PYPI_PUBLISHED="$(
  curl -fsSL https://pypi.org/pypi/dataproduct-builder-skills/json \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["info"]["version"])'
)"
[[ "${PYPI_PUBLISHED}" == "${NPM_VERSION}" ]] || die "PyPI has ${PYPI_PUBLISHED}, this repo is ${NPM_VERSION}. Publish the Python package first."
ok "PyPI is ${PYPI_PUBLISHED}"

if gh release view "${TAG}" >/dev/null 2>&1; then
  die "GitHub release ${TAG} already exists"
fi
ok "GitHub release ${TAG} does not exist yet"

if [[ "${MODE}" == "check" ]]; then
  printf 'ready: make release will create GitHub release %s\n' "${TAG}"
  exit 0
fi

PREV="$(git describe --tags --abbrev=0 "${TAG}^" 2>/dev/null || true)"
DATAOS_SHA="$(git -C dpbs-docs/dataos rev-parse --short HEAD)"
MONTH="$(date '+%B %Y')"
NOTES="$(mktemp)"
trap 'rm -f "${NOTES}"' EXIT

{
  printf '# %s\n\n' "${TAG}"
  printf 'Monthly release (%s).\n\n' "${MONTH}"
  printf '## Packages\n\n'
  printf -- '- npm: `dataproduct-builder-skills@%s`\n' "${NPM_VERSION}"
  printf -- '- PyPI: `dataproduct-builder-skills %s`\n' "${NPM_VERSION}"
  printf -- '- Vulcan wheel: `%s`\n' "${WHEEL}"
  printf -- '- DataOS docs: `%s`\n\n' "${DATAOS_SHA}"
  if [[ -n "${PREV}" ]]; then
    printf '## Changes since %s\n\n' "${PREV}"
    git log --reverse --pretty='- %s' "${PREV}..${TAG}"
    printf '\n'
  fi
} > "${NOTES}"

gh release create "${TAG}" \
  --title "${TAG}" \
  --notes-file "${NOTES}" \
  --verify-tag

printf 'created GitHub release %s\n' "${TAG}"
