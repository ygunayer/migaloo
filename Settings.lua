-- Migaloo: settings page of the main window
local _, FF = ...

local floor = math.floor

local DEFS = {
  { header = "Buying" },
  { key = "buyMode", label = "Buy strategy", type = "choice",
    choices = { { "profitable", "Profitable only" }, { "clear", "Clear the way" } },
    tip = "Profitable only: buy units under break-even.\nClear the way: buy everything cheaper than your relist price, " ..
      "including some above break-even, as long as the total still makes a profit (a market reset)." },
  { key = "maxAheadShare", label = "Allowed cheaper units", type = "percent", suffix = "% of buy",
    tip = "After buying, units still listed cheaper than your relist price sell before yours. If there are more than " ..
      "this share of what you buy, it isn't counted as a flip. 0 = none allowed." },
  { key = "minProfitPerUnit", label = "Min profit per unit", type = "money",
    tip = "Only buy units that earn at least this much each (under Profitable only)." },
  { key = "reserve", label = "Keep in reserve", type = "money",
    tip = "Gold that's never counted as available for buying." },
  { header = "Selling" },
  { key = "maxOverMarket", label = "Relist at most", type = "number", suffix = "x market",
    tip = "Relist prices above market value x this are treated as unrealistic and never picked as a target." },
  { key = "undercut", label = "Undercut peak by", type = "money",
    tip = "Relist this much below the peak price. Doesn't apply to your own target price." },
  { key = "ahCut", label = "AH cut", type = "percent", suffix = "%",
    tip = "Share of the sale price the auction house keeps." },
  { key = "depositRate", label = "Deposit", type = "percent", suffix = "% of vendor",
    tip = "Deposit per unit when posting, as a share of the vendor sell price. You get it back unless you cancel " ..
      "the auction; only needed to check you can afford a flip." },
  { header = "Market price" },
  { key = "marketStat", label = "Market price is the", type = "choice",
    choices = { { "median", "Median" }, { "mean", "Mean" }, { "min", "Min" }, { "max", "Max" }, { "latest", "Latest" } },
    tip = "Which price from the item's history counts as its market value (used for the realism check).\n" ..
      "History has one price per day: the lowest buyout seen that day.\n" ..
      "Median: the middle day. Mean: the average. Min / Max: the cheapest / most expensive day. " ..
      "Latest: the newest day." },
  { key = "marketMaxAge", label = "Ignore prices older than", type = "number", suffix = "days",
    tip = "Price history older than this is stale and isn't used." },
  { header = "Flip Finder" },
  { key = "finderMaxAge", label = "Scan is stale after", type = "number", suffix = "hours",
    tip = "Flip Finder warns when its auction house scan is older than this." },
  { key = "finderMinProfit", label = "Min profit per flip", type = "money",
    tip = "Flip Finder only lists flips that earn at least this much in total." },
  { header = "Peaks" },
  { key = "peakShare", label = "Min share of listings", type = "percent", suffix = "%",
    tip = "A price level is a peak if it holds at least this share of everything listed." },
  { key = "minPeakUnits", label = "Min units", type = "number", suffix = "units",
    tip = "...and at least this many units (commodities)." },
  { key = "maxPeaks", label = "Peaks to mark", type = "number",
    tip = "How many peaks to mark at most." },
  { header = "Display" },
  { key = "overlays", label = "Mark rows on Blizzard's Buy tab", type = "bool",
    tip = "Show the same colours and tags on the auction house's own Buy tab." },
  { header = "Debug" },
  { key = "debugHideNames", label = "Hide player names", type = "bool",
    tip = "Show \"<Class> Alt\" instead of your characters' names everywhere in Migaloo. For screenshots." },
  { key = "debugFakeGold", label = "Randomize gold amounts", type = "bool",
    tip = "Show made-up gold for each character (always the same amount per character) in the ledger, " ..
      "the Characters page and the footer. Only the display changes; buying still uses your real gold." },
  { label = "Take screenshots", type = "action", button = "Take",
    run = function() if FF.TakeScreenshots then FF.TakeScreenshots() end end,
    tip = "Shows each Migaloo window in turn on a plain background and takes a game screenshot of it: " ..
      "Ledger, Characters, Legend and Settings, plus Flipper and Flip Finder if the auction house is open. " ..
      "Then /reload and run tools\\crop-screenshots.ps1 to cut them out." },
}

local ROW_H = 30
local CW = 560 -- settings column width inside the page
local win
local controls = {}

local function Changed()
  if FF.Refresh then FF.Refresh() end
  if FF.UpdateLeftList then FF.UpdateLeftList() end
  if FF.RefreshLedger then FF.RefreshLedger() end
  if FF.RefreshChars then FF.RefreshChars() end
  if FF.UpdateFooter then FF.UpdateFooter() end
  if FF.UpdateFinder then FF.UpdateFinder() end
end

local function ChoiceLabel(def)
  for _, c in ipairs(def.choices) do if c[1] == FF.cfg[def.key] then return c[2] end end
  return tostring(FF.cfg[def.key])
end

local function ShowTip(owner, def)
  if not def.tip then return end
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  GameTooltip:AddLine(def.label)
  GameTooltip:AddLine(def.tip, 1, 1, 1, true)
  GameTooltip:Show()
end

local function AddTip(frame, def)
  frame:HookScript("OnEnter", function(self) ShowTip(self, def) end)
  frame:HookScript("OnLeave", GameTooltip_Hide)
end

local function EditBox(parent, width)
  local eb = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  eb:SetSize(width, 20)
  eb:SetAutoFocus(false)
  eb:SetJustifyH("RIGHT")
  eb:SetTextInsets(0, 7, 0, 0) -- keep the digits off the box's right edge
  eb:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  return eb
end

-- Gold / silver / copper boxes, each with its coin icon. Returns the holder and a refresh function.
local function MoneyControl(row, def)
  local holder = CreateFrame("Frame", nil, row)
  holder:SetHeight(20)
  local units = { { 10000, "Gold", 56, 7 }, { 100, "Silver", 32, 2 }, { 1, "Copper", 32, 2 } }
  local boxes, x = {}, 0
  for i, u in ipairs(units) do
    local eb = EditBox(holder, u[3])
    eb:SetNumeric(true)
    eb:SetMaxLetters(u[4])
    eb:SetPoint("LEFT", x + 6, 0) -- the template's left edge art sits ~5px outside
    local icon = holder:CreateTexture(nil, "ARTWORK")
    icon:SetSize(13, 13)
    icon:SetPoint("LEFT", eb, "RIGHT", 2, 0)
    icon:SetTexture("Interface\\MoneyFrame\\UI-" .. u[2] .. "Icon")
    x = x + 6 + u[3] + 2 + 13 + 6
    boxes[i] = eb
    AddTip(eb, def)
  end
  holder:SetWidth(x)

  local function Refresh()
    local v = floor(FF.cfg[def.key] or 0)
    boxes[1]:SetText(floor(v / 10000))
    boxes[2]:SetText(floor(v / 100) % 100)
    boxes[3]:SetText(v % 100)
  end
  local function Apply()
    local total = 0
    for i, u in ipairs(units) do total = total + (tonumber(boxes[i]:GetText()) or 0) * u[1] end
    if total ~= FF.cfg[def.key] then FF.cfg[def.key] = total; Changed() end
    Refresh()
  end
  for i, eb in ipairs(boxes) do
    eb:SetScript("OnEditFocusLost", Apply)
    eb:SetScript("OnEscapePressed", function(self) Refresh(); self:ClearFocus() end)
    eb:SetScript("OnTabPressed", function() boxes[i % #boxes + 1]:SetFocus() end)
  end
  return holder, Refresh
end

-- Number / percent box with a short suffix after it.
local function NumberControl(row, def)
  local holder = CreateFrame("Frame", nil, row)
  holder:SetHeight(20)
  local eb = EditBox(holder, 58)
  eb:SetPoint("LEFT", 6, 0)
  local width = 6 + 58
  if def.suffix then
    local sfx = holder:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    sfx:SetPoint("LEFT", eb, "RIGHT", 6, 0)
    sfx:SetTextColor(0.72, 0.72, 0.72)
    sfx:SetText(def.suffix)
    width = width + 6 + sfx:GetStringWidth()
  end
  holder:SetWidth(width)
  AddTip(eb, def)

  local isPct = def.type == "percent"
  local function Refresh()
    local v = FF.cfg[def.key] or 0
    eb:SetText(("%g"):format(isPct and floor(v * 10000 + 0.5) / 100 or v))
    eb:SetCursorPosition(0)
  end
  eb:SetScript("OnEditFocusLost", function(self)
    local n = tonumber(self:GetText())
    if n and n >= 0 then
      FF.cfg[def.key] = isPct and n / 100 or n
      Changed()
    end
    Refresh()
  end)
  eb:SetScript("OnEscapePressed", function(self) Refresh(); self:ClearFocus() end)
  return holder, Refresh
end

local function ChoiceControl(row, def)
  local b = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
  b:SetSize(130, 22)
  b:SetScript("OnClick", function(self)
    local idx = 1
    for i, c in ipairs(def.choices) do if c[1] == FF.cfg[def.key] then idx = i end end
    FF.cfg[def.key] = def.choices[idx % #def.choices + 1][1]
    self:SetText(ChoiceLabel(def))
    Changed()
  end)
  AddTip(b, def)
  return b, function() b:SetText(ChoiceLabel(def)) end
end

local function BoolControl(row, def)
  local cb = CreateFrame("CheckButton", nil, row, "UICheckButtonTemplate")
  cb:SetSize(26, 26)
  cb:SetScript("OnClick", function(self)
    FF.cfg[def.key] = self:GetChecked() and true or false
    Changed()
  end)
  AddTip(cb, def)
  return cb, function() cb:SetChecked(FF.cfg[def.key] and true or false) end
end

local function ActionControl(row, def)
  local b = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
  b:SetSize(130, 22)
  b:SetText(def.button or def.label)
  b:SetScript("OnClick", def.run)
  AddTip(b, def)
  return b, function() end
end

local BUILDERS = { money = MoneyControl, percent = NumberControl, number = NumberControl,
  choice = ChoiceControl, bool = BoolControl, action = ActionControl }

local function RefreshControls()
  for _, refresh in ipairs(controls) do refresh() end
end

-- Settings page of the main window.
local function CreatePage(page)
  win = page
  win:HookScript("OnShow", RefreshControls)

  local content = FF.CreateScrollArea(win, CW)
  local y = -4
  local alt = false
  for _, def in ipairs(DEFS) do
    if def.header then
      if y < -4 then y = y - 10 end
      local h = content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
      h:SetPoint("TOPLEFT", 0, y)
      h:SetText(def.header)
      local line = content:CreateTexture(nil, "ARTWORK")
      line:SetColorTexture(1, 0.82, 0, 0.25); line:SetHeight(1)
      line:SetPoint("LEFT", h, "RIGHT", 6, 0); line:SetPoint("RIGHT", content, "RIGHT", 0, 0)
      y = y - 22
      alt = false
    else
      local row = CreateFrame("Frame", nil, content)
      row:SetSize(CW, ROW_H)
      row:SetPoint("TOPLEFT", 0, y)
      local stripe = row:CreateTexture(nil, "BACKGROUND")
      stripe:SetAllPoints(); stripe:SetColorTexture(1, 1, 1, alt and 0.04 or 0)
      alt = not alt
      local label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
      label:SetPoint("LEFT", 6, 0)
      label:SetText(def.label)
      row:EnableMouse(true)
      row:SetScript("OnEnter", function(self) ShowTip(self, def) end)
      row:SetScript("OnLeave", GameTooltip_Hide)

      local widget, refresh = BUILDERS[def.type](row, def)
      widget:SetPoint("RIGHT", row, "RIGHT", def.type == "bool" and 0 or -4, 0)
      table.insert(controls, refresh)
      y = y - ROW_H
    end
  end

  y = y - 16
  local reset = CreateFrame("Button", nil, content, "UIPanelButtonTemplate")
  reset:SetSize(150, 22)
  reset:SetPoint("TOPLEFT", 0, y)
  reset:SetText("Reset to defaults")
  reset:SetScript("OnClick", function()
    for k, v in pairs(FF.defaults) do FF.cfg[k] = v end
    RefreshControls()
    Changed()
  end)
  y = y - 30
  local note = content:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  note:SetPoint("TOPLEFT", 0, y)
  note:SetWidth(CW)
  note:SetJustifyH("LEFT")
  note:SetText("Changes apply right away. Hover a setting for what it does. Scan again to update favorites.")
  y = y - note:GetStringHeight() - 6

  content:SetHeight(-y)
end

FF.RegisterPage("settings", { label = "Settings", order = 4, icon = "Interface\\Icons\\INV_Misc_Gear_01",
  build = CreatePage })

function FF.ToggleSettings() FF.TogglePage("settings") end
