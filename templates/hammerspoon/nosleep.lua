-- mac-nosleep: F6 toggle + menu bar status/menu
-- Installed by https://github.com/nixdivemask/mac-nosleep install.sh

local nosleep = os.getenv("HOME") .. "/bin/nosleep"
local logPath = os.getenv("HOME") .. "/.config/nosleep/nosleep.log"

local ICON_ON = "◉"
local ICON_OFF = "○"

local menubar = hs.menubar.new()
local nosleepOn = false
local status = {}

local function parseStatus(stdout)
  local parsed = {}
  for line in stdout:gmatch("[^\r\n]+") do
    local key, value = line:match("^([^:]+):%s*(.*)$")
    if key and value then
      parsed[key] = value
    end
  end
  return parsed
end

local function runNosleep(args, callback)
  hs.task.new("/bin/bash", function(exitCode, stdout, stderr)
    if callback then
      callback(exitCode, stdout, stderr)
    end
  end, { "-lc", nosleep .. " " .. args }):start()
end

local function setMenubarState()
  if not menubar then
    return
  end
  if nosleepOn then
    menubar:setTitle(ICON_ON)
    menubar:setTooltip("NoSleep: ON (F6 to toggle)")
  else
    menubar:setTitle(ICON_OFF)
    menubar:setTooltip("NoSleep: OFF (F6 to toggle)")
  end
  menubar:setMenu(buildMenu)
end

function refreshMenubar()
  runNosleep("status", function(exitCode, stdout, stderr)
    if exitCode == 0 then
      status = parseStatus(stdout)
      nosleepOn = status["NoSleep"] == "ON"
    end
    setMenubarState()
  end)
end

local function toggleNoSleep()
  runNosleep("toggle", function()
    refreshMenubar()
  end)
end

local function turnOff()
  runNosleep("off", function()
    refreshMenubar()
  end)
end

local function turnOn()
  runNosleep("on", function()
    refreshMenubar()
  end)
end

local function turnOnForOneHour()
  runNosleep("on --for 1h", function()
    refreshMenubar()
  end)
end

local function turnOnUntilMorning()
  runNosleep("on --until 08:00", function()
    refreshMenubar()
  end)
end

local function runDoctor()
  runNosleep("doctor", function(exitCode, stdout, stderr)
    hs.alert.show(stdout ~= "" and stdout or stderr)
  end)
end

local function openLogs()
  hs.execute('/usr/bin/open "' .. logPath .. '"')
end

function buildMenu()
  return {
    { title = "NoSleep: " .. (status["NoSleep"] or "Unknown"), disabled = true },
    { title = "Lid: " .. (status["Lid"] or "unknown"), disabled = true },
    { title = "Power: " .. (status["Power"] or "unknown"), disabled = true },
    { title = "Battery: " .. (status["Battery"] or "unknown"), disabled = true },
    { title = "Watcher: " .. (status["Watcher"] or "unknown"), disabled = true },
    { title = "Fan: " .. (status["Fan state"] or "unknown"), disabled = true },
    { title = "-" },
    { title = nosleepOn and "Turn Off" or "Turn On", fn = nosleepOn and turnOff or turnOn },
    { title = "Turn On for 1 Hour", fn = turnOnForOneHour },
    { title = "Turn On Until Morning", fn = turnOnUntilMorning },
    { title = "Run Doctor", fn = runDoctor },
    { title = "Open Logs", fn = openLogs },
    { title = "-" },
    { title = "Toggle (F6)", fn = toggleNoSleep },
    { title = "Refresh", fn = refreshMenubar },
  }
end

if menubar then
  menubar:setMenu(buildMenu)
  refreshMenubar()
  hs.timer.doEvery(10, refreshMenubar)
end

hs.hotkey.bind({}, "f6", toggleNoSleep)
