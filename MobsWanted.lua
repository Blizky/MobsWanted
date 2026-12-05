-- MobsWanted for WoW Forever (Interface 16001).
-- Marks only visible nameplates, using active quest objectives, native quest
-- relevance APIs, and creature sources observed when quest items are looted.

local VERSION = "1.4.8"
local MARKER_TEXTURE = "Interface\\GossipFrame\\ActiveQuestIcon"
local MARKER_SIZE = 24
local killTargets, completedTargets = {}, {}
local itemObjectives, activeItemObjectiveKeys = {}, {}
local learnedItemSources = {}
local plateIcons, unitPlates = {}, {}
local guidNames = {}
local lastError
local refreshSafely

local function trim(value)
  return (value or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function key(value)
  return trim(value):lower():gsub("%s+", " ")
end

local function say(message)
  print("|cff66ccffMobsWanted:|r " .. message)
end

local function isPvPContext()
  if UnitIsPVP then
    local ok, flagged = pcall(UnitIsPVP, "player")
    if ok and flagged then return true end
  end
  if C_PvP then
    if C_PvP.IsBattleground then
      local ok, active = pcall(C_PvP.IsBattleground)
      if ok and active then return true end
    end
    if C_PvP.IsArena then
      local ok, active = pcall(C_PvP.IsArena)
      if ok and active then return true end
    end
    if C_PvP.IsPVPMap then
      local ok, active = pcall(C_PvP.IsPVPMap)
      if ok and active then return true end
    end
  end
  return false
end

local function objectiveName(value)
  local name = trim(value)
  name = name:gsub("^%d+/%d+%s+", "")
  name = name:gsub("^%d+%s+", "")
  name = name:gsub("^Kill%s+", "")
  name = name:gsub("^Slay%s+", "")
  name = name:gsub("%s+[Ss]lain:?%s*[%d/]*%s*$", "")
  name = name:gsub("%s+[Kk]illed:?%s*[%d/]*%s*$", "")
  name = name:gsub("%s+[Dd]efeated:?%s*[%d/]*%s*$", "")
  name = name:gsub(":%s*%d+/%d+%s*$", "")
  name = name:gsub("%s+%(%s*%d+/%d+%s*%)%s*$", "")
  return trim(name)
end

local function isFinished(objective)
  if objective.finished then return true end
  return objective.numRequired and objective.numRequired > 0
    and objective.numFulfilled and objective.numFulfilled >= objective.numRequired
end

local function refreshObjectives()
  local kills, completed, items, itemKeys = {}, {}, {}, {}
  if not C_QuestLog then
    killTargets, completedTargets, itemObjectives = kills, completed, items
    activeItemObjectiveKeys = itemKeys
    return
  end

  for index = 1, C_QuestLog.GetNumQuestLogEntries() do
    local info = C_QuestLog.GetInfo(index)
    if info and info.questID and not info.isHeader and not C_QuestLog.IsComplete(info.questID) then
      for _, objective in ipairs(C_QuestLog.GetQuestObjectives(info.questID) or {}) do
        if objective and objective.type == "monster" then
          local name = objectiveName(objective.text)
          if name ~= "" then
            if isFinished(objective) then completed[key(name)] = true
            else kills[key(name)] = name end
          end
        elseif objective and objective.type == "item" and not isFinished(objective) then
          local name = objectiveName(objective.text)
          if name ~= "" then
            local objectiveKey = key(name)
            items[#items + 1] = { name = name, key = objectiveKey }
            itemKeys[objectiveKey] = true
          end
        end
      end
    end
  end
  killTargets, completedTargets, itemObjectives = kills, completed, items
  activeItemObjectiveKeys = itemKeys
  learnedItemSources = (MobsWantedDB and MobsWantedDB.itemSources) or learnedItemSources
end

local function plateFor(unit)
  if not C_NamePlate or not C_NamePlate.GetNamePlateForUnit then return nil end
  local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)
  if ok and plate then return plate end
  ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit, true)
  if ok then return plate end
end

local function tooltipMatchesIncompleteItem(unit)
  local lineType = Enum and Enum.TooltipDataLineType and Enum.TooltipDataLineType.QuestObjective
  if not lineType or #itemObjectives == 0 or not C_TooltipInfo or not C_TooltipInfo.GetUnit then return false end
  local ok, data = pcall(C_TooltipInfo.GetUnit, unit)
  if not ok or not data or not data.lines then return false end
  for _, line in ipairs(data.lines) do
    if line.type == lineType and line.leftText then
      local text = key(line.leftText)
      for _, objective in ipairs(itemObjectives) do
        if text:find(objective.key, 1, true) then return true end
      end
    end
  end
  return false
end

local function iconFor(plate, nameText)
  local icon = plateIcons[plate]
  if not icon then
    icon = CreateFrame("Frame", nil, plate)
    icon:SetSize(MARKER_SIZE, MARKER_SIZE)
    icon:SetFrameStrata(plate:GetFrameStrata())
    icon:SetFrameLevel(plate:GetFrameLevel() + 1)
    icon.texture = icon:CreateTexture(nil, "OVERLAY")
    icon.texture:SetAllPoints(icon)
    icon.texture:SetTexture(MARKER_TEXTURE)
    plateIcons[plate] = icon
  end
  icon:ClearAllPoints()
  -- Keep the native name text intact; the quest icon is an independent overlay.
  icon:SetPoint("RIGHT", nameText, "LEFT", -4, -4)
  return icon
end

local function updatePlate(unit, suppressQuestMarks)
  if not UnitExists(unit) then return end
  local plate = plateFor(unit)
  if not plate then return end
  unitPlates[unit] = plate
  local unitFrame = plate.UnitFrame
  local nameText = unitFrame and unitFrame.name
  local name = UnitName(unit)
  if not name then return end
  local mobKey = key(name)
  local guid = UnitGUID(unit)
  if guid then guidNames[guid] = name end

  local tagged = not suppressQuestMarks and (killTargets[mobKey] ~= nil
    or (not completedTargets[mobKey] and tooltipMatchesIncompleteItem(unit)))
  if not tagged and not suppressQuestMarks then
    for objectiveKey, sources in pairs(learnedItemSources) do
      if activeItemObjectiveKeys[objectiveKey] and sources[mobKey] then
        tagged = true
        break
      end
    end
  end

  local icon = plateIcons[plate]
  if tagged and nameText then
    icon = iconFor(plate, nameText)
    icon:Show()
  elseif icon then
    icon:Hide()
  end
end

local function refreshVisible(suppressQuestMarks)
  for index = 1, 40 do
    local unit = "nameplate" .. index
    if UnitExists(unit) then updatePlate(unit, suppressQuestMarks) end
  end
end

refreshSafely = function(readQuestLog)
  local ok, err = pcall(function()
    if readQuestLog then refreshObjectives() end
    refreshVisible(isPvPContext())
  end)
  if not ok and err ~= lastError then
    lastError = err
    say("update stopped after an error: " .. tostring(err))
  end
end

local function lootMatchesObjective(lootName)
  local lootKey = key(lootName)
  if lootKey == "" then return nil end
  for _, objective in ipairs(itemObjectives) do
    -- Item objectives commonly include progress plus the item display name.
    if lootKey == objective.key or objective.key:find(lootKey, 1, true)
        or lootKey:find(objective.key, 1, true) then
      return objective.key
    end
  end
end

local function learnLootSources()
  if not GetNumLootItems or not GetLootSourceInfo or not MobsWantedDB then return end
  for slot = 1, GetNumLootItems() do
    local _, lootName, _, _, _, _, isQuestItem = GetLootSlotInfo(slot)
    local objectiveKey = lootMatchesObjective(lootName)
    if objectiveKey and isQuestItem then
      local sources = { GetLootSourceInfo(slot) }
      for i = 1, #sources, 2 do
        local sourceName = guidNames[sources[i]]
        if sourceName then
          MobsWantedDB.itemSources[objectiveKey] = MobsWantedDB.itemSources[objectiveKey] or {}
          MobsWantedDB.itemSources[objectiveKey][key(sourceName)] = sourceName
          learnedItemSources = MobsWantedDB.itemSources
        end
      end
    end
  end
end

local function onLogin()
  MobsWantedDB = MobsWantedDB or QuestMobTagDB or {}
  MobsWantedDB.itemSources = MobsWantedDB.itemSources or (QuestMobTagDB and QuestMobTagDB.itemSources) or {}
  MobsWantedDB.options = nil
  QuestMobTagDB = MobsWantedDB
  learnedItemSources = MobsWantedDB.itemSources
  refreshSafely(true)
end

local frame = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA",
    "PLAYER_PVP_FLAG_CHANGED", "PLAYER_ENTERING_BATTLEGROUND", "PVP_MATCH_ACTIVE",
    "PVP_MATCH_INACTIVE", "QUEST_LOG_UPDATE",
    "QUEST_WATCH_LIST_CHANGED", "QUEST_LOG_CRITERIA_UPDATE", "QUEST_ACCEPTED",
    "QUEST_TURNED_IN", "QUEST_REMOVED", "NAME_PLATE_UNIT_ADDED",
    "NAME_PLATE_UNIT_REMOVED", "LOOT_OPENED", "PLAYER_TARGET_CHANGED" }) do
  frame:RegisterEvent(event)
end
frame:SetScript("OnEvent", function(_, event, unit)
  if event == "PLAYER_LOGIN" then
    onLogin()
  elseif event == "LOOT_OPENED" then
    local ok, err = pcall(learnLootSources)
    if not ok and err ~= lastError then lastError = err; say("loot source read failed: " .. tostring(err)) end
    refreshSafely(true)
  elseif event == "NAME_PLATE_UNIT_ADDED" and unit then
    -- Refresh immediately to reduce the unmarked flash when the plate is reused,
    -- then retry once because Forever may populate the unit token a little later.
    refreshSafely(false)
    if C_Timer and C_Timer.After then C_Timer.After(0.15, function() refreshSafely(false) end) end
  elseif event == "NAME_PLATE_UNIT_REMOVED" then
    local plate = unitPlates[unit]
    if plate and plateIcons[plate] then plateIcons[plate]:Hide() end
    unitPlates[unit] = nil
    refreshSafely(false)
  elseif event == "PLAYER_TARGET_CHANGED" then
    local guid, name = UnitGUID("target"), UnitName("target")
    if guid and name then guidNames[guid] = name end
  else
    refreshSafely(true)
  end
end)

SLASH_MOBSWANTED1 = "/mw"
SLASH_MOBSWANTED2 = "/mobswanted"
SLASH_MOBSWANTED3 = "/qmt"
SlashCmdList.MOBSWANTED = function(message)
  local command = key(message)
  refreshSafely(true)
  if command == "debug" then
    local names = {}
    for _, name in pairs(killTargets) do names[#names + 1] = name end
    table.sort(names)
    say("version " .. VERSION .. "; active kill targets: "
      .. (#names > 0 and table.concat(names, ", ") or "none parsed"))
    local visible, tagged = 0, 0
    for index = 1, 40 do
      local unit = "nameplate" .. index
      if UnitExists(unit) then
        visible = visible + 1
        local plate = plateFor(unit)
        if plate and plateIcons[plate] and plateIcons[plate]:IsShown() then tagged = tagged + 1 end
      end
    end
    say("visible nameplates " .. visible .. "; marked " .. tagged
      .. "; learned item source groups " .. tostring((function() local n=0; for _ in pairs(learnedItemSources) do n=n+1 end; return n end)()))
  else
    say("refreshed. Use /mw debug to inspect marks.")
  end
end
