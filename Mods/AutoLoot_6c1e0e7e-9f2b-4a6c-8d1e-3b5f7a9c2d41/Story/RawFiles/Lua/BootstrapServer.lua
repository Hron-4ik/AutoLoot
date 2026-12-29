-- BootstrapServer.lua
-- AutoLoot main server bootstrap & event dispatcher

_G.AutoLoot = _G.AutoLoot or {}
local AutoLoot = _G.AutoLoot

AutoLoot.State = AutoLoot.State or {}
AutoLoot.LastScan = AutoLoot.LastScan or {}
AutoLoot.LastScanContainer = AutoLoot.LastScanContainer or {}
AutoLoot.LastScanItem = AutoLoot.LastScanItem or {}
AutoLoot.LastScanCorpse = AutoLoot.LastScanCorpse or {}
AutoLoot.OpenedContainers = AutoLoot.OpenedContainers or {}
AutoLoot.SkillsGranted = AutoLoot.SkillsGranted or {}
AutoLoot.MarkedWares = AutoLoot.MarkedWares or {}
AutoLoot.CachedPlayers = nil
AutoLoot.WorldReady = false

-- Require submodules in dependency order
Ext.Require("AutoLoot/Config.lua")
Ext.Require("AutoLoot/Utils.lua")
Ext.Require("AutoLoot/ItemRules.lua")
Ext.Require("AutoLoot/PartyScoring.lua")
Ext.Require("AutoLoot/Filters.lua")
Ext.Require("AutoLoot/Lockpicking.lua")
Ext.Require("AutoLoot/Identification.lua")
Ext.Require("AutoLoot/Loot.lua")
Ext.Require("AutoLoot/Routing.lua")
Ext.Require("AutoLoot/Scanner.lua")
Ext.Require("AutoLoot/Merchant.lua")

local CONFIG = AutoLoot.CONFIG or _G.CONFIG
local MODE_OFF = _G.MODE_OFF or 0
local MODE_NORMAL = _G.MODE_NORMAL or 1
local MODE_STEAL = _G.MODE_STEAL or 2
local SKILL_NORMAL = _G.SKILL_NORMAL or "Shout_AutoLoot_Normal"
local SKILL_STEAL = _G.SKILL_STEAL or "Shout_AutoLoot_Steal"
local STATUS_NORMAL = _G.STATUS_NORMAL or "AUTOLOOT_NORMAL"
local STATUS_STEAL = _G.STATUS_STEAL or "AUTOLOOT_STEAL"

local SETTINGS_DIALOG = "AutoLoot_SettingsMenu"
AutoLoot.AUTO_LOOT_BOOK_NAME = "BOOK_AutoLoot_Settings"
AutoLoot.AUTO_LOOT_BOOK_GUID = "a3f8e7d2-4c1b-4e9a-8d5f-6b2c9a1e7f3d"
AutoLoot.AUTO_LOOT_FULL = "BOOK_AutoLoot_Settings_a3f8e7d2-4c1b-4e9a-8d5f-6b2c9a1e7f3d"

local GetPlayerConfig = AutoLoot.GetPlayerConfig or _G.GetPlayerConfig
local SyncOsirisFlagsForPlayer = AutoLoot.SyncOsirisFlagsForPlayer or _G.SyncOsirisFlagsForPlayer
local GetCachedPlayers = AutoLoot.GetCachedPlayers or _G.GetCachedPlayers
local ScheduleGiveBookToParty

local function HandleSkillToggle(g, sid)
	if sid ~= SKILL_NORMAL and sid ~= SKILL_STEAL then
		return
	end
	local realGuid = NormalizeGuid(g)
	if not realGuid or tostring(g):lower() == "s_player" then
		realGuid = (AutoLoot.GetPartyLeaderGuid and AutoLoot.GetPartyLeaderGuid())
			or (_G.GetPartyLeaderGuid and _G.GetPartyLeaderGuid())
			or (GetCachedPlayers and GetCachedPlayers()[1])
	end
	if realGuid and realGuid ~= "" then
		g = realGuid
	end

	local now = Ext.Utils.MonotonicTime()
	local last = LastToggleUse[g] or 0
	if (now - last) < (CONFIG.TOGGLE_DEBOUNCE or 400) then
		return
	end
	LastToggleUse[g] = now
	LastSkillUse[g] = now
	if sid == SKILL_NORMAL then
		SetAuraMode(g, MODE_NORMAL)
		Log(Short(g) .. " -> NORMAL")
	elseif sid == SKILL_STEAL then
		SetAuraMode(g, MODE_STEAL)
		Log(Short(g) .. " -> STEAL")
	end
end

Ext.Osiris.RegisterListener("CharacterUsedSkill", 4, "after", HandleSkillToggle)

Ext.Osiris.RegisterListener("CharacterStatusRemoved", 3, "after", function(g, sid, _)
	if sid ~= STATUS_SNEAK then
		return
	end
	local norm = (NormalizeGuid and NormalizeGuid(g)) or g
	local last = LastSkillUse[norm] or LastSkillUse[g]
	if not last then
		return
	end
	if (Ext.Utils.MonotonicTime() - last) > CONFIG.STEALTH_WINDOW then
		LastSkillUse[norm] = nil
		LastSkillUse[g] = nil
		return
	end
	TryRestoreSneakOnce(g)
end)

Ext.Events.Tick:Subscribe(function()
	local now = Ext.Utils.MonotonicTime()
	for g, last in pairs(LastSkillUse) do
		if (now - last) > CONFIG.STEALTH_WINDOW then
			LastSkillUse[g] = nil
		end
	end
end)

AutoLoot.RecentlyRemovedFromPlayer = AutoLoot.RecentlyRemovedFromPlayer or {}
_G.RecentlyRemovedFromPlayer = AutoLoot.RecentlyRemovedFromPlayer
local RecentlyRemovedFromPlayer = AutoLoot.RecentlyRemovedFromPlayer

-- Items the player deliberately drops are not re-collected automatically while
-- the current AutoLoot mode stays active. Toggling a mode (or loading a save)
-- clears this list, so a dropped item becomes collectable again on request.
AutoLoot.PlayerDropped = AutoLoot.PlayerDropped or {}
_G.PlayerDropped = AutoLoot.PlayerDropped

-- Suppress callbacks only while our own inventory call is executing.
-- Deferred callbacks still verify where the item actually ended up.
local function AutoLootIsMovingItem(item)
	local moving = AutoLoot.IsAutoLootMoving
	return moving and moving[NormalizeGuid(item) or item] == true
end

local function SafeGetPosition(guid)
	if not guid or guid == "" then
		return nil, nil, nil
	end
	local ok, x, y, z = pcall(Osi.GetPosition, guid)
	if not ok then
		return nil, nil, nil
	end
	return x, y, z
end

local function ScheduleDropCheck(callback)
	local generation = AutoLoot.DropTrackingGeneration
	ScheduleCheck(50, function()
		if generation == AutoLoot.DropTrackingGeneration then
			callback()
		end
	end)
end

Ext.Osiris.RegisterListener("ItemRemovedFromCharacter", 2, "after", function(item, char)
	if not item or item == "" or not char or char == "" then
		return
	end
	local isP = false
	pcall(function()
		isP = (Osi.CharacterIsPlayer(char) == 1)
	end)
	if not isP then
		return
	end

	local norm = NormalizeGuid(item)
	if AutoLootIsMovingItem(item) then
		return
	end

	local now = Ext.Utils.MonotonicTime()
	RecentlyRemovedFromPlayer[item] = now
	if norm and norm ~= item then
		RecentlyRemovedFromPlayer[norm] = now
	end

	ScheduleDropCheck(function()
		local inInv = 1
		pcall(function()
			inInv = Osi.ItemIsInInventory(item) or 1
		end)
		local isDest = 0
		pcall(function()
			isDest = Osi.ItemIsDestroyed(item) or 0
		end)
		if inInv == 0 and isDest == 0 then
			local tNow = Ext.Utils.MonotonicTime()
			DroppedItems[item] = tNow
			AutoLoot.PlayerDropped[item] = true
			if norm and norm ~= item then
				DroppedItems[norm] = tNow
				AutoLoot.PlayerDropped[norm] = true
			end
			LogOnce(
				"dropped:removed:" .. tostring(item),
				"Dropped item tracked (removed from player): " .. tostring(item)
			)
		end
	end)
end)

Ext.Osiris.RegisterListener("ItemDropped", 1, "after", function(item)
	if not item or item == "" or AutoLootIsMovingItem(item) then
		return
	end
	local now = Ext.Utils.MonotonicTime()
	local norm = NormalizeGuid(item)

	local fromPlayer = false
	if RecentlyRemovedFromPlayer[item] and (now - RecentlyRemovedFromPlayer[item]) < 5000 then
		fromPlayer = true
	elseif norm and RecentlyRemovedFromPlayer[norm] and (now - RecentlyRemovedFromPlayer[norm]) < 5000 then
		fromPlayer = true
	end

	-- Distance alone cannot distinguish a player drop from combat/script/NPC
	-- drops near the party. Rely on RecentlyRemovedFromPlayer so world drops
	-- remain collectable.
	if fromPlayer then
		local tDropped = Ext.Utils.MonotonicTime()
		-- A transfer to another inventory briefly fires ItemDropped. Settle for
		-- 50 ms and only blacklist items that really ended up in the world.
		ScheduleDropCheck(function()
			local inInv = 1
			pcall(function()
				inInv = Osi.ItemIsInInventory(item) or 1
			end)
			local isDest = 0
			pcall(function()
				isDest = Osi.ItemIsDestroyed(item) or 0
			end)
			if inInv ~= 0 or isDest ~= 0 then
				return
			end
			DroppedItems[item] = tDropped
			AutoLoot.PlayerDropped[item] = true
			if norm and norm ~= item then
				DroppedItems[norm] = tDropped
				AutoLoot.PlayerDropped[norm] = true
			end
			LogOnce("dropped:item:" .. tostring(item), "Dropped item tracked (ItemDropped): " .. tostring(item))
		end)
	end
end)

Ext.Osiris.RegisterListener("CharacterMovedItem", 2, "after", function(char, item)
	if not item or item == "" or not char or char == "" then
		return
	end
	local isP = false
	pcall(function()
		isP = (Osi.CharacterIsPlayer(char) == 1)
	end)
	if isP then
		local now = Ext.Utils.MonotonicTime()
		local norm = NormalizeGuid(item)
		local wasRemoved = (RecentlyRemovedFromPlayer[item] and (now - RecentlyRemovedFromPlayer[item]) < 5000)
			or (norm and RecentlyRemovedFromPlayer[norm] and (now - RecentlyRemovedFromPlayer[norm]) < 5000)
		if wasRemoved then
			ScheduleDropCheck(function()
				local inInv = 1
				pcall(function()
					inInv = Osi.ItemIsInInventory(item) or 1
				end)
				local isDest = 0
				pcall(function()
					isDest = Osi.ItemIsDestroyed(item) or 0
				end)
				if inInv == 0 and isDest == 0 then
					local tNow = Ext.Utils.MonotonicTime()
					DroppedItems[item] = tNow
					AutoLoot.PlayerDropped[item] = true
					if norm and norm ~= item then
						DroppedItems[norm] = tNow
						AutoLoot.PlayerDropped[norm] = true
					end
					LogOnce(
						"dropped:moved:" .. tostring(item),
						"Dropped item tracked (CharacterMovedItem): " .. tostring(item)
					)
				end
			end)
		end
	end
end)

-- Dropped-item polling lives in Scanner.lua (AutoLoot.PollDroppedItems). Keeping
-- a second copy here meant two pollers over the same InventorySnapshot table and
-- a double inventory scan every second.
AutoLoot.lastDropPoll = 0
Ext.Events.Tick:Subscribe(function()
	if not CONFIG.USE_DROP_POLLING then
		return
	end
	local isReady = AutoLoot.WorldReady == true
	local hasLvl = (AutoLoot and AutoLoot.HasActiveLevel and AutoLoot.HasActiveLevel())
		or (_G.HasActiveLevel and _G.HasActiveLevel())
	if not isReady or not hasLvl then
		return
	end
	if Ext.Osiris.IsCallable and not Ext.Osiris.IsCallable() then
		return
	end

	local now = Ext.Utils.MonotonicTime()
	if (now - AutoLoot.lastDropPoll) < 1000 then
		return
	end
	AutoLoot.lastDropPoll = now
	local poll = (AutoLoot and AutoLoot.PollDroppedItems) or _G.PollDroppedItems
	if poll then
		pcall(poll)
	end
end)

local function DeactivatePlayerMode(guid)
	local norm = NormalizeGuid(guid) or guid
	AutoLoot.SkillsGranted[guid] = nil
	AutoLoot.SkillsGranted[norm] = nil
	LuckCache[guid] = nil
	LuckCache[norm] = nil
	local active = false
	for key, mode in pairs(AutoLoot.State) do
		if NormalizeGuid(key) == norm then
			AutoLoot.State[key] = MODE_OFF
			active = active or mode ~= MODE_OFF
		end
	end
	if active then
		RemoveStatusSafe(guid, STATUS_NORMAL)
		RemoveStatusSafe(guid, STATUS_STEAL)
		for key, mode in pairs(AutoLoot.State) do
			if mode == MODE_STEAL and IsPlayerOrPartyMember(key, true) then
				return
			end
		end
		CrimeRestoreAll()
	end
end

Ext.Osiris.RegisterListener("CharacterDied", 1, "after", function(char)
	DeactivatePlayerMode(char)
	-- A dead member's carry-weight boost no longer counts toward the party
	-- maximum. Refresh after the death event has settled.
	ScheduleCheck(100, function()
		if AutoLoot.UpdatePartyCarryWeight then
			pcall(AutoLoot.UpdatePartyCarryWeight)
		end
	end)
end)

local function SetWorldReady(state)
	AutoLoot.WorldReady = (state == true)
end
SetWorldReady(false)

-- Automatic collection is disarmed on every fresh save/game load. The player
-- must explicitly toggle an AutoLoot mode before the mod touches the world.
-- Region transitions keep the current armed state so travelling does not
-- require a second toggle.
AutoLoot.CollectionArmed = false
AutoLoot.ScanPauseLogged = false
local giveBookCheckPending = false
local function ResetCollectionArm()
	AutoLoot.CollectionArmed = false
	AutoLoot.ScanPauseLogged = false
	-- A flag sync interrupted by an error must not survive a save load.
	AutoLoot.InFlagSync = false
	-- Dialog instances/speakers from before a save/load are stale. Leaving
	-- them set made OnBookUsed think the book menu was already open.
	AutoLoot.CurrentSettingsDialogInstance = nil
	AutoLoot.CurrentSettingsSpeaker = nil
	AutoLoot.SettingsDialogInstances = {}
	AutoLoot.SettingsDialogSpeakers = {}
	AutoLoot.SettingsDialogOpenedAt = nil
	AutoLoot.BookEntityAttempts = 0
	AutoLoot.GiveAttempts = 0
	AutoLoot.BookAddRetries = {}
	AutoLoot.ClearScanWork()
	-- Container and dead-GUID caches are session state too. Clear them before
	-- the next scan instead of waiting for the later SyncAllPlayers reset.
	for _, cache in ipairs({ AutoLoot.EmptyContainers, AutoLoot.ContainerAttempts, AutoLoot.DeadGuids }) do
		if cache then
			for g in pairs(cache) do
				cache[g] = nil
			end
		end
	end
	if AutoLoot.ResetLevelContainers then
		pcall(AutoLoot.ResetLevelContainers)
	end
	if AutoLoot.ResetGardenHarvestState then
		pcall(AutoLoot.ResetGardenHarvestState)
	end
	local clearChecks = AutoLoot.ClearPendingChecks or _G.ClearPendingChecks
	if clearChecks then
		pcall(clearChecks)
		giveBookCheckPending = false
	end
	-- Opened-container persistence has no save identity. Never let GUIDs from
	-- another save suppress loot here; keep the cache session-only.
	if AutoLoot.OpenedContainers then
		for g in pairs(AutoLoot.OpenedContainers) do
			AutoLoot.OpenedContainers[g] = nil
		end
	end
	for g in pairs(AutoLoot.UnlockedContainers) do
		AutoLoot.UnlockedContainers[g] = nil
	end
	-- Wares marks and character modes are session state. Clear them here so
	-- a GUID reused by another save cannot keep an item in the For Sale tab or
	-- make the first toggle behave as if the aura were still active.
	if AutoLoot.State then
		for g in pairs(AutoLoot.State) do
			AutoLoot.State[g] = 0
		end
	end
	-- A save can contain suppressed theft crimes. Restore after clearing the
	-- old callbacks so retries belong to the save being loaded.
	local crimeRestore = AutoLoot.CrimeRestoreAll or _G.CrimeRestoreAll
	if crimeRestore then
		pcall(crimeRestore)
	end
	if AutoLoot.MarkedWares then
		for g in pairs(AutoLoot.MarkedWares) do
			AutoLoot.MarkedWares[g] = nil
		end
	end
	if AutoLoot.ClearContainerBatchFailures then
		AutoLoot.ClearContainerBatchFailures()
	end
	-- Stale "our own tag" markers would suppress the next genuine manual wares
	-- tag on a reused GUID after loading another save.
	if AutoLoot.WaresMarkedByMod then
		for g in pairs(AutoLoot.WaresMarkedByMod) do
			AutoLoot.WaresMarkedByMod[g] = nil
		end
	end
	AutoLoot.MerchantTrade = nil
	-- A dialog instance from before a load is stale too; a stuck flag would make
	-- the distance watchdog skip dismissal forever.
	AutoLoot.MerchantDialogActive = false
	AutoLoot.MerchantDialogInstance = nil
	AutoLoot.MerchantIsSummoned = false
	-- Player-dropped items are ignored until the current mode is toggled or a
	-- fresh save/load starts. A clean ignore list keeps collection predictable.
	ClearDroppedItems()
end

-- Console commands are server-authoritative. A client-side console must not be
-- able to delete or move party items, or change every player's settings.
local function RegisterServerConsoleCommand(name, fn)
	if type(Ext.IsServer) == "function" then
		local ok, isServer = pcall(Ext.IsServer)
		if ok and isServer == false then
			Log("[AutoLoot] Refusing server-only console command outside server: " .. tostring(name))
			return
		end
	end
	if Ext.RegisterConsoleCommand then
		Ext.RegisterConsoleCommand(name, fn)
	end
end

-- Inventory sorting is manual only. Do not schedule SortPartyInventories or the
-- legacy food sweep from load/region events; the player triggers it explicitly
-- from the settings dialog (AutoLoot_SortNow).
if Ext.RegisterConsoleCommand then
	RegisterServerConsoleCommand("autoloot_sort", function()
		local host = nil
		pcall(function()
			host = Osi.CharacterGetHostCharacter()
		end)
		Log("[AutoLoot] manual inventory sort requested by console")
		ScheduleCheck(100, function()
			local sort = AutoLoot.SortParty or _G.SortParty or _G.SortPartyInventories
			if sort then
				pcall(sort, host, true)
			end
		end)
	end)

	-- Read-only overload report. Prints the same numbers the capacity guard
	-- uses, so a silent "it does not work" can be diagnosed without a debugger.
	RegisterServerConsoleCommand("autoloot_capacity", function()
		local leader = nil
		pcall(function()
			leader = Osi.CharacterGetHostCharacter()
		end)
		local list = {}
		pcall(function()
			list = (AutoLoot.GetPartyCandidates and AutoLoot.GetPartyCandidates(leader)) or {}
		end)
		local base, perStr = nil, nil
		pcall(function()
			if Ext.ExtraData then
				base = tonumber(Ext.ExtraData["CarryWeightBase"])
				perStr = tonumber(Ext.ExtraData["CarryWeightPerStr"])
			end
		end)
		local guard = (CONFIG and CONFIG.OVERLOAD_GUARD ~= false) and "on" or "off"
		local function Kg(v)
			if type(v) ~= "number" then
				return "?"
			end
			return string.format("%.1f", v / 1000)
		end
		Log(
			string.format(
				"[AutoLoot][CAPACITY] build=%s base=%sg(%skg) perStr=%sg(%skg) n=%d guard=%s",
				tostring(AutoLoot.LootBuild or "?"),
				tostring(base),
				Kg(base),
				tostring(perStr),
				Kg(perStr),
				#list,
				guard
			)
		)
		for _, g in ipairs(list) do
			local cfg, boost, cap, carried, strength, over = nil, nil, nil, nil, nil, nil
			local dist, og, name, nameHandle = "?", "?", nil, nil
			pcall(function()
				cfg = AutoLoot.GetPlayerSettings(g)
			end)
			if cfg then
				boost = cfg.CARRY_WEIGHT_BOOST
				dist = cfg.SMART_PARTY_DISTRIBUTION and "on" or "off"
				og = (cfg.OVERLOAD_GUARD ~= false) and "on" or "off"
			end
			pcall(function()
				cap = AutoLoot.GetCarryCapacity and AutoLoot.GetCarryCapacity(g)
			end)
			pcall(function()
				carried = AutoLoot.GetCarriedWeight and AutoLoot.GetCarriedWeight(g)
			end)
			pcall(function()
				strength = tonumber(Osi.CharacterGetAttribute(g, "Strength"))
			end)
			pcall(function()
				over = Osi.HasActiveStatus(g, "OVERENCUMBERED")
			end)
			pcall(function()
				name, nameHandle = Osi.CharacterGetDisplayName(g)
			end)
			if name and Ext.L10N and Ext.L10N.GetTranslatedString then
				local resolved = nil
				pcall(function()
					resolved = Ext.L10N.GetTranslatedString(name, name)
				end)
				if resolved and resolved ~= "" then
					name = resolved
				end
			end
			if (not name or tostring(name):find("^ResStr_")) and nameHandle then
				name = nameHandle
			end
			local free = (cap and carried) and (cap - carried) or nil
			Log(
				string.format(
					"[AutoLoot][CAPACITY] %s %s d=%s og=%s b=%sg(%skg) s=%s cap=%sg(%skg) car=%sg(%skg) free=%sg(%skg) over=%s",
					Short(g),
					tostring(name or "?"),
					tostring(dist),
					tostring(og),
					tostring(boost),
					Kg(boost),
					tostring(strength),
					tostring(cap),
					Kg(cap),
					tostring(carried),
					Kg(carried),
					tostring(free),
					Kg(free),
					tostring(over)
				)
			)
		end
		local last = AutoLoot.LastRoute
		if last and last.guid then
			local weight = nil
			pcall(function()
				weight = AutoLoot.GetItemUnitWeight and AutoLoot.GetItemUnitWeight(last.guid)
			end)
			Log(
				string.format(
					"[AutoLoot][CAPACITY] last=%s weight=%s target=%s overload=%s",
					tostring(last.item),
					weight and string.format("%.0f", weight) or "?",
					Short(last.target or ""),
					tostring(last.overload)
				)
			)
		end
		Log("[AutoLoot][CAPACITY] end")
	end)

	-- Removes hidden NPC natural weapons (`_Animals_*`) that already reached a
	-- party inventory. Deletes items, so it is an explicit cleanup command, not
	-- part of the read-only diagnostics.
	RegisterServerConsoleCommand("autoloot_clean_animals", function()
		local removed = 0
		pcall(function()
			local cleanup = AutoLoot.RemoveHiddenNpcTemplateItemsFromParty or _G.RemoveHiddenNpcTemplateItemsFromParty
			if cleanup then
				removed = cleanup() or 0
			end
		end)
		Log("[AutoLoot][HIDDEN] manual cleanup removed " .. tostring(removed) .. " item(s)")
	end)
	RegisterServerConsoleCommand("autoloot_clean_animals_dry", function()
		local would = 0
		pcall(function()
			local cleanup = AutoLoot.RemoveHiddenNpcTemplateItemsFromParty or _G.RemoveHiddenNpcTemplateItemsFromParty
			if cleanup then
				would = cleanup(nil, true) or 0
			end
		end)
		Log("[AutoLoot][HIDDEN] manual dry-run would remove " .. tostring(would) .. " item(s)", true)
	end)

	RegisterServerConsoleCommand("autoloot_clean_hidden", function()
		local removed = 0
		pcall(function()
			local cleanup = AutoLoot.RemoveHiddenNpcTemplateItemsFromParty or _G.RemoveHiddenNpcTemplateItemsFromParty
			if cleanup then
				removed = cleanup() or 0
			end
		end)
		Log("[AutoLoot][HIDDEN] manual cleanup removed " .. tostring(removed) .. " item(s)")
	end)

	-- Read-only diagnostic for hidden/phantom inventory items. Scans party
	-- inventories and nested containers up to six levels, and prints suspicious
	-- entries with forced console output. It never removes anything.
	local function RunHiddenProbe()
		local leader = nil
		pcall(function()
			leader = Osi.CharacterGetHostCharacter()
		end)
		local list = {}
		pcall(function()
			list = AutoLoot.GetPartyCandidates(leader) or {}
		end)
		local scanned, suspicious = 0, 0

		local function scan(owner, isCharacter, depth)
			if depth > 6 then
				return
			end
			local contents = {}
			pcall(function()
				local getter = AutoLoot.GetContainerContents or _G.GetContainerContents
				if getter then
					contents = getter(owner, isCharacter) or {}
				end
			end)
			for _, g in ipairs(contents) do
				scanned = scanned + 1
				local tmpl, item, sid = nil, nil, nil
				pcall(function()
					tmpl = Osi.GetTemplate(g)
				end)
				pcall(function()
					item = (AutoLoot.SafeGetItemEntity or _G.SafeGetItemEntity)(g)
				end)
				local name, custom, display = "", "", ""
				if item then
					pcall(function()
						sid = item.StatsId
					end)
					pcall(function()
						name = tostring(item.Name or "")
					end)
					pcall(function()
						custom = tostring(item.CustomDisplayName or "")
					end)
					pcall(function()
						display = tostring(item.DisplayName or "")
					end)
				end
				local hay = (
					tostring(tmpl or "")
					.. " "
					.. tostring(sid or "")
					.. " "
					.. name
					.. " "
					.. custom
					.. " "
					.. display
				):lower()
				local suspiciousItem = (not tmpl or tostring(tmpl) == "" or not sid or tostring(sid) == "")
					or hay:find("animal", 1, true) ~= nil
					or hay:find("summon", 1, true) ~= nil
					or hay:find("ftj", 1, true) ~= nil
					or tostring(tmpl or ""):sub(1, 1) == "-"
					or tostring(sid or ""):sub(1, 1) == "-"
					or name:sub(1, 1) == "-"
					or custom:sub(1, 1) == "-"
					or display:sub(1, 1) == "-"
				if suspiciousItem then
					suspicious = suspicious + 1
					local tab, group, canMove = "", "", ""
					local stat = nil
					pcall(function()
						stat = Ext.Stats.Get(tostring(sid or tmpl or ""))
					end)
					if stat then
						pcall(function()
							tab = tostring(stat.InventoryTab or "")
						end)
						pcall(function()
							group = tostring(stat.ItemGroup or "")
						end)
					end
					if item then
						pcall(function()
							canMove = tostring(item.CanBeMoved)
						end)
					end
					Log(
						string.format(
							"[AutoLoot][HIDDEN][PROBE] %s tmpl=%s sid=%s name=%s custom=%s display=%s canMove=%s tab=%s group=%s depth=%d",
							tostring(g),
							tostring(tmpl),
							tostring(sid),
							name,
							custom,
							display,
							canMove,
							tab,
							group,
							depth
						),
						true
					)
				end
				if depth < 6 then
					local isCont = false
					pcall(function()
						isCont = (Osi.ItemIsContainer(g) == 1)
					end)
					if isCont then
						scan(g, false, depth + 1)
					end
				end
			end
		end

		for _, owner in ipairs(list) do
			scan(owner, true, 0)
		end
		Log(string.format("[AutoLoot][HIDDEN][PROBE] done scanned=%d suspicious=%d", scanned, suspicious), true)
	end
	RegisterServerConsoleCommand("autoloot_scan_hidden", RunHiddenProbe)
	RegisterServerConsoleCommand("autoloot_hiddenprobe", RunHiddenProbe)
end

-- Diagnostics. `!autoloot_status` prints a compact read-only report and
-- `!autoloot_selftest` runs the same probes with OK/FAIL per subsystem, so a
-- missing binding or an empty party cache is visible without reading the log.
local DIAG_OSIRIS_FUNCS = {
	"ItemToInventory",
	"CharacterUseItem",
	"ItemIsInInventory",
	"ItemIsContainer",
	"ItemIsEquipable",
	"ItemIsStoryItem",
	"IsTagged",
	"CharacterGetAttribute",
	"CharacterGetAbility",
	"CharacterHasSkill",
	"CharacterAddSkill",
}

local function DiagLeader()
	local leader = nil
	pcall(function()
		leader = Osi.CharacterGetHostCharacter()
	end)
	if (not leader or leader == "") and GetCachedPlayers then
		local cached = nil
		pcall(function()
			cached = GetCachedPlayers()
		end)
		leader = cached and cached[1] or AutoLoot.CachedPlayers and AutoLoot.CachedPlayers[1]
	end
	return leader
end

local function DiagPartyCounts()
	local cached = {}
	pcall(function()
		cached = (GetCachedPlayers and GetCachedPlayers()) or AutoLoot.CachedPlayers or {}
	end)
	local party = {}
	pcall(function()
		party = (AutoLoot.GetPartyMembers and AutoLoot.GetPartyMembers(nil)) or {}
	end)

	local seen, union = {}, 0
	for _, list in ipairs({ cached, party }) do
		if type(list) == "table" then
			for _, g in pairs(list) do
				if type(g) == "string" and g ~= "" then
					local n = NormalizeGuid(g) or g
					if not seen[n] then
						seen[n] = true
						union = union + 1
					end
				end
			end
		end
	end
	return #cached, #party, union
end

local function DiagInventoryCount(charGuid)
	if not charGuid or charGuid == "" then
		return -1
	end
	local ch = nil
	pcall(function()
		ch = Ext.Entity.GetCharacter(charGuid)
	end)
	if not ch then
		return -1
	end
	local items = nil
	pcall(function()
		items = ch:GetInventoryItems()
	end)
	if type(items) ~= "table" then
		return -1
	end
	return #items
end

local function DiagMissingOsiris()
	local missing = {}
	for _, name in ipairs(DIAG_OSIRIS_FUNCS) do
		if not Osi[name] then
			missing[#missing + 1] = name
		end
	end
	return missing
end

local function DiagConfigFlag(name)
	local value = CONFIG and CONFIG[name]
	if value == nil then
		return "nil"
	end
	return value and "on" or "off"
end

local function RunAutoLootDiagnostics(selftest)
	local prefix = selftest and "[AutoLoot][SELFTEST]" or "[AutoLoot][STATUS]"
	local pass, fail = 0, 0
	local function check(name, fn)
		local ok, res = pcall(fn)
		if ok and res then
			pass = pass + 1
			if selftest then
				Log(prefix .. " OK   " .. name)
			end
		else
			fail = fail + 1
			Log(prefix .. " FAIL " .. name .. (ok and "" or (" (" .. tostring(res) .. ")")))
		end
	end

	local leader = DiagLeader()
	local ready = AutoLoot.WorldReady == true
	local hasLevel = false
	pcall(function()
		hasLevel = AutoLoot.HasActiveLevel and AutoLoot.HasActiveLevel() and true or false
	end)
	local mode = leader and AutoLoot.State and AutoLoot.State[leader] or nil
	local cachedCount, partyCount, unionCount = DiagPartyCounts()
	local invCount = DiagInventoryCount(leader)
	local missing = DiagMissingOsiris()

	Log(
		string.format(
			"%s build=%s armed=%s worldReady=%s hasLevel=%s mode=%s",
			prefix,
			tostring(AutoLoot.LootBuild or "?"),
			tostring(AutoLoot.CollectionArmed == true),
			tostring(ready),
			tostring(hasLevel),
			tostring(mode == nil and "?" or mode)
		)
	)
	Log(
		string.format(
			"%s party cached=%d party=%d union=%d leader=%s",
			prefix,
			cachedCount,
			partyCount,
			unionCount,
			Short(leader or "")
		)
	)
	local languageParts = {}
	for g, lang in pairs(AutoLoot.ClientLanguages or {}) do
		languageParts[#languageParts + 1] = Short(g) .. "=" .. tostring(lang)
	end
	table.sort(languageParts)
	Log(
		string.format(
			"%s languages host=%s clients=%d [%s]",
			prefix,
			tostring(AutoLoot.HostLanguage or "?"),
			#languageParts,
			table.concat(languageParts, ",")
		)
	)
	Log(string.format("%s inventory leaderItems=%d", prefix, invCount))
	Log(
		string.format(
			"%s config distribution=%s accessories=%s gear=%s shields=%s grenades=%s overload=%s garden=%s instantHarvest=%s",
			prefix,
			DiagConfigFlag("SMART_PARTY_DISTRIBUTION"),
			DiagConfigFlag("SMART_ACCESSORY_ROUTING"),
			DiagConfigFlag("SMART_ATTRIBUTE_ROUTING"),
			DiagConfigFlag("SMART_SHIELD_ROUTING"),
			DiagConfigFlag("SMART_GRENADE_ROUTING"),
			DiagConfigFlag("OVERLOAD_GUARD"),
			DiagConfigFlag("AUTO_HARVEST_GARDEN"),
			DiagConfigFlag("GARDEN_INSTANT_HARVEST")
		)
	)
	Log(string.format("%s osirisMissing=%s", prefix, (#missing == 0) and "none" or table.concat(missing, ",")))
	if leader then
		local cfgDiag = AutoLoot.GetPlayerSettings(leader)
		if cfgDiag then
			Log(
				string.format(
					"%s config markWares=%s shareParty=%s bagSorting=%s",
					prefix,
					tostring(cfgDiag.MARK_JUNK_AS_WARES ~= false),
					tostring(cfgDiag.SMART_PARTY_DISTRIBUTION ~= false),
					tostring(cfgDiag.SMART_BAG_SORTING == true)
				)
			)
		end
	end

	if not selftest then
		return
	end

	check("osiris bindings", function()
		return #missing == 0
	end)
	check("world ready or level active", function()
		return ready or hasLevel
	end)
	check("party cache not empty", function()
		return cachedCount > 0
	end)
	check("party candidates (union)", function()
		return unionCount > 0
	end)
	check("leader inventory readable", function()
		return invCount >= 0
	end)
	check("player config merge", function()
		if not GetPlayerConfig then
			return false
		end
		local cfg = AutoLoot.GetPlayerSettings(leader)
		return type(cfg) == "table"
	end)
	check("scanner module", function()
		return type(AutoLoot.RunScan) == "function"
	end)
	check("routing context", function()
		local ctx = AutoLoot.RoutingContext
		if type(ctx) ~= "table" then
			return false
		end
		return type(ctx.FindBestPartyMemberForItem) == "function"
			and type(ctx.GetBestAttributeMember) == "function"
			and type(ctx.GetGearRequiredAttribute) == "function"
			and type(ctx.GetBestAccessoryMember) == "function"
			and type(ctx.GetBestGrenadeMember) == "function"
	end)
	check("settings book template", function()
		return type(AutoLoot.AUTO_LOOT_FULL) == "string" and AutoLoot.AUTO_LOOT_FULL ~= ""
	end)

	Log(string.format("%s summary pass=%d fail=%d", prefix, pass, fail))
end

local function ExplainLastRoute()
	local r = AutoLoot.LastRoute
	if type(r) ~= "table" then
		Log("[AutoLoot][EXPLAIN] no routed item recorded yet")
		return
	end
	local target = tostring(r.target or "")
	local picker = tostring(r.picker or "")
	Log(
		string.format(
			"[AutoLoot][EXPLAIN] item=%s template=%s category=%s",
			tostring(r.item or "?"),
			tostring(r.template or "?"),
			tostring(r.category or "?")
		)
	)
	Log(
		string.format(
			"[AutoLoot][EXPLAIN] picker=%s target=%s%s",
			Short(picker),
			Short(target),
			(target == picker) and " (kept by picker)" or ""
		)
	)
	Log(string.format("[AutoLoot][EXPLAIN] reason=%s", tostring(r.reason or "?")))
end

-- Read-only wares audit + explicit repair for saves affected by the old
-- client flag bug. `autoloot_wares` prints per-character settings and every
-- protected item that still carries a wares mark; `autoloot_fix_wares` clears
-- those stale marks (containers are skipped because re-adding one can spill
-- its contents).
-- Console-safe settings toggle. The Script Extender console has its own Lua
-- state, so `GetPlayerConfig`/`GetPartyLeaderGuid` are not callable there.
-- These commands run inside the mod state and apply one boolean to every
-- cached party member, then persist and re-sync the Osiris flags.
local function ApplySettingToParty(field, value)
	local players = {}
	pcall(function()
		players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
			or (_G.GetCachedPlayers and _G.GetCachedPlayers())
			or {}
	end)
	if #players == 0 then
		local leader = nil
		pcall(function()
			leader = (AutoLoot.GetPartyLeaderGuid and AutoLoot.GetPartyLeaderGuid()) or Osi.CharacterGetHostCharacter()
		end)
		if leader and leader ~= "" then
			table.insert(players, leader)
		end
	end

	local applied = 0
	for _, p in ipairs(players) do
		local cfg = GetPlayerConfig(p)
		if cfg then
			cfg[field] = value
			if field == "SMART_BAG_SORTING" then
				-- Mark this as an explicit choice so LoadSettingsFromFile does
				-- not turn it off again during the one-time migration.
				cfg.SMART_BAG_SORTING_MIGRATION = true
			end
			applied = applied + 1
			if AutoLoot.SyncOsirisFlagsForPlayer then
				pcall(AutoLoot.SyncOsirisFlagsForPlayer, p)
			end
		end
	end
	if AutoLoot.SaveSettingsToFile then
		pcall(AutoLoot.SaveSettingsToFile)
	end
	Log(string.format("[AutoLoot][SETTING] %s=%s applied=%d player(s)", tostring(field), tostring(value), applied))
end

local function RunWaresAudit(fix)
	local prefix = fix and "[AutoLoot][WARES-FIX]" or "[AutoLoot][WARES-AUDIT]"
	local players = {}
	pcall(function()
		players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
			or (_G.GetCachedPlayers and _G.GetCachedPlayers())
			or {}
	end)
	local total, marked, protectedMarked, cleared = 0, 0, 0, 0
	for _, p in ipairs(players) do
		local cfg = AutoLoot.GetPlayerSettings(p)
		local barter = nil
		if AutoLoot.GetBarterLevel then
			pcall(function()
				barter = AutoLoot.GetBarterLevel(p)
			end)
		end
		Log(
			string.format(
				"%s player=%s markWares=%s shareParty=%s bagSorting=%s barter=%s",
				prefix,
				Short(p),
				tostring(cfg and cfg.MARK_JUNK_AS_WARES ~= false),
				tostring(cfg and cfg.SMART_PARTY_DISTRIBUTION ~= false),
				tostring(cfg and cfg.SMART_BAG_SORTING == true),
				tostring(barter)
			)
		)
		local inv = nil
		if AutoLoot.GetAllInventoryItems then
			inv = AutoLoot.GetAllInventoryItems(p, 2)
		end
		if not inv then
			inv = (AutoLoot.GetContainerContents and AutoLoot.GetContainerContents(p, true))
				or (_G.GetContainerContents and _G.GetContainerContents(p, true))
				or {}
		end
		for _, itemGuid in ipairs(inv) do
			total = total + 1
			local isWares = AutoLoot.IsItemMarkedAsWares and AutoLoot.IsItemMarkedAsWares(itemGuid)
			if isWares then
				marked = marked + 1
				local protected, reason = false, nil
				if AutoLoot.IsProtectedFromWaresTransfer then
					-- Audit manual wares marks: unequipped equipment is eligible
					-- now, while equipped gear is still blocked by the transfer.
					protected, reason = AutoLoot.IsProtectedFromWaresTransfer(itemGuid, true)
				end
				if protected then
					protectedMarked = protectedMarked + 1
					local label = "?"
					pcall(function()
						local ent = AutoLoot.NativeItem
								and AutoLoot.NativeItem.Get
								and AutoLoot.NativeItem.Get(itemGuid)
							or nil
						if ent then
							label = tostring(ent.CustomDisplayName or ent.DisplayName or ent.StatsId or "?")
						end
					end)
					Log(
						string.format(
							"%s PROTECTED item=%s name=%s reason=%s",
							prefix,
							Short(itemGuid),
							label,
							tostring(reason)
						)
					)
					if fix and reason ~= "container" and reason ~= "container_contents" and AutoLoot.ClearItemWaresState then
						pcall(AutoLoot.ClearItemWaresState, itemGuid, reason)
						cleared = cleared + 1
					end
				else
					-- Show where a marked item currently is and which member the
					-- transfer would choose. If owner == treasurer the item is
					-- already on the party trader and no inventory move is needed.
					local owner, treasurer = nil, nil
					if AutoLoot.ResolveWaresOwner then
						pcall(function()
							owner = AutoLoot.ResolveWaresOwner(itemGuid)
						end)
					end
					if AutoLoot.GetBestTreasurer and owner and owner ~= "" then
						pcall(function()
							treasurer = AutoLoot.GetBestTreasurer(owner)
						end)
					end
					Log(
						string.format(
							"%s MARKED item=%s owner=%s treasurer=%s same=%s",
							prefix,
							Short(itemGuid),
							Short(owner),
							Short(treasurer),
							tostring(owner and treasurer and owner == treasurer)
						)
					)
				end
			end
		end
	end
	Log(
		string.format(
			"%s summary players=%d items=%d wares=%d protectedWares=%d cleared=%d",
			prefix,
			#players,
			total,
			marked,
			protectedMarked,
			cleared
		)
	)
end

if Ext.RegisterConsoleCommand then
	-- Console diagnostics must stay visible in release builds where DEBUG is
	-- off. Temporarily force debug output for the duration of the command,
	-- then restore the configured value.
	local function RunWithDebugOutput(fn)
		local oldDebug = CONFIG and CONFIG.DEBUG
		if CONFIG then
			CONFIG.DEBUG = true
		end
		local ok, err = pcall(fn)
		if CONFIG then
			CONFIG.DEBUG = oldDebug
		end
		if not ok then
			Log("[AutoLoot] console command failed: " .. tostring(err), true)
		end
	end

	RegisterServerConsoleCommand("autoloot_explain", function()
		RunWithDebugOutput(ExplainLastRoute)
	end)
	RegisterServerConsoleCommand("autoloot_status", function()
		RunWithDebugOutput(function()
			RunAutoLootDiagnostics(false)
		end)
	end)
	RegisterServerConsoleCommand("autoloot_selftest", function()
		RunWithDebugOutput(function()
			RunAutoLootDiagnostics(true)
		end)
	end)
	RegisterServerConsoleCommand("autoloot_wares", function()
		RunWithDebugOutput(function()
			RunWaresAudit(false)
		end)
	end)
	RegisterServerConsoleCommand("autoloot_fix_wares", function()
		RunWithDebugOutput(function()
			RunWaresAudit(true)
		end)
	end)
	-- Test/support toggles. They change every cached party member, not just
	-- the leader, so the share-party and mark-wares paths can be exercised
	-- without raw Lua in the console.
	local settingCommands = {
		{ "autoloot_markwares_on", "MARK_JUNK_AS_WARES", true },
		{ "autoloot_markwares_off", "MARK_JUNK_AS_WARES", false },
		{ "autoloot_shareparty_on", "SMART_PARTY_DISTRIBUTION", true },
		{ "autoloot_shareparty_off", "SMART_PARTY_DISTRIBUTION", false },
		{ "autoloot_bagsorting_on", "SMART_BAG_SORTING", true },
		{ "autoloot_bagsorting_off", "SMART_BAG_SORTING", false },
		{ "autoloot_allowowned_on", "ALLOW_OWNED_CONTAINERS_IN_NORMAL", true },
		{ "autoloot_allowowned_off", "ALLOW_OWNED_CONTAINERS_IN_NORMAL", false },
		{ "autoloot_searchcontainers_on", "SEARCH_CONTAINERS", true },
		{ "autoloot_searchcontainers_off", "SEARCH_CONTAINERS", false },
		{ "autoloot_portablecontainers_on", "PICKUP_PORTABLE_CONTAINERS", true },
		{ "autoloot_portablecontainers_off", "PICKUP_PORTABLE_CONTAINERS", false },
		{ "autoloot_protectstory_on", "PROTECT_STORY_ITEMS", true },
		{ "autoloot_protectstory_off", "PROTECT_STORY_ITEMS", false },
		{ "autoloot_autowares_on", "AUTO_WARES_SELECTED_JUNK", true },
		{ "autoloot_autowares_off", "AUTO_WARES_SELECTED_JUNK", false },
		{ "autoloot_overload_on", "OVERLOAD_GUARD", true },
		{ "autoloot_overload_off", "OVERLOAD_GUARD", false },
		{ "autoloot_accessoryrouting_on", "SMART_ACCESSORY_ROUTING", true },
		{ "autoloot_accessoryrouting_off", "SMART_ACCESSORY_ROUTING", false },
		{ "autoloot_attributerouting_on", "SMART_ATTRIBUTE_ROUTING", true },
		{ "autoloot_attributerouting_off", "SMART_ATTRIBUTE_ROUTING", false },
		{ "autoloot_shieldrouting_on", "SMART_SHIELD_ROUTING", true },
		{ "autoloot_shieldrouting_off", "SMART_SHIELD_ROUTING", false },
		{ "autoloot_grenaderouting_on", "SMART_GRENADE_ROUTING", true },
		{ "autoloot_grenaderouting_off", "SMART_GRENADE_ROUTING", false },
		{ "autoloot_legacyfood_on", "LEGACY_FOOD_SWEEP", true },
		{ "autoloot_legacyfood_off", "LEGACY_FOOD_SWEEP", false },
		{ "autoloot_garden_on", "AUTO_HARVEST_GARDEN", true },
		{ "autoloot_garden_off", "AUTO_HARVEST_GARDEN", false },
		{ "autoloot_instantharvest_on", "GARDEN_INSTANT_HARVEST", true },
		{ "autoloot_instantharvest_off", "GARDEN_INSTANT_HARVEST", false },
	}
	for _, spec in ipairs(settingCommands) do
		local command, field, value = spec[1], spec[2], spec[3]
		RegisterServerConsoleCommand(command, function()
			pcall(ApplySettingToParty, field, value)
		end)
	end
end

local worldReadyNotBefore = 0
local gameStateRunning = true

local function ScheduleWorldReady(delay)
	worldReadyNotBefore = Ext.Utils.MonotonicTime() + (tonumber(delay) or 0)
	ScheduleCheck(delay, function()
		SetWorldReady(true)
		SyncAllPlayers()
		-- The player cache is only valid after WorldReady. Handing the book out
		-- earlier could use a stale cache or miss party members entirely.
		ScheduleGiveBookToParty(500)
	end)
	AutoLoot.ScheduleMerchantCleanup(delay + 1000)
end

Ext.Osiris.RegisterListener("RegionStarted", 1, "after", function()
	AutoLoot.ClearScanWork()
	SetWorldReady(false)
	ScheduleWorldReady(3000)
end)

AutoLoot.lastSkillPoll = 0
Ext.Events.Tick:Subscribe(function()
	local isReady = AutoLoot.WorldReady == true
	local hasLvl = (AutoLoot and AutoLoot.HasActiveLevel and AutoLoot.HasActiveLevel())
		or (_G.HasActiveLevel and _G.HasActiveLevel())
	if not isReady or not hasLvl then
		return
	end

	local now = Ext.Utils.MonotonicTime()
	if (now - AutoLoot.lastSkillPoll) < 2000 then
		return
	end
	AutoLoot.lastSkillPoll = now
	if not AutoLoot.CachedPlayers or #AutoLoot.CachedPlayers == 0 then
		pcall(RefreshPlayerCache)
	end
	for _, g in ipairs(GetCachedPlayers()) do
		if g and not AutoLoot.SkillsGranted[g] then
			if GrantSkillsToPlayer(g) then
				if not AutoLoot.State[g] then
					SetupPlayer(g)
				end
			end
		end
	end
end)

AutoLoot.CurrentSettingsDialogInstance = nil

local LOC = {
	Russian = {
		ON = "Вкл",
		OFF = "Выкл",
		METER = "м",
		KG = "кг",
		Common = "Обычный",
		Uncommon = "Необычный",
		Rare = "Редкий",
		Epic = "Эпический",
		Legendary = "Легендарный",
		Divine = "Божественный",
		Unique = "Уникальный",
		GroundOnly = "Только с земли",
	},
	English = {
		ON = "On",
		OFF = "Off",
		METER = "m",
		KG = "kg",
		Common = "Common",
		Uncommon = "Uncommon",
		Rare = "Rare",
		Epic = "Epic",
		Legendary = "Legendary",
		Divine = "Divine",
		Unique = "Unique",
		GroundOnly = "Ground Only",
	},
	German = {
		ON = "Ein",
		OFF = "Aus",
		METER = "m",
		KG = "kg",
		Common = "Gewöhnlich",
		Uncommon = "Ungewöhnlich",
		Rare = "Selten",
		Epic = "Episch",
		Legendary = "Legendär",
		Divine = "Göttlich",
		Unique = "Einzigartig",
		GroundOnly = "Nur am Boden",
	},
	French = {
		ON = "Activé",
		OFF = "Désactivé",
		METER = "m",
		KG = "kg",
		Common = "Commun",
		Uncommon = "Peu commun",
		Rare = "Rare",
		Epic = "Épique",
		Legendary = "Légendaire",
		Divine = "Divin",
		Unique = "Unique",
		GroundOnly = "Sol uniquement",
	},
	Spanish = {
		ON = "Activado",
		OFF = "Desactivado",
		METER = "m",
		KG = "kg",
		Common = "Común",
		Uncommon = "Poco común",
		Rare = "Raro",
		Epic = "Épico",
		Legendary = "Legendario",
		Divine = "Divino",
		Unique = "Único",
		GroundOnly = "Solo en el suelo",
	},
	Amlatspanish = {
		ON = "Activado",
		OFF = "Desactivado",
		METER = "m",
		KG = "kg",
		Common = "Común",
		Uncommon = "Poco común",
		Rare = "Raro",
		Epic = "Épico",
		Legendary = "Legendario",
		Divine = "Divino",
		Unique = "Único",
		GroundOnly = "Solo en el suelo",
	},
	Italian = {
		ON = "Attivo",
		OFF = "Disattivo",
		METER = "m",
		KG = "kg",
		Common = "Comune",
		Uncommon = "Non comune",
		Rare = "Raro",
		Epic = "Epico",
		Legendary = "Leggendario",
		Divine = "Divino",
		Unique = "Unico",
		GroundOnly = "Solo a terra",
	},
	Polish = {
		ON = "Wł.",
		OFF = "Wył.",
		METER = "m",
		KG = "kg",
		Common = "Zwykły",
		Uncommon = "Niezwykły",
		Rare = "Rzadki",
		Epic = "Epicki",
		Legendary = "Legendarny",
		Divine = "Boski",
		Unique = "Unikatowy",
		GroundOnly = "Tylko z ziemi",
	},
	Chinese = {
		ON = "开启",
		OFF = "关闭",
		METER = "米",
		KG = "kg",
		Common = "普通",
		Uncommon = "精良",
		Rare = "稀有",
		Epic = "史诗",
		Legendary = "传说",
		Divine = "神圣",
		Unique = "独特",
		GroundOnly = "仅地面",
	},
	Chinesetraditional = {
		ON = "開啟",
		OFF = "關閉",
		METER = "米",
		KG = "kg",
		Common = "普通",
		Uncommon = "精良",
		Rare = "稀有",
		Epic = "史詩",
		Legendary = "傳說",
		Divine = "神聖",
		Unique = "獨特",
		GroundOnly = "僅地面",
	},
	Korean = {
		ON = "켜짐",
		OFF = "꺼짐",
		METER = "m",
		KG = "kg",
		Common = "일반",
		Uncommon = "고급",
		Rare = "희귀",
		Epic = "영웅",
		Legendary = "전설",
		Divine = "신성",
		Unique = "고유",
		GroundOnly = "바닥 아이템만",
	},
	Japanese = {
		ON = "オン",
		OFF = "オフ",
		METER = "m",
		KG = "kg",
		Common = "コモン",
		Uncommon = "アンコモン",
		Rare = "レア",
		Epic = "エピック",
		Legendary = "レジェンダリー",
		Divine = "ディバイン",
		Unique = "ユニーク",
		GroundOnly = "地面のみ",
	},
	Portuguesebrazil = {
		ON = "Ativado",
		OFF = "Desativado",
		METER = "m",
		KG = "kg",
		Common = "Comum",
		Uncommon = "Incomum",
		Rare = "Raro",
		Epic = "Épico",
		Legendary = "Lendário",
		Divine = "Divino",
		Unique = "Único",
		GroundOnly = "Apenas no chão",
	},
	Czech = {
		ON = "Zap",
		OFF = "Vyp",
		METER = "m",
		KG = "kg",
		Common = "Běžný",
		Uncommon = "Neobvyklý",
		Rare = "Vzácný",
		Epic = "Epický",
		Legendary = "Legendární",
		Divine = "Božský",
		Unique = "Unikátní",
		GroundOnly = "Pouze na zemi",
	},
	Ukrainian = {
		ON = "Увімк",
		OFF = "Вимк",
		METER = "м",
		KG = "кг",
		Common = "Звичайний",
		Uncommon = "Незвичайний",
		Rare = "Рідкісний",
		Epic = "Епічний",
		Legendary = "Легендарний",
		Divine = "Божественний",
		Unique = "Унікальний",
		GroundOnly = "Тільки з землі",
	},
	Turkish = {
		ON = "Açık",
		OFF = "Kapalı",
		METER = "m",
		KG = "kg",
		Common = "Yaygın",
		Uncommon = "Sıra Dışı",
		Rare = "Nadir",
		Epic = "Destansı",
		Legendary = "Efsanevi",
		Divine = "İlahi",
		Unique = "Eşsiz",
		GroundOnly = "Sadece yerde",
	},
	Vietnamese = {
		ON = "Bật",
		OFF = "Tắt",
		METER = "m",
		KG = "kg",
		Common = "Thường",
		Uncommon = "Không phổ biến",
		Rare = "Hiếm",
		Epic = "Sử thi",
		Legendary = "Huyền thoại",
		Divine = "Thần thánh",
		Unique = "Độc nhất",
		GroundOnly = "Chỉ trên mặt đất",
	},
	Thai = {
		ON = "เปิด",
		OFF = "ปิด",
		METER = "ม.",
		KG = "กก.",
		Common = "ทั่วไป",
		Uncommon = "ไม่ธรรมดา",
		Rare = "หายาก",
		Epic = "มหากาพย์",
		Legendary = "ตำนาน",
		Divine = "ศักดิ์สิทธิ์",
		Unique = "ไม่ซ้ำใคร",
		GroundOnly = "เฉพาะบนพื้น",
	},
	Indonesian = {
		ON = "Nyala",
		OFF = "Mati",
		METER = "m",
		KG = "kg",
		Common = "Umum",
		Uncommon = "Tidak Umum",
		Rare = "Langka",
		Epic = "Epik",
		Legendary = "Legendaris",
		Divine = "Ilahi",
		Unique = "Unik",
		GroundOnly = "Hanya di tanah",
	},
}

local ActiveLanguage = "English"

-- Per-client language table, keyed by the normalized GUID of the character
-- whose player reported the language. The settings book is opened per
-- character, so that is the granularity the dialog variables need. Server-wide
-- strings that cannot be split (merchant custom name, world status text) keep
-- using the host language. The old behaviour let the last client overwrite the
-- language for everyone, which is wrong in multiplayer.
AutoLoot.ClientLanguages = AutoLoot.ClientLanguages or {}
AutoLoot.HostLanguage = AutoLoot.HostLanguage or nil
AutoLoot.PendingLegacyLanguage = AutoLoot.PendingLegacyLanguage or nil
AutoLoot.LastLanguageRequest = AutoLoot.LastLanguageRequest or 0

local function NormalizeCharGuid(g)
	if type(g) ~= "string" or g == "" then
		return nil
	end
	if NormalizeGuid then
		local n = NormalizeGuid(g)
		if n and n ~= "" then
			return n
		end
	end
	return g
end

local function GetHostCharacterGuid()
	local host = nil
	pcall(function()
		host = Osi.CharacterGetHostCharacter()
	end)
	return host
end

-- Network requests carry no character identity in Ext.RegisterNetListener.
-- The sender user id is only exposed by NetMessageReceived, so all client
-- requests are routed through this helper and checked against the character(s)
-- that user actually controls. This prevents a client from moving or renaming
-- another player's items, or from spoofing the host language.
local function UserKey(value)
	if value == nil then
		return nil
	end
	local s = tostring(value)
	if s == "" or s == "0" or s == "nil" or s == "userdata: NULL" then
		return nil
	end
	local n = tonumber(value)
	-- -65536 is the engine sentinel for "no user assigned". A missing/unknown
	-- sender must never be promoted to host.
	if n ~= nil and (n <= 0 or n == -65536) then
		return nil
	end
	return s
end

local function ReadCharacterUserId(charGuid)
	local uid = nil
	pcall(function()
		uid = Osi.CharacterGetReservedUserID(charGuid)
	end)
	if UserKey(uid) then
		return uid
	end
	local ch = nil
	pcall(function()
		ch = Ext.Entity.GetCharacter(charGuid)
	end)
	if ch then
		pcall(function()
			uid = ch.ReservedUserID or ch.ReservedForPlayerId
		end)
	end
	return uid
end

local function IsSinglePlayerSession(playerList)
	local single = false
	local detected = false
	pcall(function()
		if type(Ext.IsMultiplayer) == "function" then
			single = not Ext.IsMultiplayer()
			detected = true
		elseif Osi.GetUserCount then
			single = (Osi.GetUserCount() <= 1)
			detected = true
		end
	end)
	-- DOS2 DE Script Extender exposes neither API. Infer single-player from
	-- the distinct valid user IDs across cached party members: 0 distinct
	-- users covers solo quirks where user IDs are 0/-65536, and 1 distinct user
	-- with a matching valid host user ID covers a normal 1-4 member solo party.
	-- If the host reports no valid user ID while another character does, fail
	-- closed so a co-op client is never mistaken for single-player/host.
	if not detected then
		local players = playerList or AutoLoot.CachedPlayers or (GetCachedPlayers and GetCachedPlayers()) or {}
		if #players == 0 then
			return false
		end
		local host = NormalizeCharGuid(GetHostCharacterGuid())
		local hostKey = host and UserKey(ReadCharacterUserId(host)) or nil
		local distinctUsers = {}
		local userCount = 0
		for _, g in ipairs(players) do
			local norm = NormalizeCharGuid(g)
			if norm then
				local u = UserKey(ReadCharacterUserId(norm))
				if u and not distinctUsers[u] then
					distinctUsers[u] = true
					userCount = userCount + 1
				end
			end
		end
		if userCount >= 2 then
			single = false
		elseif hostKey == nil and userCount >= 1 then
			single = false
		else
			single = (userCount <= 1)
		end
	end
	return single
end
AutoLoot.IsSinglePlayerSession = IsSinglePlayerSession

local function ResolveSenderContext(userId)
	local uidKey = UserKey(userId)
	local host = NormalizeCharGuid(GetHostCharacterGuid())
	local hostUid = host and ReadCharacterUserId(host) or nil
	local hostKey = UserKey(hostUid)

	local ctx = {
		userId = uidKey,
		isHost = false,
		chars = {},
		primary = nil,
		host = host,
	}

	local list = {}
	pcall(function()
		list = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
			or (GetCachedPlayers and GetCachedPlayers())
			or {}
	end)
	if host then
		table.insert(list, host)
	end

	local seen = {}
	local userIds = {}
	local userCount = 0
	for _, g in ipairs(list) do
		local norm = NormalizeCharGuid(g)
		if norm and not seen[norm] then
			seen[norm] = true
			local charUid = UserKey(ReadCharacterUserId(norm))
			if charUid and not userIds[charUid] then
				userIds[charUid] = true
				userCount = userCount + 1
			end
			if uidKey and charUid and charUid == uidKey then
				ctx.chars[norm] = true
				if not ctx.primary then
					ctx.primary = norm
				end
			end
		end
	end

	-- Two distinct valid user IDs prove a multiplayer session where the sender
	-- is not the host; never promote that sender to host.
	if uidKey and hostKey and uidKey ~= hostKey then
		return ctx
	end

	if uidKey and hostKey and uidKey == hostKey then
		ctx.isHost = true
		ctx.primary = ctx.primary or host
	elseif hostKey == nil and userCount >= 1 then
		-- At least one character has a valid user ID while the host does not.
		-- Refuse to promote the sender to host so a co-op client cannot gain
		-- host authority during a host user-ID lookup failure.
		if not ctx.primary then
			return nil
		end
		return ctx
	elseif IsSinglePlayerSession(list) then
		-- Single-player has no reliable sender->character mapping: the host
		-- user id is often 65536 while characters report 0/-65536.
		ctx.isHost = true
		for _, g in ipairs(list) do
			local norm = NormalizeCharGuid(g)
			if norm and norm ~= "" then
				ctx.chars[norm] = true
			end
		end
		ctx.primary = host or ctx.primary or list[1]
		return ctx
	end

	if ctx.isHost and not ctx.primary then
		ctx.primary = host or next(ctx.chars)
	end
	if not ctx.primary then
		return nil
	end
	return ctx
end

local function IsAuthorizedItemForContext(itemGuid, ctx)
	if not itemGuid or itemGuid == "" or not ctx then
		return false, "no_context"
	end
	-- Authorization is about the item's CURRENT holder, not its historical
	-- character owner. A ground item is not eligible for a wares transfer.
	local current = nil
	pcall(function()
		current = Osi.GetInventoryOwner(itemGuid)
	end)
	if not current or current == "" then
		return false, "not_in_inventory"
	end
	local owner = nil
	pcall(function()
		if AutoLoot.ResolveWaresOwner then
			owner = AutoLoot.ResolveWaresOwner(itemGuid)
		elseif _G.ResolveWaresOwner then
			owner = _G.ResolveWaresOwner(itemGuid)
		end
	end)
	owner = NormalizeCharGuid(owner)
	if not owner or owner == "" then
		return false, "no_owner"
	end
	if not (IsPlayerOrPartyMember and IsPlayerOrPartyMember(owner)) then
		return false, "owner_not_in_party"
	end
	if ctx.isHost then
		return true, owner
	end
	if ctx.chars[owner] then
		return true, owner
	end
	return false, "owner_not_controlled_by_sender"
end

local function AllowNetRequest(userId, kind, limit, windowMs)
	AutoLoot.NetRate = AutoLoot.NetRate or {}
	local key = tostring(userId or "local")
	local bucket = AutoLoot.NetRate[key]
	if not bucket then
		bucket = {}
		AutoLoot.NetRate[key] = bucket
	end
	local list = bucket[kind]
	if not list then
		list = {}
		bucket[kind] = list
	end
	local now = Ext.Utils.MonotonicTime()
	local kept = {}
	for _, stamp in ipairs(list) do
		if (now - stamp) < windowMs then
			kept[#kept + 1] = stamp
		end
	end
	bucket[kind] = kept
	if #kept >= limit then
		return false
	end
	kept[#kept + 1] = now
	return true
end

local function RegisterAuthNetListener(channel, handler)
	if Ext.Events and Ext.Events.NetMessageReceived then
		Ext.Events.NetMessageReceived:Subscribe(function(e)
			if e.Channel ~= channel then
				return
			end
			local ok, err = pcall(handler, tostring(e.Payload or ""), e.UserID)
			if not ok then
				Log("[AutoLoot][NET] " .. channel .. " error: " .. tostring(err))
			end
		end)
	elseif Ext.RegisterNetListener then
		-- Script Extender passes the sender user id as the third argument;
		-- discarding it would make every fallback request anonymous.
		Ext.RegisterNetListener(channel, function(_, payload, userId)
			local ok, err = pcall(handler, tostring(payload or ""), userId)
			if not ok then
				Log("[AutoLoot][NET] " .. channel .. " error: " .. tostring(err))
			end
		end)
	end
end

local function NormalizeLanguageKey(language)
	if type(language) ~= "string" then
		return nil
	end
	if language == "Indonesia" then
		return "Indonesian"
	elseif language == "PortugueseBrazil" then
		return "Portuguesebrazil"
	end
	return language
end

local function SetClientLanguage(charGuid, language)
	language = NormalizeLanguageKey(language)
	if not language or not LOC[language] then
		return false
	end
	local norm = NormalizeCharGuid(charGuid)
	if not norm then
		return false
	end
	AutoLoot.ClientLanguages[norm] = language

	local host = NormalizeCharGuid(GetHostCharacterGuid())
	local isHost = host ~= nil and string.lower(host) == string.lower(norm)
	if isHost then
		AutoLoot.HostLanguage = language
		AutoLoot.PendingLegacyLanguage = nil
		ActiveLanguage = language
		AutoLoot.ActiveLanguage = language
		_G.ActiveLanguage = language
	end

	Log(string.format("[AutoLoot] Client language: %s for %s%s", language, Short(norm), isHost and " (host)" or ""))
	return true
end

-- Answers from new clients carry the character GUID they were asked about:
-- "guid|Language". Older clients send only the language, which cannot identify
-- the player; keep it as a host-only fallback for single-player or an outdated
-- client. A sender may only report a language for a character it controls.
local function OnClientLanguageReceived(payload, userId)
	payload = tostring(payload or "")
	if #payload > 256 then
		Log("[AutoLoot][NET] rejected oversized language payload")
		return
	end
	if not AllowNetRequest(userId, "language", 20, 5000) then
		Log("[AutoLoot][NET] language report rate limited")
		return
	end
	local ctx = ResolveSenderContext(userId)
	if not ctx then
		Log("[AutoLoot][NET] rejected language report from unknown user")
		return
	end

	local token, lang = payload:match("^(.-)|(.+)$")
	lang = NormalizeLanguageKey(lang)
	if token and token ~= "" and lang and LOC[lang] and #token == 36 then
		local norm = NormalizeCharGuid(token)
		if norm and (ctx.isHost or ctx.chars[norm]) then
			if SetClientLanguage(norm, lang) then
				return
			end
		end
		Log("[AutoLoot][NET] rejected language spoof for " .. Short(tostring(token)))
		return
	end

	local legacyLang = NormalizeLanguageKey(payload)
	if legacyLang and LOC[legacyLang] then
		if ctx.isHost then
			AutoLoot.PendingLegacyLanguage = legacyLang
			Log("Active language received from client (legacy): " .. legacyLang)
		else
			Log("[AutoLoot][NET] rejected legacy language from non-host client")
		end
	end
end

RegisterAuthNetListener("AutoLoot_ClientLanguage", OnClientLanguageReceived)

-- Ask every character's owning client for its language. The payload is the
-- character GUID, so replies can be attributed without relying on a network
-- user id; the character is also exactly what the settings book is opened for.
local function RequestClientLanguages()
	local now = Ext.Utils.MonotonicTime()
	if now - (AutoLoot.LastLanguageRequest or 0) < 5000 then
		return
	end
	AutoLoot.LastLanguageRequest = now

	local seen = {}
	local list = {}
	pcall(function()
		local cached = (GetCachedPlayers and GetCachedPlayers()) or {}
		for _, g in ipairs(cached) do
			list[#list + 1] = g
		end
	end)
	pcall(function()
		local party = (AutoLoot.GetPartyMembers and AutoLoot.GetPartyMembers(nil)) or {}
		for _, g in ipairs(party) do
			list[#list + 1] = g
		end
	end)

	-- Keep the per-client language table bounded to characters that still
	-- exist. Otherwise a client could grow it with arbitrary 36-char tokens.
	local valid = {}
	for _, g in ipairs(list) do
		local norm = NormalizeCharGuid(g)
		if norm then
			valid[norm] = true
		end
	end
	for known in pairs(AutoLoot.ClientLanguages) do
		if not valid[known] then
			AutoLoot.ClientLanguages[known] = nil
		end
	end

	local sent = 0
	for _, g in ipairs(list) do
		local norm = NormalizeCharGuid(g)
		if norm and not seen[norm] then
			seen[norm] = true
			local uid = nil
			pcall(function()
				uid = Osi.CharacterGetReservedUserID(norm)
			end)
			-- 0 or -65536 means no client controls this character (e.g. an
			-- unassigned companion); nil means the binding is unavailable, so
			-- try anyway.
			local uidNum = tonumber(uid)
			if uid == nil or (uidNum ~= nil and uidNum > 0) then
				local delivered = false
				if uidNum and uidNum > 0 and Ext.Net and Ext.Net.PostMessageToUser then
					delivered = pcall(function()
						Ext.Net.PostMessageToUser(uidNum, "AutoLoot_RequestLanguage", norm)
					end)
				end
				if not delivered and Ext.Net and Ext.Net.PostMessageToClient then
					delivered = pcall(function()
						Ext.Net.PostMessageToClient(norm, "AutoLoot_RequestLanguage", norm)
					end)
				end
				if delivered then
					sent = sent + 1
				end
			end
		end
	end
	Log(string.format("[AutoLoot] Requested client languages from %d character(s)", sent))
end
AutoLoot.RequestClientLanguages = RequestClientLanguages

local function LanguageForCharacter(charGuid)
	local norm = NormalizeCharGuid(charGuid)
	if norm then
		local lang = AutoLoot.ClientLanguages[norm]
		if lang then
			return lang
		end
	end
	return AutoLoot.HostLanguage or ActiveLanguage or "English"
end
AutoLoot.LanguageForCharacter = LanguageForCharacter

local function DetectLanguage(charGuid)
	return LanguageForCharacter(charGuid)
end

local BOOK_READ_TEXTS = {
	English = { read = "Read", wares = "Read: marked as wares", shared = "Read: marked as wares for sale" },
	Russian = {
		read = "Прочитано",
		wares = "Прочитано: отмечено как товар",
		shared = "Прочитано: в товары для продажи",
	},
	German = { read = "Gelesen", wares = "Gelesen: als Ware markiert", shared = "Gelesen: als Verkaufsware markiert" },
	French = {
		read = "Lu",
		wares = "Lu : marqué comme marchandise",
		shared = "Lu : marqué comme marchandise à vendre",
	},
	Spanish = {
		read = "Leído",
		wares = "Leído: marcado como mercancía",
		shared = "Leído: marcado como mercancía para vender",
	},
	Amlatspanish = {
		read = "Leído",
		wares = "Leído: marcado como mercancía",
		shared = "Leído: marcado como mercancía para vender",
	},
	Italian = {
		read = "Letto",
		wares = "Letto: contrassegnato come merce",
		shared = "Letto: contrassegnato come merce da vendere",
	},
	Polish = {
		read = "Przeczytano",
		wares = "Przeczytano: oznaczono jako towar",
		shared = "Przeczytano: oznaczono jako towar na sprzedaż",
	},
	Chinese = {
		read = "已阅读",
		wares = "已阅读：已标记为商品",
		shared = "已阅读：已标记为待售商品",
	},
	Chinesetraditional = {
		read = "已閱讀",
		wares = "已閱讀：已標記為商品",
		shared = "已閱讀：已標記為待售商品",
	},
	Japanese = {
		read = "読了",
		wares = "読了：商品としてマーク",
		shared = "読了：売り物としてマーク",
	},
	Korean = {
		read = "읽음",
		wares = "읽음: 상품으로 표시됨",
		shared = "읽음: 판매 상품으로 표시됨",
	},
	Turkish = {
		read = "Okundu",
		wares = "Okundu: satılık olarak işaretlendi",
		shared = "Okundu: satış için işaretlendi",
	},
	Ukrainian = {
		read = "Прочитано",
		wares = "Прочитано: позначено як товар",
		shared = "Прочитано: позначено як товар для продажу",
	},
	Indonesian = {
		read = "Dibaca",
		wares = "Dibaca: ditandai sebagai barang dagangan",
		shared = "Dibaca: ditandai untuk dijual",
	},
	Vietnamese = {
		read = "Đã đọc",
		wares = "Đã đọc: đã đánh dấu là hàng hóa",
		shared = "Đã đọc: đã đánh dấu để bán",
	},
	Thai = {
		read = "อ่านแล้ว",
		wares = "อ่านแล้ว: ทำเครื่องหมายเป็นสินค้า",
		shared = "อ่านแล้ว: ทำเครื่องหมายเป็นสินค้าขาย",
	},
	Portuguesebrazil = {
		read = "Lido",
		wares = "Lido: marcado como mercadoria",
		shared = "Lido: marcado como mercadoria para venda",
	},
	Czech = {
		read = "Přečteno",
		wares = "Přečteno: označeno jako zboží",
		shared = "Přečteno: označeno jako zboží na prodej",
	},
}
local function GetBookReadText(charGuid, markWares, shareParty)
	local lang = DetectLanguage(charGuid)
	local text = BOOK_READ_TEXTS[lang] or BOOK_READ_TEXTS.English
	if not markWares then
		return text.read
	elseif not shareParty then
		return text.wares
	end
	return text.shared
end

-- Last-resort fallback for an outdated client that cannot echo a character
-- GUID: use its language only if the host never answered.
local function AdoptPendingLegacyLanguage()
	if not AutoLoot.HostLanguage and AutoLoot.PendingLegacyLanguage then
		local lang = AutoLoot.PendingLegacyLanguage
		AutoLoot.HostLanguage = lang
		ActiveLanguage = lang
		AutoLoot.ActiveLanguage = lang
		_G.ActiveLanguage = lang
		Log("Host language fallback from legacy client payload: " .. lang)
	end
end
AutoLoot.AdoptPendingLegacyLanguage = AdoptPendingLegacyLanguage

AutoLoot.SettingsDialogInstances = AutoLoot.SettingsDialogInstances or {}
AutoLoot.SettingsDialogSpeakers = AutoLoot.SettingsDialogSpeakers or {}

local function RecordSettingsDialogStarted(instance)
	local speaker = AutoLoot.CurrentSettingsSpeaker
	if instance ~= nil then
		AutoLoot.SettingsDialogInstances[instance] = speaker
		if speaker then
			AutoLoot.SettingsDialogSpeakers[speaker] = instance
		end
	end
	AutoLoot.CurrentSettingsDialogInstance = instance
	AutoLoot.SettingsDialogOpenedAt = Ext.Utils.MonotonicTime()
	if speaker and SyncOsirisFlagsForPlayer then
		pcall(function()
			SyncOsirisFlagsForPlayer(speaker)
		end)
	end
	return speaker
end

Ext.Osiris.RegisterListener("DialogStarted", 2, "after", function(dlg, instance)
	if dlg == "AutoLoot_MerchantDialog" then
		AutoLoot.MerchantDialogActive = true
		AutoLoot.MerchantDialogInstance = instance
	elseif dlg == SETTINGS_DIALOG then
		local speaker = RecordSettingsDialogStarted(instance)
		if CONFIG and CONFIG.DEBUG then
			Log(
				"Settings dialog started, instance="
					.. tostring(instance)
					.. " for "
					.. Short(speaker)
			)
		end
	end
end)

Ext.Osiris.RegisterListener("AutomatedDialogStarted", 2, "after", function(dlg, instance)
	if dlg == "AutoLoot_MerchantDialog" then
		AutoLoot.MerchantDialogActive = true
		AutoLoot.MerchantDialogInstance = instance
	elseif dlg == SETTINGS_DIALOG then
		RecordSettingsDialogStarted(instance)
	end
end)

AutoLoot.InFlagSync = false

local function ResolveDialogNpc(instance)
	if instance == nil or instance == "" or instance == 0 then
		return nil
	end
	local npc = nil
	pcall(function()
		if Osi.DB_DialogNPCs and Osi.DB_DialogNPCs.Get then
			local rows = Osi.DB_DialogNPCs:Get(instance, nil, nil)
			if rows then
				for _, row in ipairs(rows) do
					if row and row[2] and row[2] ~= "" then
						npc = row[2]
						break
					end
				end
			end
		end
	end)
	if not npc then
		pcall(function()
			if Osi.DialogGetNumberOfInvolvedNPCs and Osi.DialogGetInvolvedNPC then
				local count = tonumber(Osi.DialogGetNumberOfInvolvedNPCs(instance)) or 0
				for i = 1, count do
					local candidate = Osi.DialogGetInvolvedNPC(instance, i)
					if candidate and candidate ~= "" then
						npc = candidate
						break
					end
				end
			end
		end)
	end
	return npc
end

local function BeginMerchantTrade(char, instance, requireDialogMatch)
	-- Do not require MerchantDialogActive here: the dialog can close before the
	-- native StartTrade / custom trade flag is processed, which is exactly when
	-- the trade state must still be recorded so DialogEnded does not dismiss the
	-- merchant while the trade window is open.
	if not char or not AutoLoot.MerchantIsSummoned then
		return
	end
	local isPlayer = false
	pcall(function()
		isPlayer = (Osi.CharacterIsPlayer(char) == 1)
	end)
	if not isPlayer then
		return
	end
	local merchant = AutoLoot.FindMerchantGuid and AutoLoot.FindMerchantGuid()
	if not merchant or merchant == "" then
		return
	end
	local merchantNorm = NormalizeGuid(merchant) or merchant

	-- Vanilla fires ObjectFlagSet("StartTrade", player, instance) for every
	-- trader. Without checking the dialog NPC, any trade started while the
	-- skeleton is summoned was attributed to the skeleton and kept it alive.
	if requireDialogMatch then
		local dialogNpc = ResolveDialogNpc(instance)
		local matched = false
		if dialogNpc then
			matched = (NormalizeGuid(dialogNpc) or dialogNpc) == merchantNorm
		elseif AutoLoot.MerchantDialogInstance and instance and AutoLoot.MerchantDialogInstance == instance then
			matched = true
		elseif
			AutoLoot.MerchantDialogActive == true
			and (not AutoLoot.MerchantDialogInstance or not instance or AutoLoot.MerchantDialogInstance == instance)
		then
			matched = true
		end
		if not matched then
			if CONFIG and CONFIG.DEBUG then
				Log(
					string.format(
						"Ignoring StartTrade for %s: dialog instance %s does not belong to the junk merchant",
						Short(char),
						tostring(instance)
					)
				)
			end
			return
		end
	end

	if not AutoLoot.MerchantTrade then
		if AutoLoot.RestockMerchantGold then
			pcall(AutoLoot.RestockMerchantGold, merchant)
		end
		AutoLoot.MerchantTrade = {
			player = NormalizeGuid(char) or char,
			merchant = merchantNorm,
			dialog = instance,
			-- A level change or disconnect can end a trade without TradeEnds;
			-- the timestamp lets ActiveMerchantTrade expire a stale record.
			at = Ext.Utils.MonotonicTime(),
		}
		Log(string.format("Merchant trade started for %s (native StartTrade)", Short(char)))
	end
end

local function HandleObjectFlagSet(flag, char, instance)
	-- Native StartTrade is the first flag in the merchant answer. Record the
	-- trade state here too, because the dialog may close before the custom
	-- AutoLoot_Merchant_Trade flag is processed.
	if flag == "StartTrade" then
		-- Do not gate this on MerchantDialogActive: DialogEnded can clear it
		-- before the native StartTrade flag is processed. BeginMerchantTrade
		-- validates the dialog NPC against the summoned junk merchant and the
		-- speaker against the player list before recording the trade.
		if AutoLoot.MerchantIsSummoned then
			BeginMerchantTrade(char, instance, true)
		end
		return
	end
	if not flag or string.sub(flag, 1, 9) ~= "AutoLoot_" then
		return
	end
	if AutoLoot.InFlagSync then
		return
	end

	local isSet = 0
	pcall(function()
		isSet = Osi.ObjectGetFlag(char, flag)
	end)
	if isSet == 0 then
		return
	end
	if CONFIG and CONFIG.DEBUG then
		Log("ObjectFlagSet: " .. flag .. " on " .. Short(char))
	end

	if char ~= "S_Player" and not IsPlayerOrPartyMember(char, true) then
		return
	end
	AutoLoot.CurrentSettingsSpeaker = char
	if instance ~= nil and AutoLoot.SettingsDialogInstances then
		AutoLoot.SettingsDialogInstances[instance] = char
		AutoLoot.SettingsDialogSpeakers[char] = instance
	end
	local cfg = GetPlayerConfig(char)

	AutoLoot.InFlagSync = true

	-- 1. Radius
	if flag == "AutoLoot_Radius_5" then
		cfg.RADIUS = 5.0
	elseif flag == "AutoLoot_Radius_10" then
		cfg.RADIUS = 10.0
	elseif flag == "AutoLoot_Radius_15" then
		cfg.RADIUS = 15.0
	elseif flag == "AutoLoot_Radius_20" then
		cfg.RADIUS = 20.0
	elseif flag == "AutoLoot_Radius_30" then
		cfg.RADIUS = 30.0
	end
	if string.sub(flag, 1, 16) == "AutoLoot_Radius_" then
		if CONFIG and CONFIG.DEBUG then
			Log("Immediate radius set to " .. tostring(cfg.RADIUS) .. " for " .. Short(char))
		end
	end

	-- 2. Toggles
	if flag == "AutoLoot_On_UsefulBarrels" then
		cfg.PICKUP_USEFUL_BARRELS = true
	elseif flag == "AutoLoot_Off_UsefulBarrels" then
		cfg.PICKUP_USEFUL_BARRELS = false
	elseif flag == "AutoLoot_On_Corpses" then
		cfg.PROCESS_CORPSES = true
	elseif flag == "AutoLoot_Off_Corpses" then
		cfg.PROCESS_CORPSES = false
	elseif flag == "AutoLoot_On_PortableContainers" then
		cfg.PICKUP_PORTABLE_CONTAINERS = true
	elseif flag == "AutoLoot_Off_PortableContainers" then
		cfg.PICKUP_PORTABLE_CONTAINERS = false
	elseif flag == "AutoLoot_On_AllowOwned" then
		cfg.ALLOW_OWNED_CONTAINERS_IN_NORMAL = true
	elseif flag == "AutoLoot_Off_AllowOwned" then
		cfg.ALLOW_OWNED_CONTAINERS_IN_NORMAL = false
	elseif flag == "AutoLoot_On_UnlockNormal" then
		cfg.UNLOCK_IN_NORMAL_MODE = true
	elseif flag == "AutoLoot_Off_UnlockNormal" then
		cfg.UNLOCK_IN_NORMAL_MODE = false
	elseif flag == "AutoLoot_On_Notify" then
		cfg.NOTIFY_VALUABLE_ITEMS = true
	elseif flag == "AutoLoot_Off_Notify" then
		cfg.NOTIFY_VALUABLE_ITEMS = false
	elseif flag == "AutoLoot_On_MarkWares" then
		cfg.MARK_JUNK_AS_WARES = true
	elseif flag == "AutoLoot_Off_MarkWares" then
		cfg.MARK_JUNK_AS_WARES = false
	elseif flag == "AutoLoot_On_BagSorting" then
		cfg.SMART_BAG_SORTING = true
		cfg.SMART_BAG_SORTING_MIGRATION = true
		-- Do NOT start a sort here. SyncOsirisFlagsForPlayer re-applies this
		-- flag on load/dialog open, which used to launch a full inventory sort
		-- without the player asking for it. Manual sorting is explicit via
		-- AutoLoot_SortNow or the autoloot_sort console command.
	elseif flag == "AutoLoot_Off_BagSorting" then
		cfg.SMART_BAG_SORTING = false
		cfg.SMART_BAG_SORTING_MIGRATION = true
	elseif flag == "AutoLoot_On_PartyDistribution" then
		cfg.SMART_PARTY_DISTRIBUTION = true
	elseif flag == "AutoLoot_Off_PartyDistribution" then
		cfg.SMART_PARTY_DISTRIBUTION = false
	elseif flag == "AutoLoot_On_GroundOnly" then
		cfg.GROUND_ONLY = true
	elseif flag == "AutoLoot_Off_GroundOnly" then
		cfg.GROUND_ONLY = false
	end

	-- 2b. Advanced toggles (keep in sync with Config.SyncOsirisFlagsForPlayer)
	local ADVANCED_SETTING_FLAGS = {
		SearchContainers = "SEARCH_CONTAINERS",
		ProtectStoryItems = "PROTECT_STORY_ITEMS",
		AutoWaresJunk = "AUTO_WARES_SELECTED_JUNK",
		OverloadGuard = "OVERLOAD_GUARD",
		AccessoryRouting = "SMART_ACCESSORY_ROUTING",
		AttributeRouting = "SMART_ATTRIBUTE_ROUTING",
		ShieldRouting = "SMART_SHIELD_ROUTING",
		GrenadeRouting = "SMART_GRENADE_ROUTING",
		LegacyFoodSweep = "LEGACY_FOOD_SWEEP",
		AutoHarvestGarden = "AUTO_HARVEST_GARDEN",
		GardenInstantHarvest = "GARDEN_INSTANT_HARVEST",
	}
	local onSuffix = string.match(flag, "^AutoLoot_On_(.+)$")
	local offSuffix = string.match(flag, "^AutoLoot_Off_(.+)$")
	local advancedField = ADVANCED_SETTING_FLAGS[onSuffix or offSuffix]
	if advancedField then
		cfg[advancedField] = (onSuffix ~= nil)
	end

	-- 3. Rarity
	if string.sub(flag, 1, 16) == "AutoLoot_Rarity_" then
		local rName = string.sub(flag, 17)
		if cfg.MIN_RARITY_TO_PICKUP ~= rName then
			cfg.MIN_RARITY_TO_PICKUP = rName
			for _, cache in ipairs({ AutoLoot.OpenedContainers, AutoLoot.EmptyContainers, AutoLoot.ContainerAttempts }) do
				for guid in pairs(cache) do
					cache[guid] = nil
				end
			end
		end
		if CONFIG and CONFIG.DEBUG then
			Log("Immediate rarity set to " .. rName .. " for " .. Short(char))
		end
	end

	-- 4. Weight
	local function HandleIndividualWeightChange(speakerChar, newBoost, logDesc)
		local target = speakerChar
		if target == "S_Player" then
			target = (AutoLoot.GetPartyLeaderGuid and AutoLoot.GetPartyLeaderGuid())
				or (_G.GetPartyLeaderGuid and _G.GetPartyLeaderGuid())
				or (AutoLoot.CachedPlayers and AutoLoot.CachedPlayers[1])
		end
		local cfgWeight = GetPlayerConfig(target)
		newBoost = AutoLoot.ClampCarryWeightBoost(newBoost)
		cfgWeight.CARRY_WEIGHT_BOOST = newBoost
		AutoLoot.UpdatePartyCarryWeight()
		AutoLoot.ClearObsoleteEncumbrance(target)
		Log(string.format("Settings for %s: Weight = %s (%d g)", Short(target), logDesc, newBoost))
	end

	if flag == "AutoLoot_Weight_ModDefault" then
		pcall(function()
			Osi.ObjectClearFlag(char, "AutoLoot_Weight_ModDefault")
		end)
		HandleIndividualWeightChange(char, 900000, "Mod Default (+900 kg base; 1000 kg at Strength 10)")
	elseif flag == "AutoLoot_Weight_Standard" then
		pcall(function()
			Osi.ObjectClearFlag(char, "AutoLoot_Weight_Standard")
		end)
		HandleIndividualWeightChange(char, 0, "Vanilla Standard (0 kg boost)")
	elseif flag == "AutoLoot_Weight_Plus100" then
		pcall(function()
			Osi.ObjectClearFlag(char, "AutoLoot_Weight_Plus100")
		end)
		local cur = (GetPlayerConfig(char).CARRY_WEIGHT_BOOST or 0) + 100000
		HandleIndividualWeightChange(char, cur, "+100 kg")
	elseif flag == "AutoLoot_Weight_Minus100" then
		pcall(function()
			Osi.ObjectClearFlag(char, "AutoLoot_Weight_Minus100")
		end)
		local cur = math.max(0, (GetPlayerConfig(char).CARRY_WEIGHT_BOOST or 0) - 100000)
		HandleIndividualWeightChange(char, cur, "-100 kg")
	elseif flag == "AutoLoot_Weight_Plus1000" then
		pcall(function()
			Osi.ObjectClearFlag(char, "AutoLoot_Weight_Plus1000")
		end)
		local cur = (GetPlayerConfig(char).CARRY_WEIGHT_BOOST or 0) + 1000000
		HandleIndividualWeightChange(char, cur, "+1000 kg")
	elseif flag == "AutoLoot_Weight_Minus1000" then
		pcall(function()
			Osi.ObjectClearFlag(char, "AutoLoot_Weight_Minus1000")
		end)
		local cur = math.max(0, (GetPlayerConfig(char).CARRY_WEIGHT_BOOST or 0) - 1000000)
		HandleIndividualWeightChange(char, cur, "-1000 kg")
	elseif flag == "AutoLoot_Summon_Merchant" then
		pcall(function()
			Osi.ObjectClearFlag(char, "AutoLoot_Summon_Merchant")
		end)
		AutoLoot.InFlagSync = false
		if AutoLoot.SummonJunkMerchant then
			ScheduleCheck(300, function()
				AutoLoot.SummonJunkMerchant(char)
			end)
		end
		return
	elseif flag == "AutoLoot_SortNow" then
		pcall(function()
			Osi.ObjectClearFlag(char, "AutoLoot_SortNow")
		end)
		AutoLoot.InFlagSync = false
		Log("[AutoLoot] manual inventory sort requested by " .. Short(char))
		ScheduleCheck(300, function()
			local sort = AutoLoot.SortParty or _G.SortParty or _G.SortPartyInventories
			if sort then
				pcall(sort, char, true)
			end
		end)
		return
	elseif flag == "AutoLoot_Merchant_Trade" then
		pcall(function()
			Osi.ObjectClearFlag(char, "AutoLoot_Merchant_Trade")
		end)
		AutoLoot.InFlagSync = false
		BeginMerchantTrade(char, instance, false)
		return
	end

	AutoLoot.ClearScanWork()
	AutoLoot.SaveSettingsToFile()
	if SyncOsirisFlagsForPlayer then
		pcall(function()
			SyncOsirisFlagsForPlayer(char)
		end)
	end
	AutoLoot.InFlagSync = false
end

Ext.Osiris.RegisterListener("ObjectFlagSet", 3, "after", function(flag, char, instance)
	-- A Lua error in the long flag handler must not leave InFlagSync=true:
	-- that would silently disable every settings-book toggle until reload.
	local ok, err = pcall(HandleObjectFlagSet, flag, char, instance)
	if not ok then
		AutoLoot.InFlagSync = false
		Log("[AutoLoot][FLAGS] ObjectFlagSet handler failed: " .. tostring(err))
	end
end)

Ext.Osiris.RegisterListener("DialogEnded", 2, "after", function(dlg, instance)
	if dlg == "AutoLoot_MerchantDialog" then
		if not instance or not AutoLoot.MerchantDialogInstance or AutoLoot.MerchantDialogInstance == instance then
			AutoLoot.MerchantDialogActive = false
			AutoLoot.MerchantDialogInstance = nil
		end
		local trade = (AutoLoot.ActiveMerchantTrade and AutoLoot.ActiveMerchantTrade()) or AutoLoot.MerchantTrade
		if trade and (not trade.dialog or trade.dialog == 0 or trade.dialog == instance) then
			Log("Merchant dialog ended while trade was active -> keeping merchant active")
			return
		end
		-- StartTrade closes the dialog, and the order of DialogEnded versus
		-- ObjectFlagSet(AutoLoot_Merchant_Trade) is not guaranteed. Give the
		-- trade-state flag a short grace period before dismissing.
		Log("Merchant dialog ended -> checking trade state")
		ScheduleCheck(300, function()
			if AutoLoot.MerchantDialogActive then
				Log("Merchant dialog reopened before dismissal -> keeping merchant active")
				return
			end
			if (AutoLoot.ActiveMerchantTrade and AutoLoot.ActiveMerchantTrade()) or AutoLoot.MerchantTrade then
				Log("Merchant dialog ended after trade started -> keeping merchant active")
				return
			end
			Log("Merchant dialog ended -> dismissing junk merchant")
			if AutoLoot.DismissJunkMerchant then
				AutoLoot.DismissJunkMerchant()
			end
		end)
	elseif dlg == SETTINGS_DIALOG then
		local closedSpeaker = (instance ~= nil and AutoLoot.SettingsDialogInstances and AutoLoot.SettingsDialogInstances[instance])
			or AutoLoot.CurrentSettingsSpeaker
		Log("Settings dialog ended for " .. Short(closedSpeaker))
		AutoLoot.SaveSettingsToFile()
		if instance ~= nil and AutoLoot.SettingsDialogInstances then
			AutoLoot.SettingsDialogInstances[instance] = nil
		end
		if closedSpeaker and AutoLoot.SettingsDialogSpeakers then
			AutoLoot.SettingsDialogSpeakers[closedSpeaker] = nil
		end
		if AutoLoot.CurrentSettingsDialogInstance == instance then
			AutoLoot.CurrentSettingsDialogInstance = nil
			AutoLoot.CurrentSettingsSpeaker = nil
		end
	end
end)

Ext.Events.Tick:Subscribe(function()
	local isReady = AutoLoot.WorldReady == true
	local hasLvl = (AutoLoot and AutoLoot.HasActiveLevel and AutoLoot.HasActiveLevel())
		or (_G.HasActiveLevel and _G.HasActiveLevel())
	if not hasLvl then
		return
	end
	if not isReady then
		-- Pausing or opening a menu fires GameStateChanged with no matching
		-- "world is ready" callback, which used to disable collection until the
		-- next save load. Collection itself is still gated by CollectionArmed,
		-- so restore readiness once an armed game is actually in a level.
		if AutoLoot.CollectionArmed ~= true or not gameStateRunning then
			return
		end
		if Ext.Utils.MonotonicTime() < worldReadyNotBefore then
			return
		end
		SetWorldReady(true)
		LogOnce("world_ready_restore_tick", "[AutoLoot] world-ready restored after pause/dialog")
		isReady = true
	end
	local now = Ext.Utils.MonotonicTime()
	local scanFn = AutoLoot.RunScan or _G.RunScan or RunScan
	if not scanFn then
		return
	end

	for g, mode in pairs(AutoLoot.State) do
		if mode ~= MODE_OFF then
			if CONFIG.USE_SPLIT_SCAN then
				local parts = {}
				local any = false
				if (now - (AutoLoot.LastScanContainer[g] or 0)) >= CONFIG.SCAN_INTERVAL_CONTAINER then
					parts.containers = true
					any = true
				end
				if (now - (AutoLoot.LastScanItem[g] or 0)) >= CONFIG.SCAN_INTERVAL_ITEM then
					parts.items = true
					any = true
				end
				if (now - (AutoLoot.LastScanCorpse[g] or 0)) >= CONFIG.SCAN_INTERVAL_CORPSE then
					parts.corpses = true
					any = true
				end
				if any then
					local ok, err = pcall(scanFn, g, parts)
					if not ok then
						Log("RunScan(split) error: " .. tostring(err))
					end
					-- Stamp even when RunScan returns false ("queued behind an
					-- active queue"). Otherwise the interval test stays true and
					-- the whole scan prologue re-runs every frame until the
					-- queue drains; the queue continues on its own.
					if parts.containers then
						AutoLoot.LastScanContainer[g] = now
					end
					if parts.items then
						AutoLoot.LastScanItem[g] = now
					end
					if parts.corpses then
						AutoLoot.LastScanCorpse[g] = now
					end
				end
			else
				local last = AutoLoot.LastScan[g] or 0
				if (now - last) >= CONFIG.SCAN_INTERVAL then
					AutoLoot.LastScan[g] = now
					local ok, err = pcall(scanFn, g, nil)
					if not ok then
						Log("RunScan error: " .. tostring(err))
					end
				end
			end
		end
	end
end)

AutoLoot.lastCacheCleanup = 0
Ext.Events.Tick:Subscribe(function()
	local now = Ext.Utils.MonotonicTime()
	if (now - AutoLoot.lastCacheCleanup) < 60000 then
		return
	end
	AutoLoot.lastCacheCleanup = now
	if AutoLoot.OpenedContainers then
		for g, t in pairs(AutoLoot.OpenedContainers) do
			if (now - t) > CONFIG.OPENED_CONTAINER_TTL then
				AutoLoot.OpenedContainers[g] = nil
			end
		end
	end
	if DeadGuids then
		for g, t in pairs(DeadGuids) do
			if (now - t) > CONFIG.DEAD_GUID_TTL then
				DeadGuids[g] = nil
			end
		end
	end
	if LuckCache then
		for g, c in pairs(LuckCache) do
			if (now - c.at) > CONFIG.LUCK_CACHE_TTL * 5 then
				LuckCache[g] = nil
			end
		end
	end
	if EmptyContainers then
		for g, expiresAt in pairs(EmptyContainers) do
			if now >= expiresAt then
				EmptyContainers[g] = nil
			end
		end
	end
	if LastHookProcess then
		for g, t in pairs(LastHookProcess) do
			if (now - t) > 10000 then
				LastHookProcess[g] = nil
			end
		end
	end
	if LuckyCharmRolled then
		for g, t in pairs(LuckyCharmRolled) do
			if type(t) == "number" then
				if (now - t) > 300000 then
					LuckyCharmRolled[g] = nil
				end
			else
				LuckyCharmRolled[g] = nil
			end
		end
	end
	if UncollectableItems then
		for g, t in pairs(UncollectableItems) do
			if (now - t) > CONFIG.UNCOLLECTABLE_TTL then
				UncollectableItems[g] = nil
			end
		end
	end
	local function pruneTimed(tbl, ttl)
		if type(tbl) ~= "table" then
			return
		end
		for k, v in pairs(tbl) do
			if type(v) ~= "number" or (now - v) > ttl then
				tbl[k] = nil
			end
		end
	end
	pruneTimed(AutoLoot.LastBookReadTime, 3600000)
	pruneTimed(RecentlyRemovedFromPlayer, 10000)
	pruneTimed(AutoLoot.PortableLogAt, 3600000)
	pruneTimed(AutoLoot.DugUpTreasures, 3600000)
	pruneTimed(AutoLoot.LastBookUse, 3600000)
	if AutoLoot.PruneWaresState then
		AutoLoot.PruneWaresState(now)
	end
	if AutoLoot.UnlockedContainers then
		for k in pairs(AutoLoot.UnlockedContainers) do
			AutoLoot.UnlockedContainers[k] = nil
		end
	end
	if AutoLoot.NetRate then
		for key, bucket in pairs(AutoLoot.NetRate) do
			local keepUser = false
			if type(bucket) == "table" then
				for kind, list in pairs(bucket) do
					if type(list) == "table" then
						for i = #list, 1, -1 do
							if type(list[i]) ~= "number" or (now - list[i]) > 600000 then
								table.remove(list, i)
							end
						end
						if #list > 0 then
							keepUser = true
						end
					end
				end
			end
			if not keepUser then
				AutoLoot.NetRate[key] = nil
			end
		end
	end
	if NormalizeCache then
		for k in pairs(NormalizeCache) do
			NormalizeCache[k] = nil
		end
	end
	if AutoLoot.PruneLogCaches then
		pcall(AutoLoot.PruneLogCaches, now)
	end
	if AutoLoot.PruneEquippedSets then
		pcall(AutoLoot.PruneEquippedSets, now)
	end
	-- The old opened-container file is no longer read. Remove it once so stale
	-- diagnostics do not suggest that persistence is still active.
	if not AutoLoot.PersistentCleanupDone then
		AutoLoot.PersistentCleanupDone = true
		if Ext.IO and Ext.IO.DeleteFile then
			pcall(Ext.IO.DeleteFile, "AutoLoot_Persistent.json")
		end
	end
end)

AutoLoot.lastLogFlush = 0
Ext.Events.Tick:Subscribe(function()
	if not (CONFIG and CONFIG.LOG_TO_FILE) then
		return
	end
	local now = Ext.Utils.MonotonicTime()
	if (now - AutoLoot.lastLogFlush) < (CONFIG.LOG_FLUSH_INTERVAL or 1000) then
		return
	end
	AutoLoot.lastLogFlush = now
	local fl = AutoLoot.FlushLogToFile or _G.FlushLogToFile
	if fl then
		fl()
	end
end)

-- Optional bridge for EpipEncounters' multi-select "Toggle wares" UI. It is
-- registered unconditionally but does nothing unless another mod broadcasts on
-- this channel, so AutoLoot works without EpipEncounters. Every request is
-- checked against the sender's own characters before anything is marked.
local function ResolveNetItem(payload)
	local nativeItem = AutoLoot.NativeItem or _G.AutoLootNativeItem
	local raw = payload and payload.ItemGuid
	if type(raw) == "string" and raw ~= "" then
		local norm = NormalizeGuid(raw) or raw
		if type(norm) == "string" and #norm == 36 and norm:match("^[0-9a-fA-F%-]+$") then
			return norm, nil
		end
	end
	if payload and payload.NetID and nativeItem and type(nativeItem.Get) == "function" then
		local it = nil
		pcall(function()
			it = nativeItem.Get(payload.NetID)
		end)
		if it and it.MyGuid then
			local norm = NormalizeGuid(it.MyGuid) or it.MyGuid
			if type(norm) == "string" and #norm == 36 and norm:match("^[0-9a-fA-F%-]+$") then
				return norm, it
			end
		end
	end
	return nil, nil
end

local function HandleToggleWares(payloadStr, userId)
	payloadStr = tostring(payloadStr or "")
	if #payloadStr > 8192 then
		Log("[AutoLoot][NET] rejected oversized ToggleWares payload")
		return
	end
	-- Charge the sender before parsing/auth. This path previously performed
	-- several Osiris calls per entry before the limiter was touched.
	if not AllowNetRequest(userId, "toggle_wares", 20, 5000) then
		Log("[AutoLoot][NET] ToggleWares rate limited")
		return
	end
	local ok, payload = pcall(Ext.Json.Parse, payloadStr)
	if not ok or type(payload) ~= "table" or type(payload.ItemNetIDs) ~= "table" then
		return
	end
	if #payload.ItemNetIDs > 50 then
		Log("[AutoLoot][NET] rejected ToggleWares list larger than 50")
		return
	end
	local ctx = ResolveSenderContext(userId)
	if not ctx then
		Log("[AutoLoot][NET] rejected ToggleWares from unknown user")
		return
	end

	local mark = payload.MarkAsWares == true
	local limit = 50
	local processed = 0
	for _, netId in ipairs(payload.ItemNetIDs) do
		if processed >= limit then
			Log("[AutoLoot][NET] ToggleWares list capped at " .. tostring(limit))
			break
		end
		if type(netId) ~= "number" and type(netId) ~= "string" then
			-- ignore malformed entries instead of letting them reach the entity API
		else
			local guid, it = ResolveNetItem({ NetID = netId })
			if guid then
				local authorized, owner = IsAuthorizedItemForContext(guid, ctx)
				if authorized then
					if mark then
						if AutoLoot.IsItemMarkedAsWares and AutoLoot.IsItemMarkedAsWares(guid) then
							-- Already marked: retry the transfer without re-marking.
							local fn = AutoLoot.TransferWaresItemToTreasurer or _G.TransferWaresItemToTreasurer
							if fn then
								pcall(fn, guid, nil, true)
							end
						else
							local markFn = AutoLoot.MarkItemAsWares or _G.MarkItemAsWares
							if markFn then
								-- MarkItemAsWares transfers internally; do not call
								-- the transfer a second time here.
								pcall(markFn, guid, owner, it, nil, true)
							end
						end
					else
						local clear = AutoLoot.ClearItemWaresState or _G.ClearItemWaresState
						if clear then
							-- ClearItemWaresState already skips the native
							-- SetMarkedAsWares call for containers/equipment,
							-- and ordinary items must lose the server-side
							-- wares mark too.
							pcall(clear, guid, "net-unmark")
						end
					end
					processed = processed + 1
				else
					Log(
						string.format(
							"[AutoLoot][NET] ToggleWares rejected %s for user %s: %s",
							Short(guid),
							tostring(ctx.userId),
							tostring(owner)
						)
					)
				end
			end
		end
	end
end

-- Client UI bridge for vanilla single-item "Mark as wares" (the flag
-- exists only on the client, so server polling cannot see it).
local function HandleWaresTransferRequest(payloadStr, userId)
	payloadStr = tostring(payloadStr or "")
	if #payloadStr > 4096 then
		Log("[AutoLoot][NET] rejected oversized wares transfer payload")
		return
	end
	-- Charge before JSON parsing, protection probes and sender resolution.
	if not AllowNetRequest(userId, "wares_transfer", 10, 5000) then
		Log("[AutoLoot][NET] wares transfer rate limited")
		return
	end
	local ok, payload = pcall(Ext.Json.Parse, payloadStr)
	if not ok or type(payload) ~= "table" then
		return
	end
	local ctx = ResolveSenderContext(userId)
	if not ctx then
		Log("[AutoLoot][NET] rejected wares transfer from unknown user")
		return
	end

	local guid, itemEntity = ResolveNetItem(payload)
	if not guid then
		return
	end
	-- Authorization comes first: an unauthorized item must not reach the most
	-- expensive per-item protection probe.
	local authorized, owner = IsAuthorizedItemForContext(guid, ctx)
	if not authorized then
		Log(
			string.format(
				"[AutoLoot][NET] wares transfer rejected %s for user %s: %s",
				Short(guid),
				tostring(ctx.userId),
				tostring(owner)
			)
		)
		return
	end
	-- A manual mark may include equipment and empty containers. The transfer
	-- checks sharing and capacity before unequipping gear.
	local protected, protectReason = (AutoLoot.IsProtectedFromWaresTransfer or _G.IsProtectedFromWaresTransfer)(
		guid,
		true
	)
	if protected then
		Log(
			string.format(
				"[AutoLoot][NET] wares transfer rejected %s: protected (%s)",
				Short(guid),
				tostring(protectReason)
			)
		)
		return
	end
	local moved = false
	local alreadyMarked = (AutoLoot.IsItemMarkedAsWares and AutoLoot.IsItemMarkedAsWares(guid)) or false
	if alreadyMarked then
		local fn = AutoLoot.TransferWaresItemToTreasurer or _G.TransferWaresItemToTreasurer
		if fn then
			pcall(function()
				moved = fn(guid, nil, true)
			end)
		end
	else
		local markFn = AutoLoot.MarkItemAsWares or _G.MarkItemAsWares
		if markFn then
			-- Second return value is the actual transfer result; the first only
			-- says the item was marked, which is not the same as moved.
			local okMark, result, transferResult = pcall(markFn, guid, owner, itemEntity, nil, true)
			moved = okMark and result == true and transferResult == true
		end
	end

	if moved then
		local short = AutoLoot.Short or _G.Short
		local label = short and short(guid) or tostring(guid)
		local waresLog = AutoLoot.Log or _G.Log or Ext.Utils.Print
		waresLog("[AutoLoot] Client wares request transferred item " .. label)
	end
end

RegisterAuthNetListener("Features.InventoryMultiSelect.NetMsg.ToggleWares", HandleToggleWares)
RegisterAuthNetListener("AutoLoot_RequestWaresTransfer", HandleWaresTransferRequest)

local initLog = AutoLoot.Log or _G.Log or Ext.Utils.Print
initLog("=== v9.90 INIT COMPLETE ===")

-- Manual wares from the vanilla context menu do not always reach the
-- Pickup-only mode: wares are marked and transferred when the item is picked
-- up or read. There is deliberately no periodic full-inventory wares sweep.

AutoLoot.GiveAttempts = 0
local GiveBookSettled = false

-- GetInventoryItems() on a DOS2 character returns item GUIDs (strings), not
-- item proxies. The v16 code read StatsId/Template from those strings, every
-- access failed under pcall, and a character who already owned the book looked
-- empty. Accept GUID strings, proxies and numeric handles; fall back to the
-- item template from Osiris if the entity proxy is not ready yet.
local function IsAutoLootBookItem(entry)
	if not entry then
		return false
	end
	local name = tostring(AutoLoot.AUTO_LOOT_BOOK_NAME or ""):lower()
	local guid = tostring(AutoLoot.AUTO_LOOT_BOOK_GUID or ""):lower()
	local full = tostring(AutoLoot.AUTO_LOOT_FULL or ""):lower()
	local function matches(v)
		if v == nil or v == "" then
			return false
		end
		v = tostring(v):lower()
		if v == full or v == name or v == guid then
			return true
		end
		-- Accept the base name with an optional root/item GUID suffix, but do
		-- not treat another book whose name merely starts with ours as the
		-- settings book.
		if name ~= "" and v:sub(1, #name) == name then
			local rest = v:sub(#name + 1)
			if rest == "" or rest:match("^_[0-9a-f%-]+$") then
				return true
			end
		end
		if guid ~= "" then
			local vGuid = NormalizeGuid(v)
			if vGuid and tostring(vGuid):lower() == guid then
				return true
			end
		end
		return false
	end

	if type(entry) ~= "table" and type(entry) ~= "userdata" then
		-- Item instance GUIDs look like BOOK_AutoLoot_Settings_<uuid>.
		if matches(entry) then
			return true
		end
		local resolved = nil
		pcall(function()
			resolved = (AutoLoot.SafeGetItemEntity and AutoLoot.SafeGetItemEntity(entry))
				or (_G.SafeGetItemEntity and _G.SafeGetItemEntity(entry))
		end)
		if not resolved then
			return false
		end
		entry = resolved
	end

	local it = entry
	local values = {}
	pcall(function()
		values[#values + 1] = it.StatsId
	end)
	pcall(function()
		values[#values + 1] = it.Stats and it.Stats.Name
	end)
	pcall(function()
		values[#values + 1] = it.Template
	end)
	pcall(function()
		values[#values + 1] = it.RootTemplate and it.RootTemplate.Name
	end)
	pcall(function()
		values[#values + 1] = it.RootTemplate and it.RootTemplate.Id
	end)
	pcall(function()
		values[#values + 1] = it.CurrentTemplate and it.CurrentTemplate.Id
	end)
	local itemGuid = it.MyGuid or it.Guid
	if itemGuid then
		pcall(function()
			values[#values + 1] = Osi.GetTemplate(itemGuid)
		end)
	end
	for _, v in ipairs(values) do
		if matches(v) then
			return true
		end
	end
	return false
end

local function GetInventoryEntryGuid(entry)
	if type(entry) == "string" then
		return NormalizeGuid(entry) or entry
	end
	if type(entry) == "number" then
		local ok, it = pcall(Ext.Entity.GetItem, entry)
		if ok and it and it.MyGuid then
			return it.MyGuid
		end
		return nil
	end
	if type(entry) == "userdata" then
		local ok, g = pcall(function()
			return entry.MyGuid
		end)
		if ok and g then
			return g
		end
	end
	return nil
end

local function HasBookInInventoryList(list, allowContainers, visited, depth)
	if type(list) ~= "table" then
		-- An empty inventory may be reported as nil; treat that as "no book".
		-- A thrown read is handled as unknown by CharacterHasBook.
		return false
	end
	visited = visited or {}
	depth = depth or 0
	local unknown = false
	for _, entry in pairs(list) do
		if IsAutoLootBookItem(entry) then
			return true
		end
		if allowContainers and depth < 4 then
			local g = GetInventoryEntryGuid(entry)
			if g and g ~= "" and not visited[g] then
				visited[g] = true
				local isContainer = false
				pcall(function()
					isContainer = (Osi.ItemIsContainer(g) == 1)
				end)
				if isContainer then
					local bag = nil
					pcall(function()
						bag = (AutoLoot.SafeGetItemEntity and AutoLoot.SafeGetItemEntity(g))
							or (_G.SafeGetItemEntity and _G.SafeGetItemEntity(g))
					end)
					if bag then
						local ok, nested = pcall(function()
							return bag:GetInventoryItems()
						end)
						if not ok then
							unknown = true
						else
							local nestedFound = HasBookInInventoryList(nested, true, visited, depth + 1)
							if nestedFound == true then
								return true
							end
							if nestedFound == nil then
								unknown = true
							end
						end
					end
				end
			end
		end
	end
	if unknown then
		return nil
	end
	return false
end

local function SafeGetBookCharacter(charGuid)
	local ent = nil
	pcall(function()
		ent = (AutoLoot.SafeGetCharacterEntity and AutoLoot.SafeGetCharacterEntity(charGuid))
			or (_G.SafeGetCharacterEntity and _G.SafeGetCharacterEntity(charGuid))
			or Ext.Entity.GetCharacter(charGuid)
	end)
	return ent
end

-- Presence is checked through the character inventory instead of
-- CharacterGetItemTemplateCount: that Osiris query is unreliable from Lua
-- (it can return 0 for a character who already has the book), which made the
-- mod hand out a duplicate on every mode toggle.
local function CharacterHasBook(charGuid)
	local ent = SafeGetBookCharacter(charGuid)
	if not ent then
		-- The entity is not available yet. Returning false here made the
		-- handout add a duplicate; let GiveBookToParty retry instead.
		return nil
	end

	local ok, list = pcall(function()
		return ent:GetInventoryItems()
	end)
	if not ok then
		-- An unreadable inventory is unknown, not empty. Returning false here
		-- would add a duplicate book instead of retrying the read.
		return nil
	end
	return HasBookInInventoryList(list, true)
end

-- Exact template match only: this is used for deleting a surplus copy and must
-- never touch a book whose name merely contains the mod's template string.
local function IsExactAutoLootBook(guid)
	if not guid or guid == "" then
		return false
	end
	local ok, tmpl = pcall(Osi.GetTemplate, guid)
	if not ok or not tmpl then
		return false
	end
	local t = tostring(tmpl):lower()
	return t == tostring(AutoLoot.AUTO_LOOT_FULL or ""):lower()
		or t == tostring(AutoLoot.AUTO_LOOT_BOOK_NAME or ""):lower()
		or t == tostring(AutoLoot.AUTO_LOOT_BOOK_GUID or ""):lower()
end

-- Collect exact settings-book copies from the character inventory, including
-- one or more nested containers. The presence check has the same depth limit;
-- a bag-in-bag copy must count as present or GiveBookToParty hands out a
-- duplicate that RemoveExtraBooks cannot see.
local function CollectExactAutoLootBooks(list, out, visited, depth, seenBooks)
	if type(list) ~= "table" then
		return
	end
	out = out or {}
	visited = visited or {}
	seenBooks = seenBooks or {}
	depth = depth or 0
	for _, entry in pairs(list) do
		local g = GetInventoryEntryGuid(entry)
		if g and g ~= "" then
			if IsExactAutoLootBook(g) then
				-- The same book can be reported twice by the inventory bindings
				-- (for example directly and through a nested bag). Never put
				-- the same GUID in `out` twice: RemoveExtraBooks would delete
				-- the only copy.
				local key = tostring(NormalizeGuid(g) or g):lower()
				if not seenBooks[key] then
					seenBooks[key] = true
					table.insert(out, g)
				end
			elseif depth < 4 and not visited[g] then
				visited[g] = true
				local isContainer = false
				pcall(function()
					isContainer = (Osi.ItemIsContainer(g) == 1)
				end)
				if isContainer then
					local bag = nil
					pcall(function()
						bag = (AutoLoot.SafeGetItemEntity and AutoLoot.SafeGetItemEntity(g))
							or (_G.SafeGetItemEntity and _G.SafeGetItemEntity(g))
					end)
					if bag then
						local ok, nested = pcall(function()
							return bag:GetInventoryItems()
						end)
						if ok then
							CollectExactAutoLootBooks(nested, out, visited, depth + 1, seenBooks)
						end
					end
				end
			end
		end
	end
	return out
end

-- v16 handed out one extra book to every owner because the inventory lookup
-- failed. Keep the first copy and remove the extras; the item is the mod's own
-- settings book, identified by an exact template match.
local function RemoveExtraBooks(charGuid)
	local ent = SafeGetBookCharacter(charGuid)
	if not ent then
		return
	end

	local books = {}
	local topLevelBooks = {}
	local topLevelSeen = {}
	pcall(function()
		local items = ent:GetInventoryItems()
		if type(items) == "table" then
			-- Prefer a direct top-level copy when duplicates exist. Keeping a
			-- nested copy while deleting the top-level one makes the book hard
			-- to find and can lose it when that bag is later sold.
			for _, entry in pairs(items) do
				local g = GetInventoryEntryGuid(entry)
				if g and g ~= "" and IsExactAutoLootBook(g) then
					local key = tostring(NormalizeGuid(g) or g):lower()
					if not topLevelSeen[key] then
						topLevelSeen[key] = true
						topLevelBooks[#topLevelBooks + 1] = g
					end
				end
			end
			CollectExactAutoLootBooks(items, books)
		end
	end)

	local kept = topLevelBooks[1] or books[1]
	local keptKey = kept and tostring(NormalizeGuid(kept) or kept):lower() or nil
	for i = 1, #books do
		local g = books[i]
		local key = tostring(NormalizeGuid(g) or g):lower()
		if key == keptKey then
			-- Defence in depth: even if a binding returns the kept GUID again,
			-- never call ItemRemove on it.
			if i > 1 then
				Log("[AutoLoot] ignored duplicate settings-book entry " .. Short(g))
			end
		else
			local ok, err = pcall(Osi.ItemRemove, g)
			local exists = nil
			if ok then
				pcall(function()
					local value = Osi.ObjectExists(g)
					if value == 1 or value == true then
						exists = true
					elseif value == 0 or value == false then
						exists = false
					end
				end)
			end
			if not ok then
				Log("[AutoLoot] failed to remove duplicate settings book " .. Short(g) .. ": " .. tostring(err))
			elseif exists == true then
				Log("[AutoLoot] duplicate settings book still present after removal: " .. Short(g))
			else
				Log("[AutoLoot] removed duplicate settings book " .. Short(g))
			end
		end
	end
	if kept then
		local keptExists = true
		pcall(function()
			local value = Osi.ObjectExists(kept)
			if value == 0 or value == false then
				keptExists = false
			end
		end)
		if not keptExists then
			Log("[AutoLoot] WARNING: kept settings book vanished during duplicate cleanup: " .. Short(kept))
		end
	end
end

-- Handout runs after WorldReady, but party join/resurrect events can still race
-- the player cache. Try the cache first, then the project party helper (which
-- queries the Osiris party DBs and origin fallbacks) and finally the host
-- character. The old code retried only the cache 20 times and spammed the log
-- while every party member already had the book.
local function GetBookRecipients()
	local list, seen = {}, {}
	local filterCurrent = AutoLoot.WorldReady == true
	local function add(g)
		if not g or g == "" or tostring(g):lower() == "s_player" then
			return
		end
		local norm = NormalizeGuid(g) or g
		-- Include dead current party members: their inventory survives
		-- resurrection, and filtering them out left them without the book until
		-- a reload or a new join event. IsPlayerOrPartyMember(..., true) still
		-- excludes dismissed companions.
		if filterCurrent and not IsPlayerOrPartyMember(norm, true) then
			return
		end
		if norm and #norm == 36 and not seen[norm] then
			seen[norm] = true
			table.insert(list, norm)
		end
	end

	for _, g in ipairs(GetCachedPlayers() or {}) do
		add(g)
	end

	local getter = AutoLoot.GetPartyMembers or _G.GetPartyMembers
	if getter then
		pcall(function()
			for _, g in ipairs(getter(nil) or {}) do
				add(g)
			end
		end)
	end

	if #list == 0 then
		pcall(function()
			add(Osi.CharacterGetHostCharacter())
		end)
	end

	return list
end

GiveBookToParty = function()
	pcall(RefreshPlayerCache, true)
	local players = GetBookRecipients()

	if #players == 0 then
		AutoLoot.GiveAttempts = (AutoLoot.GiveAttempts or 0) + 1
		if AutoLoot.GiveAttempts <= 3 then
			DebugLog("give_book_wait", "GiveBookToParty: party not ready, attempt " .. AutoLoot.GiveAttempts)
			ScheduleGiveBookToParty(2000)
		else
			DebugLog("give_book_wait", "GiveBookToParty: party not available; stopping retries")
			AutoLoot.GiveAttempts = 0
		end
		return
	end

	AutoLoot.GiveAttempts = 0

	local missing = {}
	local unknown = false
	for _, p in ipairs(players) do
		local hasBook = CharacterHasBook(p)
		if hasBook == nil then
			unknown = true
		elseif hasBook then
			RemoveExtraBooks(p)
		else
			table.insert(missing, p)
		end
	end

	local function retryUnknownEntities()
		if not unknown then
			AutoLoot.BookEntityAttempts = 0
			return
		end
		AutoLoot.BookEntityAttempts = (AutoLoot.BookEntityAttempts or 0) + 1
		if AutoLoot.BookEntityAttempts <= 3 then
			DebugLog("give_book_wait", "GiveBookToParty: character entity not ready; retrying")
			ScheduleGiveBookToParty(2000)
		else
			DebugLog("give_book_wait", "GiveBookToParty: entity still unavailable; stopping retries")
			AutoLoot.BookEntityAttempts = 0
		end
	end

	if #missing == 0 then
		AutoLoot.BookAddRetries = {}
		if not GiveBookSettled and not unknown then
			GiveBookSettled = true
			DebugLog("give_book_done", "GiveBookToParty: settings book already present for every party member")
		end
		retryUnknownEntities()
		return
	end
	GiveBookSettled = false

	-- Verify every add. A silent failure used to leave the member without the
	-- book until the next load; retry once per member, then stop instead of
	-- adding a copy on every party event.
	local addRetry = false
	for _, p in ipairs(missing) do
		Log("GiveBookToParty: выдаём книгу персонажу " .. Short(p))
		local ok, err = pcall(function()
			Osi.ItemTemplateAddTo(AutoLoot.AUTO_LOOT_FULL, p, 1, 0)
		end)
		local attempts = (AutoLoot.BookAddRetries and AutoLoot.BookAddRetries[p]) or 0
		if not ok then
			if attempts < 1 then
				AutoLoot.BookAddRetries = AutoLoot.BookAddRetries or {}
				AutoLoot.BookAddRetries[p] = attempts + 1
				addRetry = true
			end
			Log(
				"GiveBookToParty: не удалось выдать книгу персонажу "
					.. Short(p)
					.. ": "
					.. tostring(err)
			)
		else
			local hasBook = CharacterHasBook(p)
			if hasBook == true then
				if AutoLoot.BookAddRetries then
					AutoLoot.BookAddRetries[p] = nil
				end
			elseif hasBook == false then
				if attempts < 1 then
					AutoLoot.BookAddRetries = AutoLoot.BookAddRetries or {}
					AutoLoot.BookAddRetries[p] = attempts + 1
					addRetry = true
					Log(
						"GiveBookToParty: книга не появилась у "
							.. Short(p)
							.. "; повторяем один раз"
					)
				else
					Log(
						"GiveBookToParty: книга так и не появилась у "
							.. Short(p)
							.. "; больше не добавляем в этой сессии"
					)
				end
			else
				Log("GiveBookToParty: entity недоступен для проверки книги у " .. Short(p))
			end
		end
	end
	if addRetry then
		ScheduleGiveBookToParty(2000)
	end
	retryUnknownEntities()
end

ScheduleGiveBookToParty = function(delayMs)
	if giveBookCheckPending then
		return
	end
	giveBookCheckPending = true
	ScheduleCheck(delayMs, function()
		giveBookCheckPending = false
		GiveBookToParty()
	end)
end

Ext.Events.SessionLoaded:Subscribe(function()
	-- A co-op resync or reconnect can fire SessionLoaded without SavegameLoaded
	-- or GameStarted. Disarm and clear session state here as well; otherwise an
	-- armed mode, wares marks and opened-container state survive the reload.
	-- Reset must run before the ScheduleCheck calls below: it wipes pending
	-- checks and would drop them.
	SetWorldReady(false)
	ResetCollectionArm()
	ScheduleWorldReady(3000)
	pcall(function()
		local updateWeight = AutoLoot.UpdatePartyCarryWeight or _G.UpdatePartyCarryWeight
		if updateWeight then
			updateWeight()
		elseif Ext.ExtraData then
			Ext.ExtraData["CarryWeightBase"] = 900000
			if (Ext.ExtraData["CarryWeightPerStr"] or 0) < 10000 then
				Ext.ExtraData["CarryWeightPerStr"] = 10000
			end
		end
		if Ext.Stats and Ext.Stats.Get then
			local sN = Ext.Stats.Get("Shout_AutoLoot_Normal")
			if sN then
				sN.ActionPoints = 0
				sN.Requirements = ""
				sN.DisplayNameRef = "Auto Loot"
				sN.DescriptionRef =
					"Toggle auto-loot on/off. Automatically picks up unowned items around you. Radius and behaviour are configurable in the AutoLoot settings book."
			end

			local sS = Ext.Stats.Get("Shout_AutoLoot_Steal")
			if sS then
				sS.ActionPoints = 0
				sS.Requirements = ""
				sS.DisplayNameRef = "Auto Steal"
				sS.DescriptionRef =
					"Toggle auto-steal on/off. Picks up ALL items around you, including owned property. Radius and behaviour are configurable in the AutoLoot settings book."
			end

			-- ИСПРАВЛЕНИЕ: Синхронизация статов с клиентом
			if Ext.Stats.Sync then
				pcall(function()
					Ext.Stats.Sync()
				end)
			end
		end
	end)
	RequestClientLanguages()
	ScheduleCheck(6000, RequestClientLanguages)
	ScheduleCheck(5000, AdoptPendingLegacyLanguage)
	ScheduleCheck(3000, function()
		if AutoLoot.SyncInGameSettings then
			pcall(AutoLoot.SyncInGameSettings)
		end
	end)
end)

Ext.Osiris.RegisterListener("CharacterStatusApplied", 3, "after", function(target, status)
	if status ~= "ENCUMBERED" and status ~= "OVERENCUMBERED" then
		return
	end
	-- Non-party characters must be ignored before any settings/capacity work:
	-- GetPlayerConfig is lazy and would otherwise create entries for NPCs.
	if not IsPlayerOrPartyMember(target, true) then
		return
	end
	AutoLoot.ClearObsoleteEncumbrance(target, status)
end)

Ext.Osiris.RegisterListener("SavegameLoaded", 4, "after", function()
	SetWorldReady(false)
	ResetCollectionArm()
	ScheduleWorldReady(3000)
	AutoLoot.GiveAttempts = 0
	-- Hidden NPC natural weapons are invisible, undroppable and still count
	-- toward carry weight; remove any that older builds collected.
	ScheduleCheck(2500, function()
		local cleanup = AutoLoot.RemoveHiddenNpcTemplateItemsFromParty or _G.RemoveHiddenNpcTemplateItemsFromParty
		if cleanup then
			pcall(cleanup)
		end
	end)

	ScheduleCheck(3000, function()
		if CONFIG and CONFIG.REMOVE_STUCK_NPC_LOOT and AutoLoot.RemoveStuckNpcLootFromParty then
			pcall(AutoLoot.RemoveStuckNpcLootFromParty)
		end
	end)
	ScheduleCheck(1000, RequestClientLanguages)
	ScheduleCheck(5000, AdoptPendingLegacyLanguage)
end)

Ext.Osiris.RegisterListener("GameStarted", 2, "after", function()
	SetWorldReady(false)
	ResetCollectionArm()
	ScheduleWorldReady(3000)
	AutoLoot.GiveAttempts = 0
	ScheduleCheck(2500, function()
		local cleanup = AutoLoot.RemoveHiddenNpcTemplateItemsFromParty or _G.RemoveHiddenNpcTemplateItemsFromParty
		if cleanup then
			pcall(cleanup)
		end
	end)
	ScheduleCheck(1000, RequestClientLanguages)
	ScheduleCheck(5000, AdoptPendingLegacyLanguage)
end)

Ext.Events.GameStateChanged:Subscribe(function(e)
	if e.ToState == "Running" or e.ToState == "Game" then
		gameStateRunning = true
		AutoLoot.GiveAttempts = 0
		-- Returning from pause/menu/dialog must restore the readiness flag. The
		-- old handler only cleared it on the way out and nothing set it back.
		ScheduleCheck(1000, function()
			if AutoLoot.HasActiveLevel and AutoLoot.HasActiveLevel() then
				SetWorldReady(true)
				if not AutoLoot.CachedPlayers or #AutoLoot.CachedPlayers == 0 then
					pcall(RefreshPlayerCache)
				end
			end
		end)
	else
		gameStateRunning = false
		SetWorldReady(false)
		AutoLoot.CachedPlayers = nil
	end
end)

if Ext.Events and Ext.Events.SessionLoading then
	Ext.Events.SessionLoading:Subscribe(function()
		gameStateRunning = false
		SetWorldReady(false)
		AutoLoot.CachedPlayers = nil
	end)
end
if Ext.Events and Ext.Events.ResetCompleted then
	Ext.Events.ResetCompleted:Subscribe(function()
		gameStateRunning = false
		SetWorldReady(false)
		AutoLoot.CachedPlayers = nil
	end)
end

local function RefreshPartyWeight()
	if RefreshPlayerCache(true) then
		AutoLoot.UpdatePartyCarryWeight()
	end
end

Ext.Osiris.RegisterListener("CharacterLeftParty", 1, "after", function(char)
	DeactivatePlayerMode(char)
	ScheduleCheck(1, RefreshPartyWeight)
end)

Ext.Osiris.RegisterListener("CharacterJoinedParty", 1, "after", function(char)
	pcall(RefreshPartyWeight)
	ScheduleGiveBookToParty(2000)
	ScheduleCheck(1500, RequestClientLanguages)
end)

-- A party member who was dead during load or a join event is skipped by the
-- book handout while dead (or the add can fail); retry once they are back.
-- Keep the registration optional: an older Script Extender build without this
-- Osiris event must not abort the rest of the bootstrap.
pcall(function()
	Ext.Osiris.RegisterListener("CharacterResurrected", 1, "after", function(char)
		if not IsPlayerOrPartyMember(char, true) then
			return
		end
		local norm = NormalizeGuid(char) or char
		if AutoLoot.BookAddRetries then
			AutoLoot.BookAddRetries[norm] = nil
			AutoLoot.BookAddRetries[char] = nil
		end
		ScheduleCheck(100, RefreshPartyWeight)
		ScheduleGiveBookToParty(2000)
	end)
end)

AutoLoot.LastBookUse = {}

local function IsAutoLootTemplate(tmpl, itemGuid)
	if not tmpl and not itemGuid then
		return false
	end
	local t = tostring(tmpl or ""):lower()
	if t == AutoLoot.AUTO_LOOT_FULL:lower() then
		return true
	end
	if t == AutoLoot.AUTO_LOOT_BOOK_NAME:lower() then
		return true
	end
	if t == AutoLoot.AUTO_LOOT_BOOK_GUID:lower() then
		return true
	end
	if t:find(AutoLoot.AUTO_LOOT_BOOK_NAME:lower(), 1, true) then
		return true
	end
	if t:find(AutoLoot.AUTO_LOOT_BOOK_GUID:lower(), 1, true) then
		return true
	end
	if t:find("a3f8e7d2", 1, true) or t:find("a7e1c2d3", 1, true) or t:find("autoloot_settings", 1, true) then
		return true
	end
	if itemGuid and itemGuid ~= "" then
		local it = SafeGetItemEntity(itemGuid)
		if it then
			local sId = it.StatsId and tostring(it.StatsId):lower() or ""
			if sId:find("autoloot_settings", 1, true) or sId:find("a3f8e7d2", 1, true) then
				return true
			end
		end
	end
	return false
end
AutoLoot.IsAutoLootTemplate = IsAutoLootTemplate
_G.IsAutoLootTemplate = IsAutoLootTemplate

local lastBookReadTime = {}
AutoLoot.LastBookReadTime = lastBookReadTime

local function HandleBookRead(char, itemGuid)
	if not itemGuid or itemGuid == "" or not char or char == "" then
		return
	end
	if not IsPlayerOrPartyMember(char) then
		return
	end

	local tmpl = ""
	pcall(function()
		tmpl = Osi.GetTemplate(itemGuid) or ""
	end)
	if IsAutoLootTemplate(tmpl, itemGuid) then
		return
	end
	if
		(IsModSettingsBook and IsModSettingsBook(itemGuid, nil, tmpl))
		or (AutoLoot.IsModSettingsBook and AutoLoot.IsModSettingsBook(itemGuid, nil, tmpl))
	then
		return
	end

	-- Verify this is a readable book, letter, note, recipe and NOT a skillbook
	local isReadable = false
	if AutoLoot.IsReadableBookOrNote then
		isReadable = AutoLoot.IsReadableBookOrNote(itemGuid)
	elseif _G.IsReadableBookOrNote then
		isReadable = _G.IsReadableBookOrNote(itemGuid)
	end
	if not isReadable then
		return
	end

	-- Reading a book must not mark or move it while collection is paused after
	-- a load, or while the reader has AutoLoot switched off.
	local readerNorm = NormalizeGuid(char) or char
	local readerMode = AutoLoot.State[char] or AutoLoot.State[readerNorm] or 0
	if AutoLoot.CollectionArmed ~= true or readerMode == 0 then
		Log("[AutoLoot] Book read ignored: auto-collection is disarmed or off")
		return
	end

	local now = Ext.Utils.MonotonicTime()
	local readKey = tostring(readerNorm or char or "") .. "|" .. tostring(itemGuid)
	if lastBookReadTime[readKey] and (now - lastBookReadTime[readKey]) < 1200 then
		return
	end
	lastBookReadTime[readKey] = now

	-- Quest books, story items, equipment and containers must never be sent
	-- to the wares trader by the read-book hook. This also clears a stale
	-- wares mark from an older build.
	local protectFn = AutoLoot.IsProtectedFromWaresTransfer or _G.IsProtectedFromWaresTransfer
	if protectFn then
		local protected, reason = protectFn(itemGuid)
		if protected then
			local marked = false
			if AutoLoot.IsItemMarkedAsWares then
				marked = AutoLoot.IsItemMarkedAsWares(itemGuid) == true
			elseif _G.IsItemMarkedAsWares then
				marked = _G.IsItemMarkedAsWares(itemGuid) == true
			end
			local clearFn = AutoLoot.ClearItemWaresState or _G.ClearItemWaresState
			if marked and clearFn then
				pcall(clearFn, itemGuid, reason)
			end
			Log(string.format("[AutoLoot] Book read protected (%s): %s", tostring(reason), Short(itemGuid)))
			return
		end
	end

	local cfg = AutoLoot.GetPlayerSettings(char)
	local markWares = (cfg == nil) or (cfg.MARK_JUNK_AS_WARES ~= false)
	local shareParty = (cfg == nil) or (cfg.SMART_PARTY_DISTRIBUTION ~= false)

	-- Only mark books that are actually inside a party inventory; reading a
	-- world book on a table must never tag a world/owned object as wares.
	if markWares then
		local waresOwner = AutoLoot.ResolveWaresOwner and AutoLoot.ResolveWaresOwner(itemGuid) or nil
		if not waresOwner or waresOwner == "" then
			markWares = false
			Log("[AutoLoot] Book read: world book kept off the wares pipeline: " .. Short(itemGuid))
		end
	end

	-- Quest notes, letters, journals and documents are often not flagged as
	-- story items, so the generic protection above can miss them. They are safe
	-- to read but unsafe to auto-sell: keep them on the reader and let the
	-- player decide. Ordinary books and recipes still follow the wares setting.
	if markWares then
		local ent = (AutoLoot.SafeGetItemEntity and AutoLoot.SafeGetItemEntity(itemGuid))
			or (_G.SafeGetItemEntity and _G.SafeGetItemEntity(itemGuid))
		local sIdLower = ent and tostring(ent.StatsId or ""):lower() or ""
		local tmplLower = tostring(tmpl or ""):lower()
		local disp = ent and tostring(ent.CustomDisplayName or ent.DisplayName or ""):lower() or ""
		local itemText = sIdLower .. " " .. tmplLower .. " " .. disp
		if
			itemText:find("note", 1, true)
			or itemText:find("letter", 1, true)
			or itemText:find("journal", 1, true)
			or itemText:find("diary", 1, true)
			or itemText:find("document", 1, true)
			or itemText:find("paper", 1, true)
			or itemText:find("parchment", 1, true)
		then
			markWares = false
			Log("[AutoLoot] Book read: note/letter/journal kept off the wares pipeline: " .. Short(itemGuid), true)
		end
	end

	-- 1. Mark as wares for sale, only when the player enabled automatic junk
	-- marking. "Share with party" off keeps the book on the reader.
	if markWares then
		if AutoLoot.MarkItemAsWares then
			AutoLoot.MarkItemAsWares(itemGuid, char)
		elseif _G.MarkItemAsWares then
			_G.MarkItemAsWares(itemGuid, char)
		end

		if shareParty then
			-- MarkItemAsWares already runs TransferWaresItemToTreasurer
			-- internally and honors the owner's SMART_PARTY_DISTRIBUTION
			-- setting, so a second transfer here was redundant.
			Log(
				string.format(
					"[AutoLoot] Book read: wares transfer requested by MarkItemAsWares (shareParty=%s)",
					tostring(shareParty)
				)
			)
		end
	end

	-- 3. Visual feedback
	local speaker = char
	if not speaker or tostring(speaker):lower() == "s_player" then
		speaker = (AutoLoot.GetPartyLeaderGuid and AutoLoot.GetPartyLeaderGuid())
			or (_G.GetPartyLeaderGuid and _G.GetPartyLeaderGuid())
	end
	if speaker and speaker ~= "" and tostring(speaker):lower() ~= "s_player" then
		pcall(function()
			Osi.CharacterStatusText(speaker, GetBookReadText(char, markWares, shareParty))
		end)
	end
	Log(
		string.format(
			"[AutoLoot] Book read by %s (markWares=%s shareParty=%s): %s",
			Short(char),
			tostring(markWares),
			tostring(shareParty),
			Short(itemGuid)
		)
	)
end

local function OnBookUsed(char, tmpl, itemGuid)
	if not char then
		return
	end
	if not IsAutoLootTemplate(tmpl, itemGuid) then
		-- Normal books/notes are handled only after the book UI closes.
		-- Marking them on use transferred the book before it was read.
		return
	end

	local now = Ext.Utils.MonotonicTime()
	if AutoLoot.LastBookUse[char] and (now - AutoLoot.LastBookUse[char]) < 1500 then
		return
	end
	AutoLoot.LastBookUse[char] = now

	AutoLoot.CurrentSettingsSpeaker = char
	if SyncOsirisFlagsForPlayer then
		pcall(function()
			SyncOsirisFlagsForPlayer(char)
		end)
	end

	Log(">>> AutoLoot book USED by " .. Short(char))
	-- The story goal AutoLoot_01_Book normally opens the dialog through
	-- CharacterMoveToAndTalk. Keep a guarded fallback for the case where the
	-- goal is inactive (GM mode, mod conflict, or a missed story event).
	if AutoLoot.SettingsDialogSpeakers then
		AutoLoot.SettingsDialogSpeakers[char] = nil
	end
	AutoLoot.SettingsDialogOpenedAt = nil
	ScheduleCheck(600, function()
		if AutoLoot.SettingsDialogSpeakers and AutoLoot.SettingsDialogSpeakers[char] then
			return
		end
		if not AutoLoot.SettingsDialogSpeakers and AutoLoot.CurrentSettingsDialogInstance then
			return
		end
		if AutoLoot.SettingsDialogOpenedAt and (not AutoLoot.SettingsDialogSpeakers or next(AutoLoot.SettingsDialogSpeakers) == nil) then
			return
		end
		Log(">>> Settings dialog did not open; using guarded fallback")
		pcall(function()
			Osi.Proc_StartDialog(0, SETTINGS_DIALOG, char, char)
		end)
	end)
end

Ext.Osiris.RegisterListener("CharacterUsedItemTemplate", 3, "before", function(char, template, item)
	OnBookUsed(char, template, item)
end)

Ext.Osiris.RegisterListener("CharacterUsedItem", 2, "after", function(char, item)
	local tmpl = ""
	pcall(function()
		tmpl = Osi.GetTemplate(item) or ""
	end)
	OnBookUsed(char, tmpl, item)
end)

Ext.Osiris.RegisterListener("GameBookInterfaceClosed", 2, "after", function(item, char)
	HandleBookRead(char, item)
end)
AutoLoot.LoadSettingsFromFile()
