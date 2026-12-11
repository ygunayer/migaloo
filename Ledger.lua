-- Migaloo: profit ledger shared by all characters on this WoW account
--
-- What gets recorded (each on the character that does it):
--   buy    - a commodity purchase (or item buyout) made at the AH
--   sale   - a sale, when you collect the "Auction successful" money from the mailbox
--            (gross price and AH cut come from the mail invoice)
--   cancel - an auction you cancelled: its deposit is lost. Deposits of auctions that sell
--            or expire come back, so they're never counted as a cost.
-- Also kept per character: gold, own auctions (sold / still listed) and uncollected sale mail.
local _, FF = ...

local floor, max, min = math.floor, math.max, math.min

local function Record(e)
  e.t = e.t or time()
  e.char = FF.CharKey()
  table.insert(FF.db.ledger, e)
  if FF.RefreshLedger then FF.RefreshLedger() end
end

local function Char()
  local ck = FF.CharKey()
  FF.db.chars = FF.db.chars or {}
  local c = FF.db.chars[ck]
  if not c then c = {}; FF.db.chars[ck] = c end
  return c, ck
end

---------------------------------------------------------------------------
-- Character gold
---------------------------------------------------------------------------
local function SaveMoney()
  local c = Char()
  c.money = GetMoney()
  c.class = select(2, UnitClass("player"))
  c.level = UnitLevel("player")
  c.race = UnitRace("player")
  c.zone = GetZoneText()
  c.seen = time()
  if FF.RefreshLedger then FF.RefreshLedger() end
end
-- Not at logout: by then the game already reports 0 gold. Right after login it can too,
-- so read it a few seconds later; every real change arrives as PLAYER_MONEY.
FF.On("PLAYER_ENTERING_WORLD", function()
  C_Timer.After(3, SaveMoney)
  C_Timer.After(15, SaveMoney)
end)
FF.On("PLAYER_MONEY", SaveMoney)
FF.On("ZONE_CHANGED_NEW_AREA", function() C_Timer.After(1, SaveMoney) end)
FF.On("PLAYER_LEVEL_UP", function() C_Timer.After(1, SaveMoney) end)

---------------------------------------------------------------------------
-- Purchases
---------------------------------------------------------------------------
local quote = {}
local pendingBuy
local pendingBids = {}
local lastItemKey

FF.On("COMMODITY_PRICE_UPDATED", function(unitPrice, totalPrice)
  quote.unit, quote.total = unitPrice, totalPrice
end)

FF.On("COMMODITY_PURCHASE_SUCCEEDED", function()
  local p = pendingBuy
  pendingBuy = nil
  if not p then return end
  local total = p.total
  if not total and FF.A and FF.A.itemID == p.itemID then
    -- No quote seen: estimate from the cheapest listed units.
    total = 0
    local left = p.qty
    for _, r in ipairs(FF.A.sorted) do
      local n = min(left, r.qty)
      total = total + n * r.price
      left = left - n
      if left <= 0 then break end
    end
  end
  Record({ kind = "buy", itemID = p.itemID, item = FF.StoredName(p.itemID), qty = p.qty, amount = total or 0 })
  FF.Print(("bought %s x%s for %s"):format(FF.ItemName(p.itemID), FF.Num(p.qty), FF.Money(total or 0)))
end)

FF.On("COMMODITY_PURCHASE_FAILED", function() pendingBuy = nil end)

FF.On("ITEM_SEARCH_RESULTS_UPDATED", function(itemKey) lastItemKey = itemKey end)

FF.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(auctionID)
  local p = pendingBids[auctionID]
  pendingBids[auctionID] = nil
  if not p then return end
  local name = "?"
  if p.itemKey and C_AuctionHouse.GetItemKeyInfo then
    local info = C_AuctionHouse.GetItemKeyInfo(p.itemKey)
    name = info and info.itemName or FF.StoredName(p.itemKey.itemID)
  end
  Record({ kind = "buy", itemID = p.itemKey and p.itemKey.itemID, item = name, qty = 1, amount = p.amount })
end)

---------------------------------------------------------------------------
-- Deposits: measured when posting (money that leaves your bags), remembered per
-- unit, and only booked as a loss when you cancel.
---------------------------------------------------------------------------
local pendingPost

local function OnPost(item, duration, quantity)
  local itemID
  if item and C_Item then
    local ok, id = pcall(C_Item.GetItemID, item); if ok then itemID = id end
  end
  pendingPost = { money = GetMoney(), at = GetTime(), itemID = itemID, qty = quantity or 1 }
end

FF.On("PLAYER_MONEY", function()
  local p = pendingPost
  if not p then return end
  if GetTime() - p.at > 10 then pendingPost = nil; return end
  local now = GetMoney()
  if now < p.money and p.itemID and p.qty > 0 then
    FF.db.depUnit = FF.db.depUnit or {}
    FF.db.depUnit[p.itemID] = (p.money - now) / p.qty
    pendingPost = nil
  end
end)

local function DepositFor(itemID, qty)
  local per = FF.db.depUnit and FF.db.depUnit[itemID]
  if not per then per = FF.VendorPrice(itemID) * FF.cfg.depositRate end
  return math.ceil(per * qty)
end

---------------------------------------------------------------------------
-- Own auctions (snapshot each time the AH tells us about them)
---------------------------------------------------------------------------
local function AuctionName(a)
  local name = a.itemLink and a.itemLink:match("%[(.-)%]")
  return name or FF.StoredName(a.itemKey.itemID)
end

local function IsSold(a)
  if Enum and Enum.AuctionStatus and Enum.AuctionStatus.Sold then return a.status == Enum.AuctionStatus.Sold end
  return a.status == 1
end

local function SnapshotOwned()
  if not C_AuctionHouse.GetNumOwnedAuctions then return end
  local list = {}
  for i = 1, C_AuctionHouse.GetNumOwnedAuctions() do
    local a = C_AuctionHouse.GetOwnedAuctionInfo(i)
    if a and a.itemKey then
      local qty = a.quantity or 1
      local buyout = a.buyoutAmount or 0
      -- commodity auctions report the unit price, item auctions the whole buyout
      local total = FF.IsCommodity(a.itemKey) and buyout * qty or buyout
      FF.RememberName(AuctionName(a), a.itemKey.itemID)
      list[#list + 1] = { item = AuctionName(a), itemID = a.itemKey.itemID, qty = qty, total = total, sold = IsSold(a) }
    end
  end
  local c = Char()
  c.auctions, c.auctionsAt = list, time()
  if FF.RefreshLedger then FF.RefreshLedger() end
end

local function QueryOwned()
  if C_AuctionHouse.QueryOwnedAuctions and AuctionHouseFrame and AuctionHouseFrame:IsShown() then
    C_AuctionHouse.QueryOwnedAuctions(FF.Sorts())
  end
end

FF.On("OWNED_AUCTIONS_UPDATED", SnapshotOwned)
FF.On("AUCTION_HOUSE_SHOW", function() C_Timer.After(1.5, QueryOwned) end)
FF.On("AUCTION_HOUSE_AUCTION_CREATED", function() C_Timer.After(1, QueryOwned) end)

local pendingCancel = {}

local function OnCancel(auctionID)
  if not C_AuctionHouse.GetNumOwnedAuctions then return end
  for i = 1, C_AuctionHouse.GetNumOwnedAuctions() do
    local a = C_AuctionHouse.GetOwnedAuctionInfo(i)
    if a and a.auctionID == auctionID and a.itemKey then
      local qty = a.quantity or 1
      pendingCancel[auctionID] = {
        kind = "cancel", itemID = a.itemKey.itemID, item = AuctionName(a), qty = qty,
        amount = DepositFor(a.itemKey.itemID, qty),
      }
      break
    end
  end
  local valid = not (C_EventUtils and C_EventUtils.IsEventValid) or C_EventUtils.IsEventValid("AUCTION_CANCELED")
  if not valid and pendingCancel[auctionID] then
    Record(pendingCancel[auctionID]); pendingCancel[auctionID] = nil
  end
end

FF.On("AUCTION_CANCELED", function(auctionID)
  local p = pendingCancel[auctionID]
  pendingCancel[auctionID] = nil
  if p then Record(p) end
  C_Timer.After(1, QueryOwned)
end)

---------------------------------------------------------------------------
-- Sales (from mailbox invoices, when the money is collected)
---------------------------------------------------------------------------
local mailSnap = {}
local consumed = {} -- [index] = { key = ..., at = GetTime() }

local function SnapshotInbox()
  wipe(mailSnap)
  local pending = {}
  for i = 1, (GetInboxNumItems() or 0) do
    local _, _, _, subject, money, _, daysLeft = GetInboxHeaderInfo(i)
    local invoiceType, itemName, buyer, bid, _, deposit, consignment, _, _, _, count = GetInboxInvoiceInfo(i)
    if invoiceType == "seller" and money and money > 0 then
      local key = table.concat({ tostring(subject), money, floor((daysLeft or 0) * 24) }, "|")
      local c = consumed[i]
      if not (c and c.key == key and GetTime() - c.at < 2) then
        mailSnap[i] = {
          key = key, item = itemName or "?", buyer = buyer, bid = bid or money,
          deposit = deposit or 0, cut = consignment or 0, qty = count or 1,
        }
        pending[#pending + 1] = { item = itemName or "?", qty = count or 1, total = bid or money, cut = consignment or 0 }
      end
    end
  end
  local c = Char()
  c.mail, c.mailAt = pending, time()
end

-- A collected sale is no longer "sold, money on the way": drop one matching sold auction.
local function ForgetSold(item, qty)
  local c = Char()
  for i, a in ipairs(c.auctions or {}) do
    if a.sold and a.item == item and a.qty == qty then table.remove(c.auctions, i); return end
  end
end

local function OnTake(index)
  local s = mailSnap[index]
  if not s then return end
  mailSnap[index] = nil
  consumed[index] = { key = s.key, at = GetTime() }
  ForgetSold(s.item, s.qty)
  Record({ kind = "sale", itemID = FF.ItemIDFromName(s.item), item = s.item, qty = s.qty, amount = s.bid,
    cut = s.cut, refund = s.deposit })
end

FF.On("MAIL_SHOW", SnapshotInbox)
FF.On("MAIL_INBOX_UPDATE", SnapshotInbox)

---------------------------------------------------------------------------
-- Hooks
---------------------------------------------------------------------------
local hooked = false
function FF.OnInit()
  if hooked then return end
  hooked = true
  FF.db.chars = FF.db.chars or {}
  local AH = C_AuctionHouse
  if AH then
    if AH.StartCommoditiesPurchase then
      hooksecurefunc(AH, "StartCommoditiesPurchase", function() wipe(quote) end)
    end
    if AH.ConfirmCommoditiesPurchase then
      hooksecurefunc(AH, "ConfirmCommoditiesPurchase", function(itemID, quantity)
        pendingBuy = { itemID = itemID, qty = quantity, total = quote.total }
      end)
    end
    if AH.PlaceBid then
      hooksecurefunc(AH, "PlaceBid", function(auctionID, bidAmount)
        pendingBids[auctionID] = { amount = bidAmount, itemKey = lastItemKey }
      end)
    end
    if AH.PostCommodity then hooksecurefunc(AH, "PostCommodity", OnPost) end
    if AH.PostItem then hooksecurefunc(AH, "PostItem", OnPost) end
    if AH.CancelAuction then hooksecurefunc(AH, "CancelAuction", OnCancel) end
  end
  if TakeInboxMoney then hooksecurefunc("TakeInboxMoney", OnTake) end
  if AutoLootMailItem then hooksecurefunc("AutoLootMailItem", OnTake) end
end

---------------------------------------------------------------------------
-- Summary
---------------------------------------------------------------------------
-- Realized profit = net sales (after AH cut) - cost of the units sold (average buy price,
-- all time) - deposits lost to cancelling. Old "deposit" entries from earlier versions are ignored.
-- "item:2770" (saved before the client knew the name) -> real name once it's known.
function FF.CleanItemName(name, itemID)
  local id = name and tonumber(name:match("^item:(%d+)$"))
  if not id then return name, itemID end
  local real = FF.ItemName(id)
  if real and not real:find("|c", 1, true) then return real, id end
  return name, id
end

function FF.LedgerSummary(since)
  local ledger = FF.db.ledger
  local basis = {}
  -- Learn name -> item ID from everything that has an ID: favorites, own targets, scan history,
  -- auctions. Unknown names get their data requested; the ledger redraws when it arrives.
  local ids = {}
  for _, k in ipairs(FF.db.favorites or {}) do ids[k.itemID] = true end
  for id in pairs(FF.db.targets or {}) do ids[id] = true end
  for id in pairs(FF.db.history or {}) do ids[id] = true end
  for _, c in pairs(FF.db.chars or {}) do
    for _, a in ipairs(c.auctions or {}) do if a.itemID then ids[a.itemID] = true end end
  end
  for id in pairs(ids) do
    if type(id) == "number" then
      local n = FF.ItemName(id) -- remembers the name, or requests it from the server
      if n then FF.RememberName(n, id) end
    end
  end
  for _, e in ipairs(ledger) do
    if e.itemID and e.item then FF.RememberName(e.item, e.itemID) end
    if e.kind == "buy" and (e.qty or 0) > 0 then
      local b = basis[e.item] or { q = 0, c = 0 }
      b.q, b.c = b.q + e.qty, b.c + (e.amount or 0)
      basis[e.item] = b
    end
  end
  local function avg(item)
    local b = basis[item]
    return b and b.q > 0 and (b.c / b.q) or nil
  end

  local items, charProfit = {}, {}
  local T = { bought = 0, spent = 0, sold = 0, net = 0, cancelLost = 0, cogs = 0, profit = 0 }
  local function Item(name, itemID)
    name, itemID = FF.CleanItemName(name, itemID)
    local it = items[name]
    if not it then
      it = { name = name, bought = 0, spent = 0, sold = 0, net = 0, cancelLost = 0, cogs = 0, profit = 0,
        listed = 0, listedValue = 0 }
      items[name] = it
    end
    it.itemID = it.itemID or itemID
    return it
  end

  for _, e in ipairs(ledger) do
    if (e.t or 0) >= since and e.item then
      local amount, qty = e.amount or 0, e.qty or 0
      if e.kind == "buy" then
        local it = Item(e.item, e.itemID)
        it.bought, it.spent = it.bought + qty, it.spent + amount
      elseif e.kind == "cancel" then
        local it = Item(e.item, e.itemID)
        it.cancelLost = it.cancelLost + amount
        charProfit[e.char] = (charProfit[e.char] or 0) - amount
      elseif e.kind == "sale" then
        local it = Item(e.item, e.itemID)
        local net = amount - (e.cut or 0)
        local a = avg(e.item)
        local cogs = a and qty * a or 0
        if not a then it.noBasis = true end
        it.sold, it.net, it.cogs = it.sold + qty, it.net + net, it.cogs + cogs
        charProfit[e.char] = (charProfit[e.char] or 0) + net - cogs
      end
    end
  end

  -- What's on the auction house right now (all characters, as of each one's last AH / mailbox visit)
  local cut = FF.cfg.ahCut
  local P = { committed = 0, committedProfit = 0, committedQty = 0, tentative = 0, tentativeProfit = 0, tentativeQty = 0,
    committedList = {}, tentativeList = {} }
  local chars = {}
  for ck, c in pairs(FF.db.chars or {}) do
    chars[#chars + 1] = { name = ck, money = FF.CharMoney(ck, c.money or 0), class = c.class, seen = c.seen,
      profit = charProfit[ck] or 0, auctionsAt = c.auctionsAt }
    -- sold auctions whose money isn't collected yet; mail invoices cover sales already mailed
    local mailLeft = {}
    for _, m in ipairs(c.mail or {}) do mailLeft[#mailLeft + 1] = m end
    local function addCommitted(item, qty, gross, cutAmount)
      local net = gross - cutAmount
      local a = avg(item)
      local profit = net - (a and qty * a or 0)
      P.committed, P.committedProfit, P.committedQty = P.committed + net, P.committedProfit + profit, P.committedQty + qty
      P.committedList[#P.committedList + 1] = { item = (FF.CleanItemName(item)), qty = qty, net = net, char = ck }
    end
    for _, a in ipairs(c.auctions or {}) do
      if a.sold then
        local matched
        for i, m in ipairs(mailLeft) do
          if m.item == a.item and m.qty == a.qty then matched = i; break end
        end
        if matched then table.remove(mailLeft, matched) end
        addCommitted(a.item, a.qty, a.total, floor(a.total * cut))
      else
        local net = floor(a.total * (1 - cut))
        local av = avg(a.item)
        P.tentative = P.tentative + net
        P.tentativeProfit = P.tentativeProfit + net - (av and a.qty * av or 0)
        P.tentativeQty = P.tentativeQty + a.qty
        P.tentativeList[#P.tentativeList + 1] = { item = (FF.CleanItemName(a.item)), qty = a.qty, net = net, char = ck }
        local it = Item(a.item, a.itemID)
        it.listed, it.listedValue = it.listed + a.qty, it.listedValue + net
      end
    end
    for _, m in ipairs(mailLeft) do addCommitted(m.item, m.qty, m.total, m.cut or floor(m.total * cut)) end
  end

  local itemList = {}
  for _, it in pairs(items) do
    it.itemID = it.itemID or FF.ItemIDFromName(it.name)
    it.profit = it.net - it.cogs - it.cancelLost
    if it.bought > 0 or it.sold > 0 or it.listed > 0 or it.cancelLost > 0 then
      table.insert(itemList, it)
      T.bought, T.spent, T.sold, T.net = T.bought + it.bought, T.spent + it.spent, T.sold + it.sold, T.net + it.net
      T.cancelLost, T.cogs, T.profit = T.cancelLost + it.cancelLost, T.cogs + it.cogs, T.profit + it.profit
    end
  end
  table.sort(itemList, function(a, b)
    if a.profit ~= b.profit then return a.profit > b.profit end
    return a.name < b.name
  end)
  table.sort(chars, function(a, b) return a.money > b.money end)
  T.gold = 0
  for _, c in ipairs(chars) do T.gold = T.gold + c.money end
  return T, itemList, chars, P
end

---------------------------------------------------------------------------
-- Ledger window
---------------------------------------------------------------------------
local win
local ROW_H = 22
local periods = { { "Today", "today" }, { "7 days", 7 }, { "30 days", 30 }, { "All time", 0 } }
local period = 7
local itemOffset = 0
local lastItems = {}

local function SinceFor(p)
  if p == "today" then
    local d = date("*t"); d.hour, d.min, d.sec = 0, 0, 0
    return time(d)
  elseif p == 0 then
    return 0
  end
  return time() - p * 86400
end

local function ClassColor(class)
  local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
  if c then return c.r, c.g, c.b end
  return 0.9, 0.9, 0.9
end

local function SignedShort(v)
  if v > 0 then return "|cff33ff33+|r" .. FF.MoneyShort(v) end
  if v < 0 then return "|cffff4444-|r" .. FF.MoneyShort(-v) end
  return FF.Money(0)
end

local function ShortName(ck) return FF.DisplayName(ck) end

local Signed = FF.Signed

local function Ago(t)
  if not t then return "never" end
  local s = time() - t
  if s < 3600 then return floor(s / 60) .. "m ago" elseif s < 86400 then return floor(s / 3600) .. "h ago" end
  return floor(s / 86400) .. "d ago"
end

-- A summary tile: small label, big value, small sub-line; tooltip from a function.
local function Tile(parent, x, y, w, label)
  local t = CreateFrame("Frame", nil, parent)
  t:SetPoint("TOPLEFT", x, y)
  t:SetSize(w, 66)
  local bg = t:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints(); bg:SetColorTexture(1, 1, 1, 0.05)
  t.label = t:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  t.label:SetPoint("TOPLEFT", 10, -8)
  t.label:SetText(label)
  t.value = t:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
  t.value:SetPoint("TOPLEFT", 10, -24)
  t.sub = t:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  t.sub:SetPoint("TOPLEFT", 10, -48)
  t.sub:SetPoint("RIGHT", -8, 0)
  t.sub:SetJustifyH("LEFT")
  t.sub:SetWordWrap(false)
  t:EnableMouse(true)
  t:SetScript("OnEnter", function(self)
    if not self.tooltip then return end
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    self.tooltip()
    GameTooltip:Show()
  end)
  t:SetScript("OnLeave", GameTooltip_Hide)
  return t
end

local function ListTooltip(title, list, note)
  GameTooltip:AddLine(title)
  if note then GameTooltip:AddLine(note, 0.7, 0.7, 0.7, true) end
  if #list == 0 then GameTooltip:AddLine("Nothing.", 0.6, 0.6, 0.6) end
  for i, e in ipairs(list) do
    if i > 15 then GameTooltip:AddLine(("...and %d more"):format(#list - 15), 0.6, 0.6, 0.6); break end
    GameTooltip:AddDoubleLine(("%s x%s |cff999999(%s)|r"):format(e.item, FF.Num(e.qty), ShortName(e.char)),
      FF.Money(e.net), 1, 1, 1, 1, 1, 1)
  end
end

local function ItemRow(parent, i, w)
  local r = CreateFrame("Frame", nil, parent)
  r:SetSize(w, ROW_H)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
  r.stripe = r:CreateTexture(nil, "BACKGROUND")
  r.stripe:SetAllPoints(); r.stripe:SetColorTexture(1, 1, 1, (i % 2 == 0) and 0.04 or 0)
  local hl = r:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.08)
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetSize(16, 16); r.icon:SetPoint("LEFT", 4, 0)
  r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  r.name:SetPoint("LEFT", r.icon, "RIGHT", 6, 0); r.name:SetWidth(156)
  r.name:SetJustifyH("LEFT"); r.name:SetWordWrap(false)
  local function col(x, width)
    local fs = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    fs:SetPoint("LEFT", x, 0); fs:SetWidth(width); fs:SetJustifyH("RIGHT"); fs:SetWordWrap(false)
    return fs
  end
  r.bought = col(182, 50)
  r.sold = col(236, 50)
  r.listed = col(290, 50)
  r.profit = col(344, w - 350)
  r:EnableMouse(true)
  r:SetScript("OnEnter", function(self)
    local it = self.item
    if not it then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine(it.name)
    GameTooltip:AddDoubleLine("Bought", FF.Num(it.bought) .. " for " .. FF.Money(it.spent), 0.8, 0.8, 0.8, 1, 1, 1)
    if it.bought > 0 then
      GameTooltip:AddDoubleLine("Average buy price", FF.Money(it.spent / it.bought), 0.8, 0.8, 0.8, 1, 1, 1)
    end
    GameTooltip:AddDoubleLine("Sold", FF.Num(it.sold) .. " for " .. FF.Money(it.net) .. " after cut", 0.8, 0.8, 0.8, 1, 1, 1)
    GameTooltip:AddDoubleLine("Cost of what sold", FF.Money(it.cogs), 0.8, 0.8, 0.8, 1, 1, 1)
    if it.cancelLost > 0 then
      GameTooltip:AddDoubleLine("Deposits lost (cancelled)", FF.Money(it.cancelLost), 0.8, 0.8, 0.8, 1, 0.4, 0.4)
    end
    if it.listed > 0 then
      GameTooltip:AddDoubleLine("Still listed", FF.Num(it.listed) .. " worth " .. FF.Money(it.listedValue), 0.8, 0.8, 0.8, 1, 1, 1)
    end
    GameTooltip:AddDoubleLine("Profit", Signed(it.profit), 1, 0.82, 0, 1, 1, 1)
    if it.noBasis then
      GameTooltip:AddLine("Some sales had no recorded purchase: counted as pure profit.", 0.6, 0.6, 0.6, true)
    end
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", GameTooltip_Hide)
  return r
end

local function CharRow(parent, i, w)
  local r = CreateFrame("Frame", nil, parent)
  r:SetSize(w, 30)
  r:SetPoint("TOPLEFT", 0, -(i - 1) * 30)
  r.name = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  r.name:SetPoint("TOPLEFT", 4, -3)
  r.gold = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  r.gold:SetPoint("TOPRIGHT", -4, -3)
  r.track = r:CreateTexture(nil, "BACKGROUND")
  r.track:SetPoint("BOTTOMLEFT", 4, 5); r.track:SetPoint("BOTTOMRIGHT", -4, 5); r.track:SetHeight(4)
  r.track:SetColorTexture(1, 1, 1, 0.06)
  r.bar = r:CreateTexture(nil, "ARTWORK")
  r.bar:SetPoint("BOTTOMLEFT", 4, 5); r.bar:SetHeight(4)
  r:EnableMouse(true)
  r:SetScript("OnEnter", function(self)
    local c = self.char
    if not c then return end
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine(c.name, ClassColor(c.class))
    GameTooltip:AddDoubleLine("Gold", FF.Money(c.money), 0.8, 0.8, 0.8, 1, 1, 1)
    GameTooltip:AddDoubleLine("Flip profit (period)", Signed(c.profit), 0.8, 0.8, 0.8, 1, 1, 1)
    GameTooltip:AddDoubleLine("Last seen", Ago(c.seen), 0.8, 0.8, 0.8, 1, 1, 1)
    GameTooltip:AddDoubleLine("Auctions checked", Ago(c.auctionsAt), 0.8, 0.8, 0.8, 1, 1, 1)
    GameTooltip:Show()
  end)
  r:SetScript("OnLeave", GameTooltip_Hide)
  return r
end

function FF.RefreshLedger()
  if FF.RefreshChars then FF.RefreshChars() end
  if not win or not win:IsVisible() then return end
  local T, items, chars, P = FF.LedgerSummary(SinceFor(period))
  lastItems = items

  -- Tiles
  win.tProfit.value:SetText(Signed(T.profit))
  win.tProfit.sub:SetText(("%s sold, %s bought"):format(FF.Num(T.sold), FF.Num(T.bought)))
  win.tProfit.tooltip = function()
    GameTooltip:AddLine("Realized profit in this period")
    GameTooltip:AddDoubleLine("Net sales (after AH cut)", FF.Money(T.net), 0.8, 0.8, 0.8, 1, 1, 1)
    GameTooltip:AddDoubleLine("Cost of what sold", FF.Money(T.cogs), 0.8, 0.8, 0.8, 1, 1, 1)
    GameTooltip:AddDoubleLine("Deposits lost (cancelled)", FF.Money(T.cancelLost), 0.8, 0.8, 0.8, 1, 1, 1)
    GameTooltip:AddDoubleLine("Spent on purchases", FF.Money(T.spent), 0.8, 0.8, 0.8, 1, 1, 1)
  end

  win.tCommitted.value:SetText(FF.Money(P.committed))
  win.tCommitted.sub:SetText(("%s units, profit %s"):format(FF.Num(P.committedQty), SignedShort(P.committedProfit)))
  win.tCommitted.tooltip = function()
    ListTooltip("Committed: sold, money not collected yet", P.committedList,
      "Sold auctions and unopened sale mail, after the AH cut.")
  end

  win.tTentative.value:SetText(FF.Money(P.tentative))
  win.tTentative.sub:SetText(("%s units, profit %s"):format(FF.Num(P.tentativeQty), SignedShort(P.tentativeProfit)))
  win.tTentative.tooltip = function()
    ListTooltip("Tentative: still listed", P.tentativeList,
      "What your listings bring in after the AH cut if they all sell at their current price.")
  end

  win.tGold.value:SetText(FF.Money(T.gold))
  win.tGold.sub:SetText(("%d characters"):format(#chars))
  win.tGold.tooltip = function()
    GameTooltip:AddLine("Gold on this account")
    GameTooltip:AddLine("As of each character's last login.", 0.7, 0.7, 0.7)
  end

  -- Items
  local n = #win.itemRows
  itemOffset = max(0, min(itemOffset, #items - n))
  if win.itemsBar then win.itemsBar:FFSet(itemOffset, #items, n) end
  for i, r in ipairs(win.itemRows) do
    local it = items[i + itemOffset]
    r.item = it
    if not it then
      r:Hide()
    else
      r:Show()
      r.icon:SetTexture(it.itemID and FF.ItemIcon(it.itemID) or "Interface\\Icons\\INV_Misc_QuestionMark")
      r.name:SetText(it.name .. (it.noBasis and " |cff999999*|r" or ""))
      r.bought:SetText(it.bought > 0 and FF.Num(it.bought) or "|cff666666-|r")
      r.sold:SetText(it.sold > 0 and FF.Num(it.sold) or "|cff666666-|r")
      r.listed:SetText(it.listed > 0 and FF.Num(it.listed) or "|cff666666-|r")
      r.profit:SetText(Signed(it.profit))
    end
  end
  win.itemsEmpty:SetShown(#items == 0)
  win.itemsHeader:SetText(("Items (%d)"):format(#items))

  -- Characters
  local top = chars[1] and chars[1].money or 0
  for i, r in ipairs(win.charRows) do
    local c = chars[i]
    r.char = c
    if not c then
      r:Hide()
    else
      r:Show()
      r.name:SetText(ShortName(c.name))
      r.name:SetTextColor(ClassColor(c.class))
      r.gold:SetText(FF.Money(c.money))
      local frac = top > 0 and c.money / top or 0
      r.bar:SetWidth(max(1, (r:GetWidth() - 8) * frac))
      local cr, cg, cb = ClassColor(c.class)
      r.bar:SetColorTexture(cr, cg, cb, 0.8)
    end
  end

  for _, b in ipairs(win.periodButtons) do
    if b.period == period then b:LockHighlight() else b:UnlockHighlight() end
  end
end

-- Built into its page of the main window (800 x 580; the window's title bar covers the top 24).
local function CreateLedger(page)
  local W, H = 800, 580
  win = page
  win:SetScript("OnShow", FF.RefreshLedger)

  win.periodButtons = {}
  local prev
  for i = #periods, 1, -1 do
    local p = periods[i]
    local b = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
    b:SetSize(76, 22)
    b:SetText(p[1])
    b.period = p[2]
    if prev then b:SetPoint("RIGHT", prev, "LEFT", -4, 0) else b:SetPoint("TOPRIGHT", -16, -32) end
    b:SetScript("OnClick", function() period = p[2]; FF.RefreshLedger() end)
    table.insert(win.periodButtons, b)
    prev = b
  end

  -- Tiles
  local pad, gap = 16, 10
  local tileW = (W - 2 * pad - 3 * gap) / 4
  win.tProfit = Tile(win, pad, -62, tileW, "Realized profit")
  win.tCommitted = Tile(win, pad + (tileW + gap), -62, tileW, "Committed (sold)")
  win.tTentative = Tile(win, pad + 2 * (tileW + gap), -62, tileW, "Tentative (listed)")
  win.tGold = Tile(win, pad + 3 * (tileW + gap), -62, tileW, "Account gold")

  -- Items table (left)
  local itemsW = W - 2 * pad - 250 - 20
  local listTop = -146
  win.itemsHeader = win:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  win.itemsHeader:SetPoint("TOPLEFT", pad, listTop)
  local function colHead(text, x, width)
    local fs = win:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    fs:SetPoint("TOPLEFT", pad + x, listTop - 20)
    fs:SetWidth(width); fs:SetJustifyH("RIGHT")
    fs:SetText(text)
  end
  colHead("Bought", 182, 50)
  colHead("Sold", 236, 50)
  colHead("Listed", 290, 50)
  colHead("Profit", 344, itemsW - 20 - 350)

  local itemsFrame = CreateFrame("Frame", nil, win)
  itemsFrame:SetPoint("TOPLEFT", pad, listTop - 36)
  local nItems = floor((H + listTop - 36 - 16) / ROW_H)
  itemsFrame:SetSize(itemsW, nItems * ROW_H)
  itemsFrame:EnableMouseWheel(true)
  itemsFrame:SetScript("OnMouseWheel", function(_, delta)
    itemOffset = max(0, min(#lastItems - nItems, itemOffset - delta * 3))
    FF.RefreshLedger()
  end)
  win.itemRows = {}
  for i = 1, nItems do win.itemRows[i] = ItemRow(itemsFrame, i, itemsW - 20) end
  win.itemsBar = FF.CreateScrollBar(itemsFrame, function(pct)
    local o = FF.OffsetFor(pct, #lastItems, nItems)
    if o ~= itemOffset then itemOffset = o; FF.RefreshLedger() end
  end)
  if win.itemsBar then
    win.itemsBar:SetPoint("TOPRIGHT", itemsFrame, "TOPRIGHT", 0, 0)
    win.itemsBar:SetPoint("BOTTOMRIGHT", itemsFrame, "BOTTOMRIGHT", 0, 0)
  end
  win.itemsEmpty = itemsFrame:CreateFontString(nil, "OVERLAY", "GameFontDisable")
  win.itemsEmpty:SetPoint("TOP", 0, -20)
  win.itemsEmpty:SetText("Nothing bought or sold in this period yet.")

  -- Characters (right)
  local charX = pad + itemsW + 20
  local ch = win:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  ch:SetPoint("TOPLEFT", charX, listTop)
  ch:SetText("Characters by gold")
  local charFrame = CreateFrame("Frame", nil, win)
  charFrame:SetPoint("TOPLEFT", charX, listTop - 22)
  charFrame:SetSize(250, H + listTop - 22 - 16)
  win.charRows = {}
  for i = 1, floor(charFrame:GetHeight() / 30) do win.charRows[i] = CharRow(charFrame, i, 250) end

  local div = win:CreateTexture(nil, "ARTWORK")
  div:SetColorTexture(1, 1, 1, 0.1)
  div:SetPoint("TOPLEFT", charX - 10, listTop + 2)
  div:SetSize(1, H + listTop - 14)

  win:Hide()
end

FF.RegisterPage("ledger", { label = "Ledger", order = 1, icon = "Interface\\Icons\\INV_Misc_Note_01",
  build = CreateLedger })

function FF.ToggleLedger() FF.TogglePage("ledger") end

---------------------------------------------------------------------------
-- Characters page: one card per character (gold, auctions, money on the way, flip profit)
---------------------------------------------------------------------------
local charsPage, charsContent, charsSummary
local cards = {}
local charSort = "gold"
local CARD_W, CARD_H, CARD_GAP, COLS = 242, 152, 12, 3
local sortButtons = {}

local SORTS = {
  { "gold", "Gold", function(a, b) return a.money > b.money end },
  { "level", "Level", function(a, b) return (a.level or 0) > (b.level or 0) end },
  { "name", "Name", function(a, b) return a.name < b.name end },
  { "seen", "Last seen", function(a, b) return (a.seen or 0) > (b.seen or 0) end },
}

local function CardKV(card, i, label)
  local l = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  l:SetPoint("TOPLEFT", 12, -78 - (i - 1) * 17)
  l:SetTextColor(0.72, 0.72, 0.72)
  l:SetText(label)
  local v = card:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  v:SetPoint("TOPRIGHT", -12, -78 - (i - 1) * 17)
  v:SetJustifyH("RIGHT")
  return v
end

local function MakeCard(parent)
  local c = CreateFrame("Frame", nil, parent)
  c:SetSize(CARD_W, CARD_H)
  local bg = c:CreateTexture(nil, "BACKGROUND")
  bg:SetAllPoints(); bg:SetColorTexture(1, 1, 1, 0.05)
  c.accent = c:CreateTexture(nil, "ARTWORK")
  c.accent:SetPoint("TOPLEFT"); c.accent:SetPoint("TOPRIGHT"); c.accent:SetHeight(2)
  c.name = c:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  c.name:SetPoint("TOPLEFT", 12, -12)
  c.you = c:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  c.you:SetPoint("TOPRIGHT", -12, -14)
  c.you:SetText("YOU")
  c.info = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  c.info:SetPoint("TOPLEFT", 12, -36)
  c.info:SetTextColor(0.8, 0.8, 0.8)
  c.where = c:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  c.where:SetPoint("TOPLEFT", 12, -52)
  c.where:SetPoint("RIGHT", -12, 0)
  c.where:SetJustifyH("LEFT"); c.where:SetWordWrap(false)
  local line = c:CreateTexture(nil, "ARTWORK")
  line:SetColorTexture(1, 0.82, 0, 0.25); line:SetHeight(1)
  line:SetPoint("TOPLEFT", 12, -70); line:SetPoint("TOPRIGHT", -12, -70)
  c.gold = CardKV(c, 1, "Gold")
  c.listed = CardKV(c, 2, "Listed")
  c.coming = CardKV(c, 3, "Sold, not collected")
  c.profit = CardKV(c, 4, "Flip profit")
  return c
end

function FF.RefreshChars()
  if not charsPage or not charsPage:IsVisible() then return end
  local _, _, chars, P = FF.LedgerSummary(0)
  local db = FF.db.chars or {}
  local me = FF.CharKey()
  local per = {}
  local function Per(ck) per[ck] = per[ck] or { lq = 0, lv = 0, cv = 0 }; return per[ck] end
  for _, e in ipairs(P.tentativeList) do local t = Per(e.char); t.lq, t.lv = t.lq + e.qty, t.lv + e.net end
  for _, e in ipairs(P.committedList) do local t = Per(e.char); t.cv = t.cv + e.net end

  local list, total = {}, 0
  for _, c in ipairs(chars) do
    local d = db[c.name] or {}
    c.level, c.race, c.zone = d.level, d.race, d.zone
    list[#list + 1] = c
    total = total + c.money
  end
  for _, s in ipairs(SORTS) do
    if s[1] == charSort then table.sort(list, s[3]) end
  end

  charsSummary:SetText(("%d characters   %s gold   %s listed   %s on the way"):format(
    #list, FF.MoneyShort(total), FF.MoneyShort(P.tentative), FF.MoneyShort(P.committed)))

  for i, c in ipairs(list) do
    local card = cards[i]
    if not card then card = MakeCard(charsContent); cards[i] = card end
    card:ClearAllPoints()
    card:SetPoint("TOPLEFT", ((i - 1) % COLS) * (CARD_W + CARD_GAP), -math.floor((i - 1) / COLS) * (CARD_H + CARD_GAP))
    local r, g, b = ClassColor(c.class)
    card.accent:SetColorTexture(r, g, b, 1)
    card.name:SetText(ShortName(c.name))
    card.name:SetTextColor(r, g, b)
    card.you:SetShown(c.name == me)
    local className = c.class and LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[c.class] or ""
    card.info:SetText(c.level and ("Level %d %s %s"):format(c.level, c.race or "", className) or className)
    local seen = c.name == me and "online now" or ("seen " .. Ago(c.seen))
    card.where:SetText(c.zone and c.zone ~= "" and (c.zone .. "  -  " .. seen) or seen)
    local t = per[c.name] or { lq = 0, lv = 0, cv = 0 }
    card.gold:SetText(FF.Money(c.money))
    card.listed:SetText(t.lq > 0 and (FF.Num(t.lq) .. " |cff999999for|r " .. FF.Money(t.lv)) or "|cff666666-|r")
    card.coming:SetText(t.cv > 0 and FF.Money(t.cv) or "|cff666666-|r")
    card.profit:SetText(FF.Signed(c.profit))
    card:Show()
  end
  for i = #list + 1, #cards do cards[i]:Hide() end
  local rowsN = math.ceil(#list / COLS)
  charsContent:SetHeight(math.max(1, rowsN * (CARD_H + CARD_GAP)))
  if charsPage.sync then charsPage.sync() end

  for _, b in ipairs(sortButtons) do
    if b.key == charSort then b:LockHighlight() else b:UnlockHighlight() end
  end
end

local function CreateChars(page)
  charsPage = page
  charsSummary = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  charsSummary:SetPoint("TOPLEFT", 16, -42)
  charsSummary:SetJustifyH("LEFT")
  charsSummary:SetWordWrap(false)
  local prev
  for i = #SORTS, 1, -1 do
    local s = SORTS[i]
    local b = CreateFrame("Button", nil, page, "UIPanelButtonTemplate")
    b:SetSize(76, 22)
    b:SetText(s[2])
    b.key = s[1]
    if prev then b:SetPoint("RIGHT", prev, "LEFT", -4, 0) else b:SetPoint("TOPRIGHT", -16, -36) end
    b:SetScript("OnClick", function() charSort = s[1]; FF.RefreshChars() end)
    sortButtons[#sortButtons + 1] = b
    prev = b
  end
  charsSummary:SetPoint("RIGHT", prev, "LEFT", -12, 0)
  for _, b in ipairs(sortButtons) do
    b:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
      GameTooltip:AddLine("Sort by " .. self:GetText():lower())
      GameTooltip:Show()
    end)
    b:SetScript("OnLeave", GameTooltip_Hide)
  end
  charsContent, page.sync = FF.CreateScrollArea(page, COLS * CARD_W + (COLS - 1) * CARD_GAP, 70)
  page:HookScript("OnShow", FF.RefreshChars)
end

FF.RegisterPage("chars", { label = "Characters", order = 2, icon = "Interface\\Icons\\INV_Misc_GroupNeedMore",
  build = CreateChars })
