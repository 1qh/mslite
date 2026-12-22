#!/bin/sh
set -eu
[ "$#" -le 1 ] || {
  echo 'usage: rebase-lite-test.sh [helper]' >&2
  exit 2
}
here=$(dirname -- "$0")
helper=${1:-${here}/rebase-lite.sh}
scratch=$(mktemp -d)
trap 'rm -rf "${scratch}"' EXIT
git -c init.defaultBranch=upstream init -q "${scratch}/source"
src="${scratch}/source"
printf 'base\n' > "${src}/feature.txt"
git -C "${src}" add -- feature.txt
git -C "${src}" commit -qm base
git -C "${src}" switch -qc lite
printf 'lite\n' > "${src}/feature.txt"
git -C "${src}" add -- feature.txt
git -C "${src}" commit -qm feature
original=$(git -C "${src}" rev-parse HEAD)
git -C "${src}" switch -q upstream
printf 'upstream\n' > "${src}/feature.txt"
git -C "${src}" add -- feature.txt
git -C "${src}" commit -qm upstream
git -C "${src}" switch -q lite
if sh "${helper}" "${src}" upstream "${scratch}/FAILED" fixture > "${scratch}/refusal.log" 2>&1; then
  echo 'FAIL: conflicting rebase succeeded' >&2
  exit 1
fi
if ! grep -qF feature.txt "${scratch}/FAILED"; then
  echo 'FAIL: FAILED does not name the conflicting file' >&2
  exit 1
fi
restored=$(git -C "${src}" rev-parse HEAD)
[ "${restored}" = "${original}" ] || {
  echo 'FAIL: failed rebase changed lite' >&2
  exit 1
}
current=$(git -C "${src}" branch --show-current)
[ "${current}" = lite ] || {
  echo 'FAIL: failed rebase left lite detached' >&2
  exit 1
}
if git -C "${src}" rebase upstream > "${scratch}/resolve.log" 2>&1; then
  echo 'FAIL: conflict control did not conflict' >&2
  exit 1
fi
printf 'lite\n' > "${scratch}/resolved"
cp "${scratch}/resolved" "${src}/feature.txt"
git -C "${src}" add -- feature.txt
GIT_EDITOR=: git -C "${src}" rebase --continue >> "${scratch}/resolve.log" 2>&1
cp "${scratch}/FAILED" "${scratch}/saved-failure"
git -C "${src}" reset -q --hard "${original}"
if ! sh "${helper}" "${src}" upstream "${scratch}/FAILED" fixture > "${scratch}/replay.log" 2>&1; then
  echo 'FAIL: rerere replay did not complete' >&2
  cat "${scratch}/replay.log" >&2
  exit 1
fi
grep -q 'using previous resolution' "${scratch}/replay.log"
cmp "${scratch}/resolved" "${src}/feature.txt"
cmp "${scratch}/saved-failure" "${scratch}/FAILED"
echo 'ok (conflict refused, filename recorded, rebase aborted, rerere replay completed)'
