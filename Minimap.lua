-- Migaloo: minimap button. Left-click: ledger. Shift+left-click: legend. Right-click: settings. Drag: move around the minimap.
local _, FF = ...

local btn

local function Place()
  local angle = math.rad(FF.db.minimapAngle or 200)
  local r = (Minimap:GetWidth() / 2) + 5
  btn:ClearAllPoints()
  btn:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * r, math.sin(angle) * r)
end

local function OnDragUpdate()
  local mx, my = Minimap:GetCenter()
  local scale = Minimap:GetEffectiveScale()
  local cx, cy = GetCursorPosition()
  cx, cy = cx / scale, cy / scale
  FF.db.minimapAngle = math.deg(math.atan2(cy - my, cx - mx)) % 360
  Place()
end

local function Create()
  btn = CreateFrame("Button", "MigalooMinimapButton", Minimap)
  btn:SetSize(31, 31)
  btn:SetFrameStrata("MEDIUM")
  btn:SetFrameLevel(8)
  btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  btn:RegisterForDrag("LeftButton")
  btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

  local bg = btn:CreateTexture(nil, "BACKGROUND")
  bg:SetSize(20, 20)
  bg:SetPoint("TOPLEFT", 7, -5)
  bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")

  local icon = btn:CreateTexture(nil, "ARTWORK")
  icon:SetSize(18, 18)
  icon:SetPoint("TOPLEFT", 7, -6)
  icon:SetTexture(FF.MEDIA .. "logo-round")
  btn.icon = icon

  local border = btn:CreateTexture(nil, "OVERLAY")
  border:SetSize(53, 53)
  border:SetPoint("TOPLEFT")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")

  btn:SetScript("OnClick", function(_, button)
    GameTooltip:Hide()
    if button == "RightButton" then FF.ToggleSettings()
    elseif IsShiftKeyDown() then FF.ToggleLegend()
    else FF.ToggleLedger() end
  end)
  btn:SetScript("OnMouseDown", function() icon:SetPoint("TOPLEFT", 8, -7) end)
  btn:SetScript("OnMouseUp", function() icon:SetPoint("TOPLEFT", 7, -6) end)
  btn:SetScript("OnDragStart", function(self)
    GameTooltip:Hide()
    self:SetScript("OnUpdate", OnDragUpdate)
  end)
  btn:SetScript("OnDragStop", function(self)
    self:SetScript("OnUpdate", nil)
    icon:SetPoint("TOPLEFT", 7, -6)
  end)
  btn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("Migaloo")
    GameTooltip:AddLine("|cffffffffLeft-click:|r ledger", 1, 0.82, 0)
    GameTooltip:AddLine("|cffffffffShift+left-click:|r legend", 1, 0.82, 0)
    GameTooltip:AddLine("|cffffffffRight-click:|r settings", 1, 0.82, 0)
    GameTooltip:AddLine("|cffffffffDrag:|r move", 1, 0.82, 0)
    GameTooltip:Show()
  end)
  btn:SetScript("OnLeave", GameTooltip_Hide)
  Place()
end

FF.On("PLAYER_LOGIN", function()
  if not btn and Minimap and FF.db then Create() end
end)
