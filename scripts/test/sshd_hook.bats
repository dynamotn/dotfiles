# dyshellint disable=SC2154 DOTFILES_DIR and BATS_TEST_TMPDIR come from bats and test_helper
setup() {
  load test_helper
  setup_dotfiles_test_env
  command -v chezmoi &> /dev/null || skip "chezmoi not found"
  BIN="${BATS_TEST_TMPDIR}/bin"
  CALLS="${BATS_TEST_TMPDIR}/calls"
  mkdir -p "${BIN}"
  touch "${CALLS}"
  mkdir -p "${HOME}/.ssh"
  echo key > "${HOME}/.ssh/authorized_keys"
}

# Render the hook for the distribution $1 and init system $2, as on Linux.
function _render {
  local source="${DOTFILES_DIR}/root/.chezmoiscripts/run_onchange_after_06-reload-sshd.sh.tmpl"
  sed 's/\.chezmoi\.os /"linux" /; s|\.chezmoi\.homeDir|"'"${HOME}"'"|' "${source}" > "${BATS_TEST_TMPDIR}/hook.tmpl"
  chezmoi --config "${DOTFILES_DIR}/scripts/test/fixtures/chezmoi.yaml" execute-template \
    --source "${DOTFILES_DIR}/root" \
    --override-data "{\"kind\": \"pc\", \"osid\": \"$1\", \"initSystem\": \"$2\"}" \
    < "${BATS_TEST_TMPDIR}/hook.tmpl" > "${BATS_TEST_TMPDIR}/hook.sh"
}

# A command $1 that records its call and exits with $2 when its arguments
# match the pattern $3.
function _stub {
  printf '#!/usr/bin/env bash\necho "%s $*" >> "%s"\n[[ "$*" != %s ]] || exit %s\n' \
    "$1" "${CALLS}" "$3" "$2" > "${BIN}/$1"
  chmod +x "${BIN}/$1"
}

function _run_hook {
  PATH="${BIN}:${PATH}" run "${BASH}" "${BATS_TEST_TMPDIR}/hook.sh"
}

@test "the sshd hook reloads a running sshd whose configuration is valid" {
  _render linux-ubuntu systemd
  _stub systemctl 0 none
  _stub sshd 0 none
  _run_hook
  assert_success
  run cat "${CALLS}"
  assert_output $'systemctl is-active --quiet ssh\nsshd -t\nsystemctl reload ssh'

  : > "${CALLS}"
  _render linux-gentoo openrc
  _stub rc-service 0 none
  _run_hook
  assert_success
  run cat "${CALLS}"
  assert_output $'rc-service sshd status\nsshd -t\nrc-service sshd reload'
}

@test "the sshd hook fails and reloads nothing on a broken configuration" {
  _render linux-arch systemd
  _stub systemctl 0 none
  _stub sshd 1 -t
  _run_hook
  assert_failure
  run cat "${CALLS}"
  refute_output --partial 'reload'
}

@test "the sshd hook leaves a stopped sshd alone" {
  _render linux-arch systemd
  _stub systemctl 3 is-active*
  _stub sshd 1 -t
  _run_hook
  assert_success
  run cat "${CALLS}"
  assert_output 'systemctl is-active --quiet sshd'
}

@test "the sshd hook keeps the old configuration loaded without an authorized key" {
  _render linux-arch systemd
  grep -qx '# authorized keys: yes' "${BATS_TEST_TMPDIR}/hook.sh"
  : > "${HOME}/.ssh/authorized_keys"
  _render linux-arch systemd
  grep -qx '# authorized keys: no' "${BATS_TEST_TMPDIR}/hook.sh"
  _stub systemctl 0 none
  _stub sshd 0 none
  _run_hook
  assert_success
  assert_output --partial 'No authorized key, not reloading'
  run cat "${CALLS}"
  refute_output --partial 'reload'
}
