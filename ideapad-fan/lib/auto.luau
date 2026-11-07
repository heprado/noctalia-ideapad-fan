--!nonstrict
-- Auto preset: the fan level follows the CPU package temperature.
--
-- Each level has an enter temperature (reach it to step up) and an exit
-- temperature (stay under it to step down). The gap between them keeps a
-- load that hovers around one threshold from flipping the fan back and forth.
--
-- Every fan_mode write sets off ~2 minutes of fan dips on the 15IMH05 (see
-- service.luau), so changes are held back. Stepping up goes by the median of
-- the last three readings, so a single spike doesn't count but a temperature
-- that keeps crossing the threshold does. Stepping down needs DOWN_HOLD_MS
-- under the current level's exit temperature.
--
-- fan, fullSpeed and profile mean what they do in lib/presets.luau. The
-- power profile follows the load the temperature shows: power saver while
-- idle, performance once the fan is at max. The full level is only used where
-- the full-speed unit is installed; without it, max is the top level.

local M = {}

M.levels = {
  { key = "quiet", fan = 0, profile = "power-saver", enter = -math.huge, exit = -math.huge },
  { key = "standard", fan = 1, profile = "balanced", enter = 65, exit = 55 },
  { key = "max", fan = 4, profile = "performance", enter = 75, exit = 67 },
  { key = "full", fan = 4, fullSpeed = true, profile = "performance", enter = 85, exit = 76 },
}

M.DOWN_HOLD_MS = 60000

-- Highest level in from..to whose enter temperature `temp` reaches.
local function reached(temp, from, to)
  local level = from
  for i = from + 1, to do
    if temp >= M.levels[i].enter then
      level = i
    end
  end
  return level
end

-- The temperature stepping up goes by: the median of the last three
-- readings, or the lower of the first two. One reading alone never counts.
local function upTemp(recent)
  if #recent < 2 then
    return -math.huge
  end
  local sorted = table.clone(recent)
  table.sort(sorted)
  return #sorted == 2 and sorted[1] or sorted[2]
end

function M.topLevel(hasFullSpeed)
  return hasFullSpeed and #M.levels or #M.levels - 1
end

-- A fresh state for switching to auto: the level `temp` already calls for,
-- with no wait, since nothing about the fan is known yet. Standard if the
-- temperature is unknown.
function M.start(temp, top)
  return { level = temp and reached(temp, 1, top) or math.min(2, top), recent = {}, belowSince = nil }
end

-- Feeds one reading into `state` and returns its level, changed or not.
-- `now` is in milliseconds (noctalia.nowMs()).
function M.step(state, temp, now, top)
  local level = math.min(state.level, top)
  state.level = level

  table.insert(state.recent, temp)
  if #state.recent > 3 then
    table.remove(state.recent, 1)
  end

  local target = reached(upTemp(state.recent), level, top)
  if target > level then
    state.level = target
    state.belowSince = nil
    return target
  end

  if temp >= M.levels[level].exit then
    state.belowSince = nil
    return level
  end
  -- now is wall-clock time: if the clock went back, count from now.
  if not state.belowSince or now < state.belowSince then
    state.belowSince = now
  end
  if now - state.belowSince < M.DOWN_HOLD_MS then
    return level
  end

  -- Drop to the highest level this temperature can stay in; a fast cool-down
  -- can skip levels.
  local fit = 1
  for i = 2, level - 1 do
    if temp >= M.levels[i].exit then
      fit = i
    end
  end
  state.level = fit
  state.belowSince = nil
  return fit
end

return M
