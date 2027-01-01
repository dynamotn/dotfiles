# dyshellint disable=SC2154 DOTFILES_DIR and BATS_TEST_TMPDIR come from bats and test_helper
# The template runs on plain YAML of this test, never on the real secrets.
setup() {
  load test_helper
  setup_dotfiles_test_env
  command -v chezmoi &> /dev/null || skip "chezmoi not found"
  SOURCE="${BATS_TEST_TMPDIR}/source"
  KEYS="${HOME}/.ssh/authorized_keys"
  mkdir -p "${SOURCE}/.chezmoitemplates/ssh/pub" "${BATS_TEST_TMPDIR}/hosts" "${HOME}/.ssh"
  cp "${DOTFILES_DIR}/home/.chezmoitemplates/ssh/authorized.txt.tmpl" "${SOURCE}/.chezmoitemplates/ssh/"
  echo 'ssh-ed25519 MANAGED' > "${SOURCE}/.chezmoitemplates/ssh/pub/me_ed25519.txt"
  sed 's|\.\./secrets/data/%s/ssh\.yaml\.age|../hosts/%s.yaml|; s/ | decrypt | / | /' \
    "${DOTFILES_DIR}/home/private_dot_ssh/authorized_keys.tmpl" > "${BATS_TEST_TMPDIR}/keys.tmpl"
  run grep -E 'secrets/|decrypt \|' "${BATS_TEST_TMPDIR}/keys.tmpl"
  assert_failure
  printf '{"hosts": [{"host": "listed", "identities": ["me"]}, {"host": "revoked", "identities": []}]}\n' \
    > "${BATS_TEST_TMPDIR}/hosts/personal.yaml"
  cp "${BATS_TEST_TMPDIR}/hosts/personal.yaml" "${BATS_TEST_TMPDIR}/hosts/enterprise-F1.yaml"
}

# Render for the machine $1, with decryptPersonal $2 and decryptEnterprise $3.
function _render {
  run --separate-stderr chezmoi --config "${DOTFILES_DIR}/scripts/test/fixtures/chezmoi.yaml" \
    execute-template --source "${SOURCE}" \
    --override-data "{\"code\": \"$1\", \"decryptPersonal\": $2, \"decryptEnterprise\": $3}" \
    < "${BATS_TEST_TMPDIR}/keys.tmpl"
  assert_success
}

@test "authorized_keys keeps the keys of a machine the secrets do not cover" {
  echo 'ssh-ed25519 BYHAND' > "${KEYS}"
  _render listed false '[]'
  assert_output 'ssh-ed25519 BYHAND'
  _render unknown true '["F1"]'
  assert_output 'ssh-ed25519 BYHAND'
  # No secrets file for this enterprise.
  _render listed false '["none"]'
  assert_output 'ssh-ed25519 BYHAND'
}

@test "authorized_keys is what the secrets say on a machine they list" {
  echo 'ssh-ed25519 BYHAND' > "${KEYS}"
  _render listed true '[]'
  assert_output 'ssh-ed25519 MANAGED'
  _render listed false '["F1"]'
  assert_output 'ssh-ed25519 MANAGED'
  _render revoked true '[]'
  assert_output ''
  # One owner listing the machine is enough, whatever the next one says.
  echo '{"hosts": []}' > "${BATS_TEST_TMPDIR}/hosts/enterprise-F1.yaml"
  _render listed true '["F1"]'
  assert_output 'ssh-ed25519 MANAGED'
}

@test "authorized_keys creates nothing where there is no file and no key" {
  _render unknown true '[]'
  assert_output ''
}
