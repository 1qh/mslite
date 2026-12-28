#!/bin/sh
set -eu
check_root=${HERE:?missing check root}
PID=''
SECOND_PID=''
check_home=''
finish_check() {
  check_status=$?
  trap - EXIT
  trap '' INT TERM
  for child in "${SECOND_PID}" "${PID}"; do
    if [ -n "${child}" ] && kill -0 "${child}" 2> /dev/null; then
      sh "${check_root}/quit-app.sh" "${child}" || check_status=$?
    fi
  done
  if [ -n "${check_home}" ]; then
    rm -rf "${check_home}" || check_status=$?
  fi
  exit "${check_status}"
}
trap finish_check EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
