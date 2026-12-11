-- Migaloo: Flip Finder (a sub-tab of the Migaloo AH tab).
-- 1. Scan AH asks the server for every listing at once (a "replicate" scan, allowed every 15 minutes;
--    a full scan started by Auctionator is captured the same way).
-- 2. Recalculate runs Migaloo's analysis (peaks, break-even, realism, units ahead) on every scanned item
--    and caches the profitable ones.
-- 3. Clicking a row opens the live listings in a panel beside the auction house, with Buy Now.
--    The fresh listings also update that row, or grey it out when the flip is gone.
local _, FF = ...

local floor, max, min = math.floor, math.max, math.min

local REPLICATE_COOLDOWN = 15 * 60
local MAX_LEVELS = 50     -- cheapest price levels kept per item
local MAX_RESULTS = 500
local ROW_H = 20
local BATCH = 2000        -- listings read per frame
local CALC_BATCH = 80     -- items analysed per frame

local page, panel, rows, bar, header = nil, nil, {}, nil, {}
local offset, selectedID = 0, nil
local capturing, calculating, waitingSince, rescanning
local Update

local GetInfoInstant = GetItemInfoInstant or (C_Item and C_Item.GetItemInfoInstant)

---------------------------------------------------------------------------
-- Quick filters
---------------------------------------------------------------------------
local function Stack(e)
  e.stack = e.stack or FF.MaxStack(e.id)
  if e.stack then return e.stack end
  return e.com and 20 or 1  -- not cached yet: guess from what the scan saw
end
local function Class(e)
  if e.class == nil and GetInfoInstant then e.class = select(6, GetInfoInstant(e.id)) or false end
  return e.class
end
local FILTERS = {
  { key = "all", label = "All", fn = function() return true end },
  { key = "stack", label = "Stackable", fn = function(e) return Stack(e) > 1 end },
  { key = "single", label = "Non-stackable", fn = function(e) return Stack(e) == 1 end },
  { key = "trade", label = "Trade Goods", fn = function(e) return Class(e) == 7 end },
  { key = "consumable", label = "Consumables", fn = function(e) return Class(e) == 0 end },
  { key = "recipe", label = "Recipes", fn = function(e) return Class(e) == 9 end },
}
local filterBtns = {}

local function CurrentFilter()
  local key = FF.db.finderFilter or "stack"
  for _, f in ipairs(FILTERS) do if f.key == key then return f end end
  return FILTERS[2]
end

-- The cached results that pass the current filter.
local function View()
  local R = FF.db and FF.db.finder
  local out = {}
  if not R then return out end
  local f = CurrentFilter()
  local budget = FF.db.finderAffordable and FF.Budget()
  for _, e in ipairs(R.items) do
    if f.fn(e) and (not budget or e.cost + (e.dep or 0) <= budget) then out[#out + 1] = e end
  end
  return out
end

local function Ago(sec)
  sec = max(0, sec)
  if sec < 60 then return floor(sec) .. "s" end
  if sec < 3600 then return floor(sec / 60) .. "m" end
  if sec < 86400 then return floor(sec / 3600) .. "h" end
  return floor(sec / 86400) .. "d"
end

local function Results() return FF.db and FF.db.finder end
local function Snap() return FF.db and FF.db.snap end

---------------------------------------------------------------------------
-- Full scan: read every listing, keep the cheapest price levels per item
---------------------------------------------------------------------------
local function AuctionatorLastScan()
  local ok, t = pcall(function() return Auctionator.SavedState.TimeOfLastReplicateScan end)
  return ok and tonumber(t) or 0
end

local function CooldownLeft()
  local last = max(FF.db.lastReplicate or 0, AuctionatorLastScan())
  return REPLICATE_COOLDOWN - (time() - last)
end

local function FinishCapture(c)
  local items = {}
  local n = 0
  for id, byPrice in pairs(c.lv) do
    local prices = {}
    for p in pairs(byPrice) do prices[#prices + 1] = p end
    table.sort(prices)
    local parts = {}
    for i = 1, min(#prices, MAX_LEVELS) do parts[i] = prices[i] .. ":" .. byPrice[prices[i]] end
    items[id] = (c.com[id] and "1" or "0") .. "|" .. c.tot[id] .. "|" .. table.concat(parts, ",")
    n = n + 1
  end
  FF.db.snap = { t = time(), auctions = c.n, count = n, items = items, names = c.names }
  FF.Print(("scan read: %s listings of %s items. Finding flips..."):format(FF.Num(c.n), FF.Num(n)))
  if FF.FinderRecalculate then FF.FinderRecalculate() end
  if Update then Update() end
end

local function Capture()
  if capturing or not C_AuctionHouse.GetNumReplicateItems then return end
  local n = C_AuctionHouse.GetNumReplicateItems() or 0
  if n <= 0 then return end
  waitingSince = nil
  local me = UnitName("player")
  capturing = { i = 0, n = n, lv = {}, tot = {}, com = {}, names = {} }
  local function Step()
    local c = capturing
    if not c then return end
    local stop = min(c.n, c.i + BATCH)
    for i = c.i, stop - 1 do  -- replicate indices start at 0
      local name, _, count, _, _, _, _, _, _, buyout, _, _, _, owner, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(i)
      if itemID and buyout and buyout > 0 and count and count > 0 and owner ~= me then
        local unit = floor(buyout / count)
        local lv = c.lv[itemID]
        if not lv then lv = {}; c.lv[itemID] = lv; c.tot[itemID] = 0 end
        lv[unit] = (lv[unit] or 0) + count
        c.tot[itemID] = c.tot[itemID] + count
        if count > 1 then c.com[itemID] = true end
        if name and name ~= "" and not c.names[itemID] then c.names[itemID] = name end
      end
    end
    c.i = stop
    if stop >= c.n then
      capturing = nil
      FinishCapture(c)
    else
      C_Timer.After(0, Step)
      if Update then Update() end
    end
  end
  local ok, err = pcall(Step)
  if not ok then capturing = nil; geterrorhandler()(err) end
end

FF.On("REPLICATE_ITEM_LIST_UPDATE", function()
  -- A full scan just happened (ours or Auctionator's): the server's 15-minute wait runs from about now.
  if not waitingSince and time() - (FF.db.lastReplicate or 0) > REPLICATE_COOLDOWN then
    FF.db.lastReplicate = time()
  end
  if capturing then return end
  local s = Snap()
  -- The event can fire again while item info loads; one read per scan is enough.
  if not waitingSince and s and time() - s.t < 120 then return end
  C_Timer.After(0.5, Capture)
end)

local function StartScan()
  if not C_AuctionHouse.ReplicateItems then FF.Print("this client can't do a full scan."); return end
  if CooldownLeft() > 0 then return end
  FF.db.lastReplicate = time()
  waitingSince = time()
  C_AuctionHouse.ReplicateItems()
  Update()
end

---------------------------------------------------------------------------
-- Recalculate
---------------------------------------------------------------------------
local SKIP_CLASS = { [2] = true, [4] = true, [17] = true } -- weapons, armour, battle pets (item levels / breeds vary)

local function Entry(id, A, P, name)
  local class = GetInfoInstant and select(6, GetInfoInstant(id))
  return {
    id = id, name = name, com = A.commodity, stack = FF.MaxStack(id), class = class,
    qty = P.buyQty, cost = P.buyCost, dep = P.deposit,
    profit = P.profit, roi = P.roi, sell = P.sellPrice, be = P.sellNet, ref = A.ref,
  }
end

local function Good(A, P)
  return A.ref and P and FF.IsFlip(P) and P.realistic and P.profit >= (FF.cfg.finderMinProfit or 0)
end

local function Evaluate(id, str, name)
  local c, total, rest = str:match("^(%d)|(%d+)|(.*)$")
  if not rest then return end
  local info = GetItemInfoInstant or (C_Item and C_Item.GetItemInfoInstant)
  local classID = info and select(6, info(id))
  if classID and SKIP_CLASS[classID] then return end
  local list = {}
  for p, q in rest:gmatch("(%d+):(%d+)") do
    list[#list + 1] = { index = #list + 1, price = tonumber(p), qty = tonumber(q), own = 0 }
  end
  if #list == 0 then return end
  local isCom = c == "1"
  if FF.kind[id] then isCom = FF.kind[id] == "commodity" end
  local A = FF.AnalyzeRows(FF.KeyFor(id), isCom, list, { total = tonumber(total), budget = FF.UNLIMITED })
  local P = FF.BestPlan(A)
  if Good(A, P) then return Entry(id, A, P, name) end
end

local SORTS = {
  name = function(a, b) return (a.name or "") < (b.name or "") end,
  qty = function(a, b) return a.qty > b.qty end,
  cost = function(a, b) return a.cost < b.cost end,
  sell = function(a, b) return a.sell > b.sell end,
  profit = function(a, b) return a.profit > b.profit end,
  roi = function(a, b) return a.roi > b.roi end,
}

local function SortResults()
  local R = Results()
  if not R then return end
  local f = SORTS[FF.db.finderSort or "roi"] or SORTS.profit
  table.sort(R.items, function(a, b)
    if (a.gone or false) ~= (b.gone or false) then return not a.gone end -- gone ones sink
    return f(a, b)
  end)
end

local Recalculate
function FF.FinderRecalculate() if Recalculate then Recalculate() end end
function Recalculate()
  local s = Snap()
  if not s or calculating then return end
  local ids = {}
  for id in pairs(s.items) do ids[#ids + 1] = id end
  calculating = { ids = ids, i = 1, out = {} }
  local function Step()
    local job = calculating
    if not job then return end
    local stop = min(#job.ids, job.i + CALC_BATCH - 1)
    for k = job.i, stop do
      local id = job.ids[k]
      local ok, e = pcall(Evaluate, id, s.items[id], s.names and s.names[id])
      if ok and e then job.out[#job.out + 1] = e end
    end
    job.i = stop + 1
    if job.i > #job.ids then
      calculating = nil
      table.sort(job.out, function(a, b) return a.profit > b.profit end)
      for k = #job.out, MAX_RESULTS + 1, -1 do job.out[k] = nil end
      FF.db.finder = { t = time(), dataT = s.t, items = job.out }
      SortResults()
      offset = 0
    else
      C_Timer.After(0, Step)
    end
    pcall(Update)
  end
  Step()
end

---------------------------------------------------------------------------
-- Live check: fresh listings of an item update (or grey out) its row
---------------------------------------------------------------------------
function FF.FinderLive(A)
  local R = Results()
  if not R then return end
  for _, e in ipairs(R.items) do
    if e.id == A.itemID then
      local P = #A.levels > 0 and FF.UnlimitedPlan(A) or nil
      e.checked = time()
      if Good(A, P) then
        local fresh = Entry(e.id, A, P, e.name)
        for k, v in pairs(fresh) do e[k] = v end
        e.gone = nil
      else
        e.gone = true
      end
      if Update then Update() end
      return
    end
  end
end

---------------------------------------------------------------------------
-- Quick Rescan: an ordinary search for each listed item (no 15-minute limit), updating the rows
---------------------------------------------------------------------------
local function QuickRescan()
  if rescanning then FF.StopScan(); return end
  if not FF.ScanKeys then return end
  local keys = {}
  for _, e in ipairs(View()) do
    if not e.gone then keys[#keys + 1] = FF.KeyFor(e.id) end
  end
  if #keys == 0 then return end
  rescanning = { i = 0, n = #keys }
  FF.ScanKeys(keys, function(i, n)
    if i then rescanning = { i = i, n = n } else rescanning = nil end
    if Update then Update() end
  end)
  Update()
end

---------------------------------------------------------------------------
-- Side panel: the Flipper detail view, beside the auction house
---------------------------------------------------------------------------
local function CreatePanel()
  local infoW, listW, h = FF.DetailSize()
  if not infoW then return end
  panel = FF.StyledFrame("MigalooFinderPanel", AuctionHouseFrame, "Flip Finder - live listings")
  panel:SetSize(12 + infoW + 10 + listW + 14, h + 36)
  panel:ClearAllPoints()
  panel:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPRIGHT", 0, 0)
  panel:SetFrameLevel(AuctionHouseFrame:GetFrameLevel() + 60)
  panel:EnableMouse(true)
  panel:HookScript("OnHide", function()
    selectedID = nil
    if Update then Update() end
  end)
  panel:Hide()
end

local function Open(e)
  if not panel then CreatePanel() end
  if not panel then return end
  selectedID = e.id
  panel:Show()
  FF.MoveDetail(panel, 12, -30, "finder")
  FF.SelectKey(FF.KeyFor(e.id))
  Update()
end

function FF.OnSubTab(key)
  if key ~= "finder" and panel then panel:Hide() end
  if key == "finder" and Update then Update() end
end

---------------------------------------------------------------------------
-- The list
---------------------------------------------------------------------------
-- column: key, label, right edge (or left x for text columns), width, justify
local COLS = {
  { key = "name", label = "Item", x = 24, w = 220, j = "LEFT" },
  { key = "qty", label = "Buy", x = 300, w = 56, j = "RIGHT" },
  { key = "cost", label = "Cost", x = 410, w = 106, j = "RIGHT" },
  { key = "sell", label = "Sell at", x = 510, w = 96, j = "RIGHT" },
  { key = "profit", label = "Profit", x = 610, w = 96, j = "RIGHT" },
  { key = "roi", label = "ROI", x = 660, w = 46, j = "RIGHT" },
  { key = "status", label = "Checked", x = 670, w = 70, j = "LEFT" },
}

local function Place(fs, col, parent, y)
  fs:SetWidth(col.w)
  fs:SetJustifyH(col.j)
  fs:SetWordWrap(false)
  if col.j == "RIGHT" then
    fs:SetPoint("RIGHT", parent, "TOPLEFT", col.x, y)
  else
    fs:SetPoint("LEFT", parent, "TOPLEFT", col.x, y)
  end
end

local function RowTooltip(self)
  local e = self.e
  if not e then return end
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  GameTooltip:SetItemByID(e.id)
  GameTooltip:AddLine(" ")
  GameTooltip:AddDoubleLine("Buy", FF.Num(e.qty) .. " for " .. FF.Money(e.cost), 1, 0.82, 0, 1, 1, 1)
  if (e.dep or 0) > 0 then GameTooltip:AddDoubleLine("Deposit to relist", FF.Money(e.dep), 1, 0.82, 0, 1, 1, 1) end
  GameTooltip:AddDoubleLine("Sell at", FF.Money(e.sell), 1, 0.82, 0, 1, 1, 1)
  GameTooltip:AddDoubleLine("Break-even", FF.Money(e.be), 1, 0.82, 0, 1, 1, 1)
  if e.ref then GameTooltip:AddDoubleLine("Market value", FF.Money(e.ref), 1, 0.82, 0, 1, 1, 1) end
  GameTooltip:AddDoubleLine("Profit", FF.Money(e.profit), 1, 0.82, 0, 0.4, 1, 0.4)
  local need = e.cost + (e.dep or 0)
  if need > FF.Budget() then
    GameTooltip:AddLine("You can't afford all of it: you have " .. FF.Money(FF.Budget()) .. ".", 1, 0.3, 0.3, true)
  end
  GameTooltip:AddLine(e.gone and "Gone at the last check." or "Click to see the live listings and buy.",
    0.6, 0.6, 0.6, true)
  GameTooltip:Show()
end

local function CreateRow(parent, i, width)
  local r = CreateFrame("Button", nil, parent)
  r:SetSize(width, ROW_H)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
  r.bg = r:CreateTexture(nil, "BACKGROUND")
  r.bg:SetAllPoints()
  r.sel = r:CreateTexture(nil, "BORDER")
  r.sel:SetAllPoints()
  r.sel:SetColorTexture(0.2, 0.45, 1, 0.25)
  r.sel:Hide()
  local hl = r:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.07)
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(16, 16)
  r.icon:SetPoint("LEFT", 4, 0)
  r.cells = {}
  for _, col in ipairs(COLS) do
    local fs = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    Place(fs, col, r, -ROW_H / 2)
    r.cells[col.key] = fs
  end
  r:SetScript("OnClick", function(self) if self.e then Open(self.e) end end)
  r:SetScript("OnEnter", RowTooltip)
  r:SetScript("OnLeave", GameTooltip_Hide)
  r:Hide()
  return r
end

local function SetBanner(text, kind)
  if not text then page.banner:Hide(); return end
  local c = kind == "bad" and { 0.55, 0.08, 0.08 } or kind == "warn" and { 0.5, 0.38, 0.02 } or { 0.1, 0.25, 0.45 }
  page.banner.bg:SetColorTexture(c[1], c[2], c[3], 0.6)
  page.banner.text:SetText(text)
  page.banner:Show()
end

local DoUpdate
local reported = false
function Update()
  if not page or not page:IsVisible() then return end
  local ok, err = pcall(DoUpdate)
  if not ok and not reported then reported = true; geterrorhandler()(err) end
end

function DoUpdate()
  local s, R = Snap(), Results()
  local maxAge = (FF.cfg.finderMaxAge or 24) * 3600

  -- buttons
  local left = CooldownLeft()
  if capturing then
    page.scan:Disable()
    page.scan:SetText(("Reading %d%%"):format(floor(capturing.i / capturing.n * 100)))
  elseif waitingSince and time() - waitingSince < 90 then
    page.scan:Disable(); page.scan:SetText("Scanning...")
  elseif left > 0 then
    page.scan:Disable(); page.scan:SetText(("Scan AH (%d:%02d)"):format(floor(left / 60), left % 60))
  else
    waitingSince = nil
    page.scan:Enable(); page.scan:SetText("Scan AH")
  end
  if rescanning then
    page.quick:SetText(("Stop (%d/%d)"):format(rescanning.i, rescanning.n))
    page.quick:Enable()
  else
    page.quick:SetText("Quick Rescan")
    page.quick:SetEnabled(R ~= nil and not calculating and not capturing)
  end
  for key, b in pairs(filterBtns) do b:SetSelected(key == CurrentFilter().key) end
  if calculating then
    page.calc:Disable()
    page.calc:SetText(("Calculating %d%%"):format(floor(calculating.i / max(1, #calculating.ids) * 100)))
  else
    page.calc:SetEnabled(s ~= nil and not capturing)
    page.calc:SetText("Recalculate")
  end

  -- status line and warnings
  local parts = {}
  if s then parts[#parts + 1] = ("Scan %s ago, %s items"):format(Ago(time() - s.t), FF.Num(s.count or 0)) end
  if R then
    local shown = #View()
    parts[#parts + 1] = (shown < #R.items and ("%d of %d flips"):format(shown, #R.items) or ("%d flips"):format(#R.items))
      .. (", %s ago"):format(Ago(time() - R.t))
  end
  page.status:SetText(table.concat(parts, "  |cff666666-|r  "))

  if not s then
    SetBanner("No scan yet. Press Scan AH: the server sends every listing at once (allowed every 15 minutes).", "bad")
  elseif time() - s.t > maxAge then
    SetBanner(("Scan data is %s old (your limit is %d h). Scan again before trusting these numbers.")
      :format(Ago(time() - s.t), FF.cfg.finderMaxAge or 24), "bad")
  elseif not R then
    SetBanner("Press Recalculate to find flips in the latest scan.", "warn")
  elseif (R.dataT or 0) < s.t then
    SetBanner("There's a newer scan than this list. Press Recalculate.", "warn")
  else
    SetBanner(nil)
  end

  -- header sort marker
  local sortKey = FF.db.finderSort or "roi"
  for key, h in pairs(header) do
    h.text:SetTextColor(key == sortKey and 1 or 0.85, key == sortKey and 0.82 or 0.75, key == sortKey and 0 or 0.5)
  end

  -- rows
  local items = View()
  offset = max(0, min(offset, #items - #rows))
  local budget = FF.Budget()
  local now = time()
  for i, r in ipairs(rows) do
    local e = items[offset + i]
    r.e = e
    if e then
      local name = FF.ItemName(e.id)
      if not name or name:find("^|c") or name:find("^item:") then name = e.name or name end
      r.icon:SetTexture(FF.ItemIcon(e.id))
      r.icon:SetDesaturated(e.gone or false)
      r.cells.name:SetText(name)
      r.cells.qty:SetText(FF.Num(e.qty))
      r.cells.cost:SetText(FF.Money(e.cost))
      r.cells.sell:SetText(FF.Money(e.sell))
      r.cells.profit:SetText(FF.Money(e.profit))
      r.cells.roi:SetText(floor(e.roi * 100 + 0.5) .. "%")
      r.cells.status:SetText(e.gone and "gone" or e.checked and Ago(now - e.checked) .. " ago" or "-")
      if e.gone then
        for _, fs in pairs(r.cells) do fs:SetTextColor(0.45, 0.45, 0.45) end
      else
        for _, fs in pairs(r.cells) do fs:SetTextColor(0.9, 0.9, 0.9) end
        local tight = e.cost + (e.dep or 0) > budget
        if tight then r.cells.cost:SetTextColor(1, 0.3, 0.3) end
        r.cells.profit:SetTextColor(0.4, 1, 0.4)
        if e.checked then r.cells.status:SetTextColor(0.4, 1, 0.4) else r.cells.status:SetTextColor(0.5, 0.5, 0.5) end
      end
      r.bg:SetColorTexture(1, 1, 1, (offset + i) % 2 == 0 and 0.04 or 0.015)
      r.sel:SetShown(e.id == selectedID)
      r:Show()
    else
      r:Hide()
    end
  end
  page.empty:SetShown(R ~= nil and #items == 0)
  if bar then bar:FFSet(offset, #items, #rows, 3) end
end
FF.UpdateFinder = function() if Update then Update() end end

function FF.CreateFinder(parent, W, H)
  page = parent
  if not FF.db.finderSortROI then FF.db.finderSort = "roi"; FF.db.finderSortROI = true; SortResults() end

  page.scan = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
  page.scan:SetSize(130, 22)
  page.scan:SetPoint("TOPLEFT", 8, -8)
  page.scan:SetScript("OnClick", StartScan)
  page.scan:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
    GameTooltip:AddLine("Scan AH")
    GameTooltip:AddLine("Downloads every listing on the auction house in one go. The server allows this once " ..
      "every 15 minutes (Auctionator's full scan counts too, and is read the same way). Flips are " ..
      "recalculated automatically when it's done.", 1, 1, 1, true)
    local last = max(FF.db.lastReplicate or 0, AuctionatorLastScan())
    if last > 0 then
      GameTooltip:AddLine(" ")
      GameTooltip:AddDoubleLine("Last full scan", date("%H:%M", last), 1, 0.82, 0, 1, 1, 1)
      GameTooltip:AddDoubleLine("Next allowed", date("%H:%M", last + REPLICATE_COOLDOWN), 1, 0.82, 0, 1, 1, 1)
    end
    GameTooltip:Show()
  end)
  page.scan:SetScript("OnLeave", GameTooltip_Hide)

  page.calc = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
  page.calc:SetSize(130, 22)
  page.calc:SetPoint("LEFT", page.scan, "RIGHT", 6, 0)
  page.calc:SetScript("OnClick", Recalculate)
  page.calc:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
    GameTooltip:AddLine("Recalculate")
    GameTooltip:AddLine("Finds flips in the latest scan with your Migaloo settings: peaks, break-even, " ..
      "realistic relist prices and units ahead. Weapons, armour and pets are skipped.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  page.calc:SetScript("OnLeave", GameTooltip_Hide)

  page.quick = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
  page.quick:SetSize(130, 22)
  page.quick:SetPoint("LEFT", page.calc, "RIGHT", 6, 0)
  page.quick:SetScript("OnClick", QuickRescan)
  page.quick:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
    GameTooltip:AddLine("Quick Rescan")
    GameTooltip:AddLine("Searches each item in the list (current filter, not the greyed-out ones) one by one " ..
      "and updates its row. These are ordinary searches, so the 15-minute full-scan limit doesn't apply. " ..
      "Click again to stop.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  page.quick:SetScript("OnLeave", GameTooltip_Hide)

  page.status = page:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  page.status:SetPoint("LEFT", page.quick, "RIGHT", 12, 0)
  page.status:SetPoint("RIGHT", page, "RIGHT", -10, 0)
  page.status:SetJustifyH("LEFT")
  page.status:SetWordWrap(false)

  local fx = 8
  for _, f in ipairs(FILTERS) do
    local b = CreateFrame("Button", nil, page)
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.text:SetPoint("CENTER")
    b.text:SetText(f.label)
    b:SetSize(b.text:GetStringWidth() + 22, 20)
    b:SetPoint("TOPLEFT", fx, -36)
    fx = fx + b:GetWidth() + 4
    b.bg = b:CreateTexture(nil, "BACKGROUND")
    b.bg:SetAllPoints()
    local hl = b:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.08)
    function b:SetSelected(on)
      if on then
        self.bg:SetColorTexture(1, 0.82, 0, 0.3); self.text:SetTextColor(1, 0.9, 0.4)
      else
        self.bg:SetColorTexture(1, 1, 1, 0.05); self.text:SetTextColor(0.7, 0.7, 0.7)
      end
    end
    b:SetScript("OnClick", function()
      FF.db.finderFilter = f.key
      offset = 0
      Update()
    end)
    filterBtns[f.key] = b
  end

  -- Only affordable: hide flips this character can't pay for in full (deposit included).
  local afford = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
  afford:SetSize(22, 22)
  afford:SetPoint("TOPRIGHT", -120, -35)
  afford.label = afford:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  afford.label:SetPoint("LEFT", afford, "RIGHT", 2, 1)
  afford.label:SetText("Only affordable")
  afford:SetHitRectInsets(0, -afford.label:GetStringWidth() - 6, 0, 0)
  afford:SetScript("OnShow", function(self) self:SetChecked(FF.db.finderAffordable and true or false) end)
  afford:SetScript("OnClick", function(self)
    FF.db.finderAffordable = self:GetChecked() and true or nil
    offset = 0
    Update()
  end)
  afford:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT")
    GameTooltip:AddLine("Only affordable")
    GameTooltip:AddLine("Hide flips this character can't pay for in full, deposit included (gold kept in " ..
      "reserve doesn't count).", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  afford:SetScript("OnLeave", GameTooltip_Hide)

  page.banner = CreateFrame("Frame", nil, page)
  page.banner:SetPoint("TOPLEFT", 8, -60)
  page.banner:SetPoint("TOPRIGHT", -8, -60)
  page.banner:SetHeight(22)
  page.banner.bg = page.banner:CreateTexture(nil, "BACKGROUND")
  page.banner.bg:SetAllPoints()
  page.banner.text = page.banner:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  page.banner.text:SetPoint("LEFT", 8, 0)
  page.banner.text:SetPoint("RIGHT", -8, 0)
  page.banner.text:SetJustifyH("LEFT")

  local listTop = 86
  local list = CreateFrame("Frame", nil, page)
  list:SetPoint("TOPLEFT", 8, -(listTop + 20))
  list:SetPoint("BOTTOMRIGHT", -30, 8)
  local rowW = W - 16 - 26

  for _, col in ipairs(COLS) do
    local h = CreateFrame("Button", nil, page)
    h:SetSize(col.w, 18)
    if col.j == "RIGHT" then
      h:SetPoint("RIGHT", page, "TOPLEFT", 8 + col.x, -(listTop + 9))
    else
      h:SetPoint("LEFT", page, "TOPLEFT", 8 + col.x, -(listTop + 9))
    end
    h.text = h:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    h.text:SetAllPoints()
    h.text:SetJustifyH(col.j)
    h.text:SetText(col.label)
    if SORTS[col.key] then
      header[col.key] = h
      h:SetScript("OnClick", function()
        FF.db.finderSort = col.key
        SortResults()
        Update()
      end)
    end
  end
  local line = page:CreateTexture(nil, "ARTWORK")
  line:SetColorTexture(1, 0.82, 0, 0.25)
  line:SetHeight(1)
  line:SetPoint("TOPLEFT", 8, -(listTop + 19))
  line:SetPoint("TOPRIGHT", -8, -(listTop + 19))

  local n = floor((H - listTop - 20 - 10) / ROW_H)
  for i = 1, n do rows[i] = CreateRow(list, i, rowW) end

  page.empty = page:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  page.empty:SetPoint("TOP", list, "TOP", 0, -40)
  page.empty:SetText("No flips in this scan with your settings and this filter.")
  page.empty:Hide()

  list:EnableMouseWheel(true)
  list:SetScript("OnMouseWheel", function(_, delta)
    offset = offset - delta * 3
    Update()
  end)
  bar = FF.CreateScrollBar(list, function(pct)
    local o = FF.OffsetFor(pct, #View(), #rows)
    if o ~= offset then offset = o; Update() end
  end)
  if bar then
    bar:SetPoint("TOPLEFT", list, "TOPRIGHT", 8, 0)
    bar:SetPoint("BOTTOMLEFT", list, "BOTTOMRIGHT", 8, 0)
  end

  -- countdown and progress while visible
  local acc = 0
  page:SetScript("OnUpdate", function(_, dt)
    acc = acc + dt
    if acc >= 1 then acc = 0; Update() end
  end)
  page:SetScript("OnShow", Update)
  page:SetScript("OnHide", function() if panel then panel:Hide() end end)
  FF.On("PLAYER_MONEY", Update)
end

-- Open the first row still worth buying (used when taking screenshots).
function FF.FinderOpenFirst()
  for _, e in ipairs(View()) do
    if not e.gone then Open(e); return true end
  end
end
