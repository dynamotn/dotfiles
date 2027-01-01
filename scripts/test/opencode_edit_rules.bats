# dyshellint disable=SC2154 DOTFILES_DIR and BATS_TEST_TMPDIR come from bats and test_helper
setup() {
  load test_helper
  setup_dotfiles_test_env
  command -v bun &> /dev/null || skip "bun not found"
  HOME="$(cd -- "${HOME}" && pwd -P)"
  mkdir -p "${HOME}/.ssh" "${HOME}/dots/scripts/lib" "${HOME}/.config/app"
  ln -s dots "${HOME}/link"
  # The matcher is opencode's own (1.14.19): the whole path, `*` any characters, the last rule wins.
  cat > "${BATS_TEST_TMPDIR}/run.mjs" << SCRIPT
import { relative } from "node:path";
import { DyaiEditRules } from "${DOTFILES_DIR}/home/private_dot_config/opencode/plugins/dyai-edit-rules.js";
const [root, worktree, file] = process.argv.slice(2);
const config = { permission: { edit: {
  "*": process.env.DEFAULT ?? "allow", "~/own/*": "allow",
  [root + "/scripts/lib/*"]: "ask", [root + "/scripts/*.sh"]: "ask",
  "*.env": "deny", "~/.ssh/*": "deny", "~/.config/app/*.key": "deny" } } };
await (await DyaiEditRules({ worktree })).config(config);
const match = (path, rule) => new RegExp("^" + rule.replace(/[.+^\${}()|[\]\\\\]/g, "\\\\\$&")
  .replace(/\*/g, ".*").replace(/\?/g, ".") + "\$", "s").test(path);
console.log(Object.entries(config.permission.edit).findLast(([rule]) => match(relative(worktree, file), rule))[1]);
SCRIPT
}

# Expect the verdict $1 on the file $3, edited by opencode running in the repository $2.
function _verdict {
  run bun "${BATS_TEST_TMPDIR}/run.mjs" "${ROOT:-"~/dots"}" "$2" "$3"
  assert_output "$1"
}

@test "a rule on the home directory holds from any repository" {
  _verdict deny "${HOME}/a/b" "${HOME}/.ssh/config"
  _verdict deny "${HOME}" "${HOME}/.ssh/config"
  _verdict deny / "${HOME}/.ssh/config"
  # A repository that shares a parent folder with the rule's.
  _verdict deny "${HOME}/.config/fish" "${HOME}/.config/app/a.key"
  _verdict ask "${HOME}/a/b" "${HOME}/dots/scripts/lib/a.sh"
}

@test "a rule holds inside its own folder, and a later deny still wins" {
  _verdict ask "${HOME}/dots" "${HOME}/dots/scripts/lib/a.sh"
  _verdict ask "${HOME}/dots" "${HOME}/dots/scripts/test.sh"
  _verdict deny "${HOME}/dots" "${HOME}/dots/scripts/lib/.env"
  # A submodule in the folder is a repository of its own.
  _verdict ask "${HOME}/dots/scripts/lib/sub" "${HOME}/dots/scripts/lib/sub/a.py"
  _verdict deny "${HOME}/dots/scripts/lib/sub" "${HOME}/dots/scripts/lib/sub/.env"
}

@test "a rule leaves the worktrees and other files of a repository alone" {
  _verdict allow "${HOME}/dots" "${HOME}/dots/docs/a.md"
  _verdict allow "${HOME}/dots/.worktrees/x" "${HOME}/dots/.worktrees/x/scripts/lib/a.sh"
  _verdict ask "${HOME}/dots/.worktrees/x" "${HOME}/dots/scripts/lib/a.sh"
  _verdict allow "${HOME}/dots/scripts/lib/sub/.worktrees/x" "${HOME}/dots/scripts/lib/sub/.worktrees/x/a.py"
  _verdict ask "${HOME}/dots/scripts/lib/sub/.worktrees/x" "${HOME}/dots/scripts/lib/sub/a.py"
  _verdict allow "${HOME}/a/b" "${HOME}/a/b/.ssh/known"
}

@test "a rule on a link covers the folder it leads to" {
  # dyshellint disable=SC2088 the plugin expands the tilde
  local ROOT="~/link"
  _verdict ask "${HOME}/dots" "${HOME}/dots/scripts/lib/a.sh"
  _verdict ask "${HOME}/a/b" "${HOME}/link/scripts/lib/a.sh"
}

@test "an allow on a folder never opens the files outside the repository" {
  export DEFAULT=ask
  _verdict ask "${HOME}/own" "${HOME}/a/b"
  _verdict ask "${HOME}/own/repo" "${HOME}/a/b"
}
