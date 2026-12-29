-- AutoLoot/Utils.lua
-- General utilities, logging, GUID normalization, player cache, entity access, status & crime helpers

_G.AutoLoot = _G.AutoLoot or {}
local AutoLoot = _G.AutoLoot
local CONFIG = AutoLoot.CONFIG or _G.CONFIG
-- Forward declarations: these helpers are used by early cache/access code but
-- defined near the bottom of the file. Relying only on the _G export is fragile.
local SafeGetItemEntity
local SafeGetCharacterEntity

AutoLoot.DeadGuids = AutoLoot.DeadGuids or {}
AutoLoot.LuckCache = AutoLoot.LuckCache or {}
AutoLoot.LuckTableCache = AutoLoot.LuckTableCache or {}
AutoLoot.LastCrimeSuppress = AutoLoot.LastCrimeSuppress or {}
-- Keep pending changes with their save, whose world already contains the
-- corresponding gold credit and crime state.
AutoLoot.GetSaveState = function()
	local mod = (Mods and Mods.AutoLoot) or AutoLoot
	mod.PersistentVars = mod.PersistentVars or {}
	return mod.PersistentVars
end
AutoLoot.LastSkillUse = AutoLoot.LastSkillUse or {}
AutoLoot.LastToggleUse = AutoLoot.LastToggleUse or {}
AutoLoot.ContainerAttempts = AutoLoot.ContainerAttempts or {}
AutoLoot.EmptyContainers = AutoLoot.EmptyContainers or {}
AutoLoot.LastHookProcess = AutoLoot.LastHookProcess or {}
AutoLoot.LuckyCharmRolled = AutoLoot.LuckyCharmRolled or {}
AutoLoot.UncollectableItems = AutoLoot.UncollectableItems or {}
AutoLoot.DroppedItems = AutoLoot.DroppedItems or {}
AutoLoot.InventorySnapshot = AutoLoot.InventorySnapshot or {}
AutoLoot.LevelContainers = AutoLoot.LevelContainers or {}
AutoLoot.LevelContainersReady = AutoLoot.LevelContainersReady or false
AutoLoot.ShovelDirtMounds = AutoLoot.ShovelDirtMounds or {}
AutoLoot.ShovelRewardObjects = AutoLoot.ShovelRewardObjects or {}
AutoLoot.ShovelMoundToReward = AutoLoot.ShovelMoundToReward or {}
AutoLoot.ShovelRewardToObjects = AutoLoot.ShovelRewardToObjects or {}
AutoLoot.ShovelObjectToReward = AutoLoot.ShovelObjectToReward or {}
AutoLoot.DugUpTreasures = AutoLoot.DugUpTreasures or {}
AutoLoot.lastShovelDbRefresh = AutoLoot.lastShovelDbRefresh or 0
AutoLoot.NormalizeCache = AutoLoot.NormalizeCache or {}
AutoLoot.RecentlyRemovedFromPlayer = AutoLoot.RecentlyRemovedFromPlayer or {}
AutoLoot.WorldReady = false

local function HasActiveLevel()
	local ok, lvl = pcall(function()
		if Ext.Entity and Ext.Entity.GetCurrentLevel then
			return Ext.Entity.GetCurrentLevel()
		end
		return nil
	end)
	return (ok and lvl ~= nil)
end
AutoLoot.HasActiveLevel = HasActiveLevel
_G.HasActiveLevel = HasActiveLevel

-- Engine reads used by hot scan paths. A despawned or invalid GUID can make
-- these Osiris calls raise; callers should get an empty/false default instead
-- of aborting a whole nearby-item scan.
function AutoLoot.SafeGetTemplate(guid)
	if not guid or guid == "" then
		return ""
	end
	local ok, tmpl = pcall(Osi.GetTemplate, guid)
	if not ok or tmpl == nil then
		return ""
	end
	return tostring(tmpl)
end
_G.SafeGetTemplate = AutoLoot.SafeGetTemplate

-- A destroyed/despawned GUID can make Osi.ItemIsInInventory raise. Return nil
-- so callers can choose the safe branch instead of aborting a scan.
function AutoLoot.SafeItemIsInInventory(guid)
	if not guid or guid == "" then
		return nil
	end
	local ok, value = pcall(Osi.ItemIsInInventory, guid)
	if not ok or type(value) ~= "number" then
		return nil
	end
	return value
end
_G.SafeItemIsInInventory = AutoLoot.SafeItemIsInInventory

function AutoLoot.SafeItemIsDestroyed(guid)
	if not guid or guid == "" then
		return false
	end
	local ok, value = pcall(Osi.ItemIsDestroyed, guid)
	if not ok then
		return false
	end
	return value == 1 or value == true
end
_G.SafeItemIsDestroyed = AutoLoot.SafeItemIsDestroyed

_G.DeadGuids = AutoLoot.DeadGuids
_G.LuckCache = AutoLoot.LuckCache
_G.LuckTableCache = AutoLoot.LuckTableCache
_G.LastCrimeSuppress = AutoLoot.LastCrimeSuppress
_G.LastSkillUse = AutoLoot.LastSkillUse
_G.LastToggleUse = AutoLoot.LastToggleUse
_G.ContainerAttempts = AutoLoot.ContainerAttempts
_G.EmptyContainers = AutoLoot.EmptyContainers
_G.LastHookProcess = AutoLoot.LastHookProcess
_G.LuckyCharmRolled = AutoLoot.LuckyCharmRolled
_G.UncollectableItems = AutoLoot.UncollectableItems
_G.DroppedItems = AutoLoot.DroppedItems
_G.InventorySnapshot = AutoLoot.InventorySnapshot
_G.LevelContainers = AutoLoot.LevelContainers
_G.LevelContainersReady = AutoLoot.LevelContainersReady
_G.ShovelDirtMounds = AutoLoot.ShovelDirtMounds
_G.ShovelRewardObjects = AutoLoot.ShovelRewardObjects
_G.ShovelMoundToReward = AutoLoot.ShovelMoundToReward
_G.ShovelRewardToObjects = AutoLoot.ShovelRewardToObjects
_G.ShovelObjectToReward = AutoLoot.ShovelObjectToReward
_G.DugUpTreasures = AutoLoot.DugUpTreasures
_G.lastShovelDbRefresh = AutoLoot.lastShovelDbRefresh
_G.NormalizeCache = AutoLoot.NormalizeCache
_G.RecentlyRemovedFromPlayer = AutoLoot.RecentlyRemovedFromPlayer

_G.SKILL_NORMAL = "Shout_AutoLoot_Normal"
_G.SKILL_STEAL = "Shout_AutoLoot_Steal"
_G.STATUS_NORMAL = "AUTOLOOT_NORMAL"
_G.STATUS_STEAL = "AUTOLOOT_STEAL"
_G.STATUS_SNEAK = "SNEAKING"
_G.MODE_OFF = 0
_G.MODE_NORMAL = 1
_G.MODE_STEAL = 2
_G.NULL_GUID = "NULL_00000000-0000-0000-0000-000000000000"

local STATUS_SNEAK = _G.STATUS_SNEAK
local MODE_OFF = _G.MODE_OFF
local NULL_GUID = _G.NULL_GUID

local LogBuffer = {}
local lastLogFlushTime = 0
local LogBufferDirty = false
local function FlushLogToFile()
	if not CONFIG.LOG_TO_FILE or not LogBufferDirty or #LogBuffer == 0 then
		return
	end
	if #LogBuffer > CONFIG.LOG_FILE_MAX_LINES then
		local s = #LogBuffer - CONFIG.LOG_FILE_MAX_LINES + 1
		local t = {}
		for i = s, #LogBuffer do
			table.insert(t, LogBuffer[i])
		end
		LogBuffer = t
	end
	lastLogFlushTime = Ext.Utils.MonotonicTime()
	local ok = pcall(function()
		Ext.IO.SaveFile(CONFIG.LOG_FILE, table.concat(LogBuffer, "\n"))
	end)
	if ok then
		LogBufferDirty = false
	end
end

local function PushBuffer(line)
	if not CONFIG.LOG_TO_FILE then
		return
	end
	local timedLine = line
	pcall(function()
		local mtime = Ext.Utils.MonotonicTime()
		local secs = math.floor(mtime / 1000)
		local mins = math.floor(secs / 60)
		local hrs = math.floor(mins / 60)
		local s = secs % 60
		local m = mins % 60
		local h = hrs % 24
		timedLine = string.format("[%02d:%02d:%02d] %s", h, m, s, line)
	end)
	table.insert(LogBuffer, timedLine)
	LogBufferDirty = true
	if #LogBuffer > CONFIG.LOG_FILE_BUFFER_LINES then
		table.remove(LogBuffer, 1)
	end
end

local function Log(msg, forcePrint)
	local l = "[AutoLoot] " .. tostring(msg)
	local cfg = AutoLoot.CONFIG or _G.CONFIG or CONFIG
	if forcePrint or (cfg and cfg.DEBUG) then
		Ext.Utils.Print(l)
	end
	PushBuffer(l)
	local now = Ext.Utils.MonotonicTime()
	if (now - lastLogFlushTime) > 500 then
		FlushLogToFile()
	end
end
local LastDebugLogs = {}
local function DebugLog(key, msg)
	local cfg = AutoLoot.CONFIG or _G.CONFIG or CONFIG
	if not (cfg and cfg.DEBUG) then
		return
	end
	local now = Ext.Utils.MonotonicTime()
	if key then
		local last = LastDebugLogs[key]
		if last and (now - last) < 4000 then
			return
		end
		LastDebugLogs[key] = now
	end
	local l = "[AutoLoot][DEBUG] " .. tostring(msg)
	Ext.Utils.Print(l)
	PushBuffer(l)
	if (now - lastLogFlushTime) > 1000 then
		FlushLogToFile()
	end
end
_G.DebugLog = DebugLog
AutoLoot.DebugLog = DebugLog

local LogOnceSeen = {}
local function LogOnce(key, msg, forcePrint)
	if LogOnceSeen[key] then
		return
	end
	LogOnceSeen[key] = Ext.Utils.MonotonicTime()
	Log(msg, forcePrint)
end

local LogThrottleAt = {}
local function LogThrottled(key, seconds, msg, forcePrint)
	local now = Ext.Utils.MonotonicTime()
	local last = LogThrottleAt[key]
	if last and (now - last) < ((seconds or 60) * 1000) then
		return
	end
	LogThrottleAt[key] = now
	Log(msg, forcePrint)
end

_G.LogOnce = LogOnce
AutoLoot.LogOnce = LogOnce
_G.LogThrottled = LogThrottled
AutoLoot.LogThrottled = LogThrottled

local function PruneLogCaches(now)
	now = now or Ext.Utils.MonotonicTime()
	for k, v in pairs(LogOnceSeen) do
		if type(v) ~= "number" or (now - v) > 3600000 then
			LogOnceSeen[k] = nil
		end
	end
	for k, v in pairs(LogThrottleAt) do
		if type(v) ~= "number" or (now - v) > 3600000 then
			LogThrottleAt[k] = nil
		end
	end
	for k, v in pairs(LastDebugLogs) do
		if type(v) ~= "number" or (now - v) > 3600000 then
			LastDebugLogs[k] = nil
		end
	end
end
_G.PruneLogCaches = PruneLogCaches
AutoLoot.PruneLogCaches = PruneLogCaches

local function Short(g)
	if g == nil then
		return "?"
	end
	local ok, s = pcall(tostring, g)
	if not ok or type(s) ~= "string" then
		return "?"
	end
	return string.sub(s, 1, 8)
end

local function DumpPartyBagDiagnostics(charGuid)
	local cfg = AutoLoot.CONFIG or _G.CONFIG or CONFIG
	if not (cfg and cfg.DEBUG) then
		return
	end
	Log("=== AUTOLOOT BAG DIAGNOSTICS ===", false)
	local party = {}
	if AutoLoot.GetPartyMembers then
		party = AutoLoot.GetPartyMembers(charGuid)
	elseif _G.GetPartyMembers then
		party = _G.GetPartyMembers(charGuid)
	end
	if not party or #party == 0 then
		party = { charGuid }
	end

	Log(string.format("Diagnostics found %d party member(s):", #party))
	for idx, pg in ipairs(party) do
		local ch = SafeGetCharacterEntity(pg)
		local name = (ch and (ch.CustomDisplayName or ch.DisplayName)) or pg
		local str, fin, int = 10, 10, 10
		local warfare, huntsman, scoundrel, barter, thievery, loremaster = 0, 0, 0, 0, 0, 0
		pcall(function()
			str = Osi.CharacterGetBaseAttribute(pg, "Strength") or 10
		end)
		pcall(function()
			fin = Osi.CharacterGetBaseAttribute(pg, "Finesse") or 10
		end)
		pcall(function()
			int = Osi.CharacterGetBaseAttribute(pg, "Intelligence") or 10
		end)
		pcall(function()
			warfare = Osi.CharacterGetAbility(pg, "WarriorLore") or 0
		end)
		pcall(function()
			huntsman = Osi.CharacterGetAbility(pg, "RangerLore") or 0
		end)
		pcall(function()
			scoundrel = Osi.CharacterGetAbility(pg, "RogueLore") or 0
		end)
		pcall(function()
			barter = Osi.CharacterGetAbility(pg, "Barter") or 0
		end)
		pcall(function()
			thievery = Osi.CharacterGetAbility(pg, "Thievery") or 0
		end)
		pcall(function()
			local l = Osi.CharacterGetAbility(pg, "Loremaster") or 0
			if not l or l == 0 then
				l = Osi.CharacterGetAbility(pg, "Reason") or 0
			end
			if not l or l == 0 then
				if ch and ch.Stats and type(ch.Stats.Loremaster) == "number" then
					l = ch.Stats.Loremaster
				end
			end
			loremaster = l or 0
		end)

		local invItems = {}
		local ok, items = pcall(function()
			local fn = AutoLoot.GetContainerContents or _G.GetContainerContents
			if fn then
				return fn(pg, true)
			end
			if ch then
				return ch:GetInventoryItems()
			end
			return {}
		end)
		if ok and type(items) == "table" then
			invItems = items
		end

		Log(
			string.format(
				"Party member #%d: %s (%s) | Str:%d Fin:%d Int:%d | War:%d Hunt:%d Scn:%d Barter:%d Thief:%d Lore:%d | Total items: %d",
				idx,
				tostring(name),
				Short(pg),
				str,
				fin,
				int,
				warfare,
				huntsman,
				scoundrel,
				barter,
				thievery,
				loremaster,
				#invItems
			)
		)

		local bagCount = 0
		for _, ig in ipairs(invItems) do
			local tmpl = AutoLoot.SafeGetTemplate(ig):lower()
			local it = SafeGetItemEntity(ig)
			local sId = it and it.StatsId and tostring(it.StatsId):lower() or ""
			local isCont = (Osi.ItemIsContainer(ig) == 1)
			if not isCont then
				if
					sId:find("cont_")
					or tmpl:find("cont_")
					or tmpl:find("bag")
					or tmpl:find("pouch")
					or tmpl:find("backpack")
				then
					isCont = true
				end
			end
			if isCont then
				bagCount = bagCount + 1
				local dName = ""
				if it then
					pcall(function()
						if it.CustomDisplayName and it.CustomDisplayName ~= "" then
							dName = it.CustomDisplayName
						elseif it.DisplayName and it.DisplayName ~= "" then
							dName = it.DisplayName
						end
					end)
				end
				if dName == "" then
					dName = (sId ~= "" and sId) or tmpl
				end
				Log(
					string.format(
						"  -> Bag #%d: %s | Stats: %s | Tmpl: %s | Name: %s",
						bagCount,
						Short(ig),
						sId,
						tmpl,
						tostring(dName)
					)
				)
			end
		end
		if bagCount == 0 then
			Log("  -> NO CONTAINERS/BAGS FOUND in inventory!")
		end
	end
	Log("=== END DIAGNOSTICS ===")
	FlushLogToFile()
end
_G.DumpPartyBagDiagnostics = DumpPartyBagDiagnostics
AutoLoot.DumpPartyBagDiagnostics = DumpPartyBagDiagnostics

Log("=== v9.90 SCRIPT LOADED ===")
FlushLogToFile()

local function IsWorldReady()
	local isReady = AutoLoot.WorldReady == true
	local hasLvl = (AutoLoot and AutoLoot.HasActiveLevel and AutoLoot.HasActiveLevel())
		or (_G.HasActiveLevel and _G.HasActiveLevel())
		or (type(HasActiveLevel) == "function" and HasActiveLevel())
	return (isReady == true and hasLvl == true)
end
AutoLoot.IsWorldReady = IsWorldReady
_G.IsWorldReady = IsWorldReady

local PendingChecks = {}
local function ScheduleCheck(delayMs, cb)
	table.insert(PendingChecks, { at = Ext.Utils.MonotonicTime() + delayMs, fn = cb })
end
local function ClearPendingChecks()
	for i = #PendingChecks, 1, -1 do
		PendingChecks[i] = nil
	end
end
_G.ClearPendingChecks = ClearPendingChecks
AutoLoot.ClearPendingChecks = ClearPendingChecks
Ext.Events.Tick:Subscribe(function()
	if #PendingChecks == 0 then
		return
	end
	local now = Ext.Utils.MonotonicTime()
	local i = 1
	while i <= #PendingChecks do
		local e = PendingChecks[i]
		if now >= e.at then
			table.remove(PendingChecks, i)
			local ok, err = pcall(e.fn)
			if not ok then
				Log("Scheduled check failed: " .. tostring(err))
			end
		else
			i = i + 1
		end
	end
end)

local UUID_PATTERN = "([0-9a-fA-F]+%-[0-9a-fA-F]+%-[0-9a-fA-F]+%-[0-9a-fA-F]+%-[0-9a-fA-F]+)$"
local NormalizeCache = AutoLoot.NormalizeCache
local function NormalizeGuid(cg)
	if not cg or cg == "" then
		return cg
	end
	local cached = NormalizeCache[cg]
	if cached then
		return cached
	end
	local g = tostring(cg)
	if #g == 36 and g:match("^[0-9a-fA-F]+%-") then
		local normalized = g:lower()
		NormalizeCache[cg] = normalized
		return normalized
	end
	local uuid = g:match(UUID_PATTERN)
	if uuid then
		local normalized = uuid:lower()
		NormalizeCache[cg] = normalized
		return normalized
	end
	NormalizeCache[cg] = g
	return g
end

local function ClearDroppedItems()
	AutoLoot.DropTrackingGeneration = (AutoLoot.DropTrackingGeneration or 0) + 1
	local tables = {
		AutoLoot.DroppedItems,
		_G.DroppedItems,
		DroppedItems,
		AutoLoot.PlayerDropped,
		_G.PlayerDropped,
		PlayerDropped,
		AutoLoot.RecentlyRemovedFromPlayer,
		_G.RecentlyRemovedFromPlayer,
		RecentlyRemovedFromPlayer,
	}
	for _, t in ipairs(tables) do
		if type(t) == "table" then
			for k in pairs(t) do
				t[k] = nil
			end
		end
	end
end
_G.ClearDroppedItems = ClearDroppedItems
AutoLoot.ClearDroppedItems = ClearDroppedItems

local function IsNullGuid(g)
	if not g or g == "" then
		return true
	end
	local s = tostring(g)
	if
		s == NULL_GUID
		or s == "00000000-0000-0000-0000-000000000000"
		or s:find("00000000%-0000%-0000%-0000%-000000000000")
	then
		return true
	end
	return false
end
local function IsDeadGuid(g)
	local t = DeadGuids[g]
	if not t then
		return false
	end
	if (Ext.Utils.MonotonicTime() - t) > CONFIG.DEAD_GUID_TTL then
		DeadGuids[g] = nil
		return false
	end
	return true
end
local function MarkDeadGuid(g)
	DeadGuids[g] = Ext.Utils.MonotonicTime()
end

local PLAYER_CACHE_TTL_MS = 500

local IsPlayerOrPartyMember
local IsLivingCurrentPartyMember

local function IsCharacterDeadSafe(g)
	if not g or g == "" then
		return false
	end
	local dead = false
	pcall(function()
		dead = (Osi.CharacterIsDead(g) == 1)
	end)
	return dead
end

local function RefreshPlayerCache(force)
	local isReady = IsWorldReady and IsWorldReady()
	if not isReady then
		return false
	end

	-- Routing asks for the party list once per item. Querying the Osiris DBs on
	-- every call made large containers unnecessarily expensive; a short cache
	-- is enough for normal play, while explicit party-change paths pass force.
	local now = Ext.Utils.MonotonicTime()
	if
		not force
		and AutoLoot.CachedPlayers ~= nil
		and (now - (AutoLoot.LastPlayerCacheRefresh or 0)) < PLAYER_CACHE_TTL_MS
	then
		return #AutoLoot.CachedPlayers > 0
	end

	local list = {}
	local seen = {}
	local function add(g)
		if not g or g == "" or IsNullGuid(g) then
			return
		end
		if tostring(g):lower() == "s_player" then
			return
		end
		local norm = NormalizeGuid(g) or g
		if norm and #norm == 36 and not seen[norm] and not seen[g] then
			seen[norm] = true
			seen[g] = true
			table.insert(list, norm)
		end
	end

	-- 1. Query Osiris DB_PartyMembers (all recruited party members)
	pcall(function()
		if Osi.DB_PartyMembers and Osi.DB_PartyMembers.Get then
			local rows = Osi.DB_PartyMembers:Get(nil)
			if rows then
				for _, r in ipairs(rows) do
					if r and r[1] then
						add(r[1])
					end
				end
			end
		end
	end)

	-- 2. Query Osiris DB_PartOfParty (character and leader pairs)
	pcall(function()
		if Osi.DB_PartOfParty and Osi.DB_PartOfParty.Get then
			local rows = Osi.DB_PartOfParty:Get(nil, nil)
			if rows then
				for _, r in ipairs(rows) do
					if r and r[1] then
						add(r[1])
					end
				end
			end
		end
	end)

	-- 3. Query Osiris DB_Avatars (player avatars)
	pcall(function()
		if Osi.DB_Avatars and Osi.DB_Avatars.Get then
			local rows = Osi.DB_Avatars:Get(nil)
			if rows then
				for _, r in ipairs(rows) do
					if r and r[1] then
						add(r[1])
					end
				end
			end
		end
	end)

	-- 4. Fallback: check Origin characters (Fane, Ifan, Lohse, Red Prince, Sebille, Beast)
	local origins = {
		"S_Player_Fane_02a77f1f-872b-49ca-91ab-32098c443beb",
		"S_Player_Ifan_ad9a3327-4456-42a7-9bf4-7ad60cc9e54f",
		"S_Player_Lohse_bb932b13-8ebf-4ab4-aac0-83e6924e4295",
		"S_Player_RedPrince_a26a1efb-cdc8-4cf3-a7b2-b2f9544add6f",
		"S_Player_Sebille_c8d55eaf-e4eb-466a-8f0d-6a9447b5b24c",
		"S_Player_Beast_f25ca124-a4d2-427b-af62-df66df41a978",
	}
	for _, og in ipairs(origins) do
		pcall(function()
			if Osi.CharacterIsPartyMember(og) == 1 or Osi.CharacterIsPlayer(og) == 1 then
				add(og)
			end
		end)
	end

	-- 5. Include the host character even when the party databases are unavailable.
	pcall(function()
		local host = Osi.CharacterGetHostCharacter()
		if host and host ~= "" then
			add(host)
		end
	end)

	-- Preserve active players missing from the databases if the engine still
	-- recognizes them. A saved mode alone cannot keep a dismissed companion.
	for g, mode in pairs(AutoLoot.State or {}) do
		if mode ~= MODE_OFF and AutoLoot.IsPlayerOrPartyMember(g, true) then
			add(g)
		end
	end

	-- 7. Last resort fallback: scan all character entities when the databases are empty.
	if #list == 0 then
		pcall(function()
			local ok, allChars = pcall(Ext.Entity.GetAllCharacters)
			if ok and allChars then
				for _, character in pairs(allChars) do
					local g = character and (character.MyGuid or character.Guid)
					if g and g ~= "" then
						local isPlayer = false
						pcall(function()
							isPlayer = (Osi.CharacterIsPlayer(g) == 1)
						end)
						if not isPlayer then
							pcall(function()
								isPlayer = (Osi.CharacterIsPartyMember(g) == 1)
							end)
						end
						if isPlayer then
							add(g)
						end
					end
				end
			end
		end)
	end

	AutoLoot.LastPlayerCacheRefresh = now
	AutoLoot.CachedPlayers = list
	return #list > 0
end

local function GetCachedPlayers()
	return AutoLoot.CachedPlayers or {}
end
local function GetAnyActivePlayerGuid()
	pcall(RefreshPlayerCache)
	local players = GetCachedPlayers()
	local filterCurrent = AutoLoot.WorldReady == true
	for _, g in ipairs(players) do
		if
			g
			and g ~= ""
			and tostring(g):lower() ~= "s_player"
			and not IsCharacterDeadSafe(g)
			and (not filterCurrent or IsLivingCurrentPartyMember(g))
		then
			local m = AutoLoot.State[g]
			if m and m ~= MODE_OFF then
				return g
			end
		end
	end
	for g, m in pairs(AutoLoot.State or {}) do
		if
			m
			and m ~= MODE_OFF
			and tostring(g):lower() ~= "s_player"
			and not IsCharacterDeadSafe(g)
			and (not filterCurrent or IsLivingCurrentPartyMember(g))
		then
			return g
		end
	end
	for _, g in ipairs(players) do
		if
			g
			and g ~= ""
			and tostring(g):lower() ~= "s_player"
			and not IsCharacterDeadSafe(g)
			and (not filterCurrent or IsLivingCurrentPartyMember(g))
		then
			return g
		end
	end
	return nil
end

local function GetPartyLeaderGuid()
	local g = GetAnyActivePlayerGuid()
	if g and tostring(g):lower() ~= "s_player" then
		return g
	end
	local players = GetCachedPlayers()
	local filterCurrent = AutoLoot.WorldReady == true
	for _, p in ipairs(players) do
		if
			p
			and p ~= ""
			and tostring(p):lower() ~= "s_player"
			and not IsCharacterDeadSafe(p)
			and (not filterCurrent or IsLivingCurrentPartyMember(p))
		then
			return p
		end
	end
	return nil
end

function IsPlayerOrPartyMember(g, requireCurrent)
	if IsNullGuid(g) then
		return false
	end
	local norm = NormalizeGuid(g)
	-- Prefer the engine's current party state over cached GUIDs. CachedPlayers
	-- can still contain dismissed companions, who must not count for ownership,
	-- wares authorization, routing, or container protection. Only trust the
	-- engine query once a level is active: during early load every Osi party
	-- query can return 0 for a real companion and would reject valid transfers.
	local partyStateReady = false
	pcall(function()
		partyStateReady = (AutoLoot.WorldReady == true) or (AutoLoot.HasActiveLevel and AutoLoot.HasActiveLevel())
	end)
	local leader = nil
	if requireCurrent then
		pcall(function()
			leader = Osi.CharacterGetHostCharacter()
		end)
		if not IsNullGuid(leader) and NormalizeGuid(leader) == norm then
			return true
		end
	elseif type(GetPartyLeaderGuid) == "function" then
		pcall(function()
			leader = GetPartyLeaderGuid()
		end)
	end
	if (partyStateReady or requireCurrent) and not IsNullGuid(leader) and NormalizeGuid(leader) ~= norm then
		local okParty, inParty = pcall(function()
			return Osi.CharacterIsInPartyWith(leader, g)
		end)
		if okParty and inParty == 1 then
			return true
		end
		if okParty and inParty == 0 and norm and norm ~= g then
			local okNorm, inPartyNorm = pcall(function()
				return Osi.CharacterIsInPartyWith(leader, norm)
			end)
			if okNorm and inPartyNorm == 1 then
				return true
			end
		end
		if okParty and inParty == 0 and not requireCurrent then
			-- Some SE builds expose only CharacterIsPartyMember/CharacterIsPlayer
			-- for companions, and CharacterIsInPartyWith can return 0 for a
			-- valid companion. Check both GUID forms before rejecting, but do
			-- not fall through to the cached players here: the cache can still
			-- contain dismissed companions.
			local function isPartyQuery(fn, x)
				local qok, value = pcall(fn, x)
				return qok and value == 1
			end
			if
				isPartyQuery(Osi.CharacterIsPartyMember, g)
				or (norm and norm ~= g and isPartyQuery(Osi.CharacterIsPartyMember, norm))
				or isPartyQuery(Osi.CharacterIsPlayer, g)
				or (norm and norm ~= g and isPartyQuery(Osi.CharacterIsPlayer, norm))
			then
				return true
			end
			return false
		end
	end
	if not requireCurrent then
		if
			(AutoLoot.State[g] ~= nil and AutoLoot.State[g] ~= 0)
			or (norm and AutoLoot.State[norm] ~= nil and AutoLoot.State[norm] ~= 0)
		then
			return true
		end
		if AutoLoot.CachedPlayers then
			for _, pg in ipairs(AutoLoot.CachedPlayers) do
				if pg == g or (norm and pg == norm) then
					return true
				end
			end
		end
	end
	local v = 0
	pcall(function()
		v = Osi.CharacterIsPlayer(g)
	end)
	if v == 1 then
		return true
	end
	if norm and norm ~= g then
		pcall(function()
			v = Osi.CharacterIsPlayer(norm)
		end)
		if v == 1 then
			return true
		end
	end
	pcall(function()
		v = Osi.CharacterIsPartyMember(g)
	end)
	if v == 1 then
		return true
	end
	if norm and norm ~= g then
		pcall(function()
			v = Osi.CharacterIsPartyMember(norm)
		end)
		if v == 1 then
			return true
		end
	end
	if not requireCurrent and leader and leader ~= g then
		pcall(function()
			v = Osi.CharacterIsInPartyWith(leader, g)
		end)
		if v == 1 then
			return true
		end
	end
	return false
end

-- A recipient must be both currently in the party and alive. CachedPlayers is
-- refreshed from the party DBs but can briefly retain a dismissed companion,
-- and it intentionally includes dead members so their state is not lost.
--
-- Deliberately do not use CharacterIsInPartyWith() here: Loot.lua documents
-- that it can return 0 for a valid companion and collapse a four-member party.
-- CharacterIsPartyMember/CharacterIsPlayer are the authoritative membership
-- queries; host is accepted explicitly.
local function IsLivingCurrentPartyMember(g)
	if not g or g == "" or IsNullGuid(g) then
		return false
	end
	if IsCharacterDeadSafe(g) then
		return false
	end
	local norm = NormalizeGuid(g) or g
	local host = nil
	pcall(function()
		host = Osi.CharacterGetHostCharacter()
	end)
	if not IsNullGuid(host) and NormalizeGuid(host) == norm then
		return true
	end
	local function isPlayerOrMember(x)
		local v = 0
		pcall(function()
			v = Osi.CharacterIsPlayer(x)
		end)
		if v == 1 then
			return true
		end
		v = 0
		pcall(function()
			v = Osi.CharacterIsPartyMember(x)
		end)
		return v == 1
	end
	if isPlayerOrMember(g) then
		return true
	end
	if norm ~= g and isPlayerOrMember(norm) then
		return true
	end
	return false
end
AutoLoot.IsLivingCurrentPartyMember = IsLivingCurrentPartyMember
_G.IsLivingCurrentPartyMember = IsLivingCurrentPartyMember

local NOT_GOLD_CURRENCY_KEYWORDS = {
	"ring",
	"necklace",
	"amulet",
	"belt",
	"key",
	"arm_",
	"wpn_",
	"armor",
	"armour",
	"shield",
	"helmet",
	"boots",
	"gloves",
	"sword",
	"axe",
	"mace",
	"dagger",
	"bow",
	"crossbow",
	"wand",
	"staff",
	"spear",
	"ore",
	"ingot",
	"bar",
	"cup",
	"chalice",
	"plate",
	"dish",
	"vase",
	"statue",
	"goblet",
	"pitcher",
	"pot",
	"chest",
	"barrel",
	"crate",
	"box",
}

local UUID_EXACT = "^[0-9a-fA-F]+%-[0-9a-fA-F]+%-[0-9a-fA-F]+%-[0-9a-fA-F]+%-[0-9a-fA-F]+$"

function SafeGetItemEntity(g)
	if not g or g == "" then
		return nil
	end
	if type(g) == "userdata" then
		if g.Stats or g.ItemType or g.MyGuid then
			return g
		end
		return nil
	end
	if type(g) ~= "string" and type(g) ~= "number" then
		return nil
	end
	if IsDeadGuid(g) then
		return nil
	end
	if not HasActiveLevel() then
		return nil
	end

	local ok, e = pcall(Ext.Entity.GetItem, g)
	if ok and e and e.MyGuid then
		return e
	end

	local norm = NormalizeGuid(g)
	if norm and norm ~= g then
		local ok2, e2 = pcall(Ext.Entity.GetItem, norm)
		if ok2 and e2 and e2.MyGuid then
			return e2
		end
	end
	return nil
end

function SafeGetCharacterEntity(g)
	if not g or g == "" then
		return nil
	end
	if type(g) == "userdata" then
		if g.Character or g.Stats or g.MyGuid then
			return g
		end
		return nil
	end
	if type(g) ~= "string" and type(g) ~= "number" then
		return nil
	end
	if IsDeadGuid(g) then
		return nil
	end
	if not HasActiveLevel() then
		return nil
	end

	if g == "S_Player" or tostring(g):lower() == "s_player" then
		if AutoLoot.CachedPlayers and AutoLoot.CachedPlayers[1] then
			g = AutoLoot.CachedPlayers[1]
		else
			return nil
		end
	end

	local ok, e = pcall(Ext.Entity.GetCharacter, g)
	if ok and e and e.MyGuid then
		return e
	end

	local norm = NormalizeGuid(g)
	if norm and norm ~= g then
		local ok2, e2 = pcall(Ext.Entity.GetCharacter, norm)
		if ok2 and e2 and e2.MyGuid then
			return e2
		end
	end
	return nil
end

local function SafeGetGameObjectEntity(g)
	if not g or g == "" then
		return nil
	end
	if type(g) == "userdata" then
		return g
	end
	if type(g) ~= "string" then
		return nil
	end
	if not HasActiveLevel() then
		return nil
	end
	local norm = NormalizeGuid(g)
	local target = (norm and #norm == 36 and norm:match(UUID_EXACT)) and norm or nil
	if not target then
		return nil
	end
	local ok, e = pcall(Ext.Entity.GetGameObject, target)
	if ok and e then
		return e
	end
	return nil
end

-- Native item/wares helpers. These use only Script Extender (Ext.*) and native
-- Osiris (Osi.*) APIs, so wares marking and book/read handling work without
-- EpipEncounters. Epip's _G.Item helpers are used only as an optional fallback
-- when they are already loaded by another mod.
local function NativeItemGet(guidOrNetID)
	if guidOrNetID == nil or guidOrNetID == "" then
		return nil
	end
	if type(guidOrNetID) == "userdata" then
		if guidOrNetID.MyGuid or guidOrNetID.Stats or guidOrNetID.ItemType then
			return guidOrNetID
		end
		return nil
	end
	if type(guidOrNetID) ~= "string" and type(guidOrNetID) ~= "number" then
		return nil
	end

	local ok, ent = pcall(Ext.Entity.GetItem, guidOrNetID)
	if ok and ent then
		return ent
	end

	local norm = NormalizeGuid(guidOrNetID)
	if norm and norm ~= guidOrNetID then
		local ok2, ent2 = pcall(Ext.Entity.GetItem, norm)
		if ok2 and ent2 then
			return ent2
		end
	end

	local ok3, ent3 = pcall(Ext.Entity.Get, guidOrNetID)
	if ok3 and ent3 then
		return ent3
	end

	if norm and norm ~= guidOrNetID then
		local ok4, ent4 = pcall(Ext.Entity.Get, norm)
		if ok4 and ent4 then
			return ent4
		end
	end
	return nil
end

local function NativeItemOwner(ent, guid)
	-- GetInventoryOwner may return the top-level character, so prefer the
	-- immediate parent when refreshing an item inside a bag.
	local owner = nil
	if guid then
		pcall(function()
			owner = Osi.NRD_ItemGetParent(guid)
		end)
	end
	if IsNullGuid(owner) then
		pcall(function()
			owner = Osi.GetInventoryOwner(guid or ent)
		end)
	end
	if not IsNullGuid(owner) then
		return owner
	end
end

-- Mirrors Epip's native wares implementation:
--   item.DontAddToHotbar = isWares
--   Osi.ItemToInventory(item, owner, item.Amount, 0, 0) to refresh the entry
--   item.ForceClientSync = true
--   item.InPartyInventory = false (needed for the UI wares category)
local function RunItemInventoryMove(guid, move)
	if not guid then
		return pcall(move)
	end
	local norm = NormalizeGuid(guid) or guid
	AutoLoot.IsAutoLootMoving = AutoLoot.IsAutoLootMoving or {}
	local moving = AutoLoot.IsAutoLootMoving
	local previous = moving[norm]
	moving[norm] = true
	local ok, result = pcall(move)
	moving[norm] = previous
	return ok, result
end
AutoLoot.RunItemInventoryMove = RunItemInventoryMove

local function NativeItemSetMarkedAsWares(itemOrGuid, isWares)
	local mark = (isWares ~= false)
	local ent = NativeItemGet(itemOrGuid)
	local guid = nil
	if type(itemOrGuid) == "string" then
		guid = itemOrGuid
	end
	if ent and ent.MyGuid then
		guid = ent.MyGuid
	end

	local applied = false
	if ent then
		local flagOk = pcall(function()
			ent.DontAddToHotbar = mark
			ent.ForceClientSync = true
			-- InPartyInventory=false is the "newly received" border suppression
			-- required for the wares category. Restore it when clearing.
			ent.InPartyInventory = not mark
		end)
		-- DontAddToBottomBar is the authoritative wares flag read by the
		-- inventory UI. DontAddToHotbar alone is also set on quest items and
		-- equipment, so set both and keep them in sync.
		pcall(function()
			ent.DontAddToBottomBar = mark
		end)
		local bottomOk = false
		if ent.Flags then
			bottomOk = pcall(function()
				ent.Flags["DontAddToBottomBar"] = mark
			end)
		end
		applied = (flagOk or bottomOk) and true or applied

		local owner = NativeItemOwner(ent, guid)
		if owner and owner ~= "" then
			local amount = 1
			pcall(function()
				amount = ent.Amount or 1
			end)
			if type(amount) ~= "number" or amount < 1 then
				amount = 1
			end
			local readded = RunItemInventoryMove(guid, function()
				Osi.ItemToInventory(ent, owner, amount, 0, 0)
			end)
			if not readded and guid then
				-- Some Script Extender builds reject entity arguments here;
				-- retry with the item GUID.
				RunItemInventoryMove(guid, function()
					Osi.ItemToInventory(guid, owner, amount, 0, 0)
				end)
			end
		end
	end

	if guid and mark then
		pcall(function()
			Osi.SetTag(guid, "PIP_ITEMTAGGING_WARES")
		end)
	end

	if not applied and type(_G.Item) == "table" and type(_G.Item.SetMarkedAsWares) == "function" then
		local target = ent or guid
		if target then
			pcall(_G.Item.SetMarkedAsWares, target, mark)
		end
	end
	return applied
end

local function NativeItemIsMarkedAsWares(itemOrGuid)
	local ent = NativeItemGet(itemOrGuid)
	if ent then
		local marked = false
		pcall(function()
			-- This is the authoritative wares flag used by EpipEncounters and
			-- the vanilla inventory UI. DontAddToHotbar is only a side effect
			-- and is also set on ordinary items (quest objects, wands), so
			-- treating it as "wares" made the client scan report equipment.
			if ent.Flags then
				local bottom = ent.Flags["DontAddToBottomBar"]
				if bottom == true or bottom == 1 then
					marked = true
				end
			end
		end)
		if marked then
			return true
		end
	end

	if type(_G.Item) == "table" and type(_G.Item.IsMarkedAsWares) == "function" then
		local ok, res = pcall(_G.Item.IsMarkedAsWares, ent or itemOrGuid)
		if ok and res == true then
			return true
		end
	end
	return false
end

AutoLoot.NativeItem = AutoLoot.NativeItem
	or {
		Get = NativeItemGet,
		SetMarkedAsWares = NativeItemSetMarkedAsWares,
		IsMarkedAsWares = NativeItemIsMarkedAsWares,
		Owner = NativeItemOwner,
	}

local function UpdatePartyCarryWeight()
	if not Ext.ExtraData then
		return
	end
	local GetCfg = AutoLoot.GetPlayerSettings
	if not GetCfg then
		return
	end

	-- Never derive the party cap from an empty cache. GameStateChanged clears
	-- CachedPlayers on pause/menu/dialog, and falling back to DEFAULT_PLAYER_CONFIG
	-- would silently reset a custom 900 kg+ cap while the settings dialog is
	-- open. Refresh once, then leave the engine value untouched if the party is
	-- still unknown.
	local players, seen = {}, {}
	local strictCurrent = AutoLoot.WorldReady == true
	local livingCheck = AutoLoot.IsLivingCurrentPartyMember or _G.IsLivingCurrentPartyMember
	local function addPlayer(p)
		if not p or p == "" or tostring(p):lower() == "s_player" then
			return
		end
		local norm = NormalizeGuid(p) or p
		if #norm ~= 36 or seen[norm] then
			return
		end
		if strictCurrent and livingCheck and not livingCheck(norm) then
			return
		end
		seen[norm] = true
		players[#players + 1] = norm
	end
	local function collectPlayers()
		local source = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
			or (_G.GetCachedPlayers and _G.GetCachedPlayers())
			or AutoLoot.CachedPlayers
			or {}
		for _, p in ipairs(source) do
			addPlayer(p)
		end
	end
	collectPlayers()
	if #players == 0 and RefreshPlayerCache then
		pcall(RefreshPlayerCache, true)
		collectPlayers()
	end
	if #players == 0 then
		return
	end

	local maxBoost = 0
	local hasAny = false
	for _, p in ipairs(players) do
		local cfg = GetCfg(p)
		if cfg and cfg.CARRY_WEIGHT_BOOST ~= nil then
			hasAny = true
			if cfg.CARRY_WEIGHT_BOOST > maxBoost then
				maxBoost = cfg.CARRY_WEIGHT_BOOST
			end
		end
	end
	if not hasAny then
		return
	end
	Ext.ExtraData["CarryWeightBase"] = math.max(0, maxBoost)
	if (Ext.ExtraData["CarryWeightPerStr"] or 0) < 10000 then
		Ext.ExtraData["CarryWeightPerStr"] = 10000
	end
end
AutoLoot.UpdatePartyCarryWeight = UpdatePartyCarryWeight
_G.UpdatePartyCarryWeight = UpdatePartyCarryWeight

-- Settings sync and status events use the same party-wide limit.
local function ClearObsoleteEncumbrance(charGuid, status)
	if not IsPlayerOrPartyMember(charGuid, true) then
		return
	end
	if not AutoLoot.GetCarriedWeight or not AutoLoot.GetCarryCapacity then
		return
	end
	-- Vanilla Standard uses CARRY_WEIGHT_BOOST=0, so CarryWeightBase is 0.
	-- Requiring a positive base skipped this cleanup and left stale
	-- ENCUMBERED/OVERENCUMBERED statuses even though capacity is per Strength.
	AutoLoot.InvalidateCarriedWeight()
	local carried, weightKnown = AutoLoot.GetCarriedWeight(charGuid)
	local capacity = AutoLoot.GetCarryCapacity(charGuid)
	if not weightKnown or not capacity or carried > capacity then
		return
	end
	if status then
		pcall(Osi.RemoveStatus, charGuid, status)
	else
		pcall(Osi.RemoveStatus, charGuid, "ENCUMBERED")
		pcall(Osi.RemoveStatus, charGuid, "OVERENCUMBERED")
	end
end
AutoLoot.ClearObsoleteEncumbrance = ClearObsoleteEncumbrance

local function GetAnyTemplate(guid)
	local e = SafeGetItemEntity(guid)
	if e then
		local tmpl = nil
		pcall(function()
			tmpl = e.CurrentTemplate
		end)
		if tmpl then
			return tmpl, "item.CurrentTemplate"
		end
		pcall(function()
			tmpl = e.RootTemplate
		end)
		if tmpl then
			return tmpl, "item.RootTemplate"
		end
	end
	local name = AutoLoot.SafeGetTemplate(guid)
	if name ~= "" then
		local tmpl = nil
		pcall(function()
			tmpl = Ext.Template.GetRootTemplate(name)
		end)
		if tmpl then
			return tmpl, "Ext.Template.GetRootTemplate"
		end
	end
	return nil, "nil"
end

local function HasUseAction(guid, actionType)
	local tmpl = GetAnyTemplate(guid)
	if not tmpl then
		return false
	end
	local actions = nil
	pcall(function()
		actions = tmpl.OnUsePeaceActions
	end)
	if type(actions) ~= "table" then
		return false
	end
	for _, action in ipairs(actions) do
		if action.Type == actionType then
			return true
		end
	end
	return false
end

local UnlockedContainers = AutoLoot.UnlockedContainers or {}
_G.UnlockedContainers = UnlockedContainers
AutoLoot.UnlockedContainers = UnlockedContainers

local function IsContainerLocked(g)
	if not g or g == "" then
		return false
	end
	local norm = NormalizeGuid(g)
	-- 1. Check Osiris ItemIsLocked (definitive state: 1 = locked, 0 = unlocked)
	local osiResult = nil
	pcall(function()
		local r = Osi.ItemIsLocked(g)
		if r ~= nil then
			osiResult = r
		end
	end)
	if osiResult == nil and norm and norm ~= g then
		pcall(function()
			local r = Osi.ItemIsLocked(norm)
			if r ~= nil then
				osiResult = r
			end
		end)
	end

	if osiResult ~= nil then
		if osiResult == 1 or osiResult == true then
			UnlockedContainers[g] = nil
			if norm then
				UnlockedContainers[norm] = nil
			end
			return true
		else
			return false
		end
	end

	-- Fallback ONLY if Osiris has no record of this entity at all
	if UnlockedContainers[g] or (norm and UnlockedContainers[norm]) then
		return false
	end
	local isLocked = false
	local it = SafeGetItemEntity(g) or (norm and SafeGetItemEntity(norm))
	if it then
		pcall(function()
			if type(it.LockLevel) == "number" and it.LockLevel ~= 0 then
				isLocked = true
			end
			if it.Stats and type(it.Stats.LockLevel) == "number" and it.Stats.LockLevel ~= 0 then
				isLocked = true
			end
		end)
	end
	return isLocked
end

local function MatchesKeywordSet(guid, keywords)
	if not keywords or #keywords == 0 then
		return false
	end
	local sId = ""
	local e = SafeGetItemEntity(guid)
	if e then
		pcall(function()
			sId = tostring(e.StatsId or ""):lower()
		end)
	end
	local tmpl = AutoLoot.SafeGetTemplate(guid):lower()
	local combined = sId .. " " .. tmpl
	for _, kw in ipairs(keywords) do
		local kwLower = tostring(kw):lower()
		if kwLower ~= "" and combined:find(kwLower, 1, true) then
			return true
		end
	end
	return false
end

local function ApplyStatusSafe(t, s, d, f)
	if not t or not s then
		return
	end
	pcall(function()
		Osi.ApplyStatus(t, s, d, f)
	end)
end
local function RemoveStatusSafe(t, s)
	if not t or not s then
		return
	end
	pcall(function()
		Osi.RemoveStatus(t, s)
	end)
end
local function IsSneaking(g)
	local ok, value = pcall(Osi.HasActiveStatus, g, STATUS_SNEAK)
	return ok and value == 1
end
local function RestoreSneaking(g)
	pcall(function()
		Osi.ApplyStatus(g, STATUS_SNEAK, -1.0, 0)
	end)
end
local function TryRestoreSneakOnce(g)
	local norm = (NormalizeGuid and NormalizeGuid(g)) or g
	LastSkillUse[g] = nil
	LastSkillUse[norm] = nil
	if IsSneaking(g) then
		return
	end
	RestoreSneaking(g)
end

local THEFT_CRIMES = { "Steal", "EmptyPocketNoticed", "PickPocketFailed" }
local function SetTheftCrimeEnabled(g, crime, enabled)
	local ok, result = pcall(function()
		if enabled then
			return Osi.CharacterEnableCrime(g, crime)
		end
		return Osi.CharacterDisableCrime(g, crime)
	end)
	return ok and result ~= false
end

local function SetTheftCrimesEnabled(g, enabled)
	local complete = true
	for _, crime in ipairs(THEFT_CRIMES) do
		if not SetTheftCrimeEnabled(g, crime, enabled) then
			complete = false
		end
	end
	return complete
end

local function GetCurrentLevelKey()
	local key = nil
	pcall(function()
		local level = Ext.Entity.GetCurrentLevel and Ext.Entity.GetCurrentLevel()
		if level then
			if type(level) == "string" or type(level) == "number" then
				key = tostring(level)
			else
				key = level.MyGuid or level.Guid
			end
		end
	end)
	if not key or key == "" then
		return nil
	end
	return tostring(key)
end

local function CrimeSuppress(g)
	local state = AutoLoot.GetSaveState()
	local affected = state.AffectedNpcs or {}
	state.AffectedNpcs = affected
	local levelKey = GetCurrentLevelKey()
	local function Suppress(guid)
		local key = NormalizeGuid(guid) or guid
		if affected[key] == true then
			-- Older saves recorded the NPC without recording which reactions changed.
			local legacy = { __level = levelKey }
			for _, crime in ipairs(THEFT_CRIMES) do
				legacy[crime] = true
			end
			affected[key] = legacy
			return
		end
		local changed = affected[key] or {}
		local hasCrime = false
		for _, crime in ipairs(THEFT_CRIMES) do
			if changed[crime] then
				hasCrime = true
			else
				local ok, enabled = pcall(Osi.CharacterIsCrimeEnabled, guid, crime)
				if ok and (enabled == true or enabled == 1) and SetTheftCrimeEnabled(guid, crime, false) then
					changed[crime] = true
					hasCrime = true
				end
			end
		end
		if hasCrime then
			changed.__level = levelKey
			affected[key] = changed
		end
	end
	local hasPosition, px, py, pz = pcall(Osi.GetPosition, g)
	if not hasPosition or not px or not py or not pz then
		return
	end
	Suppress(g)
	local ok, chars = pcall(Ext.Entity.GetCharacterGuidsAroundPosition, px, py, pz, 25.0)
	if not ok or not chars then
		return
	end
	for _, guid in pairs(chars) do
		if guid then
			Suppress(guid)
		end
	end
end
local function CrimeSuppressThrottled(g)
	local now = Ext.Utils.MonotonicTime()
	local last = LastCrimeSuppress[g] or 0
	if (now - last) < CONFIG.CRIME_SUPPRESS_INTERVAL then
		return
	end
	LastCrimeSuppress[g] = now
	CrimeSuppress(g)
end
local function CrimeRestoreAll(retries)
	local affected = AutoLoot.GetSaveState().AffectedNpcs
	if not affected then
		return
	end
	local failed = false
	local currentLevel = GetCurrentLevelKey()
	for g in pairs(affected) do
		local changed = affected[g]
		if changed == true then
			changed = {}
			for _, crime in ipairs(THEFT_CRIMES) do
				changed[crime] = true
			end
			changed.__level = currentLevel
			affected[g] = changed
		end
		if type(changed) ~= "table" then
			affected[g] = nil
		else
			local ok, exists = pcall(Osi.ObjectExists, g)
			if ok and exists == 1 then
				for crime in pairs(changed) do
					if string.sub(tostring(crime), 1, 2) ~= "__" then
						if SetTheftCrimeEnabled(g, crime, true) then
							changed[crime] = nil
						else
							failed = true
						end
					end
				end
				local hasCrimeLeft = false
				for crime in pairs(changed) do
					if string.sub(tostring(crime), 1, 2) ~= "__" then
						hasCrimeLeft = true
						break
					end
				end
				if not hasCrimeLeft then
					affected[g] = nil
				end
			elseif changed.__level and currentLevel and changed.__level == currentLevel then
				-- Same active level, but the NPC no longer exists: the entry is
				-- stale and can never be restored by returning to this region.
				affected[g] = nil
			end
		end
	end
	retries = retries or 0
	if failed and retries < 3 then
		ScheduleCheck(1000, function()
			if AutoLoot.GetSaveState().AffectedNpcs ~= affected then
				return
			end
			for g, mode in pairs(AutoLoot.State or {}) do
				if mode == MODE_STEAL and IsPlayerOrPartyMember(g, true) then
					return
				end
			end
			CrimeRestoreAll(retries + 1)
		end)
	end
end

local function GetLuckyCharmLevel(g)
	local now = Ext.Utils.MonotonicTime()
	local c = LuckCache[g]
	if c and (now - c.at) < CONFIG.LUCK_CACHE_TTL then
		return c.value
	end
	local lvl = 0
	local ch = SafeGetCharacterEntity(g)
	if ch and ch.Stats then
		local raw = ch.Stats.Luck
		if type(raw) == "number" and raw > 0 then
			lvl = raw
		end
	end
	LuckCache[g] = { value = lvl, at = now }
	return lvl
end

local function DoesLuckTableExist(t)
	if not CONFIG.VALIDATE_LUCK_TABLES then
		return true
	end
	local cached = LuckTableCache[t]
	if cached ~= nil then
		return cached
	end
	local ok, e = pcall(function()
		return Ext.Stats.TreasureTable.GetLegacy(t)
	end)
	local exists = ok and e ~= nil
	LuckTableCache[t] = exists
	return exists
end
local function GetPartyLuckTable(g)
	local best = 0
	local lvl = GetLuckyCharmLevel(g)
	if lvl > best then
		best = lvl
	end
	for _, pg in ipairs(GetCachedPlayers()) do
		if pg ~= g and IsLivingCurrentPartyMember(pg) then
			local l = GetLuckyCharmLevel(pg)
			if l > best then
				best = l
			end
		end
	end
	if best <= 0 then
		return nil
	end
	for i = best, 1, -1 do
		local t = "Luck" .. i
		if DoesLuckTableExist(t) then
			return t
		end
	end
	return nil
end

-- Export helpers to _G
if _G.Log == nil then
	_G.Log = Log
end
if _G.Short == nil then
	_G.Short = Short
end
_G.FlushLogToFile = FlushLogToFile
if _G.ScheduleCheck == nil then
	_G.ScheduleCheck = ScheduleCheck
end
_G.NormalizeGuid = NormalizeGuid
_G.IsNullGuid = IsNullGuid
_G.IsDeadGuid = IsDeadGuid
_G.MarkDeadGuid = MarkDeadGuid
_G.RefreshPlayerCache = RefreshPlayerCache
if _G.GetCachedPlayers == nil then
	_G.GetCachedPlayers = GetCachedPlayers
end
_G.GetAnyActivePlayerGuid = GetAnyActivePlayerGuid
_G.GetPartyLeaderGuid = GetPartyLeaderGuid
_G.IsPlayerOrPartyMember = IsPlayerOrPartyMember
_G.SafeGetItemEntity = SafeGetItemEntity
_G.SafeGetCharacterEntity = SafeGetCharacterEntity
_G.SafeGetGameObjectEntity = SafeGetGameObjectEntity
_G.GetAnyTemplate = GetAnyTemplate
_G.ApplyStatusSafe = ApplyStatusSafe
_G.RemoveStatusSafe = RemoveStatusSafe
_G.IsSneaking = IsSneaking
_G.RestoreSneaking = RestoreSneaking
_G.TryRestoreSneakOnce = TryRestoreSneakOnce
_G.SetTheftCrimesEnabled = SetTheftCrimesEnabled
_G.CrimeSuppress = CrimeSuppress
_G.CrimeSuppressThrottled = CrimeSuppressThrottled
_G.CrimeRestoreAll = CrimeRestoreAll
_G.GetPartyLuckTable = GetPartyLuckTable
_G.GetLuckyCharmLevel = GetLuckyCharmLevel
_G.DoesLuckTableExist = DoesLuckTableExist
_G.MatchesKeywordSet = MatchesKeywordSet
_G.HasUseAction = HasUseAction
_G.IsContainerLocked = IsContainerLocked
_G.AutoLootNativeItem = AutoLoot.NativeItem
_G.NOT_GOLD_CURRENCY_KEYWORDS = NOT_GOLD_CURRENCY_KEYWORDS

AutoLoot.Log = Log
AutoLoot.Short = Short
AutoLoot.FlushLogToFile = FlushLogToFile
AutoLoot.ScheduleCheck = ScheduleCheck
AutoLoot.NormalizeGuid = NormalizeGuid
AutoLoot.IsNullGuid = IsNullGuid
AutoLoot.IsDeadGuid = IsDeadGuid
AutoLoot.MarkDeadGuid = MarkDeadGuid
AutoLoot.RefreshPlayerCache = RefreshPlayerCache
AutoLoot.GetCachedPlayers = GetCachedPlayers
AutoLoot.GetAnyActivePlayerGuid = GetAnyActivePlayerGuid
AutoLoot.GetPartyLeaderGuid = GetPartyLeaderGuid
AutoLoot.IsPlayerOrPartyMember = IsPlayerOrPartyMember
AutoLoot.SafeGetItemEntity = SafeGetItemEntity
AutoLoot.SafeGetCharacterEntity = SafeGetCharacterEntity
AutoLoot.SafeGetGameObjectEntity = SafeGetGameObjectEntity
AutoLoot.GetAnyTemplate = GetAnyTemplate
AutoLoot.ApplyStatusSafe = ApplyStatusSafe
AutoLoot.RemoveStatusSafe = RemoveStatusSafe
AutoLoot.IsSneaking = IsSneaking
AutoLoot.RestoreSneaking = RestoreSneaking
AutoLoot.TryRestoreSneakOnce = TryRestoreSneakOnce
AutoLoot.SetTheftCrimesEnabled = SetTheftCrimesEnabled
AutoLoot.CrimeSuppress = CrimeSuppress
AutoLoot.CrimeSuppressThrottled = CrimeSuppressThrottled
AutoLoot.CrimeRestoreAll = CrimeRestoreAll
AutoLoot.HasActiveLevel = HasActiveLevel
AutoLoot.GetPartyLuckTable = GetPartyLuckTable
AutoLoot.GetLuckyCharmLevel = GetLuckyCharmLevel
AutoLoot.DoesLuckTableExist = DoesLuckTableExist
AutoLoot.MatchesKeywordSet = MatchesKeywordSet
AutoLoot.HasUseAction = HasUseAction
AutoLoot.IsContainerLocked = IsContainerLocked
AutoLoot.NOT_GOLD_CURRENCY_KEYWORDS = NOT_GOLD_CURRENCY_KEYWORDS
