-- Settings.lua: the addon's own settings (SPEC §13). Pure logic, no WoW API calls.
--
-- Stored in SteveBookDB.settings = { [key] = boolean }. A key that was never set has its default; everything
-- here is off until the player turns it on. The window is UI/Settings.lua; the flight path check is Taxi.lua.
local ADDON, ns = ...
ns = ns or {}

local S = {}
ns.Settings = S

-- In the order the settings window lists them.
S.LIST = {
    { key = "openBookOnTaxi",   label = "Open the sportsbook when I take a flight path", default = false },
    { key = "openCasinoOnTaxi", label = "Open the casino when I take a flight path",     default = false },
}

local byKey = {}
for _, s in ipairs(S.LIST) do byKey[s.key] = s end

function S.Known(key) return byKey[key] ~= nil end

-- The value of a setting: what was saved, else its default. An unknown key is nil.
function S.Get(db, key)
    local def = byKey[key]
    if not def then return nil end
    local saved = db and db.settings and db.settings[key]
    if type(saved) == "boolean" then return saved end
    return def.default
end

-- Returns the new value, or nil, "unknown setting".
function S.Set(db, key, value)
    if not byKey[key] then return nil, "unknown setting" end
    if type(db) ~= "table" then return nil, "no saved data" end
    db.settings = db.settings or {}
    db.settings[key] = value and true or false
    return db.settings[key]
end

function S.Toggle(db, key)
    local now = S.Get(db, key)
    if now == nil then return nil, "unknown setting" end
    return S.Set(db, key, not now)
end

return S
