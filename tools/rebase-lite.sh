#!/bin/sh
set -eu
[ "$#" -eq 4 ] || {
  echo 'usage: rebase-lite.sh <checkout> <upstream commit> <FAILED file> <release branch>' >&2
  exit 2
}
src=${1:?checkout required}
base=${2:?upstream commit required}
failed=${3:?FAILED file required}
branch=${4:?release branch required}
current=$(git -C "${src}" branch --show-current)
[ "${current}" = lite ] || {
  echo "expected lite branch in ${src}, found ${current}" >&2
  exit 1
}
dirty=$(git -C "${src}" status --porcelain)
[ -z "${dirty}" ] || {
  echo "refused rebase: ${src} has uncommitted files: ${dirty}" >&2
  exit 1
}
git -C "${src}" config rerere.enabled true
git -C "${src}" config rerere.autoupdate true
log=$(git -C "${src}" rev-parse --git-path lite-rebase.log)
case "${log}" in /*) ;; *) log="${src}/${log}" ;; esac
if git -C "${src}" rebase "${base}" > "${log}" 2>&1; then
  cat "${log}"
  exit 0
fi
merge=$(git -C "${src}" rev-parse --git-path rebase-merge)
apply=$(git -C "${src}" rev-parse --git-path rebase-apply)
case "${merge}" in /*) ;; *) merge="${src}/${merge}" ;; esac
case "${apply}" in /*) ;; *) apply="${src}/${apply}" ;; esac
started=$(date +%s)
deadline=$((started + 600))
while [ -d "${merge}" ] || [ -d "${apply}" ]; do
  conflicts=$(git -C "${src}" diff --name-only --diff-filter=U)
  [ -z "${conflicts}" ] || break
  now=$(date +%s)
  if [ "${now}" -gt "${deadline}" ]; then
    echo 'rerere continuation exceeded 600 seconds' >> "${log}"
    break
  fi
  before=$(git -C "${src}" rev-parse REBASE_HEAD)
  if GIT_EDITOR=: git -C "${src}" rebase --continue >> "${log}" 2>&1; then
    cat "${log}"
    exit 0
  fi
  after=$(git -C "${src}" rev-parse REBASE_HEAD)
  [ "${before}" != "${after}" ] || break
done
conflicts=$(git -C "${src}" diff --name-only --diff-filter=U)
conflicts=$(printf '%s\n' "${conflicts}" | tr '\n' ' ')
if [ -d "${merge}" ] || [ -d "${apply}" ]; then
  git -C "${src}" rebase --abort
fi
parent=$(dirname -- "${failed}")
mkdir -p "${parent}"
now=$(date +%Y-%m-%dT%H:%M)
short=$(git -C "${src}" rev-parse --short=8 "${base}")
printf '%s %s at %s: rebase failed: %s; log %s\n' "${now}" "${branch}" "${short}" "${conflicts:-no unmerged paths; see log}" "${log}" >> "${failed}"
cat "${log}" >&2
printf 'rebase failed: %s\n' "${conflicts:-see log}" >&2
exit 1
