-- MonClip: warns a hunter when a shot, movement or range delayed the next Auto Shot.
-- WoW 1.12 / Lua 5.0. Uses SuperWoW (UNIT_CASTEVENT) when present, otherwise Quiver's Auto Shot timer.

local AUTO_SHOT_ID = 75
local RANGE_LABEL = "Range / LoS"   -- out of range and line of sight are one cause
local WINDUP = 0.5 -- standing "aim" time at the end of every Auto Shot cycle

-- Only these spells can be blamed for a clip (English client).
local SHOTS = {
  ["Aimed Shot"] = true, ["Multi-Shot"] = true, ["Steady Shot"] = true,
  ["Arcane Shot"] = true, ["Concussive Shot"] = true, ["Scatter Shot"] = true,
  ["Serpent Sting"] = true, ["Scorpid Sting"] = true, ["Viper Sting"] = true,
  ["Wyvern Sting"] = true, ["Tranquilizing Shot"] = true, ["Distracting Shot"] = true,
  ["Baited Shot"] = true,
}

local DEFAULTS = { min = 0.1, chat = false, sound = false, movement = true, range = true, x = 0, y = 150 }

local playerGUID
local lastShot   -- time of the last Auto Shot, nil when there is nothing to compare with
local interval   -- ranged weapon speed at that shot
local cast       -- latest shot spell: { id, name, start, finish }
local movedFor, rangeFor = 0, 0 -- seconds spent moving / out of range while a shot was due
local posX, posY, posZ
local shotSlot   -- action bar slot holding Auto Shot, for the range check
local lastErr    -- latest error text that explains a stop: { kind, label, t }
local stopAt     -- when Auto Shot stopped by itself (STOP_AUTOREPEAT_SPELL) and nothing decided yet
local stopCause  -- { kind, label } when that stop came with a line of sight / range / facing error
local debugOn = false
local unlocked = false
local mode       -- "superwow", "quiver" or nil (nothing to track with)
local quiverWas = false -- was Quiver's reload running at the last look

local function say(text)
  DEFAULT_CHAT_FRAME:AddMessage("|cff66ccffMonClip|r: " .. text)
end

-- On-screen message ---------------------------------------------------------

local frame = CreateFrame("Frame", "MonClipFrame", UIParent)
frame:SetWidth(320)
frame:SetHeight(60)
frame:SetFrameStrata("HIGH")
frame:SetMovable(true)
frame:RegisterForDrag("LeftButton")
frame:Hide()

local bg = frame:CreateTexture(nil, "BACKGROUND")
bg:SetAllPoints(frame)
bg:SetTexture(0, 0, 0, 0.5)
bg:Hide()

local label = frame:CreateFontString(nil, "OVERLAY")
label:SetFont("Fonts\\FRIZQT__.TTF", 24, "OUTLINE")
label:SetPoint("CENTER", frame, "CENTER", 0, 0)
label:SetTextColor(1, 0.25, 0.2)

local hideAt = 0

local function place()
  frame:ClearAllPoints()
  frame:SetPoint("CENTER", UIParent, "CENTER", MonClipDB.x, MonClipDB.y)
end

local function show(text)
  label:SetText(text)
  hideAt = GetTime() + 1.5
  frame:SetAlpha(1)
  frame:Show()
end

frame:SetScript("OnUpdate", function()
  if unlocked then return end
  local left = hideAt - GetTime()
  if left <= 0 then
    frame:Hide()
  elseif left < 0.5 then
    frame:SetAlpha(left / 0.5)
  end
end)

frame:SetScript("OnDragStart", function() this:StartMoving() end)
frame:SetScript("OnDragStop", function()
  this:StopMovingOrSizing()
  local fx, fy = this:GetCenter()
  local ux, uy = UIParent:GetCenter()
  MonClipDB.x, MonClipDB.y = fx - ux, fy - uy
  place()
end)

local function setUnlocked(value)
  unlocked = value
  frame:EnableMouse(value)
  if value then
    bg:Show()
    label:SetText("MonClip - drag me")
    frame:SetAlpha(1)
    frame:Show()
  else
    bg:Hide()
    frame:Hide()
  end
end

local function warn(lines)
  if not unlocked then show(table.concat(lines, "\n")) end
  if MonClipDB.chat then
    for i = 1, table.getn(lines) do say(lines[i]) end
  end
  if MonClipDB.sound then PlaySound("igQuestFailed") end
end

-- Quiver's shot detection is less exact than SuperWoW's: smaller delays are noise
local QUIVER_FLOOR = 0.05

-- hands every delay to MonTalKombat (if installed) for its fight data; cause: spell, range, move or other
local function report(name, delay, cause)
  if mode == "quiver" and delay and delay < QUIVER_FLOOR then return end
  if delay and delay >= 0.02 and MonTalKombat and MonTalKombat.Compare and MonTalKombat.Compare.ClipEvent then
    MonTalKombat.Compare.ClipEvent(name, delay, cause)
  end
end

-- one call per late Auto Shot: the whole time lost since the previous one, whatever the causes were
local function reportShot(total, causes)
  if mode == "quiver" and total < QUIVER_FLOOR then return end
  if MonTalKombat and MonTalKombat.Compare and MonTalKombat.Compare.ClipShot then
    MonTalKombat.Compare.ClipShot(total, causes)
  end
end

local function line(word, cause, delay)
  return string.format("%s  %s  +%.2fs", word, cause, delay)
end

-- Detection -----------------------------------------------------------------

-- error messages that stop Auto Shot or keep it from firing
local function classify(text)
  local t = string.lower(text or "")
  if string.find(t, "line of sight", 1, true) or string.find(t, "can't see", 1, true) or string.find(t, "cannot see", 1, true) then
    return { "range", RANGE_LABEL }
  elseif string.find(t, "out of range", 1, true) or string.find(t, "too far", 1, true) or string.find(t, "too close", 1, true) then
    return { "range", RANGE_LABEL }
  elseif string.find(t, "in front of you", 1, true) or string.find(t, "facing", 1, true) then
    return { "facing", "Facing" }
  elseif string.find(t, "interrupted", 1, true) then
    return { "interrupted", "Interrupted" }   -- the game's text for a stop out of range; decided below
  end
  return nil
end

-- "Interrupted" is all the game says for a stop out of range and for a broken line of sight alike,
-- so both are one cause
local function resolve(c)
  if c[1] ~= "interrupted" then return c end
  return { "range", RANGE_LABEL }
end

local function position()
  if UnitPosition then return UnitPosition("player") end
  local x, y = GetPlayerMapPosition("player")
  return x, y, 0
end

local function findShotSlot()
  if shotSlot and IsAutoRepeatAction(shotSlot) then return end
  for slot = 1, 120 do
    if IsAutoRepeatAction(slot) then
      shotSlot = slot
      return
    end
  end
end

-- Runs every frame: notes why a shot that is due is not leaving.
local function watch(elapsed)
  local x, y, z = position()
  local moved = posX and (x ~= posX or y ~= posY or z ~= posZ)
  posX, posY, posZ = x, y, z
  local now = GetTime()
  if stopAt and not stopCause and now > stopAt + 0.6 then
    -- stopped without an error that explains it (toggled off, target died ...): start afresh
    lastShot, cast = nil, nil
    movedFor, rangeFor = 0, 0
    stopAt = nil
  end
  if lastShot and now - (lastShot + interval) > 15 then
    -- nothing for a long time, the fight is over
    lastShot, cast, stopAt, stopCause = nil, nil, nil, nil
    movedFor, rangeFor = 0, 0
  end
  if not lastShot or now < lastShot + interval - WINDUP then return end
  if shotSlot and IsActionInRange(shotSlot) == 0 then
    rangeFor = rangeFor + elapsed
  elseif moved then
    movedFor = movedFor + elapsed
  end
end

local function onAutoShot(t)
  local now = t or GetTime()
  findShotSlot()
  if lastShot then
    local late = now - (lastShot + interval)
    local lines = {}
    local causes = {}
    local spellDelay = 0
    if cast then
      -- The most this spell can have cost: it ends, then the windup runs again.
      local blame = (cast.finish or now) + WINDUP - (lastShot + interval)
      spellDelay = math.max(0, math.min(late, blame))
      report(cast.name, spellDelay, "spell")
      if spellDelay >= 0.02 then table.insert(causes, cast.name) end
      if spellDelay >= MonClipDB.min then
        table.insert(lines, line("CLIPPED!", cast.name, spellDelay))
      end
    end
    -- Whatever the spell does not explain goes to range or movement, if seen.
    local rest = late - spellDelay
    local forced = stopCause
    stopCause, stopAt = nil, nil
    if forced and rest >= 0.02 then
      -- Auto Shot stopped on its own (line of sight, range, facing) and was started again
      report(forced[2], rest, forced[1])
      table.insert(causes, forced[2])
      if rest >= MonClipDB.min and (forced[1] ~= "range" or MonClipDB.range) then
        table.insert(lines, line("DELAYED", forced[2], rest))
      end
    elseif rest >= 0.02 then
      if rangeFor > 0 and rangeFor >= movedFor then report(RANGE_LABEL, rest, "range"); table.insert(causes, RANGE_LABEL)
      elseif movedFor > 0 then report("Movement", rest, "move"); table.insert(causes, "Movement")
      else
        -- without a map position (dungeons, raids; Quiver mode) movement cannot be told apart from the unknown
        local label = "Unknown"
        if mode == "quiver" then
          local mx, my = GetPlayerMapPosition("player")
          if mx == 0 and my == 0 then label = "Movement / unknown" end
        end
        report(label, rest, "other"); table.insert(causes, label)
      end
    end
    if late >= MonClipDB.min and table.getn(causes) > 0 then reportShot(late, causes) end
    if not forced and rest >= MonClipDB.min then
      if rangeFor > 0 and rangeFor >= movedFor then
        if MonClipDB.range then table.insert(lines, line("DELAYED", RANGE_LABEL, rest)) end
      elseif movedFor > 0 then
        if MonClipDB.movement then table.insert(lines, line("DELAYED", "Movement", rest)) end
      end
    end
    if debugOn then
      say(string.format("auto: late %.2f, spell %.2f, moving %.2f, out of range %.2f",
        late, spellDelay, movedFor, rangeFor))
    end
    if table.getn(lines) > 0 then warn(lines) end
  end
  lastShot = now
  interval = UnitRangedDamage("player")
  movedFor, rangeFor = 0, 0
  -- A cast still running when this shot left counts against the next one.
  if cast and cast.finish then cast = nil end
end

local function onCastEvent(casterGUID, kind, spellID, duration)
  if not playerGUID then
    local _, guid = UnitExists("player")
    playerGUID = guid
  end
  if casterGUID ~= playerGUID then return end

  if spellID == AUTO_SHOT_ID then
    if kind == "CAST" then onAutoShot() end
    return
  end

  local name = SpellInfo(spellID)
  if debugOn then
    say(string.format("%s %s (%s) %s", kind, name or "?", spellID, duration or 0))
  end
  if not name or not SHOTS[name] then return end

  local now = GetTime()
  if kind == "START" then
    cast = { id = spellID, name = name, start = now }
  elseif kind == "CAST" then
    if cast and cast.id == spellID then
      cast.finish = now
    else
      cast = { id = spellID, name = name, start = now, finish = now }
    end
  elseif kind == "FAIL" then
    -- A cancelled cast can still have held the Auto Shot back.
    if cast and cast.id == spellID then cast.finish = now end
  end
end

local function reset()
  lastShot = nil
  stopAt, stopCause = nil, nil
  cast = nil
  movedFor, rangeFor = 0, 0
end

-- Quiver mode ---------------------------------------------------------------
-- Quiver's Auto Shot timer works out when each Auto Shot fired. MonClip polls it and
-- learns which shot spell to blame from the cast events and the combat log.

local function pollQuiver()
  local reloading, remain = Quiver.GetSecondsRemainingReload()
  if reloading and not quiverWas then
    local now = GetTime()
    local speed = UnitRangedDamage("player")
    -- Quiver can start the reload a moment late, so work out when the shot really left.
    local started = now - ((speed - WINDUP) - remain)
    if started > now then started = now end
    if started < now - speed then started = now end
    if debugOn then say(string.format("Quiver: Auto Shot %.2fs ago", now - started)) end
    onAutoShot(started)
  end
  quiverWas = reloading and true or false
end

-- "Your Arcane Shot hits X for 120." / "You cast Serpent Sting on X." -> "Arcane Shot"
local function shotFromLog(text)
  if not text then return nil end
  for name in pairs(SHOTS) do
    local a = "Your " .. name .. " "
    local b = "You cast " .. name
    if string.sub(text, 1, string.len(a)) == a or string.sub(text, 1, string.len(b)) == b then
      return name
    end
  end
  return nil
end

local function quiverCastStart(name)
  if name and SHOTS[name] then cast = { name = name, start = GetTime() } end
end

local function quiverCastEnd()
  if cast and not cast.finish then cast.finish = GetTime() end
end

local function quiverLog(text)
  local name = shotFromLog(text)
  if not name then return end
  if debugOn then say("log: " .. name) end
  -- A casted shot is already tracked from its cast events; its hit line comes after it ended.
  if cast and cast.name == name then return end
  local now = GetTime()
  cast = { name = name, start = now, finish = now }
end

local function modeNotice()
  if mode == "superwow" then
    say("SuperWoW found: full tracking.")
  elseif mode == "quiver" then
    say("SuperWoW not found, using Quiver's Auto Shot timer. Reduced functionality:")
    say("- Instant shots (Arcane Shot, stings) are only seen in the combat log, so they can be named late or missed.")
    say("- Movement is only detected outdoors (there is no map position in dungeons and raids).")
    say("- Delays are only as accurate as Quiver's Auto Shot detection.")
    if Quiver_Store and Quiver_Store.ModuleEnabled and Quiver_Store.ModuleEnabled["AutoShotTimer"] == false then
      say("|cffff4040Quiver's Auto Shot Timer module is switched off.|r Turn it on in Quiver's settings and /reload.")
    end
  else
    say("Neither SuperWoW nor Quiver found, so shots cannot be tracked. Install or enable one of them.")
  end
end

-- Slash commands ------------------------------------------------------------

local function command(msg)
  local _, _, word, rest = string.find(msg or "", "^(%S*)%s*(.*)$")
  word = string.lower(word or "")
  if word == "unlock" then
    setUnlocked(true)
    say("unlocked, drag the box. /mclip lock when done.")
  elseif word == "lock" then
    setUnlocked(false)
    say("locked.")
  elseif word == "test" then
    warn({ line("CLIPPED!", "Aimed Shot", 0.42) })
  elseif word == "min" then
    local value = tonumber(rest)
    if value and value >= 0 then MonClipDB.min = value end
    say(string.format("warning when the delay is %.2fs or more.", MonClipDB.min))
  elseif word == "chat" or word == "sound" or word == "movement" or word == "range" then
    MonClipDB[word] = not MonClipDB[word]
    say(word .. " " .. (MonClipDB[word] and "on." or "off."))
  elseif word == "reset" then
    MonClipDB.x, MonClipDB.y = DEFAULTS.x, DEFAULTS.y
    place()
    say("position reset.")
  elseif word == "debug" then
    debugOn = not debugOn
    say("debug " .. (debugOn and "on." or "off."))
  elseif word == "status" then
    modeNotice()
  else
    say("/mclip test | unlock | lock | reset | min <seconds> | chat | sound | movement | range | status | debug")
  end
end

-- Events --------------------------------------------------------------------

local ev = CreateFrame("Frame")
ev:RegisterEvent("VARIABLES_LOADED")

-- Runs once after every addon has loaded, so Quiver's functions exist by now.
local function startMode()
  if SUPERWOW_VERSION then
    mode = "superwow"
    ev:RegisterEvent("UNIT_CASTEVENT")
  elseif Quiver and Quiver.GetSecondsRemainingReload then
    mode = "quiver"
    ev:RegisterEvent("SPELLCAST_START")
    ev:RegisterEvent("SPELLCAST_STOP")
    ev:RegisterEvent("SPELLCAST_INTERRUPTED")
    ev:RegisterEvent("CHAT_MSG_SPELL_SELF_DAMAGE")
    ev:RegisterEvent("CHAT_MSG_SPELL_SELF_BUFF")
  end
  if mode ~= "superwow" then modeNotice() end
  -- tell MonTalKombat what measures the shots (nil = nothing, then its clip columns show "-")
  local source = mode
  if mode == "quiver" and Quiver_Store and Quiver_Store.ModuleEnabled and Quiver_Store.ModuleEnabled["AutoShotTimer"] == false then
    source = nil
  end
  if MonTalKombat and MonTalKombat.Compare and MonTalKombat.Compare.ClipSource then
    MonTalKombat.Compare.ClipSource(source)
  end
end

ev:SetScript("OnEvent", function()
  if event == "VARIABLES_LOADED" then
    local _, class = UnitClass("player")
    if class ~= "HUNTER" then return end

    MonClipDB = MonClipDB or {}
    for key, value in pairs(DEFAULTS) do
      if MonClipDB[key] == nil then MonClipDB[key] = value end
    end
    place()

    SLASH_MONCLIP1 = "/mclip"
    SLASH_MONCLIP2 = "/monclip"
    SlashCmdList["MONCLIP"] = command

    this:RegisterEvent("PLAYER_ENTERING_WORLD")
    this:RegisterEvent("START_AUTOREPEAT_SPELL")
    this:RegisterEvent("STOP_AUTOREPEAT_SPELL")
    this:RegisterEvent("UI_ERROR_MESSAGE")
    this:SetScript("OnUpdate", function()
      if mode == "quiver" then pollQuiver() end
      watch(arg1)
    end)
  elseif event == "PLAYER_ENTERING_WORLD" then
    this:UnregisterEvent("PLAYER_ENTERING_WORLD")
    startMode()
  elseif event == "SPELLCAST_START" then
    quiverCastStart(arg1)
  elseif event == "SPELLCAST_STOP" or event == "SPELLCAST_INTERRUPTED" then
    quiverCastEnd()
  elseif event == "CHAT_MSG_SPELL_SELF_DAMAGE" or event == "CHAT_MSG_SPELL_SELF_BUFF" then
    quiverLog(arg1)
  elseif event == "UNIT_CASTEVENT" then
    onCastEvent(arg1, arg3, arg4, arg5)
  elseif event == "UI_ERROR_MESSAGE" then
    if debugOn then say("error text: " .. tostring(arg1)) end
    local c = classify(arg1)
    if c then
      c = resolve(c)
      local now = GetTime()
      lastErr = { c[1], c[2], t = now }
      if debugOn then say("error: " .. tostring(arg1) .. " -> " .. c[2]) end
      -- the error can arrive just after the stop
      if stopAt and now - stopAt <= 0.6 then stopCause = c end
    end
  elseif event == "STOP_AUTOREPEAT_SPELL" then
    if debugOn then say(event) end
    local now = GetTime()
    if lastShot then
      stopAt = now
      stopCause = nil
      if lastErr and now - lastErr.t <= 0.6 then stopCause = { lastErr[1], lastErr[2] } end
    end
  else
    -- START_AUTOREPEAT_SPELL: after a stop that an error explains, the old shot time stays the baseline
    if debugOn then say(event) end
    if not stopCause then reset() end
  end
end)
