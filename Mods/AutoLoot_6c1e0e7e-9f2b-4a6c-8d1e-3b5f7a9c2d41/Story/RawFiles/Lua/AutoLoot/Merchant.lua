-- AutoLoot/Merchant.lua
-- Persistent junk merchant: Skeleton dressed in civilian rags with a bucket helmet
-- One active merchant per level; each level's merchant inventory is persisted
-- separately in the savegame and kept in the hidden void when not summoned.
-- Off-level rows are deliberately retained so their items are not destroyed.
-- fixed 20k gold stock, immortal, cannot fight, cannot join combat,
-- cannot be pickpocketed, neutral/friendly circle, dismisses cleanly on dialog or trade exit.

local MERCHANT_TEMPLATE_FULL = "AutoLoot_Skeleton_Merchant_b0a71d9c-43e8-4f52-9c16-7a2d5e8f301b"
local MERCHANT_TEMPLATE_RAW = "b0a71d9c-43e8-4f52-9c16-7a2d5e8f301b"
local LEGACY_MERCHANT_TEMPLATE = "5ab5d036-4606-4265-962e-c2e4d2d2408b"

local LEATHER_UPPER_FULL = "EQ_Armor_StarterLeather_UpperBody_A_a667c7d2-a104-4aca-891f-6839f1d0d134"
local LEATHER_UPPER_RAW = "a667c7d2-a104-4aca-891f-6839f1d0d134"

local LEATHER_LOWER_FULL = "EQ_Armor_StarterLeather_LowerBody_A_255b3e98-9ed5-4710-924c-84425b11648e"
local LEATHER_LOWER_RAW = "255b3e98-9ed5-4710-924c-84425b11648e"

local LEATHER_BOOTS_FULL = "EQ_Armor_StarterLeather_Legs_A_1f64742e-476b-4511-86cd-347655c35ad9"
local LEATHER_BOOTS_RAW = "1f64742e-476b-4511-86cd-347655c35ad9"

local LEATHER_GLOVES_FULL = "EQ_Armor_StarterLeather_Arms_A_9d919a7d-f09b-469e-8783-574f77204dc9"
local LEATHER_GLOVES_RAW = "9d919a7d-f09b-469e-8783-574f77204dc9"

local MERCHANT_TAG = "AUTOLOOT_JUNK_MERCHANT"
local MERCHANT_DIALOG = "AutoLoot_MerchantDialog"
local merchantRevision = 0
AutoLoot.MerchantDialogActive = false
local MERCHANT_NAMES = {
	Chinese = "骷髅商人",
	Chinesetraditional = "骷髏商人",
	English = "Skeleton Merchant",
	French = "Marchand squelette",
	German = "Skelett-Händler",
	Italian = "Mercante scheletro",
	Japanese = "スケルトン商人",
	Korean = "해골 상인",
	Polish = "Szkieletowy kupiec",
	Czech = "Kostlivý obchodník",
	Portuguesebrazil = "Esqueleto mercador",
	Russian = "Скелет-торговец",
	Spanish = "Mercader esqueleto",
	Amlatspanish = "Mercader esqueleto",
	Turkish = "İskelet Tüccar",
	Ukrainian = "Скелет-торговець",
	Indonesian = "Pedagang Kerangka",
	Vietnamese = "Thương nhân Bộ xương",
	Thai = "พ่อค้าโครงกระดูก",
}

local function GetMerchantName()
	local lang = _G.ActiveLanguage or (AutoLoot and AutoLoot.ActiveLanguage) or "English"
	return MERCHANT_NAMES[lang] or MERCHANT_NAMES.English
end

local function Log(msg)
	if AutoLoot and AutoLoot.Log then
		AutoLoot.Log(msg)
	else
		Ext.Utils.Print("[AutoLoot] " .. tostring(msg))
	end
end

local function Short(g)
	if not g then
		return "?"
	end
	return string.sub(tostring(g), 1, 8)
end

local function ScheduleCheck(delayMs, cb)
	if AutoLoot and AutoLoot.ScheduleCheck then
		AutoLoot.ScheduleCheck(delayMs, cb)
	elseif _G.ScheduleCheck then
		_G.ScheduleCheck(delayMs, cb)
	else
		cb()
	end
end

local function ExtractRawGuid(guid)
	if not guid then
		return nil
	end
	local s = tostring(guid):lower()
	return s:match(
		"[a-f0-9]%x%x%x%x%x%x%x%-[a-f0-9]%x%x%x%-[a-f0-9]%x%x%x%-[a-f0-9]%x%x%x%-[a-f0-9]%x%x%x%x%x%x%x%x%x%x%x"
	)
end

local function SafeTeleport(target, x, y, z)
	if not target or target == "" then
		return
	end
	local ok = pcall(function()
		Osi.TeleportToPosition(target, x, y, z, "", 0, 1)
	end)
	if not ok then
		pcall(function()
			Osi.TeleportToPosition(target, x, y, z, "", 0)
		end)
	end
end

local function SafeGetCharacterEntity(guid)
	if not guid or guid == "" then
		return nil
	end
	local fn = AutoLoot.SafeGetCharacterEntity or _G.SafeGetCharacterEntity
	if fn and fn ~= SafeGetCharacterEntity then
		return fn(guid)
	end
	local hasLvl = (AutoLoot and AutoLoot.HasActiveLevel and AutoLoot.HasActiveLevel())
		or (_G.HasActiveLevel and _G.HasActiveLevel())
	if not hasLvl then
		return nil
	end
	local raw = ExtractRawGuid(guid) or guid
	local ok, ch = pcall(Ext.Entity.GetCharacter, raw)
	if ok and ch and ch.MyGuid then
		return ch
	end
	local ok2, ch2 = pcall(Ext.Entity.GetCharacter, guid)
	if ok2 and ch2 and ch2.MyGuid then
		return ch2
	end
	return nil
end

local function IsValidActiveCharacter(guid)
	if not guid or guid == "" then
		return false
	end
	local ch = SafeGetCharacterEntity(guid)
	if not ch then
		return false
	end
	local isDead = false
	local raw = ExtractRawGuid(guid) or guid
	pcall(function()
		isDead = (Osi.CharacterIsDead(raw) == 1)
	end)
	if isDead then
		return false
	end
	return true
end

local function RestoreMistakenGolem()
	local hasLvl = (AutoLoot and AutoLoot.HasActiveLevel and AutoLoot.HasActiveLevel())
		or (_G.HasActiveLevel and _G.HasActiveLevel())
	if not hasLvl then
		return
	end

	local golemGuid = "584db8ce-8dcf-4906-bc6f-e51eb057de08"
	local ch = SafeGetCharacterEntity(golemGuid)
	if not ch then
		return
	end

	if AutoLoot.JunkMerchantGuid and tostring(AutoLoot.JunkMerchantGuid):find("584db8ce") then
		AutoLoot.JunkMerchantGuid = nil
	end

	local hasModTag = false
	pcall(function()
		if ch.HasTag and ch:HasTag(MERCHANT_TAG) then
			hasModTag = true
		end
	end)
	if hasModTag then
		Log("RestoreMistakenGolem: restoring Kniles' Flesh Golem 584db8ce to vanilla state...")
		pcall(function()
			Osi.ClearTag(golemGuid, MERCHANT_TAG)
			Osi.ClearTag(golemGuid, "GHOST")
			Osi.ClearTag(golemGuid, "ANIMAL")
			Osi.ClearTag(golemGuid, "ELEMENTAL")
			-- Ensure vanilla block pickpocket tag is preserved
			Osi.SetTag(golemGuid, "BLOCK_PICKPOCKET")

			ch.CustomDisplayName = nil
			Osi.CharacterSetCustomName(golemGuid, "")

			-- Remove only costume templates associated with the old merchant.
			local costumes = {
				Helmet = "0f653d13-3152-46d6-86a1-4b64b37e0668",
				Breast = LEATHER_UPPER_RAW,
				Leggings = LEATHER_LOWER_RAW,
				Boots = LEATHER_BOOTS_RAW,
				Gloves = LEATHER_GLOVES_RAW,
			}
			for slot, costume in pairs(costumes) do
				local item = Osi.CharacterGetEquippedItem(golemGuid, slot)
				if item and item ~= "" and ExtractRawGuid(Osi.GetTemplate(item)) == costume then
					Osi.ItemLockUnEquip(item, 0)
					Osi.CharacterUnequipItem(golemGuid, item)
					Osi.ItemRemove(item)
				end
			end

			Osi.SetVisible(golemGuid, 1)
			Osi.CharacterSetCanTrade(golemGuid, 0)
			Osi.CharacterSetImmortal(golemGuid, 0)
			Osi.SetCanFight(golemGuid, 1)
			Osi.SetCanJoinCombat(golemGuid, 1)

			-- Teleport back to cage if cage door exists
			local cageDoor = "S_FTJ_Torturer_Cage_Door_01_99b8a45e-32a4-4ab0-a378-93050a1c4fb4"
			local dx, dy, dz = Osi.GetPosition(cageDoor)
			if dx then
				SafeTeleport(golemGuid, dx, dy, dz)
				Log(
					string.format(
						"RestoreMistakenGolem: teleported flesh golem back to cage at (%.1f, %.1f, %.1f)",
						dx,
						dy,
						dz
					)
				)
			end
		end)
	end
end

local function IsJunkMerchant(guid)
	if not guid or guid == "" then
		return false
	end
	local raw = ExtractRawGuid(guid)
	local s = tostring(guid):lower()

	-- Explicitly blacklist Kniles' Flesh Golem (584db8ce) or any non-skeleton entity
	if s:find("584db8ce") or (raw and raw:find("584db8ce")) then
		return false
	end

	local ch = SafeGetCharacterEntity(guid)
	if not ch then
		return false
	end

	local hasMerchantTag = false
	pcall(function()
		hasMerchantTag = ch.HasTag and ch:HasTag(MERCHANT_TAG) or false
	end)
	if hasMerchantTag then
		if raw then
			AutoLoot.JunkMerchantGuid = raw
		end
		return true
	end

	-- Accept both the original template and the localized replacement during save migration.
	local tId = nil
	pcall(function()
		if ch.RootTemplate and ch.RootTemplate.Id then
			tId = tostring(ch.RootTemplate.Id):lower()
		elseif ch.Template and ch.Template.Id then
			tId = tostring(ch.Template.Id):lower()
		end
	end)

	if tId and (tId:find(LEGACY_MERCHANT_TEMPLATE) or tId:find(MERCHANT_TEMPLATE_RAW)) then
		if raw then
			AutoLoot.JunkMerchantGuid = raw
		end
		return true
	end

	return false
end

local function GetPersistedMerchantGuids()
	local state = AutoLoot.GetSaveState and AutoLoot.GetSaveState()
	if not state then
		return nil
	end
	if type(state.JunkMerchantGuids) ~= "table" then
		state.JunkMerchantGuids = {}
	end
	return state.JunkMerchantGuids
end

local function RememberMerchantGuid(guid)
	if not guid or guid == "" then
		return
	end
	local list = GetPersistedMerchantGuids()
	if not list then
		return
	end
	local raw = ExtractRawGuid(guid) or guid
	for _, existing in ipairs(list) do
		if existing == raw then
			return
		end
	end
	table.insert(list, raw)
	while #list > 32 do
		table.remove(list, 1)
	end
end

local function FindPersistedMerchant()
	local list = GetPersistedMerchantGuids()
	if not list then
		return nil
	end
	for _, g in ipairs(list) do
		if g and g ~= "" and IsJunkMerchant(g) and IsValidActiveCharacter(g) then
			local raw = ExtractRawGuid(g) or g
			AutoLoot.JunkMerchantGuid = raw
			return raw
		end
	end
end

local function FindMerchantGuid()
	if AutoLoot.JunkMerchantGuid and AutoLoot.JunkMerchantGuid ~= "" then
		if IsJunkMerchant(AutoLoot.JunkMerchantGuid) and IsValidActiveCharacter(AutoLoot.JunkMerchantGuid) then
			return AutoLoot.JunkMerchantGuid
		end
		AutoLoot.JunkMerchantGuid = nil
	end
	local persisted = FindPersistedMerchant()
	if persisted then
		return persisted
	end

	-- The DB survives region changes and save reloads, unlike the transient
	-- entity cache. Prefer a registered merchant that is active now; inactive
	-- rows simply cannot be resolved until their region loads.
	local okDb = pcall(function()
		if Osi.DB_AutoLoot_JunkMerchant and Osi.DB_AutoLoot_JunkMerchant.Get then
			local rows = Osi.DB_AutoLoot_JunkMerchant:Get(nil)
			for _, row in ipairs(rows or {}) do
				local g = row and row[1]
				if g and g ~= "" and IsJunkMerchant(g) and IsValidActiveCharacter(g) then
					local raw = ExtractRawGuid(g) or g
					AutoLoot.JunkMerchantGuid = raw
					RememberMerchantGuid(raw)
					return
				end
			end
		end
	end)
	if okDb and AutoLoot.JunkMerchantGuid and IsValidActiveCharacter(AutoLoot.JunkMerchantGuid) then
		return AutoLoot.JunkMerchantGuid
	end

	local okG, allChars = pcall(Ext.Entity.GetAllCharacterGuids)
	if okG and allChars then
		for _, cg in pairs(allChars) do
			if IsJunkMerchant(cg) and IsValidActiveCharacter(cg) then
				local raw = ExtractRawGuid(cg) or cg
				AutoLoot.JunkMerchantGuid = raw
				RememberMerchantGuid(raw)
				return raw
			end
		end
	end
	return nil
end

local function GetTargetMerchantGold()
	return 20000
end

local function RestockMerchantGold(merchantGuid)
	if not merchantGuid or merchantGuid == "" then
		return false
	end
	local targetGold = GetTargetMerchantGold()
	local ok, current = pcall(Osi.CharacterGetGold, merchantGuid)
	if not ok or type(current) ~= "number" then
		return false
	end
	if current < targetGold then
		local added, result = pcall(Osi.CharacterAddGold, merchantGuid, targetGold - current)
		local read, after = pcall(Osi.CharacterGetGold, merchantGuid)
		if not read or type(after) ~= "number" then
			return false
		end
		if (not added or result == false) and after < targetGold then
			pcall(
				Osi.ItemTemplateAddTo,
				"LOOT_Gold_Big_A_1c3c9c74-34a1-4685-989e-410dc080be6f",
				merchantGuid,
				targetGold - after,
				0
			)
			read, after = pcall(Osi.CharacterGetGold, merchantGuid)
		end
		if not read or type(after) ~= "number" or after < targetGold then
			return false
		end
		Log(string.format("Junk merchant gold restocked: %d -> %d", current, after))
	end
	return true
end

-- Ensure visual equipment: Starter leather hood, jacket, pants, boots, and gloves
local function EnsureMerchantSlot(m, slotName, fullTemplate, rawGuid, fallbackFull, fallbackRaw)
	local cur = nil
	pcall(function()
		cur = Osi.CharacterGetEquippedItem(m, slotName)
	end)
	if cur and cur ~= "" then
		local curTmpl = tostring(Osi.GetTemplate(cur) or ""):lower()
		if curTmpl:find(rawGuid:lower(), 1, true) or (fallbackRaw and curTmpl:find(fallbackRaw:lower(), 1, true)) then
			pcall(function()
				Osi.ItemLockUnEquip(cur, 1)
				Osi.ItemSetCanPickUp(cur, 0)
				Osi.ItemSetCanMove(cur, 0)
				Osi.ItemSetStoryItem(cur, 1)
			end)
			return cur
		else
			-- Unequip and remove old mismatched item (e.g. civilian rags or old bucket)
			pcall(function()
				Osi.ItemLockUnEquip(cur, 0)
				Osi.CharacterUnequipItem(m, cur)
				Osi.ItemRemove(cur)
			end)
		end
	end

	local function tryEquip(fTmpl, rGuid)
		if not fTmpl or not rGuid then
			return nil
		end
		local itm = nil
		pcall(function()
			itm = Osi.GetItemForItemTemplateInInventory(m, fTmpl)
		end)
		if not itm or itm == "" then
			pcall(function()
				itm = Osi.GetItemForItemTemplateInInventory(m, rGuid)
			end)
		end
		if not itm or itm == "" then
			pcall(function()
				Osi.ItemTemplateAddTo(fTmpl, m, 1, 0)
			end)
			pcall(function()
				itm = Osi.GetItemForItemTemplateInInventory(m, fTmpl)
			end)
			if not itm or itm == "" then
				pcall(function()
					Osi.ItemTemplateAddTo(rGuid, m, 1, 0)
				end)
				pcall(function()
					itm = Osi.GetItemForItemTemplateInInventory(m, rGuid)
				end)
			end
		end
		if not itm or itm == "" then
			local invItems = nil
			if AutoLoot and AutoLoot.GetContainerContents then
				invItems = AutoLoot.GetContainerContents(m, true)
			elseif _G.GetContainerContents then
				invItems = _G.GetContainerContents(m, true)
			end
			if invItems then
				for _, ig in ipairs(invItems) do
					local t = tostring(Osi.GetTemplate(ig) or ""):lower()
					if t:find(rGuid:lower(), 1, true) then
						itm = ig
						break
					end
				end
			end
		end

		if itm and itm ~= "" then
			pcall(function()
				Osi.CharacterEquipItem(m, itm)
				Osi.ItemLockUnEquip(itm, 1)
				Osi.ItemSetCanPickUp(itm, 0)
				Osi.ItemSetCanMove(itm, 0)
				Osi.ItemSetStoryItem(itm, 1)
			end)
			local equipped = nil
			pcall(function()
				equipped = Osi.CharacterGetEquippedItem(m, slotName)
			end)
			local function normGuid(x)
				return (NormalizeGuid and NormalizeGuid(x)) or tostring(x or ""):lower()
			end
			if not equipped or equipped == "" or normGuid(equipped) ~= normGuid(itm) then
				Log(
					string.format(
						"Merchant %s failed to equip %s in slot %s (slot has %s)",
						Short(m),
						fTmpl,
						slotName,
						Short(equipped)
					)
				)
				return nil
			end
			local ch = SafeGetCharacterEntity(m)
			if ch and ch.PlayerData then
				pcall(function()
					ch.PlayerData.HelmetOptionState = true
				end)
			end
			Log(string.format("Merchant %s equipped %s in slot %s (item %s)", Short(m), fTmpl, slotName, Short(itm)))
			return itm
		end
		return nil
	end

	local res = tryEquip(fullTemplate, rawGuid)
	if not res and fallbackFull and fallbackRaw then
		res = tryEquip(fallbackFull, fallbackRaw)
	end
	return res
end

local function EnsureMerchantEquipped(m)
	if not m or m == "" then
		return
	end
	pcall(function()
		EnsureMerchantSlot(m, "Breast", LEATHER_UPPER_FULL, LEATHER_UPPER_RAW)
		EnsureMerchantSlot(m, "Leggings", LEATHER_LOWER_FULL, LEATHER_LOWER_RAW)
		EnsureMerchantSlot(m, "Boots", LEATHER_BOOTS_FULL, LEATHER_BOOTS_RAW)
		EnsureMerchantSlot(m, "Gloves", LEATHER_GLOVES_FULL, LEATHER_GLOVES_RAW)
	end)
end

-- Configure status: Immortal, Neutral NPC, Cannot Fight, Max relation, Level 30, Cannot be pickpocketed
local function ConfigureMerchantStatus(m)
	if not m or m == "" then
		return
	end
	local raw = ExtractRawGuid(m) or m
	local targets = { m }
	-- raw equals m for a plain GUID; inserting both would write the same
	-- DB_Pickpocketed row twice per player on every configure pass.
	local seenTargets = { [m] = true }
	local function addTarget(t)
		if t and not seenTargets[t] then
			seenTargets[t] = true
			targets[#targets + 1] = t
		end
	end
	if raw then
		addTarget(raw)
		addTarget("CHARACTERGUID_" .. raw)
	end
	for _, target in ipairs(targets) do
		pcall(function()
			Osi.SetTag(target, "BLOCK_PICKPOCKET")
		end)
		pcall(function()
			Osi.SetTag(target, MERCHANT_TAG)
		end)
		pcall(function()
			Osi.CharacterSetCustomName(target, GetMerchantName())
		end)
	end
	pcall(function()
		Osi.DB_CannotPickpocketTags("BLOCK_PICKPOCKET")
	end)
	pcall(function()
		Osi.SetInvulnerable_UseProcSetInvulnerable(m, 1)
	end)

	-- Keep each registration stage independent. A failing faction or relation
	-- must not skip HP, level, pickpocket tags or the custom display name.
	pcall(function()
		Osi.CharacterSetImmortal(m, 1)
		Osi.SetCanFight(m, 0)
		Osi.SetCanJoinCombat(m, 0)
		Osi.CharacterSetCanTrade(m, 1)
		Osi.SetFaction(m, "Neutral NPC")
		Osi.CharacterSetRelationIndivFactionToFaction(m, "Hero", 100)
		Osi.CharacterSetHitpointsPercentage(m, 100.0)
		Osi.CharacterLevelUpTo(m, 30)
	end)

	-- Pickpocket blocking tags on all GUID representations
	pcall(function()
		for _, t in ipairs(targets) do
			pcall(function()
				Osi.SetTag(t, "GHOST")
			end)
			pcall(function()
				Osi.SetTag(t, "ANIMAL")
			end)
			pcall(function()
				Osi.SetTag(t, "ELEMENTAL")
			end)
		end
	end)

	for _, tag in ipairs({ "BLOCK_PICKPOCKET", "GHOST", "ANIMAL", MERCHANT_TAG }) do
		pcall(function()
			Osi.DB_CannotPickpocketTags(tag)
		end)
	end

	pcall(function()
		local ch = SafeGetCharacterEntity(m)
		if ch then
			pcall(function()
				ch.CustomDisplayName = GetMerchantName()
			end)
			if ch.PlayerData then
				pcall(function()
					ch.PlayerData.HelmetOptionState = true
				end)
			end
		end
	end)

	pcall(function()
		local players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
			or (_G.GetCachedPlayers and _G.GetCachedPlayers())
			or {}
		for _, p in ipairs(players) do
			pcall(function()
				Osi.CharacterSetRelationIndivFactionToIndivFaction(m, p, 100)
				local curAtt = Osi.CharacterGetAttitudeTowardsPlayer(m, p) or 0
				if curAtt < 100 then
					Osi.CharacterAddAttitudeTowardsPlayer(m, p, 100 - curAtt)
				end
				-- Register in DB_Pickpocketed so Osiris/crime logic flags merchant as already pickpocketed
				for _, t in ipairs(targets) do
					Osi.DB_Pickpocketed(p, t, "NULL_00000000-0000-0000-0000-000000000000")
				end
			end)
			-- Also add to PlayerData.PreviousPickpocketTargets if supported
			pcall(function()
				local pch = SafeGetCharacterEntity(p)
				if pch and pch.PlayerData and pch.PlayerData.PreviousPickpocketTargets then
					local pTargets = pch.PlayerData.PreviousPickpocketTargets
					local exists = false
					for _, t in ipairs(pTargets) do
						if t == raw or t == m then
							exists = true
							break
						end
					end
					if not exists then
						table.insert(pTargets, raw or m)
					end
				end
			end)
		end
	end)
end

local function EnsureMerchantExists(playerGuid)
	local curM = FindMerchantGuid()
	if curM and curM ~= "" and IsValidActiveCharacter(curM) then
		local currentTemplate = ""
		pcall(function()
			currentTemplate = tostring(Osi.GetTemplate(curM) or ""):lower()
		end)
		if
			currentTemplate:find(LEGACY_MERCHANT_TEMPLATE, 1, true)
			or currentTemplate:find("humans_hero_male_undead", 1, true)
		then
			local ok, err = pcall(function()
				Osi.CharacterTransform(curM, MERCHANT_TEMPLATE_FULL, 0, 0, 0, 0, 0, 1, 0)
			end)
			if ok then
				Log("Migrated existing merchant to localized skeleton template")
			else
				Log("Failed to migrate existing merchant template: " .. tostring(err))
			end
		end
		-- Keep registration steps independent. If the custom DB is unavailable,
		-- the dialog and tag must still be applied to the migrated merchant.
		pcall(function()
			Osi.DB_AutoLoot_JunkMerchant(curM)
		end)
		pcall(function()
			Osi.DB_Dialogs(curM, MERCHANT_DIALOG)
		end)
		pcall(function()
			Osi.SetTag(curM, MERCHANT_TAG)
		end)
		RememberMerchantGuid(curM)
		EnsureMerchantEquipped(curM)
		ConfigureMerchantStatus(curM)
		return curM
	end

	AutoLoot.JunkMerchantGuid = nil

	local px, py, pz
	pcall(function()
		px, py, pz = Osi.GetPosition(playerGuid)
	end)
	if not px then
		Log("EnsureMerchantExists: could not get position for player " .. Short(playerGuid))
		return nil
	end

	Log(
		string.format(
			"EnsureMerchantExists: spawning fresh merchant near player %s at (%.1f, %.1f, %.1f)...",
			Short(playerGuid),
			px,
			py,
			pz
		)
	)

	local newMerchant = nil
	pcall(function()
		newMerchant = Osi.CharacterCreateAtPosition(px, py, pz, MERCHANT_TEMPLATE_FULL, 0)
	end)
	if not newMerchant or newMerchant == "" then
		pcall(function()
			newMerchant = Osi.CharacterCreateAtPosition(px, py, pz, MERCHANT_TEMPLATE_RAW, 0)
		end)
	end

	if not newMerchant or newMerchant == "" then
		Log("EnsureMerchantExists: CharacterCreateAtPosition FAILED to create character!")
		return nil
	end

	Log("EnsureMerchantExists: successfully spawned merchant " .. tostring(newMerchant))
	AutoLoot.JunkMerchantGuid = newMerchant

	-- Keep registration steps independent. If the custom DB is unavailable,
	-- the dialog and tags must still be applied to the new merchant.
	pcall(function()
		Osi.DB_AutoLoot_JunkMerchant(newMerchant)
	end)
	pcall(function()
		Osi.DB_Dialogs(newMerchant, MERCHANT_DIALOG)
	end)
	pcall(function()
		Osi.SetTag(newMerchant, MERCHANT_TAG)
	end)
	pcall(function()
		Osi.SetTag(newMerchant, "BLOCK_PICKPOCKET")
	end)
	RememberMerchantGuid(newMerchant)

	local mName = GetMerchantName()
	pcall(function()
		Osi.CharacterSetCustomName(newMerchant, mName)
		local ch = SafeGetCharacterEntity(newMerchant)
		if ch then
			pcall(function()
				ch.CustomDisplayName = mName
			end)
		end
	end)

	local okSetup, setupError = pcall(function()
		EnsureMerchantEquipped(newMerchant)
		ConfigureMerchantStatus(newMerchant)
	end)
	if not okSetup then
		Log("Failed to configure junk merchant: " .. tostring(setupError))
	end
	Log(string.format("Junk merchant created: %s (%s)", Short(newMerchant), mName))

	return newMerchant
end

local function SummonJunkMerchant(playerGuid)
	if not playerGuid or playerGuid == "" then
		local players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
			or (_G.GetCachedPlayers and _G.GetCachedPlayers())
			or {}
		playerGuid = players[1]
	end
	if not playerGuid or playerGuid == "" then
		Log("SummonJunkMerchant: no player found to summon merchant next to!")
		return
	end

	Log("SummonJunkMerchant: requested for player " .. Short(playerGuid))

	local m = EnsureMerchantExists(playerGuid)
	if not m then
		Log("SummonJunkMerchant: failed to find or create junk merchant!")
		return
	end

	local px, py, pz
	pcall(function()
		px, py, pz = Osi.GetPosition(playerGuid)
	end)
	if not px then
		return
	end

	-- Safe placement next to player
	pcall(function()
		Osi.TeleportTo(m, playerGuid, "", 0, 1)
	end)
	local spawnX = px + 1.2
	local spawnY = py
	local spawnZ = pz + 1.2
	SafeTeleport(m, spawnX, spawnY, spawnZ)

	pcall(function()
		Osi.SetVisible(m, 1)
		Osi.CharacterSetCanTrade(m, 1)
		Osi.CharacterLookAt(m, playerGuid, 1)
		Osi.CharacterLookAt(playerGuid, m, 1)
		Osi.PlayEffect(m, "RS3_FX_Skills_Voodoo_Smoke_Root_Cast_01", "")
		Osi.PlaySound(m, "UI_Game_Cast_Success")
	end)

	merchantRevision = merchantRevision + 1
	local revision = merchantRevision
	AutoLoot.MerchantIsSummoned = true
	EnsureMerchantEquipped(m)
	ConfigureMerchantStatus(m)
	RestockMerchantGold(m)
	Log(
		string.format(
			"Junk merchant %s summoned next to %s at (%.1f, %.1f, %.1f)",
			Short(m),
			Short(playerGuid),
			spawnX,
			spawnY,
			spawnZ
		)
	)

	pcall(function()
		if Ext.Net and Ext.Net.BroadcastMessage then
			Ext.Net.BroadcastMessage("AutoLoot_SyncMerchant", tostring(m))
		end
	end)

	ScheduleCheck(350, function()
		if revision ~= merchantRevision then
			return
		end
		pcall(function()
			EnsureMerchantEquipped(m)
			ConfigureMerchantStatus(m)
			Osi.CharacterSetCanTrade(m, 1)
			Osi.Proc_StartDialog(0, MERCHANT_DIALOG, m, playerGuid)
			Log(string.format("Proc_StartDialog(%s, %s, %s) executed", MERCHANT_DIALOG, Short(m), Short(playerGuid)))
		end)
	end)
end

local function DismissJunkMerchant()
	merchantRevision = merchantRevision + 1
	local revision = merchantRevision
	AutoLoot.MerchantIsSummoned = false
	AutoLoot.MerchantDialogActive = false
	AutoLoot.MerchantDialogInstance = nil
	AutoLoot.MerchantTrade = nil

	local m = FindMerchantGuid()
	if not m or m == "" then
		return
	end

	pcall(function()
		Osi.PlayEffect(m, "RS3_FX_Skills_Voodoo_Smoke_Root_Cast_01", "")
		Osi.PlaySound(m, "UI_Game_Inventory_Close")
		Osi.SetVisible(m, 0)
		Osi.CharacterSetCanTrade(m, 0)
		Osi.SetCanFight(m, 0)
	end)
	-- Delay teleporting into the abyss so the dialog exit camera has fully blended back to the player
	ScheduleCheck(1500, function()
		if revision == merchantRevision then
			SafeTeleport(m, 0.0, 0.0, -500.0)
		end
	end)
	Log(string.format("Junk merchant %s dismissed into shadow (safe hidden position)", Short(m)))
end

-- Hook DialogStartRequested: if player clicks on merchant directly
Ext.Osiris.RegisterListener("DialogStartRequested", 2, "before", function(target, player)
	if IsJunkMerchant(target) then
		pcall(function()
			RestockMerchantGold(target)
			EnsureMerchantEquipped(target)
			ConfigureMerchantStatus(target)
			AutoLoot.MerchantIsSummoned = true
			Osi.CharacterSetCanTrade(target, 1)
			Osi.Proc_StartDialog(0, MERCHANT_DIALOG, target, player)
		end)
	end
end)

local lastTradeEndTime = 0
-- MerchantTrade is cleared by TradeEnds and DialogEnded, but a level change or
-- disconnect can end a trade without either event. Expire a stale record so it
-- cannot keep the merchant alive forever.
local MERCHANT_TRADE_TTL_MS = 10 * 60 * 1000
local function ActiveMerchantTrade()
	local trade = AutoLoot.MerchantTrade
	if not trade then
		return nil
	end
	local at = trade.at
	if type(at) == "number" and (Ext.Utils.MonotonicTime() - at) > MERCHANT_TRADE_TTL_MS then
		AutoLoot.MerchantTrade = nil
		Log("Merchant trade state expired after inactivity")
		return nil
	end
	return trade
end
AutoLoot.ActiveMerchantTrade = ActiveMerchantTrade
_G.ActiveMerchantTrade = ActiveMerchantTrade

Ext.Osiris.RegisterListener("TradeEnds", 2, "after", function(player, trader)
	local trade = ActiveMerchantTrade()
	if trade and NormalizeGuid(player) == trade.player and NormalizeGuid(trader) == trade.merchant then
		AutoLoot.MerchantTrade = nil
	end
	local isM = false
	if IsJunkMerchant(player) or IsJunkMerchant(trader) then
		isM = true
	end
	if isM then
		-- The GUID form or dialog instance may differ from the recorded state;
		-- any ended trade involving the junk merchant means that state is stale.
		AutoLoot.MerchantTrade = nil
		local now = Ext.Utils.MonotonicTime()
		if (now - lastTradeEndTime) > 1000 then
			lastTradeEndTime = now
			Log("Junk merchant trade window closed")
			ScheduleCheck(500, function()
				if AutoLoot.MerchantDialogActive then
					-- A new merchant dialog was opened; let its own end event
					-- decide whether to dismiss.
					return
				end
				if AutoLoot.MerchantIsSummoned and not ActiveMerchantTrade() then
					DismissJunkMerchant()
				end
			end)
		end
	end
end)

local CANNOT_PICKPOCKET_TEXTS = {
	English = "Cannot pickpocket!",
	Russian = "Нельзя обокрасть!",
	German = "Taschendiebstahl nicht möglich!",
	French = "Vol à la tire impossible !",
	Spanish = "¡No se puede robar!",
	Amlatspanish = "¡No se puede robar!",
	Italian = "Impossibile borseggiare!",
	Polish = "Nie można okraść!",
	Chinese = "无法扒窃！",
	Chinesetraditional = "無法扒竊！",
	Japanese = "スリはできません！",
	Korean = "소매치기할 수 없습니다!",
	Turkish = "Yankesicilik yapılamaz!",
	Ukrainian = "Не можна обікрасти!",
	Indonesian = "Tidak bisa mencopet!",
	Vietnamese = "Không thể móc túi!",
	Thai = "ขโมยไม่ได้!",
}

local function GetCannotPickpocketText(charGuid)
	local lang = (AutoLoot and AutoLoot.LanguageForCharacter and AutoLoot.LanguageForCharacter(charGuid))
		or _G.ActiveLanguage
		or (AutoLoot and AutoLoot.ActiveLanguage)
		or "English"
	return CANNOT_PICKPOCKET_TEXTS[lang] or "Cannot pickpocket!"
end

-- Completely block pickpocketing on the junk merchant. Do not call
-- StartPickpocket from inside RequestPickpocket: that can re-enter the same
-- handler and reopen the UI indefinitely.
local pickpocketBlockBusy = false
local function BlockPickpocketAttempt(player, target, context)
	if pickpocketBlockBusy then
		return
	end
	pickpocketBlockBusy = true
	pcall(function()
		Osi.DB_PickpocketingBlocked(1)
		Osi.Proc_StartDialog(1, "GEB_AD_CannotPickpocket", player)
		Osi.CharacterStatusText(target, GetCannotPickpocketText(player))
		Osi.PlaySound(target, "UI_Game_Inventory_Error")
	end)
	pickpocketBlockBusy = false
	Log(
		string.format(
			"Pickpocket BLOCKED (%s) on junk merchant %s from player %s",
			tostring(context),
			Short(target),
			Short(player)
		)
	)
end

Ext.Osiris.RegisterListener("RequestPickpocket", 2, "before", function(player, target)
	if IsJunkMerchant(target) then
		BlockPickpocketAttempt(player, target, "RequestPickpocket before")
	end
end)

Ext.Osiris.RegisterListener("RequestPickpocket", 2, "after", function(player, target)
	if IsJunkMerchant(target) then
		pcall(function()
			Osi.DB_PickpocketingBlocked(1)
		end)
		Log(
			string.format(
				"Pickpocket BLOCKED (RequestPickpocket after) on junk merchant %s from player %s",
				Short(target),
				Short(player)
			)
		)
	end
end)

Ext.Osiris.RegisterListener("CharacterPickpocketSuccess", 4, "before", function(thief, victim, item, amount)
	if IsJunkMerchant(victim) then
		amount = math.max(1, tonumber(amount) or 1)
		pcall(function()
			Osi.ItemToInventory(item, victim, amount, 0, 0)
			Osi.CharacterStatusText(victim, GetCannotPickpocketText(thief))
			Osi.PlaySound(victim, "UI_Game_Inventory_Error")
		end)
		Log(
			string.format(
				"CharacterPickpocketSuccess: reverted item %s to junk merchant from %s",
				Short(item),
				Short(thief)
			)
		)
	end
end)

-- Combat and damage immunity: prevent damage and restore HP if the engine still reports a hit.
Ext.Osiris.RegisterListener("CharacterReceivedDamage", 3, "after", function(target, damage, source)
	if IsJunkMerchant(target) then
		pcall(function()
			Osi.CharacterSetHitpointsPercentage(target, 100.0)
			Osi.LeaveCombat(target)
		end)
	end
end)

Ext.Osiris.RegisterListener("ObjectEnteredCombat", 2, "after", function(target, combatId)
	if IsJunkMerchant(target) then
		pcall(function()
			Osi.LeaveCombat(target)
		end)
	end
end)

-- Restock gold on party level-up
Ext.Osiris.RegisterListener("CharacterLeveledUp", 1, "after", function(char)
	local isP = false
	if IsPlayerOrPartyMember then
		isP = IsPlayerOrPartyMember(char)
	elseif AutoLoot and AutoLoot.IsPlayerOrPartyMember then
		isP = AutoLoot.IsPlayerOrPartyMember(char)
	end
	if isP then
		local m = FindMerchantGuid()
		if m and m ~= "" then
			RestockMerchantGold(m)
		end
	end
end)

-- Distance Watchdog: if player walks away (> 10m), merchant quietly dismisses
local LastWatchdogTime = 0
Ext.Events.Tick:Subscribe(function()
	if not AutoLoot.MerchantIsSummoned then
		return
	end
	local m = FindMerchantGuid()
	if not m or m == "" then
		return
	end

	local now = Ext.Utils.MonotonicTime()
	if (now - LastWatchdogTime) < 2000 then
		return
	end
	LastWatchdogTime = now

	local mx, my, mz
	pcall(function()
		mx, my, mz = Osi.GetPosition(m)
	end)
	if not mx then
		return
	end

	local players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
		or (_G.GetCachedPlayers and _G.GetCachedPlayers())
		or {}
	-- An empty or unreadable player list must not dismiss the merchant: minDist
	-- would stay at its seed value.
	if #players == 0 then
		return
	end
	-- Dismissing mid-dialog or mid-trade would close the window under the player.
	if AutoLoot.MerchantDialogActive or ActiveMerchantTrade() then
		return
	end
	local minDist = 999999
	local measured = false
	for _, p in ipairs(players) do
		local px, py, pz
		pcall(function()
			px, py, pz = Osi.GetPosition(p)
		end)
		if px then
			measured = true
			local dx = mx - px
			local dy = my - py
			local dz = mz - pz
			local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
			if dist < minDist then
				minDist = dist
			end
		end
	end

	if not measured then
		return
	end
	if minDist > 10.0 then
		Log(string.format("Junk merchant auto-dismissed: player moved away (dist: %.1fm > 10m)", minDist))
		DismissJunkMerchant()
	end
end)

-- Cleanup leftover merchant from previous sessions: tuck him into the void safely after world is ready
local function CleanupOrphanedMerchant()
	local isReady = AutoLoot.WorldReady == true
	local hasLvl = (AutoLoot and AutoLoot.HasActiveLevel and AutoLoot.HasActiveLevel())
		or (_G.HasActiveLevel and _G.HasActiveLevel())
	if not isReady or not hasLvl then
		return
	end
	if Ext.Osiris.IsCallable and not Ext.Osiris.IsCallable() then
		return
	end

	RestoreMistakenGolem()

	local okG, allChars = pcall(Ext.Entity.GetAllCharacters)
	if okG and allChars then
		for _, ch in pairs(allChars) do
			local cg = ch and (ch.MyGuid or ch.Guid)
			if cg and IsJunkMerchant(cg) then
				AutoLoot.JunkMerchantGuid = cg
				AutoLoot.MerchantIsSummoned = false
				AutoLoot.MerchantDialogActive = false
				AutoLoot.MerchantDialogInstance = nil
				AutoLoot.MerchantTrade = nil
				pcall(function()
					Osi.SetVisible(cg, 0)
					Osi.CharacterSetCanTrade(cg, 0)
					Osi.SetCanFight(cg, 0)
				end)
				SafeTeleport(cg, 0.0, 0.0, -500.0)
				EnsureMerchantEquipped(cg)
				ConfigureMerchantStatus(cg)
				Log("CleanupOrphanedMerchant: tucked leftover merchant into void: " .. Short(cg))
			end
		end
	end
end

local function ScheduleMerchantCleanup(delay)
	merchantRevision = merchantRevision + 1
	local revision = merchantRevision
	ScheduleCheck(delay, function()
		if revision == merchantRevision then
			CleanupOrphanedMerchant()
		end
	end)
end

-- Export functions
AutoLoot.FindMerchantGuid = FindMerchantGuid
AutoLoot.IsJunkMerchant = IsJunkMerchant
AutoLoot.SummonJunkMerchant = SummonJunkMerchant
AutoLoot.DismissJunkMerchant = DismissJunkMerchant
AutoLoot.RestockMerchantGold = RestockMerchantGold
AutoLoot.EnsureMerchantExists = EnsureMerchantExists
AutoLoot.EnsureMerchantEquipped = EnsureMerchantEquipped
AutoLoot.ConfigureMerchantStatus = ConfigureMerchantStatus
AutoLoot.CleanupOrphanedMerchant = CleanupOrphanedMerchant
AutoLoot.ScheduleMerchantCleanup = ScheduleMerchantCleanup

_G.FindMerchantGuid = FindMerchantGuid
_G.IsJunkMerchant = IsJunkMerchant
_G.SummonJunkMerchant = SummonJunkMerchant
_G.DismissJunkMerchant = DismissJunkMerchant
