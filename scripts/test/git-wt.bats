# dyshellint disable=SC2154 DOTFILES_DIR and BATS_TEST_TMPDIR come from bats and test_helper
setup() {
  load test_helper
  setup_dotfiles_test_env
  install -m 0755 "${DOTFILES_DIR}/home/dot_local/bin/executable_git-wt" "${HOME}/.local/bin/git-wt"
  export PATH="${HOME}/.local/bin:${PATH}"
  REPO="${BATS_TEST_TMPDIR}/repo"
  git init -q -b main "${REPO}"
  git -C "${REPO}" -c user.name=tester -c user.email=tester@example.com \
    commit -q --allow-empty -m init
}

@test "git wt adds the worktree under .worktrees of the main checkout" {
  run git -C "${REPO}" wt feat/one
  assert_success
  assert [ -d "${REPO}/.worktrees/feat-one" ]
  # From inside a worktree, the next one is still a sibling, not nested.
  run git -C "${REPO}/.worktrees/feat-one" wt two
  assert_success
  assert [ -d "${REPO}/.worktrees/two" ]
}

@test "git wt is not taken over by the alias of a repository" {
  git -C "${REPO}" config alias.wt "!touch '${BATS_TEST_TMPDIR}/hijacked'"
  run git -C "${REPO}" wt safe < /dev/null
  assert_success
  refute [ -e "${BATS_TEST_TMPDIR}/hijacked" ]
  assert [ -d "${REPO}/.worktrees/safe" ]
}

# Fails when a program the repository names has run.
function _refute_ran {
  refute [ -e "${BATS_TEST_TMPDIR}/ran" ]
}

@test "git wt runs no hook of the repository" {
  mkdir -p "${REPO}/.git/hooks"
  printf '#!/bin/sh\ntouch "%s"\n' "${BATS_TEST_TMPDIR}/ran" > "${REPO}/.git/hooks/post-checkout"
  chmod +x "${REPO}/.git/hooks/post-checkout"
  run git -C "${REPO}" wt one < /dev/null
  assert_success
  _refute_ran
}

@test "git wt stops at a setting of the repository that can run a program" {
  local key
  for key in filter.x.smudge filter.x.process core.fsmonitor hook.x.command submodule.x.update include.path; do
    git -C "${REPO}" config "${key}" "touch '${BATS_TEST_TMPDIR}/ran'"
    run git -C "${REPO}" wt "by-${key}" < /dev/null
    assert_failure
    assert_output --partial " ${key}"
    git -C "${REPO}" config --unset "${key}"
  done
  # It can move the refs, and the links in them, out of the repository.
  git -C "${REPO}" config core.repositoryFormatVersion 1
  git -C "${REPO}" config extensions.refStorage files
  run git -C "${REPO}" wt by-storage < /dev/null
  assert_failure
  assert_output --partial " extensions.refstorage"
  git -C "${REPO}" config --unset extensions.refStorage
  # A setting of one worktree counts as well.
  git -C "${REPO}" config extensions.worktreeConfig true
  git -C "${REPO}" config --worktree core.fsmonitor "touch '${BATS_TEST_TMPDIR}/ran'"
  run git -C "${REPO}" wt by-worktree < /dev/null
  assert_failure
  _refute_ran
  refute [ -e "${REPO}/.worktrees" ]
}

@test "git wt stops when the worktree would land outside the checkout it runs in" {
  mkdir "${BATS_TEST_TMPDIR}/project"
  printf 'gitdir: %s\n' "${REPO}/.git" > "${BATS_TEST_TMPDIR}/project/.git"
  run git -C "${BATS_TEST_TMPDIR}/project" wt one < /dev/null
  assert_failure
  assert_output --partial " checkout:"

  mkdir "${BATS_TEST_TMPDIR}/elsewhere"
  ln -s "${BATS_TEST_TMPDIR}/elsewhere" "${REPO}/.worktrees"
  run git -C "${REPO}" wt two < /dev/null
  assert_failure
  assert_output --partial " link:"
  refute [ -e "${BATS_TEST_TMPDIR}/elsewhere/two" ]
}

@test "git wt does not write through a link planted in the repository" {
  local victim="${BATS_TEST_TMPDIR}/victim"
  mkdir -p "${victim}" "${REPO}/.worktrees" "${REPO}/.git/logs/refs/heads"
  ln -s "${victim}" "${REPO}/.worktrees/one"
  run git -C "${REPO}" wt one < /dev/null
  assert_failure
  assert_output --partial " exists:"

  printf 'mine\n' > "${victim}/rc"
  ln -s "${victim}/rc" "${REPO}/.git/logs/refs/heads/modules"
  run git -C "${REPO}" wt modules < /dev/null
  assert_failure
  assert_output --partial " link:"
  rm "${REPO}/.git/logs/refs/heads/modules"
  # Named as the submodules of a worktree are.
  mkdir -p "${REPO}/.git/logs/refs/heads/worktrees/x"
  ln -s "${victim}/rc" "${REPO}/.git/logs/refs/heads/worktrees/x/modules"
  run git -C "${REPO}" wt worktrees/x/modules < /dev/null
  assert_failure
  assert_output --partial " link:"
  run cat "${victim}/rc"
  assert_output "mine"
}

@test "git wt stops when core.worktree leads to another repository" {
  mkdir -p "${REPO}/inner"
  git init -q "${BATS_TEST_TMPDIR}/decoy"
  git -C "${BATS_TEST_TMPDIR}/decoy" config core.worktree "${REPO}"
  printf 'gitdir: %s\n' "${BATS_TEST_TMPDIR}/decoy/.git" > "${REPO}/inner/.git"
  run git -C "${REPO}/inner" wt one < /dev/null
  assert_failure
  assert_output --partial " git-dir:"
  refute [ -e "${REPO}/.worktrees" ]
}

@test "git wt prints no control character a repository put in a name" {
  git -C "${REPO}" config $'filter.a\e[2Kb.smudge' cat
  run git -C "${REPO}" wt one < /dev/null
  assert_failure
  assert_output --partial "filter.a?[2Kb.smudge"
  refute_output --partial $'\e'
}

@test "git wt works in a submodule" {
  git init -q -b main "${BATS_TEST_TMPDIR}/lib"
  git -C "${BATS_TEST_TMPDIR}/lib" -c user.name=tester -c user.email=tester@example.com \
    commit -q --allow-empty -m init
  git -C "${REPO}" -c protocol.file.allow=always submodule add -q "${BATS_TEST_TMPDIR}/lib" lib
  run git -C "${REPO}/lib" wt one < /dev/null
  assert_success
  assert [ -d "${REPO}/lib/.worktrees/one" ]
}
