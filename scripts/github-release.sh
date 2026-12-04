#!/usr/bin/env bash
# One monthly release.
# package.json and python/pyproject.toml must already share one version.
# Reads NPM_TOKEN and PYPI_TOKEN from .env, publishes both packages,
# tags v<version> on HEAD, and creates the GitHub release.
# Does not bump the version and does not print tokens.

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
  die "working tree is not clean. Commit docs, the wheel, and skills first."
fi
[[ "$(git rev-parse --abbrev-ref HEAD)" == "main" ]] || die "releases are cut from main"

if [[ ! -f .env ]]; then
  die ".env is missing. It must define NPM_TOKEN and PYPI_TOKEN."
fi
set -a
# shellcheck disable=SC1091
source .env
set +a
[[ -n "${NPM_TOKEN:-}" ]] || die "NPM_TOKEN is empty in .env"
[[ -n "${PYPI_TOKEN:-}" ]] || die "PYPI_TOKEN is empty in .env"
ok "NPM_TOKEN and PYPI_TOKEN are set"

NPM_VERSION="$(node -p "require('./package.json').version")"
PY_VERSION="$(awk -F'"' '/^version = / { print $2; exit }' python/pyproject.toml)"
[[ -n "${NPM_VERSION}" && "${NPM_VERSION}" == "${PY_VERSION}" ]] || die "package.json is ${NPM_VERSION:-missing} but python/pyproject.toml is ${PY_VERSION:-missing}. Set both to the same version."
ok "package.json and python/pyproject.toml are both ${NPM_VERSION}"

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
if [[ -n "${EXACT}" && "${EXACT}" != "${TAG}" ]]; then
  die "HEAD is already tagged ${EXACT}, not ${TAG}."
fi
if git rev-parse -q --verify "refs/tags/${TAG}" >/dev/null; then
  TAG_COMMIT="$(git rev-parse "${TAG}^{}")"
  HEAD_COMMIT="$(git rev-parse HEAD)"
  [[ "${TAG_COMMIT}" == "${HEAD_COMMIT}" ]] || die "${TAG} already points at another commit. Bump package.json and python/pyproject.toml to the same new version, commit, then run make release."
fi

npm_has_version() {
  npm view "dataproduct-builder-skills@${NPM_VERSION}" version >/dev/null 2>&1
}

pypi_has_version() {
  local code
  code="$(curl -s -o /dev/null -w '%{http_code}' "https://pypi.org/pypi/dataproduct-builder-skills/${NPM_VERSION}/json")"
  [[ "${code}" == "200" ]]
}

github_has_release() {
  gh release view "${TAG}" >/dev/null 2>&1
}

if npm_has_version && pypi_has_version && github_has_release && [[ "${EXACT}" == "${TAG}" ]]; then
  die "${TAG} is already on npm, PyPI, and GitHub."
fi
if npm_has_version && [[ "${EXACT}" != "${TAG}" ]]; then
  die "npm already has ${NPM_VERSION}, and HEAD is not ${TAG}. Bump package.json and python/pyproject.toml together, commit, then run make release."
fi
if pypi_has_version && [[ "${EXACT}" != "${TAG}" ]]; then
  die "PyPI already has ${NPM_VERSION}, and HEAD is not ${TAG}. Bump package.json and python/pyproject.toml together, commit, then run make release."
fi

if [[ "${MODE}" == "check" ]]; then
  if npm_has_version; then ok "npm ${NPM_VERSION} already published"; else ok "will publish npm ${NPM_VERSION}"; fi
  if pypi_has_version; then ok "PyPI ${NPM_VERSION} already published"; else ok "will publish PyPI ${NPM_VERSION}"; fi
  if github_has_release; then ok "GitHub release ${TAG} already exists"; else ok "will create GitHub release ${TAG}"; fi
  printf 'ready: make release\n'
  exit 0
fi

git fetch origin main --tags
if ! git merge-base --is-ancestor HEAD origin/main; then
  printf 'pushing main\n'
  git push origin HEAD:main
fi

restore_examples() {
  npm run sync:vulcan:apply
}

if npm_has_version; then
  ok "npm ${NPM_VERSION} already published"
else
  printf 'publishing npm %s\n' "${NPM_VERSION}"
  set +e
  npm publish --access public --//registry.npmjs.org/:_authToken="${NPM_TOKEN}"
  publish_status=$?
  set -e
  restore_examples
  [[ "${publish_status}" -eq 0 ]] || die "npm publish failed"
  ok "published npm ${NPM_VERSION}"
fi

if pypi_has_version; then
  ok "PyPI ${NPM_VERSION} already published"
else
  printf 'building and publishing PyPI %s\n' "${NPM_VERSION}"
  rm -rf python/dist python/build
  python3 python/scripts/vendor_data.py
  (
    cd python
    uv build
    uv publish --token "${PYPI_TOKEN}"
  )
  ok "published PyPI ${NPM_VERSION}"
fi

if [[ "${EXACT}" != "${TAG}" ]]; then
  git tag -a "${TAG}" -m "${TAG}"
  ok "tagged ${TAG}"
fi
git push origin "${TAG}"
ok "tag ${TAG} is on origin"

if github_has_release; then
  ok "GitHub release ${TAG} already exists"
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
  --repo "moderndatacompany/data-product-builder-skills" \
  --title "${TAG}" \
  --notes-file "${NOTES}" \
  --verify-tag

printf 'created GitHub release %s\n' "${TAG}"
