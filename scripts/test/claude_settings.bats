# dyshellint disable=SC2154 DOTFILES_DIR, DOTFILES_REAL_* and BATS_TEST_TMPDIR come from bats and test_helper
setup() {
  load test_helper
  SETTINGS_TMPL="${DOTFILES_DIR}/home/private_dot_claude/settings.json.tmpl"
  EXPECTED="${DOTFILES_DIR}/scripts/test/fixtures/claude-settings.expected.json"
}

function _require_chezmoi {
  command -v chezmoi &> /dev/null || skip "chezmoi not found"
}

function _render_settings {
  local out="${1}"
  (
    cd "${DOTFILES_DIR}" || exit 1
    env HOME="${DOTFILES_REAL_HOME}" \
      XDG_CONFIG_HOME="${DOTFILES_REAL_XDG_CONFIG_HOME:-${DOTFILES_REAL_HOME}/.config}" \
      chezmoi execute-template --source "${DOTFILES_DIR}" \
      < "${SETTINGS_TMPL}" > "${out}" 2> "${out}.err"
  )
}

@test "settings.json.tmpl renders valid JSON" {
  _require_chezmoi
  local out="${BATS_TEST_TMPDIR}/settings.json"
  _render_settings "${out}" || fail "render failed: $(< "${out}.err")"
  jq empty "${out}" || fail "rendered settings.json is not valid JSON"
}

@test "settings.json.tmpl matches the pre-dyai settings.json exactly" {
  _require_chezmoi
  local out="${BATS_TEST_TMPDIR}/settings.json"
  _render_settings "${out}" || fail "render failed: $(< "${out}.err")"
  # Order-independent full-document equality against the captured baseline.
  # The plugin and marketplace lists are left out: they follow the dyai data,
  # which the next test checks, so adding a plugin needs no fixture edit.
  # The sandbox denyRead and denyWrite paths are absolute under the working
  # tree, which differs per checkout, so the repository path is normalized
  # first, in the two rules on the hook sources too.
  jq -S --arg wt "${DOTFILES_DIR}" --arg short "${DOTFILES_DIR/#"${DOTFILES_REAL_HOME}"/"~"}" 'del(.enabledPlugins, .extraKnownMarketplaces)
    | .permissions.ask |= map(sub("^Edit[(]/?" + $short; "Edit(@DOTFILES@"))
    | .sandbox.filesystem.denyRead |= map(sub("^" + $wt; "@DOTFILES@"))
    | .sandbox.filesystem.denyWrite |= map(sub("^" + $wt; "@DOTFILES@"))' "${out}" > "${out}.sorted"
  diff "${out}.sorted" "${EXPECTED}" \
    || fail "rendered settings.json differs from the pre-dyai baseline"
}

@test "settings.json plugins and marketplaces follow the dyai data exactly" {
  _require_chezmoi
  local out="${BATS_TEST_TMPDIR}/settings.json" data="${BATS_TEST_TMPDIR}/dyai-data.json"
  _render_settings "${out}" || fail "render failed: $(< "${out}.err")"
  (
    cd "${DOTFILES_DIR}" || exit 1
    env HOME="${DOTFILES_REAL_HOME}" \
      XDG_CONFIG_HOME="${DOTFILES_REAL_XDG_CONFIG_HOME:-${DOTFILES_REAL_HOME}/.config}" \
      chezmoi execute-template --source "${DOTFILES_DIR}" \
      <<< '{{ includeTemplate "ai/dyai-data.yaml.tmpl" . | fromYaml | toJson }}' > "${data}" 2> "${data}.err"
  ) || fail "data render failed: $(< "${data}.err")"
  # Global plugins on; optional and replaced ones installed but off.
  jq -e --slurpfile d "${data}" '$d[0] as $d
    | .enabledPlugins == ([$d.plugins[] | {(.): true}]
      + [($d.optional_plugins + $d.disabled_plugins)[] | {(.): false}] | add)' "${out}" > /dev/null \
    || fail "enabledPlugins does not match the dyai data"
  jq -e --slurpfile d "${data}" '.extraKnownMarketplaces == $d[0].marketplaces' "${out}" > /dev/null \
    || fail "extraKnownMarketplaces does not match the dyai data"
}

@test "settings.json enforces no commit or PR attribution" {
  _require_chezmoi
  local out="${BATS_TEST_TMPDIR}/settings.json"
  _render_settings "${out}" || fail "render failed: $(< "${out}.err")"
  jq -e '.attribution.commit == ""' "${out}" > /dev/null
  jq -e '.attribution.pr == ""' "${out}" > /dev/null
}

@test "settings.json turns off the official LSP plugins dyai-lsp replaces" {
  _require_chezmoi
  local out="${BATS_TEST_TMPDIR}/settings.json"
  if ! _render_settings "${out}"; then
    fail "render failed: $(< "${out}.err")"
  fi
  local plugin
  for plugin in pyright-lsp lua-lsp typescript-lsp gopls-lsp rust-analyzer-lsp; do
    jq -e --arg p "${plugin}@claude-plugins-official" '.enabledPlugins[$p] == false' "${out}" > /dev/null \
      || fail "${plugin}@claude-plugins-official is not disabled"
  done
  jq -e '.enabledPlugins["dyai-lsp@dyai-lsp"] == true' "${out}" > /dev/null \
    || fail "dyai-lsp@dyai-lsp is not enabled"
}

@test "settings.json denies the credential stores to Read and Edit" {
  _require_chezmoi
  local out="${BATS_TEST_TMPDIR}/settings.json"
  _render_settings "${out}" || fail "render failed: $(< "${out}.err")"
  local rule
  for rule in 'Read(**/secrets/data/**)' 'Edit(**/secrets/data/**)' \
    'Read(~/.ssh/**)' 'Read(*.age)' 'Bash(chezmoi-dycrypt:*)' \
    'Edit(**/.env)' 'Edit(**/.envrc)' 'Edit(~/.ssh/**)' 'Edit(~/.aws/**)' 'Edit(~/.gnupg/**)' \
    'Read(~/.git-credentials)' 'Read(~/.config/gh/hosts.yml)' 'Read(~/.config/sops/age/**)' \
    'Bash(chezmoi decrypt:*)' 'Bash(chezmoi age decrypt:*)' 'Bash(sops decrypt *)'; do
    jq -e --arg r "${rule}" '.permissions.deny | index($r) != null' "${out}" > /dev/null \
      || fail "missing deny rule ${rule}"
  done
}

@test "settings.json denies every double-star path rule on the whole disk too" {
  _require_chezmoi
  local out="${BATS_TEST_TMPDIR}/settings.json"
  _render_settings "${out}" || fail "render failed: $(< "${out}.err")"
  # In user settings a double-star rule covers only the start directory, so
  # each one needs a // twin; the .age rule is listed as *.age, see below.
  local missing
  missing="$(jq -r '.permissions.deny as $d
    | $d[] | select(test("^(Read|Edit)\\(\\*\\*/"))
    | sub("\\(\\*\\*/"; "(//**/") | select(($d | index(.)) == null)' "${out}")"
  [[ -z "${missing}" ]] || fail "no whole-disk twin: ${missing}"
  jq -e '.permissions.deny | index("Read(//**/*.age)") != null' "${out}" > /dev/null \
    || fail "missing deny rule Read(//**/*.age)"
}

@test "settings.json keeps the .age deny from exploding the sandbox profile" {
  _require_chezmoi
  local out="${BATS_TEST_TMPDIR}/settings.json"
  _render_settings "${out}" || fail "render failed: $(< "${out}.err")"
  # The sandbox expands a recursive Read deny into one path per match; for
  # .age that overflowed the bwrap command line (E2BIG).
  jq -e '.permissions.deny | index("Read(**/*.age)") == null' "${out}" > /dev/null \
    || fail "Read(**/*.age) is back in the Claude deny list"
  jq -e --arg s "${DOTFILES_DIR}/secrets" '.sandbox.filesystem.denyRead | index($s) != null' "${out}" > /dev/null \
    || fail "the sandbox no longer denies reads of secrets/"
}

@test "settings.json sandboxes bash, so Read denies hold for shell commands too" {
  _require_chezmoi
  local out="${BATS_TEST_TMPDIR}/settings.json"
  _render_settings "${out}" || fail "render failed: $(< "${out}.err")"
  jq -e '.sandbox.enabled == true' "${out}" > /dev/null
  jq -e '.permissions.disableBypassPermissionsMode == "disable"' "${out}" > /dev/null
  # rtk turns `cat` into `rtk read`; excluding rtk wholesale would let a
  # shell read of a denied path out of the sandbox again.
  jq -e '.sandbox.excludedCommands | all(test("^rtk( \\*)?$") | not)' "${out}" > /dev/null \
    || fail "rtk is excluded from the sandbox as a whole"
  jq -e '.sandbox.excludedCommands | all(test("^(cat|rtk read)") | not)' "${out}" > /dev/null
  # Nothing writable may contain a PATH directory or a tool's trust state:
  # an auto-approved sandboxed command could plant code that later runs
  # outside the sandbox.
  jq -e '.sandbox.filesystem as $fs | [$fs.allowWrite[] as $w | $fs.denyWrite[]
    | select(startswith($w + "/") or . == $w)] | length == 0' "${out}" > /dev/null \
    || fail "an allowWrite path contains a denyWrite one"
  jq -e '.sandbox.filesystem.allowWrite | all(. as $w
    | ["~", "~/.cache", "~/.local", "~/.local/state", "~/.local/share", "~/.claude"] | index($w) | not)' \
    "${out}" > /dev/null || fail "a broad home directory is writable from the sandbox"
  jq -e '.sandbox.filesystem.denyWrite | index("~/.local/bin") != null and index("~/.cache/.bun/bin") != null' \
    "${out}" > /dev/null
  # Only download hosts: a host that accepts writes would let a sandboxed
  # command send data out without a prompt.
  jq -e '.sandbox.network.allowedDomains | all(. as $d
    | ["github.com", "*.github.com", "api.github.com", "gitlab.com", "*"] | index($d) | not)' \
    "${out}" > /dev/null || fail "a write-capable host is in the sandbox allowlist"
  # git is excluded in both spellings, or commits in a worktree fail.
  jq -e '.sandbox.excludedCommands | index("git *") != null and index("rtk git *") != null' \
    "${out}" > /dev/null
}

@test "the SessionStart drift hook shows drift to the user and stays quiet when clean" {
  _require_chezmoi
  local out="${BATS_TEST_TMPDIR}/settings.json" cmd bin="${BATS_TEST_TMPDIR}/bin"
  _render_settings "${out}" || fail "render failed: $(< "${out}.err")"
  cmd="$(jq -r '.hooks.SessionStart[].hooks[].command | select(contains("dyai status"))' "${out}")"
  [[ -n "${cmd}" ]] || fail "no dyai status hook"
  mkdir -p "${bin}"
  cat > "${bin}/dyai" << 'STUB'
#!/usr/bin/env bash
printf '%s' "${DRIFT:-}"
STUB
  chmod +x "${bin}/dyai"
  run env PATH="${bin}:${PATH}" DRIFT="" sh -c "${cmd}"
  assert_success
  assert_output ""
  run env PATH="${bin}:${PATH}" DRIFT="claude skill alpha: missing" sh -c "${cmd}"
  assert_success
  jq -e '.systemMessage | contains("claude skill alpha: missing")' <<< "${output}" > /dev/null \
    || fail "drift not in systemMessage: ${output}"
  jq -e '.hookSpecificOutput.additionalContext | contains("alpha")' <<< "${output}" > /dev/null
}

@test "desktop and drift hooks are silent inside a crew task" {
  _require_chezmoi
  local out="${BATS_TEST_TMPDIR}/settings.json" bin="${BATS_TEST_TMPDIR}/bin" cmd
  _render_settings "${out}" || fail "render failed: $(< "${out}.err")"
  mkdir -p "${bin}"
  local tool
  for tool in dyai dyai-hunk dyai-session-report notify-send paplay; do
    printf '#!/usr/bin/env bash\necho "%s ran" >> "%s/ran"\nprintf drift\n' "${tool}" "${BATS_TEST_TMPDIR}" \
      > "${bin}/${tool}"
    chmod +x "${bin}/${tool}"
  done
  # shellcheck disable=SC2312 # a bad render lists no hook, and the file check below still holds
  while IFS= read -r cmd; do
    env PATH="${bin}:${PATH}" DYAI_CREW=x sh -c "${cmd}" &> /dev/null || true
  done < <(jq -r '[.hooks.SessionStart, .hooks.Stop, .hooks.Notification, .hooks.PermissionRequest]
    | map(select(. != null)) | .[][] | .hooks[].command
    | select(test("dyai|notify-send"))' "${out}")
  [[ ! -e "${BATS_TEST_TMPDIR}/ran" ]] || fail "ran inside a crew task: $(< "${BATS_TEST_TMPDIR}/ran")"
}

@test "every git ask rule also covers its rtk rewrite" {
  _require_chezmoi
  local out="${BATS_TEST_TMPDIR}/settings.json"
  _render_settings "${out}" || fail "render failed: $(< "${out}.err")"
  # The rtk PreToolUse hook turns `git push` into `rtk git push`; a rule
  # without the rtk spelling would be bypassed by that rewrite. A `p:*` rule
  # is covered by either `rtk p:*` or `rtk p *`.
  local missing
  missing="$(jq -r '.permissions.ask as $a
    | $a[] | select(startswith("Bash(git "))
    | ("Bash(rtk " + ltrimstr("Bash(")) as $r
    | [$r, ($r | sub(":\\*\\)$"; " *)"))] as $ok
    | select([$ok[] | . as $x | $a | index($x)] | all(. == null)) | $r' "${out}")"
  [[ -z "${missing}" ]] || fail "ask rules without an rtk variant: ${missing}"
}

@test "every git allow rule also covers its rtk rewrite" {
  _require_chezmoi
  local out="${BATS_TEST_TMPDIR}/settings.json"
  _render_settings "${out}" || fail "render failed: $(< "${out}.err")"
  # Without the rtk spelling, `git log` rewritten to `rtk git log` prompts again.
  local missing
  missing="$(jq -r '.permissions.allow as $a
    | $a[] | select(startswith("Bash(git "))
    | ("Bash(rtk " + ltrimstr("Bash(")) as $r
    | select($a | index($r) == null) | $r' "${out}")"
  [[ -z "${missing}" ]] || fail "allow rules without an rtk variant: ${missing}"
}

@test "with the guard on, dyai-guard judges rm and the blanket rm ask rules are gone" {
  _require_chezmoi
  local out="${BATS_TEST_TMPDIR}/settings.json"
  _render_settings "${out}" || fail "render failed: $(< "${out}.err")"
  jq -e '.permissions.ask | map(select(test("^Bash\\(rm -(rf|fr) "))) | length == 0' "${out}" > /dev/null \
    || fail "an rm ask rule outranks dyai-guard"
  jq -e '[.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[].command
    | select(test("exec dyai-guard claude"))] | length == 1' "${out}" > /dev/null \
    || fail "no dyai-guard PreToolUse hook on Bash"
  # Without dyai-guard on PATH, the hook asks instead of letting an rm through.
  local cmd
  cmd="$(jq -r '.hooks.PreToolUse[] | select(.matcher == "Bash") | .hooks[].command
    | select(test("dyai-guard"))' "${out}")"
  run env PATH=/usr/bin:/bin bash -c "${cmd}" <<< '{"tool_input":{"command":"rm -rf src"}}'
  assert_success
  assert_output --partial '"permissionDecision":"ask"'
}

@test "rtk leaves alone every command the sandbox runs outside it" {
  _require_chezmoi
  local out="${BATS_TEST_TMPDIR}/settings.json" cmd missing=""
  local rtk_config="${DOTFILES_DIR}/home/private_dot_config/rtk/config.toml.tmpl"
  _render_settings "${out}" || fail "render failed: $(< "${out}.err")"
  # `docker ps` rewritten to `rtk docker ps` no longer matches `docker *`
  # and would run sandboxed. git is listed in its rtk spelling instead, and
  # rtk strips a bare `sudo` before it reads its exclusions.
  # shellcheck disable=SC2312 # a bad render lists no command, which the other tests catch
  while IFS= read -r cmd; do
    rg -qF "\"${cmd}\"," "${rtk_config}" || missing+=" ${cmd}"
  done < <(jq -r '.sandbox.excludedCommands[]
    | select(startswith("git ") or startswith("rtk ") or startswith("sudo ") | not)
    | sub(" \\*$"; "")' "${out}")
  [[ -z "${missing}" ]] || fail "rtk would rewrite sandbox-excluded commands:${missing}"
  # rtk keeps the filters a repository may trust in ~/.local/share/rtk.
  jq -e '.sandbox.filesystem.allowWrite | all(startswith("~/.local/share/rtk") | not)' "${out}" > /dev/null \
    || fail "the sandbox can write rtk's trusted filters"
  rg -q 'database_path = .*/\.cache/rtk/' "${rtk_config}" || fail "rtk history is not under ~/.cache/rtk"
}
