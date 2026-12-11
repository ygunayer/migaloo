-- Migaloo: core (config, events, helpers, slash commands)
local ADDON, FF = ...
_G.Migaloo = FF
FF.MEDIA = "Interface\\AddOns\\Migaloo\\media\\"

FF.defaults = {
  ahCut            = 0.05,  -- auction house cut on sales
  depositRate      = 0.05,  -- deposit = vendor sell price * this, per unit
  peakShare        = 0.10,  -- a price level is a "peak" if it holds >= this share of all listed units...
  minPeakUnits     = 100,   -- ...and at least this many units
  maxPeaks         = 6,     -- mark at most this many peaks (cheapest first)
  undercut         = 0,     -- copper to undercut the peak by when relisting (0 = sell at the peak price)
  minProfitPerUnit = 1,     -- only count units that earn at least this much copper each
  reserve          = 0,     -- copper to keep untouched when working out what you can afford
  overlays         = true,  -- mark rows in Blizzard's commodity list
  maxOverMarket    = 1.25,  -- a relist price above market value x this is "unrealistic"
  buyMode          = "profitable", -- "profitable": only units under break-even; "clear": everything cheaper than your price
  maxAheadShare    = 0.10,  -- after buying, units still cheaper than you may be at most this share of what you bought
  marketStat       = "median", -- which statistic is the market value: min, mean, median, max, latest
  marketMaxAge     = 30,    -- days; older price history is stale and ignored
  finderMaxAge     = 24,    -- hours; Flip Finder warns when its scan is older than this
  finderMinProfit  = 10000, -- copper; Flip Finder lists only flips earning at least this in total
  debugHideNames   = false, -- show "<Class> Alt" instead of character names (for screenshots)
  debugFakeGold    = false, -- show made-up (but stable) gold amounts for characters
}

FF.cfg = {}

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local eventFrame = CreateFrame("Frame")
local handlers = {}

function FF.On(event, fn)
  if not handlers[event] then
    handlers[event] = {}
    -- Unknown events error on modern clients; don't let one bad name break the addon.
    pcall(eventFrame.RegisterEvent, eventFrame, event)
  end
  table.insert(handlers[event], fn)
end

eventFrame:SetScript("OnEvent", function(_, event, ...)
  local list = handlers[event]
  if not list then return end
  for _, fn in ipairs(list) do
    local ok, err = pcall(fn, ...)
    if not ok then geterrorhandler()(err) end
  end
end)

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
function FF.Print(...)
  print("|cff9fd8ffMigaloo|r:", ...)
end

local floor = math.floor

-- Money with coin icons, like Blizzard's: 1[g] 2[s] 3[c]
local GOLD = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
local SILVER = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"
local COPPER = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"

function FF.Money(copper)
  copper = floor((copper or 0) + 0.5)
  local sign = ""
  if copper < 0 then sign = "-"; copper = -copper end
  local g = floor(copper / 10000)
  local s = floor(copper / 100) % 100
  local c = copper % 100
  if g > 0 then
    return ("%s%s%s %d%s %d%s"):format(sign, BreakUpLargeNumbers(g), GOLD, s, SILVER, c, COPPER)
  elseif s > 0 then
    return ("%s%d%s %d%s"):format(sign, s, SILVER, c, COPPER)
  end
  return ("%s%d%s"):format(sign, c, COPPER)
end

-- Rounded for tight spaces: whole gold from 100g, gold + silver from 1g.
function FF.MoneyShort(copper)
  copper = floor((copper or 0) + 0.5)
  local a = math.abs(copper)
  local sign = copper < 0 and "-" or ""
  if a >= 1000000 then
    return ("%s%s%s"):format(sign, BreakUpLargeNumbers(floor(a / 10000)), GOLD)
  elseif a >= 10000 then
    return ("%s%d%s %d%s"):format(sign, floor(a / 10000), GOLD, floor(a / 100) % 100, SILVER)
  end
  return FF.Money(copper)
end

---------------------------------------------------------------------------
-- Debug mode (Settings > Debug), for screenshots:
-- character names become "<Class> Alt", and character gold becomes made-up but stable amounts.
---------------------------------------------------------------------------
function FF.ShortName(ck) return (ck and ck:match("^([^%-]+)")) or ck or "?" end

function FF.DisplayName(ck, class)
  if not FF.cfg.debugHideNames then return FF.ShortName(ck) end
  local chars = FF.db and FF.db.chars or {}
  class = class or (chars[ck] and chars[ck].class)
  local label = class and LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[class] or "Unknown"
  -- two characters of the same class: "Warrior Alt", "Warrior Alt 2"
  local same = {}
  for k, c in pairs(chars) do if c.class == class then same[#same + 1] = k end end
  table.sort(same)
  local n = 1
  for i, k in ipairs(same) do if k == ck then n = i end end
  return label .. " Alt" .. (n > 1 and (" " .. n) or "")
end

function FF.CharMoney(ck, money)
  if not FF.cfg.debugFakeGold or not ck then return money end
  local h = 7
  for i = 1, #ck do h = (h * 31 + ck:byte(i)) % 2147483647 end
  return (3 + h % 240) * 10000 + floor(h / 240) % 100 * 100 + floor(h / 24000) % 100
end

-- Same without colours, for edit boxes: 1g2s3c
function FF.MoneyPlain(copper)
  copper = floor(copper or 0)
  local g, s, c = floor(copper / 10000), floor(copper / 100) % 100, copper % 100
  local out = ""
  if g > 0 then out = out .. g .. "g" end
  if s > 0 then out = out .. s .. "s" end
  if c > 0 or out == "" then out = out .. c .. "c" end
  return out
end

function FF.Num(n)
  return BreakUpLargeNumbers(floor((n or 0) + 0.5))
end

local GetInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo

-- Item names the client hasn't cached yet are requested from the server; the
-- lists redraw when they arrive (GET_ITEM_INFO_RECEIVED below).
local requested = {}

-- Remember name -> item ID for every item we've seen, so ledger entries recorded by
-- name only (sales from mail) can still show their icon.
function FF.RememberName(name, itemID)
  if name and itemID and FF.db and not name:find("|c", 1, true) then
    FF.db.nameIDs = FF.db.nameIDs or {}
    FF.db.nameIDs[name] = itemID
  end
end

function FF.ItemName(itemID)
  if not itemID then return "?" end
  local name = GetInfo(itemID)
  if not name and C_Item and C_Item.GetItemNameByID then name = C_Item.GetItemNameByID(itemID) end
  if not name and C_AuctionHouse and C_AuctionHouse.GetItemKeyInfo and C_AuctionHouse.MakeItemKey then
    local info = C_AuctionHouse.GetItemKeyInfo(C_AuctionHouse.MakeItemKey(itemID))
    name = info and info.itemName
  end
  if name then FF.RememberName(name, itemID); return name end
  if not requested[itemID] then
    requested[itemID] = true
    if C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(itemID) end
  end
  return "|cff999999Loading...|r"
end

-- Item ID from an item name (works for items the client has seen).
function FF.ItemIDFromName(name)
  if not name or name == "" then return nil end
  local known = FF.db and FF.db.nameIDs and FF.db.nameIDs[name]
  if known then return known end
  local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  local id = instant and instant(name)
  if id then return id end
  local link = select(2, GetInfo(name))
  return link and tonumber(link:match("item:(%d+)"))
end

-- "+1g 2s" in green / "-3s" in red
function FF.Signed(v)
  v = v or 0
  if v > 0 then return "|cff33ff33+|r" .. FF.Money(v) end
  if v < 0 then return "|cffff5555-|r" .. FF.Money(-v) end
  return FF.Money(0)
end

-- For saving in the ledger: never store the "Loading..." placeholder.
function FF.StoredName(itemID)
  local name = itemID and GetInfo(itemID)
  FF.RememberName(name, itemID)
  return name or ("item:" .. tostring(itemID))
end

local redrawQueued = false
local function RedrawNames()
  if redrawQueued then return end
  redrawQueued = true
  C_Timer.After(0.2, function()
    redrawQueued = false
    if FF.UpdateLeftList then FF.UpdateLeftList() end
    if FF.UpdateDetail then FF.UpdateDetail() end
    if FF.RefreshLedger then FF.RefreshLedger() end
  end)
end
FF.On("GET_ITEM_INFO_RECEIVED", RedrawNames)
FF.On("ITEM_KEY_ITEM_INFO_RECEIVED", RedrawNames)

-- Favorite star: one star from Blizzard's 2x2 star sheet (filled gold / empty).
-- Blizzard's own scroll bar (the one the auction house uses), driving a list we draw ourselves.
-- onScroll(pct) runs when the player drags or clicks the bar. Returns nil if the template is missing.
-- bar:FFSet(first, total, visible[, step]) syncs it: first shown item (0-based), item counts, wheel step.
function FF.CreateScrollBar(parent, onScroll)
  local bar
  for _, kind in ipairs({ "EventFrame", "Frame" }) do
    local ok, f = pcall(CreateFrame, kind, nil, parent, "WowTrimScrollBar")
    if ok and f and f.SetScrollPercentage then bar = f; break end
  end
  if not bar then return nil end
  local quiet = false
  local ev = (bar.Event and bar.Event.OnScroll) or "OnScroll"
  bar:RegisterCallback(ev, function(_, pct) if not quiet then onScroll(pct) end end, bar)
  function bar.FFSet(self, first, total, visible, step)
    quiet = true
    if total <= visible or visible <= 0 then
      self:SetVisibleExtentPercentage(1)
      self:SetScrollPercentage(0, true)
    else
      local range = total - visible
      self:SetVisibleExtentPercentage(visible / total)
      self:SetPanExtentPercentage(math.min(1, (step or 3) / range))
      self:SetScrollPercentage(math.min(1, first / range), true)
    end
    quiet = false
  end
  bar:FFSet(0, 0, 1)
  return bar
end

-- A window with the auction house's chrome (metal border, title bar, close button), no portrait.
-- portrait: optional texture path shown in the round portrait (otherwise no portrait).
function FF.StyledFrame(name, parent, title, portrait)
  local ok, f = pcall(CreateFrame, "Frame", name, parent, "ButtonFrameTemplate")
  if ok and f then
    local tex = f.GetPortrait and f:GetPortrait() or (f.PortraitContainer and f.PortraitContainer.portrait) or f.portrait
    if portrait and tex then
      if SetPortraitToTexture then SetPortraitToTexture(tex, portrait) else tex:SetTexture(portrait) end
    elseif ButtonFrameTemplate_HidePortrait then
      ButtonFrameTemplate_HidePortrait(f)
    end
    if ButtonFrameTemplate_HideButtonBar then ButtonFrameTemplate_HideButtonBar(f) end
    if f.Inset then
      f.Inset:ClearAllPoints()
      f.Inset:SetPoint("TOPLEFT", 4, -24)
      f.Inset:SetPoint("BOTTOMRIGHT", -6, 4)
    end
    if f.SetTitle then f:SetTitle(title) elseif f.TitleText then f.TitleText:SetText(title) end
  else
    f = CreateFrame("Frame", name, parent, "BackdropTemplate")
    f:SetBackdrop({
      bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
      edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
      edgeSize = 24, insets = { left = 6, right = 6, top = 6, bottom = 6 },
    })
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -2, -2)
    local t = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    t:SetPoint("TOP", 0, -10); t:SetText(title)
  end
  f:EnableMouse(true)
  return f
end

-- Scrollable content area inside a StyledFrame, with Blizzard's scroll bar on the right.
-- Returns the content frame (set its height after filling it) and a sync function.
function FF.CreateScrollArea(f, width, top)
  local scroll = CreateFrame("ScrollFrame", nil, f)
  scroll:SetPoint("TOPLEFT", 14, -(top or 32))
  scroll:SetPoint("BOTTOMRIGHT", -34, 10)
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(width, 1)
  scroll:SetScrollChild(content)
  local function MaxScroll() return math.max(0, content:GetHeight() - scroll:GetHeight()) end
  local bar = FF.CreateScrollBar(f, function(pct) scroll:SetVerticalScroll(pct * MaxScroll()) end)
  if bar then
    bar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 8, 0)
    bar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 8, 0)
  end
  local function Sync()
    scroll:SetVerticalScroll(math.min(scroll:GetVerticalScroll(), MaxScroll()))
    if bar then bar:FFSet(scroll:GetVerticalScroll(), content:GetHeight(), scroll:GetHeight(), 40) end
  end
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(self, delta)
    self:SetVerticalScroll(math.max(0, math.min(MaxScroll(), self:GetVerticalScroll() - delta * 40)))
    Sync()
  end)
  f:HookScript("OnShow", function() C_Timer.After(0, Sync) end)
  return content, Sync
end

-- Offset for a scroll percentage over a list of `total` items showing `visible`.
function FF.OffsetFor(pct, total, visible)
  local range = total - visible
  return range > 0 and math.floor(pct * range + 0.5) or 0
end

function FF.SetStar(tex, on)
  if on then tex:SetTexCoord(0, 0.5, 0, 0.5) else tex:SetTexCoord(0.5, 1, 0, 0.5) end
  tex:SetAlpha(on and 1 or 0.6)
end

function FF.VendorPrice(itemID)
  local sell = select(11, GetInfo(itemID))
  return sell or 0
end

function FF.Budget()
  return math.max(0, GetMoney() - (FF.cfg.reserve or 0))
end

-- "Name-Realm". On WoW Forever UnitFullName returns the character's last name where the
-- realm should be, so the realm comes from GetRealmName instead.
local function Realm()
  local r = (GetNormalizedRealmName and GetNormalizedRealmName()) or GetRealmName() or ""
  return (r:gsub("%s", ""))
end

function FF.CharKey()
  return (UnitName("player") or "?") .. "-" .. Realm()
end

-- Earlier versions keyed characters as "Name-LastName". When a character logs in, move its
-- saved gold/auctions and its ledger entries over to the new key.
local function MigrateCharKey()
  local name, old = UnitFullName("player")
  if not (name and old and old ~= "" and FF.db) then return end
  local oldKey = name .. "-" .. old:gsub("%s", "")
  local newKey = FF.CharKey()
  if oldKey == newKey then return end
  local chars = FF.db.chars
  if chars and chars[oldKey] then
    local o, n = chars[oldKey], chars[newKey] or {}
    for k, v in pairs(o) do if n[k] == nil then n[k] = v end end
    chars[newKey], chars[oldKey] = n, nil
  end
  for _, e in ipairs(FF.db.ledger or {}) do
    if e.char == oldKey then e.char = newKey end
  end
  if FF.RefreshLedger then FF.RefreshLedger() end
end

FF.On("PLAYER_ENTERING_WORLD", function()
  C_Timer.After(2, MigrateCharKey) -- the last name isn't always known right at login
end)

---------------------------------------------------------------------------
-- Init
---------------------------------------------------------------------------
FF.On("ADDON_LOADED", function(name)
  if name ~= ADDON then return end
  MigalooDB = MigalooDB or {}
  MigalooDB.config = MigalooDB.config or {}
  MigalooDB.ledger = MigalooDB.ledger or {}
  MigalooDB.history = MigalooDB.history or {}
  MigalooDB.targets = MigalooDB.targets or {}     -- [itemID] = your own relist price
  MigalooDB.favorites = MigalooDB.favorites or {} -- list of item keys
  MigalooDB.watch = nil                               -- old fixed watchlist, replaced by favorites
  MigalooDB.config.alert = nil
  for k, v in pairs(FF.defaults) do
    if MigalooDB.config[k] == nil then MigalooDB.config[k] = v end
  end
  FF.cfg = MigalooDB.config
  FF.db = MigalooDB
  if FF.OnInit then FF.OnInit() end
end)

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local moneyKeys = { undercut = true, minProfitPerUnit = true, reserve = true, finderMinProfit = true }

local function ParseMoney(text)
  -- accepts "150", "1g50s", "2s", "1g 2s 3c"; returns nil if nothing readable
  text = (text or ""):lower():gsub("%s", "")
  if text == "" then return nil end
  if text:match("^%d+$") then return tonumber(text) end
  local g, s, c = text:match("(%d+)g"), text:match("(%d+)s"), text:match("(%d+)c")
  if not (g or s or c) then return nil end
  return (tonumber(g) or 0) * 10000 + (tonumber(s) or 0) * 100 + (tonumber(c) or 0)
end
FF.ParseMoney = ParseMoney

local function ShowConfig()
  FF.Print("settings (change with /flip set <key> <value>):")
  local keys = {}
  for k in pairs(FF.defaults) do table.insert(keys, k) end
  table.sort(keys)
  for _, k in ipairs(keys) do
    local v = FF.cfg[k]
    if moneyKeys[k] then v = FF.Money(v) end
    print("  " .. k .. " = " .. tostring(v))
  end
end

SLASH_MIGALOO1 = "/flip"
SLASH_MIGALOO2 = "/migaloo"
SlashCmdList.MIGALOO = function(msg)
  local cmd, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
  cmd = cmd:lower()
  if cmd == "" or cmd == "ledger" or cmd == "profit" then
    FF.ToggleLedger()
  elseif cmd == "panel" then
    FF.TogglePanel()
  elseif cmd == "config" or cmd == "settings" then
    FF.ToggleSettings()
  elseif cmd == "list" then
    ShowConfig()
  elseif cmd == "set" then
    local key, value = rest:match("^(%S+)%s+(.+)$")
    local realKey
    for k in pairs(FF.defaults) do if key and k:lower() == key:lower() then realKey = k end end
    if not realKey then FF.Print("unknown setting. /flip config lists them."); return end
    local default = FF.defaults[realKey]
    local parsed
    if type(default) == "boolean" then
      parsed = (value == "on" or value == "true" or value == "1")
    elseif moneyKeys[realKey] then
      parsed = ParseMoney(value)
    else
      parsed = tonumber(value)
    end
    if parsed == nil then FF.Print("couldn't read value: " .. value); return end
    FF.cfg[realKey] = parsed
    FF.Print(realKey .. " = " .. (moneyKeys[realKey] and FF.Money(parsed) or tostring(parsed)))
    if FF.Refresh then FF.Refresh() end
  elseif cmd == "reset" and rest == "ledger confirm" then
    wipe(FF.db.ledger)
    FF.Print("ledger cleared.")
    if FF.RefreshLedger then FF.RefreshLedger() end
  elseif cmd == "reset" and rest == "settings" then
    for k, v in pairs(FF.defaults) do FF.cfg[k] = v end
    FF.Print("settings reset to defaults.")
  else
    FF.Print("commands:")
    print("  /flip  or  /flip ledger  - profit ledger (all characters)")
    print("  /flip panel  - show/hide the Migaloo AH tab   (/migaloo works too)")
    print("  /flip config  - settings window   /flip list  - print settings")
    print("  /flip set <key> <value>  - e.g. /flip set reserve 50g, /flip set peakShare 0.15")
    print("  /flip reset settings")
    print("  /flip reset ledger confirm  - wipe the ledger")
  end
end
