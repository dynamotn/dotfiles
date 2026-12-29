setup() {
  load test_helper
  setup_dotfiles_test_env
  . "${DOTFILES_DIR}/scripts/lib/mozilla_profile.sh"

  MOZILLA_APP_NAME="testbird"
  MOZILLA_APP_KIND="test client"
  MOZILLA_PROCESS="testbird-process"
  MOZILLA_PROFILE_ROOT="${BATS_TEST_TMPDIR}/profiles"
  MOZILLA_TEMPLATE_ROOT="${BATS_TEST_TMPDIR}/templates"
  MOZILLA_PROFILES=(public personal enterprise-F1)
  MOZILLA_FAILED_STORES=0
  PROFILE=""
  REFRESH="false"
  mkdir -p "${MOZILLA_PROFILE_ROOT}" "${MOZILLA_TEMPLATE_ROOT}"
}

# Puts an executable of that name first on PATH, exiting with the given code
# and echoing its arguments, so a test can watch what the library calls.
function fake_command {
  local name exit_code
  dybatpho::expect_args name exit_code -- "$@"
  cat > "${HOME}/.local/bin/${name}" << EOF
#!/usr/bin/env bash
printf '${name} %s\n' "\$*"
exit ${exit_code}
EOF
  chmod +x "${HOME}/.local/bin/${name}"
}

# Writes its standard input as the `prefs.js` of the personal profile and
# leaves its path in PREFS_FILE; `output` belongs to bats, so nothing here
# hands a path back through standard output.
function write_prefs {
  local profile_dir
  profile_dir="$(mozilla_profile::profile_dir personal)"
  mkdir -p "${profile_dir}"
  PREFS_FILE="${profile_dir}/prefs.js"
  cat > "${PREFS_FILE}"
}

@test "mozilla_profile::profile_dir and mozilla_profile::prefs_template_dir follow the configured roots" {
  run mozilla_profile::profile_dir personal
  assert_success
  assert_output "${MOZILLA_PROFILE_ROOT}/personal"

  run mozilla_profile::prefs_template_dir personal
  assert_success
  assert_output "${MOZILLA_TEMPLATE_ROOT}/personal"
}

@test "mozilla_profile::selected takes every profile until one is asked for" {
  run mozilla_profile::selected personal
  assert_success

  PROFILE="personal"
  run mozilla_profile::selected personal
  assert_success
  run mozilla_profile::selected public
  assert_failure
}

@test "mozilla_profile::validate_profile accepts a known profile and lists the others" {
  run mozilla_profile::validate_profile ""
  assert_success
  run mozilla_profile::validate_profile enterprise-F1
  assert_success

  run mozilla_profile::validate_profile nosuch
  assert_failure
  assert_output --partial "'public' 'personal' 'enterprise-F1'"
}

@test "mozilla_profile::for_each_profile runs the callback on the selected profiles only" {
  function record { printf 'seen %s\n' "$1"; }

  run mozilla_profile::for_each_profile record
  assert_success
  assert_line "seen public"
  assert_line "seen personal"
  assert_line "seen enterprise-F1"

  PROFILE="personal"
  run mozilla_profile::for_each_profile record
  assert_success
  assert_line "seen personal"
  refute_line "seen public"
}

@test "mozilla_profile::extract_prefs writes the matching preferences in pattern order" {
  write_prefs << 'EOF'
user_pref("mail.account.lastKey", 3);
user_pref("privacy.userContext.extension", "x");
user_pref("mail.smtpservers", "smtp1");
EOF
  local template_file="${MOZILLA_TEMPLATE_ROOT}/03-email.js"

  run mozilla_profile::extract_prefs "${template_file}" "${PREFS_FILE}" "mail.account" "mail.smtpservers"
  assert_success
  run cat "${template_file}"
  assert_line --index 0 --partial "mail.account.lastKey"
  assert_line --index 1 --partial "mail.smtpservers"
  refute_output --partial "privacy.userContext"
}

@test "mozilla_profile::extract_prefs reads a pattern that starts with a dash" {
  # The pattern went to grep as its first operand, so one starting with `-`
  # was read as an option and nothing was ever copied.
  write_prefs << 'EOF'
user_pref("-flag.on", true);
user_pref("mail.account.lastKey", 3);
EOF
  local template_file="${MOZILLA_TEMPLATE_ROOT}/03-email.js"

  run mozilla_profile::extract_prefs "${template_file}" "${PREFS_FILE}" "-flag"
  assert_success
  run cat "${template_file}"
  assert_output 'user_pref("-flag.on", true);'
}

@test "mozilla_profile::extract_prefs keeps the template when no preference matches" {
  write_prefs << 'EOF'
user_pref("mail.account.lastKey", 3);
EOF
  local template_file="${MOZILLA_TEMPLATE_ROOT}/03-email.js"
  printf 'previous content\n' > "${template_file}"

  run mozilla_profile::extract_prefs "${template_file}" "${PREFS_FILE}" "calendar.registry"
  assert_success
  assert_output --partial "keeping ${template_file} as it is"
  assert_equal "$(cat "${template_file}")" "previous content"
}

@test "mozilla_profile::add tracks every file of a folder with chezmoi" {
  export DRY_RUN=true
  local folder="${BATS_TEST_TMPDIR}/live"
  mkdir -p "${folder}"
  touch "${folder}/addons.json" "${folder}/extensions.json"

  run mozilla_profile::add "${folder}" "addons.json" "extensions.json"
  assert_success
  assert_output --partial "chezmoi add --create ${folder}/addons.json ${folder}/extensions.json"
}

@test "mozilla_profile::store encrypts for a private profile and adds for the public one" {
  export DRY_RUN=true
  local folder="${BATS_TEST_TMPDIR}/live"
  mkdir -p "${folder}"
  touch "${folder}/cookies.sqlite" "${folder}/key4.db"

  run mozilla_profile::store personal "${folder}" "cookies.sqlite" "key4.db"
  assert_success
  assert_output --partial "chezmoi-dycrypt encrypt -i personal -f ${folder} -a create cookies.sqlite key4.db"

  run mozilla_profile::store public "${folder}" "cookies.sqlite"
  assert_success
  assert_output --partial "chezmoi add --create ${folder}/cookies.sqlite"
  refute_output --partial "chezmoi-dycrypt"
}

@test "mozilla_profile::add walks past a file the profile does not have" {
  export DRY_RUN=true
  local folder="${BATS_TEST_TMPDIR}/live"
  mkdir -p "${folder}"
  touch "${folder}/addons.json"

  run mozilla_profile::add "${folder}" "addons.json" "absent.json" "nomatch*.json"
  assert_success
  assert_output --partial "chezmoi add --create ${folder}/addons.json"
  refute_output --regexp "chezmoi add.*absent.json"
  refute_output --regexp "chezmoi add.*nomatch"
}

@test "mozilla_profile::add expands a glob itself, since chezmoi does not" {
  local folder="${BATS_TEST_TMPDIR}/live"
  mkdir -p "${folder}"
  touch "${folder}/abook.sqlite" "${folder}/abook-1.sqlite"

  DRY_RUN=true run mozilla_profile::add "${folder}" "abook*.sqlite"
  assert_success
  assert_output --partial "chezmoi add --create ${folder}/abook-1.sqlite ${folder}/abook.sqlite"
  refute_output --partial "abook*"
}

@test "mozilla_profile::add counts a folder chezmoi could not add" {
  fake_command chezmoi 1
  local folder="${BATS_TEST_TMPDIR}/live"
  mkdir -p "${folder}"
  touch "${folder}/addons.json"

  run mozilla_profile::add "${folder}" "addons.json"
  assert_success
  assert_output --partial "Cannot add 1 file(s) of ${folder}"

  mozilla_profile::add "${folder}" "addons.json"
  assert_equal "${MOZILLA_FAILED_STORES}" "1"
}

@test "mozilla_profile::store counts a folder it could not encrypt" {
  fake_command chezmoi-dycrypt 1
  local folder="${BATS_TEST_TMPDIR}/live"
  mkdir -p "${folder}"

  run mozilla_profile::store personal "${folder}" "cookies.sqlite" "key4.db"
  assert_success
  assert_output --partial "Cannot encrypt 2 file(s) of ${folder}"

  mozilla_profile::store personal "${folder}" "cookies.sqlite" || true
  assert_equal "${MOZILLA_FAILED_STORES}" "1"
}

@test "mozilla_profile::run reports the folders it could not store" {
  fake_command pgrep 1
  function _update_profile { MOZILLA_FAILED_STORES=2; }

  run mozilla_profile::run _update_profile
  assert_failure
  assert_output --partial "2 folder(s) could not be stored"
  refute_output --partial "DONE"
}

@test "mozilla_profile::store_tree hands over one call per folder" {
  export DRY_RUN=true
  local root="${BATS_TEST_TMPDIR}/storage"
  mkdir -p "${root}/one" "${root}/two"
  touch "${root}/one/a.sqlite" "${root}/one/b.sqlite" "${root}/two/c.sqlite"

  run mozilla_profile::store_tree personal "${root}"
  assert_success
  assert_output --partial "encrypt -i personal -f ${root}/one -a create a.sqlite b.sqlite"
  assert_output --partial "encrypt -i personal -f ${root}/two -a create c.sqlite"
}

@test "mozilla_profile::store_tree narrows the files with the find predicates it is given" {
  export DRY_RUN=true
  local root="${BATS_TEST_TMPDIR}/storage"
  mkdir -p "${root}/moz-extension+++abc"
  touch "${root}/moz-extension+++abc/data.sqlite" "${root}/other.sqlite"

  run mozilla_profile::store_tree personal "${root}" -path "*/moz-extension+++*"
  assert_success
  assert_output --partial "data.sqlite"
  refute_output --partial "other.sqlite"
}

@test "mozilla_profile::store_tree adds the public profile one folder at a time" {
  local root="${BATS_TEST_TMPDIR}/ImapMail"
  mkdir -p "${root}/one"
  touch "${root}/one/INBOX" "${root}/one/INBOX.msf"

  DRY_RUN=true run mozilla_profile::store_tree public "${root}"
  assert_success
  assert_output --partial "chezmoi add --create ${root}/one/INBOX ${root}/one/INBOX.msf"
  refute_output --partial "chezmoi-dycrypt"
}

@test "mozilla_profile::store_tree takes a file name of the public profile as it is, not as a glob" {
  # Gmail keeps its labels under `[Gmail].sbd`, a bracket expression to a glob.
  local root="${BATS_TEST_TMPDIR}/ImapMail"
  mkdir -p "${root}/[Gmail].sbd"
  touch "${root}/[Gmail].sbd/Sent Mail"

  DRY_RUN=true run mozilla_profile::store_tree public "${root}"
  assert_success
  # The dry run prints each argument quoted for the shell.
  assert_output --partial "chezmoi add --create $(printf '%q' "${root}/[Gmail].sbd/Sent Mail")"
}

@test "mozilla_profile::store_tree stores what it could read and counts the rest as failed" {
  export DRY_RUN=true
  local root="${BATS_TEST_TMPDIR}/storage"
  mkdir -p "${root}"
  cat > "${HOME}/.local/bin/find" << EOF
#!/usr/bin/env bash
printf '%s\\0' "${root}/a.sqlite"
exit 1
EOF
  chmod +x "${HOME}/.local/bin/find"

  mozilla_profile::store_tree personal "${root}" > "${BATS_TEST_TMPDIR}/out" 2>&1
  assert_equal "${MOZILLA_FAILED_STORES}" 1
  run cat "${BATS_TEST_TMPDIR}/out"
  assert_output --partial "Cannot read all of ${root}"
  assert_output --partial "-a create a.sqlite"
}

@test "mozilla_profile::store_tree walks past a folder that does not exist" {
  export DRY_RUN=true

  run mozilla_profile::store_tree personal "${BATS_TEST_TMPDIR}/absent"
  assert_success
  refute_output --partial "chezmoi-dycrypt"
}

@test "mozilla_profile::refresh_profile stops when the dotfiles cannot be laid down again" {
  fake_command chezmoi 1
  local profile_dir
  profile_dir="$(mozilla_profile::profile_dir personal)"
  mkdir -p "${profile_dir}"
  touch "${profile_dir}/places.sqlite"

  run mozilla_profile::refresh_profile personal
  assert_failure
  assert_output --partial "its live data is kept"
  assert_exists "${profile_dir}/places.sqlite"
  assert_not_exists "${profile_dir}.old"

  fake_command chezmoi 0
  run mozilla_profile::refresh_profile personal
  assert_success
  assert_not_exists "${profile_dir}/places.sqlite"
  assert_not_exists "${profile_dir}.old"

  # The only copy of an interrupted refresh is never thrown away.
  mkdir -p "${profile_dir}.old"
  run mozilla_profile::refresh_profile personal
  assert_failure
  assert_exists "${profile_dir}.old"
}

@test "mozilla_profile::run refuses to touch the data while the application is running" {
  fake_command pgrep 0

  run mozilla_profile::run _never_called
  assert_failure
  assert_output --partial "testbird is running"
}

@test "mozilla_profile::run stops when pgrep cannot tell whether the application runs" {
  fake_command pgrep 3

  run mozilla_profile::run _never_called
  assert_failure
  assert_output --partial "Cannot tell whether testbird is running"
}

@test "mozilla_profile::run updates the dotfiles, or refreshes the live data" {
  fake_command pgrep 1
  function _update_profile { printf 'updated %s\n' "$1"; }

  run mozilla_profile::run _update_profile
  assert_success
  assert_output --partial "updated personal"

  REFRESH="true"
  fake_command chezmoi 0
  run mozilla_profile::run _update_profile
  assert_success
  assert_output --partial "chezmoi apply ${MOZILLA_PROFILE_ROOT}/personal --force"
  refute_output --partial "updated personal"
}
