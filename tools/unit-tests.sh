#!/bin/sh
# Build and run the unit tests of the modules the patches change, in a build folder of their own beside the release
# build, with the release's own module options, so the tests judge the code that ships.
# usage: unit-tests.sh <source tree> <test build folder> <Qt folder> <deps folder>
# UNIT_TEST_TARGETS names other test targets than the default set. The notation module has no test target of its own;
# its interfaces are compiled through the notation scene tests' mocks.
# Prints 1 line per test binary with its verdict and exits non-zero when any fails to build or run.
set -eu
[ "$#" -eq 4 ] || {
  echo "usage: unit-tests.sh <source tree> <test build folder> <Qt folder> <deps folder>" >&2
  exit 2
}
SRC=${1:?usage: unit-tests.sh <source tree> <test build folder> <Qt folder> <deps folder>}
OUT=${2:?usage: unit-tests.sh <source tree> <test build folder> <Qt folder> <deps folder>}
QT=${3:?usage: unit-tests.sh <source tree> <test build folder> <Qt folder> <deps folder>}
DEPS=${4:?usage: unit-tests.sh <source tree> <test build folder> <Qt folder> <deps folder>}
script_dir=$(dirname -- "$0")
HERE=$(CDPATH='' cd -- "${script_dir}/.." && pwd)
LEAN=$(sed -n 's/^LEAN="\(.*\)"$/\1/p' "${HERE}/release.sh")
[ -n "${LEAN}" ] || {
  echo "no LEAN options found in release.sh" >&2
  exit 1
}
KNOWN="${HERE}/upstream-failing-tests.txt"
REQUIRED="${HERE}/required-tests.txt"
[ -s "${REQUIRED}" ] || {
  echo "missing required test registry: ${REQUIRED}" >&2
  exit 1
}
TARGETS=${UNIT_TEST_TARGETS:-playback_test notationscene_qml_tests engraving_tests project_test project_qml_tests muse_ui_tests muse_uicomponents_qml_tests muse_dockwindow_qml_tests videoexport_test}
export CMAKE_PREFIX_PATH="${QT}" PATH="${QT}/bin:${PATH}"
# LEAN is a list of options: xargs splits it into cmake's arguments
printf '%s\n' "${LEAN} -DMUSE_ENABLE_UNIT_TESTS=ON -DMUE_BUILD_NOTATION_TESTS=ON" | xargs cmake -S "${SRC}" -B "${OUT}" -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DMUE_COMPILE_MACOS_PRECOMPILED_DEPS_PATH="${DEPS}" -DMUE_DOWNLOAD_SOUNDFONT=OFF \
  > "${OUT}.configure.log" 2>&1 || {
    tail -20 "${OUT}.configure.log" >&2
    exit 1
  }
status=0
for target in ${TARGETS}; do
  if ninja -C "${OUT}" "${target}" > "${OUT}.${target}.build.log" 2>&1 < /dev/null; then
    binaries=$(find "${OUT}" -type f -perm -u+x -name "${target}")
    binary=$(printf '%s\n' "${binaries}" | head -1)
    if [ -z "${binary}" ]; then
      echo "${target}: built, binary not found"
      status=1
    else
      binary_dir=$(dirname "${binary}")
      if (cd "${binary_dir}" && "${binary}" > "${OUT}.${target}.run.log" 2>&1 < /dev/null); then
        passed=$(awk '/^\[  PASSED  \]/ {last=$0} END {print last}' "${OUT}.${target}.run.log")
        echo "${target}: ${passed}"
      else
        failed=$(awk '/^\[  FAILED  \] [A-Za-z0-9_]+\.[A-Za-z0-9_]+$/ {print $NF}' "${OUT}.${target}.run.log")
        failed=$(printf '%s\n' "${failed}" | sort -u)
        new=$(printf '%s\n' "${failed}" | awk 'FILENAME == ARGV[1] {known[$0]=1; next} NF && !($0 in known)' "${KNOWN}" -)
        if [ -n "${failed}" ] && [ -z "${new}" ]; then
          passed=$(awk '/^\[  PASSED  \]/ {last=$0} END {print last}' "${OUT}.${target}.run.log")
          failure_count=$(printf '%s\n' "${failed}" | awk 'NF {count++} END {print count+0}')
          echo "${target}: ${passed}, and only the ${failure_count} failures upstream shares"
        else
          echo "${target}: FAILED: ${new:-the binary exited non-zero with no failed test named}" | tr '\n' ' '
          echo
          status=1
        fi
      fi
      if awk -v target="${target}" '
        FILENAME == ARGV[1] {if ($1 == target) required[$2]=1; next}
        $1 == "[" && $2 == "RUN" && $3 == "]" && $4 ~ /\./ {started++}
        $1 == "[" && $2 == "OK" && $3 == "]" && $4 ~ /\./ {passed[$4]=1}
        $1 == "[" && $2 == "SKIPPED" && $3 == "]" && $4 ~ /\./ {skipped[$4]=1}
        END {
          if (!started) {print target ": no tests ran"; failed=1}
          for (name in required) {
            count++
            if (!(name in passed)) {print target ": required test did not pass: " name; failed=1}
          }
          for (name in skipped) {print target ": skipped test: " name; failed=1}
          if (!failed) print target ": ok; " count+0 " required cases; " started " tests ran"
          exit failed
        }
      ' "${REQUIRED}" "${OUT}.${target}.run.log" > "${OUT}.${target}.verdict.log"; then
        cat "${OUT}.${target}.verdict.log"
      else
        cat "${OUT}.${target}.verdict.log"
        status=1
      fi
    fi
  else
    errors=$(awk '/ error: / {printf "%s ", $0; if (++count == 3) exit}' "${OUT}.${target}.build.log")
    echo "${target}: does not build: ${errors}"
    status=1
  fi
done
exit "${status}"
