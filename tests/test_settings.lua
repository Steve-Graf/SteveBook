-- The settings (Settings.lua), the flight path check (Taxi.lua) and the settings window (UI/Settings.lua).
-- Run from repo root: luajit tests/test_settings.lua
local stub = assert(loadfile("tests/wowstub.lua"))()
local out_ = stub.realPrint
local fails = 0
local function check(cond, label) if not cond then fails = fails + 1; out_("FAIL: " .. label) end end
local function eq(a, b, label) if a ~= b then fails = fails + 1; out_(("FAIL: %s (got %s, want %s)"):format(label, tostring(a), tostring(b))) end end

Minimap = stub.newFrame()
Ambiguate = function(name) return (name:gsub("%-Realm$", "")) end
do
    local Frame = getmetatable(stub.newFrame())
    function Frame.CreateFontString() local f = stub.newFrame(); rawset(f, "_text", ""); return f end
end
local ADDON, DIR = "SteveBook", "SteveBook/"
local ns = {}
local function readFile(path) local f = assert(io.open(path, "rb")); local s = f:read("*a"); f:close(); return s end
local loadFile
local function loadXml(path)
    local dir = path:match("^(.*)/[^/]*$") or "."
    for file in readFile(path):gmatch('<[SI][a-z]+%s+file="([^"]+)"') do loadFile(dir .. "/" .. file:gsub("\\", "/")) end
end
function loadFile(path)
    path = path:gsub("\\", "/")
    if path:match("%.xml$") then return loadXml(path) end
    local ok, e = pcall(assert(loadfile(path)), ADDON, ns)
    check(ok, "load " .. path .. (ok and "" or (": " .. tostring(e))))
end
for line in readFile(DIR .. "SteveBook.toc"):gmatch("[^\r\n]+") do
    line = line:match("^%s*(.-)%s*$")
    if line ~= "" and line:sub(1, 1) ~= "#" then loadFile(DIR .. line) end
end
stub.fire("ADDON_LOADED", ADDON)
local db = SteveBookDB
local S, Taxi = ns.Settings, ns.Taxi

------------------------------------------------------------------------------------------
-- 1. The settings: off until turned on
------------------------------------------------------------------------------------------
eq(S.Get(db, "openBookOnTaxi"), false, "the sportsbook does not open on a flight path by default")
eq(S.Get(db, "openCasinoOnTaxi"), false, "nor the casino")
eq(S.Get(db, "nonsense"), nil, "an unknown setting has no value")
eq(S.Get(nil, "openBookOnTaxi"), false, "no saved data: the default")
check(S.Known("openCasinoOnTaxi") and not S.Known("nonsense"), "Known")
eq(S.Set(db, "openBookOnTaxi", true), true, "turned on")
eq(S.Get(db, "openBookOnTaxi"), true, "and remembered")
eq(S.Get(db, "openCasinoOnTaxi"), false, "the other one is untouched")
eq(S.Toggle(db, "openBookOnTaxi"), false, "toggled off")
eq(S.Toggle(db, "openCasinoOnTaxi"), true, "toggled on")
eq(select(2, S.Set(db, "nonsense", true)), "unknown setting", "an unknown key is refused")
check(db.settings.nonsense == nil, "and not saved")
db.settings.openBookOnTaxi = "yes"
eq(S.Get(db, "openBookOnTaxi"), false, "a damaged value falls back to the default")
db.settings = nil
eq(S.Get(db, "openCasinoOnTaxi"), false, "after the saved settings are gone: defaults again")

------------------------------------------------------------------------------------------
-- 2. The flight path check
------------------------------------------------------------------------------------------
local shown = { Bettor = 0, Casino = 0 }
local originalShow = {}
for name in pairs(shown) do
    local ui = ns.UI[name]
    originalShow[name] = ui.Show
    ui.Show = function() shown[name] = shown[name] + 1 end
end
local flying = false
UnitOnTaxi = function(unit) if unit == "player" then return flying end end

eq(Taxi.Check(), false, "on the ground: nothing begins")
flying = true
eq(Taxi.Check(), true, "taking off is noticed")
eq(shown.Bettor + shown.Casino, 0, "but with the defaults nothing opens")
eq(Taxi.Check(), false, "the same flight is not a new one")
flying = false; Taxi.Check()

S.Set(db, "openBookOnTaxi", true)
flying = true; Taxi.Check()
eq(shown.Bettor, 1, "the sportsbook opens when the flight starts"); eq(shown.Casino, 0, "and only the one asked for")
Taxi.Check(); Taxi.Check()
eq(shown.Bettor, 1, "once per flight, so a window closed in mid-flight stays closed")
flying = false; Taxi.Check()
eq(shown.Bettor, 1, "nothing happens on landing")

S.Set(db, "openBookOnTaxi", false); S.Set(db, "openCasinoOnTaxi", true)
flying = true; Taxi.Check()
eq(shown.Casino, 1, "the casino opens when only it is on"); eq(shown.Bettor, 1, "and not the sportsbook")
flying = false; Taxi.Check()

S.Set(db, "openBookOnTaxi", true)
flying = true; Taxi.Check()
eq(shown.Bettor, 2, "with both on, both open"); eq(shown.Casino, 2, "...")
flying = false; Taxi.Check()

-- turning a setting on while already in the air does not open anything
S.Set(db, "openBookOnTaxi", false); S.Set(db, "openCasinoOnTaxi", false)
flying = true; Taxi.Check()
S.Set(db, "openBookOnTaxi", true)
Taxi.Check()
eq(shown.Bettor, 2, "turning it on mid-flight does not pop the window open")
flying = false; Taxi.Check()

-- another way of losing control is not a flight; and a client without the API does nothing
local saved = UnitOnTaxi
UnitOnTaxi = nil
eq(Taxi.Check(), false, "no UnitOnTaxi: nothing happens")
UnitOnTaxi = function() error("boom") end
eq(Taxi.Check(), false, "an error from the API is ignored")
UnitOnTaxi = function() return nil end
eq(Taxi.Check(), false, "nil means not on a taxi")
UnitOnTaxi = saved

-- a window that fails to open does not stop the other
S.Set(db, "openBookOnTaxi", true); S.Set(db, "openCasinoOnTaxi", true)
local countingShow = ns.UI.Bettor.Show
ns.UI.Bettor.Show = function() error("window broke") end
flying = true; Taxi.Check()
eq(shown.Casino, 3, "the casino still opens when the sportsbook window errors")
flying = false; Taxi.Check()
ns.UI.Bettor.Show = countingShow

-- it is checked on a timer, started at login
local found
for _, t in ipairs(stub.tickers) do if t.fn == Taxi.Check then found = t end end
check(found ~= nil, "a ticker runs the check")

------------------------------------------------------------------------------------------
-- 3. The window
------------------------------------------------------------------------------------------
local function allByText(text)
    local list = {}
    for _, f in ipairs(stub.frames) do if rawget(f, "_text") == text then list[#list + 1] = f end end
    return list
end
local function textOf(pattern)
    for _, f in ipairs(stub.frames) do
        local tx = rawget(f, "_text")
        if type(tx) == "string" and tx:find(pattern, 1, true) then return tx end
    end
end
local function click(f) f._scripts.OnClick(f) end

S.Set(db, "openBookOnTaxi", false); S.Set(db, "openCasinoOnTaxi", false)
local W = ns.UI.Settings
W.Show()
check(textOf("Open the sportsbook when I take a flight path") ~= nil, "the window lists the sportsbook setting")
check(textOf("Open the casino when I take a flight path") ~= nil, "and the casino setting")
check(textOf("Everything here is off until you turn it on") ~= nil, "and says they start off")
local offs = allByText("|cffff5050Off|r")
eq(#offs, 2, "both start Off")
click(offs[1])
eq(S.Get(db, "openBookOnTaxi"), true, "pressing the first turns the sportsbook on")
eq(S.Get(db, "openCasinoOnTaxi"), false, "and not the casino")
eq(#allByText("|cff40ff40On|r"), 1, "the button now says On")
click(allByText("|cffff5050Off|r")[1])
eq(S.Get(db, "openCasinoOnTaxi"), true, "the second one turns the casino on")
click(allByText("|cff40ff40On|r")[1])
eq(S.Get(db, "openBookOnTaxi"), false, "pressing On turns it off again")

-- the ways in
SlashCmdList["STEVEBOOK"]("settings")
check(true, "/book settings runs")
local frame = _G.SteveBookSettingsFrame
check(frame ~= nil, "the window has a name (so Escape can close it)")
local escapes = false
for _, n in ipairs(UISpecialFrames or {}) do if n == "SteveBookSettingsFrame" then escapes = true end end
check(escapes, "Escape closes it")
originalShow.Bettor()                                   -- (builds the real window)
local seen = false
for _, f in ipairs(stub.frames) do if rawget(f, "_text") == "Settings" and f._scripts and f._scripts.OnClick then seen = true end end
check(seen, "the bet window has a Settings button")

if fails == 0 then out_("test_settings: all passed") else out_("test_settings: " .. fails .. " FAILED"); os.exit(1) end
