-- Migaloo: the main window. Ledger, characters, legend and settings are pages of one window,
-- switched with the tab list on the left.
local _, FF = ...

local SIDE_W = 176           -- tab list width
local PAGE_W, PAGE_H = 800, 580
local TAB_H = 38

local pages, order = {}, {}  -- registered pages; order = keys in tab order
local win, current
local tabs = {}

-- def = { label, icon, order, build(page) }. Pages are built the first time they're opened.
function FF.RegisterPage(key, def)
  def.key = key
  pages[key] = def
  table.insert(order, key)
  table.sort(order, function(a, b) return (pages[a].order or 99) < (pages[b].order or 99) end)
end

local function SetTitle(text)
  if win.SetTitle then win:SetTitle(text) elseif win.TitleText then win.TitleText:SetText(text) end
end

local function ClassColor(class)
  local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
  if c then return c.r, c.g, c.b end
  return 0.9, 0.9, 0.9
end

local function UpdateFooter()
  if not win then return end
  local _, class = UnitClass("player")
  win.footName:SetText(FF.DisplayName(FF.CharKey(), class))
  win.footName:SetTextColor(ClassColor(class))
  win.footGold:SetText(FF.Money(FF.CharMoney(FF.CharKey(), GetMoney())))
end
FF.UpdateFooter = UpdateFooter

local function MakeTab(parent, i, def)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(SIDE_W - 12, TAB_H)
  b:SetPoint("TOPLEFT", 6, -46 - (i - 1) * (TAB_H + 4)) -- below the round portrait
  b.bg = b:CreateTexture(nil, "BACKGROUND")
  b.bg:SetAllPoints()
  b.bg:SetColorTexture(1, 1, 1, 0.05)
  b.edge = b:CreateTexture(nil, "ARTWORK")
  b.edge:SetPoint("TOPLEFT"); b.edge:SetPoint("BOTTOMLEFT"); b.edge:SetWidth(3)
  b.edge:SetColorTexture(1, 0.82, 0, 1)
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints(); hl:SetColorTexture(1, 1, 1, 0.06)
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetSize(22, 22)
  b.icon:SetPoint("LEFT", 12, 0)
  b.icon:SetTexture(def.icon)
  b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  b.label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  b.label:SetPoint("LEFT", b.icon, "RIGHT", 10, 0)
  b.label:SetText(def.label)
  b:SetScript("OnClick", function() FF.ShowPage(def.key) end)
  b.key = def.key
  return b
end

local function UpdateTabs()
  for _, b in ipairs(tabs) do
    local on = b.key == current
    b.bg:SetColorTexture(1, 1, 1, on and 0.12 or 0.05)
    b.edge:SetShown(on)
    if on then b.label:SetTextColor(1, 0.82, 0) else b.label:SetTextColor(0.9, 0.9, 0.9) end
    b.icon:SetDesaturated(not on)
    b.icon:SetAlpha(on and 1 or 0.75)
  end
end

local function Create()
  win = FF.StyledFrame("MigalooWindow", UIParent, "Migaloo", FF.MEDIA .. "portrait")
  win:SetSize(SIDE_W + PAGE_W + 6, PAGE_H)
  win:SetPoint("CENTER")
  win:SetFrameStrata("HIGH")
  win:SetMovable(true)
  win:SetClampedToScreen(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", win.StopMovingOrSizing)
  win:Hide()
  tinsert(UISpecialFrames, "MigalooWindow") -- close with Escape

  -- tab list
  local side = CreateFrame("Frame", nil, win)
  side:SetPoint("TOPLEFT", 4, -24)
  side:SetPoint("BOTTOMLEFT", 4, 4)
  side:SetWidth(SIDE_W)
  side:SetFrameLevel(win:GetFrameLevel() + 5)
  local sbg = side:CreateTexture(nil, "BACKGROUND")
  sbg:SetAllPoints(); sbg:SetColorTexture(0, 0, 0, 0.25)
  local div = side:CreateTexture(nil, "ARTWORK")
  div:SetPoint("TOPRIGHT"); div:SetPoint("BOTTOMRIGHT"); div:SetWidth(1)
  div:SetColorTexture(1, 0.82, 0, 0.25)
  for i, key in ipairs(order) do tabs[i] = MakeTab(side, i, pages[key]) end

  -- who you are and what you carry, at the bottom of the tab list
  win.footGold = side:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  win.footGold:SetPoint("BOTTOMLEFT", 12, 12)
  win.footName = side:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  win.footName:SetPoint("BOTTOMLEFT", win.footGold, "TOPLEFT", 0, 4)
  local footLine = side:CreateTexture(nil, "ARTWORK")
  footLine:SetColorTexture(1, 0.82, 0, 0.25); footLine:SetHeight(1)
  footLine:SetPoint("BOTTOMLEFT", win.footName, "TOPLEFT", -6, 8)
  footLine:SetPoint("RIGHT", side, "RIGHT", -6, 0)
  win:HookScript("OnShow", UpdateFooter)
  FF.On("PLAYER_MONEY", UpdateFooter)
end

-- Opens the window on a page (building it the first time).
function FF.ShowPage(key)
  if not pages[key] then return end
  if not win then Create() end
  for k, def in pairs(pages) do
    if def.frame and k ~= key then def.frame:Hide() end
  end
  local def = pages[key]
  if not def.frame then
    local page = CreateFrame("Frame", nil, win)
    page:SetPoint("TOPLEFT", win, "TOPLEFT", SIDE_W + 4, 0)
    page:SetSize(PAGE_W, PAGE_H)
    page:SetFrameLevel(win:GetFrameLevel() + 5)
    page:Hide()
    def.frame = page
    def.build(page)
  end
  current = key
  SetTitle("Migaloo - " .. def.label)
  UpdateTabs()
  win:Show()
  def.frame:Show()
end

-- Same page again closes the window; another page switches to it.
function FF.TogglePage(key)
  if win and win:IsShown() and current == key then win:Hide() else FF.ShowPage(key) end
end

function FF.PageShown(key) return win ~= nil and win:IsShown() and current == key end

---------------------------------------------------------------------------
-- Take screenshots (Settings > Debug): shows each window on a plain dark background and takes a
-- game screenshot. Each shot's window rectangle (as fractions of the screen) is saved in
-- MigalooDB.screenshots, so tools\crop-screenshots.ps1 can cut the windows out after a /reload.
---------------------------------------------------------------------------
local shooting, steps, stepIndex, pending, cover, saved

local function ScreenRect(frames)
  local ui = UIParent:GetEffectiveScale()
  local sw, sh = GetScreenWidth() * ui, GetScreenHeight() * ui
  local l, b, r, t
  for _, f in ipairs(frames) do
    if f and f:IsVisible() then
      local s = f:GetEffectiveScale()
      local fl, fb, fw, fh = f:GetRect()
      if fl then
        fl, fb, fw, fh = fl * s, fb * s, fw * s, fh * s
        l = math.min(l or fl, fl); b = math.min(b or fb, fb)
        r = math.max(r or (fl + fw), fl + fw); t = math.max(t or (fb + fh), fb + fh)
      end
    end
  end
  if not l then return nil end
  return { l = l / sw, r = r / sw, t = 1 - t / sh, b = 1 - b / sh }
end

-- A plain background right under the window being shot, hiding the world and other UI.
local function Cover(target)
  if not cover then
    cover = CreateFrame("Frame", nil, UIParent)
    cover:SetAllPoints(UIParent)
    local tex = cover:CreateTexture(nil, "BACKGROUND")
    tex:SetAllPoints()
    tex:SetColorTexture(0.05, 0.05, 0.06, 1)
  end
  cover:SetFrameStrata(target:GetFrameStrata())
  cover:SetFrameLevel(0)
  cover:Show()
  target:Raise()
end

local function Finish()
  shooting = false
  if cover then cover:Hide() end
  if saved then
    for k, v in pairs(saved.cvars) do pcall(SetCVar, k, v) end
    C_Timer.After(3, function() if ActionStatus then ActionStatus:SetAlpha(1) end end)
  end
  local n = #(FF.db.screenshots or {})
  FF.Print(("took %d screenshot%s. /reload, then run tools\\crop-screenshots.ps1 to cut them out.")
    :format(n, n == 1 and "" or "s"))
end

local Next
local function Shoot(st, frames)
  GameTooltip:Hide()
  Cover(frames[1])
  C_Timer.After(0.3, function()
    pending = { name = st.name, stamp = date("%m%d%y_%H%M%S"), t = time(), rect = ScreenRect(frames) }
    Screenshot()
    local mine = pending
    C_Timer.After(6, function()            -- no answer: skip it
      if pending == mine then pending = nil; FF.Print("screenshot of " .. st.name .. " timed out."); Next() end
    end)
  end)
end

function Next()
  stepIndex = stepIndex + 1
  local st = steps[stepIndex]
  if not st then Finish(); return end
  local frames = { st.setup() }
  if not frames[1] then Next(); return end
  C_Timer.After(st.wait or 0.6, function()
    if not shooting then return end
    frames = st.frames and { st.frames() } or frames
    Shoot(st, frames)
  end)
end

local function Done(ok)
  local p = pending
  if not p then return end
  pending = nil
  if ok and p.rect then
    local list = FF.db.screenshots
    list[#list + 1] = { name = p.name, stamp = p.stamp, t = p.t,
      l = p.rect.l, r = p.rect.r, t0 = p.rect.t, b = p.rect.b }
  elseif not ok then
    FF.Print("screenshot of " .. p.name .. " failed.")
  end
  C_Timer.After(0.4, Next)
end
FF.On("SCREENSHOT_SUCCEEDED", function() Done(true) end)
FF.On("SCREENSHOT_FAILED", function() Done(false) end)

function FF.TakeScreenshots()
  if shooting then return end
  if InCombatLockdown() then FF.Print("not in combat."); return end
  shooting = true
  FF.db.screenshots = {}
  saved = { cvars = {} }
  for k, v in pairs({ screenshotFormat = "png", screenshotQuality = "10" }) do
    local ok, old = pcall(GetCVar, k)
    if ok and old then saved.cvars[k] = old; pcall(SetCVar, k, v) end
  end
  if ActionStatus then ActionStatus:SetAlpha(0) end -- hide the "Screen captured" message

  steps = {}
  local pages = { { "ledger", "ledger" }, { "chars", "characters" }, { "legend", "legend" }, { "settings", "settings" } }
  for _, p in ipairs(pages) do
    steps[#steps + 1] = { name = p[2], setup = function() FF.ShowPage(p[1]); return win end }
  end
  local ah = AuctionHouseFrame
  if ah and ah:IsShown() and FF.ShowTab and FF.ShowSubTab then
    steps[#steps + 1] = { name = "flipper", wait = 1.5, setup = function()
      if win then win:Hide() end
      FF.ShowTab()
      FF.ShowSubTab("flipper")
      return ah
    end }
    steps[#steps + 1] = { name = "flip-finder", wait = 3, setup = function()
      FF.ShowSubTab("finder")
      if FF.FinderOpenFirst then FF.FinderOpenFirst() end
      return ah
    end, frames = function() return ah, _G.MigalooFinderPanel end }
  else
    FF.Print("open the auction house first to include Flipper and Flip Finder.")
  end
  stepIndex = 0
  Next()
end
