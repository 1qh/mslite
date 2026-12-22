#!/bin/sh
set -eu
[ "$#" -eq 1 ] || {
  echo 'usage: patch-tree.sh <clean scratch checkout on patch-proof branch>' >&2
  exit 2
}
src=${1:?scratch checkout required}
script_dir=$(dirname -- "$0")
here=$(CDPATH='' cd -- "${script_dir}/.." && pwd)
branch=$(git -C "${src}" branch --show-current)
[ "${branch}" = patch-proof ] || {
  echo "refused patch application on ${branch}; use scratch branch patch-proof" >&2
  exit 1
}
dirty=$(git -C "${src}" status --porcelain)
[ -z "${dirty}" ] || {
  echo "refused patch application in dirty checkout ${src}" >&2
  exit 1
}
for feature in serve piano-playback packaging flat-picker debloat; do
  git -C "${src}" apply --check --index "${here}/${feature}.patch"
  git -C "${src}" apply --index "${here}/${feature}.patch"
done
git -C "${src}" write-tree
