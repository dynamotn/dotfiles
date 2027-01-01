# dyshellint disable=SC2154 DOTFILES_DIR and BATS_TEST_TMPDIR come from bats and test_helper
setup() {
  load test_helper
  setup_dotfiles_test_env
  HYPR="${DOTFILES_DIR}/home/private_dot_config/hypr"
}

# Run the Lua lines $1 after the module, with a stub of Hyprland's API around it.
function _hypr {
  command -v lua &> /dev/null || skip "lua not found"
  cat > "${BATS_TEST_TMPDIR}/run.lua" << LUA
package.preload["hyprland.color"] = function() return { red = "red", maroon = "maroon" } end
windows = { { address = "0x1", title = "Mail" }, { address = "0x2", title = "Chat" } }
local tags = {}
hl = {
  window_rule = function() end,
  get_windows = function() return windows end,
  get_window = function(selector)
    for _, w in ipairs(windows) do if "address:" .. w.address == selector then return w end end
  end,
  on = function(_, callback) share = callback end,
  dsp = { window = { tag = function(t) return t end } },
  dispatch = function(t) tags[t.window:sub(9)] = t.tag:sub(1, 1) == "+" or nil end,
}
function show()
  print((tags["0x1"] and "mail" or "-") .. " " .. (tags["0x2"] and "chat" or "-"))
end
dofile("${HYPR}/hyprland/screenshare.lua")
$1
LUA
  run lua "${BATS_TEST_TMPDIR}/run.lua"
  assert_success
}

@test "Hyprland marks the shared window for as long as it is shared" {
  _hypr 'share(true, 2, "Mail") show() share(false, 2, "Mail") show()'
  assert_output $'mail -\n- -'
}

@test "Hyprland marks no window for a shared monitor or region" {
  _hypr 'share(true, 1, "Mail") share(true, 3, "Mail") show()'
  assert_output "- -"
}

@test "Hyprland drops the mark when the title changed or the window closed meanwhile" {
  _hypr 'share(true, 2, "Mail") windows[1].title = "Inbox" share(false, 2, "Inbox") show()'
  assert_output "- -"
  _hypr 'share(true, 2, "Chat") windows[2] = nil share(false, 2, "Chat")'
}

@test "both window managers keep noctalia's notifications out of a screen share" {
  run grep -A1 -F 'match namespace="^noctalia-notification$"' "${HYPR}/../niri/niri/core.kdl.tmpl"
  assert_output --partial 'block-out-from "screencast"'
  run grep -F 'no_screen_share = true' "${HYPR}/hyprland/rule.lua.tmpl"
  assert_output --partial '^noctalia-notification$'
  run grep -F 'require("hyprland.screenshare")' "${HYPR}/hyprland.lua"
  assert_success
}
