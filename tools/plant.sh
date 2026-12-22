#!/bin/sh
# Mutation control for 1 unit test target: plant a defect by replacing an exact line of a source file, rebuild and run
# the target, then restore the file from a copy and confirm it is byte-identical. The control passes when the planted
# run fails.
# usage: plant.sh <source tree> <test build folder> <target> <file under the tree> <exact line> <replacement line>
set -eu
[ "$#" -eq 6 ] || {
  echo "usage: plant.sh <source tree> <test build folder> <target> <file> <exact line> <replacement line>" >&2
  exit 2
}
SRC=${1:?usage: plant.sh <source tree> <test build folder> <target> <file> <exact line> <replacement line>}
OUT=${2:?usage: plant.sh <source tree> <test build folder> <target> <file> <exact line> <replacement line>}
TARGET=${3:?usage: plant.sh <source tree> <test build folder> <target> <file> <exact line> <replacement line>}
FILE="${SRC}/${4:?usage: plant.sh <source tree> <test build folder> <target> <file> <exact line> <replacement line>}"
LINE=${5:?usage: plant.sh <source tree> <test build folder> <target> <file> <exact line> <replacement line>}
WITH=${6:?usage: plant.sh <source tree> <test build folder> <target> <file> <exact line> <replacement line>}
: "${GTEST_FILTER:?set GTEST_FILTER to the tests expected to detect the defect}"
export GTEST_FILTER
ninja -C "${OUT}" "${TARGET}" > "${OUT}.baseline.build.log" 2>&1 < /dev/null || {
  echo "baseline ${TARGET} failed to build" >&2
  exit 1
}
binaries=$(find "${OUT}" -type f -perm -u+x -name "${TARGET}")
binary=$(printf '%s\n' "${binaries}" | head -1)
[ -n "${binary}" ] || {
  echo "baseline ${TARGET} binary not found" >&2
  exit 1
}
binary_dir=$(dirname "${binary}")
(cd "${binary_dir}" && "${binary}" > "${OUT}.baseline.run.log" 2>&1 < /dev/null) || {
  echo "baseline ${TARGET} failed; mutation proves nothing" >&2
  exit 1
}
grep -Eq '^\[  PASSED  \] [1-9][0-9]* tests?\.' "${OUT}.baseline.run.log" || {
  echo "baseline selected no passing tests" >&2
  exit 1
}
if grep -q '^\[  SKIPPED \]' "${OUT}.baseline.run.log"; then
  echo "baseline skipped selected tests" >&2
  exit 1
fi
SAVED=$(mktemp)
cp "${FILE}" "${SAVED}"
restore() {
  cp "${SAVED}" "${FILE}" || return 1
  touch "${FILE}" || return 1
  cmp -s "${SAVED}" "${FILE}"
}
trap 'restore' EXIT
found_status=0
found=$(grep -cxF -- "${LINE}" "${FILE}") || found_status=$?
[ "${found_status}" -le 1 ] || exit "${found_status}"
[ "${found}" -eq 1 ] || {
  echo "the line to plant over appears ${found} times in ${FILE}, not once" >&2
  exit 1
}
python3 -c 'import sys; p, o, n = sys.argv[1:4]; s = open(p).read(); open(p, "w").write(s.replace(o + "\n", n + "\n", 1))' \
  "${FILE}" "${LINE}" "${WITH}"
grep -qxF -- "${WITH}" "${FILE}" || {
  cp "${SAVED}" "${FILE}"
  echo "the plant did not apply" >&2
  exit 1
}
verdict="the planted defect PASSED: the test cannot see it"
if ninja -C "${OUT}" "${TARGET}" > "${OUT}.plant.build.log" 2>&1 < /dev/null; then
  if ! (cd "${binary_dir}" && "${binary}" > "${OUT}.plant.run.log" 2>&1 < /dev/null); then
    failures=$(awk '/^\[  FAILED  \] [A-Za-z0-9_]+\.[A-Za-z0-9_]+$/ {print; if (++count == 3) exit}' "${OUT}.plant.run.log")
    failures=$(printf '%s\n' "${failures}" | tr '\n' ' ')
    if [ -n "${failures}" ]; then
      verdict="ok (planted defect failed: ${failures})"
    else
      verdict="the planted binary failed without a named test failure"
    fi
  fi
else
  verdict="the planted defect does not compile, so it proves nothing about the test"
fi
restore
ninja -C "${OUT}" "${TARGET}" > "${OUT}.restore.build.log" 2>&1 < /dev/null || {
  echo "restored ${TARGET} failed to rebuild; see ${OUT}.restore.build.log" >&2
  exit 1
}
(cd "${binary_dir}" && "${binary}" > "${OUT}.restore.run.log" 2>&1 < /dev/null) || {
  echo "restored ${TARGET} failed selected tests" >&2
  exit 1
}
trap - EXIT
rm -f "${SAVED}"
echo "${verdict}"
case "${verdict}" in ok*) exit 0 ;; *) exit 1 ;; esac
