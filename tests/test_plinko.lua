-- Plinko (SPEC §11d): the rules and engine (Plinko.lua), then drops at a house table through CasinoNet and the
-- window on the stubbed game. Run from repo root: luajit tests/test_plinko.lua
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
local CN, Casino, Client, House, Plinko, P = ns.CasinoNet, ns.Casino, ns.CasinoClient, ns.House, ns.Plinko, ns.Protocol
local UI = ns.UI.Casino
local AceSer = LibStub("AceSerializer-3.0")

------------------------------------------------------------------------------------------
-- 1. The rules
------------------------------------------------------------------------------------------
eq(Plinko.ROWS, 12, "twelve rows of pegs"); eq(Plinko.SLOTS, 13, "so thirteen slots")
-- the chances of the slots add up to one, and the middle is likeliest
do
    local sum = 0
    for s = 1, Plinko.SLOTS do sum = sum + Plinko.Chance(s) end
    check(math.abs(sum - 1) < 1e-12, "the chances add up to 1 (" .. sum .. ")")
    eq(Plinko.Chance(1), 1 / 4096, "an edge slot is 1 in 4096"); eq(Plinko.Chance(7), 924 / 4096, "the middle is 924 in 4096")
    check(Plinko.Chance(7) > Plinko.Chance(6) and Plinko.Chance(6) > Plinko.Chance(5) and Plinko.Chance(1) == Plinko.Chance(13), "symmetric, middle first")
end
-- every pay table: symmetric, never above 49x (House.MAX_WIN_RATIO), and the house keeps about 2%
for r = 1, #Plinko.RISKS do
    for s = 1, Plinko.SLOTS do
        eq(Plinko.Pays(r, s), Plinko.Pays(r, Plinko.SLOTS + 1 - s), ("risk %d slot %d mirrors"):format(r, s))
        check(Plinko.Multiplier(r, s) <= House.MAX_WIN_RATIO, ("risk %d slot %d is within the 49x cap"):format(r, s))
        check(Plinko.Multiplier(r, s) > 0, "every slot pays something")
    end
    local rtp = Plinko.ReturnToPlayer(r)
    check(rtp <= 0.98 and rtp >= 0.97, ("%s returns %.4f of the stake: the house keeps 2%% to 3%%"):format(Plinko.RISKS[r], rtp))
end
eq(Plinko.Multiplier(3, 1), 49, "high risk pays 49x at the edge"); eq(Plinko.Multiplier(1, 7), 0.45, "low risk loses more than half in the middle")
eq(Plinko.Multiplier(2, 7), 0.25, "medium risk loses most of it in the middle")
check(Plinko.Pays(0, 1) == nil and Plinko.Pays(4, 1) == nil and Plinko.Pays(1, 0) == nil and Plinko.Pays(1, 14) == nil and Plinko.Pays(1, 1.5) == nil, "nothing outside the board")
eq(Plinko.Payout(1000, 2, 1), 33000, "33x on a 10s stake"); eq(Plinko.Payout(100, 1, 7), 45, "0.45x of 1s"); eq(Plinko.Payout(150, 1, 7), 67, "rounded down to a whole copper")
eq(Plinko.Payout(1000, 9, 1), 0, "a bad risk pays nothing")
check(Plinko.ValidRisk(1) and Plinko.ValidRisk(3) and not Plinko.ValidRisk(0) and not Plinko.ValidRisk(4) and not Plinko.ValidRisk(1.5) and not Plinko.ValidRisk("2"), "risks 1 to 3")

-- the route for the picture: exactly as many rights as the slot says, the same for everyone, a different one each round
for slot = 1, Plinko.SLOTS do
    for seed = 1, 6 do
        local path = Plinko.Path(slot, seed)
        local rights = 0
        for _, right in ipairs(path) do if right then rights = rights + 1 end end
        eq(#path, 12, "a step per row"); eq(rights, slot - 1, ("slot %d ends where it should (seed %d)"):format(slot, seed))
    end
end
do
    local a, b = Plinko.Path(7, 3), Plinko.Path(7, 3)
    for i = 1, 12 do eq(a[i], b[i], "the same seed gives the same fall") end
    local differs = false
    for seed = 4, 12 do
        local c = Plinko.Path(7, seed)
        for i = 1, 12 do if c[i] ~= a[i] then differs = true end end
    end
    check(differs, "other rounds fall differently")
end

local NOW = 5000
local seed = 0
local function rand(n) seed = seed + 7; return (seed % n) + 1 end
check(not Casino.Create({}, { game = "plinko" }, "Host", NOW, rand), "plinko cannot be hosted as an ordinary table")
eq(select(2, Casino.Create({}, { game = "plinko" }, "Host", NOW, rand)), "Plinko is only played against a house.", "and says why")
local t = assert(Casino.Create({}, { game = "plinko", house = true, name = "P", minBet = 100, maxBet = 10000 }, "Host", NOW, rand))
check(t.code:find("^PLK%-"), "code prefix PLK"); eq(t.maxSeats, 1, "one seat")
assert(Casino.RequestJoin(t, "Ann", NOW)); assert(Casino.Admit(t, "Ann", 50000, NOW))

local function bet(amount, pick, ref, round) return Casino.PlaceBet(t, "Ann", round or t.round, { kind = "drop", amount = amount, pick = pick }, ref) end
eq(select(2, bet(100, 0)), "bad_bet", "risk 0"); eq(select(2, bet(100, 4)), "bad_bet", "risk 4"); eq(select(2, bet(100, 1.5)), "bad_bet", "a fractional risk")
eq(select(2, bet(150, 2)), "bad_bet", "a stake in whole silver"); eq(select(2, bet(0, 2)), "bad_bet", "nothing")
eq(select(2, Casino.PlaceBet(t, "Ann", t.round, { kind = "roll", amount = 100, pick = 2 })), "bad_bet", "another game's bet")
eq(select(2, bet(100, 2, "x", 99)), "round_closed", "a stale round")
eq(select(2, Casino.PlaceBet(t, "Nobody", t.round, { kind = "drop", amount = 100, pick = 2 })), "not_seated", "not seated")
do local _, why, lim = bet(10100, 2); eq(why, "max_bet", "over the maximum"); eq(lim, 10000, "with the limit") end
t.members.Ann.balance = 400
do local _, why, have = bet(500, 2); eq(why, "no_balance", "more than the chips"); eq(have, 400, "with what they have") end
t.members.Ann.balance = 50000
local b1 = assert(bet(1000, 3, "r1"))
eq(b1.kind, "drop", "stored"); eq(b1.pick, 3, "with its risk"); eq(t.members.Ann.balance, 49000, "the stake left the chips")
check(select(3, bet(1000, 3, "r1")), "the same ref is the same bet"); eq(#t.members.Ann.bets, 1, "and was not taken twice")
eq(select(2, bet(500, 1, "r2")), "bad_bet", "one bet per drop")
eq(Casino.ClearBets(t, "Ann", t.round), 1000, "taking it back returns the stake"); eq(t.members.Ann.balance, 50000, "balance")
eq(select(2, Plinko.Roll(t, NOW)), "no_bets", "no drop without a bet")

-- a drop: rng(2) == 2 is a step to the right
local function steps(rights)                       -- an rng that goes right `rights` times, then left
    local n = 0
    return function() n = n + 1; return n <= rights and 2 or 1 end
end
t.auto, t.autoSeconds = true, 0
assert(bet(1000, 2, "r3"))
eq(Casino.AutoTick(t, NOW), "start", "a bet starts the drop at once (no countdown)")
check(Plinko.Roll(t, NOW), "dropping"); eq(t.status, "rolling", "the ball is on its way")
eq(select(2, bet(100, 2, "late")), "round_closed", "no bets during the drop"); eq(Plinko.Roll(t, NOW), nil, "not twice")
local r = assert(Plinko.Finish(t, steps(12), NOW + 1))
eq(r.number, 13, "twelve rights is the far right slot"); eq(t.status, "betting", "betting reopens"); eq(t.round, 2, "round 2")
eq(r.results[1].net, 32000, "medium risk at the edge pays 33x: a win of 32 stakes"); eq(t.members.Ann.balance, 49000 + 33000, "stake back plus winnings")
eq(r.results[1].bets[1].win, 33000, "the win is listed"); eq(r.results[1].bets[1].pick, 2, "with its risk"); eq(t.history[1], 13, "history")
assert(bet(1000, 2)); Plinko.Roll(t, NOW); r = Plinko.Finish(t, steps(0), NOW)
eq(r.number, 1, "no rights is the far left slot"); eq(r.results[1].net, 32000, "which pays the same")
assert(bet(1000, 2)); Plinko.Roll(t, NOW); r = Plinko.Finish(t, steps(6), NOW)
eq(r.number, 7, "six of each lands in the middle"); eq(r.results[1].net, -750, "where medium risk pays 0.25x: a loss of 750")
assert(bet(1000, 1)); Plinko.Roll(t, NOW); r = Plinko.Finish(t, steps(6), NOW)
eq(r.results[1].net, -550, "low risk in the middle pays 0.45x")
assert(bet(1000, 3)); Plinko.Roll(t, NOW); r = Plinko.Finish(t, steps(5), NOW)
eq(r.number, 6, "five rights is slot 6"); eq(r.results[1].net, -800, "high risk there pays 0.2x")
check(Plinko.Finish(t, steps(1), NOW) == nil, "no finish without a drop")
-- the real random numbers: only 1 or 2 are ever asked for, once per row
do
    local asked = {}
    assert(bet(100, 1)); Plinko.Roll(t, NOW)
    Plinko.Finish(t, function(n) asked[#asked + 1] = n; return 1 end, NOW)
    eq(#asked, 12, "one coin flip per row"); for _, n in ipairs(asked) do eq(n, 2, "each flip is between 2 ways") end
end
for i = 1, 20 do assert(bet(100, 2)); Plinko.Roll(t, NOW); Plinko.Finish(t, steps(i % 13), NOW) end
eq(#t.history, Casino.HISTORY_KEEP, "history is trimmed")
-- reload mid-drop
assert(bet(2000, 2, "z")); Plinko.Roll(t, NOW)
local before = t.members.Ann.balance
Casino.Recover({ casino = { tables = { [t.code] = t } } })
eq(t.status, "betting", "a drop that never finished is cancelled"); eq(t.members.Ann.balance, before + 2000, "the stake comes back")
-- messages
assert(bet(1000, 3, "m1"))
check(P.Validate("TBL_STATE", Casino.StateMessage(t)), "the state is a valid message")
local pm = Casino.PlayerMessage(t, "Ann"); eq(pm.bets[1].pick, 3, "the player is told the risk of their bet")
Plinko.Roll(t, NOW); Plinko.Finish(t, steps(4), NOW)
check(P.Validate("TBL_RESULT", Casino.ResultMessage(t)), "the result is a valid message"); eq(Casino.ResultMessage(t).number, 5, "carrying the slot")

------------------------------------------------------------------------------------------
-- 2. At a house table
------------------------------------------------------------------------------------------
local function settle() for _ = 1, 14 do stub.advance(1); stub.runAfters() end end
local function fromWire(sender, msgType, code, payload)
    local env = assert(P.Wrap(msgType, code, payload))
    stub.fire("CHAT_MSG_ADDON", "SteveBook", AceSer:Serialize(env), "CHANNEL", sender)
end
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
local printedFrom = 0
local function lines() local l = {}; for i = printedFrom + 1, #stub.printed do l[#l + 1] = stub.printed[i] end; printedFrom = #stub.printed; return table.concat(l, "\n") end

-- the ball is steered by replacing math.random for one-argument calls (the ref nonce uses two): every flip goes right
-- while RIGHTS_LEFT lasts, then left
local realRandom, RIGHTS = math.random, nil
local flips = 0
math.random = function(...)
    if select("#", ...) == 1 and RIGHTS then
        flips = flips + 1
        return flips <= RIGHTS and 2 or 1
    end
    return realRandom(...)
end
local function drop(code, amount, risk, rights)
    RIGHTS, flips = rights, 0
    return CN.PlinkoBet(code, amount, risk)
end

fromWire("Steve lol", "LOBBY_HOUSE", P.LOBBY_CODE, { on = true, minBet = 100, maxBet = 10000 })
local pt = assert(CN.PlayHouse("Steve", "plinko")); settle()
local tc = Client.Table(db.casinoCache, pt.code)
eq(pt.house, "Steve", "a house table"); eq(pt.auto, true, "which plays by itself"); eq(pt.autoSeconds, 0, "with no countdown")
eq(tc.balance, 50000, "five maximum bets of chips")
check(not CN.PlinkoBet(pt.code, 1000, 0), "risk 0 refused by the client"); eq(select(2, CN.PlinkoBet(pt.code, 1000, 0)), "Pick low, medium or high risk.", "with a reason")
eq(select(2, CN.PlinkoBet(pt.code, 1050, 2)), "Bets are whole silver.", "whole silver")
eq(select(2, CN.PlinkoBet(pt.code, 20000, 2)), "The maximum bet is " .. ns.Odds.FormatMoney(10000) .. ".", "limits")
eq(select(2, CN.PlinkoBet(pt.code, 50, 2)), "Bets are whole silver.", "half a silver")
lines()

assert(drop(pt.code, 1000, 2, 12))
eq(select(2, CN.PlinkoBet(pt.code, 1000, 2)), "Your ball is already on its way.", "one bet at a time")
settle()
eq(pt.round, 2, "the ball dropped as soon as the bet was in, and the next round is open")
eq(tc.lastResult.number, 13, "the player has the slot"); eq(tc.balance, 50000 + 32000, "chips: the stake back and 32 stakes won")
eq(lines(), "", "nothing is printed to chat (the window shows the ball land)")
local rec = db.houses.Steve
eq(rec.games.plinko.rounds, 1, "counted"); eq(rec.games.plinko.wagered, 1000, "wagered"); eq(rec.games.plinko.net, 32000, "net: won 32 stakes")
eq(House.TableNet(pt), 32000, "the chips agree"); eq(#tc.drops, 1, "my drop list"); eq(tc.drops[1].risk, 2, "with the risk"); eq(tc.drops[1].slot, 13, "and the slot")
eq(select(1, House.Plausible({ rounds = 1, wagered = 1000, net = 48000 })), true, "the best possible drop (49x) is a believable report")

assert(drop(pt.code, 2000, 2, 6)); settle()
eq(rec.games.plinko.rounds, 2, "two rounds"); eq(rec.games.plinko.net, 32000 - 1500, "after a loss of 15s at 0.25x"); eq(tc.drops[1].net, -1500, "newest first")
eq(House.Balance(rec), 32000 - 1500, "the balance with the house")

-- the window
UI.OpenTable(pt.code); settle()
local dropBtn = allByText("Drop the ball")[1]
check(dropBtn ~= nil, "the plinko window has a Drop button")
eq(dropBtn:IsEnabled(), true, "live"); check(UI.IsGlowing(dropBtn), "and glowing")
check(ns.UI.Plinko.IsOpen(pt.code), "the window is open on this table")
check(textOf("Your last drops") ~= nil, "the window lists my drops")
check(textOf("owes you") or textOf("You owe") or textOf("all square"), "where you stand with the bookie")
check(textOf("Medium risk: the best slot pays 33x") ~= nil, "the risk in use is explained")
ns.UI.Plinko.SetRisk(3); check(textOf("High risk: the best slot pays 49x") ~= nil, "high risk pays up to 49x")
ns.UI.Plinko.SetRisk(1); check(textOf("Low risk: the best slot pays 10x") ~= nil, "low risk up to 10x")
check(textOf("0.45") ~= nil and textOf("1.4") ~= nil, "the slots show their pays")
ns.UI.Plinko.SetRisk(9); check(textOf("Low risk") ~= nil, "a bad risk is ignored")
ns.UI.Plinko.SetStake(500)
RIGHTS, flips = 5, 0
ns.UI.Plinko.SetRisk(3)
local chipsBefore = tc.balance
click(allByText("Drop the ball")[1])
for _ = 1, 40 do                                    -- the bet travels by the loopback: give it a moment, not the whole animation
    if ns.UI.Plinko.Animating() then break end
    stub.advance(0.05); stub.runAfters()
end
check(ns.UI.Plinko.Animating(), "the ball is falling")
eq(pt.round, 4, "(the table settled at once)")
eq(allByText("Drop the ball")[1]:IsEnabled(), false, "no second drop while it falls")
check(textOf("The ball is falling") ~= nil, "the status says so")
eq(tc.balance, chipsBefore - 500 + Plinko.Payout(500, 3, 6), "the chips already have the result...")
check(textOf("Chips |cffffd100" .. ns.Odds.FormatMoney(chipsBefore - 500) .. "|r") ~= nil, "...but the window holds back the payout until the ball lands")
stub.advance(0.5)
check(ns.UI.Plinko.Animating(), "still falling half a second in")
stub.advance(3)
check(not ns.UI.Plinko.Animating(), "it has landed")
check(textOf("Chips |cffffd100" .. ns.Odds.FormatMoney(tc.balance) .. "|r") ~= nil, "the payout shows once it lands")
eq(allByText("Drop the ball")[1]:IsEnabled(), true, "and the next drop is allowed")
check(textOf("0.2x") ~= nil, "the verdict names the slot's pay (slot 6 at high risk: 0.2x)")
-- an old result is not replayed when the window is opened again
ns.UI.Plinko.Open(pt.code)
check(not ns.UI.Plinko.Animating(), "reopening does not replay the last drop")
-- a bad stake
ns.UI.Plinko.SetStake(100); click(allByText("Drop the ball")[1]); settle()
eq(pt.round, 5, "a drop at the minimum works")

-- the launcher
UI.Show(); settle()
check(textOf("Drop a ball through the pegs") ~= nil, "the casino window explains plinko")
local hostBtns = allByText("Host a table"); check(not hostBtns[4]:IsEnabled(), "plinko has no Host button")
check(allByText("Join a table")[4] ~= nil and not allByText("Join a table")[4]:IsEnabled(), "nor a Join button")
check(#allByText("Play vs Steve") == 5, "but a house button")
check(textOf("Plinko") ~= nil, "listed as Plinko")

math.random = realRandom
if fails == 0 then out_("test_plinko: all passed") else out_("test_plinko: " .. fails .. " FAILED"); os.exit(1) end
