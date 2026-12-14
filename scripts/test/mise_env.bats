# dyshellint disable=SC2154 DOTFILES_DIR and BATS_TEST_TMPDIR come from bats and test_helper
setup() {
  load test_helper
  setup_dotfiles_test_env
  dybatpho::is command chezmoi || skip "chezmoi is not installed"
  SOURCE="${BATS_TEST_TMPDIR}/source"
  mkdir -p "${SOURCE}/.chezmoitemplates/mise"
  # The template reads git.yaml from the secrets; the test gives it a plain one.
  local read_secret='join .chezmoi.sourceDir "../secrets/data/personal/git.yaml.age" | include | decrypt'
  sed "s#${read_secret}#include \"${BATS_TEST_TMPDIR}/git.yaml\"#" \
    "${DOTFILES_DIR}/home/.chezmoitemplates/mise/env_git.toml.tmpl" \
    > "${SOURCE}/.chezmoitemplates/mise/env_git.toml.tmpl"
  grep -q "${BATS_TEST_TMPDIR}/git.yaml" "${SOURCE}/.chezmoitemplates/mise/env_git.toml.tmpl" \
    || fail "the template no longer reads git.yaml where the test expects"
}

# Write a git.yaml with one GitHub server and the given extra fields.
function _git_yaml {
  printf 'servers:\n  - name: gh\n    type: github\n    https: https://github.com\n    scope: s\n'
  printf '    regexDevices: ".*"\n    negativeRegexDevices: "^$"\n    prefix: ""\n'
  printf '%s\n' "$@"
}

# Render the mise env of a personal machine into $1.
function _render {
  local out="$1"
  printf '{{ template "mise/env_git.toml.tmpl" (merge . (dict "personal" (dict "scope" "s"))) }}\n' \
    > "${BATS_TEST_TMPDIR}/render.tmpl"
  printf 'data:\n  place: home\n  kind: pc\n' > "${BATS_TEST_TMPDIR}/config.yaml"
  run --separate-stderr chezmoi --config "${BATS_TEST_TMPDIR}/config.yaml" execute-template \
    --source "${SOURCE}" --file "${BATS_TEST_TMPDIR}/render.tmpl"
  printf '[env]\n%s\n' "${output}" > "${out}"
}

@test "a server with a tokenEntry puts the dybw command, not the token, in the mise config" {
  _git_yaml '    token: plain-token' '    tokenEntry: GitHub PAT' '    tokenProfile: work' \
    > "${BATS_TEST_TMPDIR}/git.yaml"
  local dir="${BATS_TEST_TMPDIR}/project"
  mkdir -p "${dir}"
  _render "${dir}/mise.toml"
  assert_success
  run cat "${dir}/mise.toml"
  refute_output --partial "plain-token"
  assert_output --partial "dybw get --profile 'work' 'GitHub PAT'"
  # mise runs it when it loads the config: a stand-in dybw gives the token.
  dybatpho::is command mise || skip "mise is not installed"
  # dyshellint disable=SC2016 the positional parameters belong to the stand-in script
  printf '#!/bin/sh\n[ "$3" = work ] && [ "$4" = "GitHub PAT" ] && echo from-vault\n' > "${HOME}/.local/bin/dybw"
  chmod +x "${HOME}/.local/bin/dybw"
  run env MISE_TRUSTED_CONFIG_PATHS="${dir}" PATH="${HOME}/.local/bin:${PATH}" \
    mise env -C "${dir}" --json
  assert_success
  run jq -r '.GITHUB_TOKEN' <<< "${output}"
  assert_output "from-vault"
}

@test "a server without a tokenEntry keeps its token, and one with neither stops the render" {
  _git_yaml '    token: plain-token' > "${BATS_TEST_TMPDIR}/git.yaml"
  _render "${BATS_TEST_TMPDIR}/kept.toml"
  assert_success
  run cat "${BATS_TEST_TMPDIR}/kept.toml"
  assert_output --partial 'GITHUB_TOKEN = "plain-token"'
  _git_yaml > "${BATS_TEST_TMPDIR}/git.yaml"
  _render "${BATS_TEST_TMPDIR}/none.toml"
  assert_failure
  assert_stderr --partial "has neither a token nor a tokenEntry"
}

@test "a tokenField asks dybw for that field of the item, not its password" {
  _git_yaml '    tokenEntry: GitHub' '    tokenField: pat' > "${BATS_TEST_TMPDIR}/git.yaml"
  local dir="${BATS_TEST_TMPDIR}/project"
  mkdir -p "${dir}"
  _render "${dir}/mise.toml"
  assert_success
  run cat "${dir}/mise.toml"
  assert_output --partial "dybw get --field 'pat' 'GitHub'"
  dybatpho::is command mise || skip "mise is not installed"
  # dyshellint disable=SC2016 the positional parameters belong to the stand-in script
  printf '#!/bin/sh\n[ "$3" = pat ] && [ "$4" = GitHub ] && echo from-field\n' > "${HOME}/.local/bin/dybw"
  chmod +x "${HOME}/.local/bin/dybw"
  run env MISE_TRUSTED_CONFIG_PATHS="${dir}" PATH="${HOME}/.local/bin:${PATH}" \
    mise env -C "${dir}" --json
  assert_success
  run jq -r '.GITHUB_TOKEN' <<< "${output}"
  assert_output "from-field"
}
