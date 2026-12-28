# dyshellint disable=SC2154 DOTFILES_DIR, DOTFILES_REAL_* and BATS_TEST_TMPDIR come from bats and test_helper
# Gemini CLI and Antigravity read the machine-wide instructions from two
# files under ~/.gemini, because Antigravity cuts every rule file at 24,000
# bytes (https://antigravity.google/docs/rules). Gemini CLI reaches the first
# one through context.fileName, which setup_ai_policy.bats pins.
setup() {
  load test_helper
  command -v chezmoi &> /dev/null || skip "chezmoi not found"
  GEMINI_DIR="${DOTFILES_DIR}/home/private_dot_gemini"
  FIRST="${BATS_TEST_TMPDIR}/AGENTS.md"
  SECOND="${BATS_TEST_TMPDIR}/GEMINI.md"
  ALL="${BATS_TEST_TMPDIR}/all.md"
  _render "${GEMINI_DIR}/AGENTS.md.tmpl" "${FIRST}"
  _render "${GEMINI_DIR}/GEMINI.md.tmpl" "${SECOND}"
  _render "${DOTFILES_DIR}/home/.chezmoitemplates/ai/all.md.tmpl" "${ALL}"
}

# Render the template $1 into the file $2.
function _render {
  (
    cd "${DOTFILES_DIR}" || exit 1
    env HOME="${DOTFILES_REAL_HOME}" \
      XDG_CONFIG_HOME="${DOTFILES_REAL_XDG_CONFIG_HOME:-${DOTFILES_REAL_HOME}/.config}" \
      chezmoi execute-template --source "${DOTFILES_DIR}" < "${1}" > "${2}"
  )
}

@test "each half stays under Antigravity's 24,000-byte cut" {
  local f size
  for f in "${FIRST}" "${SECOND}"; do
    size="$(wc -c < "${f}")"
    ((size > 0)) || fail "${f} renders empty"
    ((size < 24000)) || fail "${f} renders ${size} bytes"
  done
}

@test "the two halves, in reading order, are the whole of all.md" {
  local joined="${BATS_TEST_TMPDIR}/joined.md"
  {
    cat "${FIRST}"
    printf '\n\n'
    cat "${SECOND}"
  } > "${joined}"
  diff "${ALL}" "${joined}" || fail "AGENTS.md + GEMINI.md differ from all.md"
}

@test "the second half starts at Git conventions" {
  local first_line
  read -r first_line < "${SECOND}"
  [[ "${first_line}" == "# Git conventions" ]]
}
