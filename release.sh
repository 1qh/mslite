#!/bin/sh
# Needs the Developer ID Application identity in the keychain, and MSCORE_SECRETS naming the folder that holds
# asc-api.p8, asc-api-key-id.txt and asc-api-issuer-id.txt (an App Store Connect API key, for notarization).
# MSCORE_BUILD_ONLY=1 stops after the compile (the compile Mac); MSCORE_PACKAGE_ONLY=1 skips it; MSCORE_APP_FROM, naming
# an rsync source such as host:path/mscore.app, packages the app built there and implies MSCORE_PACKAGE_ONLY.
# MSCORE_CHECK_SCORE names a score of 2 pages or more: every gate and feature check opens it, the Navigator click included.
set -e
export PATH="${HOME}/.local/bin:${HOME}/.bun/bin:/opt/homebrew/bin:/usr/local/bin:${PATH}"
# a shell reads its script as it runs, so a pull or an edit mid-run would splice the run: run from a private copy
if [ -z "${MSLITE_SCRIPT_HOME:-}" ]; then
  MSLITE_SCRIPT_HOME=$(cd "$(dirname "$0")" && pwd)
  export MSLITE_SCRIPT_HOME
  copy=$(mktemp)
  cp "$0" "${copy}"
  exec sh "${copy}" "$@"
fi
trap 'rm -f "$0"' EXIT
HERE=${MSLITE_SCRIPT_HOME}
unset MSLITE_SCRIPT_HOME
sh "${HERE}/tools/menu-title.sh" --preflight > /dev/null
# the app checks it starts skip their own preflight: a full-display capture mid-run, beside test copies, fails at random
MSLITE_UI_PREFLIGHT_DONE=1
export MSLITE_UI_PREFLIGHT_DONE
if [ "${MSLITE_RELEASE_LOG_DIR+x}" = x ]; then
  [ -n "${MSLITE_RELEASE_LOG_DIR}" ] || {
    echo 'release log folder must not be empty' >&2; exit 2
  }
else
  mkdir -p "${HERE}/.work"
  MSLITE_RELEASE_LOG_DIR=$(mktemp -d "${HERE}/.work/release.XXXXXX")
fi
export MSLITE_RELEASE_LOG_DIR
mkdir -p "${MSLITE_RELEASE_LOG_DIR}"
FORK=${MSCORE_FORK:-1qh/MuseScore}
# build inputs live in this repo's gitignored .build: the fork's source, its dependencies, Qt
SRC=${MSCORE_RELEASE_SRC:-${HERE}/.build/lite}
DEPS=${MSCORE_DEPS:-${HERE}/.build/deps}
QT=${MSCORE_QT:-${HERE}/.build/qt}
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
unregister_build_app() {
  unregister_path=${1:?missing app path}
  if unregister_output=$("${LSREGISTER}" -u "${unregister_path}" 2>&1); then
    return 0
  else
    unregister_status=$?
  fi
  if [ "${unregister_status}" -eq 1 ] && [ "${unregister_output}" = "failed to scan ${unregister_path}: -10814
 from spotlight" ]; then
    bundles=$(mktemp) || return 1
    if "${LSREGISTER}" -dump Bundle > "${bundles}" && awk -v app="${unregister_path}" '
      /^path:[[:space:]]+\/.*\.app \(0x/ { paths++ }
      index($0, app) { found=1 }
      END { exit !(paths && !found) }
    ' "${bundles}"; then
      rm -f "${bundles}"
      return $?
    fi
    rm -f "${bundles}" || return 1
  fi
  printf '%s\n' "${unregister_output}" >&2
  return "${unregister_status}"
}
cleanup() {
  cleanup_result=$?
  trap - EXIT
  for built_app in "${SRC}/applebuild/mscore.app" "${SRC}/applebuild/test/mscore.app"; do
    if [ -d "${built_app}" ]; then
      set +e
      unregister_build_app "${built_app}"
      cleanup_status=$?
      set -e
      if [ "${cleanup_result}" -eq 0 ]; then
        cleanup_result=${cleanup_status}
      fi
    fi
  done
  if rm -f "$0"; then
    :
  else
    cleanup_status=$?
    [ "${cleanup_result}" -ne 0 ] || cleanup_result=${cleanup_status}
  fi
  exit "${cleanup_result}"
}
trap cleanup EXIT
MSCORE_QT="${QT}" sh "${HOME}/book/tool-preflight.sh" mslite-release
UPSTREAM=https://github.com/musescore/MuseScore.git
FAILED="${MSLITE_RELEASE_LOG_DIR}/FAILED"
LATEST=$(gh api repos/musescore/MuseScore/releases/latest --jq .tag_name)
BRANCH=${MSCORE_BRANCH:-$(echo "${LATEST#v}" | cut -d. -f1-2)}
if [ ! -d "${SRC}/.git" ]; then
  git clone -q --single-branch --branch lite "https://github.com/${FORK}.git" "${SRC}"
fi
git -C "${SRC}" fetch --no-tags "${UPSTREAM}" "+refs/heads/${BRANCH}:refs/remotes/upstream/${BRANCH}"
HEAD_SHA=$(git -C "${SRC}" rev-parse "refs/remotes/upstream/${BRANCH}^{commit}")
SHORT=$(git -C "${SRC}" rev-parse --short=8 "${HEAD_SHA}")
sh "${HERE}/tools/rebase-lite.sh" "${SRC}" "${HEAD_SHA}" "${FAILED}" "${BRANCH}"
LITE_SHA=$(git -C "${SRC}" rev-parse lite)
NOTES_DIR="${HERE}/.build/notes/${SHORT}/${LITE_SHA}"
mkdir -p "${NOTES_DIR}"
# a tracking ref mirrors the fork: each release rewrites lite, so the update is never a fast-forward
git -C "${SRC}" fetch --no-tags "https://github.com/${FORK}.git" +refs/heads/lite:refs/remotes/origin/lite
PREVIOUS_TAG=$(gh release view --repo "${FORK}" --json tagName --jq .tagName)
git -C "${SRC}" fetch --no-tags "https://github.com/${FORK}.git" "+refs/tags/${PREVIOUS_TAG}:refs/mslite/previous-release"
if python3 "${HERE}/tools/footprint.py" "${SRC}" "${HEAD_SHA}" lite refs/remotes/origin/lite --release refs/mslite/previous-release --manifest "${NOTES_DIR}/footprint-ranges.json" > "${NOTES_DIR}/footprint.json" 2> "${NOTES_DIR}/footprint.log" \
  && GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=diff.renames GIT_CONFIG_VALUE_0=false \
    sh "${HOME}/book/fork-footprint.sh" "${SRC}" "${HEAD_SHA}" "${NOTES_DIR}/footprint-ranges.json" >> "${NOTES_DIR}/footprint.log" 2>&1; then
  cat "${NOTES_DIR}/footprint.json"
else
  cat "${NOTES_DIR}/footprint.json" "${NOTES_DIR}/footprint.log" >&2
  now=$(date +%Y-%m-%dT%H:%M)
  printf '%s %s at %s: footprint failed; log %s\n' "${now}" "${BRANCH}" "${SHORT}" "${NOTES_DIR}/footprint.log" >> "${FAILED}"
  exit 1
fi
git -C "${SRC}" format-patch --no-signature --output-directory "${NOTES_DIR}" "${HEAD_SHA}..lite" > "${NOTES_DIR}/patches.txt"
if [ ! -x "${HERE}/.venv/bin/python" ]; then
  sh "${HERE}/setup.sh"
fi
cd "${SRC}"
if ! python3 "${HERE}/tools/qml_imports.py" . > "${NOTES_DIR}/qml-imports.log" 2>&1; then
  cat "${NOTES_DIR}/qml-imports.log" >&2
  exit 1
fi
if ! python3 "${HERE}/tools/qml_readonly.py" . > "${NOTES_DIR}/qml-readonly.log" 2>&1; then
  cat "${NOTES_DIR}/qml-readonly.log" >&2
  exit 1
fi

QT_URL=$(sed -n "s/^wget .* -O Qt-.*7z '\(.*\)'$/\1/p" buildscripts/ci/macos/install_qt.sh)
if [ ! -d "${DEPS}/lib" ]; then
  mkdir -p "${DEPS}"
  curl -fsSL -o "${DEPS}/deps.tar.gz" https://raw.githubusercontent.com/cbjeukendrup/musescore_deps/main/musescore_deps_macos.tar.gz
  tar xzf "${DEPS}/deps.tar.gz" -C "${DEPS}"
  rm "${DEPS}/deps.tar.gz"
fi
if [ ! -d "${QT}/lib/cmake/Qt6" ]; then
  mkdir -p "${QT}"
  curl -fsSL -o "${QT}/qt.7z" "${QT_URL}"
  SEVENZIP=$(command -v 7z || command -v 7zz) || {
    echo "no 7z or 7zz on PATH" >&2
    exit 1
  }
  (cd "${QT}" && "${SEVENZIP}" x -y qt.7z > /dev/null && rm qt.7z)
fi
export CMAKE_PREFIX_PATH="${QT}" PATH="${QT}/bin:${PATH}"
LEAN="-DCMAKE_FIND_PACKAGE_RESOLVE_SYMLINKS=ON -DMUE_BUILD_APPSHELL_MODULE=ON -DMUE_BUILD_APPSHELL_QML=ON -DMUE_BUILD_BRAILLE_MODULE=OFF -DMUE_BUILD_BRAILLE_QML=OFF -DMUE_BUILD_BRAILLE_TESTS=OFF -DMUE_BUILD_CONVERTER_MODULE=ON -DMUE_BUILD_CONVERTER_TESTS=ON -DMUE_BUILD_ENGRAVING_DEVTOOLS=ON -DMUE_BUILD_ENGRAVING_PLAYBACK=ON -DMUE_BUILD_ENGRAVING_QML=ON -DMUE_BUILD_ENGRAVING_TESTS=ON -DMUE_BUILD_IMPEXP_AUDIOEXPORT_MODULE=ON -DMUE_BUILD_IMPEXP_BB_MODULE=OFF -DMUE_BUILD_IMPEXP_BWW_MODULE=OFF -DMUE_BUILD_IMPEXP_CAPELLA_MODULE=OFF -DMUE_BUILD_IMPEXP_GUITARPRO_MODULE=OFF -DMUE_BUILD_IMPEXP_IMAGESEXPORT_MODULE=ON -DMUE_BUILD_IMPEXP_LYRICS_MODULE=OFF -DMUE_BUILD_IMPEXP_MEI_MODULE=OFF -DMUE_BUILD_IMPEXP_MIDI_MODULE=ON -DMUE_BUILD_IMPEXP_MNX_MODULE=OFF -DMUE_BUILD_IMPEXP_MUSEDATA_MODULE=OFF -DMUE_BUILD_IMPEXP_MUSICXML_MODULE=ON -DMUE_BUILD_IMPEXP_OVE_MODULE=OFF -DMUE_BUILD_IMPEXP_TABLEDIT_MODULE=OFF -DMUE_BUILD_IMPEXP_VIDEOEXPORT_MODULE=ON -DMUE_BUILD_IMPORTEXPORT_TESTS=ON -DMUE_BUILD_INSPECTOR_MODULE=ON -DMUE_BUILD_INSPECTOR_QML=ON -DMUE_BUILD_INSTRUMENTSSCENE_MODULE=ON -DMUE_BUILD_INSTRUMENTSSCENE_QML=ON -DMUE_BUILD_MACOS_INTEGRATION=OFF -DMUE_BUILD_MUSESOUNDS_MODULE=OFF -DMUE_BUILD_MUSESOUNDS_QML=OFF -DMUE_BUILD_MUSESOUNDS_TESTS=OFF -DMUE_BUILD_NOTATION_MODULE=ON -DMUE_BUILD_NOTATION_TESTS=ON -DMUE_BUILD_NOTATIONSCENE_MODULE=ON -DMUE_BUILD_NOTATIONSCENE_QML=ON -DMUE_BUILD_NOTATIONSCENE_TESTS=ON -DMUE_BUILD_PALETTE_MODULE=ON -DMUE_BUILD_PALETTE_QML=ON -DMUE_BUILD_PLAYBACK_MODULE=ON -DMUE_BUILD_PLAYBACK_QML=ON -DMUE_BUILD_PLAYBACK_TESTS=ON -DMUE_BUILD_PREFERENCES_MODULE=ON -DMUE_BUILD_PRINT_MODULE=ON -DMUE_BUILD_PROJECT_MODULE=ON -DMUE_BUILD_PROJECT_QML=ON -DMUE_BUILD_PROJECT_TESTS=ON -DMUE_DOWNLOAD_SOUNDFONT=OFF -DMUE_INSTALL_SOUNDFONT=OFF -DMUE_RUN_LRELEASE=OFF -DMUSE_COMPILE_USE_UNITY=OFF -DMUSE_ENABLE_UNIT_TESTS=OFF -DMUSE_MODULE_ACCESSIBILITY=ON -DMUSE_MODULE_ACCESSIBILITY_API=ON -DMUSE_MODULE_ACCESSIBILITY_QML=ON -DMUSE_MODULE_ACCESSIBILITY_TESTS=ON -DMUSE_MODULE_ACTIONS=ON -DMUSE_MODULE_ACTIONS_API=ON -DMUSE_MODULE_ACTIONS_QML=ON -DMUSE_MODULE_ACTIONS_TESTS=ON -DMUSE_MODULE_AUDIO=ON -DMUSE_MODULE_AUDIO_API=ON -DMUSE_MODULE_AUDIO_EXPORT=ON -DMUSE_MODULE_AUDIO_QML=ON -DMUSE_MODULE_AUDIO_TESTS=ON -DMUSE_MODULE_AUDIOPLUGINS=OFF -DMUSE_MODULE_AUDIOPLUGINS_API=OFF -DMUSE_MODULE_AUDIOPLUGINS_QML=OFF -DMUSE_MODULE_AUDIOPLUGINS_TESTS=OFF -DMUSE_MODULE_AUTOBOT=OFF -DMUSE_MODULE_AUTOBOT_API=OFF -DMUSE_MODULE_AUTOBOT_QML=OFF -DMUSE_MODULE_AUTOBOT_TESTS=OFF -DMUSE_MODULE_CLOUD=OFF -DMUSE_MODULE_CLOUD_API=OFF -DMUSE_MODULE_CLOUD_MUSESCORECOM=OFF -DMUSE_MODULE_CLOUD_QML=OFF -DMUSE_MODULE_CLOUD_TESTS=OFF -DMUSE_MODULE_DIAGNOSTICS=ON -DMUSE_MODULE_DIAGNOSTICS_API=ON -DMUSE_MODULE_DIAGNOSTICS_CRASHPAD_CLIENT=OFF -DMUSE_MODULE_DIAGNOSTICS_QML=ON -DMUSE_MODULE_DIAGNOSTICS_TESTS=ON -DMUSE_MODULE_DOCKWINDOW=ON -DMUSE_MODULE_DOCKWINDOW_API=ON -DMUSE_MODULE_DOCKWINDOW_QML=ON -DMUSE_MODULE_DOCKWINDOW_TESTS=ON -DMUSE_MODULE_DRAW=ON -DMUSE_MODULE_DRAW_API=ON -DMUSE_MODULE_DRAW_QML=ON -DMUSE_MODULE_DRAW_TESTS=ON -DMUSE_MODULE_EXTENSIONS=ON -DMUSE_MODULE_EXTENSIONS_API=ON -DMUSE_MODULE_EXTENSIONS_QML=ON -DMUSE_MODULE_EXTENSIONS_TESTS=ON -DMUSE_MODULE_GLOBAL=ON -DMUSE_MODULE_GLOBAL_API=ON -DMUSE_MODULE_GLOBAL_QML=ON -DMUSE_MODULE_GLOBAL_TESTS=ON -DMUSE_MODULE_LANGUAGES=OFF -DMUSE_MODULE_LANGUAGES_API=OFF -DMUSE_MODULE_LANGUAGES_QML=OFF -DMUSE_MODULE_LANGUAGES_TESTS=OFF -DMUSE_MODULE_LEARN=OFF -DMUSE_MODULE_LEARN_API=OFF -DMUSE_MODULE_LEARN_QML=OFF -DMUSE_MODULE_LEARN_TESTS=OFF -DMUSE_MODULE_MEDIA=ON -DMUSE_MODULE_MEDIA_API=ON -DMUSE_MODULE_MEDIA_QML=ON -DMUSE_MODULE_MEDIA_TESTS=ON -DMUSE_MODULE_MIDI=ON -DMUSE_MODULE_MIDI_API=ON -DMUSE_MODULE_MIDI_QML=ON -DMUSE_MODULE_MIDI_TESTS=ON -DMUSE_MODULE_MIDIREMOTE=ON -DMUSE_MODULE_MIDIREMOTE_API=ON -DMUSE_MODULE_MIDIREMOTE_QML=ON -DMUSE_MODULE_MIDIREMOTE_TESTS=ON -DMUSE_MODULE_MPE=ON -DMUSE_MODULE_MPE_API=ON -DMUSE_MODULE_MPE_QML=ON -DMUSE_MODULE_MPE_TESTS=ON -DMUSE_MODULE_MULTIWINDOWS=ON -DMUSE_MODULE_MULTIWINDOWS_API=ON -DMUSE_MODULE_MULTIWINDOWS_QML=ON -DMUSE_MODULE_MULTIWINDOWS_TESTS=ON -DMUSE_MODULE_MUSESAMPLER=OFF -DMUSE_MODULE_MUSESAMPLER_API=OFF -DMUSE_MODULE_MUSESAMPLER_QML=OFF -DMUSE_MODULE_MUSESAMPLER_TESTS=OFF -DMUSE_MODULE_NETWORK=OFF -DMUSE_MODULE_NETWORK_API=OFF -DMUSE_MODULE_NETWORK_QML=OFF -DMUSE_MODULE_NETWORK_TESTS=OFF -DMUSE_MODULE_NETWORK_WEBSOCKET=OFF -DMUSE_MODULE_SHORTCUTS=ON -DMUSE_MODULE_SHORTCUTS_API=ON -DMUSE_MODULE_SHORTCUTS_QML=ON -DMUSE_MODULE_SHORTCUTS_TESTS=ON -DMUSE_MODULE_TOAST=ON -DMUSE_MODULE_TOAST_API=ON -DMUSE_MODULE_TOAST_QML=ON -DMUSE_MODULE_TOAST_TESTS=ON -DMUSE_MODULE_TOURS=OFF -DMUSE_MODULE_TOURS_API=OFF -DMUSE_MODULE_TOURS_QML=OFF -DMUSE_MODULE_TOURS_TESTS=OFF -DMUSE_MODULE_UI=ON -DMUSE_MODULE_UI_API=ON -DMUSE_MODULE_UI_QML=ON -DMUSE_MODULE_UI_TESTS=ON -DMUSE_MODULE_UPDATE=OFF -DMUSE_MODULE_UPDATE_API=OFF -DMUSE_MODULE_UPDATE_QML=OFF -DMUSE_MODULE_UPDATE_TESTS=OFF -DMUSE_MODULE_VST=OFF -DMUSE_MODULE_VST_API=OFF -DMUSE_MODULE_VST_QML=OFF -DMUSE_MODULE_VST_TESTS=OFF -DMUSE_MODULE_WORKSPACE=ON -DMUSE_MODULE_WORKSPACE_API=ON -DMUSE_MODULE_WORKSPACE_QML=ON -DMUSE_MODULE_WORKSPACE_TESTS=ON"
LINTMAX_FAILED="${FAILED}"
if ! (
  export LINTMAX_CPP_WORK="${HERE}/.work/lintmax-cpp"
  unset CODEX_TOOL_CALL_ID MSLITE_RELEASE_LOG_DIR
  PYTHON_CPU_COUNT=4
  export PYTHON_CPU_COUNT
  if [ "${GH_TOKEN+x}" = x ]; then
    lintmax_github_token=${GH_TOKEN}
  elif [ "${GITHUB_TOKEN+x}" = x ]; then
    lintmax_github_token=${GITHUB_TOKEN}
  else
    lintmax_github_token=$(gh auth token) || exit 1
  fi
  if [ -z "${lintmax_github_token}" ]; then
    echo 'lintmax-cpp: GitHub authentication token must not be empty' >&2
    exit 1
  fi
  GH_TOKEN=${lintmax_github_token}
  export GH_TOKEN
  toolchain_cache="${LINTMAX_CPP_WORK}/cache/toolchain.json"
  if [ -f "${toolchain_cache}" ]; then
    python3 -m json.tool "${toolchain_cache}" > "${NOTES_DIR}/toolchain-cache-before-refresh.json" || exit 1
    BOOK_LOOKED=1 rm "${toolchain_cache}" || exit 1
  fi
  current=$(git branch --show-current) || exit 1
  if [ "${current}" != lite ]; then
    echo "lintmax-cpp: expected lite branch after rebase" >&2 || exit 1
    exit 1
  fi
  sh "${HOME}/book/shell-quote-check.sh" --base "${HEAD_SHA}" "${SRC}" || exit 1
  MSCORE_UNCRUSTIFY_REAL=$(command -v uncrustify) || exit 1
  export MSCORE_UNCRUSTIFY_REAL
  LINTMAX_FORMATTERS="${LINTMAX_CPP_WORK}/release-formatters"
  mkdir -p "${LINTMAX_FORMATTERS}" || exit 1
  ln -sfn "${HERE}/tools/uncrustify_compat.py" "${LINTMAX_FORMATTERS}/uncrustify" || exit 1
  if [ ! -x "${LINTMAX_FORMATTERS}/uncrustify" ]; then
    echo 'lintmax-cpp: formatter compatibility wrapper is not executable' >&2
    exit 1
  fi
  PATH="${LINTMAX_FORMATTERS}:${PATH}"
  export PATH
  LINTMAX_BIN=$(uv tool dir --bin) || exit 1
  LINTMAX_CMAKE=$("${LINTMAX_BIN}/lintmax-cpp" rules --cmake-include) || exit 1
  for lintmax_profile in release enabled stubs; do
    case "${lintmax_profile}" in
      release)
        lintmax_build=build.release
        lintmax_options=""
        ;;
      enabled)
        lintmax_build=build.release/lintmax-variants/enabled
        lintmax_options="-DMUSE_MODULE_NETWORK=ON -DMUSE_MODULE_NETWORK_API=ON -DMUSE_MODULE_TOURS=ON -DMUSE_MODULE_TOURS_API=ON -DMUSE_MODULE_TOURS_QML=ON -DMUSE_MODULE_DIAGNOSTICS_CRASHPAD_CLIENT=ON"
        ;;
      stubs)
        lintmax_build=build.release/lintmax-variants/stubs
        lintmax_options="-DMUSE_MODULE_AUDIO=OFF -DMUSE_MODULE_AUDIO_API=OFF -DMUSE_MODULE_AUDIO_QML=OFF -DMUSE_MODULE_AUDIO_TESTS=OFF -DMUSE_MODULE_AUDIO_EXPORT=OFF -DMUE_BUILD_ENGRAVING_PLAYBACK=OFF -DMUE_BUILD_PLAYBACK_MODULE=OFF -DMUE_BUILD_PLAYBACK_QML=OFF -DMUE_BUILD_PLAYBACK_TESTS=OFF -DMUE_BUILD_APPSHELL_QML=OFF -DMUE_BUILD_PROJECT_QML=OFF -DMUE_BUILD_NOTATIONSCENE_QML=OFF"
        ;;
      *)
        printf '%s\n' "lintmax-cpp: unknown configure profile ${lintmax_profile}" >&2
        exit 1
        ;;
    esac
    printf '%s\n' "${LEAN} -DMUSE_ENABLE_UNIT_TESTS=ON ${lintmax_options}" | xargs cmake -S . -B "${lintmax_build}" -G Ninja \
      "-DCMAKE_PROJECT_MuseScore_INCLUDE=${LINTMAX_CMAKE}" \
      -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=arm64 \
      -DCMAKE_EXPORT_COMPILE_COMMANDS=ON -DCMAKE_AUTOGEN_ORIGIN_DEPENDS=OFF -DMUSE_COMPILE_USE_UNITY=OFF \
      -DMUE_COMPILE_MACOS_PRECOMPILED_DEPS_PATH="${DEPS}" \
      -DMUSE_APP_BUILD_MODE=release -DMUE_DOWNLOAD_SOUNDFONT=OFF \
      -DMUSE_MODULE_UPDATE=OFF || exit 1
    if [ "${lintmax_profile}" = release ]; then
      python3 "${HERE}/tools/lint_inputs.py" "${lintmax_build}" --primary || exit 1
    else
      python3 "${HERE}/tools/lint_inputs.py" "${lintmax_build}" || exit 1
    fi
  done
  "${LINTMAX_BIN}/lintmax-cpp" check "${SRC}" --base "${HEAD_SHA}" --head lite --build "${SRC}/build.release" || exit 1
); then
  failed_dir=$(dirname -- "${LINTMAX_FAILED}")
  mkdir -p "${failed_dir}"
  now=$(date +%Y-%m-%dT%H:%M)
  printf '%s %s at %s: lintmax-cpp failed\n' "${now}" "${BRANCH}" "${SHORT}" >> "${LINTMAX_FAILED}"
  exit 1
fi
if [ -n "${MSCORE_APP_FROM:-}" ]; then
  # an app built elsewhere is packaged as it is; compiling here would delete it
  [ "${MSCORE_BUILD_ONLY:-}" = 1 ] && {
    echo "MSCORE_APP_FROM packages an app built elsewhere; it cannot be combined with MSCORE_BUILD_ONLY" >&2
    exit 1
  }
  MSCORE_PACKAGE_ONLY=1
  mkdir -p applebuild/mscore.app
  rsync -a --delete "${MSCORE_APP_FROM}/" applebuild/mscore.app/ < /dev/null
fi
if [ "${MSCORE_PACKAGE_ONLY:-}" != 1 ]; then
  # packaging rewrites the bundle in place (it renames qml, prunes Qt, signs), so every install starts from none
  rm -rf applebuild/mscore.app
  MUSESCORE_CMAKE_ARGS="${LEAN}" CMAKE_OSX_ARCHITECTURES=arm64 MUSE_APP_BUILD_MODE=release MUSESCORE_INSTALL_DIR=../applebuild \
    MUSESCORE_MACOS_DEPS_PATH="${DEPS}" MUSESCORE_DOWNLOAD_SOUNDFONT=OFF MUSESCORE_MODULE_UPDATE=OFF \
    bash -e ./ninja_build.sh -t install < /dev/null
  # A module that is on with its own QML off builds cleanly and opens no window: refuse it here
  MISSING_QML=$(awk -F'[:=]' '/^MUE_BUILD_[A-Z_]+_MODULE:BOOL=ON$/ {sub(/_MODULE$/, "", $1); on[$1] = 1} /^MUE_BUILD_[A-Z_]+_QML:BOOL=OFF$/ {sub(/_QML$/, "", $1); off[$1] = 1} END {for (m in on) if (m in off) print m}' build.release/CMakeCache.txt)
  if [ -n "${MISSING_QML}" ]; then
    echo "modules on with their QML off: ${MISSING_QML}" >&2
    exit 1
  fi
  # the patched modules' unit tests, in a build folder beside the tree with the same options, refuse any failure the
  # untouched upstream base does not share
  # MSCORE_ITERATE=1 skips them for a build-only iteration on 1 change; a build that publishes always runs them
  if [ "${MSCORE_ITERATE:-}" = 1 ] && [ "${MSCORE_BUILD_ONLY:-}" != 1 ]; then
    echo "MSCORE_ITERATE needs MSCORE_BUILD_ONLY: a build that publishes runs every unit test" >&2
    exit 1
  fi
  if [ "${MSCORE_ITERATE:-}" != 1 ]; then
    TESTS_OUT=$(sh "${HERE}/tools/unit-tests.sh" "${PWD}" "${PWD}-tests" "${QT}" "${DEPS}" 2>&1) || {
      printf '%s\n' "${TESTS_OUT}" >&2
      exit 1
    }
  fi
fi
# a built app carries the release's own bundle identifier, and macOS hands a double-clicked score to any registered copy,
# so every copy this script leaves in the build tree is taken out of Launch Services
[ -x applebuild/mscore.app/Contents/MacOS/mscore ] || {
  echo "build produced no app" >&2
  exit 1
}
[ "${MSCORE_BUILD_ONLY:-}" = 1 ] && {
  echo "built ${SRC}/applebuild/mscore.app"
  exit 0
}

: "${MSCORE_SECRETS:?set MSCORE_SECRETS to the folder holding the App Store Connect API key}"
IDENTITIES=$(security find-identity -v -p codesigning)
IDENTITY=$(printf '%s\n' "${IDENTITIES}" | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p')
IDENTITY=$(printf '%s\n' "${IDENTITY}" | head -1)
[ -n "${IDENTITY}" ] || {
  echo "no Developer ID Application identity in the keychain" >&2
  exit 1
}
for name in asc-api.p8 asc-api-key-id.txt asc-api-issuer-id.txt; do
  [ -s "${MSCORE_SECRETS}/${name}" ] || {
    echo "missing ${MSCORE_SECRETS}/${name}" >&2
    exit 1
  }
done

BINARY=applebuild/mscore.app/Contents/MacOS/mscore
strip -S -x "${BINARY}"
for dir in "${QT}/lib" "${DEPS}/lib"; do
  load_commands=$(otool -l "${BINARY}")
  printf '%s\n' "${load_commands}" | grep -q "path ${dir} " || install_name_tool -add_rpath "${dir}" "${BINARY}"
done
codesign --force --sign - "${BINARY}" 2> /dev/null

: "${MSCORE_CHECK_SCORE:?set MSCORE_CHECK_SCORE to a score the built app opens for the window check}"
# every check runs a copy under the test bundle identifier, whose settings are its own, never the owner's; with
# MSCORE_CHECK_HOST set, the checks run on that Mac over ssh, so they never take this Mac's screen, against
# MSCORE_CHECK_REMOTE_SCORE, its own copy of the check score, from its own clone of this repository at ~/muse/mslite
checks() {
  : "${1:?usage: checks <app> gates|features}" "${2:?usage: checks <app> gates|features}"
  if [ -z "${MSCORE_CHECK_HOST:-}" ]; then
    sh "${HERE}/tools/app-checks.sh" "$1" "${MSCORE_CHECK_SCORE}" "$2"
    return
  fi
  : "${MSCORE_CHECK_REMOTE_SCORE:?set MSCORE_CHECK_REMOTE_SCORE to the path of the check score on ${MSCORE_CHECK_HOST}}"
  rsync -a --delete "$1/" "${MSCORE_CHECK_HOST}:mscore-check/mscore.app/"
  commit=$(git -C "${HERE}" rev-parse HEAD)
  printf '%s\n%s\n%s\n' "${commit}" "${MSCORE_CHECK_REMOTE_SCORE}" "$2" | ssh "${MSCORE_CHECK_HOST}" sh muse/mslite/tools/remote-checks.sh
}
gates() { checks "${1:?usage: gates <app>}" gates; }
features() { checks "${1:?usage: features <app>}" features; }
# the unpackaged app loads Qt and the dependencies from this Mac's own folders, so another Mac can only check the packaged
# app; in that case the 4 gates run once, after packaging, beside the features
[ -n "${MSCORE_CHECK_HOST:-}" ] || gates applebuild/mscore.app

# a packaging run that failed leaves its disk images behind, and the packager refuses to create over them; detach any of
# their volumes still mounted and remove them, so a failed run never blocks the next
for image in applebuild/MuseScoreLite-*.dmg; do
  [ -e "${image}" ] || continue
  images=$(hdiutil info)
  printf '%s\n' "${images}" | awk -v img="${PWD}/${image}" '$1 == "image-path" && $3 == img { found = 1 } found && /^\/dev\/disk[0-9]+\t/ { print $1; exit }' > "${image}.devices"
  while IFS= read -r device; do hdiutil detach -force "${device}" > /dev/null; done < "${image}.devices"
  rm -f "${image}" "${image}.devices"
done
KEY_ID=$(cat "${MSCORE_SECRETS}/asc-api-key-id.txt")
ISSUER=$(cat "${MSCORE_SECRETS}/asc-api-issuer-id.txt")
SIGN_IDENTITY="${IDENTITY}" NOTARY_KEY="${MSCORE_SECRETS}/asc-api.p8" \
  NOTARY_KEY_ID="${KEY_ID}" NOTARY_ISSUER="${ISSUER}" \
  bash buildscripts/packaging/macOS/package.sh --app-name "MuseScoreLite" --vol-name "MuseScoreLite-${SHORT}" --sign < /dev/null
DMG="applebuild/MuseScoreLite-${SHORT}.dmg"
[ -s "${DMG}" ] || {
  echo "packaging produced no disk image" >&2
  exit 1
}
xcrun stapler validate "applebuild/mscore.app"
gates applebuild/mscore.app
# every feature the owner uses, driven on the packaged app before anything is published, since packaging removes Qt
# parts and the 4 gates above judge none of the features
features applebuild/mscore.app
[ "${MSCORE_SKIP_PUBLISH:-}" = 1 ] && {
  echo "packaged ${SRC}/${DMG}"
  exit 0
}

NOTES="Upstream ${BRANCH} at musescore/MuseScore@${HEAD_SHA} with: --serve (1 conversion job per stdin line, stays running, no Dock icon); a lean, fully offline reading and playing app: the sheet alone on a filled screen under a merged title bar, the open score's name as the bold app menu title, no home page or tabs, a standard Window menu, no internet access at all, no welcome, tours, account, cloud, online publishing, update check, online help, Muse Sounds, translations or bundled soundfont (add your own .sf2/.sf3); live MIDI input sounding during playback; the keyboard panel (61 keys) lighting each sounding key in its layer's colour (your live notes, then staff 1, staff 2 and on, then chords); the last sound you picked per staff position, metronome and chord track remembered for every new score, a score's own saved sounds winning, and no default sound ever; a flat SoundFont picker and a mixer with only sound, volume, mute and solo; every other panel floating and fitted to its content. English only, High-contrast Black theme, data in ~/mslite. Apple Silicon only, signed and notarized."
git push -q --force "https://github.com/${FORK}.git" lite:refs/heads/lite "HEAD:refs/tags/${SHORT}"
if gh release view "${SHORT}" --repo "${FORK}" > /dev/null 2>&1; then
  gh release upload "${SHORT}" "${DMG}" --repo "${FORK}" --clobber
  gh release edit "${SHORT}" --repo "${FORK}" --title "${SHORT}" --notes "${NOTES}" > /dev/null
else
  gh release create "${SHORT}" "${DMG}" --repo "${FORK}" --target lite --latest --title "${SHORT}" --notes "${NOTES}"
fi
# The newest build is the only one kept: every other release and its tag goes
for old in $(gh release list --repo "${FORK}" --json tagName --jq ".[].tagName | select(. != \"${SHORT}\")"); do
  gh release delete "${old}" --repo "${FORK}" --cleanup-tag --yes
done
if [ -f "${FAILED}" ]; then
  cleared=$(mktemp "${FAILED}.XXXXXX")
  awk -v marker=" at ${SHORT}: " '/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T/ {drop = index($0, marker) > 0} !drop' "${FAILED}" > "${cleared}"
  mv "${cleared}" "${FAILED}"
  if [ ! -s "${FAILED}" ]; then
    rm -f "${FAILED}"
  fi
fi
echo "released ${SHORT}"
