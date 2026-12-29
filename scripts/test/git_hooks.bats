setup() {
  load test_helper
  setup_dotfiles_test_env

  HOOK="${BATS_TEST_TMPDIR}/pre-commit"
  render_template \
    "home/private_dot_config/git/scripts/executable_conflict_markers.sh.tmpl" "${HOOK}"

  REPO="${BATS_TEST_TMPDIR}/repo"
  dybatpho::ensure_dir "${REPO}" > /dev/null
  git -C "${REPO}" init -q
  git -C "${REPO}" config user.name "Test"
  git -C "${REPO}" config user.email "test@example.com"
  printf 'seed\n' > "${REPO}/seed.txt"
  git -C "${REPO}" add seed.txt
  git -C "${REPO}" commit -q -m "seed"

  # The markers are assembled at run time so that no line of this file starts
  # with one, which would make the repository's own hook reject its test.
  OPEN="$(printf '<%.0s' {1..7})"
  BASE="$(printf '|%.0s' {1..7})"
  SPLIT="$(printf '=%.0s' {1..7})"
  CLOSE="$(printf '>%.0s' {1..7})"

  cd "${REPO}" || return 1
}

function stage {
  local path
  dybatpho::expect_args path -- "$@"
  cat > "${REPO}/${path}"
  git -C "${REPO}" add -- "${path}"
}

@test "pre-commit rejects staged content holding conflict markers" {
  stage "merged.txt" << EOF
ours
${OPEN} HEAD
mine
${SPLIT}
theirs
${CLOSE} other
EOF

  run bash "${HOOK}"
  assert_failure
  assert_output --partial "merged.txt:2"
  assert_output --partial "merged.txt:6"
  assert_output --partial "Resolve the conflict markers before committing"
}

@test "pre-commit rejects the diff3 base marker" {
  stage "merged.txt" << EOF
${OPEN} ours
mine
${BASE} base
common
${SPLIT}
theirs
${CLOSE} theirs
EOF

  run bash "${HOOK}"
  assert_failure
  assert_output --partial "merged.txt:3"
}

@test "pre-commit accepts the commit that resolves a conflict" {
  stage "merged.txt" << EOF
ours
${OPEN} HEAD
mine
${SPLIT}
theirs
${CLOSE} other
EOF
  git -C "${REPO}" commit -q -m "conflicted"

  stage "merged.txt" << EOF
ours
mine
EOF

  run bash "${HOOK}"
  assert_success
}

@test "pre-commit accepts a Setext heading and other divider lines" {
  stage "README.md" << EOF
Title
${SPLIT}

body
EOF

  run bash "${HOOK}"
  assert_success
}

@test "pre-commit skips a file that opts out with a gitattribute" {
  printf 'fixture.txt conflict-markers=allowed\n' > "${REPO}/.gitattributes"
  git -C "${REPO}" add .gitattributes
  stage "fixture.txt" << EOF
${OPEN} HEAD
${SPLIT}
${CLOSE} other
EOF

  run bash "${HOOK}"
  assert_success
}

@test "pre-commit skips binary content and deleted files" {
  printf '\x00\x01%s HEAD\x00' "${OPEN}" > "${REPO}/blob.bin"
  git -C "${REPO}" add blob.bin
  git -C "${REPO}" rm -q seed.txt

  run bash "${HOOK}"
  assert_success
}

@test "pre-commit accepts a path whose name holds glob characters" {
  stage 'we[i]rd*.txt' << EOF
clean
EOF

  run bash "${HOOK}"
  assert_success
}

@test "pre-commit accepts an empty index" {
  run bash "${HOOK}"
  assert_success
}

@test "pre-commit accepts an edit elsewhere in a file that already held markers" {
  printf '%s HEAD\nmine\n%s other\n' "${OPEN}" "${CLOSE}" | stage "doc.txt"
  git -C "${REPO}" commit -q -m "doc"
  git -C "${REPO}" mv doc.txt 'moved [1].txt'
  run bash "${HOOK}"
  assert_success
  git -C "${REPO}" mv 'moved [1].txt' doc.txt
  printf 'title\n%s HEAD\nmine\n%s other\n' "${OPEN}" "${CLOSE}" | stage "doc.txt"
  run bash "${HOOK}"
  assert_success

  printf 'title\n%s HEAD\nmine\n%s other\n%s new\n' "${OPEN}" "${CLOSE}" "${OPEN}" | stage "doc.txt"
  run bash "${HOOK}"
  assert_failure
  assert_output --partial "doc.txt:5"
  refute_output --partial "doc.txt:2"
}

@test "pre-commit accepts markers a merge brings from the other branch, not new ones" {
  git -C "${REPO}" checkout -q -b other
  printf '%s HEAD\nmine\n%s other\n' "${OPEN}" "${CLOSE}" | stage "doc.txt"
  git -C "${REPO}" commit -q -m "doc"
  git -C "${REPO}" checkout -q -
  printf 'x\n' | stage "x.txt"
  git -C "${REPO}" commit -q -m "x"
  git -C "${REPO}" merge -q --no-commit --no-ff other
  run bash "${HOOK}"
  assert_success

  printf '%s HEAD\n' "${OPEN}" | stage "x.txt"
  run bash "${HOOK}"
  assert_failure
  assert_output --partial "x.txt:1"
  refute_output --partial "doc.txt"
}

@test "pre-commit follows the conflict-marker-size of a file" {
  printf '*.rst conflict-marker-size=10\n' | stage ".gitattributes"
  printf '%s seven\n' "${OPEN}" | stage "a.rst"
  run bash "${HOOK}"
  assert_success
  printf '%s<<< ten\n' "${OPEN}" | stage "a.rst"
  run bash "${HOOK}"
  assert_failure
  assert_output --partial "a.rst:1"
}

@test "pre-commit names the lines of a file with an odd name, in the first commit too" {
  git init -q "${BATS_TEST_TMPDIR}/fresh"
  cd "${BATS_TEST_TMPDIR}/fresh" || return 1
  printf '%s HEAD\n' "${OPEN}" > 'a "b":2: [é].txt'
  git add -A
  run bash "${HOOK}"
  assert_failure
  assert_output --partial 'a "b":2: [é].txt:1'
}

@test "pre-commit finds the markers with colors forced on" {
  git -C "${REPO}" config color.ui always
  printf '%s HEAD\n' "${OPEN}" | stage "a.txt"
  run bash "${HOOK}"
  assert_failure
  assert_output --partial "a.txt:1"
}
