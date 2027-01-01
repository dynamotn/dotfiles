# dyshellint disable=SC2154 DOTFILES_DIR and BATS_TEST_TMPDIR come from bats and test_helper
# The dotfiles may be cloned anywhere: nothing may count on ~/Dotfiles.
setup() {
  load test_helper
  setup_dotfiles_test_env
  command -v chezmoi &> /dev/null || skip "chezmoi not found"
}

# Render template $1 of home/ for a checkout at $2.
function _render {
  run --separate-stderr chezmoi --config "${DOTFILES_DIR}/scripts/test/fixtures/chezmoi.yaml" \
    execute-template --source "${DOTFILES_DIR}" --working-tree "$2" < "${DOTFILES_DIR}/home/$1"
  assert_success
}

@test "the checkout path is short under the home directory, whole elsewhere" {
  _render .chezmoitemplates/system/checkout.tmpl "${HOME}/src/dots"
  # dyshellint disable=SC2088 the output holds a literal tilde
  assert_output '~/src/dots'
  _render .chezmoitemplates/system/checkout.tmpl /opt/dots
  assert_output '/opt/dots'
  # A folder whose name only starts like the home directory.
  _render .chezmoitemplates/system/checkout.tmpl "${HOME}-other/dots"
  assert_output "${HOME}-other/dots"
}

@test "the agent rules, the policy and the zellij layout follow the checkout" {
  _render .chezmoitemplates/ai/chezmoi.md.tmpl "${HOME}/src/dots"
  # dyshellint disable=SC2016 the backticks are Markdown
  assert_output --partial '`~/src/dots/home/`'
  _render private_dot_config/zellij/layouts/dot.kdl.tmpl "${HOME}/src/dots"
  assert_output --partial 'cwd="~/src/dots/silos/neovim"'
  _render .chezmoitemplates/ai/dyai-data.yaml.tmpl "${HOME}/src/dots"
  assert_output --partial '"Edit(~/src/dots/scripts/lib/*/lib/**)"'
  _render .chezmoitemplates/ai/dyai-data.yaml.tmpl /opt/dots
  assert_output --partial '"Edit(//opt/dots/scripts/*.sh)"'
  _render dot_local/bin/executable_dyai.tmpl /opt/dots
  assert_output --partial 'DYAI_DOTFILES_DIR="/opt/dots"'
  # The hook calls dyai's library itself, past the wrapper.
  _render .chezmoiscripts/run_onchange_after_03-setup-ai.sh.tmpl /opt/dots
  assert_output --partial 'export DYAI_DOTFILES_DIR="/opt/dots"
dyai::install'
}

@test "nothing applied to a home names ~/Dotfiles" {
  # The one comment left says that the path is not to be counted on.
  run git -C "${DOTFILES_DIR}" grep -nE '(~|HOME\}?|homeDir \}\})/Dotfiles' -- home root \
    ':!home/.chezmoitemplates/system/checkout.tmpl' ':!home/dot_agents/skills/chezmoi-source/SKILL.md' ':!*.age'
  assert_failure 1
}
