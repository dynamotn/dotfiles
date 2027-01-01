-- A window shared on its own turns red. No window rule matches one, so tag it
-- while the share lasts.
local color = require("hyprland.color")

-- The type of `screenshare.state` for a window; 1 is a monitor, 3 a region.
local WINDOW = 2
-- Addresses of the windows tagged for each shared title
local shared = {}

hl.window_rule({
  match = { tag = "shared" },
  border_color = color.red .. " " .. color.maroon,
  -- A lone tiled window has no border otherwise (smart gaps, in rule.lua)
  border_size = 2,
  decorate = true,
})

local function tag(address, sign)
  local selector = "address:" .. address
  if hl.get_window(selector) then
    hl.dispatch(hl.dsp.window.tag({ window = selector, tag = sign .. "shared" }))
  end
end

-- shortcut: the event names a window by its title alone, so windows of one
-- title turn red together; use an address once Hyprland sends it.
hl.on("screenshare.state", function(active, type, name)
  if type ~= WINDOW then
    return
  end
  if active then
    shared[name] = {}
    for _, window in ipairs(hl.get_windows()) do
      if window.title == name then
        table.insert(shared[name], window.address)
        tag(window.address, "+")
      end
    end
  elseif shared[name] then
    for _, address in ipairs(shared[name]) do
      tag(address, "-")
    end
    shared[name] = nil
  else
    -- The title changed during the share, or the config was reloaded.
    for _, window in ipairs(hl.get_windows()) do
      tag(window.address, "-")
    end
    shared = {}
  end
end)
