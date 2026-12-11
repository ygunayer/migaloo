-- Migaloo: the "Migaloo" Auction House tab (sub-tabs Flipper and Flip Finder) - search any item, favorites, "Scan favorites"
local _, FF = ...

local TAB_ID = "MigalooFlipperTab"
local tabFrame, fallbackButton
local usingLib = false
local LROW_H = 20
local browse = {}            -- last browse results
local lists = {}             -- lists.results / lists.favorites: { rows, offset, num, thumb, track }

function FF.TabShown() return tabFrame ~= nil and tabFrame:IsShown() end

---------------------------------------------------------------------------
-- Favorites
---------------------------------------------------------------------------
local function FavIndex(key)
  for i, k in ipairs(FF.db.favorites) do
    if k.itemID == key.itemID and (FF.kind[key.itemID] == "commodity" or FF.KeyString(k) == FF.KeyString(key)) then
      return i
    end
  end
end

function FF.IsFavorite(key) return FavIndex(key) ~= nil end

function FF.ToggleFavorite(key)
  local i = FavIndex(key)
  if i then table.remove(FF.db.favorites, i) else table.insert(FF.db.favorites, FF.CopyKey(key)) end
  if FF.UpdateLeftList then FF.UpdateLeftList() end
end

---------------------------------------------------------------------------
-- Left list
---------------------------------------------------------------------------
local function Ago(t)
  local s = time() - t
  if s < 60 then return s .. "s" elseif s < 3600 then return math.floor(s / 60) .. "m" end
  return math.floor(s / 3600) .. "h"
end

local function Good(p) return FF.IsFlip(p) end

local function ResultEntries()
  local list = {}
  for _, r in ipairs(browse) do
    list[#list + 1] = { key = r.itemKey, minPrice = r.minPrice, qty = r.totalQuantity }
  end
  return list
end

local function FavEntries()
  local list = {}
  for i, k in ipairs(FF.db.favorites) do list[#list + 1] = { key = k, order = i } end
  table.sort(list, function(a, b)
    local sa, sb = FF.scan[FF.ScanID(a.key)], FF.scan[FF.ScanID(b.key)]
    local va = (sa and Good(sa.plan)) and sa.plan.profit or 0
    local vb = (sb and Good(sb.plan)) and sb.plan.profit or 0
    if va ~= vb then return va > vb end
    return a.order < b.order
  end)
  return list
end

local function RenderList(L, entries, isResults)
  L.offset = math.max(0, math.min(L.offset, #entries - L.num))
  for i, row in ipairs(L.rows) do
    local e = entries[i + L.offset]
    row.key = e and e.key
    if not e then
      row:Hide()
    else
      row:Show()
      local id = e.key.itemID
      row.icon:SetTexture(FF.ItemIcon(id))
      FF.SetStar(row.star.tex, FF.IsFavorite(e.key))
      local name = FF.ItemName(id)
      if FF.db.targets[id] then name = name .. " |cff5599ff*|r" end
      row.name:SetText(name)
      row.name:SetTextColor(0.85, 0.85, 0.85)
      local s = FF.scan[FF.ScanID(e.key)]
      if isResults then
        row.info:SetText(FF.Money(e.minPrice) .. " |cff999999x" .. FF.Num(e.qty) .. "|r")
        if s and Good(s.plan) then row.name:SetTextColor(0.4, 1, 0.4) end
      elseif not s then
        row.info:SetText("|cff777777not scanned|r")
      elseif Good(s.plan) then
        row.info:SetText(("|cff33ff33+|r%s |cff999999%s|r"):format(FF.Money(s.plan.profit), Ago(s.t)))
        row.name:SetTextColor(0.4, 1, 0.4)
      elseif s.unreal then
        row.info:SetText("|cff888888above market " .. Ago(s.t) .. "|r")
      else
        row.info:SetText("|cff999999no flip " .. Ago(s.t) .. "|r")
      end
      if FF.sel and FF.sel.id == id then row.sel:Show() else row.sel:Hide() end
    end
  end
  -- scroll indicator
  local total = #entries
  if L.bar then
    L.track:Hide(); L.thumb:Hide()
    L.bar:FFSet(L.offset, total, L.num)
  elseif total > L.num then
    local trackH = L.track:GetHeight()
    local thumbH = math.max(12, trackH * L.num / total)
    local pos = (trackH - thumbH) * L.offset / (total - L.num)
    L.thumb:SetHeight(thumbH)
    L.thumb:ClearAllPoints()
    L.thumb:SetPoint("TOP", L.track, "TOP", 0, -pos)
    L.track:Show(); L.thumb:Show()
  else
    L.track:Hide(); L.thumb:Hide()
  end
end

function FF.UpdateLeftList()
  if not tabFrame or not tabFrame:IsShown() then return end
  RenderList(lists.results, ResultEntries(), true)
  RenderList(lists.favorites, FavEntries(), false)
  tabFrame.resultsHeader:SetText(("Search results (%d)"):format(#browse))
  tabFrame.favHeader:SetText(("Favorites (%d)"):format(#FF.db.favorites))
  tabFrame.scanBtn:SetText(FF.scanning and "Stop scan" or "Scan favorites")
end

---------------------------------------------------------------------------
-- Searching any item
---------------------------------------------------------------------------
local function Browse(text)
  text = strtrim(text or "")
  if text == "" then return end
  wipe(browse)
  lists.results.offset = 0
  tabFrame.status:SetText("Searching \"" .. text .. "\"...")
  FF.UpdateLeftList()
  C_AuctionHouse.SendBrowseQuery({
    searchString = text, sorts = FF.Sorts(), filters = {}, itemClassFilters = {},
  })
end

local function OnBrowse()
  if not tabFrame or not tabFrame:IsShown() then return end
  browse = C_AuctionHouse.GetBrowseResults() or {}
  tabFrame.status:SetText(#browse == 0 and "Nothing found." or "Click an item to analyse it. Star = favorite.")
  FF.UpdateLeftList()
end
FF.On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", OnBrowse)
FF.On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", OnBrowse)

---------------------------------------------------------------------------
-- Scan favorites: one search at a time, respecting the AH throttle
---------------------------------------------------------------------------
local queue, qi, waitingFor, sentAt, ticker, progress

local function StopScan(finished)
  if ticker then ticker:Cancel(); ticker = nil end
  FF.scanning = false
  waitingFor = nil
  if tabFrame then tabFrame.status:SetText(finished and "Scan finished." or "Scan stopped.") end
  if progress then progress(nil); progress = nil end
  if FF.sel and AuctionHouseFrame and AuctionHouseFrame:IsShown() then FF.SendSearch(FF.sel.key) end
  FF.UpdateLeftList()
end

function FF.OnScanResult(key)
  if waitingFor and key and key.itemID == waitingFor.itemID then waitingFor = nil end
end

function FF.StopScan() if FF.scanning then StopScan(false) end end

local function ScanFavorites()
  if FF.scanning then StopScan(false); return end
  if #FF.db.favorites == 0 then
    tabFrame.status:SetText("No favorites yet - click the star next to an item.")
    return
  end
  FF.ScanKeys(FF.db.favorites)
end

-- Search a list of item keys one after another (an ordinary search each, paced by the server's
-- throttle, so the 15-minute full-scan limit doesn't apply). onProgress(i, n, key); (nil) when done.
function FF.ScanKeys(keys, onProgress)
  if FF.scanning then StopScan(false) end
  queue = {}
  for _, k in ipairs(keys) do queue[#queue + 1] = k end
  qi, waitingFor = 0, nil
  progress = onProgress
  FF.scanning = true
  ticker = C_Timer.NewTicker(0.25, function()
    if waitingFor and GetTime() - sentAt < 4 then return end   -- wait for results (4s max)
    if C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady() then return end
    qi = qi + 1
    local k = queue[qi]
    if not k then StopScan(true); return end
    waitingFor, sentAt = k, GetTime()
    tabFrame.status:SetText(("Scanning %d/%d: %s"):format(qi, #queue, FF.ItemName(k.itemID)))
    if progress then progress(qi, #queue, k) end
    FF.SendSearch(k)
  end)
  FF.UpdateLeftList()
end

---------------------------------------------------------------------------
-- Tab frame
---------------------------------------------------------------------------
local function CreateLeftRow(parent, i, width)
  local row = CreateFrame("Button", nil, parent)
  row:SetSize(width, LROW_H)
  row:SetPoint("TOPLEFT", 0, -(i - 1) * LROW_H)
  row:RegisterForClicks("LeftButtonUp")
  row.sel = row:CreateTexture(nil, "BACKGROUND")
  row.sel:SetAllPoints(); row.sel:SetColorTexture(0.2, 0.45, 0.95, 0.35); row.sel:Hide()
  local hl = row:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.08)

  row.star = CreateFrame("Button", nil, row)
  row.star:SetSize(16, 16)
  row.star:SetPoint("LEFT", 2, 0)
  row.star.tex = row.star:CreateTexture(nil, "ARTWORK")
  row.star.tex:SetAllPoints()
  row.star.tex:SetTexture("Interface\\Common\\ReputationStar")
  row.star:SetScript("OnClick", function()
    if row.key then FF.ToggleFavorite(row.key); FF.UpdateDetail() end
  end)

  row.icon = row:CreateTexture(nil, "ARTWORK")
  row.icon:SetSize(16, 16)
  row.icon:SetPoint("LEFT", row.star, "RIGHT", 3, 0)

  row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.name:SetPoint("LEFT", row.icon, "RIGHT", 4, 0); row.name:SetWidth(width * 0.48)
  row.name:SetJustifyH("LEFT"); row.name:SetWordWrap(false)
  row.info = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.info:SetPoint("RIGHT", -4, 0); row.info:SetPoint("LEFT", row.name, "RIGHT", 4, 0)
  row.info:SetJustifyH("RIGHT"); row.info:SetWordWrap(false)

  row:SetScript("OnClick", function(self)
    if not self.key then return end
    FF.SelectKey(self.key); FF.UpdateLeftList()
  end)
  row:SetScript("OnEnter", function(self)
    if not self.key then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetItemByID(self.key.itemID)
    GameTooltip:AddLine("Click: analyse   Star: favorite", 0.5, 0.5, 0.5)
    GameTooltip:Show()
  end)
  row:SetScript("OnLeave", GameTooltip_Hide)
  return row
end

---------------------------------------------------------------------------
-- Sub-tabs inside the Migaloo AH tab: Flipper (search an item) and Flip Finder (whole-AH list)
---------------------------------------------------------------------------
local SUBBAR_H = 30
local subPages, subTabs, curSub = {}, {}, "flipper"

function FF.ShowSubTab(key)
  if not subPages[key] then key = "flipper" end
  curSub = key
  for k, page in pairs(subPages) do page:SetShown(k == key) end
  for k, b in pairs(subTabs) do b:SetSelected(k == key) end
  if key == "flipper" then
    FF.DetailHome()
    FF.UpdateLeftList()
    FF.Refresh()
  end
  if FF.OnSubTab then FF.OnSubTab(key) end
end

function FF.SubTabShown(key) return FF.TabShown() and curSub == key end

local function SubTab(key, label, x)
  local b = CreateFrame("Button", nil, tabFrame)
  b:SetSize(120, 26)
  b:SetPoint("TOPLEFT", x, -3)
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints()
  b.edge = b:CreateTexture(nil, "ARTWORK")
  b.edge:SetPoint("BOTTOMLEFT"); b.edge:SetPoint("BOTTOMRIGHT")
  b.edge:SetHeight(2)
  b.edge:SetColorTexture(1, 0.82, 0, 1)
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.06)
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  b.text:SetPoint("CENTER", 0, 1)
  b.text:SetText(label)
  function b:SetSelected(on)
    self.bg:SetColorTexture(1, 1, 1, on and 0.09 or 0.03)
    self.edge:SetShown(on)
    if on then self.text:SetTextColor(1, 0.82, 0) else self.text:SetTextColor(0.6, 0.6, 0.6) end
  end
  b:SetScript("OnClick", function() FF.ShowSubTab(key) end)
  subTabs[key] = b
end

local function CreateTabFrame()
  local ah = AuctionHouseFrame
  tabFrame = CreateFrame("Frame", "MigalooTabFrame", ah, "BackdropTemplate")
  FF.tabFrame = tabFrame
  tabFrame:SetPoint("TOPLEFT", ah, "TOPLEFT", 4, -26)
  tabFrame:SetPoint("BOTTOMRIGHT", ah, "BOTTOMRIGHT", -4, 4)
  tabFrame:SetFrameLevel(ah:GetFrameLevel() + 40)
  tabFrame:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8" })
  tabFrame:SetBackdropColor(0.07, 0.07, 0.08, 1)
  tabFrame:EnableMouse(true)
  tabFrame:Hide()

  local W = math.max(760, (ah:GetWidth() or 800) - 8)
  local H = math.max(440, (ah:GetHeight() or 540) - 30) - SUBBAR_H
  local leftW, listW = 250, 280
  local infoW = W - leftW - listW - 40

  -- Sub-tabs along the top; each page fills the rest of the frame.
  local flip = CreateFrame("Frame", nil, tabFrame)
  flip:SetPoint("TOPLEFT", 0, -SUBBAR_H)
  flip:SetPoint("BOTTOMRIGHT")
  subPages.flipper = flip

  local left = CreateFrame("Frame", nil, flip)
  left:SetPoint("TOPLEFT", 10, 0)
  left:SetSize(leftW, H)

  local box = CreateFrame("EditBox", nil, left, "InputBoxTemplate")
  box:SetSize(leftW - 76, 22)
  box:SetPoint("TOPLEFT", 6, -8)
  box:SetAutoFocus(false)
  box:SetScript("OnEnterPressed", function(self) Browse(self:GetText()); self:ClearFocus() end)
  box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  local go = CreateFrame("Button", nil, left, "UIPanelButtonTemplate")
  go:SetSize(62, 22)
  go:SetPoint("LEFT", box, "RIGHT", 4, 0)
  go:SetText(SEARCH or "Search")
  go:SetScript("OnClick", function() Browse(box:GetText()); box:ClearFocus() end)

  tabFrame.status = left:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  tabFrame.status:SetPoint("TOPLEFT", 2, -32)
  tabFrame.status:SetPoint("RIGHT", 0, 0)
  tabFrame.status:SetJustifyH("LEFT")
  tabFrame.status:SetWordWrap(false)
  tabFrame.status:SetText("Search any item. Star = favorite.")

  tabFrame.scanBtn = CreateFrame("Button", nil, left, "UIPanelButtonTemplate")
  tabFrame.scanBtn:SetSize(leftW - 4, 24)
  tabFrame.scanBtn:SetPoint("BOTTOMLEFT", 0, 6)
  tabFrame.scanBtn:SetScript("OnClick", ScanFavorites)

  -- Two stacked lists: search results on top, favorites below; each scrolls on its own.
  local TOP, HEADER_H, BOTTOM = 58, 20, 38
  local avail = H - TOP - BOTTOM - 2 * HEADER_H - 8
  local nResults = math.floor(avail / 2 / LROW_H)
  local nFavs = math.floor((avail - nResults * LROW_H) / LROW_H)

  local function MakeList(name, y, num, count)
    local L = { rows = {}, offset = 0, num = num }
    local header = left:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    header:SetPoint("TOPLEFT", 2, -y)
    local frame = CreateFrame("Frame", nil, left)
    frame:SetPoint("TOPLEFT", 0, -(y + HEADER_H))
    frame:SetSize(leftW, num * LROW_H)
    local bg = frame:CreateTexture(nil, "BACKGROUND", nil, -1)
    bg:SetAllPoints(); bg:SetColorTexture(1, 1, 1, 0.03)
    frame:EnableMouseWheel(true)
    frame:SetScript("OnMouseWheel", function(_, delta)
      L.offset = math.max(0, math.min(count() - num, L.offset - delta * 3))
      FF.UpdateLeftList()
    end)
    for i = 1, num do L.rows[i] = CreateLeftRow(frame, i, leftW - 24) end
    L.bar = FF.CreateScrollBar(frame, function(pct)
      local o = FF.OffsetFor(pct, count(), num)
      if o ~= L.offset then L.offset = o; FF.UpdateLeftList() end
    end)
    if L.bar then
      L.bar:SetPoint("TOPRIGHT", frame, "TOPRIGHT", 0, 0)
      L.bar:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", 0, 0)
    end
    L.track = frame:CreateTexture(nil, "ARTWORK")
    L.track:SetPoint("TOPRIGHT", 0, 0); L.track:SetPoint("BOTTOMRIGHT", 0, 0); L.track:SetWidth(4)
    L.track:SetColorTexture(1, 1, 1, 0.08)
    L.thumb = frame:CreateTexture(nil, "OVERLAY")
    L.thumb:SetWidth(4)
    L.thumb:SetColorTexture(1, 0.82, 0, 0.7)
    lists[name] = L
    return header
  end

  tabFrame.resultsHeader = MakeList("results", TOP, nResults, function() return #browse end)
  tabFrame.favHeader = MakeList("favorites", TOP + HEADER_H + nResults * LROW_H + 8, nFavs,
    function() return #FF.db.favorites end)

  local div = flip:CreateTexture(nil, "ARTWORK")
  div:SetColorTexture(1, 1, 1, 0.12)
  div:SetPoint("TOPLEFT", left, "TOPRIGHT", 9, -4)
  div:SetPoint("BOTTOMLEFT", left, "BOTTOMRIGHT", 9, 4)
  div:SetWidth(1)

  FF.CreateDetail(flip, 10 + leftW + 20, infoW, listW, H)

  if FF.CreateFinder then
    local finder = CreateFrame("Frame", nil, tabFrame)
    finder:SetPoint("TOPLEFT", 0, -SUBBAR_H)
    finder:SetPoint("BOTTOMRIGHT")
    subPages.finder = finder
    FF.CreateFinder(finder, W, H)
  end

  SubTab("flipper", "Flipper", 68)
  SubTab("finder", "Flip Finder", 68 + 124)
  local line = tabFrame:CreateTexture(nil, "ARTWORK")
  line:SetColorTexture(1, 0.82, 0, 0.25)
  line:SetHeight(1)
  line:SetPoint("TOPLEFT", 6, -SUBBAR_H + 1)
  line:SetPoint("TOPRIGHT", -6, -SUBBAR_H + 1)

  tabFrame:SetScript("OnShow", function() FF.ShowSubTab(curSub) end)
  FF.ShowSubTab(curSub)
end

---------------------------------------------------------------------------
-- Registering the tab: LibAHTab (shared with Auctionator's tabs) when available,
-- otherwise a button on the AH title bar.
---------------------------------------------------------------------------
local function SetupTab()
  local lib = LibStub and LibStub("LibAHTab-1-0", true)
  if lib then
    local ok, err = pcall(function()
      if not lib:DoesIDExist(TAB_ID) then lib:CreateTab(TAB_ID, tabFrame, "Migaloo", "Migaloo") end
    end)
    if ok then usingLib = true; return end
    FF.Print("couldn't add the tab (" .. tostring(err) .. "); using a title-bar button instead.")
  end
  fallbackButton = CreateFrame("Button", nil, AuctionHouseFrame, "UIPanelButtonTemplate")
  fallbackButton:SetSize(96, 20)
  fallbackButton:SetPoint("TOPRIGHT", AuctionHouseFrame, "TOPRIGHT", -34, -2)
  fallbackButton:SetFrameLevel(AuctionHouseFrame:GetFrameLevel() + 60)
  fallbackButton:SetText("Migaloo")
  fallbackButton:SetScript("OnClick", function() FF.TogglePanel() end)
  if AuctionHouseFrame.SetDisplayMode then
    hooksecurefunc(AuctionHouseFrame, "SetDisplayMode", function() tabFrame:Hide() end)
  end
end

function FF.ShowTab()
  if not tabFrame then return end
  if usingLib then
    local lib = LibStub("LibAHTab-1-0", true)
    pcall(lib.SetSelected, lib, TAB_ID)
  end
  tabFrame:Show()
end

function FF.TogglePanel()
  if not tabFrame then FF.Print("open the Auction House first."); return end
  if tabFrame:IsShown() and not usingLib then tabFrame:Hide() else FF.ShowTab() end
end

-- Tabs line up in the order they're created: wait for Auctionator's tabs so Migaloo comes last.
local setupPending = false
FF.On("AUCTION_HOUSE_SHOW", function()
  if not AuctionHouseFrame or tabFrame or setupPending then return end
  setupPending = true
  local loaded = (C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded)("Auctionator")
  local tries = 0
  local function Try()
    tries = tries + 1
    if loaded and not _G.AuctionatorAHTabsContainer and tries < 20 then
      C_Timer.After(0.1, Try)
      return
    end
    C_Timer.After(0, function()
      setupPending = false
      if tabFrame then return end
      CreateTabFrame()
      SetupTab()
    end)
  end
  Try()
end)

FF.On("AUCTION_HOUSE_CLOSED", function()
  if FF.scanning then StopScan(false) end
end)
