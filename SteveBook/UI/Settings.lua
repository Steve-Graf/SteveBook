-- UI/Settings.lua: the settings window (SPEC §13). /book settings, or the Settings button in the bet window.
-- Only draws and wires: the settings and their defaults are Settings.lua, the flight path check is Taxi.lua.
-- Exposes ns.UI.Settings = { Show, Hide, Toggle, Refresh }.
local ADDON, ns = ...
ns.UI = ns.UI or {}

local K = ns.UI.Casino.Kit
local S = ns.Settings
local button, label = K.button, K.label
local GOLD, GREEN, RED, GREY = K.GOLD, K.GREEN, K.RED, K.GREY

local UI = {}
ns.UI.Settings = UI

local WIN_W, ROW_H, PAD = 440, 34, 16
local frame
local rows = {}

local function value(key) return S.Get(SteveBookDB, key) end

function UI.Refresh()
    if not frame then return end
    for _, r in ipairs(rows) do
        local on = value(r.key)
        r.button:SetText(on and (GREEN .. "On|r") or (RED .. "Off|r"))
    end
end

local function build()
    frame = CreateFrame("Frame", "SteveBookSettingsFrame", UIParent, "BasicFrameTemplateWithInset")
    if UISpecialFrames then table.insert(UISpecialFrames, "SteveBookSettingsFrame") end      -- Escape closes it
    frame:SetSize(WIN_W, 96 + #S.LIST * ROW_H)
    frame:SetPoint("CENTER")
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:SetClampedToScreen(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetFrameStrata("HIGH")
    frame:Hide()

    local title = label(frame, "GameFontNormal", "CENTER")
    title:SetPoint("TOP", 0, -5)
    title:SetText("SteveBook settings")

    local y = 36
    for _, s in ipairs(S.LIST) do
        local text = label(frame, "GameFontHighlight", "LEFT")
        text:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -(y + 5))
        text:SetWidth(WIN_W - 2 * PAD - 80)
        text:SetText(s.label)
        local b = button(frame, "", 60, function()
            S.Toggle(SteveBookDB, s.key)
            UI.Refresh()
        end, 24)
        b:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PAD, -y)
        rows[#rows + 1] = { key = s.key, button = b, text = text }
        y = y + ROW_H
    end

    local note = label(frame, "GameFontHighlightSmall", "LEFT")
    note:SetPoint("TOPLEFT", frame, "TOPLEFT", PAD, -(y + 8))
    note:SetWidth(WIN_W - 2 * PAD)
    note:SetText(GREY .. "Everything here is off until you turn it on. A window opens when you get on a flight path; nothing changes when you land.|r")
end

function UI.Show()
    if not frame then build() end
    frame:Show()
    UI.Refresh()
end

function UI.Hide() if frame then frame:Hide() end end

function UI.Toggle()
    if frame and frame:IsShown() then UI.Hide() else UI.Show() end
end
