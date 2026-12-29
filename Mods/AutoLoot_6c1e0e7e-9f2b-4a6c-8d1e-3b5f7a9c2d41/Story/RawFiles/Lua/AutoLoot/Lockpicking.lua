-- AutoLoot/Lockpicking.lua
-- Thievery checks, key verification, lockpick consumption, and container unlocking

_G.AutoLoot = _G.AutoLoot or {}
local AutoLoot = _G.AutoLoot
local MODE_STEAL = _G.MODE_STEAL or 2
local IsContainerLocked = AutoLoot.IsContainerLocked or _G.IsContainerLocked
local function GetCharacterThievery(g)
	local lvl = 0
	local ch = SafeGetCharacterEntity(g)
	if ch and ch.Stats then
		local raw = ch.Stats.Thievery
		if type(raw) == "number" and raw > 0 then
			lvl = raw
		end
	end
	if lvl == 0 then
		pcall(function()
			local v = Osi.CharacterGetAbility(g, "Thievery")
			if type(v) == "number" and v > lvl then
				lvl = v
			end
		end)
	end
	return lvl
end

-- Only current, living party members may contribute lockpicking skill, keys,
-- or lockpicks. CachedPlayers can retain a dismissed companion, and their
-- inventory would otherwise still open containers or consume a lockpick.
local function GetPartyForLockpicking(leaderGuid)
	local list, seen = {}, {}
	local strictCurrent = AutoLoot.WorldReady == true
	local livingCheck = AutoLoot.IsLivingCurrentPartyMember or _G.IsLivingCurrentPartyMember
	local function add(g)
		if not g or g == "" or IsNullGuid(g) then
			return
		end
		local norm = NormalizeGuid(g) or g
		if #norm ~= 36 or seen[norm] then
			return
		end
		if strictCurrent then
			if livingCheck and not livingCheck(norm) then
				return
			end
		else
			local dead = false
			pcall(function()
				dead = (Osi.CharacterIsDead(norm) == 1)
			end)
			if dead then
				return
			end
		end
		seen[norm] = true
		list[#list + 1] = norm
	end

	add(leaderGuid)
	local getMembers = AutoLoot.GetPartyMembers or _G.GetPartyMembers
	if getMembers then
		local ok, members = pcall(getMembers, leaderGuid)
		if ok and type(members) == "table" then
			for _, pg in ipairs(members) do
				add(pg)
			end
		end
	end
	for _, pg in ipairs(GetCachedPlayers() or {}) do
		add(pg)
	end
	return list
end

local function GetPartyMaxThievery(g)
	local best = 0
	for _, pg in ipairs(GetPartyForLockpicking(g)) do
		local l = GetCharacterThievery(pg)
		if l > best then
			best = l
		end
	end
	return best
end

local function PartyHasKey(partyLeaderGuid, keyName)
	if not keyName or keyName == "" then
		return false
	end
	local keyLower = keyName:lower()
	local keyGuid = NormalizeGuid(keyLower)
	local visited = {}

	-- Keys are often kept inside a keychain/backpack. The old scan only
	-- looked at top-level inventory, so a locked container stayed locked even
	-- though the party owned its key. Track visited items while walking nested
	-- bags and return the item and its owner.
	local function CheckItem(iguid, ownerGuid)
		if not iguid or iguid == "" or visited[iguid] then
			return false
		end
		visited[iguid] = true

		local it = SafeGetItemEntity(iguid)
		if not it then
			return false
		end

		local itKey = ""
		pcall(function()
			if it.Key and it.Key ~= "" then
				itKey = it.Key
			end
		end)
		if itKey ~= "" and itKey:lower() == keyLower then
			return true, ownerGuid, iguid
		end

		local tmpl = tostring(
			it.CurrentTemplate and it.CurrentTemplate.Id or it.RootTemplate and it.RootTemplate.Id or ""
		):lower()
		local stat = tostring(it.StatsId or (it.Stats and it.Stats.Name) or ""):lower()
		if tmpl == keyLower or stat == keyLower or (#keyGuid == 36 and NormalizeGuid(tmpl) == keyGuid) then
			return true, ownerGuid, iguid
		end

		local isContainer = false
		pcall(function()
			isContainer = (Osi.ItemIsContainer(iguid) == 1)
		end)
		if isContainer then
			local contents = GetContainerContents and GetContainerContents(iguid, false) or {}
			for _, child in ipairs(contents) do
				local found, fpg, fguid = CheckItem(child, ownerGuid)
				if found then
					return true, fpg, fguid
				end
			end
		end
		return false
	end

	for _, pg in ipairs(GetPartyForLockpicking(partyLeaderGuid)) do
		local ch = SafeGetCharacterEntity(pg)
		if ch then
			local ok, items = pcall(function()
				return ch:GetInventoryItems()
			end)
			if ok and items then
				for _, iguid in ipairs(items) do
					local found, fpg, fguid = CheckItem(iguid, pg)
					if found then
						return true, fpg, fguid
					end
				end
			end
		end
	end
	return false
end

local function PartyHasLockpick(partyLeaderGuid)
	local players = GetPartyForLockpicking(partyLeaderGuid)
	for _, pg in ipairs(players) do
		local isUndead = false
		pcall(function()
			if Osi.IsTagged(pg, "UNDEAD") == 1 then
				isUndead = true
			end
		end)
		if not isUndead then
			pcall(function()
				local ch = SafeGetCharacterEntity(pg)
				if ch and ch.HasTag and ch:HasTag("UNDEAD") then
					isUndead = true
				end
			end)
		end
		if isUndead then
			-- Undead fingers only work while their owner can act. A dead or
			-- incapacitated undead party member must not grant free unlocks.
			local alive = true
			local conscious = true
			pcall(function()
				alive = (Osi.CharacterIsDead(pg) ~= 1)
			end)
			pcall(function()
				if Osi.CharacterIsIncapacitated then
					conscious = (Osi.CharacterIsIncapacitated(pg) ~= 1)
				end
			end)
			if alive and conscious then
				return true, pg, true, nil
			end
		end
	end

	local visited = {}
	local function CheckLockpick(iguid, ownerGuid)
		if not iguid or iguid == "" or visited[iguid] then
			return false
		end
		visited[iguid] = true
		local it = SafeGetItemEntity(iguid)
		if not it then
			return false
		end
		local tmpl = tostring(
			it.CurrentTemplate and it.CurrentTemplate.Id or it.RootTemplate and it.RootTemplate.Id or ""
		):lower()
		local stat = tostring(it.StatsId or (it.Stats and it.Stats.Name) or ""):lower()
		if tmpl:find("lockpick", 1, true) or stat:find("lockpick", 1, true) then
			return true, ownerGuid, false, iguid
		end
		local isContainer = false
		pcall(function()
			isContainer = (Osi.ItemIsContainer(iguid) == 1)
		end)
		if isContainer then
			local contents = GetContainerContents and GetContainerContents(iguid, false) or {}
			for _, child in ipairs(contents) do
				local found, fpg, fundead, fguid = CheckLockpick(child, ownerGuid)
				if found then
					return true, fpg, fundead, fguid
				end
			end
		end
		return false
	end

	for _, pg in ipairs(players) do
		local ch = SafeGetCharacterEntity(pg)
		if ch then
			local ok, items = pcall(function()
				return ch:GetInventoryItems()
			end)
			if ok and items then
				for _, iguid in ipairs(items) do
					local found, fpg, fundead, fguid = CheckLockpick(iguid, pg)
					if found then
						return true, fpg, fundead, fguid
					end
				end
			end
		end
	end

	return false, nil, false, nil
end

local function ConsumeLockpick(charGuid, lockpickItemGuid)
	if not lockpickItemGuid then
		return false
	end

	local function ReadAmount(guid)
		local okAmt, amt = pcall(Osi.ItemGetAmount, guid)
		if okAmt and type(amt) == "number" then
			return amt
		end
		local okEnt, entAmt = pcall(function()
			local it = SafeGetItemEntity(guid)
			return it and it.Amount or nil
		end)
		if okEnt and type(entAmt) == "number" then
			return entAmt
		end
		return nil
	end

	local function IsGone(guid)
		local okExists, exists = pcall(function()
			return Osi.ObjectExists(guid) == 1
		end)
		return okExists and exists == false
	end

	local beforeAmount = ReadAmount(lockpickItemGuid)
	if not beforeAmount or beforeAmount <= 0 then
		-- Never call ItemRemove when the stack count is unreadable: doing so
		-- would destroy an entire lockpick stack instead of one pick.
		return false
	end

	if beforeAmount > 1 then
		pcall(function()
			if not Osi.ItemTemplateRemoveFrom then
				return
			end
			local tmpl = Osi.GetTemplate(lockpickItemGuid)
			local owner = Osi.GetInventoryOwner(lockpickItemGuid) or charGuid
			if tmpl and tmpl ~= "" and owner and owner ~= "" then
				Osi.ItemTemplateRemoveFrom(tmpl, owner, 1)
			end
		end)
		local afterAmount = ReadAmount(lockpickItemGuid)
		if (type(afterAmount) == "number" and afterAmount < beforeAmount) or IsGone(lockpickItemGuid) then
			return true
		end
		pcall(function()
			local it = SafeGetItemEntity(lockpickItemGuid)
			if it and type(it.Amount) == "number" and it.Amount > 1 then
				it.Amount = beforeAmount - 1
			end
		end)
		afterAmount = ReadAmount(lockpickItemGuid)
		if type(afterAmount) == "number" then
			return afterAmount < beforeAmount
		end
		return IsGone(lockpickItemGuid)
	end

	local ok = pcall(function()
		Osi.ItemRemove(lockpickItemGuid)
	end)
	if not ok then
		return false
	end
	return IsGone(lockpickItemGuid)
end

local function CanUnlockContainer(workGuid, charGuid, mode, cfg)
	cfg = cfg or AutoLoot.GetPlayerSettings(charGuid)
	-- Locked containers are only opened automatically in Steal mode, unless
	-- the player explicitly enabled UNLOCK_IN_NORMAL_MODE in the settings book.
	if mode ~= MODE_STEAL and not (cfg and cfg.UNLOCK_IN_NORMAL_MODE == true) then
		return false
	end

	local norm = NormalizeGuid(workGuid)
	local isLocked = IsContainerLocked(workGuid) or (norm and norm ~= workGuid and IsContainerLocked(norm))
	if not isLocked then
		return true
	end

	local lockLevel = nil
	local keyName = ""
	-- Ext.CreateItemConstructor returns a constructor object, not an indexable
	-- table; the old c[1].LockLevel/Key probe was dead code and always fell
	-- through to the entity and NRD_ItemGetInt readers below.
	if lockLevel == nil or lockLevel == 0 then
		pcall(function()
			local it = SafeGetItemEntity(workGuid)
			if it then
				local level = it.LockLevel
				if (level == nil or level == 0) and it.Stats then
					level = it.Stats.LockLevel or level
				end
				if type(level) == "number" then
					lockLevel = level
				end
			end
		end)
	end
	if lockLevel == nil or lockLevel == 0 then
		pcall(function()
			local lvl = Osi.NRD_ItemGetInt(workGuid, "LockLevel")
			if type(lvl) == "number" then
				lockLevel = lvl
			end
		end)
	end
	if keyName == "" then
		pcall(function()
			local k = Osi.NRD_ItemGetString(workGuid, "Key")
			if type(k) == "string" and k ~= "" then
				keyName = k
			end
		end)
	end
	if keyName == "" then
		pcall(function()
			local it = SafeGetItemEntity(workGuid)
			if it and type(it.Key) == "string" and it.Key ~= "" then
				keyName = it.Key
			end
		end)
	end

	local function VerifyUnlocked(g)
		local locked = nil
		pcall(function()
			locked = Osi.ItemIsLocked(g)
		end)
		if locked ~= nil then
			return locked == 0 or locked == false
		end
		return not IsContainerLocked(g)
	end

	-- 1. Key check
	if keyName ~= "" and PartyHasKey(charGuid, keyName) then
		Log("[AutoLoot] Unlocking container " .. tostring(workGuid) .. " with matching key: " .. keyName)
		pcall(function()
			Osi.ItemUnLock(workGuid)
			if norm and norm ~= workGuid then
				Osi.ItemUnLock(norm)
			end
		end)
		if not VerifyUnlocked(workGuid) then
			Log("[AutoLoot] Key unlock did not take effect for " .. tostring(workGuid))
			return false
		end
		AutoLoot.UnlockedContainers[workGuid] = true
		if norm and norm ~= workGuid then
			AutoLoot.UnlockedContainers[norm] = true
		end
		return true
	end

	if lockLevel == nil then
		Log("[AutoLoot] Lock level unavailable for " .. tostring(workGuid))
		return false
	end

	-- 2. Quest / Key-only / Unpickable lock (LockLevel <= 0 or >= 99): cannot be picked with lockpicks!
	if lockLevel <= 0 or lockLevel >= 99 then
		Log(
			"[AutoLoot] Container "
				.. tostring(workGuid)
				.. " is quest/key-locked (LockLevel="
				.. lockLevel
				.. "), key required."
		)
		return false
	end

	-- 3. Thievery check
	local partyThievery = GetPartyMaxThievery(charGuid)
	if partyThievery < lockLevel then
		Log(
			"[AutoLoot] Container "
				.. tostring(workGuid)
				.. " requires Thievery "
				.. lockLevel
				.. ", party has "
				.. partyThievery
				.. " - skipped."
		)
		return false
	end

	-- 4. Lockpick check
	local hasLockpick, pickerGuid, isUndead, pickItemGuid = PartyHasLockpick(charGuid)
	if not hasLockpick then
		Log(
			"[AutoLoot] Container "
				.. tostring(workGuid)
				.. " lockpick required (LockLevel="
				.. lockLevel
				.. "), but party has no lockpicks or undead fingers."
		)
		return false
	end

	-- 5. Unlock container and consume lockpick if not undead
	-- Caller (ProcessContainer) opens the container with openingFromScan set.
	pcall(function()
		Osi.ItemUnLock(workGuid)
		local norm = NormalizeGuid(workGuid)
		if norm and norm ~= workGuid then
			Osi.ItemUnLock(norm)
		end
	end)
	if not VerifyUnlocked(workGuid) then
		-- The engine refused the unlock. Keep the lockpick: destroying it here
		-- was a silent item loss on quest/oddly-locked containers.
		Log("[AutoLoot] Lockpick attempt did not unlock " .. tostring(workGuid) .. "; pick kept.")
		return false
	end
	AutoLoot.UnlockedContainers[workGuid] = true
	if norm and norm ~= workGuid then
		AutoLoot.UnlockedContainers[norm] = true
	end
	local consumed = true
	if not isUndead and pickItemGuid then
		consumed = ConsumeLockpick(pickerGuid, pickItemGuid)
		if not consumed then
			Log(
				"[AutoLoot] Container "
					.. tostring(workGuid)
					.. " unlocked, but lockpick "
					.. tostring(pickItemGuid)
					.. " was not verified as consumed",
				true
			)
		end
	end

	Log(
		"[AutoLoot] Container "
			.. tostring(workGuid)
			.. " lockpicked! LockLevel="
			.. lockLevel
			.. ", party Thievery="
			.. partyThievery
			.. (isUndead and " (Undead finger)" or (consumed and " (consumed lockpick)" or " (lockpick not consumed)"))
	)
	return true
end

-- Export lockpicking to _G
_G.GetCharacterThievery = GetCharacterThievery
_G.GetPartyMaxThievery = GetPartyMaxThievery
_G.PartyHasKey = PartyHasKey
_G.PartyHasLockpick = PartyHasLockpick
_G.ConsumeLockpick = ConsumeLockpick
_G.CanUnlockContainer = CanUnlockContainer

AutoLoot.GetCharacterThievery = GetCharacterThievery
AutoLoot.GetPartyMaxThievery = GetPartyMaxThievery
AutoLoot.PartyHasKey = PartyHasKey
AutoLoot.PartyHasLockpick = PartyHasLockpick
AutoLoot.ConsumeLockpick = ConsumeLockpick
AutoLoot.CanUnlockContainer = CanUnlockContainer
