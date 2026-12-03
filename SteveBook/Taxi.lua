-- Taxi.lua: notices when the player gets on a flight path and opens the windows they asked for (Settings.lua,
-- both off by default).
--
-- UnitOnTaxi("player") is true for the whole flight. The check runs once a second and acts only when the answer
-- changes from "no" to "yes", so a window the player closes in mid-flight stays closed, and turning a setting on
-- during a flight does not pop it open. Nothing happens on landing. If this client has no UnitOnTaxi the check
-- does nothing (verify in game: /dump UnitOnTaxi("player") while flying prints true).
local ADDON, ns = ...
ns = ns or {}

local Taxi = {}
ns.Taxi = Taxi

local CHECK_SECONDS = 1
local wasOn = false

local function onTaxi()
    if type(UnitOnTaxi) ~= "function" then return false end
    local ok, on = pcall(UnitOnTaxi, "player")
    return ok and on == true
end

-- What the player asked to have opened. Each window is looked up when needed (they load after this file).
function Taxi.Started()
    local S, ui = ns.Settings, ns.UI
    local db = SteveBookDB
    if not (S and ui and db) then return end
    if S.Get(db, "openBookOnTaxi") and ui.Bettor and ui.Bettor.Show then pcall(ui.Bettor.Show) end
    if S.Get(db, "openCasinoOnTaxi") and ui.Casino and ui.Casino.Show then pcall(ui.Casino.Show) end
end

-- One look. Returns true when a flight has just begun.
function Taxi.Check()
    local on = onTaxi()
    local began = on and not wasOn
    wasOn = on
    if began then Taxi.Started() end
    return began
end

function Taxi.IsOnTaxi() return wasOn end

local started
function Taxi.Init()
    if started then return end
    started = true
    wasOn = onTaxi()                              -- already in the air after a reload: not a new flight
    if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(CHECK_SECONDS, Taxi.Check) end
end

return Taxi
