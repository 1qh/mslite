#!/bin/sh
# Bring the Python environment to the newest Python on which every dependency installs at its newest release.
set -eu
root=$(cd "$(dirname "$0")" && pwd -P)
versions=$(uv python list --all-versions --output-format json)
pythons=$(printf '%s\n' "${versions}" | python3 "${root}/tools/pythons.py")
for python in ${pythons}; do
  rm -rf "${root}/.venv.new"
  uv venv -q --relocatable --python "${python}" "${root}/.venv.new"
  if VIRTUAL_ENV="${root}/.venv.new" uv pip install -q --refresh --upgrade -r "${root}/pyproject.toml" 2> /dev/null; then
    outdated=$(uv pip list --outdated --format json --python "${root}/.venv.new/bin/python")
    if printf '%s\n' "${outdated}" | python3 "${root}/tools/outdated.py" > /dev/null; then
      rm -rf "${root}/.venv"
      mv "${root}/.venv.new" "${root}/.venv"
      echo ok
      exit 0
    fi
  fi
done
rm -rf "${root}/.venv.new"
echo "no released Python installs every dependency at its newest release" >&2
exit 1
