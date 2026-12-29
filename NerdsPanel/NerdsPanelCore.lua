--[[--------------------------------------------------------------------------
	NerdsPanel — Obsidian AddOn Control Panel & Deep Tree Usage Profiler
	WotLK 3.3.5a (Interface 30300, Lua 5.1) • Council of Nerds

	Core Engine:
	  • Live AddOn Memory (KB/MB), Peak RAM, Leak Rate (Δ KB/s), & CPU (ms)
	  • Hierarchical AddOn Family Tree (Dependencies + Prefix Auto-Grouping)
	  • Deep Internal Tree Inspector:
	      1) Sub-AddOns (child TOCs)
	      2) Internal Modules & Parts (AceAddon-3.0, ElvUI, QuestieLoader,
	         DBM.Mods, Details, & global addon tables) w/ cycle-safe Lua
	         table footprint estimation + GetFunctionCPUUsage per module
	      3) SavedVariables footprint breakdown (TOC metadata + AceDB + globals)
	      4) Frames & active OnUpdate scripts via EnumerateFrames + Frame CPU
	  • Hot Frames, Hot Events (48 WoW 3.3.5a events), & Leak Watch scanners
	  • AddOn Sets Manager, ESC GameMenu button, & NerdsDock-ready Pill
--------------------------------------------------------------------------]]

local NP = {}
_G.NerdsPanel = NP

local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs
local format, lower, upper, find, sub, gsub = string.format, string.lower, string.upper, string.find, string.sub, string.gsub
local tinsert, tremove, tsort, tconcat = table.insert, table.remove, table.sort, table.concat
local pairs, ipairs, next, type, tostring, tonumber, pcall = pairs, ipairs, next, type, tostring, tonumber, pcall

NP.VERSION = "1.0.0"

-- Shared Obsidian HUD Theme Helpers ---------------------------------

local function PickHUDFont()
	if _G.ElvUI then
		local E = _G.ElvUI[1]
		if E and E.media and E.media.normFont then return E.media.normFont end
	end
	if UIParent and UIParent.CreateFontString then
		local probe = UIParent:CreateFontString(nil, "OVERLAY")
		if probe and probe:SetFont("Interface\\AddOns\\ElvUI\\Media\\Fonts\\PTSansNarrow.ttf", 11, "") then
			probe:Hide()
			return "Interface\\AddOns\\ElvUI\\Media\\Fonts\\PTSansNarrow.ttf"
		end
		if probe then probe:Hide() end
	end
	return "Fonts\\ARIALN.TTF"
end

NP.FONT_PATH = PickHUDFont()
NP.WHITE_TEX = "Interface\\Buttons\\WHITE8X8"
NP.BACKDROP_1PX = {
	bgFile   = NP.WHITE_TEX,
	edgeFile = NP.WHITE_TEX,
	tile     = false,
	edgeSize = 1,
	insets   = { left = 0, right = 0, top = 0, bottom = 0 },
}

function NP.GetClassRGB()
	local cf
	if UnitClass then
		local _, c = UnitClass("player")
		cf = c
	end
	if cf == "PRIEST" then
		if GetTalentTabInfo then
			local _, _, p1 = GetTalentTabInfo(1)
			local _, _, p2 = GetTalentTabInfo(2)
			local _, _, p3 = GetTalentTabInfo(3)
			if (p3 or 0) > (p1 or 0) and (p3 or 0) > (p2 or 0) then
				return 0.68, 0.42, 0.98
			end
		end
		return 0.96, 0.76, 0.26
	end
	local cc = cf and RAID_CLASS_COLORS and RAID_CLASS_COLORS[cf]
	if cc then return cc.r, cc.g, cc.b end
	return 0.28, 0.74, 0.98
end

function NP.GetClassHex()
	local r, g, b = NP.GetClassRGB()
	return format("|cff%02x%02x%02x", floor(r * 255 + 0.5), floor(g * 255 + 0.5), floor(b * 255 + 0.5))
end

function NP.StripColors(s)
	if not s then return "" end
	s = gsub(s, "|c%x%x%x%x%x%x%x%x", "")
	s = gsub(s, "|r", "")
	s = gsub(s, "|T.-|t", "")
	s = gsub(s, "^%s+", "")
	s = gsub(s, "%s+$", "")
	return s
end

function NP.FormatMem(kb)
	kb = tonumber(kb) or 0
	if kb >= 1024 then
		return format("%.2f MB", kb / 1024)
	elseif kb >= 10 then
		return format("%.0f KB", kb)
	elseif kb > 0 then
		return format("%.1f KB", kb)
	else
		return "0 KB"
	end
end

function NP.FormatMemShort(kb)
	kb = tonumber(kb) or 0
	if kb >= 102400 then
		return format("%.0fM", kb / 1024)
	elseif kb >= 1024 then
		return format("%.1fM", kb / 1024)
	elseif kb >= 1 then
		return format("%.0fK", kb)
	else
		return "0K"
	end
end

function NP.FormatRate(kbps)
	kbps = tonumber(kbps) or 0
	if abs(kbps) < 0.05 then return "0.0/s" end
	if kbps > 0 then
		return format("+%.1f/s", kbps)
	else
		return format("%.1f/s", kbps)
	end
end

function NP.FormatCPU(ms)
	ms = tonumber(ms) or 0
	if ms >= 1000 then
		return format("%.2fs", ms / 1000)
	elseif ms >= 10 then
		return format("%.1fms", ms)
	elseif ms > 0.01 then
		return format("%.2fms", ms)
	else
		return "0ms"
	end
end

function NP.MemHeatColor(kb)
	if kb >= 15360 then return 0.96, 0.34, 0.38 end -- >=15 MB: Crimson
	if kb >= 5120  then return 0.96, 0.66, 0.24 end -- >=5 MB: Amber
	if kb >= 1024  then return 0.30, 0.78, 0.98 end -- >=1 MB: Sky
	return 0.34, 0.84, 0.56                          -- <1 MB: Emerald
end

function NP.Print(msg)
	if DEFAULT_CHAT_FRAME then
		DEFAULT_CHAT_FRAME:AddMessage(NP.GetClassHex() .. "[NerdsPanel]|r " .. tostring(msg))
	end
end

-- SavedVariables ----------------------------------------------------

function NP.GetDB()
	if type(NerdsPanelDB) ~= "table" then NerdsPanelDB = {} end
	local db = NerdsPanelDB
	if db.refreshRate == nil then db.refreshRate = 2 end
	if db.protectCore == nil then db.protectCore = true end
	if db.showEscButton == nil then db.showEscButton = true end
	if db.groupFamilies == nil then db.groupFamilies = true end
	if db.hideBlizzardGroup == nil then db.hideBlizzardGroup = false end
	if type(db.sets) ~= "table" then db.sets = {} end
	if type(db.pos) ~= "table" then db.pos = nil end
	return db
end

-- State Containers --------------------------------------------------

NP.addonsByIndex = {}  -- [i] = record
NP.addonsByName  = {}  -- [name] = record
NP.families      = {}  -- array of root tree nodes
NP.initialState  = {}  -- [name] = bool (captured at login)
NP.inspectCache  = {}  -- [name] = { time, modules, savedVars, frames, totalEstKB, ... }
NP.frameIndex    = {}  -- [addonName] = { total, visible, onUpdate, cpuMs, frames = {} }
NP.frameIndexAt  = 0
NP.stats = {
	totalAddonMem  = 0,
	totalDeltaKBps = 0,
	totalAddonCPU  = 0,
	luaHeapKB      = 0,
	fps            = 0,
	loadedCount    = 0,
	enabledCount   = 0,
	totalCount     = 0,
	lastSampleTime = 0,
}

-- Known Multi-Module & Global Mappings for Deep Inspection ----------

local FAMILY_PREFIXES = {
	{ prefix = "DBM-",        parent = "DBM-Core" },
	{ prefix = "ElvUI_",      parent = "ElvUI" },
	{ prefix = "ElvUI-",      parent = "ElvUI" },
	{ prefix = "Details_",    parent = "Details" },
	{ prefix = "AtlasLoot_",  parent = "AtlasLoot" },
	{ prefix = "XLoot_",      parent = "XLoot" },
	{ prefix = "BigWigs_",    parent = "BigWigs" },
	{ prefix = "Skada",       parent = "Skada" },
	{ prefix = "WeakAuras",   parent = "WeakAuras" },
	{ prefix = "OmniCC_",     parent = "OmniCC" },
	{ prefix = "Bagnon_",     parent = "Bagnon" },
	{ prefix = "GatherMate_", parent = "GatherMate" },
	{ prefix = "Auctioneer",  parent = "Auc-Advanced" },
	{ prefix = "Auc-",        parent = "Auc-Advanced" },
	{ prefix = "Carbonite",   parent = "Carbonite" },
	{ prefix = "Grid",        parent = "Grid" },
	{ prefix = "Quartz_",     parent = "Quartz" },
	{ prefix = "TellMeWhen_", parent = "TellMeWhen" },
	{ prefix = "TomTom_",     parent = "TomTom" },
}

local SPECIAL_SAVEDVARS = {
	ElvUI       = { "ElvDB", "ElvPrivateDB", "ElvCharacterDB" },
	Pathfinder  = { "PathfinderHubDB", "QuestieConfig", "TomTomDB", "TomTomPC", "LeaMapsDB", "PathfinderOreDB" },
	["DBM-Core"] = { "DBM_SavedOptions", "DBM_AllSavedOptions", "DBT_PersistentOptions", "DBM_MinimapIcon" },
	Details     = { "_detalhes_global", "_detalhes_database" },
	NerdsDock   = { "NerdsDockDB" },
	NerdsPanel  = { "NerdsPanelDB" },
	WGAlarm     = { "WGAlarmDB" },
	RaidRadar   = { "RaidRadarDB" },
	RaidLockout = { "RaidLockoutDB" },
	RaidReplay  = { "RaidReplayDB" },
	ItemSense   = { "ItemSenseDB" },
	LivePing    = { "LivePingDB" },
	Auctionator = { "AUCTIONATOR_SAVEDVARS", "AUCTIONATOR_PRICE_DATABASE", "AUCTIONATOR_SHOPPING_LISTS" },
}

local SPECIAL_FRAME_PREFIXES = {
	ElvUI        = { "ElvUI", "ElvUF_", "ElvNP_", "ElvAB_" },
	Pathfinder   = { "Pathfinder", "Questie", "TomTom", "LeaMaps" },
	["DBM-Core"] = { "DBM", "DBT_" },
	Details      = { "Details", "DetailsBaseFrame", "DetailsRow" },
	NerdsDock    = { "NerdsDock" },
	NerdsPanel   = { "NerdsPanel" },
	RaidRadar    = { "RaidRadar" },
	RaidLockout  = { "RaidLockout" },
	RaidReplay   = { "RaidReplay" },
	WGAlarm      = { "WGAlarm" },
	ItemSense    = { "ItemSense" },
	LivePing     = { "LivePing" },
	Auctionator  = { "Atr_", "Auctionator" },
	AtlasLoot    = { "AtlasLoot" },
	XLoot        = { "XLoot" },
}

-- 48 Core WotLK 3.3.5a Events for Hot Event Profiling ---------------

local PROFILED_EVENTS = {
	"COMBAT_LOG_EVENT_UNFILTERED",
	"UNIT_AURA",
	"UNIT_HEALTH",
	"UNIT_MANA",
	"UNIT_RAGE",
	"UNIT_ENERGY",
	"UNIT_RUNIC_POWER",
	"UNIT_COMBAT",
	"UNIT_SPELLCAST_START",
	"UNIT_SPELLCAST_STOP",
	"UNIT_SPELLCAST_SUCCEEDED",
	"UNIT_SPELLCAST_CHANNEL_START",
	"UNIT_TARGET",
	"UNIT_THREAT_LIST_UPDATE",
	"UNIT_THREAT_SITUATION_UPDATE",
	"UNIT_INVENTORY_CHANGED",
	"PLAYER_TARGET_CHANGED",
	"PLAYER_FOCUS_CHANGED",
	"PLAYER_AURAS_CHANGED",
	"PLAYER_REGEN_DISABLED",
	"PLAYER_REGEN_ENABLED",
	"PLAYER_ENTERING_WORLD",
	"PLAYER_EQUIPMENT_CHANGED",
	"UPDATE_MOUSEOVER_UNIT",
	"ACTIONBAR_UPDATE_COOLDOWN",
	"ACTIONBAR_UPDATE_STATE",
	"ACTIONBAR_UPDATE_USABLE",
	"SPELL_UPDATE_COOLDOWN",
	"SPELL_UPDATE_USABLE",
	"BAG_UPDATE",
	"ITEM_LOCK_CHANGED",
	"CHAT_MSG_ADDON",
	"CHAT_MSG_RAID",
	"CHAT_MSG_PARTY",
	"CHAT_MSG_GUILD",
	"CHAT_MSG_CHANNEL",
	"CHAT_MSG_WHISPER",
	"CHAT_MSG_SYSTEM",
	"RAID_ROSTER_UPDATE",
	"PARTY_MEMBERS_CHANGED",
	"QUEST_LOG_UPDATE",
	"WORLD_MAP_UPDATE",
	"MINIMAP_UPDATE_TRACKING",
	"ZONE_CHANGED_NEW_AREA",
	"MODIFIER_STATE_CHANGED",
	"CURSOR_UPDATE",
	"LOOT_OPENED",
	"MERCHANT_SHOW",
}

-- Core Profiler API -------------------------------------------------

NP.bootCPUEnabled = false

function NP:IsCPUEnabled()
	if not GetCVar then return false end
	return GetCVar("scriptProfile") == "1"
end

function NP:IsCPURunning()
	return NP.bootCPUEnabled and NP:IsCPUEnabled()
end

function NP:IsCPUPendingReload()
	return NP:IsCPUEnabled() ~= NP.bootCPUEnabled
end

function NP:SetCPUEnabled(on)
	if not SetCVar then return end
	SetCVar("scriptProfile", on and "1" or "0")
	NP.Print("CPU Profiler (scriptProfile) set to " .. (on and "|cff4ade80ON|r" or "|cfff87171OFF|r") .. ". Click |cff38bdf8Reload UI|r to apply.")
end

function NP:IsProtectedAddon(name)
	local db = NP.GetDB()
	if not db.protectCore then return false end
	return (name == "NerdsPanel" or name == "NerdsDock")
end

function NP:CaptureInitialState()
	local n = GetNumAddOns and GetNumAddOns() or 0
	for i = 1, n do
		local name, _, _, enabled = GetAddOnInfo(i)
		if name then
			NP.initialState[name] = (enabled and true or false)
		end
	end
end

function NP:GetPendingChangesCount()
	local changed = 0
	local n = GetNumAddOns and GetNumAddOns() or 0
	for i = 1, n do
		local name, _, _, enabled = GetAddOnInfo(i)
		if name and NP.initialState[name] ~= nil then
			local cur = enabled and true or false
			if cur ~= NP.initialState[name] then
				changed = changed + 1
			end
		end
	end
	return changed
end

function NP:IsAddonPendingChange(name)
	local rec = NP.addonsByName[name]
	if not rec or NP.initialState[name] == nil then return false end
	return (rec.enabled ~= NP.initialState[name])
end

function NP:SampleAll()
	if not GetNumAddOns then return end
	local now = GetTime and GetTime() or 0
	local dt = (NP.stats.lastSampleTime > 0) and (now - NP.stats.lastSampleTime) or 0
	local cpuOn = NP:IsCPURunning()

	if UpdateAddOnMemoryUsage then UpdateAddOnMemoryUsage() end
	if cpuOn and UpdateAddOnCPUUsage then UpdateAddOnCPUUsage() end

	local n = GetNumAddOns()
	local totalMem, totalDelta, totalCPU = 0, 0, 0
	local loadedCnt, enabledCnt = 0, 0

	for i = 1, n do
		local name, title, notes, enabled, loadable, reason, security = GetAddOnInfo(i)
		if name then
			local isLoaded = (IsAddOnLoaded and IsAddOnLoaded(i)) and true or false
			local isLod    = (IsAddOnLoadOnDemand and IsAddOnLoadOnDemand(i)) and true or false
			local isEn     = enabled and true or false
			local mem      = isLoaded and (GetAddOnMemoryUsage and GetAddOnMemoryUsage(i) or 0) or 0
			local cpu      = (isLoaded and cpuOn and GetAddOnCPUUsage) and (GetAddOnCPUUsage(i) or 0) or 0

			local rec = NP.addonsByName[name]
			if not rec then
				local ver = GetAddOnMetadata and GetAddOnMetadata(i, "Version") or ""
				local auth = GetAddOnMetadata and GetAddOnMetadata(i, "Author") or ""
				local deps = {}
				if GetAddOnDependencies then
					local d1, d2, d3, d4, d5, d6 = GetAddOnDependencies(i)
					local rawDeps = { d1, d2, d3, d4, d5, d6 }
					for k = 1, #rawDeps do
						if rawDeps[k] and rawDeps[k] ~= "" then
							tinsert(deps, rawDeps[k])
						end
					end
				end
				rec = {
					index      = i,
					name       = name,
					title      = title or name,
					cleanTitle = NP.StripColors(title or name),
					notes      = notes or "",
					version    = ver or "",
					author     = auth or "",
					deps       = deps,
					security   = security or "",
					mem        = mem,
					prevMem    = mem,
					peakMem    = mem,
					deltaKBps  = 0,
					cpu        = cpu,
					prevCPU    = cpu,
					deltaCPU   = 0,
				}
				NP.addonsByName[name] = rec
			else
				rec.index = i
				if dt >= 0.25 and isLoaded then
					local rawRate = (mem - (rec.prevMem or mem)) / dt
					-- Smooth exponentially so transient GC jitter settles cleanly
					rec.deltaKBps = (rec.deltaKBps or 0) * 0.45 + rawRate * 0.55
					if abs(rec.deltaKBps) < 0.02 then rec.deltaKBps = 0 end
					if cpuOn then
						local rawCpuRate = max(0, (cpu - (rec.prevCPU or cpu)) / dt)
						rec.deltaCPU = (rec.deltaCPU or 0) * 0.45 + rawCpuRate * 0.55
					else
						rec.deltaCPU = 0
					end
				elseif not isLoaded then
					rec.deltaKBps = 0
					rec.deltaCPU = 0
				end
				rec.prevMem = mem
				rec.prevCPU = cpu
				rec.mem     = mem
				rec.cpu     = cpu
				if mem > (rec.peakMem or 0) then rec.peakMem = mem end
			end

			rec.enabled  = isEn
			rec.loaded   = isLoaded
			rec.lod      = isLod
			rec.loadable = loadable and true or false
			rec.reason   = reason

			if isLoaded then
				loadedCnt = loadedCnt + 1
				totalMem = totalMem + mem
				totalCPU = totalCPU + cpu
				if rec.deltaKBps > 0 then
					totalDelta = totalDelta + rec.deltaKBps
				end
			end
			if isEn then enabledCnt = enabledCnt + 1 end
			NP.addonsByIndex[i] = rec
		end
	end

	-- Trim stale indices if addon count ever shrunk
	for k = n + 1, #NP.addonsByIndex do
		NP.addonsByIndex[k] = nil
	end

	NP.stats.totalAddonMem  = totalMem
	NP.stats.totalDeltaKBps = totalDelta
	NP.stats.totalAddonCPU  = totalCPU
	NP.stats.luaHeapKB      = collectgarbage("count") or 0
	NP.stats.fps            = GetFramerate and GetFramerate() or 0
	NP.stats.loadedCount    = loadedCnt
	NP.stats.enabledCount   = enabledCnt
	NP.stats.totalCount     = n
	NP.stats.lastSampleTime = now

	NP:BuildAddonTrees()
end

function NP:ResetPeaks()
	for _, rec in pairs(NP.addonsByName) do
		rec.peakMem = rec.mem or 0
		rec.deltaKBps = 0
		rec.deltaCPU = 0
	end
	if NP:IsCPUEnabled() and ResetCPUUsage then
		ResetCPUUsage()
		for _, rec in pairs(NP.addonsByName) do
			rec.cpu = 0
			rec.prevCPU = 0
		end
	end
end

function NP:RunGC()
	local before = collectgarbage("count") or 0
	collectgarbage("collect")
	local after = collectgarbage("count") or 0
	local freed = max(0, before - after)
	NP:SampleAll()
	NP.Print(format("Garbage collection freed |cff4ade80%s|r (Lua heap now %s).", NP.FormatMem(freed), NP.FormatMem(after)))
	return freed
end

-- Hierarchical Family Tree Builder ----------------------------------

local function DetectParentName(rec)
	local name = rec.name
	-- 1) Blizzard LoD modules grouped cleanly under virtual "Blizzard UI"
	if sub(name, 1, 9) == "Blizzard_" then
		return "__BLIZZARD_UI__"
	end

	-- 2) Explicit prefix rules (DBM-*, ElvUI_*, Details_*, AtlasLoot_*, etc.)
	for i = 1, #FAMILY_PREFIXES do
		local rule = FAMILY_PREFIXES[i]
		if name ~= rule.parent and sub(name, 1, #rule.prefix) == rule.prefix then
			if NP.addonsByName[rule.parent] then
				return rule.parent
			end
		end
	end

	-- 3) Explicit TOC Dependencies (pick first installed non-self dependency)
	if rec.deps and #rec.deps > 0 then
		for i = 1, #rec.deps do
			local dep = rec.deps[i]
			if dep ~= name and NP.addonsByName[dep] and sub(dep, 1, 9) ~= "Blizzard_" then
				return dep
			end
		end
	end

	-- 4) Generic separator prefix heuristic (e.g. Foo_Bar or Foo-Bar if Foo exists)
	local base = name:match("^([^_%-]+)[_%-]")
	if base and base ~= name and #base >= 3 and NP.addonsByName[base] then
		return base
	end

	return nil
end

function NP:BuildAddonTrees()
	local db = NP.GetDB()
	local childrenMap = {} -- [parentName] = { childRec, ... }
	local parentOf    = {} -- [childName] = parentName
	local blizzKids   = {}

	if db.groupFamilies then
		for i = 1, #NP.addonsByIndex do
			local rec = NP.addonsByIndex[i]
			local p = DetectParentName(rec)
			if p == "__BLIZZARD_UI__" then
				tinsert(blizzKids, rec)
				parentOf[rec.name] = "__BLIZZARD_UI__"
			elseif p then
				-- Avoid cycles (A -> B -> A)
				if parentOf[p] ~= rec.name then
					parentOf[rec.name] = p
					if not childrenMap[p] then childrenMap[p] = {} end
					tinsert(childrenMap[p], rec)
				end
			end
		end
	end

	local roots = {}
	for i = 1, #NP.addonsByIndex do
		local rec = NP.addonsByIndex[i]
		if not parentOf[rec.name] then
			local kids = childrenMap[rec.name] or {}
			local famMem   = rec.mem or 0
			local famPeak  = rec.peakMem or 0
			local famDelta = rec.deltaKBps or 0
			local famCPU   = rec.cpu or 0
			local loadedK  = 0
			local enabledK = 0
			for k = 1, #kids do
				local c = kids[k]
				famMem   = famMem + (c.mem or 0)
				famPeak  = famPeak + (c.peakMem or 0)
				famDelta = famDelta + (c.deltaKBps or 0)
				famCPU   = famCPU + (c.cpu or 0)
				if c.loaded then loadedK = loadedK + 1 end
				if c.enabled then enabledK = enabledK + 1 end
			end
			tinsert(roots, {
				id           = rec.name,
				isVirtual    = false,
				rec          = rec,
				children     = kids,
				familyMem    = famMem,
				familyPeak   = famPeak,
				familyDelta  = famDelta,
				familyCPU    = famCPU,
				loadedKids   = loadedK,
				enabledKids  = enabledK,
			})
		end
	end

	if #blizzKids > 0 and not db.hideBlizzardGroup then
		local famMem, famPeak, famDelta, famCPU, loadedK, enabledK = 0, 0, 0, 0, 0, 0
		for k = 1, #blizzKids do
			local c = blizzKids[k]
			famMem   = famMem + (c.mem or 0)
			famPeak  = famPeak + (c.peakMem or 0)
			famDelta = famDelta + (c.deltaKBps or 0)
			famCPU   = famCPU + (c.cpu or 0)
			if c.loaded then loadedK = loadedK + 1 end
			if c.enabled then enabledK = enabledK + 1 end
		end
		tinsert(roots, {
			id          = "__BLIZZARD_UI__",
			isVirtual   = true,
			rec         = {
				name       = "__BLIZZARD_UI__",
				title      = "Blizzard UI Modules",
				cleanTitle = "Blizzard UI Modules",
				notes      = "Built-in Blizzard Load-on-Demand UI modules (Auction, GuildBank, Macros, Talent, etc.).",
				version    = "3.3.5a",
				author     = "Blizzard Entertainment",
				enabled    = true,
				loaded     = loadedK > 0,
				lod        = true,
				mem        = 0,
				peakMem    = 0,
				deltaKBps  = 0,
				cpu        = 0,
				deps       = {},
			},
			children    = blizzKids,
			familyMem   = famMem,
			familyPeak  = famPeak,
			familyDelta = famDelta,
			familyCPU   = famCPU,
			loadedKids  = loadedK,
			enabledKids = enabledK,
		})
	end

	NP.families = roots
	return roots
end

-- Cycle-Safe Lua 5.1 Table Footprint Estimator ----------------------

local MAX_WALK_NODES = 12000
local MAX_WALK_DEPTH = 8
local scratchVisited = {}
local scratchStackT  = {}
local scratchStackD  = {}

local function WipeTable(t)
	if wipe then
		wipe(t)
	else
		for k in pairs(t) do t[k] = nil end
	end
end

-- Returns estimated bytes, keyCount, tableCount, funcCount, cpuMs, cpuCalls, capped
function NP.EstimateTableFootprint(rootTbl, maxNodes, maxDepth, measureCPU)
	if type(rootTbl) ~= "table" then
		return 0, 0, 0, 0, 0, 0, false
	end
	maxNodes = maxNodes or MAX_WALK_NODES
	maxDepth = maxDepth or MAX_WALK_DEPTH
	local cpuOn = measureCPU and NP:IsCPURunning() and GetFunctionCPUUsage ~= nil

	WipeTable(scratchVisited)
	WipeTable(scratchStackT)
	WipeTable(scratchStackD)
	local visited = scratchVisited
	local stackT  = scratchStackT
	local stackD  = scratchStackD
	local bytes, keys, tables, funcs = 0, 0, 0, 0
	local cpuMs, cpuCalls = 0, 0
	local nodes = 0
	local capped = false

	-- Iterative explicit stack to avoid Lua C-stack overflow on deep tables
	stackT[1] = rootTbl
	stackD[1] = 1
	local top = 1
	visited[rootTbl] = true

	while top > 0 do
		local tbl = stackT[top]
		local dep = stackD[top]
		stackT[top] = nil
		stackD[top] = nil
		top = top - 1

		tables = tables + 1
		bytes = bytes + 56 -- Lua 5.1 Table struct header

		-- Skip Blizzard widget proxy tables (frames with [0] userdata) from recursive descent
		-- so we don't accidentally walk UIParent / WorldFrame graphs!
		if type(rawget(tbl, 0)) == "userdata" then
			bytes = bytes + 64
		else
			local ok, k, v = pcall(next, tbl, nil)
			while ok and k ~= nil do
				nodes = nodes + 1
				if nodes > maxNodes then
					capped = true
					break
				end
				keys = keys + 1

				-- Key storage cost
				local kt = type(k)
				if kt == "number" then
					bytes = bytes + 16
				elseif kt == "string" then
					bytes = bytes + 40 + 24 + #k
				else
					bytes = bytes + 40
				end

				-- Value storage cost
				local vt = type(v)
				if vt == "string" then
					bytes = bytes + 24 + #v
				elseif vt == "function" then
					funcs = funcs + 1
					bytes = bytes + 32
					if cpuOn then
						local okc, ms, cnt = pcall(GetFunctionCPUUsage, v, false)
						if okc and ms then
							cpuMs = cpuMs + ms
							cpuCalls = cpuCalls + (cnt or 0)
						end
					end
				elseif vt == "table" then
					if not visited[v] and v ~= _G then
						visited[v] = true
						if dep < maxDepth and type(rawget(v, 0)) ~= "userdata" then
							top = top + 1
							stackT[top] = v
							stackD[top] = dep + 1
						else
							bytes = bytes + 64
						end
					end
				elseif vt == "userdata" then
					bytes = bytes + 48
				end

				ok, k, v = pcall(next, tbl, k)
			end
		end
		if capped then break end
	end

	return bytes, keys, tables, funcs, cpuMs, cpuCalls, capped
end

-- Frame Ownership & Hot Frames Scanner ------------------------------

local function GuessFrameOwner(frameName)
	if not frameName or frameName == "" then return nil end

	-- 1) Explicit prefix rules first
	for addonName, prefixes in pairs(SPECIAL_FRAME_PREFIXES) do
		if NP.addonsByName[addonName] then
			for i = 1, #prefixes do
				local pre = prefixes[i]
				if sub(frameName, 1, #pre) == pre then
					return addonName
				end
			end
		end
	end

	-- 2) Direct prefix match against loaded addon names
	local lowFrame = lower(frameName)
	for i = 1, #NP.addonsByIndex do
		local rec = NP.addonsByIndex[i]
		if rec.loaded and #rec.name >= 4 then
			local lowName = lower(rec.name)
			if sub(lowFrame, 1, #lowName) == lowName then
				return rec.name
			end
		end
	end

	return nil
end

function NP:RebuildFrameIndex(force)
	local now = GetTime and GetTime() or 0
	if not force and (now - NP.frameIndexAt) < 45.0 and next(NP.frameIndex) ~= nil then
		return NP.frameIndex
	end

	local idx = {}
	local cpuOn = NP:IsCPURunning() and GetFrameCPUUsage ~= nil
	local f = EnumerateFrames and EnumerateFrames() or nil
	local guard = 0

	while f and guard < 25000 do
		guard = guard + 1
		local okName, fname = pcall(f.GetName, f)
		if okName and fname and fname ~= "" then
			local owner = GuessFrameOwner(fname)
			if owner then
				local bucket = idx[owner]
				if not bucket then
					bucket = { total = 0, visible = 0, onUpdate = 0, cpuMs = 0, frames = {} }
					idx[owner] = bucket
				end
				bucket.total = bucket.total + 1
				local okVis, vis = pcall(f.IsVisible, f)
				if okVis and vis then bucket.visible = bucket.visible + 1 end

				local okScr, hasOU = pcall(f.GetScript, f, "OnUpdate")
				local isOU = (okScr and hasOU ~= nil)
				if isOU then bucket.onUpdate = bucket.onUpdate + 1 end

				local fCpu, fCnt = 0, 0
				if cpuOn then
					local okC, ms, cnt = pcall(GetFrameCPUUsage, f, false)
					if okC and ms then
						fCpu = ms
						fCnt = cnt or 0
						bucket.cpuMs = bucket.cpuMs + fCpu
					end
				end

				-- Keep noteworthy frames (OnUpdate, CPU > 0, or first 16 named frames)
				if isOU or fCpu > 0.01 or #bucket.frames < 16 then
					tinsert(bucket.frames, {
						name     = fname,
						visible  = (okVis and vis) and true or false,
						onUpdate = isOU,
						cpuMs    = fCpu,
						calls    = fCnt,
					})
				end
			end
		end
		f = EnumerateFrames(f)
	end

	-- Sort each addon's notable frames (CPU desc -> OnUpdate -> Visible -> Name)
	for _, bucket in pairs(idx) do
		tsort(bucket.frames, function(a, b)
			if a.cpuMs ~= b.cpuMs then return a.cpuMs > b.cpuMs end
			if a.onUpdate ~= b.onUpdate then return a.onUpdate end
			if a.visible ~= b.visible then return a.visible end
			return a.name < b.name
		end)
	end

	NP.frameIndex = idx
	NP.frameIndexAt = now
	return idx
end

local function ResolveFrameLabelAndOwner(f)
	local okName, fname = pcall(f.GetName, f)
	if okName and fname and fname ~= "" then
		return fname, GuessFrameOwner(fname) or "Blizzard / Other", false
	end
	local cur = f
	for _ = 1, 4 do
		local okP, par = pcall(cur.GetParent, cur)
		if not okP or not par or par == UIParent or par == WorldFrame then break end
		local okPN, pname = pcall(par.GetName, par)
		if okPN and pname and pname ~= "" then
			local owner = GuessFrameOwner(pname) or "Blizzard / Other"
			return pname .. ".<child>", owner, false
		end
		cur = par
	end
	local okType, otype = pcall(f.GetObjectType, f)
	return "<" .. (okType and otype or "Frame") .. ":anon>", "Blizzard / Anon", true
end

function NP:ScanHotFrames()
	local results = {}
	if not EnumerateFrames then return results end
	local cpuOn = NP:IsCPURunning() and GetFrameCPUUsage ~= nil
	local f = EnumerateFrames()
	local guard = 0
	local anonCount, anonVis, anonOU, anonCPU, anonCalls = 0, 0, 0, 0, 0

	while f and guard < 25000 do
		guard = guard + 1
		local okScr, hasOU = pcall(f.GetScript, f, "OnUpdate")
		local isOU = (okScr and hasOU ~= nil)
		local fCpu, fCnt = 0, 0
		if cpuOn then
			local okC, ms, cnt = pcall(GetFrameCPUUsage, f, false)
			if okC and ms then
				fCpu = ms
				fCnt = cnt or 0
			end
		end

		if isOU or fCpu > 0.05 then
			local okVis, vis = pcall(f.IsVisible, f)
			local isVis = (okVis and vis) and true or false
			local nameStr, owner, isAnon = ResolveFrameLabelAndOwner(f)

			if isAnon and fCpu < 0.1 then
				anonCount = anonCount + 1
				if isVis then anonVis = anonVis + 1 end
				if isOU then anonOU = anonOU + 1 end
				anonCPU = anonCPU + fCpu
				anonCalls = anonCalls + fCnt
			else
				tinsert(results, {
					name     = nameStr,
					owner    = owner,
					visible  = isVis,
					onUpdate = isOU,
					cpuMs    = fCpu,
					calls    = fCnt,
					isAnon   = isAnon,
					hasOwner = (owner ~= "Blizzard / Other" and owner ~= "Blizzard / Anon"),
				})
			end
		end
		f = EnumerateFrames(f)
	end

	if anonCount > 0 then
		tinsert(results, {
			name     = format("<Anonymous Frames> (x%d unnamed, %d vis)", anonCount, anonVis),
			owner    = "Blizzard / Anon",
			visible  = anonVis > 0,
			onUpdate = anonOU > 0,
			cpuMs    = anonCPU,
			calls    = anonCalls,
			isAnon   = true,
			hasOwner = false,
		})
	end

	tsort(results, function(a, b)
		if abs(a.cpuMs - b.cpuMs) > 0.001 then return a.cpuMs > b.cpuMs end
		if a.isAnon ~= b.isAnon then return not a.isAnon end
		if a.hasOwner ~= b.hasOwner then return a.hasOwner end
		if a.visible ~= b.visible then return a.visible end
		if a.onUpdate ~= b.onUpdate then return a.onUpdate end
		return a.name < b.name
	end)
	return results
end

function NP:ScanHotEvents()
	local results = {}
	local cpuOn = NP:IsCPURunning() and GetEventCPUUsage ~= nil
	for i = 1, #PROFILED_EVENTS do
		local ev = PROFILED_EVENTS[i]
		local ms, cnt = 0, 0
		if cpuOn then
			local ok, rMs, rCnt = pcall(GetEventCPUUsage, ev)
			if ok then
				ms = rMs or 0
				cnt = rCnt or 0
			end
		end
		tinsert(results, {
			event = ev,
			cpuMs = ms,
			calls = cnt,
		})
	end
	tsort(results, function(a, b)
		if a.cpuMs ~= b.cpuMs then return a.cpuMs > b.cpuMs end
		if a.calls ~= b.calls then return a.calls > b.calls end
		return a.event < b.event
	end)
	return results
end

-- Deep Internal AddOn Tree Introspector -----------------------------

local function CollectSavedVarsForAddon(addonName)
	local found = {}
	local seen = {}

	local function AddVar(varName, source)
		if not varName or varName == "" or seen[varName] then return end
		local val = _G[varName]
		if type(val) == "table" then
			seen[varName] = true
			local bytes, keys, tbls, _, _, _, capped = NP.EstimateTableFootprint(val, 14000, 8, false)
			tinsert(found, {
				name   = varName,
				source = source,
				estKB  = bytes / 1024,
				keys   = keys,
				tables = tbls,
				capped = capped,
			})
		end
	end

	-- 1) TOC metadata SavedVariables & SavedVariablesPerCharacter
	if GetAddOnMetadata then
		for _, field in ipairs({ "SavedVariables", "SavedVariablesPerCharacter" }) do
			local raw = GetAddOnMetadata(addonName, field)
			if raw and raw ~= "" then
				for token in raw:gmatch("[^,%s]+") do
					AddVar(token, field == "SavedVariablesPerCharacter" and "Char SV" or "Account SV")
				end
			end
		end
	end

	-- 2) Known special mappings
	local spec = SPECIAL_SAVEDVARS[addonName]
	if spec then
		for i = 1, #spec do
			AddVar(spec[i], "SavedVar")
		end
	end

	-- 3) Standard naming patterns
	local clean = gsub(addonName, "[^%w]", "")
	local suffixes = { "DB", "DBPC", "CharDB", "Config", "Saved", "SavedVars", "Settings", "Options", "Data", "Global" }
	for i = 1, #suffixes do
		AddVar(addonName .. suffixes[i], "SavedVar")
		if clean ~= addonName then
			AddVar(clean .. suffixes[i], "SavedVar")
		end
	end

	-- 4) AceDB-3.0 registry match
	if LibStub then
		local ok, aceDB = pcall(LibStub, "AceDB-3.0", true)
		if ok and aceDB and type(aceDB.db_registry) == "table" then
			local lowAddon = lower(clean)
			for dbObj in pairs(aceDB.db_registry) do
				if type(dbObj) == "table" and type(dbObj.sv) == "table" then
					-- Match by global name lookup or AceDB parent
					for gName, gVal in pairs(_G) do
						if gVal == dbObj.sv and type(gName) == "string" then
							if find(lower(gName), lowAddon, 1, true) then
								AddVar(gName, "AceDB")
							end
						end
					end
				end
			end
		end
	end

	tsort(found, function(a, b) return a.estKB > b.estKB end)
	return found
end

local function CollectInternalModules(addonName)
	local mods = {}
	local seenNames = {}
	local seenTables = {}

	local function RegisterPart(partName, tbl, kind, maxNodes)
		if not partName or seenNames[partName] or type(tbl) ~= "table" then return end
		if tbl == _G or seenTables[tbl] then return end
		if type(rawget(tbl, 0)) == "userdata" then return end
		seenNames[partName] = true
		seenTables[tbl] = true

		local bytes, keys, tbls, funcs, cpuMs, cpuCalls, capped = NP.EstimateTableFootprint(tbl, maxNodes or 9000, 7, true)
		if bytes >= 64 or funcs > 0 or keys > 0 then
			tinsert(mods, {
				name     = partName,
				kind     = kind or "Module",
				estKB    = bytes / 1024,
				keys     = keys,
				tables   = tbls,
				funcs    = funcs,
				cpuMs    = cpuMs,
				cpuCalls = cpuCalls,
				capped   = capped,
			})
		end
	end

	-- 1) Pathfinder special deep tree: QuestieLoader._modules + TomTom + Leatrix Maps + PathfinderHub + OreVeins
	if addonName == "Pathfinder" then
		if _G.PathfinderHub then RegisterPart("PathfinderHub (Hub & Theme)", _G.PathfinderHub, "Subsystem", 8000) end
		if _G.PathfinderOreVeins then RegisterPart("PathfinderOreVeins (Ore DB & Pins)", _G.PathfinderOreVeins, "Subsystem", 14000) end
		if _G.TomTom then RegisterPart("TomTom (Waypoints & Arrow)", _G.TomTom, "Subsystem", 10000) end
		if _G.LeaMapsLC then RegisterPart("Leatrix_Maps (Map Engine)", _G.LeaMapsLC, "Subsystem", 10000) end
		if _G.QuestieLoader and type(_G.QuestieLoader._modules) == "table" then
			for mName, mTbl in pairs(_G.QuestieLoader._modules) do
				if type(mName) == "string" and type(mTbl) == "table" then
					RegisterPart("Questie/" .. mName, mTbl, "Questie Module", 10000)
				end
			end
		end
	end

	-- 2) ElvUI special deep tree: E.modules
	if addonName == "ElvUI" and _G.ElvUI and type(_G.ElvUI[1]) == "table" then
		local E = _G.ElvUI[1]
		if type(E.modules) == "table" then
			for mName, mTbl in pairs(E.modules) do
				if type(mName) == "string" and type(mTbl) == "table" then
					RegisterPart(mName, mTbl, "ElvUI Module", 8000)
				end
			end
		end
		if type(E.db) == "table" then RegisterPart("E.db (Active Profile)", E.db, "Runtime DB", 6000) end
		if type(E.media) == "table" then RegisterPart("E.media (Fonts/Textures)", E.media, "Assets", 3000) end
	end

	-- 3) DBM-Core special deep tree: DBM.Mods
	if addonName == "DBM-Core" and _G.DBM then
		if type(_G.DBM.Mods) == "table" then
			for i = 1, #_G.DBM.Mods do
				local m = _G.DBM.Mods[i]
				if type(m) == "table" then
					local mName = m.id or m.modId or ("BossMod_" .. i)
					RegisterPart(tostring(mName), m, "Boss Mod", 4000)
				end
			end
		end
		if _G.DBT then RegisterPart("DBT (Timer Bars)", _G.DBT, "Subsystem", 6000) end
	end

	-- 4) AceAddon-3.0 registry (covers Details, Prat, Bartender, Grid, AtlasLoot, etc.)
	if LibStub then
		local ok, aceAddon = pcall(LibStub, "AceAddon-3.0", true)
		if ok and aceAddon and type(aceAddon.addons) == "table" then
			local lowTarget = lower(gsub(addonName, "[^%w]", ""))
			for aName, aObj in pairs(aceAddon.addons) do
				local lowA = lower(gsub(tostring(aName), "[^%w]", ""))
				if lowA == lowTarget or (sub(lowA, 1, #lowTarget) == lowTarget and #lowTarget >= 4) then
					if type(aObj.modules) == "table" then
						for mName, mObj in pairs(aObj.modules) do
							RegisterPart(tostring(mName), mObj, "AceModule", 7000)
						end
					end
					-- Also inspect major subtables on the AceAddon object itself
					for k, v in pairs(aObj) do
						if type(k) == "string" and type(v) == "table" and k ~= "modules" and k ~= "orderedModules" and k ~= "defaultModuleLibraries" and k ~= "db" then
							RegisterPart(aName .. "." .. k, v, "Subtable", 5000)
						end
					end
				end
			end
		end
	end

	-- 5) Generic global addon namespace (_G[addonName] or clean name)
	local rootObj = _G[addonName] or _G[gsub(addonName, "[^%w]", "")]
	if type(rootObj) == "table" and rootObj ~= _G and type(rawget(rootObj, 0)) ~= "userdata" then
		-- Walk top-level subtables of _G[addonName]
		local subCount = 0
		for k, v in pairs(rootObj) do
			if type(k) == "string" and type(v) == "table" and sub(k, 1, 1) ~= "_" then
				if k ~= "modules" and k ~= "orderedModules" and k ~= "db" then
					RegisterPart(k, v, "Part", 7000)
					subCount = subCount + 1
					if subCount >= 32 then break end
				end
			end
		end
		-- Also record top-level functions directly on rootObj
		local rootFuncs, rootCpuMs, rootCpuCalls = 0, 0, 0
		local cpuOn = NP:IsCPURunning() and GetFunctionCPUUsage ~= nil
		for k, v in pairs(rootObj) do
			if type(v) == "function" then
				rootFuncs = rootFuncs + 1
				if cpuOn then
					local okc, ms, cnt = pcall(GetFunctionCPUUsage, v, false)
					if okc and ms then
						rootCpuMs = rootCpuMs + ms
						rootCpuCalls = rootCpuCalls + (cnt or 0)
					end
				end
			end
		end
		if rootFuncs > 0 and not seenNames["Core Functions"] then
			tinsert(mods, {
				name     = "Core Functions (" .. addonName .. ")",
				kind     = "Functions",
				estKB    = (rootFuncs * 48) / 1024,
				keys     = rootFuncs,
				tables   = 0,
				funcs    = rootFuncs,
				cpuMs    = rootCpuMs,
				cpuCalls = rootCpuCalls,
				capped   = false,
			})
		end
	end

	tsort(mods, function(a, b)
		if a.cpuMs > 0.05 or b.cpuMs > 0.05 then
			if abs(a.cpuMs - b.cpuMs) > 0.05 then return a.cpuMs > b.cpuMs end
		end
		return a.estKB > b.estKB
	end)

	return mods
end

function NP:DeepInspectAddon(addonName, force)
	if not addonName or addonName == "__BLIZZARD_UI__" then return nil end
	local now = GetTime and GetTime() or 0
	local cached = NP.inspectCache[addonName]
	if cached and not force and (now - cached.time) < 60.0 then
		return cached
	end

	local rec = NP.addonsByName[addonName]
	if not rec or not rec.loaded then
		return nil
	end

	NP:RebuildFrameIndex(force)

	local modules   = CollectInternalModules(addonName)
	local savedVars = CollectSavedVarsForAddon(addonName)
	local frameInfo = NP.frameIndex[addonName] or { total = 0, visible = 0, onUpdate = 0, cpuMs = 0, frames = {} }

	local modEstKB, svEstKB, modCpuMs = 0, 0, 0
	for i = 1, #modules do
		modEstKB = modEstKB + modules[i].estKB
		modCpuMs = modCpuMs + modules[i].cpuMs
	end
	for i = 1, #savedVars do
		svEstKB = svEstKB + savedVars[i].estKB
	end

	local result = {
		addonName  = addonName,
		time       = now,
		modules    = modules,
		savedVars  = savedVars,
		frameInfo  = frameInfo,
		modEstKB   = modEstKB,
		svEstKB    = svEstKB,
		totalEstKB = modEstKB + svEstKB,
		modCpuMs   = modCpuMs,
	}
	NP.inspectCache[addonName] = result
	return result
end

-- AddOn Enable / Disable / Load Controls ----------------------------

function NP:SetAddonEnabled(name, state, silent)
	if not name or name == "__BLIZZARD_UI__" then return false end
	if not state and NP:IsProtectedAddon(name) then
		if not silent then NP.Print("|cfffacc15Protected:|r " .. name .. " is protected (disable in Tools tab to allow).") end
		return false
	end
	local rec = NP.addonsByName[name]
	if not rec then return false end
	if state then
		if EnableAddOn then EnableAddOn(name) end
	else
		if DisableAddOn then DisableAddOn(name) end
	end
	rec.enabled = state and true or false
	return true
end

function NP:SetFamilyEnabled(rootNode, state)
	if not rootNode then return end
	if not rootNode.isVirtual and rootNode.rec then
		NP:SetAddonEnabled(rootNode.rec.name, state, true)
	end
	if rootNode.children then
		for i = 1, #rootNode.children do
			NP:SetAddonEnabled(rootNode.children[i].name, state, true)
		end
	end
end

function NP:LoadAddonNow(name)
	if not name or not LoadAddOn then return false end
	local rec = NP.addonsByName[name]
	if not rec then return false end
	if not rec.enabled and EnableAddOn then
		EnableAddOn(name)
	end
	local loaded, reason = LoadAddOn(name)
	NP:SampleAll()
	if loaded then
		NP.Print("Loaded |cff4ade80" .. name .. "|r on demand.")
	else
		NP.Print("Could not load " .. name .. ": |cfff87171" .. tostring(reason or "UNKNOWN") .. "|r")
	end
	return loaded
end

-- AddOn Sets & Presets Manager --------------------------------------

function NP:SaveSet(setName)
	setName = (setName or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if setName == "" then return false end
	local db = NP.GetDB()
	local snap = {}
	local count = 0
	for i = 1, #NP.addonsByIndex do
		local rec = NP.addonsByIndex[i]
		if rec.enabled then
			snap[rec.name] = true
			count = count + 1
		end
	end
	db.sets[setName] = {
		addons = snap,
		count  = count,
		saved  = date and date("%Y-%m-%d %H:%M") or "",
	}
	NP.Print("Saved AddOn Set |cff38bdf8" .. setName .. "|r (" .. count .. " addons enabled).")
	return true
end

function NP:ApplySet(setName)
	local db = NP.GetDB()
	local entry = db.sets[setName]
	if not entry or type(entry.addons) ~= "table" then return false end
	for i = 1, #NP.addonsByIndex do
		local rec = NP.addonsByIndex[i]
		if sub(rec.name, 1, 9) ~= "Blizzard_" then
			local want = entry.addons[rec.name] and true or false
			if not want and NP:IsProtectedAddon(rec.name) then
				want = true
			end
			NP:SetAddonEnabled(rec.name, want, true)
		end
	end
	NP:SampleAll()
	NP.Print("Applied set |cff38bdf8" .. setName .. "|r. Click |cff4ade80Reload UI|r to activate changes.")
	return true
end

function NP:DeleteSet(setName)
	local db = NP.GetDB()
	if db.sets[setName] then
		db.sets[setName] = nil
		NP.Print("Deleted set |cfff87171" .. setName .. "|r.")
		return true
	end
	return false
end

function NP:EnableAllUserAddons()
	for i = 1, #NP.addonsByIndex do
		local rec = NP.addonsByIndex[i]
		if sub(rec.name, 1, 9) ~= "Blizzard_" then
			NP:SetAddonEnabled(rec.name, true, true)
		end
	end
	NP:SampleAll()
	NP.Print("Enabled all AddOns. Click |cff4ade80Reload UI|r to apply.")
end

function NP:DisableAllSafe()
	for i = 1, #NP.addonsByIndex do
		local rec = NP.addonsByIndex[i]
		if sub(rec.name, 1, 9) ~= "Blizzard_" then
			if not NP:IsProtectedAddon(rec.name) then
				NP:SetAddonEnabled(rec.name, false, true)
			end
		end
	end
	NP:SampleAll()
	NP.Print("Disabled all non-protected AddOns. Click |cff4ade80Reload UI|r to apply.")
end

function NP:ApplyMinimalCore()
	local keep = {
		NerdsPanel = true,
		NerdsDock  = true,
		ElvUI      = true,
		ElvUI_OptionsUI = true,
	}
	for i = 1, #NP.addonsByIndex do
		local rec = NP.addonsByIndex[i]
		if sub(rec.name, 1, 9) ~= "Blizzard_" then
			local want = keep[rec.name] or NP:IsProtectedAddon(rec.name)
			NP:SetAddonEnabled(rec.name, want, true)
		end
	end
	NP:SampleAll()
	NP.Print("Applied |cff38bdf8Minimal Core|r preset (NerdsPanel + NerdsDock + ElvUI). Click |cff4ade80Reload UI|r.")
end

-- ESC GameMenuFrame Integration -------------------------------------

local escBtn = nil

local function SkinEscButton(b)
	if not b or b._npSkinned then return end
	if _G.ElvUI and type(_G.ElvUI[1]) == "table" and _G.ElvUI[1].GetModule then
		local ok, S = pcall(_G.ElvUI[1].GetModule, _G.ElvUI[1], "Skins", true)
		if ok and S and S.HandleButton then
			pcall(S.HandleButton, S, b)
			b._npSkinned = true
		end
	end
end

local function UnlinkEscButton()
	if not escBtn then return end
	local logout = _G.GameMenuButtonLogout
	if logout and escBtn._prevAnchor then
		local _, curRel = logout:GetPoint()
		if curRel == escBtn then
			logout:ClearAllPoints()
			logout:SetPoint("TOPLEFT", escBtn._prevAnchor, "BOTTOMLEFT", 0, -16)
		end
	end
	escBtn:ClearAllPoints()
end

local function LayoutEscButton()
	if not GameMenuFrame or not escBtn then return end
	local logout = _G.GameMenuButtonLogout
	if not logout then return end
	local db = NP.GetDB()
	local btnH = (logout.GetHeight and logout:GetHeight()) or 21
	local btnW = (logout.GetWidth and logout:GetWidth()) or 144

	if not db.showEscButton then
		UnlinkEscButton()
		escBtn:Hide()
		if GameMenuFrame._npExpanded then
			GameMenuFrame:SetHeight((GameMenuFrame:GetHeight() or 292) - (btnH + 1))
			GameMenuFrame._npExpanded = nil
		end
		return
	end

	SkinEscButton(escBtn)
	escBtn:SetSize(btnW, btnH)
	escBtn:Show()

	-- Chain cleanly right above GameMenuButtonLogout so we never overlap ElvUI or AddOns!
	local _, relTo = logout:GetPoint()
	if not relTo or relTo == GameMenuFrame or relTo == escBtn then
		relTo = _G.ElvUI_MenuButton or _G.ElvUI_AddonListButton or _G.GameMenuButtonAddOns or _G.GameMenuButtonMacros
	end
	if relTo and relTo ~= escBtn then
		escBtn._prevAnchor = relTo
		escBtn:ClearAllPoints()
		escBtn:SetPoint("TOPLEFT", relTo, "BOTTOMLEFT", 0, -1)
		logout:ClearAllPoints()
		logout:SetPoint("TOPLEFT", escBtn, "BOTTOMLEFT", 0, -16)
	end

	if not GameMenuFrame._npExpanded then
		GameMenuFrame:SetHeight((GameMenuFrame:GetHeight() or 292) + btnH + 1)
		GameMenuFrame._npExpanded = true
	end
end

function NP:UpdateEscButton()
	local db = NP.GetDB()
	if not GameMenuFrame then return end
	if not db.showEscButton then
		if escBtn then LayoutEscButton() end
		return
	end
	if not escBtn then
		local b = CreateFrame("Button", "GameMenuButtonNerdsPanel", GameMenuFrame, "GameMenuButtonTemplate")
		b:SetText(NP.GetClassHex() .. "Nerds|rPanel")
		b:SetScript("OnClick", function()
			if HideUIPanel then HideUIPanel(GameMenuFrame) else GameMenuFrame:Hide() end
			if NP.ToggleUI then NP:ToggleUI() end
		end)
		SkinEscButton(b)
		escBtn = b

		GameMenuFrame:HookScript("OnShow", function()
			LayoutEscButton()
		end)
		-- Restore Logout anchor & clear escBtn points on hide so ElvUI's OnShow never hits a circular SetPoint!
		GameMenuFrame:HookScript("OnHide", function()
			UnlinkEscButton()
		end)
	end
	if GameMenuFrame:IsShown() then
		LayoutEscButton()
	else
		escBtn:Show()
	end
end

-- Dockable NerdsDock Pill (NerdsPanelPill) --------------------------

local pillFrame = nil

function NP:CreatePill()
	if pillFrame or not CreateFrame or not UIParent then return pillFrame end
	local p = CreateFrame("Button", "NerdsPanelPill", UIParent)
	p:SetSize(64, 22)
	p:SetPoint("TOP", UIParent, "TOP", 220, -4)
	p:SetFrameStrata("MEDIUM")
	p:SetClampedToScreen(true)
	p:RegisterForClicks("LeftButtonUp", "RightButtonUp")

	p:SetBackdrop(NP.BACKDROP_1PX)
	p:SetBackdropColor(0.045, 0.048, 0.062, 0.96)
	p:SetBackdropBorderColor(0.16, 0.17, 0.22, 1)

	local fs = p:CreateFontString(nil, "OVERLAY")
	fs:SetFont(NP.FONT_PATH, 10.5, "")
	fs:SetShadowOffset(1, -1)
	fs:SetShadowColor(0, 0, 0, 0.85)
	fs:SetPoint("CENTER", 0, 0)
	fs:SetText("CP")
	p.fs = fs

	p:SetScript("OnClick", function(_, btn)
		if btn == "RightButton" then
			NP:RunGC()
			NP:RefreshPill()
			if NP.RefreshUI then NP:RefreshUI() end
		elseif IsShiftKeyDown and IsShiftKeyDown() then
			if ReloadUI then ReloadUI() end
		else
			if NP.ToggleUI then NP:ToggleUI() end
		end
	end)

	p:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		NP:SampleAll()
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:AddLine(NP.GetClassHex() .. "NerdsPanel|r  |cff71717av" .. NP.VERSION .. "|r", 1, 1, 1)
		GameTooltip:AddDoubleLine("FPS / AddOns:", format("|cffffffff%.0f fps|r  |cff9ca3af(%d/%d loaded)|r", NP.stats.fps, NP.stats.loadedCount, NP.stats.totalCount), 0.68, 0.72, 0.78, 1, 1, 1)
		GameTooltip:AddDoubleLine("AddOn RAM:", format("|cffffffff%s|r  |cff9ca3af(%s)|r", NP.FormatMem(NP.stats.totalAddonMem), NP.FormatRate(NP.stats.totalDeltaKBps)), 0.68, 0.72, 0.78, 1, 1, 1)
		GameTooltip:AddDoubleLine("Lua Heap:", "|cffffffff" .. NP.FormatMem(NP.stats.luaHeapKB) .. "|r", 0.68, 0.72, 0.78, 1, 1, 1)
		GameTooltip:AddDoubleLine("CPU Profiler:", NP:IsCPUEnabled() and "|cff4ade80ON|r" or "|cff71717aOFF (toggle in Tools)|r", 0.68, 0.72, 0.78, 1, 1, 1)

		local pending = NP:GetPendingChangesCount()
		if pending > 0 then
			GameTooltip:AddDoubleLine("Pending Reload:", "|cfffacc15" .. pending .. " change(s)|r", 0.68, 0.72, 0.78, 1, 1, 1)
		end

		-- Top 6 heaviest addons live
		local top = {}
		for i = 1, #NP.addonsByIndex do
			local rec = NP.addonsByIndex[i]
			if rec.loaded and rec.mem > 0 then tinsert(top, rec) end
		end
		tsort(top, function(a, b) return a.mem > b.mem end)
		if #top > 0 then
			GameTooltip:AddLine(" ")
			GameTooltip:AddLine("|cff9ca3afTop AddOns by RAM:|r", 1, 1, 1)
			local lim = min(6, #top)
			for i = 1, lim do
				local rec = top[i]
				local r, g, b = NP.MemHeatColor(rec.mem)
				local rightStr = NP.FormatMem(rec.mem)
				if NP:IsCPUEnabled() and rec.cpu > 0.1 then
					rightStr = rightStr .. "  |cff9ca3af" .. NP.FormatCPU(rec.cpu) .. "|r"
				end
				GameTooltip:AddDoubleLine(rec.cleanTitle, rightStr, 0.88, 0.90, 0.95, r, g, b)
			end
		end

		GameTooltip:AddLine(" ")
		GameTooltip:AddLine("|cff9ca3afLeft-Click:|r Open Control Panel & Tree", 1, 1, 1)
		GameTooltip:AddLine("|cff9ca3afRight-Click:|r Run Garbage Collector", 1, 1, 1)
		GameTooltip:AddLine("|cff9ca3afShift+Click:|r Reload UI", 1, 1, 1)
		GameTooltip:Show()
	end)

	p:SetScript("OnLeave", function()
		if GameTooltip then GameTooltip:Hide() end
	end)

	pillFrame = p
	return p
end

function NP:RefreshPill()
	if not pillFrame or not pillFrame.fs then return end
	local mem = NP.stats.totalAddonMem or 0
	local pending = NP:GetPendingChangesCount()
	local r, g, b
	if mem >= 122880 then
		r, g, b = 0.96, 0.36, 0.38
	elseif mem >= 71680 then
		r, g, b = 0.96, 0.72, 0.26
	elseif mem >= 30720 then
		r, g, b = 0.36, 0.82, 0.98
	else
		r, g, b = 0.40, 0.88, 0.58
	end
	local txt = NP.FormatMemShort(mem)
	if pending > 0 then
		txt = txt .. "|cfffacc15*|r"
	end
	pillFrame.fs:SetText(txt)
	pillFrame.fs:SetTextColor(r, g, b)
end

-- Event & Background Sampling Driver --------------------------------

if CreateFrame then
	local driver = CreateFrame("Frame")
	driver:RegisterEvent("PLAYER_LOGIN")
	driver:RegisterEvent("PLAYER_ENTERING_WORLD")

	local elapsedAccum = 0
	driver:SetScript("OnEvent", function(self, event)
		if event == "PLAYER_LOGIN" then
			NP.bootCPUEnabled = (GetCVar and GetCVar("scriptProfile") == "1") or false
			NP.GetDB()
			NP:CaptureInitialState()
			NP:CreatePill()
			NP:UpdateEscButton()
			NP:SampleAll()
			NP:RefreshPill()

			-- Notify NerdsDock if it already initialized before us
			if _G.NerdsDock and _G.NerdsDock.ScanAndDock then
				_G.NerdsDock:ScanAndDock()
			end

			self:SetScript("OnUpdate", function(_, elapsed)
				local db = NP.GetDB()
				local rate = tonumber(db.refreshRate) or 2
				local uiShown = NP.mainFrame and NP.mainFrame:IsShown()
				-- When window is closed, sample lightly every 5s just to keep the dock pill fresh
				local interval = uiShown and ((rate > 0) and rate or 999999) or 5.0
				elapsedAccum = elapsedAccum + elapsed
				if elapsedAccum >= interval then
					elapsedAccum = 0
					NP:SampleAll()
					NP:RefreshPill()
					if uiShown and NP.RefreshUI then
						NP:RefreshUI()
					end
				end
			end)
		elseif event == "PLAYER_ENTERING_WORLD" then
			NP:SampleAll()
			NP:RefreshPill()
		end
	end)
end

-- Slash Commands ----------------------------------------------------

if SlashCmdList then
	SLASH_NERDSPANEL1 = "/np"
	SLASH_NERDSPANEL2 = "/panel"
	SLASH_NERDSPANEL3 = "/nerdspanel"
	if not SLASH_ACP1 then
		SLASH_NERDSPANEL4 = "/acp"
	end

	SlashCmdList["NERDSPANEL"] = function(msg)
		msg = lower((msg or ""):gsub("^%s+", ""):gsub("%s+$", ""))
		if msg == "gc" then
			NP:RunGC()
			NP:RefreshPill()
			if NP.RefreshUI then NP:RefreshUI() end
		elseif msg == "cpu" then
			NP:SetCPUEnabled(not NP:IsCPUEnabled())
			if NP.RefreshUI then NP:RefreshUI() end
		elseif msg == "reload" or msg == "rl" then
			if ReloadUI then ReloadUI() end
		elseif msg == "reset" then
			local db = NP.GetDB()
			db.pos = nil
			if NP.mainFrame then
				NP.mainFrame:ClearAllPoints()
				NP.mainFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
			end
			NP.Print("Window position reset.")
		else
			if NP.ToggleUI then NP:ToggleUI() end
		end
	end
end
