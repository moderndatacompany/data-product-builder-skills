#!/usr/bin/env bash
# Monthly release.
#   make release          bumps the patch (2.1.3 -> 2.1.4)
#   make release 2.1.4    sets that version
# Writes the same version into package.json and python/pyproject.toml,
# commits it, publishes npm and PyPI with .env tokens, and creates the GitHub release.
# Does not print tokens.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT}"

MODE="create"
TARGET=""
for arg in "$@"; do
  if [[ "${arg}" == "--check" ]]; then
    MODE="check"
  elif [[ -n "${TARGET}" ]]; then
    printf 'error: pass one version only, got %s and %s\n' "${TARGET}" "${arg}" >&2
    exit 1
  else
    TARGET="${arg}"
  fi
done

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

ok() {
  printf 'ok: %s\n' "$*"
}

valid_version() {
  [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
}

version_gt() {
  # $1 > $2, both x.y.z
  local a1 a2 a3 b1 b2 b3
  IFS=. read -r a1 a2 a3 <<< "$1"
  IFS=. read -r b1 b2 b3 <<< "$2"
  if (( a1 != b1 )); then (( a1 > b1 )); return; fi
  if (( a2 != b2 )); then (( a2 > b2 )); return; fi
  (( a3 > b3 ))
}

next_patch() {
  local major minor patch
  IFS=. read -r major minor patch <<< "$1"
  printf '%s.%s.%s\n' "${major}" "${minor}" "$((patch + 1))"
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

CURRENT="$(node -p "require('./package.json').version")"
PY_VERSION="$(awk -F'"' '/^version = / { print $2; exit }' python/pyproject.toml)"
[[ -n "${CURRENT}" && "${CURRENT}" == "${PY_VERSION}" ]] || die "package.json is ${CURRENT:-missing} but python/pyproject.toml is ${PY_VERSION:-missing}. They must match before a release."

if [[ -z "${TARGET}" ]]; then
  TARGET="$(next_patch "${CURRENT}")"
  ok "no version given, next patch is ${TARGET}"
else
  valid_version "${TARGET}" || die "version must look like 2.1.4, got ${TARGET}"
  if [[ "${TARGET}" == "${CURRENT}" ]]; then
    ok "version stays ${TARGET}"
  elif version_gt "${TARGET}" "${CURRENT}"; then
    ok "will set version ${CURRENT} -> ${TARGET}"
  else
    die "${TARGET} is not newer than ${CURRENT}"
  fi
fi

NPM_VERSION="${TARGET}"
TAG="v${NPM_VERSION}"

shopt -s nullglob
WHEELS=(dpbs-docs/vulcan-*.whl)
shopt -u nullglob
[[ "${#WHEELS[@]}" -eq 1 ]] || die "expected exactly one dpbs-docs/vulcan-*.whl, found ${#WHEELS[@]}"
WHEEL="$(basename "${WHEELS[0]}")"
LDK="dpbs-docs/dataos/documentation/references/resources/vulcan/ldk.md"
[[ -f "${LDK}" ]] || die "missing ${LDK}. Check out the dataos submodule first."
grep -q "${WHEEL}" "${LDK}" || die "LDK docs do not mention the bundled wheel ${WHEEL}"
ok "bundled wheel ${WHEEL} matches ldk.md"

git fetch origin main --tags
if git rev-parse -q --verify "refs/tags/${TAG}" >/dev/null; then
  TAG_COMMIT="$(git rev-parse "${TAG}^{}")"
  HEAD_COMMIT="$(git rev-parse HEAD)"
  [[ "${TAG_COMMIT}" == "${HEAD_COMMIT}" ]] || die "${TAG} already points at another commit. Pick a newer version."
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

EXACT="$(git describe --exact-match --tags HEAD 2>/dev/null || true)"
if npm_has_version && pypi_has_version && github_has_release && [[ "${EXACT}" == "${TAG}" ]]; then
  die "${TAG} is already on npm, PyPI, and GitHub."
fi

if [[ "${MODE}" == "check" ]]; then
  if [[ "${CURRENT}" != "${NPM_VERSION}" ]]; then
    ok "will write ${NPM_VERSION} into package.json and python/pyproject.toml and commit"
  fi
  if npm_has_version; then ok "npm ${NPM_VERSION} already published"; else ok "will publish npm ${NPM_VERSION}"; fi
  if pypi_has_version; then ok "PyPI ${NPM_VERSION} already published"; else ok "will publish PyPI ${NPM_VERSION}"; fi
  if github_has_release; then ok "GitHub release ${TAG} already exists"; else ok "will create GitHub release ${TAG}"; fi
  printf 'ready: make release %s\n' "${NPM_VERSION}"
  exit 0
fi

if [[ "${CURRENT}" != "${NPM_VERSION}" ]]; then
  node -e '
    const fs = require("fs");
    const version = process.argv[1];
    const path = "package.json";
    const pkg = JSON.parse(fs.readFileSync(path, "utf8"));
    pkg.version = version;
    fs.writeFileSync(path, JSON.stringify(pkg, null, 2) + "\n");
  ' "${NPM_VERSION}"
  python3 - "${NPM_VERSION}" <<'PY'
import pathlib, sys
version = sys.argv[1]
path = pathlib.Path("python/pyproject.toml")
text = path.read_text()
old = None
for line in text.splitlines():
    if line.startswith("version = "):
        old = line
        break
if old is None:
    raise SystemExit("python/pyproject.toml has no version")
path.write_text(text.replace(old, f'version = "{version}"', 1))
PY
  git add package.json python/pyproject.toml
  git commit -m "$(cat <<EOF
${NPM_VERSION}

EOF
)"
  ok "committed ${NPM_VERSION}"
fi

if ! git merge-base --is-ancestor HEAD origin/main; then
  printf 'pushing main\n'
  git push origin HEAD:main
fi

if npm_has_version; then
  ok "npm ${NPM_VERSION} already published"
else
  printf 'publishing npm %s\n' "${NPM_VERSION}"
  set +e
  npm publish --access public --//registry.npmjs.org/:_authToken="${NPM_TOKEN}"
  publish_status=$?
  set -e
  npm run sync:vulcan:apply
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

EXACT="$(git describe --exact-match --tags HEAD 2>/dev/null || true)"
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
