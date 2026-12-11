-- Migaloo: item detail view (lives in the Flipper AH tab), searching/buying,
-- data pipeline, and marks on Blizzard's own commodity list.
local _, FF = ...

local ROW_H = 16

-- Affordability is cyan, profit is green/yellow/red: never the same colour for both.
local COLORS = {
  selected = { 0.20, 0.45, 0.95, 0.40 },
  zoneFull = { 0.10, 0.80, 0.20, 0.35 },  -- profitable, you can afford it all
  zonePart = { 0.85, 0.80, 0.10, 0.35 },  -- profitable, you can afford part
  zoneNone = { 0.90, 0.20, 0.20, 0.30 },  -- profitable, out of budget
  barFull  = { 0.30, 0.80, 1.00, 0.95 },  -- you can afford the row (purchase price only)
  barPart  = { 0.30, 0.80, 1.00, 0.35 },  -- you can afford part of it
  loss     = { 0.95, 0.55, 0.10, 0.30 },  -- bought above break-even to clear the way ("clear" mode)
  ahead    = { 0.55, 0.35, 0.25, 0.18 },  -- left cheaper than you: sells before yours
}
FF.COLORS = COLORS

FF.sel = nil          -- { key = itemKey, id = itemID, ks = key string }
FF.selectedPrice = nil
FF.scan = {}          -- [key string] = { plan, unreal, total, t }

local D               -- detail view widgets
local max, min = math.max, math.min
local rows, offset = {}, 0

local function Target(itemID) return itemID and FF.db.targets[itemID] end

local function SetColor(tex, c)
  if c then tex:SetColorTexture(c[1], c[2], c[3], c[4]); tex:Show() else tex:Hide() end
end

local function BlizzardBuyFrame()
  return AuctionHouseFrame and AuctionHouseFrame.CommoditiesBuyFrame
end

local function ItemIcon(itemID)
  if C_Item and C_Item.GetItemIconByID then return C_Item.GetItemIconByID(itemID) end
  return GetItemIcon and GetItemIcon(itemID)
end
FF.ItemIcon = ItemIcon

---------------------------------------------------------------------------
-- Searching and selecting
---------------------------------------------------------------------------
local function Sorts()
  if Enum and Enum.AuctionHouseSortOrder then
    return { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
  end
  return {}
end
FF.Sorts = Sorts

function FF.SendSearch(key)
  if not (C_AuctionHouse and C_AuctionHouse.SendSearchQuery) then return end
  C_AuctionHouse.SendSearchQuery(key, Sorts(), true)
end

local function SetSel(key)
  key = FF.CopyKey(key)
  local ks = FF.KeyString(key)
  if not FF.sel or FF.sel.ks ~= ks then
    FF.sel = { key = key, id = key.itemID, ks = ks }
    FF.selectedPrice = nil
    offset = 0
    if D and D.infoScroll then D.infoScroll:SetVerticalScroll(0) end
  end
end

-- Show an item in the detail view and search it.
function FF.SelectKey(key)
  SetSel(key)
  FF.Refresh()
  if not FF.scanning then FF.SendSearch(FF.sel.key) end
end

---------------------------------------------------------------------------
-- Buying from the tab
--   commodities: Start -> server price quote -> your confirmation -> Confirm
--   other items: one click buys the cheapest profitable auction
---------------------------------------------------------------------------
local buying
local bidding -- Buy Now on a non-commodity auction: { auctionID, itemID, qty, cost, sellPrice, sellNet }

-- A line in chat in emote colour, only for you (nothing is sent to anyone).
function FF.Emote(text)
  local c = ChatTypeInfo and ChatTypeInfo.EMOTE or { r = 1, g = 0.5, b = 0.25 }
  DEFAULT_CHAT_FRAME:AddMessage("Migaloo " .. text, c.r, c.g, c.b)
end

local function SellNote(itemID, qty, cost, sellPrice, sellNet)
  local profit = qty * sellNet - cost
  FF.Emote(("bought %s x %s for %s. Sell %s at %s each (break-even %s) for about %s profit."):format(
    FF.Num(qty), FF.ItemName(itemID), FF.Money(cost), FF.Num(qty), FF.Money(sellPrice), FF.Money(sellNet),
    FF.Money(profit)))
end

StaticPopupDialogs["MIGALOO_CONFIRM_BUY"] = {
  text = "%s",
  button1 = "Buy",
  button2 = CANCEL or "Cancel",
  OnAccept = function()
    if buying then C_AuctionHouse.ConfirmCommoditiesPurchase(buying.itemID, buying.qty) end
  end,
  OnCancel = function()
    if C_AuctionHouse.CancelCommoditiesPurchase then C_AuctionHouse.CancelCommoditiesPurchase() end
    buying = nil
  end,
  timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

function FF.BuyPlan()
  local P, A = FF.plan, FF.A
  if not P or P.buyQty <= 0 or not A then return end
  if A.commodity then
    buying = { itemID = A.itemID, qty = P.buyQty, planned = P.buyCost, sellNet = P.sellNet, sellPrice = P.sellPrice }
    C_AuctionHouse.StartCommoditiesPurchase(A.itemID, P.buyQty)
  else
    local r = P.buyList[1]
    if r and r.auctionID then
      C_AuctionHouse.PlaceBid(r.auctionID, r.buyout)
    end
  end
end

-- Buy Now (Flip Finder's panel). Commodities: the first click asks the server for a price; if it's
-- no worse than planned the same button becomes "Confirm", otherwise the purchase is called off.
-- Other items: each click buys the next auction of the plan.
function FF.BuyNow()
  local b = buying
  if b and b.now then
    if b.quote and not b.confirmed then
      b.confirmed = true
      C_AuctionHouse.ConfirmCommoditiesPurchase(b.itemID, b.qty)
      FF.UpdateDetail()
    end
    return
  end
  local P, A = FF.plan, FF.A
  if not P or not A or not FF.IsFlip(P) then return end
  if A.commodity then
    buying = { now = true, itemID = A.itemID, qty = P.buyQty, planned = P.buyCost, sellNet = P.sellNet,
      sellPrice = P.sellPrice }
    C_AuctionHouse.StartCommoditiesPurchase(A.itemID, P.buyQty)
  else
    local r = P.buyList[1]
    if not (r and r.auctionID) or bidding then return end
    bidding = { auctionID = r.auctionID, itemID = A.itemID, qty = r.grouped and 1 or r.qty, cost = r.buyout,
      sellPrice = P.sellPrice, sellNet = P.sellNet }
    C_AuctionHouse.PlaceBid(r.auctionID, r.buyout)
  end
  FF.UpdateDetail()
end

-- Text and state of the buy button while the detail view sits in Flip Finder's panel.
local function BuyNowButton(btn, A, P)
  local b = buying
  if b and b.now then
    if b.confirmed then
      btn:Disable(); btn:SetText("Buying...")
    elseif b.quote then
      btn:Enable(); btn:SetText(("Confirm: %s for %s"):format(FF.Num(b.qty), FF.Money(b.quote)))
    else
      btn:Disable(); btn:SetText("Checking the price...")
    end
    return
  end
  if bidding then btn:Disable(); btn:SetText("Buying..."); return end
  if not btn:IsEnabled() or not P then return end
  if A.commodity then
    btn:SetText(("Buy Now: %s for %s"):format(FF.Num(P.buyQty), FF.Money(P.buyCost)))
  else
    local r = P.buyList[1]
    if r.grouped then
      btn:SetText(("Buy Now: 1 for %s  (1 of %d)"):format(FF.Money(r.buyout), P.buyQty))
    else
      btn:SetText(("Buy Now: %s x%d  (1 of %d)"):format(FF.Money(r.buyout), r.qty, #P.buyList))
    end
  end
end

FF.On("COMMODITY_PRICE_UPDATED", function(_, totalPrice)
  local b = buying
  if not b or not totalPrice then return end
  if b.now then
    local profit = b.qty * b.sellNet - totalPrice
    if profit <= 0 or totalPrice > b.planned * 1.02 + 1 then
      if C_AuctionHouse.CancelCommoditiesPurchase then C_AuctionHouse.CancelCommoditiesPurchase() end
      buying = nil
      FF.Emote(("called off: %s x %s now costs %s (planned %s)%s."):format(FF.Num(b.qty), FF.ItemName(b.itemID),
        FF.Money(totalPrice), FF.Money(b.planned), profit <= 0 and ", no longer a profit" or ""))
      if FF.sel then C_Timer.After(0.5, function() if FF.sel then FF.SendSearch(FF.sel.key) end end) end
    else
      b.quote = totalPrice
    end
    FF.UpdateDetail()
    return
  end
  local profit = b.qty * b.sellNet - totalPrice
  local text = ("Buy %s x %s for %s?\n\nPlanned cost: %s\nProfit if all sell at %s: %s"):format(
    FF.Num(b.qty), FF.ItemName(b.itemID), FF.Money(totalPrice), FF.Money(b.planned),
    FF.Money(b.sellPrice), FF.Money(profit))
  if totalPrice > b.planned then
    text = text .. "\n\n|cffff4444Price went up since the search" ..
      (profit <= 0 and " - this is no longer profitable!|r" or ".|r")
  end
  StaticPopup_Show("MIGALOO_CONFIRM_BUY", text)
end)

local function Research()
  if FF.sel then C_Timer.After(0.5, function() if FF.sel then FF.SendSearch(FF.sel.key) end end) end
end

FF.On("COMMODITY_PRICE_UNAVAILABLE", function()
  if buying and buying.now then
    FF.Emote("called off: those units aren't available any more. Searching again.")
    buying = nil
  elseif buying then FF.Print("price unavailable (someone bought them first?). Searching again."); buying = nil end
  StaticPopup_Hide("MIGALOO_CONFIRM_BUY")
  Research()
end)
FF.On("COMMODITY_PURCHASE_SUCCEEDED", function()
  local b = buying
  if not b then return end
  buying = nil
  if b.now then SellNote(b.itemID, b.qty, b.quote or b.planned, b.sellPrice, b.sellNet) end
  Research()
end)
FF.On("COMMODITY_PURCHASE_FAILED", function()
  if buying then FF.Print("purchase failed."); buying = nil; FF.UpdateDetail() end
end)
FF.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(auctionID)
  local b = bidding
  if b and (auctionID == nil or auctionID == b.auctionID) then
    bidding = nil
    SellNote(b.itemID, b.qty, b.cost, b.sellPrice, b.sellNet)
  end
  if FF.TabShown and FF.TabShown() then Research() end
end)
FF.On("AUCTION_HOUSE_SHOW_ERROR", function()
  if bidding then
    bidding = nil
    FF.Emote("called off: that auction is gone. Searching again.")
    Research()
  end
end)

---------------------------------------------------------------------------
-- Detail view construction
---------------------------------------------------------------------------
local function RowTooltip(row)
  local A, level = FF.A, row.level
  if not A or not level then return end
  local P = FF.Plan(A, level, false)
  GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
  GameTooltip:AddLine(FF.Money(level.price) .. "  x" .. FF.Num(level.qty), 1, 1, 1)
  if level.own > 0 then GameTooltip:AddLine("Yours at this price: " .. FF.Num(level.own), 0.6, 0.8, 1) end
  GameTooltip:AddDoubleLine("Units up to here", FF.Num(level.cumQty))
  GameTooltip:AddDoubleLine("Cost to buy up to here", FF.Money(level.cumCost))
  GameTooltip:AddLine(" ")
  GameTooltip:AddLine("If you relist at this price:", 1, 0.82, 0)
  if not P.realistic then
    GameTooltip:AddLine(("%.1fx the market value - unlikely to sell"):format(P.ratio or 0), 1, 0.3, 0.3)
  end
  GameTooltip:AddDoubleLine("Break-even buy price", FF.Money(P.breakeven))
  GameTooltip:AddDoubleLine("Profitable units", FF.Num(P.zoneQty))
  GameTooltip:AddDoubleLine("You can afford", FF.Num(P.buyQty))
  GameTooltip:AddDoubleLine("Expected profit", FF.Money(P.profit))
  GameTooltip:AddLine("Click to make this the target.", 0.5, 0.5, 0.5)
  GameTooltip:Show()
end

local function CreateRow(parent, i, width)
  local row = CreateFrame("Button", nil, parent)
  row:SetSize(width, ROW_H)
  row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
  row:RegisterForClicks("LeftButtonUp")
  row.bg = row:CreateTexture(nil, "BACKGROUND")
  row.bg:SetAllPoints()
  row.bar = row:CreateTexture(nil, "ARTWORK")
  row.bar:SetPoint("TOPLEFT"); row.bar:SetPoint("BOTTOMLEFT"); row.bar:SetWidth(4)
  local hl = row:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.08)

  row.price = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.price:SetPoint("LEFT", 6, 0); row.price:SetWidth(92); row.price:SetJustifyH("RIGHT")
  row.qty = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  row.qty:SetPoint("LEFT", row.price, "RIGHT", 4, 0); row.qty:SetWidth(44); row.qty:SetJustifyH("RIGHT")
  row.cum = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  row.cum:SetPoint("LEFT", row.qty, "RIGHT", 4, 0); row.cum:SetWidth(48); row.cum:SetJustifyH("RIGHT")
  row.tag = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  row.tag:SetPoint("LEFT", row.cum, "RIGHT", 6, 0); row.tag:SetPoint("RIGHT", -2, 0)
  row.tag:SetJustifyH("LEFT"); row.tag:SetWordWrap(false)

  row:SetScript("OnClick", function(self)
    if self.level and FF.sel then
      FF.selectedPrice = self.level.price
      FF.db.targets[FF.sel.id] = nil  -- a clicked row replaces your own target
      FF.Refresh()
    end
  end)
  row:SetScript("OnEnter", RowTooltip)
  row:SetScript("OnLeave", GameTooltip_Hide)
  return row
end

-- A market-price line across the price list: price tag on the left, name tag on the right.
local function TinyFont(fs)
  local font, _, flags = fs:GetFont()
  if font then fs:SetFont(font, 9, flags) end
end

local function MakeMarker(parent, width)
  local m = CreateFrame("Frame", nil, parent)
  m:SetSize(width, 12)
  m:SetFrameLevel(parent:GetFrameLevel() + 20)
  m:EnableMouse(false)
  m.line = m:CreateTexture(nil, "BORDER")
  m.line:SetHeight(2)
  m.line:SetPoint("LEFT"); m.line:SetPoint("RIGHT")
  m.price = m:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  TinyFont(m.price)
  m.price:SetPoint("LEFT", 4, 0)
  m.priceBg = m:CreateTexture(nil, "ARTWORK")
  m.priceBg:SetPoint("TOPLEFT", m.price, "TOPLEFT", -3, 2)
  m.priceBg:SetPoint("BOTTOMRIGHT", m.price, "BOTTOMRIGHT", 3, -2)
  m.name = m:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  TinyFont(m.name)
  m.name:SetPoint("RIGHT", -4, 0)
  m.nameBg = m:CreateTexture(nil, "ARTWORK")
  m.nameBg:SetPoint("TOPLEFT", m.name, "TOPLEFT", -3, 2)
  m.nameBg:SetPoint("BOTTOMRIGHT", m.name, "BOTTOMRIGHT", 3, -2)
  function m.Set(self, color, price, name)
    self.line:SetColorTexture(color[1], color[2], color[3], 0.9)
    self.priceBg:SetColorTexture(color[1] * 0.6, color[2] * 0.6, color[3] * 0.6, 0.95)
    self.nameBg:SetColorTexture(color[1] * 0.6, color[2] * 0.6, color[3] * 0.6, 0.95)
    self.price:SetText(FF.Money(price))
    self.name:SetText(name)
  end
  return m
end
FF.MakeMarker = MakeMarker

local function HideMarkers()
  if D and D.markers then for _, m in ipairs(D.markers) do m:Hide() end end
end

-- Lines where the market min / mean / median / max fall between the visible price rows.
-- Stats that land on the same spot share one line.
local function DrawMarkers(A, shown)
  HideMarkers()
  local S = A.stats
  if not S or shown == 0 then return end
  local groups, order = {}, {}
  for _, st in ipairs(FF.MARKET_STATS) do
    local v = S[st.key]
    if v then
      local j = #A.levels + 1
      for idx, lvl in ipairs(A.levels) do
        if lvl.price >= v then j = idx; break end
      end
      local b = j - 1 - offset -- line sits on top of row j
      if b >= 0 and b <= shown then
        if not groups[b] then groups[b] = { st = st, v = v, names = {} }; order[#order + 1] = b end
        table.insert(groups[b].names, st.label:lower())
      end
    end
  end
  for i, b in ipairs(order) do
    local g = groups[b]
    local m = D.markers[i]
    if not m then m = MakeMarker(D.list, D.rowW); D.markers[i] = m end
    m:ClearAllPoints()
    m:SetPoint("LEFT", D.list, "TOPLEFT", 0, -b * ROW_H)
    m:Set(g.st.color, g.v, table.concat(g.names, "/"))
    m:Show()
  end
end

-- parent: the tab frame. Builds two columns starting at x: info (infoW) and price levels (listW).
function FF.CreateDetail(parent, x, infoW, listW, height)
  D = { homeParent = parent, homeX = x, infoW = infoW, listW = listW, height = height }

  local mid = CreateFrame("Frame", nil, parent)
  mid:SetPoint("TOPLEFT", x, 0)
  mid:SetSize(infoW, height)
  D.mid = mid

  D.icon = mid:CreateTexture(nil, "ARTWORK")
  D.icon:SetSize(30, 30)
  D.icon:SetPoint("TOPLEFT", 0, -6)

  D.fav = CreateFrame("Button", nil, mid)
  D.fav:SetSize(20, 20)
  D.fav:SetPoint("TOPRIGHT", 0, -8)
  D.fav.tex = D.fav:CreateTexture(nil, "ARTWORK")
  D.fav.tex:SetAllPoints()
  D.fav.tex:SetTexture("Interface\\Common\\ReputationStar")
  D.fav:SetScript("OnClick", function()
    if FF.sel then FF.ToggleFavorite(FF.sel.key); FF.UpdateDetail() end
  end)
  D.fav:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Favorite: included in Scan favorites")
    GameTooltip:Show()
  end)
  D.fav:SetScript("OnLeave", GameTooltip_Hide)

  D.title = mid:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  D.title:SetPoint("TOPLEFT", D.icon, "TOPRIGHT", 6, -1)
  D.title:SetPoint("RIGHT", D.fav, "LEFT", -4, 0)
  D.title:SetJustifyH("LEFT")
  D.title:SetWordWrap(false)

  D.sub = mid:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  D.sub:SetPoint("TOPLEFT", D.title, "BOTTOMLEFT", 0, -2)
  D.sub:SetPoint("RIGHT", 0, 0)
  D.sub:SetJustifyH("LEFT")

  local tlabel = mid:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  tlabel:SetPoint("TOPLEFT", 0, -52)
  tlabel:SetText("Own target price:")
  D.target = CreateFrame("EditBox", nil, mid, "InputBoxTemplate")
  D.target:SetSize(70, 20)
  D.target:SetPoint("LEFT", tlabel, "RIGHT", 10, 0)
  D.target:SetAutoFocus(false)
  D.target:SetScript("OnEnterPressed", function(self)
    local price = FF.ParseMoney(self:GetText())
    if FF.sel then FF.db.targets[FF.sel.id] = (price and price > 0) and price or nil end
    self:ClearFocus()
    FF.Refresh()
  end)
  D.target:SetScript("OnEscapePressed", function(self) self:ClearFocus(); FF.UpdateDetail() end)
  D.target:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Your own relist price for this item")
    GameTooltip:AddLine("e.g. 2s50c, 1g, 250, then Enter. Every unit that's profitable at this price is planned, " ..
      "peaks or not. Saved per item and used by Scan favorites.", 1, 1, 1, true)
    GameTooltip:Show()
  end)
  D.target:SetScript("OnLeave", GameTooltip_Hide)
  local clear = CreateFrame("Button", nil, mid, "UIPanelButtonTemplate")
  clear:SetSize(44, 20)
  clear:SetPoint("LEFT", D.target, "RIGHT", 4, 0)
  clear:SetText("Clear")
  clear:SetScript("OnClick", function()
    if FF.sel then FF.db.targets[FF.sel.id] = nil end
    D.target:ClearFocus()
    FF.Refresh()
  end)

  D.buy = CreateFrame("Button", nil, mid, "UIPanelButtonTemplate")
  D.buy:SetSize(infoW, 24)
  D.buy:SetPoint("TOPLEFT", 0, -80)
  D.buy:SetScript("OnClick", function()
    if FF.detailMode == "finder" then FF.BuyNow() else FF.BuyPlan() end
  end)

  D.rescan = CreateFrame("Button", nil, mid, "UIPanelButtonTemplate")
  D.rescan:SetSize(infoW / 2 - 2, 22)
  D.rescan:SetPoint("TOPLEFT", D.buy, "BOTTOMLEFT", 0, -4)
  D.rescan:SetText("Search again")
  D.rescan:SetScript("OnClick", function() if FF.sel then FF.SendSearch(FF.sel.key) end end)

  D.more = CreateFrame("Button", nil, mid, "UIPanelButtonTemplate")
  D.more:SetSize(infoW / 2 - 2, 22)
  D.more:SetPoint("LEFT", D.rescan, "RIGHT", 4, 0)
  D.more:SetText("Load more")
  D.more:SetScript("OnClick", function()
    local A = FF.A
    if not A then return end
    if A.commodity and C_AuctionHouse.RequestMoreCommoditySearchResults then
      C_AuctionHouse.RequestMoreCommoditySearchResults(A.itemID)
    elseif not A.commodity and C_AuctionHouse.RequestMoreItemSearchResults then
      C_AuctionHouse.RequestMoreItemSearchResults(A.key)
    end
  end)

  -- The info column scrolls when it's taller than the space (Blizzard's scroll bar at its right).
  local BAR_W = 16
  local scroll = CreateFrame("ScrollFrame", nil, mid)
  scroll:SetPoint("TOPLEFT", 0, -140)
  scroll:SetSize(infoW, height - 140)
  D.infoScroll = scroll
  D.infoFrame = CreateFrame("Frame", nil, scroll)
  D.infoFrame:SetSize(infoW, 1)
  scroll:SetScrollChild(D.infoFrame)
  D.infoW = infoW
  D.contentW = infoW
  D.infoBar = FF.CreateScrollBar(mid, function(pct)
    local range = max(0, D.infoFrame:GetHeight() - scroll:GetHeight())
    scroll:SetVerticalScroll(pct * range)
  end)
  if D.infoBar then
    D.infoBar:SetPoint("TOPRIGHT", scroll, "TOPRIGHT", 4, 0)
    D.infoBar:SetPoint("BOTTOMRIGHT", scroll, "BOTTOMRIGHT", 4, 0)
    D.infoBar:Hide()
  end
  D.infoBarW = BAR_W
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(self, delta)
    local range = max(0, D.infoFrame:GetHeight() - self:GetHeight())
    self:SetVerticalScroll(max(0, min(range, self:GetVerticalScroll() - delta * 40)))
    if D.infoBar then D.infoBar:FFSet(self:GetVerticalScroll(), D.infoFrame:GetHeight(), self:GetHeight(), 40) end
  end)

  local right = CreateFrame("Frame", nil, parent)
  right:SetPoint("TOPLEFT", mid, "TOPRIGHT", 10, 0)
  right:SetSize(listW, height)
  D.right = right
  local header = right:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  header:SetPoint("TOPLEFT", 6, -10)
  header:SetText("          Unit price       Qty      Cum.  Notes")

  local legendH = 4
  local list = CreateFrame("Frame", nil, right)
  list:SetPoint("TOPLEFT", 0, -26)
  local numRows = math.floor((height - 26 - legendH) / ROW_H)
  list:SetSize(listW, numRows * ROW_H)
  list:EnableMouseWheel(true)
  list:SetScript("OnMouseWheel", function(_, delta)
    local count = FF.A and #FF.A.levels or 0
    offset = math.max(0, math.min(count - numRows, offset - delta * 3))
    FF.UpdateDetail()
  end)
  for i = 1, numRows do rows[i] = CreateRow(list, i, listW - 20) end
  D.numRows = numRows
  D.list, D.rowW, D.markers = list, listW - 20, {}
  D.bar = FF.CreateScrollBar(list, function(pct)
    local o = FF.OffsetFor(pct, FF.A and #FF.A.levels or 0, numRows)
    if o ~= offset then offset = o; FF.UpdateDetail() end
  end)
  if D.bar then
    D.bar:SetPoint("TOPRIGHT", list, "TOPRIGHT", 0, 0)
    D.bar:SetPoint("BOTTOMRIGHT", list, "BOTTOMRIGHT", 0, 0)
  end

end

---------------------------------------------------------------------------
-- Legend popup: real sample rows (built like the price list) with explanations
---------------------------------------------------------------------------
-- Move the detail view (info column + price list) into another frame, e.g. Flip Finder's panel.
function FF.MoveDetail(parent, x, y, mode)
  if not D then return end
  D.mid:SetParent(parent)
  D.right:SetParent(parent)
  D.mid:ClearAllPoints()
  D.mid:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y or 0)
  D.mid:SetFrameLevel(parent:GetFrameLevel() + 5)
  D.right:SetFrameLevel(parent:GetFrameLevel() + 5)
  D.mid:Show(); D.right:Show()
  FF.detailMode = mode
end

function FF.DetailHome()
  if D and FF.detailMode then FF.MoveDetail(D.homeParent, D.homeX, 0, nil) end
end

function FF.DetailSize()
  if D then return D.infoW, D.listW, D.height end
end

-- Legend page of the main window: real sample rows on the left, what they mean on the right.
local function CreateLegend(page)
  local CW = 740
  local SW = 300            -- sample column
  local TX = SW + 24        -- explanation column
  local content = FF.CreateScrollArea(page, CW)

  local y = -4
  local function Header(text)
    if y < -4 then y = y - 10 end
    local h = content:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    h:SetPoint("TOPLEFT", 0, y)
    h:SetText(text)
    local line = content:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(1, 0.82, 0, 0.25); line:SetHeight(1)
    line:SetPoint("LEFT", h, "RIGHT", 6, 0); line:SetPoint("RIGHT", content, "RIGHT", 0, 0)
    y = y - 22
  end
  -- explanation next to a sample of height h; advances y past both
  local function Explain(text, h)
    local fs = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT", TX, y - 1)
    fs:SetWidth(CW - TX)
    fs:SetJustifyH("LEFT")
    fs:SetTextColor(0.8, 0.8, 0.8)
    fs:SetText(text)
    y = y - math.max(h or 0, fs:GetStringHeight()) - 8
  end
  -- A row exactly like the price list's, filled with example values.
  local function Sample(price, qty, cum, bg, bar, tag, text)
    local row = CreateRow(content, 1, SW)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", 0, y)
    row:EnableMouse(false)
    row.price:SetText(FF.Money(price))
    row.qty:SetText(FF.Num(qty))
    row.cum:SetText(FF.Num(cum))
    row.tag:SetText(tag or "")
    SetColor(row.bg, bg)
    SetColor(row.bar, bar)
    Explain(text, ROW_H)
  end

  Header("Price list (also on Blizzard's Buy tab)")
  Sample(194, 51, 51, nil, COLORS.barFull, nil,
    "|cffffd100Cyan bar|r: you can afford the whole row, buying cheapest first (purchase price only).")
  Sample(195, 291, 342, nil, COLORS.barPart, nil,
    "|cffffd100Faint cyan bar|r: you can afford part of the row.")
  Sample(185, 120, 462, COLORS.zoneFull, COLORS.barFull, nil,
    "|cffffd100Green|r: below break-even. Planned to buy, and you can afford all of it.")
  Sample(186, 300, 762, COLORS.zonePart, COLORS.barPart, nil,
    "|cffffd100Yellow|r: below break-even, but you can afford only part (deposit included).")
  Sample(187, 500, 1262, COLORS.zoneNone, nil, nil,
    "|cffffd100Red|r: below break-even, but out of budget.")
  Sample(192, 80, 1342, COLORS.loss, nil, nil,
    "|cffffd100Orange|r: bought above break-even to clear the way to your price (Clear the way strategy). " ..
    "The whole plan still makes a profit.")
  Sample(196, 958, 2300, COLORS.ahead, nil, nil,
    "|cffffd100Brown|r: stays cheaper than your relist price after you buy, so it sells before yours. " ..
    "Too many of these and it's not a flip.")
  Sample(200, 3846, 6146, COLORS.selected, nil, "|cffff9900PEAK|r |cff5599ff<|r",
    "|cffffd100Blue with <|r: your target, the price you'd relist at. Click any row to make it the target.")
  Sample(200, 3846, 6146, nil, nil, "|cffff9900PEAK|r |cff33ff33+|r",
    "|cffffd100PEAK|r: a volume wall (lots of units at one price). |cff33ff33+|r means relisting here is a real flip.")
  Sample(5000, 400, 9000, nil, nil, "|cff888888PEAK|r",
    "|cffffd100Grey PEAK|r: priced above the realistic limit (market value x setting), never picked as a target.")
  Sample(210, 20, 9020, nil, nil, "|cff88aaffyours|r",
    "|cffffd100Yours|r: your own auctions at this price (not counted as buyable).")

  Header("Market price lines")
  local what = {
    min = "the cheapest day", mean = "the average day", median = "the middle day", max = "the most expensive day",
  }
  for _, st in ipairs(FF.MARKET_STATS) do
    local m = MakeMarker(content, SW)
    m:SetPoint("LEFT", content, "TOPLEFT", 0, y - 7)
    m:Set(st.color, ({ min = 512, mean = 571, median = 568, max = 690 })[st.key], st.label:lower())
    Explain(("|cffffd100%s|r: %s in the price history."):format(st.label, what[st.key]), 14)
  end
  local note = content:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  note:SetPoint("TOPLEFT", 0, y)
  note:SetWidth(CW)
  note:SetJustifyH("LEFT")
  note:SetText("Each day counts the lowest buyout seen that day; days older than the freshness window " ..
    "(Settings) are ignored. Prices that land in the same spot share a line.")
  y = y - note:GetStringHeight() - 8

  Header("Search results and favorites")
  local function ListSample(on, text)
    local star = content:CreateTexture(nil, "ARTWORK")
    star:SetSize(16, 16)
    star:SetPoint("TOPLEFT", 0, y + 1)
    star:SetTexture("Interface\\Common\\ReputationStar")
    FF.SetStar(star, on)
    Explain(text, 16)
  end
  ListSample(true, "|cffffd100Filled star|r: a favorite, included in Scan favorites. Click the star to toggle.")
  ListSample(false, "|cffffd100Empty star|r: not a favorite.")
  local function TextSample(sample, text)
    local fs = content:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    fs:SetPoint("TOPLEFT", 0, y)
    fs:SetText(sample)
    Explain(text, 14)
  end
  TextSample("|cff66ff66Thick Leather|r", "|cffffd100Green name|r: a real flip was found. The right side shows the profit and when it was scanned.")
  TextSample("Thick Leather |cff5599ff*|r", "|cffffd100Blue *|r: you've set your own target price for that item.")
  TextSample("|cff888888above market|r", "The only profitable peaks are priced unrealistically high.")

  content:SetHeight(-y + 4)
end

FF.RegisterPage("legend", { label = "Legend", order = 3, icon = "Interface\\Icons\\INV_Misc_QuestionMark",
  build = CreateLegend })

function FF.ToggleLegend() FF.TogglePage("legend") end

---------------------------------------------------------------------------
-- Detail info: status banner + labelled sections (label left, value right)
---------------------------------------------------------------------------
local pools, counts, infoY = { header = {}, kv = {}, note = {}, banner = {} }, {}, 0
local KV_H = 16

local function InfoReset()
  for kind, list in pairs(pools) do
    for _, w in ipairs(list) do w:Hide() end
    counts[kind] = 0
  end
  infoY = 0
end

local function Get(kind, make)
  counts[kind] = (counts[kind] or 0) + 1
  local w = pools[kind][counts[kind]]
  if not w then w = make(); pools[kind][counts[kind]] = w end
  w:ClearAllPoints()
  w:Show()
  return w
end

local function InfoHeader(text)
  if infoY ~= 0 then infoY = infoY - 6 end
  local f = Get("header", function()
    local f = CreateFrame("Frame", nil, D.infoFrame)
    f:SetSize(D.contentW, 18)
    f.text = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    f.text:SetPoint("LEFT")
    f.line = f:CreateTexture(nil, "ARTWORK")
    f.line:SetColorTexture(1, 0.82, 0, 0.25)
    f.line:SetHeight(1)
    f.line:SetPoint("LEFT", f.text, "RIGHT", 6, 0)
    f.line:SetPoint("RIGHT")
    return f
  end)
  f:SetPoint("TOPLEFT", 0, infoY)
  f.text:SetText(text)
  infoY = infoY - 18
end

local function InfoKV(label, value, tip)
  local f = Get("kv", function()
    local f = CreateFrame("Frame", nil, D.infoFrame)
    f:SetSize(D.contentW, KV_H)
    f.l = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.l:SetPoint("LEFT", 6, 0)
    f.l:SetTextColor(0.72, 0.72, 0.72)
    f.v = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.v:SetPoint("RIGHT", -2, 0)
    f.v:SetJustifyH("RIGHT")
    f:SetScript("OnEnter", function(self)
      if not self.tip then return end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:AddLine(self.l:GetText())
      GameTooltip:AddLine(self.tip, 1, 1, 1, true)
      GameTooltip:Show()
    end)
    f:SetScript("OnLeave", GameTooltip_Hide)
    return f
  end)
  f:SetPoint("TOPLEFT", 0, infoY)
  f.l:SetText(label)
  f.v:SetText(value)
  f.tip = tip
  f:EnableMouse(tip ~= nil)
  infoY = infoY - KV_H
end

local BANNER = {
  good = { 0.15, 0.75, 0.2 }, bad = { 0.85, 0.2, 0.2 }, warn = { 0.95, 0.6, 0.1 }, info = { 0.5, 0.5, 0.55 },
}

local function InfoBanner(text, kind)
  local f = Get("banner", function()
    local f = CreateFrame("Frame", nil, D.infoFrame)
    f.bg = f:CreateTexture(nil, "BACKGROUND")
    f.bg:SetAllPoints()
    f.edge = f:CreateTexture(nil, "ARTWORK")
    f.edge:SetPoint("TOPLEFT"); f.edge:SetPoint("BOTTOMLEFT"); f.edge:SetWidth(3)
    f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.text:SetPoint("TOPLEFT", 10, -6)
    f.text:SetWidth(D.contentW - 16)
    f.text:SetJustifyH("LEFT")
    return f
  end)
  local c = BANNER[kind] or BANNER.info
  f.bg:SetColorTexture(c[1], c[2], c[3], 0.22)
  f.edge:SetColorTexture(c[1], c[2], c[3], 1)
  f:SetPoint("TOPLEFT", 0, infoY)
  f:SetWidth(D.contentW)
  f.text:SetText(text)
  local h = f.text:GetStringHeight() + 12
  f:SetHeight(h)
  infoY = infoY - h - 4
end

local function InfoNote(text)
  local fs = Get("note", function()
    local fs = D.infoFrame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    fs:SetWidth(D.contentW - 6)
    fs:SetJustifyH("LEFT")
    return fs
  end)
  fs:SetPoint("TOPLEFT", 6, infoY)
  fs:SetText(text)
  infoY = infoY - fs:GetStringHeight() - 4
end

---------------------------------------------------------------------------
-- Detail view update
---------------------------------------------------------------------------
local function HideRows()
  for _, r in ipairs(rows) do r:Hide() end
  HideMarkers()
  if D and D.bar then D.bar:FFSet(0, 0, 1) end
end

local UpdateDetailInner

-- Fit the info column: content height, scroll range, bar shown only when it doesn't fit.
local function SyncInfo()
  if not D or not D.infoScroll then return end
  local scroll = D.infoScroll
  local h = max(1, -infoY + 4)
  local view = scroll:GetHeight()
  local need = h > view + 1
  local w = need and (D.infoW - D.infoBarW - 4) or D.infoW
  if w ~= D.contentW then
    D.contentW = w
    UpdateDetailInner() -- lay out again at the new width
    h = max(1, -infoY + 4)
  end
  D.infoFrame:SetSize(D.infoW, h)
  local range = max(0, h - view)
  if scroll:GetVerticalScroll() > range then scroll:SetVerticalScroll(range) end
  if D.infoBar then
    D.infoBar:SetShown(need)
    D.infoBar:FFSet(scroll:GetVerticalScroll(), h, view, 40)
  end
end

function FF.UpdateDetail()
  if not D then return end
  UpdateDetailInner()
  SyncInfo()
end

function UpdateDetailInner()
  if not D then return end
  local A, P, sel = FF.A, FF.plan, FF.sel
  if not sel then
    D.icon:Hide(); D.fav:Hide()
    D.title:SetText("Migaloo")
    D.sub:SetText("")
    InfoReset()
    InfoBanner("Search for an item on the left, or pick one of your favorites.", "info")
    D.buy:Disable(); D.buy:SetText("Buy")
    D.target:SetText("")
    HideRows()
    return
  end

  D.icon:SetTexture(ItemIcon(sel.id)); D.icon:Show()
  D.fav:Show()
  FF.SetStar(D.fav.tex, FF.IsFavorite(sel.key))
  D.title:SetText(FF.ItemName(sel.id))
  if not D.target:HasFocus() then
    local t = Target(sel.id)
    D.target:SetText(t and FF.MoneyPlain(t) or "")
  end
  if not A or #A.levels == 0 then
    D.sub:SetText("")
    InfoReset()
    InfoBanner(FF.scanning and "Scanning favorites..." or "Searching... (or nothing listed)", "info")
    D.buy:Disable(); D.buy:SetText("Buy")
    HideRows()
    return
  end
  D.sub:SetText(FF.Num(A.total) .. " listed" .. (A.commodity and "" or " (bought per auction)") ..
    (A.full and "" or ", more not loaded"))
  if A.full then D.more:Disable() else D.more:Enable() end

  InfoReset()
  if P then
    local lvl = P.level
    local clear = FF.cfg.buyMode == "clear"

    -- What it all means, in one line
    if not P.realistic then
      InfoBanner(("Above market value (%.1fx): unlikely to sell at this price."):format(P.ratio or 0), "bad")
    elseif P.zoneQty == 0 then
      InfoBanner(clear and "Nothing listed below your price." or "Nothing listed below break-even.", "info")
    elseif P.blocked then
      InfoBanner(("Not a flip: %s units stay cheaper than you and sell first (allowed %s)."):format(
        FF.Num(P.belowQty), FF.Num(P.allowedAhead)), "warn")
      if not clear then InfoNote("Settings > Buy strategy \"Clear the way\" plans buying those too.") end
    elseif P.buyQty == 0 then
      InfoBanner("Profitable units listed, but you can't afford any.", "bad")
    elseif P.profit <= 0 then
      InfoBanner("No profit at this price.", "bad")
    else
      InfoBanner(("Flip: buy %s for about %s profit."):format(FF.Num(P.buyQty), FF.Money(P.profit)), "good")
    end

    InfoHeader(lvl.exact and "Your price" or "Target")
    InfoKV("Relist at", FF.Money(P.sellPrice) .. (lvl.qty > 0 and (" |cff999999x" .. FF.Num(lvl.qty) .. "|r") or ""),
      lvl.exact and "Your own target price." or "Units already listed at this price are shown after the x.")
    InfoKV("You receive", FF.Money(P.sellNet), ("Per unit, after the %d%% AH cut."):format(FF.cfg.ahCut * 100))
    InfoKV("Break-even", FF.Money(P.breakeven), "Buying below this price makes a profit.")

    if P.zoneQty > 0 then
      InfoHeader("Buying")
      InfoKV(clear and "Below your price" or "Below break-even", FF.Num(P.zoneQty) .. " units",
        "Total cost of all of them: " .. FF.Money(P.zoneCost))
      if not P.affordAll then InfoKV("You can afford", FF.Num(P.buyQty) .. " units") end
      InfoKV("You spend", FF.Money(P.buyCost))
      InfoKV("Deposit", FF.Money(P.deposit),
        ("%s per unit. Paid when posting, refunded unless you cancel."):format(FF.Money(P.depUnit)))
      if P.lossQty > 0 then
        InfoKV("Bought at a loss", FF.Num(P.lossQty) .. " units", "Bought above break-even to clear the way to your price.")
      end
      InfoKV("Profit", FF.Signed(P.profit) .. (" |cff999999%d%%|r"):format(math.floor(P.roi * 100 + 0.5)),
        "If everything you buy sells at your price. The percentage is the return on what you spend.")
    end

    InfoHeader("Competition")
    InfoKV("Left cheaper", FF.Num(P.belowQty) .. " units", "Still listed below your price after you buy: they sell first.")
    InfoKV("At your price", FF.Num(P.sameQty) .. " units", "Already listed at your price, in the queue with yours.")

    if P.blocked then
      D.buy:Disable(); D.buy:SetText("Not a flip (units ahead)")
    elseif P.buyQty > 0 and P.profit <= 0 then
      D.buy:Disable(); D.buy:SetText("No profit")
    elseif P.buyQty > 0 and A.commodity then
      D.buy:Enable(); D.buy:SetText("Buy " .. FF.Num(P.buyQty) .. "...")
    elseif P.buyQty > 0 then
      local r = P.buyList[1]
      D.buy:Enable()
      if r.grouped then
        D.buy:SetText(("Buy cheapest: 1 for %s  (%d to buy)"):format(FF.Money(r.buyout), P.buyQty))
      else
        D.buy:SetText(("Buy cheapest: %s x%d  (%d left)"):format(FF.Money(r.buyout), r.qty, #P.buyList))
      end
    else
      D.buy:Disable(); D.buy:SetText("Nothing to buy")
    end
  else
    D.buy:Disable(); D.buy:SetText("Buy")
  end
  if FF.detailMode == "finder" then BuyNowButton(D.buy, A, P) end

  InfoHeader("Market")
  InfoKV("Gold available", FF.Money(A.budget),
    (FF.cfg.reserve or 0) > 0 and ("Keeping " .. FF.Money(FF.cfg.reserve) .. " in reserve.") or nil)
  local S, used = A.stats, FF.cfg.marketStat or "median"
  if S then
    local tips = {
      min = "Cheapest day.", max = "Most expensive day.", mean = "Average over the days.",
      median = "Middle day: half the days were cheaper, half more expensive.", latest = "Newest day.",
    }
    local function Row(key, label, color)
      local name = color and ("|cff%02x%02x%02x%s|r"):format(math.floor(color[1] * 255), math.floor(color[2] * 255), math.floor(color[3] * 255), label) or label
      if key == used then name = name .. " |cffffd100(market)|r" end
      InfoKV(name, FF.Money(S[key]), tips[key] .. " Each day counts the lowest buyout seen that day.")
    end
    for _, st in ipairs(FF.MARKET_STATS) do Row(st.key, st.label, st.color) end
    if used == "latest" then Row("latest", "Latest") end
    InfoKV("Realistic up to", FF.Money(A.ceiling),
      ("Market value x %.2f (Settings). Higher relist prices are treated as unrealistic."):format(FF.cfg.maxOverMarket))
    InfoNote(("%d day%s of %s, newest %s. Older than %d days is ignored."):format(S.days, S.days == 1 and "" or "s",
      S.source, S.newestAge == 0 and "today" or (S.newestAge .. "d ago"), FF.cfg.marketMaxAge or 30))
  else
    InfoNote(("No price history from the last %d days, so realism can't be checked."):format(FF.cfg.marketMaxAge or 30))
  end

  local numRows = D.numRows
  offset = math.max(0, math.min(offset, #A.levels - numRows))
  if D.bar then D.bar:FFSet(offset, #A.levels, numRows) end
  local maxBuy = P and P.maxBuy or -1
  for i, row in ipairs(rows) do
    local lvl = A.levels[i + offset]
    row.level = lvl
    if not lvl then
      row:Hide()
    else
      row:Show()
      row.price:SetText(FF.Money(lvl.price))
      row.qty:SetText(FF.Num(lvl.qty))
      row.cum:SetText(FF.Num(lvl.cumQty))
      local selected = P and (P.level == lvl or (P.level.exact and P.level.price == lvl.price))
      local bg
      local q, zone, loss, ahead = 0, false, false, false
      for _, r in ipairs(lvl.results) do
        q = q + (r.zoneQty or 0)
        zone = zone or r.zone
        loss = loss or r.loss
        ahead = ahead or r.ahead
      end
      if selected then
        bg = COLORS.selected
      elseif zone and lvl.qty > 0 then
        if q >= lvl.qty then bg = loss and COLORS.loss or COLORS.zoneFull
        elseif q > 0 then bg = COLORS.zonePart
        else bg = COLORS.zoneNone end
      elseif ahead then
        bg = COLORS.ahead
      end
      SetColor(row.bg, bg)
      SetColor(row.bar, lvl.afford == "full" and COLORS.barFull or (lvl.afford == "partial" and COLORS.barPart or nil))
      local tag = {}
      if lvl.peak then
        local pp = lvl.plan
        if pp and not pp.realistic then
          table.insert(tag, "|cff888888PEAK|r")
        else
          local s = "|cffff9900PEAK|r"
          if FF.IsFlip(pp) then s = s .. " |cff33ff33+|r" end
          table.insert(tag, s)
        end
      end
      if selected then table.insert(tag, "|cff5599ff<|r") end
      if lvl.own > 0 then table.insert(tag, "|cff88aaffyours|r") end
      row.tag:SetText(table.concat(tag, " "))
    end
  end
  DrawMarkers(A, math.min(numRows, #A.levels - offset))
end

---------------------------------------------------------------------------
-- Marks on Blizzard's own commodity list (Buy tab)
---------------------------------------------------------------------------
local function BlizzardItemID()
  local bf = BlizzardBuyFrame()
  if not bf or not bf.GetItemID then return nil end
  local ok, id = pcall(bf.GetItemID, bf)
  return ok and id or nil
end

local function ResultForRow(row, fallbackIndex)
  local A = FF.A
  if not A or not A.commodity or A.itemID ~= BlizzardItemID() then return end
  local ed = row.GetElementData and row:GetElementData()
  local idx
  if type(ed) == "number" then idx = ed
  elseif type(ed) == "table" then idx = ed.index or ed.resultIndex end
  idx = idx or fallbackIndex
  if idx and A.results[idx] then return A.results[idx] end
  local data = (type(ed) == "table" and ed) or row.rowData
  if type(data) == "table" and data.unitPrice and A.byPrice[data.unitPrice] then
    return A.byPrice[data.unitPrice].results[1]
  end
end

local function DecorateRow(row, fallbackIndex)
  if not row.__ff then
    local ff = {}
    ff.tint = row:CreateTexture(nil, "BACKGROUND", nil, 7)
    ff.tint:SetAllPoints()
    ff.bar = row:CreateTexture(nil, "OVERLAY")
    ff.bar:SetPoint("TOPLEFT"); ff.bar:SetPoint("BOTTOMLEFT"); ff.bar:SetWidth(4)
    ff.tag = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    ff.tag:SetPoint("RIGHT", row, "RIGHT", -64, 0)
    row.__ff = ff
  end
  local ff = row.__ff
  local res = FF.cfg.overlays and ResultForRow(row, fallbackIndex)
  if not res then
    ff.tint:Hide(); ff.bar:Hide(); ff.tag:SetText("")
    return
  end
  local P = FF.plan
  local selected = P and (res.level == P.level or (P.level.exact and P.level.price == res.level.price))
  local tint
  if selected then tint = COLORS.selected
  elseif res.zone then
    if res.zoneAfford == "full" then tint = res.loss and COLORS.loss or COLORS.zoneFull
    elseif res.zoneAfford == "partial" then tint = COLORS.zonePart
    else tint = COLORS.zoneNone end
  elseif res.ahead then
    tint = COLORS.ahead
  end
  SetColor(ff.tint, tint)
  SetColor(ff.bar, res.afford == "full" and COLORS.barFull or (res.afford == "partial" and COLORS.barPart or nil))
  local peakTag = ""
  if res.level.peak and res.level.results[1] == res then
    local pp = res.level.plan
    peakTag = (pp and not pp.realistic) and "|cff888888PEAK|r" or "|cffff9900PEAK|r"
  end
  ff.tag:SetText(peakTag)
end

function FF.DecorateBlizzardList()
  local bf = BlizzardBuyFrame()
  local list = bf and bf.ItemList
  if not list then return end
  local sb = list.ScrollBox
  if sb and sb.ForEachFrame then
    sb:ForEachFrame(function(row) DecorateRow(row) end)
  elseif list.ScrollFrame and list.ScrollFrame.buttons then
    local off = HybridScrollFrame_GetOffset and HybridScrollFrame_GetOffset(list.ScrollFrame) or 0
    for i, row in ipairs(list.ScrollFrame.buttons) do DecorateRow(row, off + i) end
  end
end

local function InstallListHooks()
  local bf = BlizzardBuyFrame()
  local list = bf and bf.ItemList
  if not list or list.__ffHooked then return end
  list.__ffHooked = true
  local function redraw() pcall(FF.DecorateBlizzardList) end
  if list.RefreshScrollFrame then hooksecurefunc(list, "RefreshScrollFrame", redraw) end
  local sb = list.ScrollBox
  if sb and sb.RegisterCallback and ScrollBoxListMixin and ScrollBoxListMixin.Event then
    pcall(sb.RegisterCallback, sb, ScrollBoxListMixin.Event.OnDataRangeChanged, redraw, FF)
  end
  bf:HookScript("OnShow", function()
    local id = BlizzardItemID()
    if id and not (FF.TabShown and FF.TabShown()) then SetSel(FF.KeyFor(id)); FF.Refresh() end
  end)
end

---------------------------------------------------------------------------
-- Refresh pipeline
---------------------------------------------------------------------------
local function Summarize(A)
  local plan, unreal = FF.BestPlan(A)
  FF.scan[FF.ScanID(A.key)] = { plan = plan, unreal = unreal, total = A.total, t = time() }
  if FF.UpdateLeftList then FF.UpdateLeftList() end
end

local liveCheck -- itemID whose fresh search results haven't been shown to Flip Finder yet

local function DoRefresh()
  local sel = FF.sel
  if not sel then FF.A, FF.plan = nil, nil; FF.UpdateDetail(); return end
  local A = FF.Analyze(sel.key)
  FF.A = A
  local target
  local custom = Target(sel.id)
  if custom then
    target = FF.VirtualLevel(A, custom)
  elseif FF.selectedPrice then
    target = A.byPrice[FF.selectedPrice]
  end
  if not target then
    local best = FF.BestPlan(A)
    target = best and best.level or A.peaks[1]
    FF.selectedPrice = target and target.price
  end
  FF.plan = target and FF.Plan(A, target, true) or nil
  if liveCheck == A.itemID then
    liveCheck = nil
    if FF.FinderLive then FF.FinderLive(A) end
  end
  if #A.levels > 0 then Summarize(A) end
  FF.UpdateDetail()
  pcall(FF.DecorateBlizzardList)
end

local queued = false
function FF.Refresh()
  if queued then return end
  queued = true
  C_Timer.After(0.05, function()
    queued = false
    local ok, err = pcall(DoRefresh)
    if not ok then geterrorhandler()(err) end
  end)
end

local function OnResults(key)
  if FF.OnScanResult then FF.OnScanResult(key) end
  local same = FF.sel and FF.sel.id == key.itemID and
    (FF.kind[key.itemID] == "commodity" or FF.sel.ks == FF.KeyString(key) or not FF.scanning)
  if same then
    liveCheck = key.itemID
    FF.Refresh()
  elseif not (FF.TabShown and FF.TabShown()) and not FF.scanning then
    -- browsing in Blizzard's own tabs: follow along so the list marks work
    SetSel(key)
    FF.Refresh()
  else
    local A = FF.Analyze(key)  -- a scanned item: just summarise it for the list
    if #A.levels > 0 then Summarize(A) end
    if FF.FinderLive then FF.FinderLive(A) end
  end
end

FF.On("COMMODITY_SEARCH_RESULTS_UPDATED", function(itemID)
  if not itemID then return end
  FF.kind[itemID] = "commodity"
  OnResults(FF.KeyFor(itemID))
end)
FF.On("COMMODITY_SEARCH_RESULTS_ADDED", function(itemID)
  if itemID then OnResults(FF.KeyFor(itemID)) end
end)
FF.On("ITEM_SEARCH_RESULTS_UPDATED", function(itemKey)
  if not itemKey then return end
  FF.kind[itemKey.itemID] = "item"
  OnResults(itemKey)
end)
FF.On("ITEM_SEARCH_RESULTS_ADDED", function(itemKey)
  if itemKey then OnResults(itemKey) end
end)
FF.On("PLAYER_MONEY", function() if FF.sel then FF.Refresh() end end)
FF.On("AUCTION_HOUSE_SHOW", function() if AuctionHouseFrame then InstallListHooks() end end)
FF.On("AUCTION_HOUSE_CLOSED", function()
  buying, bidding = nil, nil
  StaticPopup_Hide("MIGALOO_CONFIRM_BUY")
end)
