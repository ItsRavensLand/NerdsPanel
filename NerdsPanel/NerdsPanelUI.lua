--[[--------------------------------------------------------------------------
	NerdsPanelUI — Obsidian HUD Control Panel & Deep Tree Usage Inspector
	WotLK 3.3.5a (Interface 30300, Lua 5.1) • Council of Nerds

	Tabs:
	  1) Addons & Tree   — Search/Filter/Sort + Expandable Family & Internal
	                       Module/SavedVar/Frame Tree + Right Deep Inspector
	  2) Frames & Events — Hot OnUpdate/CPU Frames, 48 Core Events, Leak Watch
	  3) Sets & Profiles — Save/Load/Overwrite/Delete Sets + Quick Presets
	  4) Tools & Options — CPU Profiler, Refresh Rate, ESC Button, Lua Errors
--------------------------------------------------------------------------]]

local NP = _G.NerdsPanel
if not NP then return end

local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs
local format, lower, find, sub = string.format, string.lower, string.find, string.sub
local tinsert, tsort = table.insert, table.sort
local pairs, ipairs, tostring, tonumber = pairs, ipairs, tostring, tonumber

local WHITE_TEX    = NP.WHITE_TEX
local BACKDROP_1PX = NP.BACKDROP_1PX

local UI = {
	activeTab     = "ADDONS",
	filter        = "ALL",      -- ALL | LOADED | ENABLED | LOD | DISABLED
	sortBy        = "RAM",      -- RAM | CPU | DELTA | NAME
	search        = "",
	expanded      = {},         -- [key] = true (addon name or "addon::section")
	selectedAddon = nil,
	selectedPart  = nil,
	treeRows      = {},         -- flattened visible rows
	treeOffset    = 0,
	perfMode      = "FRAMES",   -- FRAMES | EVENTS | LEAKS
	perfData      = {},
	perfOffset    = 0,
	setsList      = {},
	setsOffset    = 0,
}

-- Shared Micro-Widget Builders --------------------------------------

local function SetHUDFont(fs, size)
	fs:SetFont(NP.FONT_PATH, size, "")
	fs:SetShadowOffset(1, -1)
	fs:SetShadowColor(0, 0, 0, 0.85)
end

local function ApplyHUDShell(f, glowH)
	f:SetBackdrop(BACKDROP_1PX)
	f:SetBackdropColor(0.042, 0.046, 0.060, 0.97)
	f:SetBackdropBorderColor(0.14, 0.15, 0.19, 1)

	local grad = f:CreateTexture(nil, "BACKGROUND")
	grad:SetPoint("TOPLEFT", 1, -1)
	grad:SetPoint("BOTTOMRIGHT", -1, 1)
	grad:SetTexture(WHITE_TEX)
	grad:SetGradientAlpha("VERTICAL", 0.030, 0.033, 0.044, 0.96, 0.068, 0.072, 0.094, 0.96)

	local r, g, b = NP.GetClassRGB()
	if glowH and glowH > 0 then
		local glow = f:CreateTexture(nil, "BORDER")
		glow:SetHeight(glowH)
		glow:SetPoint("TOPLEFT", 1, -1)
		glow:SetPoint("TOPRIGHT", -1, -1)
		glow:SetTexture(WHITE_TEX)
		glow:SetGradientAlpha("VERTICAL", r, g, b, 0.0, r, g, b, 0.14)
	end

	local stripe = f:CreateTexture(nil, "OVERLAY")
	stripe:SetHeight(2)
	stripe:SetPoint("TOPLEFT", 1, -1)
	stripe:SetPoint("TOPRIGHT", -1, -1)
	stripe:SetTexture(WHITE_TEX)
	stripe:SetVertexColor(r, g, b, 0.95)
	return stripe
end

local function ApplyInsetBox(f)
	f:SetBackdrop(BACKDROP_1PX)
	f:SetBackdropColor(0.030, 0.033, 0.044, 0.92)
	f:SetBackdropBorderColor(0.12, 0.13, 0.17, 1)
end

local function MakeBtn(parent, w, h, label, onClick)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(w, h)
	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(b)
	bg:SetTexture(WHITE_TEX)
	bg:SetVertexColor(1, 1, 1, 0.055)
	b._bg = bg

	local border = b:CreateTexture(nil, "BORDER")
	border:SetHeight(1)
	border:SetPoint("BOTTOMLEFT", 0, 0)
	border:SetPoint("BOTTOMRIGHT", 0, 0)
	border:SetTexture(WHITE_TEX)
	border:SetVertexColor(1, 1, 1, 0.08)
	b._ul = border

	local fs = b:CreateFontString(nil, "OVERLAY")
	SetHUDFont(fs, 10)
	fs:SetPoint("CENTER", 0, 0)
	fs:SetText(label or "")
	fs:SetTextColor(0.84, 0.87, 0.93)
	b.fs = fs

	function b:SetAccent(state, cr, cg, cb)
		self._accent = state
		if state then
			local r, g, bc = cr, cg, cb
			if not r then r, g, bc = NP.GetClassRGB() end
			self._bg:SetVertexColor(r, g, bc, 0.22)
			self._ul:SetVertexColor(r, g, bc, 0.95)
			self.fs:SetTextColor(1, 1, 1)
		else
			self._bg:SetVertexColor(1, 1, 1, 0.055)
			self._ul:SetVertexColor(1, 1, 1, 0.08)
			self.fs:SetTextColor(0.84, 0.87, 0.93)
		end
	end

	b:SetScript("OnEnter", function(self)
		if self._accent then
			local r, g, bc = NP.GetClassRGB()
			self._bg:SetVertexColor(r, g, bc, 0.34)
		else
			self._bg:SetVertexColor(1, 1, 1, 0.12)
			self.fs:SetTextColor(1, 1, 1)
		end
	end)
	b:SetScript("OnLeave", function(self)
		self:SetAccent(self._accent)
	end)
	b:SetScript("OnClick", onClick)
	return b
end

local function MakeChip(parent, w, h, label, onClick)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(w, h)
	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(b)
	bg:SetTexture(WHITE_TEX)
	bg:SetVertexColor(1, 1, 1, 0.04)
	b._bg = bg

	local ul = b:CreateTexture(nil, "OVERLAY")
	ul:SetHeight(1)
	ul:SetPoint("BOTTOMLEFT", 2, 0)
	ul:SetPoint("BOTTOMRIGHT", -2, 0)
	ul:SetTexture(WHITE_TEX)
	ul:Hide()
	b._ul = ul

	local fs = b:CreateFontString(nil, "OVERLAY")
	SetHUDFont(fs, 9.5)
	fs:SetPoint("CENTER", 0, 0)
	fs:SetText(label)
	fs:SetTextColor(0.64, 0.68, 0.76)
	b.fs = fs

	function b:SetActive(active)
		self._active = active
		local r, g, bc = NP.GetClassRGB()
		if active then
			self._bg:SetVertexColor(r, g, bc, 0.22)
			self._ul:SetVertexColor(r, g, bc, 0.95)
			self._ul:Show()
			self.fs:SetTextColor(1, 1, 1)
		else
			self._bg:SetVertexColor(1, 1, 1, 0.04)
			self._ul:Hide()
			self.fs:SetTextColor(0.64, 0.68, 0.76)
		end
	end

	b:SetScript("OnEnter", function(self)
		if not self._active then
			self._bg:SetVertexColor(1, 1, 1, 0.10)
			self.fs:SetTextColor(0.92, 0.95, 1)
		end
	end)
	b:SetScript("OnLeave", function(self)
		self:SetActive(self._active)
	end)
	b:SetScript("OnClick", onClick)
	return b
end

local function MakeSwitch(parent, w, h, onClick)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(w, h)
	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(b)
	bg:SetTexture(WHITE_TEX)
	b._bg = bg

	local bar = b:CreateTexture(nil, "OVERLAY")
	bar:SetWidth(2)
	bar:SetPoint("TOPLEFT", 0, 0)
	bar:SetPoint("BOTTOMLEFT", 0, 0)
	bar:SetTexture(WHITE_TEX)
	b._bar = bar

	local fs = b:CreateFontString(nil, "OVERLAY")
	SetHUDFont(fs, 9.5)
	fs:SetPoint("CENTER", 1, 0)
	b.fs = fs

	function b:SetOn(on)
		self._on = on and true or false
		if self._on then
			self._bg:SetVertexColor(0.16, 0.76, 0.44, 0.18)
			self._bar:SetVertexColor(0.28, 0.88, 0.54, 0.95)
			self.fs:SetText("ON")
			self.fs:SetTextColor(0.42, 0.94, 0.62)
		else
			self._bg:SetVertexColor(1, 1, 1, 0.05)
			self._bar:SetVertexColor(0.42, 0.45, 0.52, 0.55)
			self.fs:SetText("OFF")
			self.fs:SetTextColor(0.56, 0.60, 0.68)
		end
	end

	b:SetScript("OnEnter", function(self)
		if self._on then
			self._bg:SetVertexColor(0.16, 0.76, 0.44, 0.28)
		else
			self._bg:SetVertexColor(1, 1, 1, 0.11)
		end
	end)
	b:SetScript("OnLeave", function(self) self:SetOn(self._on) end)
	b:SetScript("OnClick", onClick)
	b:SetOn(false)
	return b
end

local function MakeEditBox(parent, w, h, placeholder)
	local eb = CreateFrame("EditBox", nil, parent)
	eb:SetSize(w, h)
	eb:SetAutoFocus(false)
	SetHUDFont(eb, 10)
	eb:SetTextInsets(6, 6, 0, 0)
	eb:SetTextColor(0.94, 0.96, 1)

	local bg = eb:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(eb)
	bg:SetTexture(WHITE_TEX)
	bg:SetVertexColor(0.020, 0.022, 0.030, 0.95)

	local ul = eb:CreateTexture(nil, "OVERLAY")
	ul:SetHeight(1)
	ul:SetPoint("BOTTOMLEFT", 0, 0)
	ul:SetPoint("BOTTOMRIGHT", 0, 0)
	ul:SetTexture(WHITE_TEX)
	ul:SetVertexColor(1, 1, 1, 0.12)
	eb._ul = ul

	if placeholder then
		local ph = eb:CreateFontString(nil, "OVERLAY")
		SetHUDFont(ph, 9.5)
		ph:SetPoint("LEFT", 6, 0)
		ph:SetTextColor(0.42, 0.46, 0.54)
		ph:SetText(placeholder)
		eb._ph = ph
	end

	eb:SetScript("OnEditFocusGained", function(self)
		local r, g, bc = NP.GetClassRGB()
		self._ul:SetVertexColor(r, g, bc, 0.95)
	end)
	eb:SetScript("OnEditFocusLost", function(self)
		self._ul:SetVertexColor(1, 1, 1, 0.12)
	end)
	eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	return eb
end

local function MakeGhostClose(parent, onClick)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(22, 22)
	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints(b)
	bg:SetTexture(WHITE_TEX)
	bg:SetVertexColor(0.85, 0.22, 0.24, 0)
	local fs = b:CreateFontString(nil, "OVERLAY")
	SetHUDFont(fs, 14)
	fs:SetPoint("CENTER", 0, 0)
	fs:SetText("×")
	fs:SetTextColor(0.58, 0.62, 0.70)
	b:SetScript("OnEnter", function()
		bg:SetVertexColor(0.85, 0.22, 0.24, 0.26)
		fs:SetTextColor(1, 0.56, 0.56)
	end)
	b:SetScript("OnLeave", function()
		bg:SetVertexColor(0.85, 0.22, 0.24, 0)
		fs:SetTextColor(0.58, 0.62, 0.70)
	end)
	b:SetScript("OnClick", onClick)
	return b
end

-- Tree Flattener (Families + Internal Modules + SavedVars + Frames) -

local function MatchesFilter(rec, root)
	local f = UI.filter
	if f == "LOADED" then
		return rec.loaded or (root and root.loadedKids > 0)
	elseif f == "ENABLED" then
		return rec.enabled or (root and root.enabledKids > 0)
	elseif f == "LOD" then
		if rec.lod then return true end
		if root and root.children then
			for i = 1, #root.children do
				if root.children[i].lod then return true end
			end
		end
		return false
	elseif f == "DISABLED" then
		if not rec.enabled then return true end
		if root and root.children then
			for i = 1, #root.children do
				if not root.children[i].enabled then return true end
			end
		end
		return false
	end
	return true
end

local function MatchesSearch(rec, root, q)
	if not q or q == "" then return true end
	if find(lower(rec.name or ""), q, 1, true) then return true end
	if find(lower(rec.cleanTitle or ""), q, 1, true) then return true end
	if root and root.children then
		for i = 1, #root.children do
			local c = root.children[i]
			if find(lower(c.name or ""), q, 1, true) or find(lower(c.cleanTitle or ""), q, 1, true) then
				return true
			end
		end
	end
	return false
end

local function CompareMetric(aMem, bMem, aCPU, bCPU, aDelta, bDelta, aName, bName)
	local s = UI.sortBy
	if s == "CPU" then
		if abs(aCPU - bCPU) > 0.001 then return aCPU > bCPU end
		if abs(aMem - bMem) > 0.01 then return aMem > bMem end
	elseif s == "DELTA" then
		if abs(aDelta - bDelta) > 0.01 then return aDelta > bDelta end
		if abs(aMem - bMem) > 0.01 then return aMem > bMem end
	elseif s == "NAME" then
		return lower(aName) < lower(bName)
	else
		if abs(aMem - bMem) > 0.01 then return aMem > bMem end
	end
	return lower(aName) < lower(bName)
end

local function AppendInternalTreeRows(rows, addonName, baseDepth)
	local info = NP:DeepInspectAddon(addonName, false)
	if not info then return end

	-- 1) Internal Modules / Subtables
	if #info.modules > 0 then
		local secKey = addonName .. "::MODS"
		local secOpen = UI.expanded[secKey] ~= false -- default expanded once parent addon is expanded!
		tinsert(rows, {
			kind      = "SECTION",
			key       = secKey,
			addonName = addonName,
			depth     = baseDepth,
			expanded  = secOpen,
			label     = format("Internal Modules & Parts (%d)", #info.modules),
			mem       = info.modEstKB,
			cpu       = info.modCpuMs,
			isEst     = true,
		})
		if secOpen then
			local lim = min(20, #info.modules)
			for i = 1, lim do
				local m = info.modules[i]
				tinsert(rows, {
					kind      = "PART",
					partKind  = m.kind or "MOD",
					addonName = addonName,
					partData  = m,
					depth     = baseDepth + 1,
					label     = m.name,
					subInfo   = format("%d keys · %d fn", m.keys or 0, m.funcs or 0),
					mem       = m.estKB or 0,
					cpu       = m.cpuMs or 0,
					isEst     = true,
					isLast    = (i == lim),
				})
			end
		end
	end

	-- 2) SavedVariables
	if #info.savedVars > 0 then
		local secKey = addonName .. "::SV"
		local secOpen = UI.expanded[secKey] ~= false
		tinsert(rows, {
			kind      = "SECTION",
			key       = secKey,
			addonName = addonName,
			depth     = baseDepth,
			expanded  = secOpen,
			label     = format("SavedVariables (%d)", #info.savedVars),
			mem       = info.svEstKB,
			cpu       = 0,
			isEst     = true,
		})
		if secOpen then
			for i = 1, #info.savedVars do
				local sv = info.savedVars[i]
				tinsert(rows, {
					kind      = "PART",
					partKind  = "SV",
					addonName = addonName,
					partData  = sv,
					depth     = baseDepth + 1,
					label     = sv.name,
					subInfo   = format("%d entries", sv.keys or 0),
					mem       = sv.estKB or 0,
					cpu       = 0,
					isEst     = true,
					isLast    = (i == #info.savedVars),
				})
			end
		end
	end

	-- 3) Frames & Active OnUpdate Scripts
	local fi = info.frameInfo
	if fi and fi.total > 0 then
		local secKey = addonName .. "::FRAMES"
		local secOpen = UI.expanded[secKey] == true -- compact by default; click to drill into individual frames
		tinsert(rows, {
			kind      = "SECTION",
			key       = secKey,
			addonName = addonName,
			depth     = baseDepth,
			expanded  = secOpen,
			label     = format("Frames (%d total · %d vis · %d OnUpdate)", fi.total, fi.visible, fi.onUpdate),
			mem       = 0,
			cpu       = fi.cpuMs or 0,
			isEst     = false,
		})
		if secOpen then
			local lim = min(12, #fi.frames)
			for i = 1, lim do
				local fr = fi.frames[i]
				tinsert(rows, {
					kind      = "PART",
					partKind  = fr.onUpdate and "OU" or "FRM",
					addonName = addonName,
					partData  = fr,
					depth     = baseDepth + 1,
					label     = fr.name,
					subInfo   = fr.onUpdate and "OnUpdate" or (fr.visible and "Visible" or "Hidden"),
					mem       = 0,
					cpu       = fr.cpuMs or 0,
					isEst     = false,
					isLast    = (i == lim),
				})
			end
		end
	end

	if #info.modules == 0 and #info.savedVars == 0 and (not fi or fi.total == 0) then
		tinsert(rows, {
			kind      = "INFO",
			addonName = addonName,
			depth     = baseDepth,
			label     = "Local-only addon (no exposed global tables or named frames)",
		})
	end
end

local function RebuildFlatTree()
	local q = lower((UI.search or ""):gsub("^%s+", ""):gsub("%s+$", ""))
	local filtered = {}
	for i = 1, #NP.families do
		local root = NP.families[i]
		if MatchesFilter(root.rec, root) and MatchesSearch(root.rec, root, q) then
			tinsert(filtered, root)
		end
	end

	tsort(filtered, function(a, b)
		return CompareMetric(
			a.familyMem, b.familyMem,
			a.familyCPU, b.familyCPU,
			a.familyDelta, b.familyDelta,
			a.rec.cleanTitle, b.rec.cleanTitle
		)
	end)

	local maxMem = 1
	for i = 1, #filtered do
		if filtered[i].familyMem > maxMem then maxMem = filtered[i].familyMem end
	end
	UI.maxRootMem = maxMem

	local rows = {}
	for i = 1, #filtered do
		local root = filtered[i]
		local rec  = root.rec
		local canExpand = (#root.children > 0) or (rec.loaded and not root.isVirtual)
		local isOpen = UI.expanded[root.id] and true or false

		tinsert(rows, {
			kind      = "ROOT",
			key       = root.id,
			addonName = rec.name,
			root      = root,
			rec       = rec,
			depth     = 0,
			canExpand = canExpand,
			expanded  = isOpen,
			mem       = root.familyMem,
			delta     = root.familyDelta,
			cpu       = root.familyCPU,
		})

		if isOpen then
			-- Child Sub-AddOns first
			if #root.children > 0 then
				local kids = {}
				for k = 1, #root.children do tinsert(kids, root.children[k]) end
				tsort(kids, function(a, b)
					return CompareMetric(a.mem, b.mem, a.cpu, b.cpu, a.deltaKBps, b.deltaKBps, a.cleanTitle, b.cleanTitle)
				end)
				for k = 1, #kids do
					local c = kids[k]
					local cOpen = UI.expanded[c.name] and true or false
					tinsert(rows, {
						kind      = "CHILD",
						key       = c.name,
						addonName = c.name,
						rec       = c,
						depth     = 1,
						canExpand = c.loaded,
						expanded  = cOpen,
						mem       = c.mem,
						delta     = c.deltaKBps,
						cpu       = c.cpu,
						isLast    = (k == #kids and not rec.loaded),
					})
					if cOpen and c.loaded then
						AppendInternalTreeRows(rows, c.name, 2)
					end
				end
			end

			-- Parent's own internal modules / SavedVariables / Frames
			if rec.loaded and not root.isVirtual then
				AppendInternalTreeRows(rows, rec.name, 1)
			end
		end
	end

	UI.treeRows = rows
	local maxOff = max(0, #rows - 16)
	if UI.treeOffset > maxOff then UI.treeOffset = maxOff end

	-- Default selection to heaviest addon on first open
	if not UI.selectedAddon and filtered[1] then
		UI.selectedAddon = filtered[1].rec.name
	end
end

-- Forward Refresh Declarations --------------------------------------

local RefreshAll, RefreshHeader, RefreshAddonsTab, RefreshInspector, RefreshPerfTab, RefreshSetsTab, RefreshToolsTab

-- TAB 1: Addons & Tree + Right Deep Inspector -----------------------

local function BuildTabAddons(parent)
	local pane = CreateFrame("Frame", nil, parent)
	pane:SetAllPoints(parent)

	-- Top Search + Filter + Sort Toolbar
	local sb = MakeEditBox(pane, 174, 22, "Search addons...")
	sb:SetPoint("TOPLEFT", 0, 0)
	sb:SetScript("OnTextChanged", function(self)
		local txt = self:GetText() or ""
		if self._ph then
			if txt == "" then self._ph:Show() else self._ph:Hide() end
		end
		UI.search = txt
		UI.treeOffset = 0
		RefreshAddonsTab()
	end)
	UI.searchBox = sb

	local clrBtn = MakeBtn(pane, 20, 22, "×", function()
		sb:SetText("")
		sb:ClearFocus()
	end)
	clrBtn:SetPoint("LEFT", sb, "RIGHT", 2, 0)

	local filterOpts = {
		{ id = "ALL",      lbl = "All",      w = 34 },
		{ id = "LOADED",   lbl = "Loaded",   w = 50 },
		{ id = "ENABLED",  lbl = "Enabled",  w = 54 },
		{ id = "LOD",      lbl = "LoD",      w = 34 },
		{ id = "DISABLED", lbl = "Off",      w = 34 },
	}
	UI.filterChips = {}
	local fx = 204
	for i = 1, #filterOpts do
		local o = filterOpts[i]
		local c = MakeChip(pane, o.w, 22, o.lbl, function()
			UI.filter = o.id
			UI.treeOffset = 0
			RefreshAddonsTab()
		end)
		c:SetPoint("TOPLEFT", fx, 0)
		fx = fx + o.w + 3
		UI.filterChips[o.id] = c
	end

	local sortLbl = pane:CreateFontString(nil, "OVERLAY")
	SetHUDFont(sortLbl, 9)
	sortLbl:SetPoint("TOPRIGHT", -183, -6)
	sortLbl:SetTextColor(0.46, 0.50, 0.58)
	sortLbl:SetText("SORT:")

	local sortOpts = {
		{ id = "RAM",   lbl = "RAM",  w = 42 },
		{ id = "CPU",   lbl = "CPU",  w = 40 },
		{ id = "DELTA", lbl = "KB/s", w = 40 },
		{ id = "NAME",  lbl = "Name", w = 46 },
	}
	UI.sortChips = {}
	local sx = -177
	for i = 1, #sortOpts do
		local o = sortOpts[i]
		local c = MakeChip(pane, o.w, 22, o.lbl, function()
			UI.sortBy = o.id
			UI.treeOffset = 0
			RefreshAddonsTab()
		end)
		c:SetPoint("TOPRIGHT", sx + o.w, 0)
		sx = sx + o.w + 3
		UI.sortChips[o.id] = c
	end

	-- LEFT TREE PANEL (474 x 418)
	local leftBox = CreateFrame("Frame", nil, pane)
	leftBox:SetSize(474, 418)
	leftBox:SetPoint("TOPLEFT", 0, -30)
	ApplyInsetBox(leftBox)
	leftBox:EnableMouseWheel(true)
	leftBox:SetScript("OnMouseWheel", function(_, delta)
		local maxOff = max(0, #UI.treeRows - 16)
		UI.treeOffset = max(0, min(maxOff, UI.treeOffset - delta * 3))
		RefreshAddonsTab(true)
	end)

	-- Tree Column Header
	local hdr = CreateFrame("Frame", nil, leftBox)
	hdr:SetSize(472, 20)
	hdr:SetPoint("TOPLEFT", 1, -1)
	local hBg = hdr:CreateTexture(nil, "BACKGROUND")
	hBg:SetAllPoints(hdr)
	hBg:SetTexture(WHITE_TEX)
	hBg:SetVertexColor(1, 1, 1, 0.035)

	local hName = hdr:CreateFontString(nil, "OVERLAY")
	SetHUDFont(hName, 9)
	hName:SetPoint("LEFT", 10, 0)
	hName:SetTextColor(0.50, 0.54, 0.62)
	hName:SetText("ADDON  /  EXPAND FOR INTERNAL MODULES, SAVEDVARS & FRAMES")

	local hRAM = hdr:CreateFontString(nil, "OVERLAY")
	SetHUDFont(hRAM, 9)
	hRAM:SetPoint("RIGHT", -132, 0)
	hRAM:SetTextColor(0.50, 0.54, 0.62)
	hRAM:SetText("RAM")

	local hRate = hdr:CreateFontString(nil, "OVERLAY")
	SetHUDFont(hRate, 9)
	hRate:SetPoint("RIGHT", -68, 0)
	hRate:SetTextColor(0.50, 0.54, 0.62)
	hRate:SetText("KB/s")

	local hCPU = hdr:CreateFontString(nil, "OVERLAY")
	SetHUDFont(hCPU, 9)
	hCPU:SetPoint("RIGHT", -16, 0)
	hCPU:SetTextColor(0.50, 0.54, 0.62)
	hCPU:SetText("CPU")

	-- Scrollbar Track & Thumb
	local sbTrack = leftBox:CreateTexture(nil, "BORDER")
	sbTrack:SetWidth(4)
	sbTrack:SetPoint("TOPRIGHT", -3, -24)
	sbTrack:SetPoint("BOTTOMRIGHT", -3, 4)
	sbTrack:SetTexture(WHITE_TEX)
	sbTrack:SetVertexColor(1, 1, 1, 0.04)

	local sbThumb = leftBox:CreateTexture(nil, "OVERLAY")
	sbThumb:SetWidth(4)
	sbThumb:SetPoint("TOPRIGHT", -3, -24)
	sbThumb:SetHeight(60)
	sbThumb:SetTexture(WHITE_TEX)
	sbThumb:SetVertexColor(0.42, 0.46, 0.56, 0.70)
	UI.treeThumb = sbThumb

	-- 16 Reusable Virtual Tree Row Buttons
	UI.treeWidgets = {}
	for i = 1, 16 do
		local row = CreateFrame("Button", nil, leftBox)
		row:SetSize(462, 24)
		row:SetPoint("TOPLEFT", 2, -22 - (i - 1) * 24.5)
		row:RegisterForClicks("LeftButtonUp", "RightButtonUp")

		local bg = row:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints(row)
		bg:SetTexture(WHITE_TEX)
		bg:SetVertexColor(1, 1, 1, (i % 2 == 0) and 0.018 or 0.005)
		row._bg = bg

		-- Proportional heat fill bar behind row
		local bar = row:CreateTexture(nil, "BORDER")
		bar:SetPoint("TOPLEFT", 0, -1)
		bar:SetPoint("BOTTOMLEFT", 0, 1)
		bar:SetWidth(1)
		bar:SetTexture(WHITE_TEX)
		bar:Hide()
		row._bar = bar

		local selEdge = row:CreateTexture(nil, "OVERLAY")
		selEdge:SetWidth(2)
		selEdge:SetPoint("TOPLEFT", 0, 0)
		selEdge:SetPoint("BOTTOMLEFT", 0, 0)
		selEdge:SetTexture(WHITE_TEX)
		selEdge:Hide()
		row._selEdge = selEdge

		-- Expand Button ([+] / [-] box — 100% ASCII crisp on every 3.3.5a font)
		local expBtn = CreateFrame("Button", nil, row)
		expBtn:SetSize(14, 14)
		expBtn:SetPoint("LEFT", 5, 0)
		local expBg = expBtn:CreateTexture(nil, "BACKGROUND")
		expBg:SetAllPoints(expBtn)
		expBg:SetTexture(WHITE_TEX)
		expBg:SetVertexColor(1, 1, 1, 0.06)
		expBtn._bg = expBg
		local expFS = expBtn:CreateFontString(nil, "OVERLAY")
		SetHUDFont(expFS, 10)
		expFS:SetPoint("CENTER", 0, 0)
		expBtn.fs = expFS
		expBtn:SetScript("OnClick", function()
			local d = row._data
			if not d then return end
			if d.kind == "SECTION" then
				local cur = UI.expanded[d.key]
				if cur == nil then
					-- Default open for MODS/SV, default closed for FRAMES
					cur = not find(d.key, "::FRAMES$", 1, false)
				end
				UI.expanded[d.key] = not cur
				RefreshAddonsTab()
			elseif d.canExpand and d.key then
				UI.expanded[d.key] = not UI.expanded[d.key]
				if UI.expanded[d.key] and d.addonName and d.addonName ~= "__BLIZZARD_UI__" then
					NP:DeepInspectAddon(d.addonName, false)
				end
				RefreshAddonsTab()
			end
		end)
		row.expBtn = expBtn

		-- Enable Checkbox Button
		local chkBtn = CreateFrame("Button", nil, row)
		chkBtn:SetSize(14, 14)
		chkBtn:SetPoint("LEFT", 22, 0)
		local chkBg = chkBtn:CreateTexture(nil, "BACKGROUND")
		chkBg:SetAllPoints(chkBtn)
		chkBg:SetTexture(WHITE_TEX)
		chkBtn._bg = chkBg
		local chkIn = chkBtn:CreateTexture(nil, "ARTWORK")
		chkIn:SetPoint("TOPLEFT", 3, -3)
		chkIn:SetPoint("BOTTOMRIGHT", -3, 3)
		chkIn:SetTexture(WHITE_TEX)
		chkBtn._in = chkIn
		chkBtn:SetScript("OnClick", function()
			local d = row._data
			if not d or not d.rec then return end
			if d.kind == "ROOT" and d.root and (d.root.isVirtual or (IsShiftKeyDown and IsShiftKeyDown())) then
				local targetState = not d.rec.enabled
				if d.root.isVirtual then targetState = (d.root.enabledKids < #d.root.children) end
				NP:SetFamilyEnabled(d.root, targetState)
			else
				NP:SetAddonEnabled(d.rec.name, not d.rec.enabled)
			end
			NP:SampleAll()
			NP:RefreshPill()
			RefreshAll()
		end)
		row.chkBtn = chkBtn

		-- Part Kind Tag (for internal tree rows)
		local tagFS = row:CreateFontString(nil, "OVERLAY")
		SetHUDFont(tagFS, 8.5)
		tagFS:SetWidth(28)
		tagFS:SetJustifyH("CENTER")
		tagFS:Hide()
		row.tagFS = tagFS

		-- Main Name Label
		local nameFS = row:CreateFontString(nil, "OVERLAY")
		SetHUDFont(nameFS, 10.5)
		nameFS:SetJustifyH("LEFT")
		nameFS:SetWordWrap(false)
		row.nameFS = nameFS

		-- Metric Columns
		local ramFS = row:CreateFontString(nil, "OVERLAY")
		SetHUDFont(ramFS, 9.5)
		ramFS:SetWidth(64)
		ramFS:SetJustifyH("RIGHT")
		ramFS:SetPoint("RIGHT", -118, 0)
		row.ramFS = ramFS

		local rateFS = row:CreateFontString(nil, "OVERLAY")
		SetHUDFont(rateFS, 9)
		rateFS:SetWidth(54)
		rateFS:SetJustifyH("RIGHT")
		rateFS:SetPoint("RIGHT", -60, 0)
		row.rateFS = rateFS

		local cpuFS = row:CreateFontString(nil, "OVERLAY")
		SetHUDFont(cpuFS, 9)
		cpuFS:SetWidth(52)
		cpuFS:SetJustifyH("RIGHT")
		cpuFS:SetPoint("RIGHT", -6, 0)
		row.cpuFS = cpuFS

		row:SetScript("OnEnter", function(self)
			if not self._data then return end
			self._bg:SetVertexColor(1, 1, 1, 0.08)
		end)
		row:SetScript("OnLeave", function(self)
			self._bg:SetVertexColor(1, 1, 1, (i % 2 == 0) and 0.018 or 0.005)
		end)
		row:SetScript("OnClick", function(self, btn)
			local d = self._data
			if not d then return end
			if d.addonName then
				UI.selectedAddon = d.addonName
				UI.selectedPart  = (d.kind == "PART") and d.partData or nil
			end
			if btn == "RightButton" then
				-- Right-click quickly expands/collapses tree node
				if d.kind == "SECTION" then
					local cur = UI.expanded[d.key]
					if cur == nil then cur = not find(d.key, "::FRAMES$", 1, false) end
					UI.expanded[d.key] = not cur
				elseif d.canExpand and d.key then
					UI.expanded[d.key] = not UI.expanded[d.key]
					if UI.expanded[d.key] and d.addonName ~= "__BLIZZARD_UI__" then
						NP:DeepInspectAddon(d.addonName, false)
					end
				end
			elseif d.kind == "SECTION" then
				local cur = UI.expanded[d.key]
				if cur == nil then cur = not find(d.key, "::FRAMES$", 1, false) end
				UI.expanded[d.key] = not cur
			end
			RefreshAddonsTab(d.kind ~= "SECTION" and btn ~= "RightButton")
			RefreshInspector()
		end)

		UI.treeWidgets[i] = row
	end

	-- RIGHT DEEP INSPECTOR PANEL (302 x 418)
	local ins = CreateFrame("Frame", nil, pane)
	ins:SetSize(302, 418)
	ins:SetPoint("TOPRIGHT", 0, -30)
	ApplyInsetBox(ins)
	UI.inspector = ins

	local iTitle = ins:CreateFontString(nil, "OVERLAY")
	SetHUDFont(iTitle, 13)
	iTitle:SetPoint("TOPLEFT", 12, -10)
	iTitle:SetWidth(278)
	iTitle:SetJustifyH("LEFT")
	iTitle:SetWordWrap(false)
	iTitle:SetTextColor(0.96, 0.98, 1)
	ins.titleFS = iTitle

	local iMeta = ins:CreateFontString(nil, "OVERLAY")
	SetHUDFont(iMeta, 9.5)
	iMeta:SetPoint("TOPLEFT", 12, -28)
	iMeta:SetWidth(278)
	iMeta:SetJustifyH("LEFT")
	iMeta:SetWordWrap(false)
	iMeta:SetTextColor(0.56, 0.60, 0.68)
	ins.metaFS = iMeta

	-- 2x2 KPI Cards
	ins.kpi = {}
	local kpiSpecs = {
		{ key = "mem",   lbl = "MEMORY",     x = 12,  y = -48 },
		{ key = "peak",  lbl = "PEAK RAM",   x = 154, y = -48 },
		{ key = "rate",  lbl = "ALLOC RATE", x = 12,  y = -88 },
		{ key = "cpu",   lbl = "CPU TIME",   x = 154, y = -88 },
	}
	for i = 1, #kpiSpecs do
		local ks = kpiSpecs[i]
		local card = CreateFrame("Frame", nil, ins)
		card:SetSize(136, 34)
		card:SetPoint("TOPLEFT", ks.x, ks.y)
		local cbg = card:CreateTexture(nil, "BACKGROUND")
		cbg:SetAllPoints(card)
		cbg:SetTexture(WHITE_TEX)
		cbg:SetVertexColor(1, 1, 1, 0.032)

		local cl = card:CreateFontString(nil, "OVERLAY")
		SetHUDFont(cl, 8.5)
		cl:SetPoint("TOPLEFT", 7, -4)
		cl:SetTextColor(0.48, 0.52, 0.60)
		cl:SetText(ks.lbl)

		local cv = card:CreateFontString(nil, "OVERLAY")
		SetHUDFont(cv, 11.5)
		cv:SetPoint("BOTTOMLEFT", 7, 4)
		cv:SetTextColor(0.95, 0.97, 1)
		cv:SetText("--")
		ins.kpi[ks.key] = cv
	end

	-- Action Buttons Row
	ins.btnToggle = MakeBtn(ins, 88, 22, "Disable", function()
		if not UI.selectedAddon or UI.selectedAddon == "__BLIZZARD_UI__" then return end
		local rec = NP.addonsByName[UI.selectedAddon]
		if not rec then return end
		NP:SetAddonEnabled(rec.name, not rec.enabled)
		NP:SampleAll()
		NP:RefreshPill()
		RefreshAll()
	end)
	ins.btnToggle:SetPoint("TOPLEFT", 12, -130)

	ins.btnAction = MakeBtn(ins, 90, 22, "Deep Scan", function()
		if not UI.selectedAddon then return end
		if UI.selectedAddon == "__BLIZZARD_UI__" then
			UI.expanded["__BLIZZARD_UI__"] = not UI.expanded["__BLIZZARD_UI__"]
			RefreshAddonsTab()
			RefreshInspector()
			return
		end
		local rec = NP.addonsByName[UI.selectedAddon]
		if not rec then return end
		if not rec.loaded and rec.lod then
			NP:LoadAddonNow(rec.name)
		elseif rec.loaded then
			NP:DeepInspectAddon(rec.name, true)
			UI.expanded[rec.name] = true
		end
		RefreshAll()
	end)
	ins.btnAction:SetPoint("LEFT", ins.btnToggle, "RIGHT", 6, 0)

	ins.btnFamily = MakeBtn(ins, 88, 22, "Tree +/-", function()
		if not UI.selectedAddon then return end
		UI.expanded[UI.selectedAddon] = not UI.expanded[UI.selectedAddon]
		if UI.expanded[UI.selectedAddon] and UI.selectedAddon ~= "__BLIZZARD_UI__" then
			NP:DeepInspectAddon(UI.selectedAddon, false)
		end
		RefreshAddonsTab()
		RefreshInspector()
	end)
	ins.btnFamily:SetPoint("LEFT", ins.btnAction, "RIGHT", 6, 0)

	-- Selected Sub-Part Callout Strip (shown when clicking an internal module / SV / Frame)
	local partFS = ins:CreateFontString(nil, "OVERLAY")
	SetHUDFont(partFS, 9)
	partFS:SetPoint("TOPLEFT", 12, -156)
	partFS:SetWidth(278)
	partFS:SetJustifyH("LEFT")
	partFS:SetWordWrap(false)
	partFS:SetTextColor(0.38, 0.84, 0.98)
	partFS:Hide()
	ins.partFS = partFS

	-- Breakdown Section Header
	local bHdr = ins:CreateFontString(nil, "OVERLAY")
	SetHUDFont(bHdr, 9)
	bHdr:SetPoint("TOPLEFT", 12, -170)
	bHdr:SetTextColor(0.50, 0.54, 0.62)
	bHdr:SetText("INTERNAL TREE & PART BREAKDOWN")
	ins.breakHdr = bHdr

	local bSep = ins:CreateTexture(nil, "ARTWORK")
	bSep:SetHeight(1)
	bSep:SetPoint("TOPLEFT", 12, -182)
	bSep:SetPoint("TOPRIGHT", -12, -182)
	bSep:SetTexture(WHITE_TEX)
	bSep:SetVertexColor(1, 1, 1, 0.06)

	-- 7 Proportional Breakdown Bars
	ins.bars = {}
	for i = 1, 7 do
		local holder = CreateFrame("Frame", nil, ins)
		holder:SetSize(278, 21)
		holder:SetPoint("TOPLEFT", 12, -186 - (i - 1) * 23)

		local track = holder:CreateTexture(nil, "BACKGROUND")
		track:SetPoint("BOTTOMLEFT", 0, 1)
		track:SetPoint("BOTTOMRIGHT", 0, 1)
		track:SetHeight(4)
		track:SetTexture(WHITE_TEX)
		track:SetVertexColor(1, 1, 1, 0.05)

		local fill = holder:CreateTexture(nil, "ARTWORK")
		fill:SetPoint("BOTTOMLEFT", 0, 1)
		fill:SetHeight(4)
		fill:SetWidth(2)
		fill:SetTexture(WHITE_TEX)
		holder.fill = fill

		local lbl = holder:CreateFontString(nil, "OVERLAY")
		SetHUDFont(lbl, 9.5)
		lbl:SetPoint("TOPLEFT", 0, 0)
		lbl:SetWidth(188)
		lbl:SetJustifyH("LEFT")
		lbl:SetWordWrap(false)
		lbl:SetTextColor(0.86, 0.89, 0.95)
		holder.lbl = lbl

		local val = holder:CreateFontString(nil, "OVERLAY")
		SetHUDFont(val, 9)
		val:SetPoint("TOPRIGHT", 0, 0)
		val:SetJustifyH("RIGHT")
		val:SetTextColor(0.68, 0.72, 0.80)
		holder.val = val

		holder:Hide()
		ins.bars[i] = holder
	end

	-- Empty / Hint message inside breakdown area
	local emptyB = ins:CreateFontString(nil, "OVERLAY")
	SetHUDFont(emptyB, 9.5)
	emptyB:SetPoint("TOPLEFT", 12, -188)
	emptyB:SetWidth(278)
	emptyB:SetJustifyH("LEFT")
	emptyB:SetTextColor(0.48, 0.52, 0.60)
	ins.emptyBreakFS = emptyB

	-- Bottom Notes & Dependencies
	local nSep = ins:CreateTexture(nil, "ARTWORK")
	nSep:SetHeight(1)
	nSep:SetPoint("BOTTOMLEFT", 12, 62)
	nSep:SetPoint("BOTTOMRIGHT", -12, 62)
	nSep:SetTexture(WHITE_TEX)
	nSep:SetVertexColor(1, 1, 1, 0.06)

	local notesFS = ins:CreateFontString(nil, "OVERLAY")
	SetHUDFont(notesFS, 9.5)
	notesFS:SetPoint("BOTTOMLEFT", 12, 26)
	notesFS:SetSize(278, 32)
	notesFS:SetJustifyH("LEFT")
	notesFS:SetJustifyV("TOP")
	notesFS:SetTextColor(0.60, 0.64, 0.72)
	ins.notesFS = notesFS

	local depFS = ins:CreateFontString(nil, "OVERLAY")
	SetHUDFont(depFS, 9)
	depFS:SetPoint("BOTTOMLEFT", 12, 8)
	depFS:SetWidth(278)
	depFS:SetJustifyH("LEFT")
	depFS:SetWordWrap(false)
	depFS:SetTextColor(0.46, 0.50, 0.58)
	ins.depFS = depFS

	return pane
end

-- TAB 2: Frames, Events & Leak Watch --------------------------------

local function BuildTabPerf(parent)
	local pane = CreateFrame("Frame", nil, parent)
	pane:SetAllPoints(parent)

	local modes = {
		{ id = "FRAMES", lbl = "Hot Frames (OnUpdate / CPU)", w = 176 },
		{ id = "EVENTS", lbl = "Hot Events (48 WoW Events)",  w = 172 },
		{ id = "LEAKS",  lbl = "Leak Watch (+KB/s)",          w = 136 },
	}
	UI.perfChips = {}
	local px = 0
	for i = 1, #modes do
		local m = modes[i]
		local c = MakeChip(pane, m.w, 22, m.lbl, function()
			UI.perfMode = m.id
			UI.perfOffset = 0
			RefreshPerfTab(true)
		end)
		c:SetPoint("TOPLEFT", px, 0)
		px = px + m.w + 4
		UI.perfChips[m.id] = c
	end

	local scanBtn = MakeBtn(pane, 84, 22, "Scan Now", function()
		NP:SampleAll()
		RefreshPerfTab(true)
		RefreshHeader()
	end)
	scanBtn:SetPoint("TOPRIGHT", 0, 0)

	local hintFS = pane:CreateFontString(nil, "OVERLAY")
	SetHUDFont(hintFS, 9.5)
	hintFS:SetPoint("RIGHT", scanBtn, "LEFT", -10, 0)
	hintFS:SetTextColor(0.96, 0.74, 0.28)
	UI.perfHintFS = hintFS

	local box = CreateFrame("Frame", nil, pane)
	box:SetSize(784, 418)
	box:SetPoint("TOPLEFT", 0, -30)
	ApplyInsetBox(box)
	box:EnableMouseWheel(true)
	box:SetScript("OnMouseWheel", function(_, delta)
		local maxOff = max(0, #UI.perfData - 15)
		UI.perfOffset = max(0, min(maxOff, UI.perfOffset - delta * 3))
		RefreshPerfTab(false)
	end)

	local hdr = CreateFrame("Frame", nil, box)
	hdr:SetSize(782, 22)
	hdr:SetPoint("TOPLEFT", 1, -1)
	local hBg = hdr:CreateTexture(nil, "BACKGROUND")
	hBg:SetAllPoints(hdr)
	hBg:SetTexture(WHITE_TEX)
	hBg:SetVertexColor(1, 1, 1, 0.035)

	UI.perfCols = {}
	local colDefs = {
		{ x = 12,  w = 300, j = "LEFT"  },
		{ x = 320, w = 160, j = "LEFT"  },
		{ x = 488, w = 110, j = "LEFT"  },
		{ x = 604, w = 80,  j = "RIGHT" },
		{ x = 692, w = 80,  j = "RIGHT" },
	}
	for i = 1, #colDefs do
		local cd = colDefs[i]
		local fs = hdr:CreateFontString(nil, "OVERLAY")
		SetHUDFont(fs, 9)
		fs:SetPoint("LEFT", cd.x, 0)
		fs:SetWidth(cd.w)
		fs:SetJustifyH(cd.j)
		fs:SetTextColor(0.50, 0.54, 0.62)
		UI.perfCols[i] = fs
	end

	UI.perfRows = {}
	for i = 1, 15 do
		local r = CreateFrame("Button", nil, box)
		r:SetSize(778, 25)
		r:SetPoint("TOPLEFT", 2, -25 - (i - 1) * 26)
		local bg = r:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints(r)
		bg:SetTexture(WHITE_TEX)
		bg:SetVertexColor(1, 1, 1, (i % 2 == 0) and 0.018 or 0.006)
		r._bg = bg

		local bar = r:CreateTexture(nil, "BORDER")
		bar:SetPoint("TOPLEFT", 0, -1)
		bar:SetPoint("BOTTOMLEFT", 0, 1)
		bar:SetWidth(1)
		bar:SetTexture(WHITE_TEX)
		bar:Hide()
		r._bar = bar

		r.cols = {}
		for c = 1, #colDefs do
			local cd = colDefs[c]
			local fs = r:CreateFontString(nil, "OVERLAY")
			SetHUDFont(fs, 10)
			fs:SetPoint("LEFT", cd.x - 2, 0)
			fs:SetWidth(cd.w)
			fs:SetJustifyH(cd.j)
			fs:SetWordWrap(false)
			r.cols[c] = fs
		end

		r:SetScript("OnEnter", function(self) self._bg:SetVertexColor(1, 1, 1, 0.08) end)
		r:SetScript("OnLeave", function(self) self._bg:SetVertexColor(1, 1, 1, (i % 2 == 0) and 0.018 or 0.006) end)
		r:SetScript("OnClick", function(self)
			if self._targetAddon and NP.addonsByName[self._targetAddon] then
				UI.selectedAddon = self._targetAddon
				UI.expanded[self._targetAddon] = true
				NP:DeepInspectAddon(self._targetAddon, false)
				NP:SelectTab("ADDONS")
			end
		end)
		UI.perfRows[i] = r
	end

	return pane
end

-- TAB 3: Sets & Profiles --------------------------------------------

local function BuildTabSets(parent)
	local pane = CreateFrame("Frame", nil, parent)
	pane:SetAllPoints(parent)

	-- Top Quick Actions & Save Box
	local topCard = CreateFrame("Frame", nil, pane)
	topCard:SetSize(784, 74)
	topCard:SetPoint("TOPLEFT", 0, 0)
	ApplyInsetBox(topCard)

	local lbl1 = topCard:CreateFontString(nil, "OVERLAY")
	SetHUDFont(lbl1, 9)
	lbl1:SetPoint("TOPLEFT", 12, -8)
	lbl1:SetTextColor(0.50, 0.54, 0.62)
	lbl1:SetText("QUICK PRESETS & SAVE CURRENT ENABLED ADDONS AS A SET")

	local eb = MakeEditBox(topCard, 210, 24, "New set name (e.g. Raid, Solo)...")
	eb:SetPoint("TOPLEFT", 12, -28)
	eb:SetScript("OnTextChanged", function(self)
		if self._ph then
			if (self:GetText() or "") == "" then self._ph:Show() else self._ph:Hide() end
		end
	end)
	UI.setNameBox = eb

	local saveBtn = MakeBtn(topCard, 86, 24, "Save Set", function()
		local nm = eb:GetText() or ""
		if NP:SaveSet(nm) then
			eb:SetText("")
			eb:ClearFocus()
			RefreshSetsTab()
		end
	end)
	saveBtn:SetAccent(true)
	saveBtn:SetPoint("LEFT", eb, "RIGHT", 6, 0)

	local minBtn = MakeBtn(topCard, 132, 24, "Minimal Core", function()
		NP:ApplyMinimalCore()
		NP:RefreshPill()
		RefreshAll()
	end)
	minBtn:SetPoint("LEFT", saveBtn, "RIGHT", 24, 0)

	local enAllBtn = MakeBtn(topCard, 98, 24, "Enable All", function()
		NP:EnableAllUserAddons()
		NP:RefreshPill()
		RefreshAll()
	end)
	enAllBtn:SetPoint("LEFT", minBtn, "RIGHT", 6, 0)

	local disAllBtn = MakeBtn(topCard, 118, 24, "Disable All (Safe)", function()
		NP:DisableAllSafe()
		NP:RefreshPill()
		RefreshAll()
	end)
	disAllBtn:SetPoint("LEFT", enAllBtn, "RIGHT", 6, 0)

	-- Saved Sets List Box
	local listBox = CreateFrame("Frame", nil, pane)
	listBox:SetSize(784, 364)
	listBox:SetPoint("TOPLEFT", 0, -84)
	ApplyInsetBox(listBox)
	listBox:EnableMouseWheel(true)
	listBox:SetScript("OnMouseWheel", function(_, delta)
		local maxOff = max(0, #UI.setsList - 11)
		UI.setsOffset = max(0, min(maxOff, UI.setsOffset - delta * 2))
		RefreshSetsTab()
	end)

	local emptyFS = listBox:CreateFontString(nil, "OVERLAY")
	SetHUDFont(emptyFS, 10.5)
	emptyFS:SetPoint("CENTER", 0, 10)
	emptyFS:SetTextColor(0.48, 0.52, 0.60)
	emptyFS:SetText("No saved AddOn sets yet. Type a name above (e.g. 'Raid' or 'Farming') and click Save Set.")
	UI.setsEmptyFS = emptyFS

	UI.setRows = {}
	for i = 1, 11 do
		local r = CreateFrame("Frame", nil, listBox)
		r:SetSize(768, 30)
		r:SetPoint("TOPLEFT", 8, -10 - (i - 1) * 32)
		local bg = r:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints(r)
		bg:SetTexture(WHITE_TEX)
		bg:SetVertexColor(1, 1, 1, (i % 2 == 0) and 0.025 or 0.012)

		local nameFS = r:CreateFontString(nil, "OVERLAY")
		SetHUDFont(nameFS, 11)
		nameFS:SetPoint("LEFT", 12, 0)
		nameFS:SetTextColor(0.95, 0.97, 1)
		r.nameFS = nameFS

		local metaFS = r:CreateFontString(nil, "OVERLAY")
		SetHUDFont(metaFS, 9.5)
		metaFS:SetPoint("LEFT", 260, 0)
		metaFS:SetTextColor(0.56, 0.60, 0.68)
		r.metaFS = metaFS

		local loadBtn = MakeBtn(r, 82, 22, "Load Set", function()
			if r._setName then
				NP:ApplySet(r._setName)
				NP:RefreshPill()
				RefreshAll()
			end
		end)
		loadBtn:SetPoint("RIGHT", -168, 0)

		local ovBtn = MakeBtn(r, 82, 22, "Overwrite", function()
			if r._setName then
				NP:SaveSet(r._setName)
				RefreshSetsTab()
			end
		end)
		ovBtn:SetPoint("RIGHT", -80, 0)

		local delBtn = MakeBtn(r, 68, 22, "Delete", function()
			if r._setName then
				NP:DeleteSet(r._setName)
				RefreshSetsTab()
			end
		end)
		delBtn:SetPoint("RIGHT", -6, 0)

		r:Hide()
		UI.setRows[i] = r
	end

	return pane
end

-- TAB 4: Tools & Options --------------------------------------------

local function MakeOptionRow(parent, yOff, title, desc, makeRight)
	local r = CreateFrame("Frame", nil, parent)
	r:SetSize(760, 44)
	r:SetPoint("TOPLEFT", 12, yOff)

	local sep = r:CreateTexture(nil, "BORDER")
	sep:SetHeight(1)
	sep:SetPoint("BOTTOMLEFT", 0, 0)
	sep:SetPoint("BOTTOMRIGHT", 0, 0)
	sep:SetTexture(WHITE_TEX)
	sep:SetVertexColor(1, 1, 1, 0.05)

	local t = r:CreateFontString(nil, "OVERLAY")
	SetHUDFont(t, 11)
	t:SetPoint("TOPLEFT", 4, -5)
	t:SetTextColor(0.94, 0.96, 1)
	t:SetText(title)

	local d = r:CreateFontString(nil, "OVERLAY")
	SetHUDFont(d, 9.5)
	d:SetPoint("BOTTOMLEFT", 4, 6)
	d:SetTextColor(0.54, 0.58, 0.66)
	d:SetText(desc)

	local ctrl = makeRight(r)
	return ctrl
end

local function BuildTabTools(parent)
	local pane = CreateFrame("Frame", nil, parent)
	pane:SetAllPoints(parent)

	local box = CreateFrame("Frame", nil, pane)
	box:SetSize(784, 380)
	box:SetPoint("TOPLEFT", 0, 0)
	ApplyInsetBox(box)

	UI.optCPU = MakeOptionRow(box, -8,
		"CPU Profiler (scriptProfile CVar)",
		"Enables per-addon, per-module, per-frame, and per-event CPU timing (requires Reload UI; small overhead when ON).",
		function(r)
			local sw = MakeSwitch(r, 54, 22, function()
				NP:SetCPUEnabled(not NP:IsCPUEnabled())
				RefreshToolsTab()
				RefreshHeader()
			end)
			sw:SetPoint("RIGHT", -4, 0)
			return sw
		end)

	UI.optRateBtns = {}
	MakeOptionRow(box, -56,
		"Live Auto-Refresh Interval",
		"How often NerdsPanel updates RAM, leak rate (KB/s), and CPU while the window is open.",
		function(r)
			local rates = {
				{ val = 1, lbl = "1s" },
				{ val = 2, lbl = "2s" },
				{ val = 5, lbl = "5s" },
				{ val = 0, lbl = "Manual" },
			}
			for i = 1, #rates do
				local rt = rates[i]
				local c = MakeChip(r, 48, 22, rt.lbl, function()
					NP.GetDB().refreshRate = rt.val
					RefreshToolsTab()
				end)
				c:SetPoint("RIGHT", -4 - (#rates - i) * 52, 0)
				UI.optRateBtns[rt.val] = c
			end
		end)

	UI.optGroup = MakeOptionRow(box, -104,
		"Auto-Group AddOn Families",
		"Groups child modules under their parent addon (DBM-*, ElvUI_*, Details_*, AtlasLoot_*, Blizzard_*).",
		function(r)
			local sw = MakeSwitch(r, 54, 22, function()
				local db = NP.GetDB()
				db.groupFamilies = not db.groupFamilies
				NP:BuildAddonTrees()
				RefreshAll()
			end)
			sw:SetPoint("RIGHT", -4, 0)
			return sw
		end)

	UI.optBlizz = MakeOptionRow(box, -152,
		"Hide Blizzard UI Modules Group",
		"Hides built-in Blizzard_* Load-on-Demand modules from the main AddOn tree.",
		function(r)
			local sw = MakeSwitch(r, 54, 22, function()
				local db = NP.GetDB()
				db.hideBlizzardGroup = not db.hideBlizzardGroup
				NP:BuildAddonTrees()
				RefreshAll()
			end)
			sw:SetPoint("RIGHT", -4, 0)
			return sw
		end)

	UI.optProtect = MakeOptionRow(box, -200,
		"Protect NerdsPanel & NerdsDock",
		"Prevents accidentally disabling NerdsPanel or NerdsDock when clicking Disable All or loading sets.",
		function(r)
			local sw = MakeSwitch(r, 54, 22, function()
				local db = NP.GetDB()
				db.protectCore = not db.protectCore
				RefreshToolsTab()
			end)
			sw:SetPoint("RIGHT", -4, 0)
			return sw
		end)

	UI.optEsc = MakeOptionRow(box, -248,
		"ESC Game Menu Button",
		"Adds a 'NerdsPanel' button directly to the ESC Game Menu for 1-click access.",
		function(r)
			local sw = MakeSwitch(r, 54, 22, function()
				local db = NP.GetDB()
				db.showEscButton = not db.showEscButton
				NP:UpdateEscButton()
				RefreshToolsTab()
			end)
			sw:SetPoint("RIGHT", -4, 0)
			return sw
		end)

	UI.optErrors = MakeOptionRow(box, -296,
		"Display Lua Script Errors (scriptErrors CVar)",
		"Toggle WoW's built-in Lua error popup window while testing or debugging addons.",
		function(r)
			local sw = MakeSwitch(r, 54, 22, function()
				if SetCVar and GetCVar then
					SetCVar("scriptErrors", GetCVar("scriptErrors") == "1" and "0" or "1")
				end
				RefreshToolsTab()
			end)
			sw:SetPoint("RIGHT", -4, 0)
			return sw
		end)

	-- Bottom Diagnostic Action Bar
	local utilBar = CreateFrame("Frame", nil, pane)
	utilBar:SetSize(784, 56)
	utilBar:SetPoint("BOTTOMLEFT", 0, 2)
	ApplyInsetBox(utilBar)

	local b1 = MakeBtn(utilBar, 146, 26, "Run Garbage Collector", function()
		NP:RunGC()
		NP:RefreshPill()
		RefreshAll()
	end)
	b1:SetPoint("LEFT", 12, 0)

	local b2 = MakeBtn(utilBar, 146, 26, "Reset Peaks & CPU", function()
		NP:ResetPeaks()
		NP:SampleAll()
		RefreshAll()
		NP.Print("Peak RAM and CPU counters reset.")
	end)
	b2:SetPoint("LEFT", b1, "RIGHT", 8, 0)

	local b3 = MakeBtn(utilBar, 146, 26, "Toggle FrameStack", function()
		if UIParentLoadAddOn then UIParentLoadAddOn("Blizzard_DebugTools") end
		if FrameStackTooltip_Toggle then
			FrameStackTooltip_Toggle(false, true)
		else
			NP.Print("Type /fstack in chat to toggle FrameStack.")
		end
	end)
	b3:SetPoint("LEFT", b2, "RIGHT", 8, 0)

	local b4 = MakeBtn(utilBar, 134, 26, "Deep Scan All Loaded", function()
		NP:RebuildFrameIndex(true)
		for i = 1, #NP.addonsByIndex do
			local rec = NP.addonsByIndex[i]
			if rec.loaded then
				NP:DeepInspectAddon(rec.name, true)
			end
		end
		NP.Print("Deep-scanned internal modules, SavedVariables, and frames for all loaded addons.")
		RefreshAll()
	end)
	b4:SetPoint("LEFT", b3, "RIGHT", 8, 0)

	local b5 = MakeBtn(utilBar, 150, 26, "Reload UI (/reload)", function()
		if ReloadUI then ReloadUI() end
	end)
	b5:SetAccent(true)
	b5:SetPoint("RIGHT", -12, 0)

	return pane
end

-- Main Window Shell -------------------------------------------------

local function BuildMainFrame()
	if NP.mainFrame then return NP.mainFrame end
	local f = CreateFrame("Frame", "NerdsPanelFrame", UIParent)
	f:SetSize(800, 530)
	local db = NP.GetDB()
	if db.pos then
		f:SetPoint(db.pos.p or "CENTER", UIParent, db.pos.rp or "CENTER", db.pos.x or 0, db.pos.y or 20)
	else
		f:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
	end
	f:SetFrameStrata("HIGH")
	f:SetToplevel(true)
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local p, _, rp, x, y = self:GetPoint()
		NP.GetDB().pos = { p = p, rp = rp, x = floor(x + 0.5), y = floor(y + 0.5) }
	end)
	ApplyHUDShell(f, 36)
	tinsert(UISpecialFrames, "NerdsPanelFrame")

	-- Header Title
	local title = f:CreateFontString(nil, "OVERLAY")
	SetHUDFont(title, 14)
	title:SetPoint("TOPLEFT", 14, -9)
	title:SetText(NP.GetClassHex() .. "Nerds|r|cffffffffPanel|r")

	local sub = f:CreateFontString(nil, "OVERLAY")
	SetHUDFont(sub, 9.5)
	sub:SetPoint("LEFT", title, "RIGHT", 8, -1)
	sub:SetTextColor(0.50, 0.54, 0.62)
	sub:SetText("Control Panel & Tree Profiler")

	local closeBtn = MakeGhostClose(f, function() f:Hide() end)
	closeBtn:SetPoint("TOPRIGHT", -6, -6)

	-- 4 Header Tabs
	local tabSpecs = {
		{ id = "ADDONS", lbl = "Addons & Tree",   w = 104 },
		{ id = "PERF",   lbl = "Frames & Events", w = 108 },
		{ id = "SETS",   lbl = "Sets & Profiles", w = 102 },
		{ id = "TOOLS",  lbl = "Tools & Options", w = 104 },
	}
	UI.tabBtns = {}
	local tx = 290
	for i = 1, #tabSpecs do
		local ts = tabSpecs[i]
		local tb = MakeChip(f, ts.w, 24, ts.lbl, function()
			NP:SelectTab(ts.id)
		end)
		tb:SetPoint("TOPLEFT", tx, -5)
		tx = tx + ts.w + 4
		UI.tabBtns[ts.id] = tb
	end

	local sep1 = f:CreateTexture(nil, "ARTWORK")
	sep1:SetHeight(1)
	sep1:SetPoint("TOPLEFT", 1, -34)
	sep1:SetPoint("TOPRIGHT", -1, -34)
	sep1:SetTexture(WHITE_TEX)
	sep1:SetVertexColor(1, 1, 1, 0.06)

	-- Live Telemetry Ribbon (y = -35 .. -67)
	local ribbon = CreateFrame("Frame", nil, f)
	ribbon:SetSize(784, 30)
	ribbon:SetPoint("TOPLEFT", 8, -37)
	local rbg = ribbon:CreateTexture(nil, "BACKGROUND")
	rbg:SetAllPoints(ribbon)
	rbg:SetTexture(WHITE_TEX)
	rbg:SetVertexColor(1, 1, 1, 0.022)

	local statFS = ribbon:CreateFontString(nil, "OVERLAY")
	SetHUDFont(statFS, 10.5)
	statFS:SetPoint("LEFT", 10, 0)
	statFS:SetTextColor(0.88, 0.91, 0.96)
	UI.ribbonStatFS = statFS

	local rlBtn = MakeBtn(ribbon, 88, 22, "Reload UI", function()
		if ReloadUI then ReloadUI() end
	end)
	rlBtn:SetPoint("RIGHT", -6, 0)
	UI.reloadBtn = rlBtn

	local gcBtn = MakeBtn(ribbon, 66, 22, "Run GC", function()
		NP:RunGC()
		NP:RefreshPill()
		RefreshAll()
	end)
	gcBtn:SetPoint("RIGHT", rlBtn, "LEFT", -5, 0)

	local refBtn = MakeBtn(ribbon, 64, 22, "Refresh", function()
		NP:SampleAll()
		NP:RefreshPill()
		RefreshAll()
	end)
	refBtn:SetPoint("RIGHT", gcBtn, "LEFT", -5, 0)

	-- Content Container (784 x 448)
	local content = CreateFrame("Frame", nil, f)
	content:SetSize(784, 448)
	content:SetPoint("TOPLEFT", 8, -73)

	UI.panes = {
		ADDONS = BuildTabAddons(content),
		PERF   = BuildTabPerf(content),
		SETS   = BuildTabSets(content),
		TOOLS  = BuildTabTools(content),
	}

	f:Hide()
	NP.mainFrame = f
	return f
end

-- Live UI Refreshers ------------------------------------------------

RefreshHeader = function()
	if not NP.mainFrame or not NP.mainFrame:IsShown() then return end
	local s = NP.stats
	local cpuTxt
	if NP:IsCPUPendingReload() then
		cpuTxt = "|cfffacc15CPU: Reload UI|r"
	elseif NP:IsCPURunning() then
		cpuTxt = "|cff4ade80CPU ON (" .. NP.FormatCPU(s.totalAddonCPU) .. ")|r"
	else
		cpuTxt = "|cff71717aCPU OFF|r"
	end
	local rateHex = (s.totalDeltaKBps > 5) and "|cfff87171" or ((s.totalDeltaKBps > 0.5) and "|cfffacc15" or "|cff4ade80")
	UI.ribbonStatFS:SetText(format(
		"|cff71717aFPS|r |cffffffff%.0f|r   |cff3f4656·|r   |cff71717aADDONS|r |cffffffff%d/%d|r   |cff3f4656·|r   |cff71717aRAM|r |cffffffff%s|r %s(%s)|r   |cff3f4656·|r   |cff71717aHEAP|r |cff9ca3af%s|r   |cff3f4656·|r   %s",
		s.fps or 0,
		s.loadedCount or 0,
		s.totalCount or 0,
		NP.FormatMem(s.totalAddonMem),
		rateHex, NP.FormatRate(s.totalDeltaKBps),
		NP.FormatMem(s.luaHeapKB),
		cpuTxt
	))

	local pending = NP:GetPendingChangesCount()
	if pending > 0 then
		UI.reloadBtn.fs:SetText("Reload (" .. pending .. ")")
		UI.reloadBtn:SetAccent(true, 0.96, 0.68, 0.22)
	else
		UI.reloadBtn.fs:SetText("Reload UI")
		UI.reloadBtn:SetAccent(false)
	end

	for id, btn in pairs(UI.tabBtns) do
		btn:SetActive(id == UI.activeTab)
	end
end

RefreshInspector = function()
	local ins = UI.inspector
	if not ins or not NP.mainFrame or not NP.mainFrame:IsShown() then return end

	local name = UI.selectedAddon
	local rec  = name and NP.addonsByName[name] or nil
	local root = nil
	for i = 1, #NP.families do
		if NP.families[i].id == name then root = NP.families[i]; break end
	end

	if not rec and root then rec = root.rec end
	if not rec then
		ins.titleFS:SetText("Select an AddOn")
		ins.metaFS:SetText("Click any addon in the tree to inspect its parts.")
		return
	end

	ins.titleFS:SetText(rec.cleanTitle or rec.name)

	local stTxt
	if root and root.isVirtual then
		stTxt = format("|cff38bdf8%d/%d loaded|r", root.loadedKids, #root.children)
	elseif rec.loaded then
		stTxt = "|cff4ade80Loaded|r"
	elseif rec.lod then
		stTxt = "|cff38bdf8Load on Demand|r"
	elseif rec.enabled then
		stTxt = "|cfffacc15Enabled (Reload)|r"
	else
		stTxt = "|cff71717aDisabled|r"
	end
	local verStr = (rec.version and rec.version ~= "") and ("v" .. rec.version .. " · ") or ""
	local authStr = (rec.author and rec.author ~= "") and ("by " .. NP.StripColors(rec.author)) or rec.name
	ins.metaFS:SetText(stTxt .. "  |cff525866·|r  " .. verStr .. authStr)

	local showMem   = (root and root.familyMem) or rec.mem or 0
	local showPeak  = (root and root.familyPeak) or rec.peakMem or 0
	local showDelta = (root and root.familyDelta) or rec.deltaKBps or 0
	local showCPU   = (root and root.familyCPU) or rec.cpu or 0

	local pct = (NP.stats.totalAddonMem > 0) and (showMem / NP.stats.totalAddonMem * 100) or 0
	local mr, mg, mb = NP.MemHeatColor(showMem)
	ins.kpi.mem:SetText(format("%s |cff71717a(%.1f%%)|r", NP.FormatMem(showMem), pct))
	ins.kpi.mem:SetTextColor(mr, mg, mb)

	ins.kpi.peak:SetText(NP.FormatMem(showPeak))
	ins.kpi.peak:SetTextColor(0.88, 0.90, 0.96)

	ins.kpi.rate:SetText(NP.FormatRate(showDelta))
	if showDelta > 3 then
		ins.kpi.rate:SetTextColor(0.96, 0.38, 0.40)
	elseif showDelta > 0.3 then
		ins.kpi.rate:SetTextColor(0.96, 0.74, 0.28)
	else
		ins.kpi.rate:SetTextColor(0.42, 0.88, 0.58)
	end

	if NP:IsCPUPendingReload() then
		ins.kpi.cpu:SetText("|cfffacc15Reload UI|r")
	elseif NP:IsCPURunning() then
		ins.kpi.cpu:SetText(NP.FormatCPU(showCPU))
		ins.kpi.cpu:SetTextColor(0.94, 0.96, 1)
	else
		ins.kpi.cpu:SetText("|cff64748bCPU OFF|r")
	end

	-- Action buttons state
	if root and root.isVirtual then
		ins.btnToggle.fs:SetText("Blizzard")
		ins.btnToggle:SetAccent(false)
		ins.btnAction.fs:SetText("Expand All")
	else
		ins.btnToggle.fs:SetText(rec.enabled and "Disable" or "Enable")
		ins.btnToggle:SetAccent(not rec.enabled)
		if not rec.loaded and rec.lod then
			ins.btnAction.fs:SetText("Load Now")
			ins.btnAction:SetAccent(true)
		else
			ins.btnAction.fs:SetText("Deep Scan")
			ins.btnAction:SetAccent(false)
		end
	end

	-- Selected Part Callout (when user clicks a specific internal module/SV/frame in the tree)
	if ins.partFS then
		local sp = UI.selectedPart
		if sp and sp.name then
			local detail = sp.name
			if sp.estKB then
				detail = detail .. " · ~" .. NP.FormatMem(sp.estKB)
				if sp.keys then detail = detail .. " (" .. tostring(sp.keys) .. " keys)" end
			elseif sp.onUpdate ~= nil then
				detail = detail .. (sp.onUpdate and " · OnUpdate Active" or (sp.visible and " · Visible Frame" or " · Hidden Frame"))
			end
			if NP:IsCPURunning() and sp.cpuMs and sp.cpuMs > 0.01 then
				detail = detail .. " · " .. NP.FormatCPU(sp.cpuMs)
			end
			ins.partFS:SetText("Selected: " .. detail)
			ins.partFS:Show()
		else
			ins.partFS:Hide()
		end
	end

	-- Assemble Breakdown Bars (Child AddOns + Internal Modules + SavedVars)
	local items = {}
	if root and #root.children > 0 then
		for i = 1, #root.children do
			local c = root.children[i]
			if c.loaded and c.mem > 0 then
				tinsert(items, {
					label = "[Sub] " .. c.cleanTitle,
					val   = c.mem,
					text  = NP.FormatMem(c.mem),
					color = { 0.32, 0.78, 0.98 },
				})
			end
		end
	end

	local info = (rec.loaded and not (root and root.isVirtual)) and NP:DeepInspectAddon(rec.name, false) or nil
	if info then
		for i = 1, min(5, #info.modules) do
			local m = info.modules[i]
			local txt = "~" .. NP.FormatMem(m.estKB)
			if NP:IsCPURunning() and m.cpuMs > 0.05 then
				txt = txt .. " · " .. NP.FormatCPU(m.cpuMs)
			end
			tinsert(items, {
				label = "[Mod] " .. m.name,
				val   = m.estKB,
				text  = txt,
				color = { 0.44, 0.86, 0.58 },
			})
		end
		for i = 1, min(3, #info.savedVars) do
			local sv = info.savedVars[i]
			tinsert(items, {
				label = "[SV] " .. sv.name,
				val   = sv.estKB,
				text  = "~" .. NP.FormatMem(sv.estKB),
				color = { 0.96, 0.72, 0.28 },
			})
		end
	end

	tsort(items, function(a, b) return a.val > b.val end)
	local topVal = (items[1] and items[1].val > 0) and items[1].val or 1

	for i = 1, #ins.bars do
		local b = ins.bars[i]
		local it = items[i]
		if it then
			b.lbl:SetText(it.label)
			b.val:SetText(it.text)
			local frac = max(0.03, min(1.0, it.val / topVal))
			b.fill:SetWidth(max(4, floor(278 * frac)))
			b.fill:SetVertexColor(it.color[1], it.color[2], it.color[3], 0.85)
			b:Show()
		else
			b:Hide()
		end
	end

	if #items == 0 then
		ins.emptyBreakFS:Show()
		if not rec.loaded then
			ins.emptyBreakFS:SetText("AddOn is not currently loaded in memory.\nEnable and reload UI (or click Load Now for LoD) to inspect its live tree.")
		else
			ins.emptyBreakFS:SetText("Uses purely local Lua closures with no global subtables.\nClick 'Deep Scan' to re-check frames & SavedVariables.")
		end
	else
		ins.emptyBreakFS:Hide()
	end

	-- Notes & Frame/Dep summary
	local cleanNotes = NP.StripColors(rec.notes or "")
	if cleanNotes == "" then cleanNotes = "No description provided in .toc." end
	ins.notesFS:SetText(cleanNotes)

	local depParts = {}
	if rec.deps and #rec.deps > 0 then
		tinsert(depParts, "Deps: " .. table.concat(rec.deps, ", "))
	end
	if info and info.frameInfo and info.frameInfo.total > 0 then
		local fi = info.frameInfo
		tinsert(depParts, format("Frames: %d (%d vis, %d OnUpdate)", fi.total, fi.visible, fi.onUpdate))
	end
	ins.depFS:SetText(#depParts > 0 and table.concat(depParts, "  ·  ") or "Standalone AddOn")
end

RefreshAddonsTab = function(skipRebuild)
	if not NP.mainFrame or not NP.mainFrame:IsShown() then return end
	if not skipRebuild then
		RebuildFlatTree()
	end

	for id, c in pairs(UI.filterChips) do c:SetActive(id == UI.filter) end
	for id, c in pairs(UI.sortChips) do c:SetActive(id == UI.sortBy) end

	local rows = UI.treeRows
	local total = #rows
	local visibleCount = #UI.treeWidgets
	local cpuOn = NP:IsCPURunning()
	local cr, cg, cb = NP.GetClassRGB()
	local maxMem = UI.maxRootMem or 1

	-- Update Scrollbar Thumb
	if UI.treeThumb then
		local trackH = 388
		if total <= visibleCount then
			UI.treeThumb:Hide()
		else
			UI.treeThumb:Show()
			local thumbH = max(24, floor(trackH * (visibleCount / total)))
			local maxOff = max(1, total - visibleCount)
			local posY = floor((UI.treeOffset / maxOff) * (trackH - thumbH))
			UI.treeThumb:SetHeight(thumbH)
			UI.treeThumb:ClearAllPoints()
			UI.treeThumb:SetPoint("TOPRIGHT", -3, -24 - posY)
		end
	end

	for i = 1, visibleCount do
		local w = UI.treeWidgets[i]
		local d = rows[UI.treeOffset + i]
		w._data = d
		if not d then
			w:Hide()
		else
			w:Show()
			local indent = (d.depth or 0) * 16
			local isSel = (d.addonName == UI.selectedAddon) and (d.kind == "ROOT" or d.kind == "CHILD")
			if isSel then
				w._selEdge:SetVertexColor(cr, cg, cb, 0.95)
				w._selEdge:Show()
			else
				w._selEdge:Hide()
			end

			if d.kind == "ROOT" or d.kind == "CHILD" then
				local rec = d.rec
				w.tagFS:Hide()

				-- Expand toggle
				if d.canExpand then
					w.expBtn:Show()
					w.expBtn:ClearAllPoints()
					w.expBtn:SetPoint("LEFT", 5 + indent, 0)
					w.expBtn.fs:SetText(d.expanded and "-" or "+")
					w.expBtn.fs:SetTextColor(d.expanded and cr or 0.70, d.expanded and cg or 0.74, d.expanded and cb or 0.82)
					if w.expBtn._bg then
						if d.expanded then w.expBtn._bg:SetVertexColor(cr, cg, cb, 0.18) else w.expBtn._bg:SetVertexColor(1, 1, 1, 0.06) end
					end
				else
					w.expBtn:Hide()
				end

				-- Checkbox
				w.chkBtn:Show()
				w.chkBtn:ClearAllPoints()
				w.chkBtn:SetPoint("LEFT", 21 + indent, 0)
				if rec.enabled then
					w.chkBtn._bg:SetVertexColor(0.22, 0.76, 0.48, 0.30)
					w.chkBtn._in:SetVertexColor(0.32, 0.92, 0.58, 0.95)
					w.chkBtn._in:Show()
				else
					w.chkBtn._bg:SetVertexColor(1, 1, 1, 0.10)
					w.chkBtn._in:Hide()
				end

				-- Label with child count / LoD / Pending indicator
				local label = rec.cleanTitle or rec.name
				if d.kind == "ROOT" and d.root and #d.root.children > 0 then
					label = label .. format(" |cff64748b(%d)|r", #d.root.children)
				end
				if rec.lod and not rec.loaded then
					label = label .. " |cff38bdf8[LoD]|r"
				end
				if NP:IsAddonPendingChange(rec.name) then
					label = label .. " |cfffacc15*|r"
				end

				w.nameFS:ClearAllPoints()
				w.nameFS:SetPoint("LEFT", 40 + indent, 0)
				w.nameFS:SetWidth(max(80, 240 - indent))
				w.nameFS:SetText(label)
				if rec.loaded then
					w.nameFS:SetTextColor(0.94, 0.96, 1)
				elseif rec.enabled then
					w.nameFS:SetTextColor(0.70, 0.75, 0.84)
				else
					w.nameFS:SetTextColor(0.45, 0.48, 0.56)
				end

				-- Proportional RAM Heat Bar
				if d.mem and d.mem > 1 then
					local frac = min(1.0, d.mem / maxMem)
					local hr, hg, hb = NP.MemHeatColor(d.mem)
					w._bar:SetWidth(max(2, floor(460 * frac)))
					w._bar:SetVertexColor(hr, hg, hb, 0.085)
					w._bar:Show()
				else
					w._bar:Hide()
				end

				-- Columns: RAM | Δ/s | CPU
				if d.mem and d.mem > 0 then
					local hr, hg, hb = NP.MemHeatColor(d.mem)
					w.ramFS:SetText(NP.FormatMem(d.mem))
					w.ramFS:SetTextColor(hr, hg, hb)
				else
					w.ramFS:SetText("|cff4b5260--|r")
				end

				if d.delta and abs(d.delta) >= 0.05 then
					w.rateFS:SetText(NP.FormatRate(d.delta))
					if d.delta > 3 then
						w.rateFS:SetTextColor(0.96, 0.36, 0.40)
					elseif d.delta > 0.3 then
						w.rateFS:SetTextColor(0.96, 0.74, 0.28)
					else
						w.rateFS:SetTextColor(0.40, 0.86, 0.56)
					end
				else
					w.rateFS:SetText("|cff4b5260--|r")
				end

				if cpuOn and d.cpu and d.cpu > 0.01 then
					w.cpuFS:SetText(NP.FormatCPU(d.cpu))
					w.cpuFS:SetTextColor(0.86, 0.90, 0.96)
				else
					w.cpuFS:SetText("|cff4b5260--|r")
				end

			elseif d.kind == "SECTION" then
				w.chkBtn:Hide()
				w.tagFS:Hide()
				w._bar:Hide()

				w.expBtn:Show()
				w.expBtn:ClearAllPoints()
				w.expBtn:SetPoint("LEFT", 5 + indent, 0)
				w.expBtn.fs:SetText(d.expanded and "-" or "+")
				w.expBtn.fs:SetTextColor(0.68, 0.74, 0.84)
				if w.expBtn._bg then w.expBtn._bg:SetVertexColor(1, 1, 1, 0.05) end

				w.nameFS:ClearAllPoints()
				w.nameFS:SetPoint("LEFT", 22 + indent, 0)
				w.nameFS:SetWidth(max(100, 260 - indent))
				w.nameFS:SetText(d.label)
				w.nameFS:SetTextColor(0.60, 0.68, 0.80)

				w.ramFS:SetText((d.mem and d.mem > 0) and ("~" .. NP.FormatMem(d.mem)) or "")
				w.ramFS:SetTextColor(0.58, 0.64, 0.74)
				w.rateFS:SetText("")
				w.cpuFS:SetText((cpuOn and d.cpu and d.cpu > 0.01) and NP.FormatCPU(d.cpu) or "")
				w.cpuFS:SetTextColor(0.68, 0.74, 0.82)

			elseif d.kind == "PART" then
				w.expBtn:Hide()
				w.chkBtn:Hide()
				w._bar:Hide()

				local pk = d.partKind or "MOD"
				local tagColor = "|cff4ade80"
				local shortTag = "MOD"
				if pk == "SV" then
					tagColor = "|cfffacc15"; shortTag = "SV"
				elseif pk == "OU" then
					tagColor = "|cfff87171"; shortTag = "UPD"
				elseif pk == "FRM" then
					tagColor = "|cff38bdf8"; shortTag = "FRM"
				elseif pk == "Functions" then
					tagColor = "|cffc084fc"; shortTag = "FN"
				end

				w.tagFS:ClearAllPoints()
				w.tagFS:SetPoint("LEFT", 6 + indent, 0)
				w.tagFS:SetText(tagColor .. shortTag .. "|r")
				w.tagFS:Show()

				w.nameFS:ClearAllPoints()
				w.nameFS:SetPoint("LEFT", 36 + indent, 0)
				w.nameFS:SetWidth(max(80, 244 - indent))
				w.nameFS:SetText(d.label)
				w.nameFS:SetTextColor(0.82, 0.86, 0.92)

				if d.mem and d.mem > 0 then
					w.ramFS:SetText("~" .. NP.FormatMem(d.mem))
					w.ramFS:SetTextColor(0.72, 0.78, 0.86)
				else
					w.ramFS:SetText("")
				end

				w.rateFS:SetText(d.subInfo or "")
				w.rateFS:SetTextColor(0.48, 0.52, 0.60)

				if cpuOn and d.cpu and d.cpu > 0.01 then
					w.cpuFS:SetText(NP.FormatCPU(d.cpu))
					w.cpuFS:SetTextColor(0.96, 0.74, 0.30)
				else
					w.cpuFS:SetText("")
				end

			else -- INFO
				w.expBtn:Hide()
				w.chkBtn:Hide()
				w.tagFS:Hide()
				w._bar:Hide()
				w.nameFS:ClearAllPoints()
				w.nameFS:SetPoint("LEFT", 18 + indent, 0)
				w.nameFS:SetWidth(400)
				w.nameFS:SetText(d.label or "")
				w.nameFS:SetTextColor(0.46, 0.50, 0.58)
				w.ramFS:SetText("")
				w.rateFS:SetText("")
				w.cpuFS:SetText("")
			end
		end
	end

	RefreshInspector()
end

RefreshPerfTab = function(rescan)
	if not NP.mainFrame or not NP.mainFrame:IsShown() then return end
	for id, c in pairs(UI.perfChips) do c:SetActive(id == UI.perfMode) end

	local cpuOn = NP:IsCPURunning()
	if UI.perfMode == "LEAKS" then
		UI.perfHintFS:SetText("Sorted by live allocation rate (+KB/s) — click any addon to inspect")
	elseif NP:IsCPUPendingReload() then
		UI.perfHintFS:SetText("|cfffacc15Click Reload UI to activate CPU timing|r")
	elseif cpuOn then
		UI.perfHintFS:SetText("|cff4ade80CPU Profiler Active|r — exact ms timing live")
	else
		UI.perfHintFS:SetText("Enable CPU Profiler in Tools tab for exact ms timing")
	end

	if rescan or #UI.perfData == 0 then
		if UI.perfMode == "FRAMES" then
			UI.perfData = NP:ScanHotFrames()
		elseif UI.perfMode == "EVENTS" then
			UI.perfData = NP:ScanHotEvents()
		else
			local leaks = {}
			for i = 1, #NP.addonsByIndex do
				local rec = NP.addonsByIndex[i]
				if rec.loaded then tinsert(leaks, rec) end
			end
			tsort(leaks, function(a, b)
				if abs(a.deltaKBps - b.deltaKBps) > 0.01 then return a.deltaKBps > b.deltaKBps end
				return a.mem > b.mem
			end)
			UI.perfData = leaks
		end
	end

	-- Column headers
	if UI.perfMode == "FRAMES" then
		UI.perfCols[1]:SetText("FRAME NAME")
		UI.perfCols[2]:SetText("OWNER ADDON")
		UI.perfCols[3]:SetText("SCRIPT / STATE")
		UI.perfCols[4]:SetText("CALLS")
		UI.perfCols[5]:SetText("CPU TIME")
	elseif UI.perfMode == "EVENTS" then
		UI.perfCols[1]:SetText("WOW 3.3.5A EVENT")
		UI.perfCols[2]:SetText("ACTIVITY")
		UI.perfCols[3]:SetText("STATUS")
		UI.perfCols[4]:SetText("CALLS")
		UI.perfCols[5]:SetText("CPU TIME")
	else
		UI.perfCols[1]:SetText("ADDON")
		UI.perfCols[2]:SetText("ALLOCATION RATE")
		UI.perfCols[3]:SetText("PEAK RAM")
		UI.perfCols[4]:SetText("CURRENT RAM")
		UI.perfCols[5]:SetText("CPU")
	end

	local topMetric = 1
	if UI.perfMode == "LEAKS" then
		if UI.perfData[1] and UI.perfData[1].deltaKBps > 0 then topMetric = UI.perfData[1].deltaKBps end
	else
		if UI.perfData[1] and UI.perfData[1].cpuMs > 0 then topMetric = UI.perfData[1].cpuMs end
	end

	for i = 1, #UI.perfRows do
		local row = UI.perfRows[i]
		local d = UI.perfData[UI.perfOffset + i]
		row._targetAddon = nil
		if not d then
			row:Hide()
		else
			row:Show()
			if UI.perfMode == "FRAMES" then
				row._targetAddon = NP.addonsByName[d.owner] and d.owner or nil
				row.cols[1]:SetText(d.name)
				row.cols[1]:SetTextColor(0.92, 0.95, 1)
				row.cols[2]:SetText(d.owner)
				row.cols[2]:SetTextColor(0.62, 0.74, 0.92)
				local st = (d.onUpdate and "|cfff87171OnUpdate|r" or "|cff71717aIdle|r") .. " · " .. (d.visible and "|cff4ade80Vis|r" or "|cff525866Hid|r")
				row.cols[3]:SetText(st)
				row.cols[4]:SetText(cpuOn and tostring(d.calls or 0) or "--")
				row.cols[4]:SetTextColor(0.68, 0.72, 0.80)
				row.cols[5]:SetText(cpuOn and NP.FormatCPU(d.cpuMs) or "--")
				row.cols[5]:SetTextColor(0.96, 0.76, 0.30)
				if cpuOn and d.cpuMs > 0.01 then
					row._bar:SetWidth(max(2, floor(774 * min(1, d.cpuMs / topMetric))))
					row._bar:SetVertexColor(0.96, 0.44, 0.32, 0.10)
					row._bar:Show()
				else
					row._bar:Hide()
				end

			elseif UI.perfMode == "EVENTS" then
				row.cols[1]:SetText(d.event)
				row.cols[1]:SetTextColor(0.92, 0.95, 1)
				row.cols[2]:SetText(d.calls > 0 and (d.calls .. " dispatches") or (cpuOn and "Idle" or "CPU Profiler OFF"))
				row.cols[2]:SetTextColor(0.56, 0.60, 0.68)
				row.cols[3]:SetText(d.cpuMs >= 50 and "|cfff87171Hot|r" or (d.cpuMs >= 5 and "|cfffacc15Warm|r" or "|cff4ade80Calm|r"))
				row.cols[4]:SetText(cpuOn and tostring(d.calls or 0) or "--")
				row.cols[4]:SetTextColor(0.68, 0.72, 0.80)
				row.cols[5]:SetText(cpuOn and NP.FormatCPU(d.cpuMs) or "--")
				row.cols[5]:SetTextColor(0.96, 0.76, 0.30)
				if cpuOn and d.cpuMs > 0.01 then
					row._bar:SetWidth(max(2, floor(774 * min(1, d.cpuMs / topMetric))))
					row._bar:SetVertexColor(0.30, 0.76, 0.98, 0.11)
					row._bar:Show()
				else
					row._bar:Hide()
				end

			else -- LEAKS
				row._targetAddon = d.name
				row.cols[1]:SetText(d.cleanTitle or d.name)
				row.cols[1]:SetTextColor(0.94, 0.96, 1)
				row.cols[2]:SetText(NP.FormatRate(d.deltaKBps))
				if d.deltaKBps > 3 then
					row.cols[2]:SetTextColor(0.96, 0.36, 0.40)
				elseif d.deltaKBps > 0.3 then
					row.cols[2]:SetTextColor(0.96, 0.74, 0.28)
				else
					row.cols[2]:SetTextColor(0.42, 0.88, 0.58)
				end
				row.cols[3]:SetText(NP.FormatMem(d.peakMem))
				row.cols[3]:SetTextColor(0.66, 0.70, 0.78)
				local hr, hg, hb = NP.MemHeatColor(d.mem)
				row.cols[4]:SetText(NP.FormatMem(d.mem))
				row.cols[4]:SetTextColor(hr, hg, hb)
				row.cols[5]:SetText(cpuOn and NP.FormatCPU(d.cpu) or "--")
				row.cols[5]:SetTextColor(0.84, 0.88, 0.94)
				if d.deltaKBps > 0.1 then
					row._bar:SetWidth(max(2, floor(774 * min(1, d.deltaKBps / topMetric))))
					row._bar:SetVertexColor(0.96, 0.40, 0.36, 0.10)
					row._bar:Show()
				else
					row._bar:Hide()
				end
			end
		end
	end
end

RefreshSetsTab = function()
	if not NP.mainFrame or not NP.mainFrame:IsShown() then return end
	local db = NP.GetDB()
	local names = {}
	for k in pairs(db.sets) do tinsert(names, k) end
	tsort(names, function(a, b) return lower(a) < lower(b) end)
	UI.setsList = names

	if #names == 0 then UI.setsEmptyFS:Show() else UI.setsEmptyFS:Hide() end

	for i = 1, #UI.setRows do
		local r = UI.setRows[i]
		local nm = names[UI.setsOffset + i]
		r._setName = nm
		if nm and db.sets[nm] then
			local info = db.sets[nm]
			r.nameFS:SetText(nm)
			r.metaFS:SetText(format("%d addons enabled  ·  saved %s", info.count or 0, info.saved or ""))
			r:Show()
		else
			r:Hide()
		end
	end
end

RefreshToolsTab = function()
	if not NP.mainFrame or not NP.mainFrame:IsShown() then return end
	local db = NP.GetDB()
	UI.optCPU:SetOn(NP:IsCPUEnabled())
	for val, btn in pairs(UI.optRateBtns) do
		btn:SetActive((db.refreshRate or 2) == val)
	end
	UI.optGroup:SetOn(db.groupFamilies)
	UI.optBlizz:SetOn(db.hideBlizzardGroup)
	UI.optProtect:SetOn(db.protectCore)
	UI.optEsc:SetOn(db.showEscButton)
	UI.optErrors:SetOn(GetCVar and GetCVar("scriptErrors") == "1" or false)
end

RefreshAll = function()
	if not NP.mainFrame or not NP.mainFrame:IsShown() then return end
	RefreshHeader()
	if UI.activeTab == "ADDONS" then
		RefreshAddonsTab()
	elseif UI.activeTab == "PERF" then
		RefreshPerfTab(false)
	elseif UI.activeTab == "SETS" then
		RefreshSetsTab()
	elseif UI.activeTab == "TOOLS" then
		RefreshToolsTab()
	end
end

-- Public UI API -----------------------------------------------------

function NP:SelectTab(tabId)
	UI.activeTab = tabId
	if not NP.mainFrame then return end
	for id, pane in pairs(UI.panes) do
		if id == tabId then pane:Show() else pane:Hide() end
	end
	if tabId == "PERF" then
		RefreshHeader()
		RefreshPerfTab(true)
	else
		RefreshAll()
	end
end

function NP:RefreshUI()
	RefreshAll()
end

function NP:ToggleUI()
	local f = BuildMainFrame()
	if f:IsShown() then
		f:Hide()
	else
		NP:SampleAll()
		f:Show()
		f:Raise()
		NP:SelectTab(UI.activeTab)
	end
end
