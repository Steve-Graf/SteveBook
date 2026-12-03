-- UI/Plinko.lua: the plinko window (SPEC §11d), opened from the casino window's Play vs button. Only draws and
-- wires: the board's rules and pay tables are Plinko.lua, the bet is CasinoNet.PlinkoBet.
-- The slot is drawn the moment the bet is in; this window then plays a short picture of a ball falling into it
-- (Plinko.Path), holds back the payout until it lands, and shows the result.
-- Exposes ns.UI.Plinko = { Open, IsOpen, Refresh, Drop, SetRisk, SetStake, Animating }.
local ADDON, ns = ...
ns.UI = ns.UI or {}

local K = ns.UI.Casino.Kit
local Client, CN, Plinko, Odds = ns.CasinoClient, ns.CasinoNet, ns.Plinko, ns.Odds
local button, label, editBox, paint, at, panel, glow, playerWindow = K.button, K.label, K.editBox, K.paint, K.at, K.panel, K.glow, K.playerWindow
local COL, MUTED, GOLD, GREEN, RED, GREY, money, STAKE_BUTTONS = K.COL, K.MUTED, K.GOLD, K.GREEN, K.RED, K.GREY, K.money, K.STAKE_BUTTONS

local UI = {}
ns.UI.Plinko = UI

local P = {}                                   -- widgets and state
local code                                     -- the table this window is showing
local risk = 2                                 -- 1 low, 2 medium, 3 high

-- The board: pegs in a triangle (row i has i pegs), a strip of slots under the last row.
local BOARD_W, BOARD_H = 346, 296
local DX, DY, TOP = 26, 20, 24                 -- peg spacing across and down; y of the first row
local CX = BOARD_W / 2
local SLOT_Y = TOP + (Plinko.ROWS - 1) * DY + 20
local STEP = 0.16                              -- seconds the ball takes to go from one row to the next

local function signed(c) return (c >= 0 and GREEN .. "+" or RED .. "-") .. money(math.abs(c)) .. "|r" end
local function mult(m) return ("%g"):format(m) end                 -- 0.45, 1, 1.1, 33

local function tableNow()
    local d = SteveBookDB
    return code and d and d.casinoCache and Client.Table(d.casinoCache, code) or nil
end

local function message(text)
    P.message = text or ""
    if P.msg then P.msg:SetText(P.message) end
end

local function slotX(slot) return CX + (slot - (Plinko.SLOTS + 1) / 2) * DX end

-- What a slot looks like for a pay: red under 1x, plain around 1x, greener and then golder the more it pays.
local function slotColor(m)
    if m < 1 then return 0.45, 0.13, 0.10 end
    if m < 2 then return 0.22, 0.30, 0.16 end
    if m < 10 then return 0.16, 0.48, 0.18 end
    return 0.62, 0.50, 0.10
end

local function paintSlots()
    for slot = 1, Plinko.SLOTS do
        local s = P.slots[slot]
        local m = Plinko.Multiplier(risk, slot)
        if P.landed == slot then
            paint(s.bg, 1, 0.82, 0, 1)
            s.text:SetText("|cff000000" .. mult(m) .. "|r")
        else
            paint(s.bg, slotColor(m))
            s.text:SetText("|cffffffff" .. mult(m) .. "|r")
        end
    end
end

-- The ball's route as points: where it starts, where it is after each row, and the middle of its slot.
local function waypoints(path, slot)
    local pts = { { x = CX, y = TOP - 14 } }
    local x = CX
    for i, right in ipairs(path) do
        x = x + (right and DX / 2 or -DX / 2)
        pts[#pts + 1] = { x = x, y = TOP + (i - 1) * DY + 6 }
    end
    pts[#pts + 1] = { x = slotX(slot), y = SLOT_Y + 13 }
    return pts
end

local function placeBall(x, y)
    P.ball:ClearAllPoints()
    P.ball:SetPoint("CENTER", P.board, "TOPLEFT", x, -y)
end

local function finishAnimation()
    local a = P.anim
    P.anim = nil
    P.frame:SetScript("OnUpdate", nil)
    if a then
        P.landed = a.slot
        placeBall(slotX(a.slot), SLOT_Y + 13)
    end
    paintSlots()
    UI.Refresh()
end

local function onUpdate(_, dt)
    local a = P.anim
    if not a then return end
    a.t = a.t + (dt or 0)
    local segments = #a.pts - 1
    local seg = math.floor(a.t / STEP) + 1
    if seg > segments then return finishAnimation() end
    local f = (a.t - (seg - 1) * STEP) / STEP
    local p, q = a.pts[seg], a.pts[seg + 1]
    placeBall(p.x + (q.x - p.x) * f, p.y + (q.y - p.y) * f)
end

local function startAnimation(tc, last)
    local mine = Client.MyResult(tc, tc.me)
    local b = mine and mine.bets and mine.bets[1]
    local path = Plinko.Path(last.number, last.round)
    P.landed = nil
    P.anim = { slot = last.number, t = 0, pts = waypoints(path, last.number), hold = b and (mine.net + b.amount) or 0 }
    if b and Plinko.ValidRisk(b.pick) then risk = b.pick end
    paintSlots()
    placeBall(P.anim.pts[1].x, P.anim.pts[1].y)
    P.ball:Show()
    P.frame:SetScript("OnUpdate", onUpdate)
end

function UI.Animating() return P.anim ~= nil end

function UI.SetRisk(n)
    if not Plinko.ValidRisk(n) then return end
    risk = n
    if not P.anim then P.landed = nil end
    paintSlots()
    UI.Refresh()
end

function UI.SetStake(copper)
    if P.amountBox then P.amountBox:SetText(money(copper)) end
    UI.Refresh()
end

function UI.Drop()
    local stake = Odds.ParseMoney(P.amountBox:GetText() or "")
    if not stake or stake <= 0 then return message(RED .. "Enter a stake like 5s.|r") end
    local ok, err = CN.PlinkoBet(code, stake, risk)
    message(ok and "" or (RED .. err .. "|r"))
    UI.Refresh()
end

local function build()
    local f, body = playerWindow("SteveBookCasinoPlinkoFrame", 560, 484, "SteveBook Casino")
    P.frame, P.body = f, body
    P.head = label(body, "GameFontNormalLarge"); at(P.head, body, 14, 8); P.head:SetWidth(260)
    P.status = label(body, "GameFontHighlight"); at(P.status, body, 14, 32); P.status:SetWidth(520)
    P.balance = label(body, "GameFontHighlight", "RIGHT"); at(P.balance, body, 200, 10); P.balance:SetWidth(334)

    -- the board
    P.board = panel(body, 14, 60, BOARD_W, BOARD_H, COL.panel, COL.line)
    for i = 1, Plinko.ROWS do
        for j = 1, i do
            local peg = P.board:CreateTexture(nil, "ARTWORK")
            peg:SetSize(5, 5)
            peg:SetPoint("CENTER", P.board, "TOPLEFT", CX + (j - (i + 1) / 2) * DX, -(TOP + (i - 1) * DY))
            paint(peg, 0.72, 0.68, 0.58)
        end
    end
    P.slots = {}
    for slot = 1, Plinko.SLOTS do
        local s = {}
        s.bg = P.board:CreateTexture(nil, "ARTWORK")
        s.bg:SetSize(DX - 2, 24)
        s.bg:SetPoint("TOPLEFT", P.board, "TOPLEFT", slotX(slot) - (DX - 2) / 2, -SLOT_Y)
        s.text = P.board:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        s.text:SetPoint("CENTER", P.board, "TOPLEFT", slotX(slot), -(SLOT_Y + 12))
        P.slots[slot] = s
    end
    P.ball = P.board:CreateTexture(nil, "OVERLAY")
    P.ball:SetSize(11, 11)
    paint(P.ball, 1, 0.82, 0)
    P.ball:Hide()

    -- risk, what it means, the last drop, my drops
    local rl = label(body, "GameFontNormal"); at(rl, body, 372, 62); rl:SetText("Risk")
    P.risks = {}
    local rx = 372
    for i, name in ipairs(Plinko.RISKS) do
        P.risks[i] = button(body, name, i == 2 and 56 or 48, function() UI.SetRisk(i) end, 22)
        at(P.risks[i], body, rx, 82)
        rx = rx + (i == 2 and 60 or 52)
    end
    P.info = label(body, "GameFontHighlightSmall"); at(P.info, body, 372, 112); P.info:SetWidth(166)
    P.info:SetWordWrap(true); P.info:SetJustifyV("TOP"); P.info:SetHeight(70)
    P.verdict = label(body, "GameFontHighlight"); at(P.verdict, body, 372, 186); P.verdict:SetWidth(166)
    P.verdict:SetWordWrap(true); P.verdict:SetJustifyV("TOP"); P.verdict:SetHeight(34)
    local hp = panel(body, 372, 224, 166, 152, COL.panel, COL.line)
    local hl = label(hp, "GameFontNormal"); at(hl, hp, 8, 6); hl:SetText("Your last drops")
    P.history = label(hp, "GameFontHighlightSmall"); at(P.history, hp, 8, 26); P.history:SetWidth(150)
    P.history:SetWordWrap(true); P.history:SetJustifyV("TOP"); P.history:SetHeight(122)

    -- stake and the drop button
    local sl = label(body, "GameFontNormal"); at(sl, body, 14, 372); sl:SetText("Stake")
    P.amountBox = editBox(body, 70, money(Odds.STAKE_STEP), 12); at(P.amountBox, body, 60, 368)
    P.amountBox:SetScript("OnTextChanged", function(_, userInput) if userInput then UI.Refresh() end end)
    local qx = 140
    for _, v in ipairs(STAKE_BUTTONS) do
        local b = button(body, money(v), 46, function() UI.SetStake(v) end, 22)
        at(b, body, qx, 368); qx = qx + 50
    end
    P.drop = button(body, "Drop the ball", 200, function() UI.Drop() end, 36); at(P.drop, body, 14, 402)
    P.msg = label(body, "GameFontHighlight"); at(P.msg, body, 226, 410); P.msg:SetWidth(310); P.msg:SetWordWrap(true)

    f:SetScript("OnShow", function()
        if code then CN.Sync(code) end
        UI.Refresh()
    end)
    paintSlots()
end

function UI.Refresh()
    if not (P.frame and P.frame:IsShown()) then return end
    local tc = tableNow()
    if not tc then P.frame:Hide(); return end
    local st = tc.state

    -- a new result: play the fall
    local last = tc.lastResult
    if last and last.number and last.round ~= P.seenRound then
        P.seenRound = last.round
        startAnimation(tc, last)
    end

    P.head:SetText(tc.name or "Plinko")
    local statusText
    if not st then statusText = GOLD .. "Waiting for the table...|r"
    elseif P.anim then statusText = GOLD .. "The ball is falling...|r"
    else
        statusText = GREEN .. "Place your bet|r" .. MUTED .. ("   Round %d   %s to %s   about %d%% back"):format(
            st.round, money(st.minBet), money(st.maxBet), math.floor(Plinko.ReturnToPlayer(risk) * 100 + 0.5)) .. "|r"
    end
    P.status:SetText(statusText)
    local chips = (tc.balance or 0) - (P.anim and P.anim.hold or 0)             -- the payout appears when the ball lands
    P.balance:SetText(("Chips %s%s|r   %son the table %s|r"):format(GOLD, money(chips), MUTED, money(Client.Staked(tc)))
        .. (tc.house and ("   " .. K.houseNote(tc.house)) or ""))

    for i, b in ipairs(P.risks) do b:SetText(i == risk and (GOLD .. Plinko.RISKS[i] .. "|r") or Plinko.RISKS[i]) end
    local best, winning = 0, 0
    for slot = 1, Plinko.SLOTS do
        best = math.max(best, Plinko.Multiplier(risk, slot))
        if Plinko.Multiplier(risk, slot) > 1 then winning = winning + Plinko.Chance(slot) end
    end
    P.info:SetText(MUTED .. ("%s risk: the best slot pays %sx. The ball ends above 1x in about %d drops out of 100."):format(
        Plinko.RISKS[risk], mult(best), math.floor(winning * 100 + 0.5)) .. "|r")

    local mine = last and last.number and Client.MyResult(tc, tc.me)
    if mine and not P.anim then
        local b = mine.bets and mine.bets[1]
        local m = b and Plinko.Multiplier(b.pick, last.number)
        P.verdict:SetText(((mine.net > 0) and GREEN or (mine.net < 0 and RED or "|cffdddddd")) .. (m and (mult(m) .. "x") or "") .. "|r   " .. signed(mine.net))
    else
        P.verdict:SetText("")
    end

    local lines = {}
    for i, d in ipairs(tc.drops or {}) do
        if not (P.anim and i == 1) then
            local m = d.risk and Plinko.Multiplier(d.risk, d.slot)
            lines[#lines + 1] = ("%s%sx|r  %s"):format(d.net > 0 and GREEN or RED, m and mult(m) or "?", signed(d.net))
        end
    end
    P.history:SetText(#lines > 0 and table.concat(lines, "\n") or (GREY .. "no drops yet|r"))

    local stake = Odds.ParseMoney(P.amountBox:GetText() or "")
    local can = Client.CanBet(tc) and Client.Staked(tc) == 0 and stake ~= nil and stake > 0 and not P.anim
    if can then P.drop:Enable() else P.drop:Disable() end
    glow(P.drop, can)
    local hint = ""
    if (P.message or "") ~= "" then hint = P.message
    elseif tc.status == "seated" and st and st.status == "betting" and not P.anim then
        hint = MUTED .. "Pick a risk and a stake, then press Drop. The ball is dropped as soon as you do.|r"
    end
    P.msg:SetText(hint)
end

function UI.Open(tableCode)
    code = ns.Protocol.CanonicalCode(tableCode)
    if not P.frame then build() end
    local tc = tableNow()
    P.seenRound = tc and tc.lastResult and tc.lastResult.round or nil      -- an old result is not replayed
    P.anim, P.landed = nil, nil
    P.frame:SetScript("OnUpdate", nil)
    P.ball:Hide()
    paintSlots()
    message("")
    P.frame:Show()
    UI.Refresh()
end

function UI.IsOpen(tableCode)
    return code ~= nil and code == ns.Protocol.CanonicalCode(tableCode) and P.frame ~= nil and P.frame:IsShown()
end
