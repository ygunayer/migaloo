-- Migaloo: price analysis (peaks, break-even, affordability, profit, realism)
local _, FF = ...

local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max

---------------------------------------------------------------------------
-- Item keys
---------------------------------------------------------------------------
function FF.KeyFor(itemID)
  if C_AuctionHouse and C_AuctionHouse.MakeItemKey then return C_AuctionHouse.MakeItemKey(itemID) end
  return { itemID = itemID, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
end

function FF.KeyString(k)
  return ("%d:%d:%d:%d"):format(k.itemID or 0, k.itemLevel or 0, k.itemSuffix or 0, k.battlePetSpeciesID or 0)
end

function FF.CopyKey(k)
  return { itemID = k.itemID, itemLevel = k.itemLevel or 0, itemSuffix = k.itemSuffix or 0,
    battlePetSpeciesID = k.battlePetSpeciesID or 0 }
end

FF.kind = {}  -- [itemID] = "commodity" | "item", learned from search results

-- Identity used for scan summaries: commodities by item ID, other items by full key.
function FF.ScanID(key)
  if FF.kind[key.itemID] == "commodity" then return tostring(key.itemID) end
  return FF.KeyString(key)
end

-- Max stack size, or nil while the item isn't cached yet.
function FF.MaxStack(itemID)
  if C_Item and C_Item.GetItemMaxStackSizeByID then
    local ok, n = pcall(C_Item.GetItemMaxStackSizeByID, itemID)
    if ok and n then return n end
  end
  local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if not info then return nil end
  if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, itemID) end
  return (select(8, info(itemID)))
end

function FF.IsCommodity(key)
  local known = FF.kind[key.itemID]
  if known then return known == "commodity" end
  if C_AuctionHouse.GetItemKeyInfo then
    local info = C_AuctionHouse.GetItemKeyInfo(key)
    if info and info.isCommodity ~= nil then return info.isCommodity end
  end
  return nil
end

---------------------------------------------------------------------------
-- Market reference (is the relist price realistic?)
---------------------------------------------------------------------------
local function Median(t)
  if #t == 0 then return nil end
  table.sort(t)
  return t[ceil(#t / 2)]
end

-- Auctionator's last-seen price, through its public API.
function FF.AuctionatorPrice(itemID)
  local api = Auctionator and Auctionator.API and Auctionator.API.v1
  if not api or not api.GetAuctionPriceByItemID then return nil end
  local ok, price = pcall(api.GetAuctionPriceByItemID, "Migaloo", itemID)
  local age
  if api.GetAuctionAgeByItemID then
    local ok2, a = pcall(api.GetAuctionAgeByItemID, "Migaloo", itemID)
    if ok2 then age = a end
  end
  return ok and price or nil, age
end

-- Market statistics. Each day of history holds the lowest buyout seen that day (and the
-- highest of those lows). Only days within cfg.marketMaxAge count; older data is stale.
FF.MARKET_STATS = {
  { key = "min",    label = "Min",    color = { 0.20, 0.80, 0.30 } },
  { key = "mean",   label = "Mean",   color = { 0.75, 0.45, 1.00 } },
  { key = "median", label = "Median", color = { 0.35, 0.60, 1.00 } },
  { key = "max",    label = "Max",    color = { 0.90, 0.25, 0.25 } },
}
FF.MARKET_STAT_NAMES = { min = "Min", mean = "Mean", median = "Median", max = "Max", latest = "Latest" }

local function TrueMedian(t)
  local c = {}
  for i, v in ipairs(t) do c[i] = v end
  table.sort(c)
  local n = #c
  if n % 2 == 1 then return c[(n + 1) / 2] end
  return floor((c[n / 2] + c[n / 2 + 1]) / 2 + 0.5)
end

-- lows: one price per day, newest first; highs: the day's highest price (optional)
local function Stats(lows, highs, source, newestAge)
  if #lows == 0 then return nil end
  local sum, lo, hi = 0, math.huge, 0
  for _, v in ipairs(lows) do sum, lo, hi = sum + v, min(lo, v), max(hi, v) end
  for _, v in ipairs(highs) do hi = max(hi, v) end
  return {
    min = lo, max = hi, mean = floor(sum / #lows + 0.5), median = TrueMedian(lows), latest = lows[1],
    days = #lows, source = source, newestAge = newestAge or 0,
  }
end

-- Auctionator's daily history (not part of its public API, so every step is guarded).
local function AuctionatorStats(itemID, maxAge)
  local adb = Auctionator and Auctionator.Database
  if type(adb) ~= "table" or type(adb.GetPriceHistory) ~= "function" then return nil end
  local ok, hist = pcall(adb.GetPriceHistory, adb, tostring(itemID))
  if not ok or type(hist) ~= "table" or #hist == 0 then return nil end
  local _, newestAge = FF.AuctionatorPrice(itemID) -- age in days of the newest entry
  newestAge = tonumber(newestAge) or 0
  local newestDay = tonumber(hist[1].rawDay)
  local lows, highs = {}, {}
  for _, e in ipairs(hist) do
    local day = tonumber(e.rawDay)
    local age = (newestDay and day) and newestAge + (newestDay - day) or newestAge
    if age > maxAge then break end
    local p = e.minSeen or e.price or e.min
    if type(p) == "number" and p > 0 then
      lows[#lows + 1] = p
      if type(e.maxSeen) == "number" then highs[#highs + 1] = e.maxSeen end
    end
  end
  return Stats(lows, highs, "Auctionator", newestAge)
end

-- Migaloo's own scan history (cheapest price per day).
local function OwnStats(itemID, maxAge)
  local h = FF.db and FF.db.history[itemID]
  if not h then return nil end
  local today = floor(time() / 86400)
  local days = {}
  for day, d in pairs(h) do
    if day > today - maxAge and d.hi > 0 then days[#days + 1] = day end
  end
  table.sort(days, function(a, b) return a > b end)
  local lows, highs = {}, {}
  for _, day in ipairs(days) do
    lows[#lows + 1] = h[day].lo
    highs[#highs + 1] = h[day].hi
  end
  return Stats(lows, highs, "Migaloo scans", days[1] and today - days[1])
end

-- Other price addons, when installed: one market value each, no history.
local function ExternalStats(itemID)
  if TSM_API and TSM_API.GetCustomPriceValue then
    local ok, v = pcall(TSM_API.GetCustomPriceValue, "dbmarket", "i:" .. itemID)
    if ok and type(v) == "number" and v > 0 then return Stats({ v }, {}, "TSM market value", 0) end
  end
  local auc = AucAdvanced and AucAdvanced.API
  if auc and auc.GetMarketValue then
    local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local link = info and select(2, info(itemID))
    if link then
      local ok, v = pcall(auc.GetMarketValue, link)
      if ok and type(v) == "number" and v > 0 then return Stats({ v }, {}, "Auctioneer market value", 0) end
    end
  end
end

function FF.MarketStats(itemID)
  local maxAge = FF.cfg.marketMaxAge or 30
  local S = AuctionatorStats(itemID, maxAge)
  if S then return S end
  S = ExternalStats(itemID)
  if S then return S end
  local price, age = FF.AuctionatorPrice(itemID)
  if price and (tonumber(age) or 0) <= maxAge then
    return Stats({ price }, {}, "Auctionator last price", tonumber(age))
  end
  return OwnStats(itemID, maxAge)
end

-- Market value (the statistic picked in Settings), a label saying where it came from, and all stats.
function FF.MarketReference(itemID)
  local S = FF.MarketStats(itemID)
  if not S then return nil, nil, nil end
  local which = FF.cfg.marketStat or "median"
  local value = S[which] or S.median
  local label = ("%s of %d day%s (%s)"):format(FF.MARKET_STAT_NAMES[which] or which, S.days,
    S.days == 1 and "" or "s", S.source)
  return value, label, S
end

---------------------------------------------------------------------------
-- Analysis
---------------------------------------------------------------------------
-- Reads the current search results for an item key and builds:
--   A.results : one entry per Blizzard result row
--   A.sorted  : the same entries, cheapest first
--   A.levels  : results merged by unit price, cheapest first
--   A.peaks   : levels holding a large share of the listed volume
-- Commodities can be bought in any quantity; other items only as whole auctions (r.whole).
function FF.Analyze(key)
  local itemID = key.itemID
  local rows, full = {}, true
  local isCom = FF.IsCommodity(key)
  local nCom = C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0
  if isCom == nil then isCom = nCom > 0 end

  if isCom then
    for i = 1, nCom do
      local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
      if r and r.unitPrice then
        local own = r.numOwnerItems or 0
        rows[#rows + 1] = { index = i, price = r.unitPrice, qty = max(0, (r.quantity or 0) - own), own = own }
      end
    end
    full = not C_AuctionHouse.HasFullCommoditySearchResults or C_AuctionHouse.HasFullCommoditySearchResults(itemID)
  else
    -- Items that can't stack: identical auctions come back grouped as one row whose quantity is the
    -- number of auctions and whose buyout is the price of ONE. Each purchase buys one of them.
    local single = FF.MaxStack(itemID) == 1
    local n = C_AuctionHouse.GetNumItemSearchResults(key) or 0
    for i = 1, n do
      local r = C_AuctionHouse.GetItemSearchResultInfo(key, i)
      if r and r.buyoutAmount and r.buyoutAmount > 0 then
        local q = max(1, r.quantity or 1)
        if single then
          local mine = r.containsOwnerItem and 1 or 0
          rows[#rows + 1] = {
            index = i, price = r.buyoutAmount, qty = q - mine, own = mine,
            grouped = true, buyout = r.buyoutAmount, auctionID = r.auctionID,
          }
        else
          local mine = r.containsOwnerItem and q or 0
          rows[#rows + 1] = {
            index = i, price = floor(r.buyoutAmount / q), qty = q - mine, own = mine,
            whole = true, buyout = r.buyoutAmount, auctionID = r.auctionID,
          }
        end
      end
    end
    full = not C_AuctionHouse.HasFullItemSearchResults or C_AuctionHouse.HasFullItemSearchResults(key)
  end
  local A = FF.AnalyzeRows(key, isCom, rows, { history = true })
  A.full = full
  return A
end

-- The analysis itself, on any list of rows { index, price, qty, own, [whole, buyout, auctionID] }.
-- opts.total: total units listed (when rows hold only the cheapest levels)
-- opts.budget: gold to plan with (default: this character's)   opts.history: record price history
function FF.AnalyzeRows(key, isCom, rows, opts)
  opts = opts or {}
  local cfg = FF.cfg
  local itemID = key.itemID
  local A = { key = key, itemID = itemID, results = {}, sorted = {}, levels = {}, peaks = {}, total = 0 }
  A.commodity = isCom

  local byPrice = {}
  local function addResult(res)
    A.results[res.index] = res
    table.insert(A.sorted, res)
    local lvl = byPrice[res.price]
    if not lvl then
      lvl = { price = res.price, qty = 0, own = 0, results = {} }
      byPrice[res.price] = lvl
      table.insert(A.levels, lvl)
    end
    lvl.qty = lvl.qty + res.qty
    lvl.own = lvl.own + res.own
    table.insert(lvl.results, res)
    res.level = lvl
    A.total = A.total + res.qty
  end

  for _, res in ipairs(rows) do addResult(res) end
  if opts.total and opts.total > A.total then A.total = opts.total end

  table.sort(A.sorted, function(a, b)
    if a.price ~= b.price then return a.price < b.price end
    return a.index < b.index
  end)
  table.sort(A.levels, function(a, b) return a.price < b.price end)

  A.byPrice = byPrice
  A.vendor = FF.VendorPrice(itemID)
  A.budget = opts.budget or FF.Budget()
  A.ref, A.refLabel, A.stats = FF.MarketReference(itemID)
  A.ceiling = A.ref and floor(A.ref * cfg.maxOverMarket) or nil

  -- Peaks: price levels that hold a big chunk of the volume ("walls").
  local minUnits = A.commodity and cfg.minPeakUnits or 2
  A.peakThreshold = max(minUnits, ceil(cfg.peakShare * A.total))
  for _, l in ipairs(A.levels) do
    if l.qty >= A.peakThreshold then
      l.peak = true
      table.insert(A.peaks, l)
      if #A.peaks >= cfg.maxPeaks then break end
    end
  end
  if #A.peaks == 0 and #A.levels > 0 then
    local best = A.levels[1]
    for _, l in ipairs(A.levels) do if l.qty > best.qty then best = l end end
    best.peak = true
    table.insert(A.peaks, best)
  end

  -- Plain affordability, cheapest first, purchase price only.
  local remaining, cumQty, cumCost = A.budget, 0, 0
  for _, r in ipairs(A.sorted) do
    local can
    if r.whole then
      can = (r.qty > 0 and remaining >= r.buyout) and r.qty or 0
      if can > 0 then remaining = remaining - r.buyout end
    else
      can = r.price > 0 and min(r.qty, floor(remaining / r.price)) or 0
      remaining = remaining - can * r.price
    end
    r.affordQty = can
    r.afford = (r.qty > 0 and can >= r.qty) and "full" or (can > 0 and "partial" or nil)
  end
  for _, l in ipairs(A.levels) do
    local q = 0
    for _, r in ipairs(l.results) do q = q + (r.affordQty or 0) end
    cumQty = cumQty + l.qty
    cumCost = cumCost + l.qty * l.price
    l.cumQty, l.cumCost = cumQty, cumCost
    l.affordQty = q
    l.afford = (l.qty > 0 and q >= l.qty) and "full" or (q > 0 and "partial" or nil)
  end

  for _, p in ipairs(A.peaks) do p.plan = FF.Plan(A, p, false) end
  if opts.history then FF.RecordHistory(A) end
  return A
end

-- Work out the flip for "relist everything at this level's price".
-- mark = true writes per-row flags (zone / zoneAfford / zoneQty) used for highlighting.
function FF.Plan(A, level, mark)
  local cfg = FF.cfg
  local sellPrice = max(1, level.price - (level.exact and 0 or (cfg.undercut or 0)))
  local sellNet = floor(sellPrice * (1 - cfg.ahCut))     -- what you receive per unit = break-even buy price
  local maxBuy = sellNet - max(0, cfg.minProfitPerUnit)  -- highest unit price worth buying at
  local depUnit = A.vendor * cfg.depositRate

  local P = {
    level = level, sellPrice = sellPrice, sellNet = sellNet, breakeven = sellNet,
    maxBuy = maxBuy, depUnit = depUnit,
    zoneQty = 0, zoneCost = 0, buyQty = 0, buyCost = 0, belowQty = 0, sameQty = 0, lossQty = 0,
    buyList = {},  -- whole auctions to buy, cheapest first (non-commodities)
  }

  local clear = cfg.buyMode == "clear"
  local remaining = A.budget
  for _, r in ipairs(A.sorted) do
    if mark then r.zone, r.zoneAfford, r.zoneQty, r.loss, r.ahead = nil, nil, nil, nil, nil end
    local wanted = r.qty > 0 and (r.price <= maxBuy or (clear and r.price < sellPrice))
    if wanted then
      local cost = r.whole and r.buyout or r.qty * r.price
      P.zoneQty = P.zoneQty + r.qty
      P.zoneCost = P.zoneCost + cost
      local can
      if r.whole then
        local need = r.buyout + r.qty * depUnit
        can = remaining >= need and r.qty or 0
        if can > 0 then
          remaining = remaining - need
          P.buyCost = P.buyCost + r.buyout
          table.insert(P.buyList, r)
        end
      else
        local per = r.price + depUnit
        can = per > 0 and min(r.qty, floor(remaining / per)) or 0
        if can > 0 then
          remaining = remaining - can * per
          P.buyCost = P.buyCost + can * r.price
          if r.grouped then table.insert(P.buyList, r) end -- one auction per purchase
        end
      end
      P.buyQty = P.buyQty + can
      if r.price > maxBuy then P.lossQty = P.lossQty + can end
      P.belowQty = P.belowQty + (r.qty - can)
      if mark then
        r.zone = true
        r.loss = r.price > maxBuy
        r.zoneQty = can
        r.zoneAfford = (can >= r.qty) and "full" or (can > 0 and "partial" or nil)
        r.ahead = can < r.qty
      end
    elseif r.price < sellPrice then
      P.belowQty = P.belowQty + r.qty
      if mark then r.ahead = true end
    elseif r.price == sellPrice then
      P.sameQty = P.sameQty + r.qty
    end
  end

  P.deposit = ceil(P.buyQty * depUnit)
  P.zoneDeposit = ceil(P.zoneQty * depUnit)
  P.zoneNeeded = P.zoneCost + P.zoneDeposit
  P.affordAll = P.zoneQty > 0 and P.zoneNeeded <= A.budget
  P.profit = P.buyQty * sellNet - P.buyCost
  P.zoneProfit = P.zoneQty * sellNet - P.zoneCost
  P.roi = P.buyCost > 0 and (P.profit / P.buyCost) or 0
  P.ratio = A.ref and A.ref > 0 and (sellPrice / A.ref) or nil
  P.realistic = not A.ceiling or sellPrice <= A.ceiling
  -- Units still cheaper than you after buying sell first; too many and it isn't a flip.
  P.allowedAhead = floor(max(0, cfg.maxAheadShare or 0) * P.buyQty)
  P.blocked = P.buyQty > 0 and P.belowQty > P.allowedAhead
  return P
end

-- A real flip: something to buy, a profit, and not stuck behind cheaper listings.
function FF.IsFlip(p) return p ~= nil and p.buyQty > 0 and p.profit > 0 and not p.blocked end
local Good = FF.IsFlip

-- The plan shown in lists and used as the default target:
-- your own target price if set, else the most profitable *realistic* peak.
-- Second return: the best unrealistic plan, if it beat every realistic one.
function FF.BestPlan(A)
  local t = FF.db and FF.db.targets[A.itemID]
  if t then return FF.Plan(A, FF.VirtualLevel(A, t), false) end
  local best, bestUnreal, firstReal
  for _, p in ipairs(A.peaks) do
    local plan = p.plan
    if plan then
      if plan.realistic then
        firstReal = firstReal or plan
        if Good(plan) and (not best or plan.profit > best.profit) then best = plan end
      elseif Good(plan) and (not bestUnreal or plan.profit > bestUnreal.profit) then
        bestUnreal = plan
      end
    end
  end
  return best or firstReal, (not best) and bestUnreal or nil
end

-- The best plan ignoring this character's gold: the whole profitable bracket, for Flip Finder.
FF.UNLIMITED = 2 ^ 50
function FF.UnlimitedPlan(A)
  local saved, plans = A.budget, {}
  A.budget = FF.UNLIMITED
  for i, p in ipairs(A.peaks) do plans[i] = p.plan; p.plan = FF.Plan(A, p, false) end
  local best = FF.BestPlan(A)
  for i, p in ipairs(A.peaks) do p.plan = plans[i] end
  A.budget = saved
  return best
end

-- A target price of your own (may not be listed). exact = sell at exactly this price.
function FF.VirtualLevel(A, price)
  local real = A.byPrice[price]
  local cumQty, cumCost = 0, 0
  for _, l in ipairs(A.levels) do
    if l.price <= price then cumQty, cumCost = l.cumQty, l.cumCost end
  end
  return {
    price = price, qty = real and real.qty or 0, own = real and real.own or 0,
    results = real and real.results or {}, virtual = not real, exact = true,
    cumQty = cumQty, cumCost = cumCost,
  }
end

---------------------------------------------------------------------------
-- Migaloo's own price history: one record per item per day, kept 60 days.
---------------------------------------------------------------------------
local HISTORY_DAYS = 60

function FF.RecordHistory(A)
  if not FF.db or #A.levels == 0 then return end
  local day = floor(time() / 86400)
  local h = FF.db.history[A.itemID]
  if not h then h = {}; FF.db.history[A.itemID] = h end
  local d = h[day]
  if not d then d = { lo = math.huge, hi = 0, peakSum = 0, peakN = 0, vol = 0 }; h[day] = d end
  local cheapest = A.levels[1].price
  d.lo, d.hi = min(d.lo, cheapest), max(d.hi, cheapest)
  local p = A.peaks[1]
  if p then
    local key = cheapest .. ":" .. p.price .. ":" .. A.total
    if d.lastKey ~= key then
      d.lastKey = key
      d.peakSum, d.peakN = d.peakSum + p.price, d.peakN + 1
    end
  end
  d.vol = max(d.vol, A.total)
  for k in pairs(h) do
    if k < day - HISTORY_DAYS then h[k] = nil end
  end
end

function FF.HistorySummary(itemID, days)
  local h = FF.db and FF.db.history[itemID]
  if not h then return nil end
  local today = floor(time() / 86400)
  local los, peaks = {}, {}
  local low, high, n = math.huge, 0, 0
  for day, d in pairs(h) do
    if day > today - days and d.hi > 0 then
      n = n + 1
      table.insert(los, d.lo)
      if d.peakN > 0 then table.insert(peaks, d.peakSum / d.peakN) end
      low, high = min(low, d.lo), max(high, d.hi)
    end
  end
  if n == 0 then return nil end
  return { days = n, cheapest = Median(los), peak = Median(peaks), low = low, high = high }
end
