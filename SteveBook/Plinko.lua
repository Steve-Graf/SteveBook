-- Plinko.lua: a ball falls through rows of pegs into a slot that pays a multiple of the stake (SPEC §11d). Pure Lua,
-- no WoW API calls. It plugs into Casino.lua as Casino.Engines.plinko; chips, members and the generic messages
-- stay in Casino.lua. Built like Dice.lua and, like Dice, only played against a house (Casino.GAMES.plinko.houseOnly).
--
-- The board has E.ROWS rows of pegs. At each peg the ball goes left or right with equal chance, so after the last row
-- it sits in one of E.ROWS + 1 slots (numbered 1..13 from the left; slot = number of rights + 1), the middle ones far
-- more often than the edges. The player picks a risk level, which only changes what each slot pays: LOW pays a little
-- in most slots, HIGH loses in most slots and pays a lot at the edges. Every table below returns about 98% of what is
-- staked in the long run (see E.ReturnToPlayer), so the house keeps about 2% like Dice, and no slot pays more than
-- 49 times the stake (House.MAX_WIN_RATIO).
--
-- A bet is { kind = "drop", amount, pick = risk } with risk 1 (low), 2 (medium) or 3 (high). One bet per drop.
-- t.status: "betting" | "rolling" (the drop being settled; Dice uses the same word) | "closed".
-- The slot is drawn the moment the drop starts; what the player watches afterwards is only the picture of a ball
-- that took that route (E.Path), so there is nothing to wait for.
local ADDON, ns = ...
ns = ns or {}

local Casino, Odds = ns.Casino, ns.Odds
local E = {}
ns.Plinko = E
Casino.Engines.plinko = E

E.ROWS = 12
E.SLOTS = E.ROWS + 1
E.ROLL_SECONDS = 0                       -- no pause: the slot is drawn at once (the window animates the fall)
E.RISKS = { "Low", "Medium", "High" }

-- What each slot pays, as hundredths of the stake (stake included): 45 = 0.45x, 1000 = 10x. Listed from the middle
-- slot out to the edge, because the board is symmetric: entry d + 1 is the slot d places from the middle.
E.PAYS = {
    { 45, 100, 110, 140, 160, 300, 1000 },       -- low
    { 25, 60, 110, 200, 400, 1100, 3300 },       -- medium
    { 15, 20, 70, 200, 810, 3400, 4900 },        -- high
}

local function touch(t) t.rev = (t.rev or 0) + 1 end
local function wholeSilver(n) return type(n) == "number" and n == math.floor(n) and n % Odds.STAKE_STEP == 0 end

function E.ValidRisk(n) return type(n) == "number" and n == math.floor(n) and n >= 1 and n <= #E.RISKS end

local function distance(slot) return math.abs((slot - 1) - E.ROWS / 2) end   -- places from the middle slot

-- What a slot pays for a risk level, in hundredths of the stake. nil for a slot or risk that does not exist.
function E.Pays(risk, slot)
    if not (E.ValidRisk(risk) and type(slot) == "number" and slot == math.floor(slot) and slot >= 1 and slot <= E.SLOTS) then return nil end
    return E.PAYS[risk][distance(slot) + 1]
end

-- The same as a multiple of the stake (0.45, 1, 33).
function E.Multiplier(risk, slot)
    local p = E.Pays(risk, slot)
    return p and p / 100 or nil
end

-- Copper returned for a stake (stake included), whole copper rounded down.
function E.Payout(amount, risk, slot)
    local p = E.Pays(risk, slot)
    return p and math.floor(amount * p / 100) or 0
end

-- Chance that the ball ends in a slot, 0..1 (a binomial: C(rows, rights) / 2^rows).
function E.Chance(slot)
    local rights, n = slot - 1, E.ROWS
    local c = 1
    for i = 1, rights do c = c * (n - rights + i) / i end
    return c / 2 ^ n
end

-- What a risk level returns on average per unit staked: 0.98 is a 2% edge.
function E.ReturnToPlayer(risk)
    local sum = 0
    for slot = 1, E.SLOTS do sum = sum + E.Chance(slot) * E.Pays(risk, slot) / 100 end
    return sum
end

-- A route for the picture: E.ROWS booleans (true = went right) with exactly slot - 1 rights, in an order that
-- depends only on `seed` (the round number), so every client draws the same fall. Cosmetic: the slot is what counts.
function E.Path(slot, seed)
    local path, rights = {}, slot - 1
    for i = 1, E.ROWS do path[i] = i <= rights end
    local x = ((tonumber(seed) or 0) * 1664525 + 1013904223) % 4294967296
    for i = E.ROWS, 2, -1 do                               -- Fisher-Yates with a small deterministic generator (exact in doubles)
        x = (x * 1664525 + 1013904223) % 4294967296
        local j = math.floor(x / 65536) % i + 1
        path[i], path[j] = path[j], path[i]
    end
    return path
end

------------------------------------------------------------------------------------------
-- Betting
------------------------------------------------------------------------------------------

function E.PlaceBet(t, name, round, bet, ref)
    local m = t.members[name]
    if not m or m.status ~= "seated" then return nil, "not_seated" end
    if ref ~= nil then
        for _, b in ipairs(m.bets) do if b.ref == ref then return b, nil, true end end
    end
    if t.status ~= "betting" or round ~= t.round then return nil, "round_closed" end
    if type(bet) ~= "table" or bet.kind ~= "drop" or not wholeSilver(bet.amount) or bet.amount <= 0
        or not E.ValidRisk(bet.pick) then return nil, "bad_bet" end
    if #m.bets > 0 then return nil, "bad_bet" end
    if bet.amount < t.minBet then return nil, "min_bet", t.minBet end
    if bet.amount > t.maxBet then return nil, "max_bet", t.maxBet end
    if m.balance < bet.amount then return nil, "no_balance", m.balance end
    local stored = { id = t.nextBetId, ref = ref, kind = "drop", amount = bet.amount, pick = bet.pick }
    t.nextBetId = t.nextBetId + 1
    m.balance = m.balance - bet.amount
    m.bets[#m.bets + 1] = stored
    touch(t)
    return stored
end

function E.ClearBets(t, name, round)
    local m = t.members[name]
    if not m or m.status ~= "seated" then return nil, "not_seated" end
    if t.status ~= "betting" or round ~= t.round then return nil, "round_closed" end
    local back = 0
    for _, b in ipairs(m.bets) do back = back + b.amount end
    Casino.Refund(m)
    if back > 0 then touch(t) end
    return back
end

------------------------------------------------------------------------------------------
-- The drop
------------------------------------------------------------------------------------------

-- Betting stops; the glue waits E.ROLL_SECONDS, then calls Finish.
function E.Roll(t, now)
    if t.status ~= "betting" then return nil, "not_betting" end
    local any = false
    for _, name in ipairs(Casino.Seated(t)) do
        if #t.members[name].bets > 0 then any = true end
    end
    if not any then return nil, "no_bets" end
    t.status = "rolling"
    t.rollAt = now
    t.autoAt = nil
    touch(t)
    return true
end

-- Drop the ball (rng(n) returns 1..n), pay everyone, record the slot and open the next round. Returns the result
-- record (the same shape as a roulette result: `number` is the slot, 1..SLOTS).
function E.Finish(t, rng, now)
    if t.status ~= "rolling" then return nil, "not_rolling" end
    rng = rng or math.random
    local rights = 0
    for _ = 1, E.ROWS do
        if rng(2) == 2 then rights = rights + 1 end
    end
    local slot = rights + 1
    local results = {}
    for _, name in ipairs(Casino.Seated(t)) do
        local m = t.members[name]
        if #m.bets > 0 then
            local staked, returned, bets = 0, 0, {}
            for i, b in ipairs(m.bets) do
                local win = E.Payout(b.amount, b.pick, slot)
                staked, returned = staked + b.amount, returned + win
                bets[i] = { kind = b.kind, amount = b.amount, pick = b.pick, id = b.id, win = win }
            end
            m.balance = m.balance + returned
            m.bets = {}
            results[#results + 1] = { name = name, net = returned - staked, balance = m.balance, bets = bets }
        end
    end
    table.insert(t.history, 1, slot)
    while #t.history > Casino.HISTORY_KEEP do table.remove(t.history) end
    t.lastResult = { round = t.round, number = slot, results = results, at = now }
    t.round = t.round + 1
    t.status = "betting"
    t.rollAt = nil
    touch(t)
    return t.lastResult
end

-- After a reload: a drop that never finished is cancelled and the bets returned.
function E.Recover(t)
    if t.status == "rolling" then
        for _, m in pairs(t.members) do Casino.Refund(m) end
        t.status = "betting"
        t.rollAt = nil
        touch(t)
    end
end

return E
