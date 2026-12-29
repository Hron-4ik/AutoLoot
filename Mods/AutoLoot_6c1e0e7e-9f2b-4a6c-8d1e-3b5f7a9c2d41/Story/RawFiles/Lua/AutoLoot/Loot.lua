-- AutoLoot/Loot.lua
-- Item collection, container contents extraction, lucky charm, barter, bags, and container processing

_G.AutoLoot = _G.AutoLoot or {}
local AutoLoot = _G.AutoLoot
AutoLoot.LootBuild = "9.90"
if Ext and Ext.Utils and Ext.Utils.Print then
	Ext.Utils.Print("[AutoLoot] Loot module build: " .. AutoLoot.LootBuild)
end
local CONFIG = AutoLoot.CONFIG or _G.CONFIG
local PartyScoring = AutoLoot.PartyScoring or _G.PartyScoring
local BAG_KEYWORDS = AutoLoot.BAG_KEYWORDS or _G.BAG_KEYWORDS
local MODE_OFF = _G.MODE_OFF or 0
local MODE_STEAL = _G.MODE_STEAL or 2
local IsContainerLocked = AutoLoot.IsContainerLocked or _G.IsContainerLocked

-- Osi.GetTemplate can raise for a despawned item. Most callers only need the
-- template name; return an empty string instead of aborting a scan or sort.
local function SafeGetTemplate(guid)
	return tostring((AutoLoot.SafeGetTemplate and AutoLoot.SafeGetTemplate(guid)) or "")
end

-- The capacity guard belongs to the character who will RECEIVE the item.
-- Reading it from the picker/source let one character's "off" setting disable
-- the guard for every destination in the party. The global CONFIG switch
-- still disables the feature for everyone.
local function OverloadGuardEnabledFor(charGuid)
	if CONFIG and CONFIG.OVERLOAD_GUARD == false then
		return false
	end
	if not charGuid or charGuid == "" or tostring(charGuid):lower() == "s_player" then
		return true
	end
	local cfg = AutoLoot.GetPlayerSettings and AutoLoot.GetPlayerSettings(charGuid)
	return cfg == nil or cfg.OVERLOAD_GUARD ~= false
end
AutoLoot.OverloadGuardEnabledFor = OverloadGuardEnabledFor
_G.OverloadGuardEnabledFor = OverloadGuardEnabledFor

local GetPartyMembers = nil
local IsContainerOpened
local function IsUncollectable(g)
	local t = UncollectableItems[g]
	if not t then
		return false
	end
	if (Ext.Utils.MonotonicTime() - t) > CONFIG.UNCOLLECTABLE_TTL then
		UncollectableItems[g] = nil
		return false
	end
	return true
end
local function MarkUncollectable(g)
	UncollectableItems[g] = Ext.Utils.MonotonicTime()
end

local function IsDroppedItem(g)
	if not g or g == "" then
		return false
	end
	local playerDropped = AutoLoot.PlayerDropped or _G.PlayerDropped
	if playerDropped and playerDropped[g] then
		return true
	end
	local tbl = AutoLoot.DroppedItems or _G.DroppedItems or DroppedItems or {}
	local t = tbl[g]
	if not t then
		return false
	end
	-- A bounded grace period keeps inventory removals from blocking
	-- collection for the rest of the session.
	local grace = (CONFIG and CONFIG.DROPPED_ITEM_GRACE) or 15000
	if (Ext.Utils.MonotonicTime() - t) > grace then
		tbl[g] = nil
		return false
	end
	return true
end

local LUCKY_CHARM_TEXTS = {
	Russian = "Везунчик!",
	English = "Lucky Charm!",
	German = "Glücksbringer!",
	French = "Porte-bonheur !",
	Spanish = "¡Amuleto de la suerte!",
	Amlatspanish = "¡Amuleto de la suerte!",
	Italian = "Portafortuna!",
	Polish = "Szczęśliwy traf!",
	Chinese = "幸运护符！",
	Chinesetraditional = "幸運護符！",
	Korean = "행운의 부적!",
	Japanese = "幸運のお守り！",
	Portuguesebrazil = "Amuleto da sorte!",
	Czech = "Šťastná trefa!",
	Ukrainian = "Щасливчик!",
	Turkish = "Şans Tılsımı!",
	Hungarian = "Szerencsetalizmán!",
	Vietnamese = "Bùa may mắn!",
	Romanian = "Talisman norocos!",
	Thai = "เครื่องรางนำโชค!",
	Indonesian = "Jimat Keberuntungan!",
}

local function GetLuckyText()
	local lang = _G.ActiveLanguage or (AutoLoot and AutoLoot.ActiveLanguage) or "English"
	return LUCKY_CHARM_TEXTS[lang] or "Lucky Charm!"
end

local function TryNotify(g, n, r, itemGuid)
	local cfg = AutoLoot.GetPlayerSettings(g)
	if not cfg.NOTIFY_VALUABLE_ITEMS then
		return
	end
	if GetRarityRank(r) < GetRarityRank(CONFIG.MIN_RARITY_FOR_NOTIFY) then
		return
	end
	local displayName = n
	if itemGuid then
		local it = SafeGetItemEntity(itemGuid)
		if it then
			pcall(function()
				if it.CustomDisplayName and it.CustomDisplayName ~= "" then
					displayName = it.CustomDisplayName
				elseif it.DisplayName and it.DisplayName ~= "" then
					displayName = it.DisplayName
				end
			end)
		end
	end
	Log(string.format("Valuable loot: %s [%s] picked by %s", tostring(displayName), tostring(r), tostring(g)))
	pcall(function()
		if displayName and displayName ~= "" then
			Osi.CharacterStatusText(g, tostring(displayName) .. " [" .. tostring(r) .. "]")
		end
	end)
end

local function GetItemStatsType(it)
	if not it or not it.Stats then
		return ""
	end
	local ok, t = pcall(function()
		return it.Stats.ItemType
	end)
	return (ok and t and tostring(t):lower()) or ""
end

local function GetItemStatsWeaponType(it)
	if not it or not it.Stats then
		return ""
	end
	local ok, wt = pcall(function()
		return it.Stats.WeaponType
	end)
	return (ok and wt and tostring(wt):lower()) or ""
end

local function GetItemStatsSlot(it)
	if not it or not it.Stats then
		return ""
	end
	local ok, s = pcall(function()
		return it.Stats.Slot or it.Stats.ItemSlot
	end)
	return (ok and s and tostring(s):lower()) or ""
end

-- Localized display names are a fallback, not the primary key. This appends a
-- language-neutral ASCII alias built from StatsId/template so keyword
-- classifiers keep working on clients whose language has no keyword list.
local function GetMatchName(it, displayName)
	local alias = ""
	if AutoLoot.ItemRules and AutoLoot.ItemRules.StatsWords then
		local statsId, tmplName = nil, nil
		if it then
			pcall(function()
				statsId = it.StatsId
				if it.RootTemplate then
					tmplName = it.RootTemplate.Name
				end
			end)
		end
		alias = AutoLoot.ItemRules.StatsWords(statsId, tmplName)
	end
	local dn = tostring(displayName or "")
	if alias == "" then
		return dn
	end
	if dn == "" then
		return alias
	end
	return alias .. " " .. dn
end

local function GetBarterLevel(g)
	if not g or g == "" then
		return 0
	end
	local lvl = 0
	local ch = SafeGetCharacterEntity(g)
	if ch and ch.Stats and type(ch.Stats.Barter) == "number" then
		lvl = ch.Stats.Barter
	end
	if lvl <= 0 then
		local ok, val = pcall(Osi.CharacterGetAbility, g, "Barter")
		if ok and type(val) == "number" and val > 0 then
			lvl = val
		end
	end
	return lvl
end

local function GetBestPartyCandidate(pickerGuid, scoreFn)
	local bestChar = nil
	local bestScore = -1

	-- Build the candidate set as a union of GetPartyMembers() and the raw
	-- player cache. Neither source is reliable on its own in every story
	-- state: GetPartyMembers() can filter a valid companion out, while the
	-- cache can be stale/incomplete. The union keeps every known member and
	-- still never re-filters candidates through CharacterIsInPartyWith().
	local cached = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
		or (_G.GetCachedPlayers and _G.GetCachedPlayers())
		or AutoLoot.CachedPlayers
		or {}
	local cachedCount = cached and #cached or 0
	local strictCurrent = AutoLoot.WorldReady == true
	local livingCheck = AutoLoot.IsLivingCurrentPartyMember or _G.IsLivingCurrentPartyMember
	local function pickerEligible(norm)
		if not norm or norm == "" then
			return false
		end
		if not strictCurrent then
			return true
		end
		if livingCheck then
			return livingCheck(norm) == true
		end
		local dead = false
		pcall(function()
			dead = (Osi.CharacterIsDead(norm) == 1)
		end)
		return not dead
	end

	local party = {}
	local seen = {}
	local function addCandidate(pg, strict)
		if not pg or pg == "" or tostring(pg):lower() == "s_player" then
			return
		end
		local norm = (NormalizeGuid and NormalizeGuid(pg)) or pg
		if strict and livingCheck and not livingCheck(norm) then
			return
		end
		if not seen[norm] then
			seen[norm] = true
			table.insert(party, norm)
		end
	end

	if GetPartyMembers then
		local ok, members = pcall(GetPartyMembers, pickerGuid)
		if ok and members then
			for _, pg in ipairs(members) do
				addCandidate(pg, strictCurrent)
			end
		end
	end
	for _, pg in ipairs(cached or {}) do
		-- The raw cache can retain dismissed companions. Once a level is
		-- active, require current party membership or their combat scores can
		-- still win a routing rule for loot they cannot receive.
		addCandidate(pg, strictCurrent)
	end

	if not AutoLoot.CandidateSetLogged then
		AutoLoot.CandidateSetLogged = true
		local ids = {}
		for _, pg in ipairs(party) do
			table.insert(ids, Short(pg))
		end
		Log(
			"[AutoLoot][CANDIDATE-SET] count="
				.. tostring(#party)
				.. " cached="
				.. tostring(cachedCount)
				.. " ["
				.. table.concat(ids, ", ")
				.. "]",
			true
		)
	end

	if pickerGuid and pickerGuid ~= "" and tostring(pickerGuid):lower() ~= "s_player" then
		local found = false
		local normPicker = NormalizeGuid(pickerGuid) or pickerGuid
		for _, pg in ipairs(party) do
			local normPg = NormalizeGuid(pg) or pg
			if normPg == normPicker or pg == pickerGuid then
				found = true
				break
			end
		end
		if not found and pickerEligible(normPicker) then
			table.insert(party, normPicker)
		end
	end

	for _, pg in ipairs(party) do
		if pg and pg ~= "" and tostring(pg):lower() ~= "s_player" then
			local isDead = false
			pcall(function()
				isDead = (Osi.CharacterIsDead(pg) == 1)
			end)
			if not isDead then
				-- `party` already comes from GetPartyMembers()/GetCachedPlayers().
				-- Re-checking CharacterIsInPartyWith() here can return 0 for a
				-- valid companion in some story states and made distribution
				-- collapse onto only one or two members.
				local inParty = true
				if inParty then
					local score = 0
					local ok, s = pcall(scoreFn, pg)
					if ok and type(s) == "number" then
						score = s
					elseif not ok and CONFIG and CONFIG.DEBUG then
						Log(
							string.format("[AutoLoot][CANDIDATE-ERR] scoreFn failed for %s: %s", Short(pg), tostring(s)),
							true
						)
					end
					-- An overloaded member never wins a routing rule: it scores
					-- zero priority instead of being picked and rerouted later.
					if score > 0 and AutoLoot.CapacityBlocksForRouting and AutoLoot.CapacityBlocksForRouting(pg) then
						score = 0
					end

					local normPg = NormalizeGuid(pg) or pg
					local normPicker = NormalizeGuid(pickerGuid) or pickerGuid

					if score > bestScore then
						bestScore = score
						bestChar = normPg
					elseif score == bestScore and bestScore > 0 and bestChar then
						-- TIE-BREAKER: If current item holder is among the tied candidates, KEEP ON CURRENT HOLDER!
						if normPg == normPicker then
							bestChar = normPg
						end
					end
				end
			end
		end
	end

	-- If no candidate has a positive score (no specialist found), keep the item
	-- on the current holder only when that holder is still eligible. A dead or
	-- dismissed picker must not be returned merely because it was the fallback.
	if bestScore <= 0 then
		local normPicker = (pickerGuid and NormalizeGuid(pickerGuid)) or pickerGuid
		if normPicker and pickerEligible(normPicker) then
			return normPicker
		end
		return bestChar
	end

	return bestChar
end

local function GetBestTreasurer(charGuid, itemGuid, amount)
	local players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
		or (_G.GetCachedPlayers and _G.GetCachedPlayers())
		or AutoLoot.CachedPlayers
		or {}

	local function eligible(g)
		if not g or g == "" or tostring(g):lower() == "s_player" then
			return false
		end
		local livingCheck = AutoLoot.IsLivingCurrentPartyMember or _G.IsLivingCurrentPartyMember
		if livingCheck then
			return livingCheck(g) == true
		end
		local dead = false
		pcall(function()
			dead = (Osi.CharacterIsDead(g) == 1)
		end)
		return not dead
	end

	local leader = (AutoLoot.GetPartyLeaderGuid and AutoLoot.GetPartyLeaderGuid())
		or (_G.GetPartyLeaderGuid and _G.GetPartyLeaderGuid())
		or (players and players[1])
		or charGuid
	leader = (NormalizeGuid and NormalizeGuid(leader)) or leader
	if leader and tostring(leader):lower() == "s_player" and players and players[1] then
		leader = (NormalizeGuid and NormalizeGuid(players[1])) or players[1]
	end

	local bestChar = nil
	local bestBarter = -1
	-- The carry guard is per character. A member whose own guard is off may take
	-- the item when nobody fits, but a member who fits still wins on Barter:
	-- "guard off" is permission, not priority.
	local takeCache = {}
	local function canTake(g)
		local key = (NormalizeGuid and NormalizeGuid(g)) or g
		if key ~= nil and takeCache[key] ~= nil then
			return takeCache[key]
		end
		local result
		-- When the caller supplies the actual item, that item is authoritative.
		-- Do not consult the global RoutingItem here: it can still point at a
		-- different pickup and would hide a perfectly valid treasurer.
		if itemGuid and AutoLoot.CanCharacterCarryItem then
			result = AutoLoot.CanCharacterCarryItem(g, itemGuid, amount) ~= false
		-- Rule resolution has no concrete item yet; use the same routing hook
		-- as before so a full trader does not win on Barter and get rerouted.
		elseif AutoLoot.CapacityBlocksForRouting then
			result = AutoLoot.CapacityBlocksForRouting(g) ~= true
		else
			result = true
		end
		if key ~= nil then
			takeCache[key] = result
		end
		return result
	end
	local function acceptable(g)
		if not eligible(g) then
			return false
		end
		if canTake(g) then
			return true
		end
		return OverloadGuardEnabledFor(g) == false
	end
	local function consider(g)
		local norm = (NormalizeGuid and NormalizeGuid(g)) or g
		local b = GetBarterLevel(norm)
		if b > bestBarter then
			bestBarter = b
			bestChar = norm
		end
	end

	-- First pass: members who actually fit.
	if acceptable(leader) and canTake(leader) then
		consider(leader)
	end
	for _, pg in ipairs(players or {}) do
		if acceptable(pg) and canTake(pg) then
			consider(pg)
		end
	end

	-- Second pass: nobody fits, so a member with the guard explicitly off may
	-- take the item. A merely full member with the guard on stays blocked.
	if not bestChar then
		bestBarter = -1
		if acceptable(leader) then
			consider(leader)
		end
		for _, pg in ipairs(players or {}) do
			if acceptable(pg) then
				consider(pg)
			end
		end
	end

	if not bestChar or tostring(bestChar):lower() == "s_player" then
		if acceptable(leader) then
			bestChar = leader
		elseif acceptable(charGuid) then
			bestChar = (NormalizeGuid and NormalizeGuid(charGuid)) or charGuid
		end
	end
	-- Do not return a dead/dismissed holder as a last resort; callers provide
	-- their own explicit fallback and scans still validate the final target.
	return bestChar
end

local function GetBagIdentifier(bagGuid)
	local names = {}
	local tmpl = SafeGetTemplate(bagGuid):lower()
	table.insert(names, tmpl)
	local it = SafeGetItemEntity(bagGuid)
	if it then
		pcall(function()
			if it.StatsId and it.StatsId ~= "" then
				table.insert(names, tostring(it.StatsId):lower())
			end
		end)
		pcall(function()
			if it.CustomDisplayName and it.CustomDisplayName ~= "" then
				table.insert(names, tostring(it.CustomDisplayName):lower())
			end
		end)
		pcall(function()
			if it.DisplayName and it.DisplayName ~= "" then
				table.insert(names, tostring(it.DisplayName):lower())
			end
		end)
		pcall(function()
			if it.CurrentTemplate and it.CurrentTemplate.Name then
				table.insert(names, tostring(it.CurrentTemplate.Name):lower())
			end
		end)
	end
	return table.concat(names, " ")
end

local LARIAN_BAG_TEMPLATES = {
	accessories = {
		["7fee91ba-fa82-4928-8bab-886a0d84ad47"] = true, -- Accessories
	},
	arrows = {
		["f5874b2d-ee95-45af-bd87-f37fc6803ef8"] = true, -- Arrows
	},
	bladedweapons = {
		["39715850-1093-423c-b116-91d5df516149"] = true, -- Bladed Weapons
	},
	bluntweapons = {
		["b5fa4223-7951-4800-a943-4f9f40149021"] = true, -- Blunt Weapons
	},
	bombs = {
		["099c3bb5-c32a-4b83-9d45-dae44387ce5f"] = true, -- Bombs
	},
	grenades = {
		["099c3bb5-c32a-4b83-9d45-dae44387ce5f"] = true, -- Bombs
	},
	books = {
		["b17d8d2a-14cc-48b0-b477-5e53d7abd2eb"] = true, -- Books
	},
	bootsandbelts = {
		["2060995e-255e-48cb-b292-095eb88ee5aa"] = true, -- Boots and Belts
	},
	chestandpants = {
		["47838f1d-479b-4c5d-84f2-fee6ef3d4fba"] = true, -- Chest and Pants
	},
	gems = {
		["d23d4797-6d6c-4793-b5c3-e6ed000a64b7"] = true, -- Gems
	},
	junk = {
		["5675f53c-b2d7-4ce7-b6b4-967f62573937"] = true, -- Purses and Wares
		["f6f03ac7-7220-4471-b1af-e05ca81c8477"] = true, -- SellBag
	},
	essence = {
		["612bc443-f654-4116-9419-d298ae2f9bcf"] = true, -- Essence
	},
	food = {
		["cdef1bc4-df4e-4d51-af18-f0094cab6e43"] = true, -- Food
	},
	helmetsandgloves = {
		["7a200322-3802-4f62-b3ff-c6fc6886e88e"] = true, -- Helmets and Gloves
	},
	keys = {
		["40553018-7036-4bb6-9905-7058dcaf0a41"] = true, -- Keys
	},
	magicweapons = {
		["30a59c9f-873f-4137-a2ea-6154e12e2ebf"] = true, -- Magic Weapons
	},
	materials = {
		["93b6ae3d-5733-4a38-bb48-80e913f2f21c"] = true, -- Materials
	},
	ingredients = {
		["93b6ae3d-5733-4a38-bb48-80e913f2f21c"] = true, -- Materials
		["612bc443-f654-4116-9419-d298ae2f9bcf"] = true, -- Essence
		["e676d5f0-8aa2-4a1e-934b-48626bfb9773"] = true, -- Runes
	},
	potions = {
		["001c7951-f98b-4739-adae-1a66ca9bf838"] = true, -- Potions
	},
	questitems = {
		["1278faf7-5a91-499b-a2c6-6c1922243690"] = true, -- Quest Items
	},
	rangedweapons = {
		["490e500a-ba71-45b2-a602-cf46e594d241"] = true, -- Ranged Weapons
	},
	runes = {
		["e676d5f0-8aa2-4a1e-934b-48626bfb9773"] = true, -- Runes
	},
	scrolls = {
		["c7804224-080e-46d0-bab4-03fbfd0f9e8e"] = true, -- Scrolls
	},
	shields = {
		["69d2ec50-1e00-44d6-8dad-8c360c122060"] = true, -- Shields
	},
	skillbooks = {
		["d9da5d77-6833-4338-ad70-a2a2e28e5509"] = true, -- Skillbooks
	},
}

local KNOWN_BAG_TEMPLATES = {}
for _, list in pairs(LARIAN_BAG_TEMPLATES) do
	for tmplGuid in pairs(list) do
		KNOWN_BAG_TEMPLATES[tmplGuid] = true
	end
end

local function IsValidBagContainer(itemGuid)
	if not itemGuid or itemGuid == "" or IsNullGuid(itemGuid) then
		return false
	end
	local norm = NormalizeGuid(itemGuid) or itemGuid

	local isCont = false
	pcall(function()
		isCont = (Osi.ItemIsContainer(norm) == 1 or Osi.ItemIsContainer(itemGuid) == 1)
	end)
	local it = SafeGetItemEntity(norm)
	local sId = it and it.StatsId and tostring(it.StatsId):lower() or ""
	local tmpl = SafeGetTemplate(norm):lower()
	if not isCont and (sId:find("cont_io_") or tmpl:find("cont_io_")) then
		isCont = true
	end
	if not isCont then
		return false
	end

	-- Known Larian inventory bags are always valid, even when their name
	-- contains a word from the world-container blacklist below
	-- (e.g. "Chest and Pants" contains "chest").
	if KNOWN_BAG_TEMPLATES[NormalizeGuid(tmpl)] or sId:find("cont_io_", 1, true) then
		return true
	end

	-- Strictly exclude non-bag containers:
	if sId:find("sleepingbag") or tmpl:find("sleepingbag") or sId:find("bedroll") or tmpl:find("bedroll") then
		return false
	end
	-- Flower pots are sale goods, not category bags. Without this exclusion a
	-- junk flower pot in the treasurer's inventory could be selected as the
	-- target "junk bag" for itself.
	if
		(IsFlowerPotItem and IsFlowerPotItem(norm))
		or sId:find("flowerpot", 1, true)
		or tmpl:find("flowerpot", 1, true)
	then
		return false
	end
	if
		sId:find("barrel")
		or tmpl:find("barrel")
		or sId:find("deathfog")
		or tmpl:find("deathfog")
		or sId:find("chest")
		or tmpl:find("chest")
		or sId:find("crate")
		or tmpl:find("crate")
		or sId:find("basket")
		or tmpl:find("basket")
		or sId:find("cart")
		or tmpl:find("cart")
	then
		return false
	end
	if sId:find("orange") or tmpl:find("orange") then
		return false
	end

	return true
end

local function FindBagForCategory(charGuid, category, excludeGuid)
	if not category then
		return nil
	end
	local keywords = (BAG_KEYWORDS and BAG_KEYWORDS[category])
		or (AutoLoot.BAG_KEYWORDS and AutoLoot.BAG_KEYWORDS[category])
		or (_G.BAG_KEYWORDS and _G.BAG_KEYWORDS[category])
	local excludeNorm = excludeGuid and (NormalizeGuid(excludeGuid) or excludeGuid) or nil
	local function eligible(itemGuid)
		if not itemGuid then
			return false
		end
		if excludeNorm and (NormalizeGuid(itemGuid) or itemGuid) == excludeNorm then
			return false
		end
		return IsValidBagContainer(itemGuid)
	end

	local invItems = GetContainerContents(charGuid, true)
	if not invItems or #invItems == 0 then
		local chEnt = SafeGetCharacterEntity(charGuid)
		if chEnt then
			local ok, items = pcall(function()
				return chEnt:GetInventoryItemGuids()
			end)
			if ok and type(items) == "table" and #items > 0 then
				invItems = items
			else
				ok, items = pcall(function()
					return chEnt:GetInventoryItems()
				end)
				if ok and type(items) == "table" and #items > 0 then
					invItems = {}
					for _, v in ipairs(items) do
						if type(v) == "string" and #v == 36 then
							table.insert(invItems, v)
						elseif type(v) == "number" and v ~= 0 then
							pcall(function()
								local it = Ext.Entity.GetItem(v)
								if it and it.MyGuid then
									table.insert(invItems, tostring(it.MyGuid))
								end
							end)
						end
					end
				end
			end
		end
	end
	if not invItems or #invItems == 0 then
		return nil
	end

	local larianTmpls = LARIAN_BAG_TEMPLATES[category]

	for _, itemGuid in ipairs(invItems) do
		if eligible(itemGuid) then
			local tmpl = SafeGetTemplate(itemGuid):lower()
			local it = SafeGetItemEntity(itemGuid)
			local sId = it and it.StatsId and tostring(it.StatsId):lower() or ""

			-- 1. Exact or partial Larian template match
			if larianTmpls then
				for lG, _ in pairs(larianTmpls) do
					if tmpl == lG or tmpl:find(lG, 1, true) then
						return itemGuid
					end
				end
			end

			-- 2. Exact Larian StatsId match (CONT_IO_...)
			if category == "accessories" and (sId:find("cont_io_access") or sId:find("io_access")) then
				return itemGuid
			end
			if category == "arrows" and (sId:find("cont_io_arrow") or sId:find("io_arrow")) then
				return itemGuid
			end
			if category == "bladedweapons" and (sId:find("cont_io_bladed") or sId:find("io_bladed")) then
				return itemGuid
			end
			if category == "bluntweapons" and (sId:find("cont_io_blunt") or sId:find("io_blunt")) then
				return itemGuid
			end
			if
				(category == "bombs" or category == "grenades") and (sId:find("cont_io_bomb") or sId:find("io_bomb"))
			then
				return itemGuid
			end
			if category == "books" and (sId:find("cont_io_book") or sId:find("io_book")) then
				return itemGuid
			end
			if category == "bootsandbelts" and (sId:find("cont_io_boots") or sId:find("io_boots")) then
				return itemGuid
			end
			if category == "chestandpants" and (sId:find("cont_io_chest") or sId:find("io_chest")) then
				return itemGuid
			end
			if category == "gems" and (sId:find("cont_io_gem") or sId:find("io_gem")) then
				return itemGuid
			end
			if
				category == "junk" and (sId:find("cont_io_purse") or sId:find("cont_io_sell") or sId:find("io_ware"))
			then
				return itemGuid
			end
			if category == "essence" and (sId:find("cont_io_essence") or sId:find("io_essence")) then
				return itemGuid
			end
			if category == "food" and (sId:find("cont_io_food") or sId:find("io_food")) then
				return itemGuid
			end
			if category == "helmetsandgloves" and (sId:find("cont_io_helmet") or sId:find("io_helmet")) then
				return itemGuid
			end
			if category == "keys" and (sId:find("cont_io_key") or sId:find("io_key")) then
				return itemGuid
			end
			if category == "magicweapons" and (sId:find("cont_io_magic") or sId:find("io_magic")) then
				return itemGuid
			end
			if
				(category == "materials" or category == "ingredients")
				and (sId:find("cont_io_material") or sId:find("io_material"))
			then
				return itemGuid
			end
			if category == "potions" and (sId:find("cont_io_potion") or sId:find("io_potion")) then
				return itemGuid
			end
			if category == "questitems" and (sId:find("cont_io_quest") or sId:find("io_quest")) then
				return itemGuid
			end
			if category == "rangedweapons" and (sId:find("cont_io_ranged") or sId:find("io_ranged")) then
				return itemGuid
			end
			if category == "runes" and (sId:find("cont_io_rune") or sId:find("io_rune")) then
				return itemGuid
			end
			if category == "scrolls" and (sId:find("cont_io_scroll") or sId:find("io_scroll")) then
				return itemGuid
			end
			if category == "shields" and (sId:find("cont_io_shield") or sId:find("io_shield")) then
				return itemGuid
			end
			if category == "skillbooks" and (sId:find("cont_io_skill") or sId:find("io_skill")) then
				return itemGuid
			end

			-- 3. Container check + keyword matching (for custom/renamed bags)
			local bagText = GetBagIdentifier(itemGuid)
			if keywords then
				for _, kw in ipairs(keywords) do
					if bagText:find(kw, 1, true) then
						return itemGuid
					end
				end
			end
		end
	end

	-- Fallbacks:
	-- A. Materials / Essence / Runes -> check generic ingredients bag
	if (category == "materials" or category == "essence" or category == "runes") and category ~= "ingredients" then
		local fb = FindBagForCategory(charGuid, "ingredients", excludeGuid)
		if fb and eligible(fb) then
			return fb
		end
	end

	-- B. Arrows / Bombs -> check generic ammo bag
	if
		(category == "arrows" or category == "bombs" or category == "grenades")
		and BAG_KEYWORDS
		and BAG_KEYWORDS.ammo
	then
		for _, itemGuid in ipairs(invItems) do
			if eligible(itemGuid) then
				local tmpl = SafeGetTemplate(itemGuid):lower()
				local tmplGuid = NormalizeGuid(tmpl)
				if
					tmplGuid == "f5874b2d-ee95-45af-bd87-f37fc6803ef8"
					or tmplGuid == "099c3bb5-c32a-4b83-9d45-dae44387ce5f"
				then
					return itemGuid
				end
				local bagText = GetBagIdentifier(itemGuid)
				for _, kw in ipairs(BAG_KEYWORDS.ammo) do
					if bagText:find(kw, 1, true) then
						return itemGuid
					end
				end
			end
		end
	end

	-- C. Weapons -> check general weapon keywords if no specific weapon bag
	if
		category == "bladedweapons"
		or category == "bluntweapons"
		or category == "magicweapons"
		or category == "rangedweapons"
	then
		for _, itemGuid in ipairs(invItems) do
			if eligible(itemGuid) then
				local bagText = GetBagIdentifier(itemGuid)
				if bagText:find("weapon", 1, true) or bagText:find("оружи", 1, true) then
					return itemGuid
				end
			end
		end
	end

	-- D. Armor -> check general armor keywords if no specific armor bag
	if
		category == "helmetsandgloves"
		or category == "bootsandbelts"
		or category == "chestandpants"
		or category == "shields"
	then
		for _, itemGuid in ipairs(invItems) do
			if eligible(itemGuid) then
				local bagText = GetBagIdentifier(itemGuid)
				if
					bagText:find("armor", 1, true)
					or bagText:find("armour", 1, true)
					or bagText:find("доспех", 1, true)
					or bagText:find("брон", 1, true)
				then
					return itemGuid
				end
			end
		end
	end

	return nil
end

GetPartyMembers = function(charGuid)
	local party = {}
	local seen = {}

	local function addMember(pg, strict)
		if not pg or pg == "" or IsNullGuid(pg) or tostring(pg):lower() == "s_player" then
			return
		end
		local isDead = false
		pcall(function()
			isDead = (Osi.CharacterIsDead(pg) == 1)
		end)
		if not isDead then
			local norm = NormalizeGuid(pg) or pg
			local livingCheck = AutoLoot.IsLivingCurrentPartyMember or _G.IsLivingCurrentPartyMember
			if strict and livingCheck and not livingCheck(norm) then
				return
			end
			if norm and #norm == 36 and not seen[norm] and not seen[pg] then
				seen[pg] = true
				seen[norm] = true
				table.insert(party, norm)
			end
		end
	end

	-- 1. Refresh player and party cache from Osiris DBs
	pcall(RefreshPlayerCache)
	local cached = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
		or (_G.GetCachedPlayers and _G.GetCachedPlayers())
		or AutoLoot.CachedPlayers
		or {}

	-- 2. Resolve effective leader/picker. Once the world is ready, the picker
	-- itself must also be a current living party member; a dismissed cached
	-- companion cannot re-enter through this explicit add.
	local strictCached = AutoLoot.WorldReady == true
	local normChar = nil
	if charGuid and charGuid ~= "" and tostring(charGuid):lower() ~= "s_player" then
		normChar = NormalizeGuid(charGuid) or charGuid
	end
	if (not normChar or normChar == "" or tostring(normChar):lower() == "s_player") and cached and cached[1] then
		normChar = cached[1]
	end

	if normChar and #normChar == 36 then
		addMember(normChar, strictCached)
	end

	-- 3. Add all members from cached party. Once the world is ready, require
	-- current party membership so a dismissed cached companion cannot keep a
	-- share of bags or loot until the next cache refresh.
	for _, pg in ipairs(cached) do
		addMember(pg, strictCached)
	end

	-- 4. Check AutoLoot.State
	if AutoLoot.State then
		for pg, m in pairs(AutoLoot.State) do
			if m and m ~= MODE_OFF and not seen[pg] and tostring(pg):lower() ~= "s_player" then
				local inParty = false
				pcall(function()
					if normChar and Osi.CharacterIsInPartyWith(normChar, pg) == 1 then
						inParty = true
					elseif Osi.CharacterIsPartyMember(pg) == 1 or Osi.CharacterIsPlayer(pg) == 1 then
						inParty = true
					end
				end)
				if inParty then
					addMember(pg, strictCached)
				end
			end
		end
	end

	if #party == 0 and normChar and #normChar == 36 then
		addMember(normChar, strictCached)
	end

	return party
end
AutoLoot.GetPartyMembers = GetPartyMembers
_G.GetPartyMembers = GetPartyMembers

local function FindBagInParty(pickerGuid, category)
	if not category then
		return nil, nil
	end
	if pickerGuid and pickerGuid ~= "" then
		local bag = FindBagForCategory(pickerGuid, category)
		if bag then
			return bag, pickerGuid
		end
	end

	local party = GetPartyMembers(pickerGuid)
	for _, pg in ipairs(party) do
		if pg ~= pickerGuid then
			local bag = FindBagForCategory(pg, category)
			if bag then
				return bag, pg
			end
		end
	end
	return nil, nil
end
AutoLoot.FindBagInParty = FindBagInParty
_G.FindBagInParty = FindBagInParty

local function GetCharAttribute(pg, attrName)
	if not pg or pg == "" or tostring(pg):lower() == "s_player" then
		return 10
	end
	local norm = NormalizeGuid(pg) or pg

	-- 1. Check Extender entity stats first (already computed current total with gear/buffs)
	local ch = SafeGetCharacterEntity(norm) or (norm ~= pg and SafeGetCharacterEntity(pg))
	if ch and ch.Stats then
		local ok, sVal = pcall(function()
			return ch.Stats[attrName]
		end)
		if ok and type(sVal) == "number" and sVal > 0 then
			return sVal
		end
	end

	-- 2. Query Osiris CharacterGetAttribute (returns true current value with gear/buffs)
	local val = nil
	pcall(function()
		local cur = Osi.CharacterGetAttribute(norm, attrName)
		if cur and type(cur) == "number" and cur > 0 then
			val = cur
		end
	end)
	if not val and norm ~= pg then
		pcall(function()
			local cur = Osi.CharacterGetAttribute(pg, attrName)
			if cur and type(cur) == "number" and cur > 0 then
				val = cur
			end
		end)
	end
	-- Osiris may be case-sensitive on some setups; retry with uppercase GUID.
	if not val then
		pcall(function()
			local cur = Osi.CharacterGetAttribute(tostring(norm):upper(), attrName)
			if cur and type(cur) == "number" and cur > 0 then
				val = cur
			end
		end)
	end
	if val and val > 0 then
		return val
	end

	-- 3. Fallback to base attribute if current is unavailable
	pcall(function()
		local base = Osi.CharacterGetBaseAttribute(norm, attrName)
			or (norm ~= pg and Osi.CharacterGetBaseAttribute(pg, attrName))
		if base and type(base) == "number" and base > 0 then
			val = base
		end
	end)
	return val or 10
end

local function GetCharAbility(pg, abilityName)
	if not pg or pg == "" or tostring(pg):lower() == "s_player" then
		return 0
	end
	local norm = NormalizeGuid(pg) or pg

	-- 1. Check Extender entity stats first (current total with gear bonuses)
	local ch = SafeGetCharacterEntity(norm) or (norm ~= pg and SafeGetCharacterEntity(pg))
	if ch and ch.Stats then
		local ok, sVal = pcall(function()
			return ch.Stats[abilityName]
		end)
		if ok and type(sVal) == "number" and sVal > 0 then
			return sVal
		end
	end

	-- 2. Query Osiris CharacterGetAbility
	local val = nil
	pcall(function()
		local cur = Osi.CharacterGetAbility(norm, abilityName)
		if cur and type(cur) == "number" and cur > 0 then
			val = cur
		end
	end)
	if not val and norm ~= pg then
		pcall(function()
			local cur = Osi.CharacterGetAbility(pg, abilityName)
			if cur and type(cur) == "number" and cur > 0 then
				val = cur
			end
		end)
	end
	-- Osiris may be case-sensitive on some setups; retry with uppercase GUID.
	if not val then
		pcall(function()
			local cur = Osi.CharacterGetAbility(tostring(norm):upper(), abilityName)
			if cur and type(cur) == "number" and cur > 0 then
				val = cur
			end
		end)
	end
	if val and val > 0 then
		return val
	end

	-- 3. Fallback to base ability
	pcall(function()
		local base = Osi.CharacterGetBaseAbility(norm, abilityName)
			or (norm ~= pg and Osi.CharacterGetBaseAbility(pg, abilityName))
		if base and type(base) == "number" and base > 0 then
			val = base
		end
	end)
	return val or 0
end

local function HasEquippedShield(charGuid)
	if not charGuid or charGuid == "" then
		return false
	end
	local norm = NormalizeGuid(charGuid) or charGuid

	local shield = nil
	local confirmedShieldSlot = false
	pcall(function()
		shield = Osi.CharacterGetEquippedShield(norm) or (norm ~= charGuid and Osi.CharacterGetEquippedShield(charGuid))
		if shield and shield ~= "" and not IsNullGuid(shield) then
			confirmedShieldSlot = true
		end
	end)
	if not shield or shield == "" or IsNullGuid(shield) then
		pcall(function()
			shield = Osi.CharacterGetEquippedItem(norm, "Shield")
				or (norm ~= charGuid and Osi.CharacterGetEquippedItem(charGuid, "Shield"))
		end)
		if shield and shield ~= "" and not IsNullGuid(shield) then
			confirmedShieldSlot = true
		end
	end
	if not shield or shield == "" or IsNullGuid(shield) then
		-- Offhand may be a second weapon or a torch. Only a confirmed Shield
		-- slot, shield stats type/slot, or a shield name may return true.
		pcall(function()
			shield = Osi.CharacterGetEquippedItem(norm, "Offhand")
				or (norm ~= charGuid and Osi.CharacterGetEquippedItem(charGuid, "Offhand"))
		end)
	end
	if not shield or shield == "" or IsNullGuid(shield) then
		return false
	end

	if confirmedShieldSlot then
		return true
	end

	local sNorm = NormalizeGuid(shield) or shield
	local it = SafeGetItemEntity(sNorm)
	if it and it.Stats then
		local iType = GetItemStatsType(it)
		if iType == "shield" then
			return true
		end
		local slot = GetItemStatsSlot(it)
		if slot == "shield" then
			return true
		end
	end
	local tmpl = SafeGetTemplate(sNorm):lower()
	local sId = (it and it.StatsId and tostring(it.StatsId):lower()) or ""
	if
		tmpl:find("shield", 1, true)
		or sId:find("shield", 1, true)
		or tmpl:find("arm_shield", 1, true)
		or sId:find("arm_shield", 1, true)
	then
		return true
	end
	if it then
		local dn = tostring(it.CustomDisplayName or it.DisplayName or ""):lower()
		if dn:find("щит", 1, true) or dn:find("shield", 1, true) then
			return true
		end
	end
	return false
end

local function GetEquippedWeaponCategory(charGuid)
	if not charGuid or charGuid == "" then
		return nil
	end
	local norm = NormalizeGuid(charGuid) or charGuid
	local wpn = nil

	pcall(function()
		wpn = Osi.CharacterGetEquippedWeapon(norm) or (norm ~= charGuid and Osi.CharacterGetEquippedWeapon(charGuid))
	end)
	if not wpn or wpn == "" or IsNullGuid(wpn) then
		pcall(function()
			wpn = Osi.CharacterGetEquippedItem(norm, "Weapon")
				or (norm ~= charGuid and Osi.CharacterGetEquippedItem(charGuid, "Weapon"))
		end)
	end
	if not wpn or wpn == "" or IsNullGuid(wpn) then
		return nil
	end

	local wNorm = NormalizeGuid(wpn) or wpn
	local it = SafeGetItemEntity(wNorm)
	local wType = GetItemStatsWeaponType(it)
	local tmpl = SafeGetTemplate(wNorm):lower()
	local sId = (it and it.StatsId and tostring(it.StatsId):lower()) or ""
	local dn = (it and tostring(it.CustomDisplayName or it.DisplayName or ""):lower()) or ""

	if
		wType == "staff"
		or wType == "wand"
		or tmpl:find("staff", 1, true)
		or tmpl:find("wand", 1, true)
		or sId:find("staff", 1, true)
		or sId:find("wand", 1, true)
		or dn:find("посох", 1, true)
		or dn:find("жезл", 1, true)
	then
		return "Intelligence"
	elseif
		wType == "bow"
		or wType == "crossbow"
		or tmpl:find("bow", 1, true)
		or tmpl:find("crossbow", 1, true)
		or sId:find("bow", 1, true)
		or sId:find("crossbow", 1, true)
		or dn:find("лук", 1, true)
		or dn:find("арбалет", 1, true)
	then
		return "Archer"
	elseif
		wType == "knife"
		or wType == "dagger"
		or tmpl:find("dagger", 1, true)
		or tmpl:find("knife", 1, true)
		or sId:find("dagger", 1, true)
		or sId:find("knife", 1, true)
		or dn:find("кинжал", 1, true)
		or dn:find("нож", 1, true)
		or dn:find("стилет", 1, true)
	then
		return "Rogue"
	elseif
		wType == "spear"
		or tmpl:find("spear", 1, true)
		or sId:find("spear", 1, true)
		or dn:find("копь", 1, true)
		or dn:find("пика", 1, true)
		or dn:find("алебард", 1, true)
	then
		return "Finesse"
	elseif
		wType == "sword"
		or wType == "axe"
		or wType == "mace"
		or wType == "club"
		or wType == "hammer"
		or tmpl:find("sword", 1, true)
		or tmpl:find("axe", 1, true)
		or tmpl:find("mace", 1, true)
		or tmpl:find("hammer", 1, true)
		or sId:find("sword", 1, true)
		or sId:find("axe", 1, true)
		or sId:find("mace", 1, true)
		or sId:find("hammer", 1, true)
		or tmpl:find("twohanded", 1, true)
		or sId:find("twohanded", 1, true)
		or dn:find("меч", 1, true)
		or dn:find("топор", 1, true)
		or dn:find("секира", 1, true)
		or dn:find("булава", 1, true)
		or dn:find("молот", 1, true)
		or dn:find("палица", 1, true)
	then
		return "Strength"
	end
	return nil
end

local function IsSkillbook(itemGuid, sIdLower, tmplLower)
	if not itemGuid or itemGuid == "" then
		return false
	end
	local it = SafeGetItemEntity(itemGuid)
	sIdLower = tostring(sIdLower or (it and it.StatsId) or ""):lower()
	tmplLower = tostring(tmplLower or (AutoLoot.SafeGetTemplate and AutoLoot.SafeGetTemplate(itemGuid)) or ""):lower()
	if
		sIdLower:find("skillbook", 1, true)
		or tmplLower:find("skillbook", 1, true)
		or sIdLower:find("book_skill", 1, true)
		or tmplLower:find("book_skill", 1, true)
	then
		return true
	end
	if it and it.Stats then
		local st = GetItemStatsType(it)
		if st == "skillbook" then
			return true
		end
	end
	return false
end

local function IsReadableBookOrNote(itemGuid, cat, sIdLower, tmplLower)
	if not itemGuid or itemGuid == "" then
		return false
	end
	local it = SafeGetItemEntity(itemGuid)
	sIdLower = tostring(sIdLower or (it and it.StatsId) or ""):lower()
	tmplLower = tostring(tmplLower or (AutoLoot.SafeGetTemplate and AutoLoot.SafeGetTemplate(itemGuid)) or ""):lower()

	-- Exclude AutoLoot configuration book and other mod settings books
	if
		(IsModSettingsBook and IsModSettingsBook(itemGuid, sIdLower, tmplLower))
		or (IsAutoLootTemplate and IsAutoLootTemplate(tmplLower, itemGuid))
	then
		return false
	end

	-- Exclude skillbooks
	if IsSkillbook(itemGuid, sIdLower, tmplLower) or cat == "skillbooks" then
		return false
	end

	-- Exclude spell scrolls (Scroll_Skill_...)
	if cat == "scrolls" or sIdLower:find("scroll_skill", 1, true) or tmplLower:find("scroll_skill", 1, true) then
		return false
	end

	if cat == "books" then
		return true
	end

	if
		sIdLower:find("book", 1, true)
		or tmplLower:find("book", 1, true)
		or sIdLower:find("letter", 1, true)
		or tmplLower:find("letter", 1, true)
		or sIdLower:find("tome", 1, true)
		or tmplLower:find("tome", 1, true)
		or sIdLower:find("parchment", 1, true)
		or tmplLower:find("parchment", 1, true)
		or sIdLower:find("journal", 1, true)
		or tmplLower:find("journal", 1, true)
		or sIdLower:find("note", 1, true)
		or tmplLower:find("note", 1, true)
		or sIdLower:find("recipe", 1, true)
		or tmplLower:find("recipe", 1, true)
		or sIdLower:find("rcp_", 1, true)
		or tmplLower:find("rcp_", 1, true)
		or sIdLower:find("paper", 1, true)
		or tmplLower:find("paper", 1, true)
		or sIdLower:find("document", 1, true)
		or tmplLower:find("document", 1, true)
	then
		return true
	end

	if it and it.Stats then
		local st = GetItemStatsType(it)
		if st == "book" or st == "recipe" or st == "letter" then
			return true
		end
	end

	return false
end

local MarkItemAsWares

local function IsArcherItem(itemGuid, sIdLower, tmplLower)
	sIdLower = tostring(sIdLower or ""):lower()
	tmplLower = tostring(tmplLower or ""):lower()

	local it = SafeGetItemEntity(itemGuid)
	if it and it.Stats then
		local wType = GetItemStatsWeaponType(it)
		if wType == "bow" or wType == "crossbow" then
			return true
		end
		local iType = GetItemStatsType(it)
		if iType == "arrow" then
			return true
		end
	end

	-- Explicit exclusions
	if
		sIdLower:find("yarrow", 1, true)
		or tmplLower:find("yarrow", 1, true)
		or sIdLower:find("sparrow", 1, true)
		or tmplLower:find("sparrow", 1, true)
		or sIdLower:find("narrow", 1, true)
		or tmplLower:find("narrow", 1, true)
		or sIdLower:find("bowl", 1, true)
		or tmplLower:find("bowl", 1, true)
		or sIdLower:find("elbow", 1, true)
		or tmplLower:find("elbow", 1, true)
		or sIdLower:find("bowstring", 1, true)
		or tmplLower:find("bowstring", 1, true)
	then
		return false
	end

	-- Arrow keywords
	if
		sIdLower:find("arrow", 1, true)
		or tmplLower:find("arrow", 1, true)
		or sIdLower:find("quiver", 1, true)
		or tmplLower:find("quiver", 1, true)
	then
		return true
	end

	-- Bow & Crossbow keywords
	if
		sIdLower:find("crossbow", 1, true)
		or tmplLower:find("crossbow", 1, true)
		or sIdLower:find("wpn_bow", 1, true)
		or tmplLower:find("wpn_bow", 1, true)
		or sIdLower:find("wpn_crossbow", 1, true)
		or tmplLower:find("wpn_crossbow", 1, true)
	then
		return true
	end
	if sIdLower:find("bow", 1, true) or tmplLower:find("bow", 1, true) then
		if not sIdLower:find("string", 1, true) and not tmplLower:find("string", 1, true) then
			return true
		end
	end

	if it then
		local dn = tostring(it.CustomDisplayName or it.DisplayName or ""):lower()
		dn = GetMatchName(it, dn)
		if dn ~= "" then
			if
				dn:find("лук", 1, true)
				or dn:find("арбалет", 1, true)
				or dn:find("стрел", 1, true)
				or dn:find("колчан", 1, true)
			then
				if
					not dn:find("чеснок", 1, true)
					and not dn:find("лук-порей", 1, true)
					and not dn:find("лук репчатый", 1, true)
				then
					return true
				end
			end
			if
				dn:find("arrow", 1, true)
				or dn:find("quiver", 1, true)
				or dn:find("crossbow", 1, true)
				or (dn:find("bow", 1, true) and not dn:find("bowl", 1, true))
			then
				return true
			end
		end
	end
	return false
end

local function GetBestArcher(pickerGuid)
	local candidate = GetBestPartyCandidate(pickerGuid, function(pg)
		local fin = GetCharAttribute(pg, "Finesse")
		local huntsman = GetCharAbility(pg, "RangerLore")
		local ranged = GetCharAbility(pg, "Ranged")
		local eqWpn = GetEquippedWeaponCategory(pg)

		if PartyScoring then
			return PartyScoring.ScoreArcher(fin, huntsman, ranged, eqWpn)
		end
		local wpnBonus = (eqWpn == "Archer") and 20 or 0
		return (fin * 5) + (huntsman * 35) + (ranged * 20) + wpnBonus
	end)
	return candidate or GetBestTreasurer(pickerGuid) or pickerGuid
end

local function IsMageItem(itemGuid, sIdLower, tmplLower)
	sIdLower = tostring(sIdLower or ""):lower()
	tmplLower = tostring(tmplLower or ""):lower()
	local it = SafeGetItemEntity(itemGuid)
	if it and it.Stats then
		local wType = GetItemStatsWeaponType(it)
		if wType == "staff" or wType == "wand" then
			return true
		end
		local isIntel = false
		pcall(function()
			if it.Stats.Requirements then
				for _, r in pairs(it.Stats.Requirements) do
					if r and r.Requirement and tostring(r.Requirement):lower() == "intelligence" then
						isIntel = true
						break
					end
				end
			end
		end)
		if isIntel then
			return true
		end
	end
	if
		sIdLower:find("staff", 1, true)
		or tmplLower:find("staff", 1, true)
		or sIdLower:find("wand", 1, true)
		or tmplLower:find("wand", 1, true)
		or sIdLower:find("wpn_staff", 1, true)
		or tmplLower:find("wpn_staff", 1, true)
		or sIdLower:find("wpn_wand", 1, true)
		or tmplLower:find("wpn_wand", 1, true)
	then
		return true
	end
	if it then
		local dn = tostring(it.CustomDisplayName or it.DisplayName or ""):lower()
		dn = GetMatchName(it, dn)
		if dn:find("посох", 1, true) or dn:find("жезл", 1, true) then
			return true
		end
	end
	return false
end

local function GetBestMage(pickerGuid)
	local candidate = GetBestPartyCandidate(pickerGuid, function(pg)
		local intel = GetCharAttribute(pg, "Intelligence")
		local fire = GetCharAbility(pg, "FireSpecialist")
		local water = GetCharAbility(pg, "WaterSpecialist")
		local air = GetCharAbility(pg, "AirSpecialist")
		local earth = GetCharAbility(pg, "EarthSpecialist")
		local necro = GetCharAbility(pg, "Necromancy")
		local summoning = GetCharAbility(pg, "Summoning")
		local wand = GetCharAbility(pg, "Wand")
		local eqWpn = GetEquippedWeaponCategory(pg)

		if PartyScoring then
			return PartyScoring.ScoreMage(intel, { fire, water, air, earth, necro, summoning }, wand, eqWpn)
		end
		local wpnBonus = (eqWpn == "Intelligence") and 20 or 0
		local magicAb = (fire * 20)
			+ (water * 20)
			+ (air * 20)
			+ (earth * 20)
			+ (necro * 20)
			+ (summoning * 20)
			+ (wand * 10)
		return (intel * 5) + magicAb + wpnBonus
	end)
	return candidate or pickerGuid
end

-- Scrolls: Intelligence is the primary criterion; magic schools only break ties.
-- This is intentionally different from GetBestMage, which also rewards an
-- equipped INT weapon. For scrolls the user expects the highest-INT character.
local function GetBestScrollRecipient(pickerGuid)
	local candidate = GetBestPartyCandidate(pickerGuid, function(pg)
		local intel = GetCharAttribute(pg, "Intelligence")
		local schools = {
			GetCharAbility(pg, "FireSpecialist"),
			GetCharAbility(pg, "WaterSpecialist"),
			GetCharAbility(pg, "AirSpecialist"),
			GetCharAbility(pg, "EarthSpecialist"),
			GetCharAbility(pg, "Necromancy"),
			GetCharAbility(pg, "Summoning"),
		}
		local wand = GetCharAbility(pg, "Wand")
		if PartyScoring then
			return PartyScoring.ScoreScroll(intel, schools, wand)
		end
		local schoolSum = 0
		for _, v in ipairs(schools) do
			schoolSum = schoolSum + (v or 0)
		end
		return (intel * 100) + (schoolSum * 10) + (wand * 5)
	end)
	return candidate or GetBestMage(pickerGuid)
end

local function IsRogueItem(itemGuid, sIdLower, tmplLower)
	sIdLower = tostring(sIdLower or ""):lower()
	tmplLower = tostring(tmplLower or ""):lower()
	local it = SafeGetItemEntity(itemGuid)
	if it and it.Stats then
		local wType = GetItemStatsWeaponType(it)
		if wType == "knife" or wType == "dagger" then
			return true
		end
	end
	if
		sIdLower:find("dagger", 1, true)
		or tmplLower:find("dagger", 1, true)
		or sIdLower:find("knife", 1, true)
		or tmplLower:find("knife", 1, true)
		or sIdLower:find("wpn_dagger", 1, true)
		or tmplLower:find("wpn_dagger", 1, true)
		or sIdLower:find("wpn_knife", 1, true)
		or tmplLower:find("wpn_knife", 1, true)
	then
		return true
	end
	if it then
		local dn = tostring(it.CustomDisplayName or it.DisplayName or ""):lower()
		if dn:find("кинжал", 1, true) or dn:find("нож", 1, true) or dn:find("стилет", 1, true) then
			return true
		end
	end
	return false
end

local function GetBestRogue(pickerGuid)
	local candidate = GetBestPartyCandidate(pickerGuid, function(pg)
		local fin = GetCharAttribute(pg, "Finesse")
		local scoundrel = GetCharAbility(pg, "RogueLore")
		local dual = GetCharAbility(pg, "DualWielding")
		local sneak = GetCharAbility(pg, "Sneaking")
		local eqWpn = GetEquippedWeaponCategory(pg)

		local wpnBonus = (eqWpn == "Rogue") and 100 or 0
		return (fin * 5) + (scoundrel * 35) + (dual * 15) + (sneak * 10) + wpnBonus
	end)
	return candidate or GetBestTreasurer(pickerGuid) or pickerGuid
end

local function GetBestThief(pickerGuid)
	local candidate = GetBestPartyCandidate(pickerGuid, function(pg)
		local thief = GetCharAbility(pg, "Thievery")
		local sneak = GetCharAbility(pg, "Sneaking")
		return (thief * 30) + (sneak * 10)
	end)
	return candidate or pickerGuid
end

local function IsSpearItem(itemGuid, sIdLower, tmplLower)
	sIdLower = tostring(sIdLower or ""):lower()
	tmplLower = tostring(tmplLower or ""):lower()
	local it = SafeGetItemEntity(itemGuid)
	if it and it.Stats then
		local wType = GetItemStatsWeaponType(it)
		if wType == "spear" then
			return true
		end
	end
	if
		sIdLower:find("spear", 1, true)
		or tmplLower:find("spear", 1, true)
		or sIdLower:find("wpn_spear", 1, true)
		or tmplLower:find("wpn_spear", 1, true)
		or sIdLower:find("lance", 1, true)
		or tmplLower:find("lance", 1, true)
		or sIdLower:find("pike", 1, true)
		or tmplLower:find("pike", 1, true)
		or sIdLower:find("halberd", 1, true)
		or tmplLower:find("halberd", 1, true)
	then
		return true
	end
	if it then
		local dn = tostring(it.CustomDisplayName or it.DisplayName or ""):lower()
		if dn:find("копь", 1, true) or dn:find("пика", 1, true) or dn:find("алебард", 1, true) then
			return true
		end
	end
	return false
end

local function IsShieldItem(itemGuid, sIdLower, tmplLower)
	sIdLower = tostring(sIdLower or ""):lower()
	tmplLower = tostring(tmplLower or ""):lower()
	local it = SafeGetItemEntity(itemGuid)
	if it and it.Stats then
		local iType = GetItemStatsType(it)
		if iType == "shield" then
			return true
		end
		local slot = GetItemStatsSlot(it)
		if slot == "shield" then
			return true
		end
	end
	if
		sIdLower:find("shield", 1, true)
		or tmplLower:find("shield", 1, true)
		or sIdLower:find("arm_shield", 1, true)
		or tmplLower:find("arm_shield", 1, true)
	then
		return true
	end
	if it then
		local dn = tostring(it.CustomDisplayName or it.DisplayName or ""):lower()
		dn = GetMatchName(it, dn)
		if dn:find("щит", 1, true) then
			return true
		end
	end
	return false
end

local function IsStrengthItem(itemGuid, sIdLower, tmplLower)
	sIdLower = tostring(sIdLower or ""):lower()
	tmplLower = tostring(tmplLower or ""):lower()

	-- Shields are handled by IsShieldItem, not IsStrengthItem!
	if IsShieldItem(itemGuid, sIdLower, tmplLower) then
		return false
	end
	if
		sIdLower:find("shield", 1, true)
		or tmplLower:find("shield", 1, true)
		or sIdLower:find("arm_shield", 1, true)
		or tmplLower:find("arm_shield", 1, true)
	then
		return false
	end

	-- Explicit exclusions of non-strength weapons
	if
		sIdLower:find("dagger", 1, true)
		or tmplLower:find("dagger", 1, true)
		or sIdLower:find("knife", 1, true)
		or tmplLower:find("knife", 1, true)
		or sIdLower:find("staff", 1, true)
		or tmplLower:find("staff", 1, true)
		or sIdLower:find("wand", 1, true)
		or tmplLower:find("wand", 1, true)
		or sIdLower:find("spear", 1, true)
		or tmplLower:find("spear", 1, true)
		or sIdLower:find("bow", 1, true)
		or tmplLower:find("bow", 1, true)
		or sIdLower:find("arrow", 1, true)
		or tmplLower:find("arrow", 1, true)
	then
		return false
	end

	local it = SafeGetItemEntity(itemGuid)
	if it and it.Stats then
		local wType = GetItemStatsWeaponType(it)
		if wType == "sword" or wType == "axe" or wType == "club" or wType == "hammer" or wType == "mace" then
			return true
		end
	end
	if
		sIdLower:find("sword", 1, true)
		or tmplLower:find("sword", 1, true)
		or sIdLower:find("axe", 1, true)
		or tmplLower:find("axe", 1, true)
		or sIdLower:find("mace", 1, true)
		or tmplLower:find("mace", 1, true)
		or sIdLower:find("club", 1, true)
		or tmplLower:find("club", 1, true)
		or sIdLower:find("hammer", 1, true)
		or tmplLower:find("hammer", 1, true)
		or sIdLower:find("greatsword", 1, true)
		or tmplLower:find("greatsword", 1, true)
		or sIdLower:find("battleaxe", 1, true)
		or tmplLower:find("battleaxe", 1, true)
		or sIdLower:find("warhammer", 1, true)
		or tmplLower:find("warhammer", 1, true)
		or sIdLower:find("twohanded", 1, true)
		or tmplLower:find("twohanded", 1, true)
		or sIdLower:find("arm_heavy", 1, true)
		or tmplLower:find("arm_heavy", 1, true)
		or sIdLower:find("wpn_sword", 1, true)
		or tmplLower:find("wpn_sword", 1, true)
		or sIdLower:find("wpn_axe", 1, true)
		or tmplLower:find("wpn_axe", 1, true)
		or sIdLower:find("wpn_mace", 1, true)
		or tmplLower:find("wpn_mace", 1, true)
		or sIdLower:find("wpn_club", 1, true)
		or tmplLower:find("wpn_club", 1, true)
		or sIdLower:find("wpn_hammer", 1, true)
		or tmplLower:find("wpn_hammer", 1, true)
	then
		return true
	end
	if it then
		local dn = tostring(it.CustomDisplayName or it.DisplayName or ""):lower()
		dn = GetMatchName(it, dn)
		if
			dn:find("меч", 1, true)
			or dn:find("топор", 1, true)
			or dn:find("секира", 1, true)
			or dn:find("булава", 1, true)
			or dn:find("молот", 1, true)
			or dn:find("палица", 1, true)
		then
			if
				not dn:find("кинжал", 1, true)
				and not dn:find("нож", 1, true)
				and not dn:find("копь", 1, true)
			then
				return true
			end
		end
	end
	return false
end

local function GetBestShieldMember(pickerGuid)
	local candidate = GetBestPartyCandidate(pickerGuid, function(pg)
		local con = GetCharAttribute(pg, "Constitution")
		local shieldAb = GetCharAbility(pg, "Shield")
		local single = GetCharAbility(pg, "SingleHanded")
		local hasShield = HasEquippedShield(pg)
		local eqWpn = GetEquippedWeaponCategory(pg)

		if PartyScoring and PartyScoring.ScoreShield then
			return PartyScoring.ScoreShield(con, shieldAb, single, hasShield, eqWpn)
		end

		local rolePenalty = 0
		if eqWpn == "Archer" or eqWpn == "Rogue" then
			rolePenalty = -200
		end
		return (con * 10) + (shieldAb * 25) + (single * 8) + (hasShield and 120 or 0) + rolePenalty
	end)
	return candidate or GetBestTreasurer(pickerGuid) or pickerGuid
end

local function GetBestStrengthMember(pickerGuid)
	local candidate = GetBestPartyCandidate(pickerGuid, function(pg)
		local str = GetCharAttribute(pg, "Strength")
		local warfare = GetCharAbility(pg, "WarriorLore")
		local twoHanded = GetCharAbility(pg, "TwoHanded")
		local single = GetCharAbility(pg, "SingleHanded")
		local shieldAb = GetCharAbility(pg, "Shield")
		local polymorph = GetCharAbility(pg, "Polymorph")
		local eqWpn = GetEquippedWeaponCategory(pg)
		local hasShield = HasEquippedShield(pg)

		if PartyScoring then
			return PartyScoring.ScoreStrength(str, warfare, twoHanded, single, shieldAb, polymorph, eqWpn, hasShield)
		end
		local wpnBonus = 0
		if eqWpn == "Strength" then
			wpnBonus = wpnBonus + 20
		end
		if hasShield then
			wpnBonus = wpnBonus + 10
		end

		local rolePenalty = 0
		if eqWpn == "Archer" or eqWpn == "Rogue" or eqWpn == "Intelligence" then
			rolePenalty = -200
		end

		return (str * 10)
			+ (warfare * 30)
			+ (twoHanded * 20)
			+ (single * 15)
			+ (shieldAb * 15)
			+ (polymorph * 15)
			+ wpnBonus
			+ rolePenalty
	end)
	return candidate or GetBestTreasurer(pickerGuid) or pickerGuid
end

local function GetCharLoremaster(pg)
	local l = GetCharAbility(pg, "Loremaster") or 0
	if l <= 0 then
		l = GetCharAbility(pg, "Reason") or 0
	end
	return l
end

local function GetBestLoremasterMember(pickerGuid)
	local candidate = GetBestPartyCandidate(pickerGuid, function(pg)
		local lm = GetCharLoremaster(pg)
		return lm * 100
	end)
	if candidate then
		local lm = GetCharLoremaster(candidate)
		if lm > 0 then
			return candidate
		end
	end
	return pickerGuid
end

local function IsIdentifyingGlass(itemGuid, sIdLower, tmplLower)
	sIdLower = tostring(sIdLower or ""):lower()
	tmplLower = tostring(tmplLower or ""):lower()
	if
		sIdLower:find("identifying", 1, true)
		or tmplLower:find("identifying", 1, true)
		or sIdLower:find("magnifying", 1, true)
		or tmplLower:find("magnifying", 1, true)
		or tmplLower:find("32288ce4-3d8d-46b3-a655-598350a96201", 1, true)
		or sIdLower:find("tool_identifying", 1, true)
	then
		return true
	end
	local it = SafeGetItemEntity(itemGuid)
	if it then
		local dn = tostring(it.CustomDisplayName or it.DisplayName or ""):lower()
		if
			dn:find("лупа", 1, true)
			or dn:find("опознан", 1, true)
			or dn:find("идентифи", 1, true)
		then
			return true
		end
	end
	return false
end

local function IsArrowCraftingComponent(itemGuid, sIdLower, tmplLower)
	sIdLower = tostring(sIdLower or ""):lower()
	tmplLower = tostring(tmplLower or ""):lower()

	if
		sIdLower:find("book", 1, true)
		or tmplLower:find("book", 1, true)
		or sIdLower:find("rcp_", 1, true)
		or tmplLower:find("rcp_", 1, true)
		or sIdLower:find("recipe", 1, true)
		or tmplLower:find("recipe", 1, true)
		or sIdLower:find("letter", 1, true)
		or tmplLower:find("letter", 1, true)
		or sIdLower:find("scroll", 1, true)
		or tmplLower:find("scroll", 1, true)
	then
		return false
	end

	if
		sIdLower:find("yarrow", 1, true)
		or tmplLower:find("yarrow", 1, true)
		or sIdLower:find("sparrow", 1, true)
		or tmplLower:find("sparrow", 1, true)
		or sIdLower:find("narrow", 1, true)
		or tmplLower:find("narrow", 1, true)
	then
		return false
	end

	if
		sIdLower:find("arrow", 1, true)
		or tmplLower:find("arrow", 1, true)
		or sIdLower:find("quiver", 1, true)
		or tmplLower:find("quiver", 1, true)
		or sIdLower:find("antler", 1, true)
		or tmplLower:find("antler", 1, true)
		or sIdLower:find("sinew", 1, true)
		or tmplLower:find("sinew", 1, true)
		or sIdLower:find("bowstring", 1, true)
		or tmplLower:find("bowstring", 1, true)
		or sIdLower:find("string_bow", 1, true)
		or tmplLower:find("string_bow", 1, true)
		or sIdLower:find("bow_string", 1, true)
		or tmplLower:find("bow_string", 1, true)
	then
		return true
	end

	local it = SafeGetItemEntity(itemGuid)
	if it then
		local dn = tostring(it.CustomDisplayName or it.DisplayName or ""):lower()
		dn = GetMatchName(it, dn)
		if
			dn:find("стрел", 1, true)
			or dn:find("наконечник", 1, true)
			or dn:find("древко", 1, true)
			or dn:find("колчан", 1, true)
			or dn:find("тетива", 1, true)
			or dn:find("оленьи рога", 1, true)
			or dn:find("олений рог", 1, true)
		then
			return true
		end
	end
	return false
end

local function GetBestPackMule(pickerGuid)
	local candidate = GetBestPartyCandidate(pickerGuid, function(pg)
		local str = GetCharAttribute(pg, "Strength")
		local con = GetCharAttribute(pg, "Constitution")
		local warfare = GetCharAbility(pg, "WarriorLore")
		return (str * 15) + (con * 10) + (warfare * 5)
	end)
	return candidate or GetBestTreasurer(pickerGuid) or pickerGuid
end

local LastElfIndex = 0

local function IsBodyPartItem(itemGuid, sIdLower, tmplLower)
	sIdLower = tostring(sIdLower or ""):lower()
	tmplLower = tostring(tmplLower or ""):lower()

	-- Chicken/poultry feet are cooking ingredients, not humanoid remains.
	-- Without this guard "foot" + "loot_" routed them to the elf/archer.
	if
		sIdLower:find("chicken", 1, true)
		or tmplLower:find("chicken", 1, true)
		or sIdLower:find("poultry", 1, true)
		or tmplLower:find("poultry", 1, true)
		or sIdLower:find("bird", 1, true)
		or tmplLower:find("bird", 1, true)
	then
		return false
	end

	if
		sIdLower:find("bodypart", 1, true)
		or tmplLower:find("bodypart", 1, true)
		or sIdLower:find("body_part", 1, true)
		or tmplLower:find("body_part", 1, true)
		or sIdLower:find("severed", 1, true)
		or tmplLower:find("severed", 1, true)
		or sIdLower:find("giblet", 1, true)
		or tmplLower:find("giblet", 1, true)
		or sIdLower:find("corpse_meat", 1, true)
		or tmplLower:find("corpse_meat", 1, true)
		or sIdLower:find("corpsemeat", 1, true)
		or tmplLower:find("corpsemeat", 1, true)
		or sIdLower:find("loot_meat_corpse", 1, true)
		or tmplLower:find("loot_meat_corpse", 1, true)
		or sIdLower:find("florenceleg", 1, true)
		or tmplLower:find("florenceleg", 1, true)
		or sIdLower:find("atusaleg", 1, true)
		or tmplLower:find("atusaleg", 1, true)
		or sIdLower:find("elvenleg", 1, true)
		or tmplLower:find("elvenleg", 1, true)
		or sIdLower:find("remains", 1, true)
		or tmplLower:find("remains", 1, true)
	then
		return true
	end

	-- Severed limbs, heads, legs, torsos, hands, feet, ears
	if
		(
			sIdLower:find("head", 1, true)
			or tmplLower:find("head", 1, true)
			or sIdLower:find("arm", 1, true)
			or tmplLower:find("arm", 1, true)
			or sIdLower:find("leg", 1, true)
			or tmplLower:find("leg", 1, true)
			or sIdLower:find("torso", 1, true)
			or tmplLower:find("torso", 1, true)
			or sIdLower:find("hand", 1, true)
			or tmplLower:find("hand", 1, true)
			or sIdLower:find("foot", 1, true)
			or tmplLower:find("foot", 1, true)
			or sIdLower:find("ear", 1, true)
			or tmplLower:find("ear", 1, true)
			or sIdLower:find("limb", 1, true)
			or tmplLower:find("limb", 1, true)
		)
		and (
			sIdLower:find("loot_", 1, true)
			or tmplLower:find("loot_", 1, true)
			or sIdLower:find("con_food_meat", 1, true)
			or tmplLower:find("con_food_meat", 1, true)
			or sIdLower:find("con_food", 1, true)
			or tmplLower:find("con_food", 1, true)
			or sIdLower:find("flesh", 1, true)
			or tmplLower:find("flesh", 1, true)
			or sIdLower:find("meat", 1, true)
			or tmplLower:find("meat", 1, true)
		)
	then
		if
			not sIdLower:find("arm_", 1, true)
			and not tmplLower:find("arm_", 1, true)
			and not sIdLower:find("eq_", 1, true)
			and not tmplLower:find("eq_", 1, true)
			and not sIdLower:find("wpn_", 1, true)
			and not tmplLower:find("wpn_", 1, true)
			and not sIdLower:find("arrow", 1, true)
			and not tmplLower:find("arrow", 1, true)
			and not sIdLower:find("hammer", 1, true)
			and not tmplLower:find("hammer", 1, true)
			and not sIdLower:find("spear", 1, true)
			and not tmplLower:find("spear", 1, true)
			and not sIdLower:find("pearl", 1, true)
			and not tmplLower:find("pearl", 1, true)
		then
			return true
		end
	end

	-- Check Display Name (Russian & English)
	local it = SafeGetItemEntity(itemGuid)
	local dn = ""
	if it then
		dn = tostring(it.CustomDisplayName or it.DisplayName or ""):lower()
	end
	if dn ~= "" then
		-- Russian
		if
			dn:find("останки", 1, true)
			or dn:find("оторванн", 1, true)
			or dn:find("отрезанн", 1, true)
			or dn:find("часть тела", 1, true)
			or dn:find("части тела", 1, true)
			or dn:find("нога атусы", 1, true)
			or dn:find("конечност", 1, true)
			or dn:find("кусок плоти", 1, true)
			or dn:find("плоть", 1, true)
			or (dn:find("нога", 1, true) and not dn:find("ногавки", 1, true) and not dn:find(
				"броня",
				1,
				true
			))
			or (dn:find("рука", 1, true) and not dn:find("рукавиц", 1, true) and not dn:find(
				"рукав",
				1,
				true
			))
			or (dn:find("голова", 1, true) and not dn:find("шлем", 1, true) and not dn:find(
				"повязка",
				1,
				true
			))
			or dn:find("туловище", 1, true)
			or dn:find("потрох", 1, true)
			or dn:find("ухо", 1, true)
		then
			return true
		end
		-- English
		if
			dn:find("remains", 1, true)
			or dn:find("severed", 1, true)
			or dn:find("body part", 1, true)
			or dn:find("bodypart", 1, true)
			or dn:find("atusa's leg", 1, true)
			or dn:find("atusa leg", 1, true)
			or dn:find("flesh", 1, true)
			or dn:find("giblet", 1, true)
			or dn:find("limb", 1, true)
			or dn:find("severed leg", 1, true)
			or dn:find("severed arm", 1, true)
			or dn:find("severed head", 1, true)
			or dn:find("severed torso", 1, true)
			or dn:find("severed ear", 1, true)
			or dn:find("severed hand", 1, true)
			or dn:find("severed foot", 1, true)
		then
			return true
		end
	end

	-- Tags: CORPSE_EATER, BODYPART
	if itemGuid and itemGuid ~= "" then
		local okTag, hasTag = pcall(function()
			return (Osi.IsTagged(itemGuid, "CORPSE_EATER") == 1)
				or (Osi.IsTagged(itemGuid, "BODYPART") == 1)
				or (Osi.IsTagged(itemGuid, "ELF_CORPSE_EATER") == 1)
		end)
		if okTag and hasTag then
			return true
		end
	end

	return false
end

local function GetBestElf(pickerGuid)
	local elves = {}
	local players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
		or (_G.GetCachedPlayers and _G.GetCachedPlayers())
		or AutoLoot.CachedPlayers
		or {}
	local livingCheck = AutoLoot.IsLivingCurrentPartyMember or _G.IsLivingCurrentPartyMember

	for _, pg in ipairs(players) do
		if pg and pg ~= "" and tostring(pg):lower() ~= "s_player" and (not livingCheck or livingCheck(pg)) then
			local isElf = false
			pcall(function()
				if
					Osi.IsTagged(pg, "ELF") == 1
					or Osi.IsTagged(pg, "FEMALE_ELF") == 1
					or Osi.IsTagged(pg, "MALE_ELF") == 1
					or Osi.IsTagged(pg, "SEBILLE") == 1
					or Osi.CharacterHasTalent(pg, "CorpseEater") == 1
				then
					isElf = true
				end
			end)
			if not isElf then
				pcall(function()
					local ch = SafeGetCharacterEntity and SafeGetCharacterEntity(pg)
					if ch then
						if ch.PlayerCustomData and ch.PlayerCustomData.Race == "Elf" then
							isElf = true
						elseif ch.RootTemplate and tostring(ch.RootTemplate.Name or ""):lower():find("sebille") then
							isElf = true
						elseif ch.RootTemplate and tostring(ch.RootTemplate.Name or ""):lower():find("elf") then
							isElf = true
						end
					end
				end)
			end
			if isElf then
				table.insert(elves, pg)
			end
		end
	end

	if #elves == 0 then
		return nil
	elseif #elves == 1 then
		return elves[1]
	else
		-- Multiple elves: distribute 50/50 alternating round-robin
		LastElfIndex = (LastElfIndex % #elves) + 1
		return elves[LastElfIndex]
	end
end

local function GetArmorRequiredAttribute(itemGuid, cat, sIdLower, tmplLower)
	sIdLower = tostring(sIdLower or ""):lower()
	tmplLower = tostring(tmplLower or ""):lower()

	-- Shields are exclusively handled by IsShieldItem and GetBestShieldMember, never as generic armor!
	if
		cat == "shields"
		or IsShieldItem(itemGuid, sIdLower, tmplLower)
		or sIdLower:find("shield", 1, true)
		or tmplLower:find("shield", 1, true)
		or sIdLower:find("arm_shield", 1, true)
		or tmplLower:find("arm_shield", 1, true)
	then
		return nil
	end

	local isArmorLike = (
		cat == "chestandpants"
		or cat == "helmetsandgloves"
		or cat == "bootsandbelts"
		or cat == "beltsandamulets"
		or cat == "rings"
		or cat == "accessories"
		or cat == "armor"
		or cat == "clothing"
		or sIdLower:find("arm_", 1, true)
		or tmplLower:find("arm_", 1, true)
		or sIdLower:find("armor", 1, true)
		or tmplLower:find("armor", 1, true)
		or sIdLower:find("helmet", 1, true)
		or tmplLower:find("helmet", 1, true)
		or sIdLower:find("boot", 1, true)
		or tmplLower:find("boot", 1, true)
		or sIdLower:find("glove", 1, true)
		or tmplLower:find("glove", 1, true)
		or sIdLower:find("legging", 1, true)
		or tmplLower:find("legging", 1, true)
		or sIdLower:find("pants", 1, true)
		or tmplLower:find("pants", 1, true)
		or sIdLower:find("robe", 1, true)
		or tmplLower:find("robe", 1, true)
		or sIdLower:find("cloth", 1, true)
		or tmplLower:find("cloth", 1, true)
		or sIdLower:find("leather", 1, true)
		or tmplLower:find("leather", 1, true)
		or sIdLower:find("belt", 1, true)
		or tmplLower:find("belt", 1, true)
		or sIdLower:find("amulet", 1, true)
		or tmplLower:find("amulet", 1, true)
		or sIdLower:find("ring", 1, true)
		or tmplLower:find("ring", 1, true)
	)
	if not isArmorLike then
		return nil
	end

	local it = SafeGetItemEntity(itemGuid)
	local statId = nil
	if it then
		pcall(function()
			if it.StatsId and it.StatsId ~= "" then
				statId = it.StatsId
			elseif it.Stats and it.Stats.Name and it.Stats.Name ~= "" then
				statId = it.Stats.Name
			elseif it.RootTemplate and it.RootTemplate.Stats and it.RootTemplate.Stats ~= "" then
				statId = it.RootTemplate.Stats
			end
		end)
	end

	-- 1. Check Ext.Stats.Get(statId)
	if statId and statId ~= "" and Ext.Stats and Ext.Stats.Get then
		local stat = nil
		pcall(function()
			stat = Ext.Stats.Get(statId)
		end)
		if
			stat and (stat.ModifierType == "Armor" or stat.ModifierType == "Weapon" or stat.ModifierType == "Shield")
		then
			-- 1a. Check ArmorType on stat definition (Plate, Leather, Cloth)
			local aType = nil
			pcall(function()
				if stat.ModifierType == "Armor" and stat.ArmorType then
					aType = tostring(stat.ArmorType):lower()
				end
			end)
			if aType == "heavy" or aType == "plate" or aType == "mail" then
				return "Strength"
			elseif aType == "leather" then
				return "Finesse"
			elseif aType == "mage" or aType == "cloth" or aType == "robe" then
				return "Intelligence"
			end

			-- 1b. Check Requirement field on stat definition
			local reqField = nil
			pcall(function()
				if stat.Requirement then
					reqField = tostring(stat.Requirement):lower()
				end
			end)
			if reqField == "strength" then
				return "Strength"
			elseif reqField == "finesse" then
				return "Finesse"
			elseif reqField == "intelligence" then
				return "Intelligence"
			end

			-- 1c. Check ActStrength, ActFinesse, ActIntelligence on stat definition
			local okAct, actStr, actFin, actInt = pcall(function()
				return (stat.ActStrength or 0), (stat.ActFinesse or 0), (stat.ActIntelligence or 0)
			end)
			if okAct then
				if actStr > 0 and actStr >= actFin and actStr >= actInt then
					return "Strength"
				end
				if actFin > 0 and actFin >= actStr and actFin >= actInt then
					return "Finesse"
				end
				if actInt > 0 and actInt >= actStr and actInt >= actFin then
					return "Intelligence"
				end
			end

			-- 1d. Check Requirements array on stat definition
			local statReqs = nil
			pcall(function()
				statReqs = stat.Requirements
			end)
			if statReqs then
				local found = nil
				pcall(function()
					local n = #statReqs
					if type(n) == "number" and n > 0 then
						for i = 1, n do
							local req = statReqs[i]
							if req and req.Requirement then
								local r = tostring(req.Requirement):lower()
								if r == "strength" then
									found = "Strength"
									break
								elseif r == "finesse" then
									found = "Finesse"
									break
								elseif r == "intelligence" then
									found = "Intelligence"
									break
								end
							end
						end
					end
				end)
				if not found then
					pcall(function()
						for _, req in pairs(statReqs) do
							if type(req) == "table" or type(req) == "userdata" then
								local r = req.Requirement and tostring(req.Requirement):lower() or ""
								if r == "strength" then
									found = "Strength"
									break
								elseif r == "finesse" then
									found = "Finesse"
									break
								elseif r == "intelligence" then
									found = "Intelligence"
									break
								end
							end
						end
					end)
				end
				if found then
					return found
				end
			end

			-- 1e. Stat bonuses on stat definition (e.g. Belts, Rings, Amulets with +Strength/+Finesse/+Intelligence)
			local bonusStr, bonusFin, bonusInt = 0, 0, 0
			pcall(function()
				if stat.StrengthBoost then
					bonusStr = stat.StrengthBoost
				end
				if stat.FinesseBoost then
					bonusFin = stat.FinesseBoost
				end
				if stat.IntelligenceBoost then
					bonusInt = stat.IntelligenceBoost
				end
			end)
			if bonusStr > 0 and bonusStr > bonusFin and bonusStr > bonusInt then
				return "Strength"
			end
			if bonusFin > 0 and bonusFin > bonusStr and bonusFin > bonusInt then
				return "Finesse"
			end
			if bonusInt > 0 and bonusInt > bonusStr and bonusInt > bonusFin then
				return "Intelligence"
			end
		end
	end

	-- 2. Check runtime it.Stats.Requirements vector (on CDivinityStats_Item)
	if it and it.Stats then
		local found = nil
		pcall(function()
			if it.Stats.Requirements then
				local n = #it.Stats.Requirements
				if type(n) == "number" and n > 0 then
					for i = 1, n do
						local req = it.Stats.Requirements[i]
						if req and req.Requirement then
							local r = tostring(req.Requirement):lower()
							if r == "strength" then
								found = "Strength"
								break
							elseif r == "finesse" then
								found = "Finesse"
								break
							elseif r == "intelligence" then
								found = "Intelligence"
								break
							end
						end
					end
				end
			end
		end)
		if found then
			return found
		end

		-- 2b. Check runtime it.Stats.DynamicStats bonuses
		pcall(function()
			if it.Stats.DynamicStats then
				local n = #it.Stats.DynamicStats
				if type(n) == "number" and n > 0 then
					local sStr, sFin, sInt = 0, 0, 0
					for i = 1, n do
						local ds = it.Stats.DynamicStats[i]
						if ds then
							sStr = sStr + (ds.Strength or 0)
							sFin = sFin + (ds.Finesse or 0)
							sInt = sInt + (ds.Intelligence or 0)
						end
					end
					if sStr > 0 and sStr > sFin and sStr > sInt then
						found = "Strength"
					elseif sFin > 0 and sFin > sStr and sFin > sInt then
						found = "Finesse"
					elseif sInt > 0 and sInt > sStr and sInt > sFin then
						found = "Intelligence"
					end
				end
			end
		end)
		if found then
			return found
		end
	end

	-- 3. Check Display Name (Russian and English)
	local dnL = ""
	if it then
		pcall(function()
			if it.CustomDisplayName and it.CustomDisplayName ~= "" then
				dnL = tostring(it.CustomDisplayName):lower()
			elseif it.DisplayName and it.DisplayName ~= "" then
				dnL = tostring(it.DisplayName):lower()
			elseif it.RootTemplate and it.RootTemplate.DisplayName and Ext.L10N and Ext.L10N.GetTranslatedString then
				dnL = tostring(Ext.L10N.GetTranslatedString(it.RootTemplate.DisplayName) or ""):lower()
			end
		end)
	end
	if dnL ~= "" then
		if
			dnL:find("латн", 1, true)
			or dnL:find("тяжел", 1, true)
			or dnL:find("панцир", 1, true)
			or dnL:find("кирас", 1, true)
			or dnL:find("кольчуг", 1, true)
			or dnL:find("чешуйчат", 1, true)
			or dnL:find("plate", 1, true)
			or dnL:find("heavy", 1, true)
			or dnL:find("mail", 1, true)
			or dnL:find("chainmail", 1, true)
			or dnL:find("scale", 1, true)
			or dnL:find("cuirass", 1, true)
		then
			return "Strength"
		elseif
			dnL:find("кожан", 1, true)
			or dnL:find("легк", 1, true)
			or dnL:find("охотнич", 1, true)
			or dnL:find("кожа", 1, true)
			or dnL:find("leather", 1, true)
			or dnL:find("padded", 1, true)
			or dnL:find("scout", 1, true)
			or dnL:find("rogue", 1, true)
		then
			return "Finesse"
		elseif
			dnL:find("тканев", 1, true)
			or dnL:find("роба", 1, true)
			or dnL:find("манти", 1, true)
			or dnL:find("шелк", 1, true)
			or dnL:find("ткань", 1, true)
			or dnL:find("cloth", 1, true)
			or dnL:find("robe", 1, true)
			or dnL:find("silk", 1, true)
			or dnL:find("wizard", 1, true)
			or dnL:find("sorcerer", 1, true)
			or dnL:find("mage", 1, true)
		then
			return "Intelligence"
		end
	end

	-- 4. Template and StatsId string heuristics
	-- Strength Armor (Plate, Mail, Heavy, Chainmail, Scale, Splint, Cuirass, Greaves)
	if
		sIdLower:find("chainmail", 1, true)
		or tmplLower:find("chainmail", 1, true)
		or sIdLower:find("plate", 1, true)
		or tmplLower:find("plate", 1, true)
		or sIdLower:find("heavy", 1, true)
		or tmplLower:find("heavy", 1, true)
		or sIdLower:find("scale", 1, true)
		or tmplLower:find("scale", 1, true)
		or sIdLower:find("cuirass", 1, true)
		or tmplLower:find("cuirass", 1, true)
		or sIdLower:find("greaves", 1, true)
		or tmplLower:find("greaves", 1, true)
		or sIdLower:find("splint", 1, true)
		or tmplLower:find("splint", 1, true)
		or sIdLower:find("mail", 1, true)
		or tmplLower:find("mail", 1, true)
		or sIdLower:find("arm_heavy", 1, true)
		or tmplLower:find("arm_heavy", 1, true)
	then
		return "Strength"
	end

	-- Finesse Armor (Leather, Padded, Scout, Rogue)
	if
		sIdLower:find("leather", 1, true)
		or tmplLower:find("leather", 1, true)
		or sIdLower:find("padded", 1, true)
		or tmplLower:find("padded", 1, true)
		or sIdLower:find("finesse", 1, true)
		or tmplLower:find("finesse", 1, true)
		or sIdLower:find("scout", 1, true)
		or tmplLower:find("scout", 1, true)
		or sIdLower:find("rogue", 1, true)
		or tmplLower:find("rogue", 1, true)
		or sIdLower:find("arm_leather", 1, true)
		or tmplLower:find("arm_leather", 1, true)
	then
		return "Finesse"
	end

	-- Intelligence Armor (Cloth, Robe, Mage, Silk, Wizard, Sorcerer)
	if
		sIdLower:find("cloth", 1, true)
		or tmplLower:find("cloth", 1, true)
		or sIdLower:find("robe", 1, true)
		or tmplLower:find("robe", 1, true)
		or sIdLower:find("mage", 1, true)
		or tmplLower:find("mage", 1, true)
		or sIdLower:find("silk", 1, true)
		or tmplLower:find("silk", 1, true)
		or sIdLower:find("wizard", 1, true)
		or tmplLower:find("wizard", 1, true)
		or sIdLower:find("sorcerer", 1, true)
		or tmplLower:find("sorcerer", 1, true)
		or sIdLower:find("arm_cloth", 1, true)
		or tmplLower:find("arm_cloth", 1, true)
		or sIdLower:find("arm_robe", 1, true)
		or tmplLower:find("arm_robe", 1, true)
	then
		return "Intelligence"
	end

	return nil
end

-- Weapons are deliberately excluded from GetArmorRequiredAttribute (shields
-- included), so gear routing needs its own lookup. WeaponType comes from
-- CDivinityStats_Item and is already lowercase ("sword", "dagger", "staff"...).
-- Anything that is not a recognised weapon type returns nil and keeps the old
-- category router.
local WEAPON_ATTRIBUTE_BY_TYPE = {
	sword = "Strength",
	axe = "Strength",
	club = "Strength",
	hammer = "Strength",
	mace = "Strength",
	dagger = "Finesse",
	spear = "Finesse",
	-- Ranged weapons go to the archer scorer (RangerLore/Ranged), not to the
	-- member with the highest raw Finesse: a mage with a high Finesse buff must
	-- not outbid the dedicated ranger.
	bow = "Archer",
	crossbow = "Archer",
	staff = "Intelligence",
	wand = "Intelligence",
}

local function GetGearRequiredAttribute(itemGuid, cat, sIdLower, tmplLower)
	local armorAttr = GetArmorRequiredAttribute(itemGuid, cat, sIdLower, tmplLower)
	if armorAttr then
		return armorAttr
	end

	local it = SafeGetItemEntity(itemGuid)
	local wType = GetItemStatsWeaponType(it)
	local byType = WEAPON_ATTRIBUTE_BY_TYPE[wType]
	if byType then
		return byType
	end

	sIdLower = tostring(sIdLower or ""):lower()
	tmplLower = tostring(tmplLower or ""):lower()

	-- Fallback: the stat/template name still carries the weapon family.
	if
		sIdLower:find("wpn_staff", 1, true)
		or tmplLower:find("wpn_staff", 1, true)
		or sIdLower:find("wpn_wand", 1, true)
		or tmplLower:find("wpn_wand", 1, true)
	then
		return "Intelligence"
	end
	if
		sIdLower:find("wpn_dagger", 1, true)
		or tmplLower:find("wpn_dagger", 1, true)
		or sIdLower:find("wpn_spear", 1, true)
		or tmplLower:find("wpn_spear", 1, true)
	then
		return "Finesse"
	end
	if
		sIdLower:find("wpn_bow", 1, true)
		or tmplLower:find("wpn_bow", 1, true)
		or sIdLower:find("wpn_crossbow", 1, true)
		or tmplLower:find("wpn_crossbow", 1, true)
	then
		return "Archer"
	end
	if
		sIdLower:find("wpn_sword", 1, true)
		or tmplLower:find("wpn_sword", 1, true)
		or sIdLower:find("wpn_axe", 1, true)
		or tmplLower:find("wpn_axe", 1, true)
		or sIdLower:find("wpn_mace", 1, true)
		or tmplLower:find("wpn_mace", 1, true)
		or sIdLower:find("wpn_club", 1, true)
		or tmplLower:find("wpn_club", 1, true)
		or sIdLower:find("wpn_hammer", 1, true)
		or tmplLower:find("wpn_hammer", 1, true)
	then
		return "Strength"
	end

	return nil
end

local function GetBestAttributeMember(pickerGuid, attrName)
	local candidate = GetBestPartyCandidate(pickerGuid, function(pg)
		local val = GetCharAttribute(pg, attrName)
		local bonus = 0
		local eqWpn = GetEquippedWeaponCategory(pg)
		local hasShield = HasEquippedShield(pg)

		if attrName == "Strength" then
			local wf = GetCharAbility(pg, "WarriorLore")
			local single = GetCharAbility(pg, "SingleHanded")
			local twoHanded = GetCharAbility(pg, "TwoHanded")
			bonus = (wf * 15)
				+ (single * 5)
				+ (twoHanded * 10)
				+ ((eqWpn == "Strength") and 10 or 0)
				+ (hasShield and 5 or 0)
		elseif attrName == "Finesse" then
			local sc = GetCharAbility(pg, "RogueLore")
			local hm = GetCharAbility(pg, "RangerLore")
			local ranged = GetCharAbility(pg, "Ranged")
			local dual = GetCharAbility(pg, "DualWielding")
			bonus = (sc * 15)
				+ (hm * 15)
				+ (ranged * 10)
				+ (dual * 5)
				+ ((eqWpn == "Rogue" or eqWpn == "Archer" or eqWpn == "Finesse") and 10 or 0)
		elseif attrName == "Intelligence" then
			local p = GetCharAbility(pg, "FireSpecialist")
			local h = GetCharAbility(pg, "WaterSpecialist")
			local a = GetCharAbility(pg, "AirSpecialist")
			local g = GetCharAbility(pg, "EarthSpecialist")
			local n = GetCharAbility(pg, "Necromancy")
			local s = GetCharAbility(pg, "Summoning")
			bonus = ((p + h + a + g + n + s) * 10) + ((eqWpn == "Intelligence") and 10 or 0)
		end

		local effVal = math.max(0, val - 10)
		return (effVal * 15) + bonus
	end)
	return candidate
end

local function IsFishItem(itemGuid, sIdLower, tmplLower)
	sIdLower = tostring(sIdLower or ""):lower()
	tmplLower = tostring(tmplLower or ""):lower()

	if
		sIdLower:find("fishingrod", 1, true)
		or sIdLower:find("fishing_rod", 1, true)
		or tmplLower:find("fishingrod", 1, true)
		or tmplLower:find("fishing_rod", 1, true)
		or tmplLower:find("fishfactory", 1, true)
		or tmplLower:find("fish_bucket", 1, true)
		or sIdLower:find("fish_bucket", 1, true)
		or tmplLower:find("fish_rack", 1, true)
	then
		return false
	end

	if sIdLower:find("fish", 1, true) or tmplLower:find("fish", 1, true) then
		return true
	end

	local fishTypes = {
		"herring",
		"mackerel",
		"trout",
		"plaice",
		"carp",
		"salmon",
		"cyprinus",
		"redfish",
		"snapper",
		"zander",
		"chub",
		"perch",
		"cod",
		"barbel",
		"dace",
	}
	for _, ft in ipairs(fishTypes) do
		if sIdLower:find(ft, 1, true) or tmplLower:find(ft, 1, true) then
			return true
		end
	end

	local it = SafeGetItemEntity(itemGuid)
	if it then
		local dn = tostring(it.CustomDisplayName or it.DisplayName or ""):lower()
		dn = GetMatchName(it, dn)
		if dn ~= "" then
			if dn:find("удочка", 1, true) or dn:find("ведро", 1, true) or dn:find("бочка", 1, true) then
				return false
			end
			if
				dn:find("рыб", 1, true)
				or dn:find("сельдь", 1, true)
				or dn:find("селедк", 1, true)
				or dn:find("форель", 1, true)
				or dn:find("лосос", 1, true)
				or dn:find("семг", 1, true)
				or dn:find("карп", 1, true)
				or dn:find("окун", 1, true)
				or dn:find("треск", 1, true)
				or dn:find("судак", 1, true)
				or dn:find("камбал", 1, true)
				or dn:find("скумбри", 1, true)
			then
				return true
			end
		end
	end

	return false
end

local function GetHighestIntelligenceMember(pickerGuid)
	local candidate = GetBestPartyCandidate(pickerGuid, function(pg)
		local intel = GetCharAttribute(pg, "Intelligence")
		return math.max(0, intel - 10)
	end)
	return candidate or GetBestMage(pickerGuid)
end

local function GetBestLuckyMember(pickerGuid)
	local candidate = GetBestPartyCandidate(pickerGuid, function(pg)
		local luck = GetCharAbility(pg, "Luck")
		if luck <= 0 and _G.GetLuckyCharmLevel then
			local ok, l = pcall(_G.GetLuckyCharmLevel, pg)
			if ok and type(l) == "number" then
				luck = l
			end
		end
		return luck
	end)
	return candidate
end

local function GetBestWitsMember(pickerGuid)
	local candidate = GetBestPartyCandidate(pickerGuid, function(pg)
		local wits = GetCharAttribute(pg, "Wits")
		local init = 0
		pcall(function()
			local chEnt = SafeGetCharacterEntity(pg)
			if chEnt and chEnt.Stats and chEnt.Stats.Initiative then
				init = chEnt.Stats.Initiative
			end
		end)
		local wpnCat = GetEquippedWeaponCategory(pg)
		local wpnBonus = (wpnCat == "Archer") and 5 or 0
		local effWits = math.max(0, wits - 10)
		return (effWits * 15) + init + wpnBonus
	end)
	return candidate
end

local function GetBestConstitutionMember(pickerGuid)
	local candidate = GetBestPartyCandidate(pickerGuid, function(pg)
		local con = GetCharAttribute(pg, "Constitution")
		local single = GetCharAbility(pg, "SingleHanded")
		local hasShield = HasEquippedShield(pg)
		local shieldBonus = hasShield and 50 or 0
		local wpnCat = GetEquippedWeaponCategory(pg)
		local wpnBonus = (wpnCat == "Strength") and 15 or 0
		local effCon = math.max(0, con - 10)
		return (effCon * 15) + (single * 5) + shieldBonus + wpnBonus
	end)
	return candidate
end

local function IsAlcoholItem(itemGuid, sIdLower, tmplLower)
	sIdLower = tostring(sIdLower or ""):lower()
	tmplLower = tostring(tmplLower or ""):lower()

	-- Fast reject non-drink items: weapons, armor, shields, arrows, grenades, skillbooks, scrolls, gems, herbs, tools
	if
		sIdLower:find("wpn_", 1, true)
		or tmplLower:find("wpn_", 1, true)
		or sIdLower:find("arm_", 1, true)
		or tmplLower:find("arm_", 1, true)
		or sIdLower:find("loot_", 1, true)
		or tmplLower:find("loot_", 1, true)
		or sIdLower:find("grn_", 1, true)
		or tmplLower:find("grn_", 1, true)
		or sIdLower:find("grenade", 1, true)
		or tmplLower:find("grenade", 1, true)
		or sIdLower:find("bomb", 1, true)
		or tmplLower:find("bomb", 1, true)
		or sIdLower:find("skillbook", 1, true)
		or tmplLower:find("skillbook", 1, true)
		or sIdLower:find("book_", 1, true)
		or tmplLower:find("book_", 1, true)
		or sIdLower:find("scroll", 1, true)
		or tmplLower:find("scroll", 1, true)
		or sIdLower:find("arrow", 1, true)
		or tmplLower:find("arrow", 1, true)
		or sIdLower:find("bow", 1, true)
		or tmplLower:find("bow", 1, true)
		or sIdLower:find("sword", 1, true)
		or tmplLower:find("sword", 1, true)
		or sIdLower:find("shield", 1, true)
		or tmplLower:find("shield", 1, true)
		or sIdLower:find("axe", 1, true)
		or tmplLower:find("axe", 1, true)
		or sIdLower:find("mace", 1, true)
		or tmplLower:find("mace", 1, true)
		or sIdLower:find("hammer", 1, true)
		or tmplLower:find("hammer", 1, true)
		or sIdLower:find("dagger", 1, true)
		or tmplLower:find("dagger", 1, true)
		or sIdLower:find("knife", 1, true)
		or tmplLower:find("knife", 1, true)
		or sIdLower:find("spear", 1, true)
		or tmplLower:find("spear", 1, true)
		or sIdLower:find("staff", 1, true)
		or tmplLower:find("staff", 1, true)
		or sIdLower:find("wand", 1, true)
		or tmplLower:find("wand", 1, true)
		or sIdLower:find("key", 1, true)
		or tmplLower:find("key", 1, true)
		or sIdLower:find("gem", 1, true)
		or tmplLower:find("gem", 1, true)
		or sIdLower:find("herb", 1, true)
		or tmplLower:find("herb", 1, true)
		or sIdLower:find("quest", 1, true)
		or tmplLower:find("quest", 1, true)
		or sIdLower:find("water", 1, true)
		or tmplLower:find("water", 1, true)
		or sIdLower:find("tea", 1, true)
		or tmplLower:find("tea", 1, true)
		or sIdLower:find("milk", 1, true)
		or tmplLower:find("milk", 1, true)
		or sIdLower:find("juice", 1, true)
		or tmplLower:find("juice", 1, true)
		or sIdLower:find("lemonade", 1, true)
		or tmplLower:find("lemonade", 1, true)
	then
		return false
	end

	local function HasIdToken(text, tok)
		if text == "" then
			return false
		end
		return text == tok
			or text:find("_" .. tok, 1, true)
			or text:find(tok .. "_", 1, true)
			or text:find(" " .. tok, 1, true)
			or text:find(tok .. " ", 1, true)
	end

	-- 1. StatsId / Template identifiers
	if
		sIdLower:find("beer", 1, true)
		or tmplLower:find("beer", 1, true)
		or sIdLower:find("wine", 1, true)
		or tmplLower:find("wine", 1, true)
		or sIdLower:find("cider", 1, true)
		or tmplLower:find("cider", 1, true)
		or HasIdToken(sIdLower, "rum")
		or HasIdToken(tmplLower, "rum")
		or sIdLower:find("whiskey", 1, true)
		or tmplLower:find("whiskey", 1, true)
		or sIdLower:find("brandy", 1, true)
		or tmplLower:find("brandy", 1, true)
		or HasIdToken(sIdLower, "gin")
		or HasIdToken(tmplLower, "gin")
		or sIdLower:find("grog", 1, true)
		or tmplLower:find("grog", 1, true)
		or sIdLower:find("mead", 1, true)
		or tmplLower:find("mead", 1, true)
		or sIdLower:find("ambrosia", 1, true)
		or tmplLower:find("ambrosia", 1, true)
		or sIdLower:find("alcohol", 1, true)
		or tmplLower:find("alcohol", 1, true)
	then
		return true
	end

	-- Ale check (word boundary: con_drink_ale, drink_ale, etc.)
	if sIdLower:find("ale", 1, true) or tmplLower:find("ale", 1, true) then
		if
			sIdLower:find("_ale", 1, true)
			or sIdLower:find("ale_", 1, true)
			or tmplLower:find("_ale", 1, true)
			or tmplLower:find("ale_", 1, true)
			or sIdLower == "ale"
			or tmplLower == "ale"
		then
			return true
		end
	end

	-- 2. Display Name (Russian and English)
	local it = SafeGetItemEntity(itemGuid)
	local dn = ""
	if it then
		pcall(function()
			if it.CustomDisplayName and it.CustomDisplayName ~= "" then
				dn = tostring(it.CustomDisplayName):lower()
			elseif it.DisplayName and it.DisplayName ~= "" then
				dn = tostring(it.DisplayName):lower()
			elseif it.RootTemplate and it.RootTemplate.DisplayName and Ext.L10N and Ext.L10N.GetTranslatedString then
				dn = tostring(Ext.L10N.GetTranslatedString(it.RootTemplate.DisplayName) or ""):lower()
			end
		end)
	end
	dn = GetMatchName(it, dn)

	if dn ~= "" then
		-- Exclude non-alcohol items that might contain substrings
		if
			dn:find("вода", 1, true)
			or dn:find("води", 1, true)
			or dn:find("водой", 1, true)
			or dn:find("чай", 1, true)
			or dn:find("чаем", 1, true)
			or dn:find("чая", 1, true)
			or dn:find("молок", 1, true)
			or dn:find("сок", 1, true)
			or dn:find("лимонад", 1, true)
			or dn:find("виноград", 1, true)
			or dn:find("эльф", 1, true)
			or dn:find("свинин", 1, true)
			or dn:find("свиной", 1, true)
			or dn:find("сыр", 1, true)
		then
			return false
		end

		local function HasWordToken(text, word)
			local startPos = 1
			while true do
				local s, e = text:find(word, startPos, true)
				if not s then
					return false
				end
				local beforeOk = true
				if s > 1 then
					local b = text:byte(s - 1)
					if b >= 0x80 or string.char(b):match("[%w_]") then
						beforeOk = false
					end
				end
				local afterOk = true
				if e < #text then
					local b = text:byte(e + 1)
					if b >= 0x80 or string.char(b):match("[%w_]") then
						afterOk = false
					end
				end
				if beforeOk and afterOk then
					return true
				end
				startPos = s + 1
			end
		end

		if
			dn:find("пиво", 1, true)
			or dn:find("пива", 1, true)
			or dn:find("пивом", 1, true)
			or dn:find("вино", 1, true)
			or dn:find("вина", 1, true)
			or dn:find("вином", 1, true)
			or HasWordToken(dn, "эль")
			or HasWordToken(dn, "элем")
			or HasWordToken(dn, "эля")
			or dn:find("сидр", 1, true)
			or HasWordToken(dn, "ром")
			or HasWordToken(dn, "рома")
			or HasWordToken(dn, "ромом")
			or dn:find("виски", 1, true)
			or dn:find("бренди", 1, true)
			or dn:find("джин", 1, true)
			or dn:find("грог", 1, true)
			or dn:find("медовух", 1, true)
			or dn:find("амбрози", 1, true)
			or dn:find("алкогол", 1, true)
		then
			return true
		end

		if
			dn:find("beer", 1, true)
			or dn:find("wine", 1, true)
			or dn:find("cider", 1, true)
			or dn:find("whiskey", 1, true)
			or dn:find("brandy", 1, true)
			or dn:find("ambrosia", 1, true)
		then
			return true
		end
	end

	return false
end

local function GetFoodTargetAttribute(itemGuid, cat, sIdLower, tmplLower)
	sIdLower = tostring(sIdLower or ""):lower()
	tmplLower = tostring(tmplLower or ""):lower()

	-- Crafting ingredients/materials are not food: garlic, herbs, eggs,
	-- potatoes, starfish, paper, wheels and tools stay with the picker.
	-- Prepared meals keep their FOOD_ATTRIBUTES routing.
	if
		AutoLoot.ItemRules
		and AutoLoot.ItemRules.IsRawFoodIngredient
		and AutoLoot.ItemRules.IsRawFoodIngredient(sIdLower, tmplLower)
	then
		return nil
	end

	-- Do not gate this on `cat`: raw fish/meat are categorized as materials but
	-- still carry food bonuses in the game stats. Non-food is rejected below.
	if
		sIdLower:find("wpn_", 1, true)
		or tmplLower:find("wpn_", 1, true)
		or sIdLower:find("arm_", 1, true)
		or tmplLower:find("arm_", 1, true)
		or sIdLower:find("sword", 1, true)
		or tmplLower:find("sword", 1, true)
		or sIdLower:find("bow", 1, true)
		or tmplLower:find("bow", 1, true)
		or sIdLower:find("dagger", 1, true)
		or tmplLower:find("dagger", 1, true)
		or sIdLower:find("shield", 1, true)
		or tmplLower:find("shield", 1, true)
		or sIdLower:find("axe", 1, true)
		or tmplLower:find("axe", 1, true)
		or sIdLower:find("mace", 1, true)
		or tmplLower:find("mace", 1, true)
		or sIdLower:find("hammer", 1, true)
		or tmplLower:find("hammer", 1, true)
		or sIdLower:find("staff", 1, true)
		or tmplLower:find("staff", 1, true)
		or sIdLower:find("wand", 1, true)
		or tmplLower:find("wand", 1, true)
		or sIdLower:find("spear", 1, true)
		or tmplLower:find("spear", 1, true)
		or sIdLower:find("skillbook", 1, true)
		or tmplLower:find("skillbook", 1, true)
		or sIdLower:find("book_skill", 1, true)
		or tmplLower:find("book_skill", 1, true)
		or sIdLower:find("arrow", 1, true)
		or tmplLower:find("arrow", 1, true)
		or sIdLower:find("key", 1, true)
		or tmplLower:find("key", 1, true)
		or sIdLower:find("rune", 1, true)
		or tmplLower:find("rune", 1, true)
		or sIdLower:find("grenade", 1, true)
		or tmplLower:find("grenade", 1, true)
	then
		return nil
	end

	-- 1. Alcohol check first -> Lucky Charm
	if IsAlcoholItem(itemGuid, sIdLower, tmplLower) then
		return "Lucky"
	end

	-- 2. Drudanae Hookah check (gives CC immunity -> Tank / Warrior)
	if
		sIdLower:find("hookah", 1, true)
		or tmplLower:find("hookah", 1, true)
		or sIdLower:find("drudanae", 1, true)
		or tmplLower:find("drudanae", 1, true)
	then
		return "Tank"
	end

	local it = SafeGetItemEntity(itemGuid)
	local dn = ""
	if it then
		pcall(function()
			if it.CustomDisplayName and it.CustomDisplayName ~= "" then
				dn = tostring(it.CustomDisplayName):lower()
			elseif it.DisplayName and it.DisplayName ~= "" then
				dn = tostring(it.DisplayName):lower()
			elseif it.RootTemplate and it.RootTemplate.DisplayName and Ext.L10N and Ext.L10N.GetTranslatedString then
				dn = tostring(Ext.L10N.GetTranslatedString(it.RootTemplate.DisplayName) or ""):lower()
			end
		end)
	end
	dn = GetMatchName(it, dn)

	-- 3. Raw dough or cold food (no attribute bonus) -> nil
	if sIdLower:find("dough", 1, true) or tmplLower:find("dough", 1, true) or dn:find("тесто", 1, true) then
		return nil
	end
	if sIdLower:find("cold", 1, true) or tmplLower:find("cold", 1, true) or dn:find("холодн", 1, true) then
		return nil
	end

	-- 3b. Static map generated from the game's food stats. This is more
	-- reliable than display names and works for localized item names.
	if AutoLoot.ItemRules and AutoLoot.ItemRules.GetFoodAttribute then
		local mapped = AutoLoot.ItemRules.GetFoodAttribute(sIdLower, tmplLower)
		if mapped then
			return mapped
		end
	end

	local statId = nil
	if it then
		pcall(function()
			if it.StatsId and it.StatsId ~= "" then
				statId = it.StatsId
			elseif it.Stats and it.Stats.Name and it.Stats.Name ~= "" then
				statId = it.Stats.Name
			elseif it.RootTemplate and it.RootTemplate.Stats and it.RootTemplate.Stats ~= "" then
				statId = it.RootTemplate.Stats
			end
		end)
	end
	if not statId and sIdLower ~= "" then
		statId = sIdLower
	end

	-- 4. Dynamic check via Ext.Stats
	if statId and statId ~= "" and Ext.Stats and Ext.Stats.Get then
		local stat = nil
		pcall(function()
			stat = Ext.Stats.Get(statId)
		end)
		if stat then
			-- Read the stat bonuses for any food/potion stat. Food entries are
			-- type "Potion" with using "_Food"; relying on ModifierType alone
			-- skipped many of them and left only the display-name fallback.
			local sStr, sFin, sInt, sWit, sCon, sMem = 0, 0, 0, 0, 0, 0
			pcall(function()
				sStr = tonumber(stat.Strength) or 0
			end)
			pcall(function()
				sFin = tonumber(stat.Finesse) or 0
			end)
			pcall(function()
				sInt = tonumber(stat.Intelligence) or 0
			end)
			pcall(function()
				sWit = tonumber(stat.Wits) or 0
			end)
			pcall(function()
				sCon = tonumber(stat.Constitution) or 0
			end)
			pcall(function()
				sMem = tonumber(stat.Memory) or 0
			end)

			-- If the stat explicitly contains only negative bonuses (raw meat:
			-- Constitution -1), do not fall through to the display-name map
			-- and pretend the food grants the opposite attribute.
			local sawAnyAttribute = (sStr ~= 0 or sFin ~= 0 or sInt ~= 0 or sWit ~= 0 or sCon ~= 0 or sMem ~= 0)

			if sWit > 0 and sWit >= sStr and sWit >= sFin and sWit >= sInt and sWit >= sCon and sWit >= sMem then
				return "Wits"
			end
			if sInt > 0 and sInt >= sStr and sInt >= sFin and sInt >= sWit and sInt >= sCon and sInt >= sMem then
				return "Intelligence"
			end
			if sStr > 0 and sStr >= sFin and sStr >= sInt and sStr >= sWit and sStr >= sCon and sStr >= sMem then
				return "Strength"
			end
			if sFin > 0 and sFin >= sStr and sFin >= sInt and sFin >= sWit and sFin >= sCon and sFin >= sMem then
				return "Finesse"
			end
			if sCon > 0 and sCon >= sStr and sCon >= sFin and sCon >= sInt and sCon >= sWit and sCon >= sMem then
				return "Constitution"
			end
			if sMem > 0 and sMem >= sStr and sMem >= sFin and sMem >= sInt and sMem >= sWit and sMem >= sCon then
				return "Memory"
			end
			if sawAnyAttribute then
				return nil
			end
		end
	end

	-- 5. Check Display Name (Russian & English)
	if dn ~= "" then
		if dn:find("кальян", 1, true) or dn:find("друден", 1, true) or dn:find("hookah", 1, true) then
			return "Tank"
		end

		-- Wits (+Восприятие): Морковь (+4), Тыквенная похлебка (+2), Лимон (+1), Лимонад (+1)
		if
			dn:find("морков", 1, true)
			or dn:find("carrot", 1, true)
			or dn:find("тыквенная похлеб", 1, true)
			or dn:find("тыквенная похлёб", 1, true)
			or dn:find("pumpkin soup", 1, true)
			or dn:find("pumpkin stew", 1, true)
			or dn:find("лимонад", 1, true)
			or dn:find("lemonade", 1, true)
			or (dn:find("лимон", 1, true) and not dn:find("лимонад", 1, true))
			or (dn:find("lemon", 1, true) and not dn:find("lemonade", 1, true))
		then
			return "Wits"
		end

		-- Intelligence (+Интеллект): Пирог с лососем, Пирог с рыбой, Бочонок меда, Рыба
		if
			dn:find("пирог с лосос", 1, true)
			or dn:find("salmon pie", 1, true)
			or dn:find("пирог с рыб", 1, true)
			or dn:find("fish pie", 1, true)
			or dn:find("бочонок мед", 1, true)
			or dn:find("бочонок мёд", 1, true)
			or dn:find("honey jar", 1, true)
			or dn:find("jar of honey", 1, true)
		then
			return "Intelligence"
		end

		-- Finesse (+Ловкость): Томатный суп, Эльфийская похлебка, Апельсиновый сок
		if
			dn:find("томатный суп", 1, true)
			or dn:find("tomato soup", 1, true)
			or dn:find("эльфийск", 1, true)
			or dn:find("elven stew", 1, true)
			or dn:find("elf stew", 1, true)
			or dn:find("апельсиновый сок", 1, true)
			or dn:find("orange juice", 1, true)
		then
			return "Finesse"
		end

		-- Constitution (+Телосложение): Картошка с сыром (+2), Вареный картофель, Сырный хлеб, Пицца, Луковица, Сыр, Картофель по-ривеллонски
		if
			dn:find("картошка с сыром", 1, true)
			or dn:find("картофель с сыром", 1, true)
			or dn:find("potato with cheese", 1, true)
			or dn:find("вареный картоф", 1, true)
			or dn:find("варёный картоф", 1, true)
			or dn:find("boiled potato", 1, true)
			or dn:find("сырный хлеб", 1, true)
			or dn:find("cheese bread", 1, true)
			or dn:find("пицца", 1, true)
			or dn:find("pizza", 1, true)
			or dn:find("луковиц", 1, true)
			or dn:find("репчатый лук", 1, true)
			or dn:find("onion", 1, true)
			or dn:find("по-ривеллонски", 1, true)
			or dn:find("rivellon", 1, true)
			or (dn:find("сыр", 1, true) and not dn:find("сырник", 1, true))
			or dn:find("cheese", 1, true)
		then
			return "Constitution"
		end

		-- Strength (+Сила): Мясная похлебка, Порченая похлебка, Ветчина, Хлеб, Ужин, Гномья похлебка, Картофельное пюре (+2), Каша, Картофельная каша (+2)
		if
			dn:find("мясная похлеб", 1, true)
			or dn:find("мясная похлёб", 1, true)
			or dn:find("meat stew", 1, true)
			or dn:find("порченая похлеб", 1, true)
			or dn:find("порченая похлёб", 1, true)
			or dn:find("tainted stew", 1, true)
			or dn:find("spoiled stew", 1, true)
			or dn:find("ветчин", 1, true)
			or dn:find("ham", 1, true)
			or dn:find("ужин", 1, true)
			or dn:find("dinner", 1, true)
			or dn:find("гномья похлеб", 1, true)
			or dn:find("гномья похлёб", 1, true)
			or dn:find("dwarven stew", 1, true)
			or dn:find("dwarf stew", 1, true)
			or (dn:find("картофельное пюре", 1, true) and not dn:find("холодное", 1, true))
			or dn:find("mashed potato", 1, true)
			or dn:find("картофельная каша", 1, true)
			or dn:find("potato porridge", 1, true)
			or dn:find("каша", 1, true)
			or dn:find("porridge", 1, true)
			or (dn:find("хлеб", 1, true) and not dn:find("сырный хлеб", 1, true))
			or dn:find("bread", 1, true)
		then
			return "Strength"
		end
	end

	-- 6. Template and StatsId string fallback
	-- Wits
	if
		sIdLower:find("carrot", 1, true)
		or tmplLower:find("carrot", 1, true)
		or sIdLower:find("pumpkin_soup", 1, true)
		or tmplLower:find("pumpkin_soup", 1, true)
		or sIdLower:find("lemonade", 1, true)
		or tmplLower:find("lemonade", 1, true)
		or sIdLower:find("food_lemon", 1, true)
		or tmplLower:find("food_lemon", 1, true)
	then
		return "Wits"
	end

	-- Intelligence
	if
		sIdLower:find("salmon_pie", 1, true)
		or tmplLower:find("salmon_pie", 1, true)
		or sIdLower:find("pie_salmon", 1, true)
		or tmplLower:find("pie_salmon", 1, true)
		or sIdLower:find("fish_pie", 1, true)
		or tmplLower:find("fish_pie", 1, true)
		or sIdLower:find("pie_fish", 1, true)
		or tmplLower:find("pie_fish", 1, true)
		or sIdLower:find("honey", 1, true)
		or tmplLower:find("honey", 1, true)
	then
		return "Intelligence"
	end

	-- Finesse
	if
		sIdLower:find("tomato_soup", 1, true)
		or tmplLower:find("tomato_soup", 1, true)
		or sIdLower:find("soup_tomato", 1, true)
		or tmplLower:find("soup_tomato", 1, true)
		or sIdLower:find("elf_stew", 1, true)
		or tmplLower:find("elf_stew", 1, true)
		or sIdLower:find("elven_stew", 1, true)
		or tmplLower:find("elven_stew", 1, true)
		or sIdLower:find("orange_juice", 1, true)
		or tmplLower:find("orange_juice", 1, true)
		or sIdLower:find("juice_orange", 1, true)
		or tmplLower:find("juice_orange", 1, true)
	then
		return "Finesse"
	end

	-- Constitution
	if
		sIdLower:find("potato_cheese", 1, true)
		or tmplLower:find("potato_cheese", 1, true)
		or sIdLower:find("cheese_potato", 1, true)
		or tmplLower:find("cheese_potato", 1, true)
		or sIdLower:find("boiled_potato", 1, true)
		or tmplLower:find("boiled_potato", 1, true)
		or sIdLower:find("cheese_bread", 1, true)
		or tmplLower:find("cheese_bread", 1, true)
		or sIdLower:find("pizza", 1, true)
		or tmplLower:find("pizza", 1, true)
		or sIdLower:find("onion", 1, true)
		or tmplLower:find("onion", 1, true)
		or sIdLower:find("rivellon", 1, true)
		or tmplLower:find("rivellon", 1, true)
		or sIdLower:find("food_cheese", 1, true)
		or tmplLower:find("food_cheese", 1, true)
	then
		return "Constitution"
	end

	-- Strength
	if
		sIdLower:find("meat_stew", 1, true)
		or tmplLower:find("meat_stew", 1, true)
		or sIdLower:find("tainted_stew", 1, true)
		or tmplLower:find("tainted_stew", 1, true)
		or sIdLower:find("ham", 1, true)
		or tmplLower:find("ham", 1, true)
		or sIdLower:find("dinner", 1, true)
		or tmplLower:find("dinner", 1, true)
		or sIdLower:find("dwarf_stew", 1, true)
		or tmplLower:find("dwarf_stew", 1, true)
		or sIdLower:find("mashed_potato", 1, true)
		or tmplLower:find("mashed_potato", 1, true)
		or sIdLower:find("porridge", 1, true)
		or tmplLower:find("porridge", 1, true)
		or sIdLower:find("food_bread", 1, true)
		or tmplLower:find("food_bread", 1, true)
	then
		return "Strength"
	end

	return nil
end

local function GetSkillbookRecipient(itemGuid, sIdLower, tmplLower, pickerGuid)
	sIdLower = tostring(sIdLower or ""):lower()
	tmplLower = tostring(tmplLower or ""):lower()

	local it = SafeGetItemEntity(itemGuid)
	local dn = ""
	if it then
		dn = tostring(it.CustomDisplayName or it.DisplayName or ""):lower()
		dn = GetMatchName(it, dn)
	end

	-- 1. Warfare / Warrior
	if
		sIdLower:find("warrior", 1, true)
		or tmplLower:find("warrior", 1, true)
		or sIdLower:find("warfare", 1, true)
		or tmplLower:find("warfare", 1, true)
		or dn:find("военное дело", 1, true)
		or dn:find("воин", 1, true)
	then
		local w = GetBestStrengthMember(pickerGuid)
		if w and w ~= "" and tostring(w):lower() ~= "s_player" then
			return w
		end
	end

	-- 2. Huntsman / Ranger
	if
		sIdLower:find("ranger", 1, true)
		or tmplLower:find("ranger", 1, true)
		or sIdLower:find("huntsman", 1, true)
		or tmplLower:find("huntsman", 1, true)
		or dn:find("мастерство охоты", 1, true)
		or dn:find("охот", 1, true)
		or dn:find("лучник", 1, true)
	then
		local a = GetBestArcher(pickerGuid)
		if a and a ~= "" and tostring(a):lower() ~= "s_player" then
			return a
		end
	end

	-- 3. Scoundrel / Rogue
	if
		sIdLower:find("rogue", 1, true)
		or tmplLower:find("rogue", 1, true)
		or sIdLower:find("scoundrel", 1, true)
		or tmplLower:find("scoundrel", 1, true)
		or dn:find("искусство убийства", 1, true)
		or dn:find("вор", 1, true)
		or dn:find("разбой", 1, true)
	then
		local r = GetBestRogue(pickerGuid)
		if r and r ~= "" and tostring(r):lower() ~= "s_player" then
			return r
		end
	end

	-- 4. Magic schools (Pyro, Hydro, Aero, Geo, Necro, Summoning)
	if
		sIdLower:find("fire", 1, true)
		or tmplLower:find("fire", 1, true)
		or sIdLower:find("pyro", 1, true)
		or tmplLower:find("pyro", 1, true)
		or sIdLower:find("water", 1, true)
		or tmplLower:find("water", 1, true)
		or sIdLower:find("hydro", 1, true)
		or tmplLower:find("hydro", 1, true)
		or sIdLower:find("air", 1, true)
		or tmplLower:find("air", 1, true)
		or sIdLower:find("aero", 1, true)
		or tmplLower:find("aero", 1, true)
		or sIdLower:find("earth", 1, true)
		or tmplLower:find("earth", 1, true)
		or sIdLower:find("geo", 1, true)
		or tmplLower:find("geo", 1, true)
		or sIdLower:find("necro", 1, true)
		or tmplLower:find("necro", 1, true)
		or sIdLower:find("summon", 1, true)
		or tmplLower:find("summon", 1, true)
		or dn:find("пирокинетика", 1, true)
		or dn:find("гидрософистика", 1, true)
		or dn:find("аэротека", 1, true)
		or dn:find("аэротургия", 1, true)
		or dn:find("геомантия", 1, true)
		or dn:find("некромантия", 1, true)
		or dn:find("призыв", 1, true)
	then
		local m = GetBestMage(pickerGuid)
		if m and m ~= "" and tostring(m):lower() ~= "s_player" then
			return m
		end
	end

	-- 5. Polymorph
	if
		sIdLower:find("polymorph", 1, true)
		or tmplLower:find("polymorph", 1, true)
		or dn:find("полиморф", 1, true)
		or dn:find("превращен", 1, true)
	then
		local p = GetBestPartyCandidate(pickerGuid, function(pg)
			local poly = GetCharAbility(pg, "Polymorph")
			local str = GetCharAttribute(pg, "Strength")
			return (poly * 30) + math.max(0, str - 10)
		end)
		if p and p ~= "" and tostring(p):lower() ~= "s_player" then
			return p
		end
		local w = GetBestStrengthMember(pickerGuid)
		if w and w ~= "" and tostring(w):lower() ~= "s_player" then
			return w
		end
	end

	return GetBestTreasurer(pickerGuid) or pickerGuid
end

local function IsCharacterUndead(charGuid)
	if not charGuid or charGuid == "" then
		return false
	end
	local isUndead = false
	-- Fane (Player_Fane) is undead through the "Zombie" talent and does not
	-- necessarily carry an UNDEAD/ZOMBIE tag. Tag-only detection treated him
	-- as living, so non-poisoned food stayed on him.
	if not isUndead then
		pcall(function()
			if Osi.CharacterHasTalent and Osi.CharacterHasTalent(charGuid, "Zombie") == 1 then
				isUndead = true
			end
		end)
	end
	if not isUndead then
		pcall(function()
			if
				Osi.IsTagged
				and (
					Osi.IsTagged(charGuid, "UNDEAD") == 1
					or Osi.IsTagged(charGuid, "Undead") == 1
					or Osi.IsTagged(charGuid, "ZOMBIE") == 1
				)
			then
				isUndead = true
			end
		end)
	end
	if not isUndead then
		pcall(function()
			local ch = SafeGetCharacterEntity(charGuid)
			if ch and ch.HasTag then
				if ch:HasTag("UNDEAD") or ch:HasTag("Undead") or ch:HasTag("ZOMBIE") or ch:HasTag("Zombie") then
					isUndead = true
				end
			end
		end)
	end
	return isUndead
end
_G.IsCharacterUndead = IsCharacterUndead
AutoLoot.IsCharacterUndead = IsCharacterUndead

local function GetLivingPartyMember(preferredPicker)
	local players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
		or (_G.GetCachedPlayers and _G.GetCachedPlayers())
		or AutoLoot.CachedPlayers
		or {}
	local livingCheck = AutoLoot.IsLivingCurrentPartyMember or _G.IsLivingCurrentPartyMember
	local function isLiving(g)
		if not g or g == "" or tostring(g):lower() == "s_player" then
			return false
		end
		if livingCheck and not livingCheck(g) then
			return false
		end
		return not IsCharacterUndead(g)
	end
	if isLiving(preferredPicker) then
		return preferredPicker
	end
	local leader = (AutoLoot.GetPartyLeaderGuid and AutoLoot.GetPartyLeaderGuid())
		or (_G.GetPartyLeaderGuid and _G.GetPartyLeaderGuid())
	if isLiving(leader) then
		return leader
	end
	for _, pg in ipairs(players) do
		if isLiving(pg) then
			return pg
		end
	end
	return preferredPicker
end
_G.GetLivingPartyMember = GetLivingPartyMember
AutoLoot.GetLivingPartyMember = GetLivingPartyMember

-- Strictly highest attribute among living party members. This is used for
-- food that grants an attribute bonus: the recipient is the character who
-- benefits most, not a role-scored "best mage/warrior" proxy.
local function GetHighestLivingAttributeMember(pickerGuid, attrName)
	if not attrName or attrName == "" then
		return GetLivingPartyMember(pickerGuid)
	end

	local party, seen = {}, {}
	local livingCheck = AutoLoot.IsLivingCurrentPartyMember or _G.IsLivingCurrentPartyMember
	local function add(g, strict)
		if not g or g == "" or tostring(g):lower() == "s_player" then
			return
		end
		local norm = NormalizeGuid(g) or g
		if strict and livingCheck and not livingCheck(norm) then
			return
		end
		if not seen[norm] then
			seen[norm] = true
			table.insert(party, norm)
		end
	end

	if GetPartyMembers then
		local ok, members = pcall(GetPartyMembers, pickerGuid)
		if ok and type(members) == "table" then
			for _, pg in ipairs(members) do
				add(pg)
			end
		end
	end
	local cached = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
		or (_G.GetCachedPlayers and _G.GetCachedPlayers())
		or AutoLoot.CachedPlayers
		or {}
	for _, pg in ipairs(cached) do
		add(pg, true)
	end
	add(pickerGuid, true)

	local normPicker = NormalizeGuid(pickerGuid) or pickerGuid
	local best, bestVal = nil, -1
	for _, pg in ipairs(party) do
		local isDead = false
		pcall(function()
			isDead = (Osi.CharacterIsDead(pg) == 1)
		end)
		if
			not isDead
			and not IsCharacterUndead(pg)
			and not (AutoLoot.CapacityBlocksForRouting and AutoLoot.CapacityBlocksForRouting(pg))
		then
			local val = GetCharAttribute(pg, attrName)
			if val > bestVal then
				bestVal = val
				best = pg
			elseif val == bestVal and bestVal >= 0 then
				-- Intelligence ties go to the strongest mage. This matters for
				-- fish and other INT food when every party member has INT 10.
				local function tieScore(g)
					if attrName == "Intelligence" then
						local magic = 0
						for _, school in ipairs({
							"FireSpecialist",
							"WaterSpecialist",
							"AirSpecialist",
							"EarthSpecialist",
							"Necromancy",
							"Summoning",
						}) do
							magic = magic + (GetCharAbility(g, school) or 0)
						end
						magic = magic + (GetCharAbility(g, "Wand") or 0)
						return (magic * 1000)
							+ ((GetCharAbility(g, "Luck") or 0) * 10)
							+ (GetCharAttribute(g, "Wits") or 0)
					end
					return ((GetCharAbility(g, "Luck") or 0) * 100) + (GetCharAttribute(g, "Wits") or 0)
				end
				local bestTie = best and tieScore(best) or -1
				local pgTie = tieScore(pg)
				if pgTie > bestTie or (pgTie == bestTie and pg == normPicker) then
					best = pg
				end
			end
		end
	end

	return best or GetLivingPartyMember(pickerGuid)
end
_G.GetHighestLivingAttributeMember = GetHighestLivingAttributeMember
AutoLoot.GetHighestLivingAttributeMember = GetHighestLivingAttributeMember

-- Belts, rings and amulets are accessories, not armor. They are routed by the
-- stat bonuses they carry (see GetBestAccessoryMember below).
local function IsAccessoryForRouting(itemGuid, cat, sIdLower, tmplLower)
	cat = tostring(cat or ""):lower()
	local text = tostring(sIdLower or "") .. " " .. tostring(tmplLower or "")
	if cat == "ringsandamulets" or cat == "beltsandamulets" or cat == "accessories" then
		return true
	end

	-- Token match, not substring: "ring" must not match "string".
	local function hasToken(word)
		return text == word or text:sub(1, #word) == word or text:find("_" .. word, 1, true) ~= nil
	end

	if cat == "bootsandbelts" and (hasToken("belt") or text:find("пояс", 1, true)) then
		return true
	end
	if
		hasToken("belt")
		or hasToken("ring")
		or hasToken("amulet")
		or hasToken("necklace")
		or hasToken("bracelet")
		or hasToken("earring")
	then
		return true
	end
	return false
end
_G.IsAccessoryForRouting = IsAccessoryForRouting
AutoLoot.IsAccessoryForRouting = IsAccessoryForRouting

-- Smart accessory routing -----------------------------------------------------
-- A ring/amulet/belt bonus is read from the item's stat entry. Script Extender
-- exposes item stats either on the runtime `it.Stats` proxy or through
-- `Ext.Stats.Get(StatsId)`; generated (random-loot) items are covered because
-- their StatsId points at the generated stat entry. Field names and the list
-- of routed stats live in ItemRules.ACCESSORY_STAT_FIELDS.
local accessoryBonusCache = {}

local function ReadAccessoryBonusField(source, field)
	if not source then
		return nil
	end
	local value = nil
	pcall(function()
		value = source[field]
	end)
	local amount = tonumber(value)
	if amount and amount > 0 then
		return amount
	end
	return nil
end

local function FormatAccessoryBonuses(bonuses)
	local parts = {}
	for _, bonus in ipairs(bonuses or {}) do
		parts[#parts + 1] = string.format("+%d %s", bonus.amount, bonus.stat)
	end
	if #parts == 0 then
		return ""
	end
	return " [" .. table.concat(parts, ", ") .. "]"
end

local function GetAccessoryItemStats(itemGuid, fallbackStatsId)
	local item, statsId = nil, nil
	pcall(function()
		item = (_G.SafeGetItemEntity and _G.SafeGetItemEntity(itemGuid))
			or (AutoLoot.SafeGetItemEntity and AutoLoot.SafeGetItemEntity(itemGuid))
	end)
	if item then
		pcall(function()
			if item.StatsId and item.StatsId ~= "" then
				statsId = item.StatsId
			elseif item.Stats and item.Stats.Name and item.Stats.Name ~= "" then
				statsId = item.Stats.Name
			elseif item.RootTemplate and item.RootTemplate.Stats and item.RootTemplate.Stats ~= "" then
				statsId = item.RootTemplate.Stats
			end
		end)
	end
	if not statsId or statsId == "" then
		statsId = fallbackStatsId
	end
	return item, statsId
end

local function GetAccessoryBonuses(itemGuid, fallbackStatsId)
	local rules = AutoLoot.ItemRules
	if not rules or not rules.ACCESSORY_STAT_FIELDS then
		return nil
	end

	local item, statsId = GetAccessoryItemStats(itemGuid, fallbackStatsId)
	local cacheKey = tostring(statsId or ""):lower()
	if cacheKey == "" then
		return nil
	end
	if accessoryBonusCache[cacheKey] ~= nil then
		return accessoryBonusCache[cacheKey] or nil
	end

	local sources = {}
	if item and item.Stats then
		sources[#sources + 1] = item.Stats
	end
	if statsId and statsId ~= "" and Ext.Stats and Ext.Stats.Get then
		local stat = nil
		pcall(function()
			stat = Ext.Stats.Get(statsId)
		end)
		if stat then
			sources[#sources + 1] = stat
		end
	end

	local bonuses = {}
	for _, def in ipairs(rules.ACCESSORY_STAT_FIELDS) do
		local amount = nil
		for _, source in ipairs(sources) do
			amount = ReadAccessoryBonusField(source, def.field) or amount
		end
		if amount then
			bonuses[#bonuses + 1] = { stat = def.stat, kind = def.kind, amount = amount }
		end
	end

	-- Cache nil ("no relevant bonus") as false so the item is not re-probed.
	accessoryBonusCache[cacheKey] = (#bonuses > 0) and bonuses or false
	return accessoryBonusCache[cacheKey] or nil
end

-- Same union rule as GetBestPartyCandidate: GetPartyMembers() plus the raw
-- player cache, deduplicated by normalized GUID, dead members dropped.
local function GetAccessoryCandidates(pickerGuid)
	local list, seen = {}, {}
	local function add(pg)
		if not pg or pg == "" or tostring(pg):lower() == "s_player" then
			return
		end
		local norm = NormalizeGuid(pg) or pg
		if not seen[norm] then
			seen[norm] = true
			list[#list + 1] = norm
		end
	end

	if GetPartyMembers then
		local ok, members = pcall(GetPartyMembers, pickerGuid)
		if ok and members then
			for _, pg in ipairs(members) do
				add(pg)
			end
		end
	end
	local cached = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
		or (_G.GetCachedPlayers and _G.GetCachedPlayers())
		or AutoLoot.CachedPlayers
		or {}
	for _, pg in ipairs(cached) do
		add(pg)
	end
	add(pickerGuid)

	local strictCurrent = AutoLoot.WorldReady == true
	local livingCheck = AutoLoot.IsLivingCurrentPartyMember or _G.IsLivingCurrentPartyMember
	local alive = {}
	for _, pg in ipairs(list) do
		if strictCurrent and livingCheck then
			if livingCheck(pg) then
				alive[#alive + 1] = pg
			end
		else
			local isDead = false
			pcall(function()
				isDead = (Osi.CharacterIsDead(pg) == 1)
			end)
			if not isDead then
				alive[#alive + 1] = pg
			end
		end
	end
	return alive
end

-- Returns (targetGuid, bonusText). targetGuid is nil when the item carries no
-- routed bonus or nobody has a positive fit, in which case the caller keeps
-- the picker. Ties keep the picker on purpose (same rule as other routers).
local function GetBestAccessoryMember(itemGuid, pickerGuid, fallbackStatsId)
	local bonuses = GetAccessoryBonuses(itemGuid, fallbackStatsId)
	if not bonuses then
		return nil, ""
	end

	local bonusText = FormatAccessoryBonuses(bonuses)
	local candidates = GetAccessoryCandidates(pickerGuid)
	if #candidates == 0 then
		return nil, bonusText
	end

	local values, maxima = {}, {}
	for _, pg in ipairs(candidates) do
		local row = {}
		for _, bonus in ipairs(bonuses) do
			local value = 0
			if bonus.kind == "ability" then
				value = GetCharAbility(pg, bonus.stat)
			else
				value = GetCharAttribute(pg, bonus.stat)
			end
			row[bonus.stat] = value
			if not maxima[bonus.stat] or value > maxima[bonus.stat] then
				maxima[bonus.stat] = value
			end
		end
		values[pg] = row
	end

	local scoring = AutoLoot.PartyScoring
	local normPicker = NormalizeGuid(pickerGuid) or pickerGuid
	local best, bestScore = nil, 0
	for _, pg in ipairs(candidates) do
		local score = 0
		if scoring and scoring.ScoreAccessory then
			score = scoring.ScoreAccessory(bonuses, values[pg], maxima)
		end
		if score > 0 and AutoLoot.CapacityBlocksForRouting and AutoLoot.CapacityBlocksForRouting(pg) then
			score = 0
		end
		if score > bestScore + 0.000001 then
			best, bestScore = pg, score
		elseif math.abs(score - bestScore) <= 0.000001 and pg == normPicker then
			best = pg
		end
	end

	if not best or bestScore <= 0 then
		return nil, bonusText
	end
	return best, bonusText
end
_G.GetBestAccessoryMember = GetBestAccessoryMember
AutoLoot.GetBestAccessoryMember = GetBestAccessoryMember

-- Grenades are routed only by the throwing talents: Ambidextrous (20),
-- Slingshot (15), Far Out Man (10). Attributes, lore abilities and equipment
-- are intentionally ignored - the user's rule is "nothing else counts".
local GRENADE_TALENT_ALIASES = {
	ambidextrous = { "Ambidextrous", "Ambidexterity" },
	slingshot = { "Slingshot" },
	faroutman = { "FarOutMan", "Far Out Man" },
}

local function CharacterHasTalentSafe(charGuid, talentName)
	if not charGuid or charGuid == "" or not talentName then
		return false
	end
	local variants = { charGuid }
	local up = tostring(charGuid):upper()
	if up ~= charGuid then
		variants[#variants + 1] = up
	end
	for _, g in ipairs(variants) do
		local ok, v = pcall(function()
			if Osi.CharacterHasTalent then
				return Osi.CharacterHasTalent(g, talentName)
			end
			return 0
		end)
		if ok and (v == 1 or v == true) then
			return true
		end
	end
	local ent = SafeGetCharacterEntity(charGuid)
	if ent then
		local ok, v = pcall(function()
			if ent.HasTalent then
				return ent:HasTalent(talentName)
			end
			if ent.Talents and type(ent.Talents) == "table" then
				for _, name in pairs(ent.Talents) do
					if tostring(name) == talentName then
						return true
					end
				end
			end
			return false
		end)
		if ok and v then
			return true
		end
	end
	return false
end

local function GetGrenadeTalentFlags(charGuid)
	local flags = {}
	for key, aliases in pairs(GRENADE_TALENT_ALIASES) do
		flags[key] = false
		for _, name in ipairs(aliases) do
			if CharacterHasTalentSafe(charGuid, name) then
				flags[key] = true
				break
			end
		end
	end
	return flags
end

local function IsGrenadeItem(itemGuid, cat, sIdLower, tmplLower)
	sIdLower = tostring(sIdLower or ""):lower()
	tmplLower = tostring(tmplLower or ""):lower()
	local category = tostring(cat or ""):lower()
	if category:find("grenade", 1, true) then
		return true
	end
	if sIdLower:find("grenade", 1, true) or tmplLower:find("grenade", 1, true) then
		return true
	end
	local it = SafeGetItemEntity(itemGuid)
	if it then
		local ok, oc = pcall(function()
			return tostring(it.Stats and it.Stats.ObjectCategory or "")
		end)
		if ok and oc:lower():find("grenade", 1, true) then
			return true
		end
	end
	return false
end

local function GetBestGrenadeMember(pickerGuid)
	local candidates = GetAccessoryCandidates(pickerGuid)
	if #candidates == 0 then
		return nil, ""
	end
	local scoring = AutoLoot.PartyScoring
	if not (scoring and scoring.ScoreGrenade) then
		return nil, ""
	end

	local normPicker = NormalizeGuid(pickerGuid) or pickerGuid
	local best, bestScore, bestText = nil, 0, ""
	local pickerScore, pickerText = 0, ""
	for _, pg in ipairs(candidates) do
		local score, text = scoring.ScoreGrenade(GetGrenadeTalentFlags(pg))
		if score > 0 and AutoLoot.CapacityBlocksForRouting and AutoLoot.CapacityBlocksForRouting(pg) then
			score, text = 0, ""
		end
		if pg == normPicker then
			pickerScore, pickerText = score, text
		end
		if score > bestScore + 0.000001 then
			best, bestScore, bestText = pg, score, text
		end
	end

	-- The picker keeps the item on a tie.
	if pickerScore > 0 and pickerScore >= bestScore then
		return normPicker, pickerText
	end
	if not best or bestScore <= 0 then
		return nil, ""
	end
	return best, bestText
end
_G.GetBestGrenadeMember = GetBestGrenadeMember
AutoLoot.GetBestGrenadeMember = GetBestGrenadeMember
_G.IsGrenadeItem = IsGrenadeItem
AutoLoot.IsGrenadeItem = IsGrenadeItem

-- Neutral food (no attribute bonus) is rotated across living party members.
-- This avoids dumping every pepper/tomato/pumpkin on the first living member
-- when the picker is undead.
local NeutralFoodIndex = 0
local function GetBalancedLivingFoodRecipient(pickerGuid)
	local party, seen = {}, {}
	local livingCheck = AutoLoot.IsLivingCurrentPartyMember or _G.IsLivingCurrentPartyMember
	local function add(g, strict)
		if not g or g == "" or tostring(g):lower() == "s_player" then
			return
		end
		local norm = NormalizeGuid(g) or g
		if strict and livingCheck and not livingCheck(norm) then
			return
		end
		if not seen[norm] then
			seen[norm] = true
			table.insert(party, norm)
		end
	end

	if GetPartyMembers then
		local ok, members = pcall(GetPartyMembers, pickerGuid)
		if ok and type(members) == "table" then
			for _, pg in ipairs(members) do
				add(pg)
			end
		end
	end
	local cached = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
		or (_G.GetCachedPlayers and _G.GetCachedPlayers())
		or AutoLoot.CachedPlayers
		or {}
	for _, pg in ipairs(cached) do
		add(pg, true)
	end
	add(pickerGuid, true)

	local living = {}
	for _, pg in ipairs(party) do
		local isDead = false
		pcall(function()
			isDead = (Osi.CharacterIsDead(pg) == 1)
		end)
		if not isDead and not IsCharacterUndead(pg) then
			table.insert(living, pg)
		end
	end

	if #living == 0 then
		return GetLivingPartyMember(pickerGuid)
	end
	NeutralFoodIndex = NeutralFoodIndex + 1
	return living[((NeutralFoodIndex - 1) % #living) + 1]
end
_G.GetBalancedLivingFoodRecipient = GetBalancedLivingFoodRecipient
AutoLoot.GetBalancedLivingFoodRecipient = GetBalancedLivingFoodRecipient

local function GetUndeadPartyMember(preferredPicker)
	local players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
		or (_G.GetCachedPlayers and _G.GetCachedPlayers())
		or AutoLoot.CachedPlayers
		or {}
	local livingCheck = AutoLoot.IsLivingCurrentPartyMember or _G.IsLivingCurrentPartyMember
	if livingCheck and preferredPicker and livingCheck(preferredPicker) and IsCharacterUndead(preferredPicker) then
		return preferredPicker
	end
	local undeadMembers = {}
	for _, pg in ipairs(players) do
		if
			pg
			and pg ~= ""
			and tostring(pg):lower() ~= "s_player"
			and (not livingCheck or livingCheck(pg))
			and IsCharacterUndead(pg)
		then
			table.insert(undeadMembers, pg)
		end
	end
	if #undeadMembers > 0 then
		AutoLoot.PoisonFoodIndex = ((AutoLoot.PoisonFoodIndex or 0) % #undeadMembers) + 1
		return undeadMembers[AutoLoot.PoisonFoodIndex]
	end
	return preferredPicker
end
_G.GetUndeadPartyMember = GetUndeadPartyMember
AutoLoot.GetUndeadPartyMember = GetUndeadPartyMember

local function GetPotionRecipient(itemGuid, sIdLower, tmplLower, pickerGuid)
	sIdLower = tostring(sIdLower or ""):lower()
	tmplLower = tostring(tmplLower or ""):lower()

	local players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
		or (_G.GetCachedPlayers and _G.GetCachedPlayers())
		or AutoLoot.CachedPlayers
		or {}
	local livingCheck = AutoLoot.IsLivingCurrentPartyMember or _G.IsLivingCurrentPartyMember

	-- 1. Poison potions -> ONLY to Undead members of the party!
	-- USER DIRECTIVE: яд отправляется только нежити в отряде.
	local isPoison = sIdLower:find("poison", 1, true)
		or tmplLower:find("poison", 1, true)
		or sIdLower:find("toxic", 1, true)
		or tmplLower:find("toxic", 1, true)
		or sIdLower:find("potion_poison", 1, true)
		or tmplLower:find("potion_poison", 1, true)

	if isPoison then
		local undeadMembers = {}
		for _, pg in ipairs(players) do
			if
				pg
				and pg ~= ""
				and tostring(pg):lower() ~= "s_player"
				and (not livingCheck or livingCheck(pg))
				and IsCharacterUndead(pg)
			then
				table.insert(undeadMembers, pg)
			end
		end
		if #undeadMembers > 0 then
			AutoLoot.PoisonPotionIndex = ((AutoLoot.PoisonPotionIndex or 0) % #undeadMembers) + 1
			return undeadMembers[AutoLoot.PoisonPotionIndex]
		end
		-- If no undead in the party, keep on picker (NEVER route poison to living characters as healing!)
		return pickerGuid
	end

	-- 2. Health / Healing / Vitality potions -> distributed round-robin to LIVING members of the party!
	-- USER DIRECTIVE: зелья здоровья распределяются по отряду живых, по очереди.
	local isHealth = sIdLower:find("healing", 1, true)
		or tmplLower:find("healing", 1, true)
		or sIdLower:find("vitality", 1, true)
		or tmplLower:find("vitality", 1, true)
		or sIdLower:find("potion_health", 1, true)
		or tmplLower:find("potion_health", 1, true)
		or sIdLower:find("potion_heal", 1, true)
		or tmplLower:find("potion_heal", 1, true)
		or (sIdLower:find("health", 1, true) and not isPoison)

	if isHealth then
		local livingMembers = {}
		for _, pg in ipairs(players) do
			if
				pg
				and pg ~= ""
				and tostring(pg):lower() ~= "s_player"
				and (not livingCheck or livingCheck(pg))
				and not IsCharacterUndead(pg)
			then
				table.insert(livingMembers, pg)
			end
		end
		if #livingMembers > 0 then
			AutoLoot.HealthPotionIndex = ((AutoLoot.HealthPotionIndex or 0) % #livingMembers) + 1
			return livingMembers[AutoLoot.HealthPotionIndex]
		end
		return pickerGuid
	end

	-- 3. Magic armor, Intelligence, Mana, Resistance, Magic potions -> Mage
	if
		sIdLower:find("magicarmor", 1, true)
		or tmplLower:find("magicarmor", 1, true)
		or sIdLower:find("magic_armor", 1, true)
		or tmplLower:find("magic_armor", 1, true)
		or sIdLower:find("intel", 1, true)
		or tmplLower:find("intel", 1, true)
		or sIdLower:find("resist", 1, true)
		or tmplLower:find("resist", 1, true)
		or sIdLower:find("potion_magic", 1, true)
		or tmplLower:find("potion_magic", 1, true)
	then
		local m = GetBestMage(pickerGuid)
		if m and m ~= "" and tostring(m):lower() ~= "s_player" then
			return m
		end
	end

	-- 4. Invisibility, Speed, Evasion, Finesse -> Rogue or Archer
	if
		sIdLower:find("invis", 1, true)
		or tmplLower:find("invis", 1, true)
		or sIdLower:find("speed", 1, true)
		or tmplLower:find("speed", 1, true)
		or sIdLower:find("evasion", 1, true)
		or tmplLower:find("evasion", 1, true)
		or sIdLower:find("finesse", 1, true)
		or tmplLower:find("finesse", 1, true)
	then
		local r = GetBestRogue(pickerGuid) or GetBestArcher(pickerGuid)
		if r and r ~= "" and tostring(r):lower() ~= "s_player" then
			return r
		end
	end

	-- 5. Physical armor, Stoneskin, Strength, Giant -> Tank / Warrior
	local tank = GetBestShieldMember(pickerGuid) or GetBestStrengthMember(pickerGuid)
	if tank and tank ~= "" and tostring(tank):lower() ~= "s_player" then
		return tank
	end

	return pickerGuid
end

local function CharLabel(g)
	if not g or g == "" then
		return "?"
	end
	local ch = SafeGetCharacterEntity and SafeGetCharacterEntity(g)
	local n = ch and (ch.CustomDisplayName or ch.DisplayName)
	if n and n ~= "" then
		return tostring(n)
	end
	return Short(g)
end

-- Some unique armour pieces are clearly authored for one companion (for
-- example ARM_UNIQUE_BeastBicorne). Generic armour-attribute routing sent the
-- Beast helmet to the highest-Intelligence mage, so owner-name matching wins
-- before the generic category router.
local UNIQUE_OWNER_ALIASES = {
	-- Lua 5.1 string.lower() does not lowercase Cyrillic. Keep both the
	-- lowercase and the capitalized UI spelling, otherwise "Зверь" never
	-- matches "зверь" and unique gear is routed by generic armour rules.
	{ names = { "beast", "зверь", "Зверь" }, itemTokens = { "beast", "bicorne" } },
	{ names = { "fane", "фейн", "Фейн" }, itemTokens = { "fane", "фейн" } },
	{
		names = { "sebille", "sebilla", "себилл", "Себилл" },
		itemTokens = { "sebille", "sebilla", "себилл" },
	},
	{ names = { "ifan", "ифан", "Ифан" }, itemTokens = { "ifan", "ифан" } },
	{
		names = {
			"red prince",
			"red_prince",
			"redprince",
			"красный принц",
			"красный_принц",
			"Красный принц",
			"Красный_принц",
			"Красный Принц",
		},
		itemTokens = { "red_prince", "redprince", "красный принц", "красный_принц" },
	},
	{ names = { "lohse", "лоусе", "Лоусе" }, itemTokens = { "lohse", "лоусе" } },
}

local function GetUniqueOwnerRecipient(itemGuid, pickerGuid, sIdLower, tmplLower)
	local text = tostring(sIdLower or ""):lower() .. " " .. tostring(tmplLower or ""):lower()
	local ownerGroup = nil
	for _, group in ipairs(UNIQUE_OWNER_ALIASES) do
		for _, token in ipairs(group.itemTokens) do
			if text:find(token, 1, true) then
				ownerGroup = group
				break
			end
		end
		if ownerGroup then
			break
		end
	end
	if not ownerGroup then
		return nil
	end

	local party = nil
	if GetPartyMembers then
		pcall(function()
			party = GetPartyMembers(pickerGuid)
		end)
	end
	if not party or #party == 0 then
		party = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
			or (_G.GetCachedPlayers and _G.GetCachedPlayers())
			or AutoLoot.CachedPlayers
			or {}
	end

	local livingCheck = AutoLoot.IsLivingCurrentPartyMember or _G.IsLivingCurrentPartyMember
	for _, pg in ipairs(party) do
		if not livingCheck or livingCheck(pg) then
			local label = tostring(CharLabel(pg) or ""):lower()
			for _, name in ipairs(ownerGroup.names) do
				if label:find(name, 1, true) then
					return NormalizeGuid(pg) or pg
				end
			end
		end
	end
	return nil
end
AutoLoot.GetUniqueOwnerRecipient = GetUniqueOwnerRecipient

local function LogPartyRoutingStats(pickerGuid)
	if not CONFIG then
		return
	end
	if AutoLoot.RoutingStatsLogged then
		return
	end
	AutoLoot.RoutingStatsLogged = true
	local party = nil
	if GetPartyMembers then
		pcall(function()
			party = GetPartyMembers(pickerGuid)
		end)
	end
	if not party or #party == 0 then
		party = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
			or (_G.GetCachedPlayers and _G.GetCachedPlayers())
			or AutoLoot.CachedPlayers
			or {}
	end
	Log("[AutoLoot][ROUTE-STATS] Party routing stats:", true)
	for _, pg in ipairs(party) do
		Log(
			string.format(
				"[AutoLoot][ROUTE-STATS] %s (%s) | Str=%d Fin=%d Int=%d Luck=%d War=%d Hunt=%d Ranged=%d Scn=%d Sum=%d Fire=%d Water=%d Air=%d Earth=%d Necro=%d Wand=%d Poly=%d",
				CharLabel(pg),
				Short(pg),
				GetCharAttribute(pg, "Strength"),
				GetCharAttribute(pg, "Finesse"),
				GetCharAttribute(pg, "Intelligence"),
				GetCharAbility(pg, "Luck"),
				GetCharAbility(pg, "WarriorLore"),
				GetCharAbility(pg, "RangerLore"),
				GetCharAbility(pg, "Ranged"),
				GetCharAbility(pg, "RogueLore"),
				GetCharAbility(pg, "Summoning"),
				GetCharAbility(pg, "FireSpecialist"),
				GetCharAbility(pg, "WaterSpecialist"),
				GetCharAbility(pg, "AirSpecialist"),
				GetCharAbility(pg, "EarthSpecialist"),
				GetCharAbility(pg, "Necromancy"),
				GetCharAbility(pg, "Wand"),
				GetCharAbility(pg, "Polymorph")
			),
			true
		)
	end
end

local function FindBestPartyMemberForItem(itemGuid, pickerGuid, cat, sIdLower, tmplLower, cfg)
	local players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
		or (_G.GetCachedPlayers and _G.GetCachedPlayers())
		or AutoLoot.CachedPlayers
		or {}
	local effectivePicker = (
		pickerGuid
		and pickerGuid ~= ""
		and tostring(pickerGuid):lower() ~= "s_player"
		and pickerGuid
	)
		or (AutoLoot.GetPartyLeaderGuid and AutoLoot.GetPartyLeaderGuid())
		or (_G.GetPartyLeaderGuid and _G.GetPartyLeaderGuid())
		or (players and players[1])
	pickerGuid = effectivePicker or pickerGuid

	if not cfg or cfg.SMART_PARTY_DISTRIBUTION == false then
		return effectivePicker or pickerGuid
	end

	-- Crafting ingredients are materials: keep them on the picker even when
	-- the picker is undead. Archer components were excluded from the predicate
	-- and are handled by the arrow branch below; prepared meals keep food
	-- attribute routing.
	if
		AutoLoot.ItemRules
		and AutoLoot.ItemRules.IsRawFoodIngredient
		and AutoLoot.ItemRules.IsRawFoodIngredient(sIdLower, tmplLower)
	then
		return effectivePicker or pickerGuid
	end

	if IsAccessoryForRouting and IsAccessoryForRouting(itemGuid, cat, sIdLower, tmplLower) then
		local holder = effectivePicker or pickerGuid
		if not (cfg and cfg.SMART_ACCESSORY_ROUTING == false) and GetBestAccessoryMember then
			local best = GetBestAccessoryMember(itemGuid, holder, sIdLower)
			if best and best ~= "" then
				return best
			end
		end
		return holder
	end

	-- USER DIRECTIVE: все свитки лучше передавать магу при их подборе
	if
		cat == "scrolls"
		or (IsScrollItem and IsScrollItem(itemGuid, sIdLower, tmplLower))
		or sIdLower:find("scroll", 1, true)
		or tmplLower:find("scroll", 1, true)
		or sIdLower:find("scrl", 1, true)
		or tmplLower:find("scrl", 1, true)
	then
		LogPartyRoutingStats(pickerGuid)
		local mage = GetBestMage(pickerGuid)
		if CONFIG and CONFIG.DEBUG then
			Log(
				string.format(
					"[AutoLoot][ROUTE] Scroll %s (cat=%s) -> %s (picker: %s)",
					Short(itemGuid),
					tostring(cat),
					CharLabel(mage),
					CharLabel(pickerGuid)
				),
				true
			)
		end
		if mage and mage ~= "" and tostring(mage):lower() ~= "s_player" then
			return mage
		end
		return effectivePicker or pickerGuid
	end

	-- 0. Arrow crafting components (arrowheads, shafts, antlers, sinew, bowstrings) & arrows -> Archer
	-- IMPORTANT: this must be checked BEFORE the generic materials branch below.
	-- Antlers/sinew/arrowheads are classified as "materials" by DetermineItemCategory,
	-- so the old order sent them back to the picker instead of the archer.
	if IsArrowCraftingComponent(itemGuid, sIdLower, tmplLower) or cat == "arrows" then
		LogPartyRoutingStats(pickerGuid)
		local archer = GetBestArcher(pickerGuid)
		if CONFIG and CONFIG.DEBUG then
			Log(
				string.format(
					"[AutoLoot][ROUTE] Arrow/component %s (cat=%s) -> %s (picker: %s)",
					Short(itemGuid),
					tostring(cat),
					CharLabel(archer),
					CharLabel(pickerGuid)
				),
				true
			)
		end
		if archer and archer ~= "" and tostring(archer):lower() ~= "s_player" then
			return archer
		end
		return effectivePicker or pickerGuid
	end

	-- 0a. Identifying / Magnifying Glass -> Character with highest Loremaster (stays on picker if no Loremaster)
	if IsIdentifyingGlass(itemGuid, sIdLower, tmplLower) or cat == "identifyingglass" then
		return GetBestLoremasterMember(pickerGuid) or effectivePicker or pickerGuid
	end

	-- 0b. Food with a positive attribute bonus is handled before materials:
	-- raw fish and some ingredients are categorized as materials but still
	-- grant an attribute and must go to the living member with the highest one.
	local earlyFoodAttr = GetFoodTargetAttribute(itemGuid, cat, sIdLower, tmplLower)
	if
		earlyFoodAttr
		and earlyFoodAttr ~= "Lucky"
		and earlyFoodAttr ~= "Tank"
		and ((cat == "food") or (IsFoodOrDrink and IsFoodOrDrink(itemGuid, sIdLower, tmplLower)))
	then
		local foodTarget = GetHighestLivingAttributeMember(pickerGuid, earlyFoodAttr)
		if foodTarget and foodTarget ~= "" and tostring(foodTarget):lower() ~= "s_player" then
			return foodTarget
		end
	end

	-- 0c. USER DIRECTIVE: Ингредиенты для крафта ВСЕГДА остаются у того, кто их подобрал!
	-- This branch is intentionally after the arrow-component branch: arrow components
	-- are materials too, but they must go to the archer.
	if
		cat == "materials"
		or cat == "ingredients"
		or (IsCraftingMaterial and IsCraftingMaterial(itemGuid, sIdLower, tmplLower))
	then
		return effectivePicker or pickerGuid
	end

	-- 1. Body parts (severed heads, limbs, torsos, giblets, flesh) -> Elf (50/50 if multiple elves)
	if IsBodyPartItem(itemGuid, sIdLower, tmplLower) then
		local elf = GetBestElf(pickerGuid)
		if elf and elf ~= "" and tostring(elf):lower() ~= "s_player" then
			return elf
		end
	end

	-- 2. Alcohol (Beer, Wine, Ambrosia, etc.) -> Character with highest Lucky Charm (TreasureHunter)
	-- USER DIRECTIVE: Любая еда и напитки, кроме отравленной не должна попадать в инвентарь персонажа нежити!
	if IsAlcoholItem(itemGuid, sIdLower, tmplLower) then
		local isPoisoned = (IsPoisonedFoodOrDrink and IsPoisonedFoodOrDrink(itemGuid, sIdLower, tmplLower))
		if isPoisoned then
			return GetUndeadPartyMember(pickerGuid)
		else
			local luckyChar = GetBestLuckyMember(pickerGuid)
			if
				luckyChar
				and luckyChar ~= ""
				and tostring(luckyChar):lower() ~= "s_player"
				and not IsCharacterUndead(luckyChar)
			then
				return luckyChar
			end
			return GetLivingPartyMember(pickerGuid)
		end
	end

	-- 3. ALL FISH -> Party Mage (GetBestMage)
	if IsFishItem(itemGuid, sIdLower, tmplLower) then
		local mage = GetBestMage(pickerGuid)
		if mage and mage ~= "" and tostring(mage):lower() ~= "s_player" then
			return mage
		end
	end

	-- 4. Food & Drinks stat-based routing (Salmon Pie, Stew, Carrot, Potato with Cheese, Lemonade, etc.)
	local foodAttr = GetFoodTargetAttribute(itemGuid, cat, sIdLower, tmplLower)
	if foodAttr then
		local targetChar = nil
		if foodAttr == "Lucky" then
			targetChar = GetBestLuckyMember(pickerGuid)
		elseif foodAttr == "Tank" then
			targetChar = GetBestConstitutionMember(pickerGuid)
		else
			-- Strictly highest corresponding attribute, not a role score.
			targetChar = GetHighestLivingAttributeMember(pickerGuid, foodAttr)
		end
		if targetChar and targetChar ~= "" and tostring(targetChar):lower() ~= "s_player" then
			-- USER DIRECTIVE: Не-отравленная еда не должна попадать нежити!
			local isPoisoned = (IsPoisonedFoodOrDrink and IsPoisonedFoodOrDrink(itemGuid, sIdLower, tmplLower))
			if isPoisoned then
				return GetUndeadPartyMember(targetChar)
			elseif not IsCharacterUndead(targetChar) then
				return targetChar
			else
				return GetLivingPartyMember(pickerGuid)
			end
		end
	end

	-- 4b. General Food & Drink routing:
	-- USER DIRECTIVE: Любая еда и напитки, кроме отравленной не должна попадать в инвентарь персонажа нежити!
	local isFoodOrDrink = (cat == "food") or (IsFoodOrDrink and IsFoodOrDrink(itemGuid, sIdLower, tmplLower))
	if isFoodOrDrink then
		local isPoisoned = (IsPoisonedFoodOrDrink and IsPoisonedFoodOrDrink(itemGuid, sIdLower, tmplLower))
		if isPoisoned then
			return GetUndeadPartyMember(pickerGuid)
		else
			return GetLivingPartyMember(pickerGuid)
		end
	end

	-- 5. Skillbooks -> Route to matching school specialist (warrior, archer, rogue, mage)
	if IsSkillbook(itemGuid, sIdLower, tmplLower) or cat == "skillbooks" then
		local bookRecip = GetSkillbookRecipient(itemGuid, sIdLower, tmplLower, pickerGuid)
		if bookRecip and bookRecip ~= "" and tostring(bookRecip):lower() ~= "s_player" then
			return bookRecip
		end
		return effectivePicker or pickerGuid
	end

	-- 5b. All Other Books, Notes, Letters, Recipe books, Tomes, Journals, Parchment -> Party Trader (highest Barter)
	if IsReadableBookOrNote(itemGuid, cat, sIdLower, tmplLower) then
		local treasurer = GetBestTreasurer(pickerGuid)
		if treasurer and treasurer ~= "" and tostring(treasurer):lower() ~= "s_player" then
			return treasurer
		end
		return effectivePicker or pickerGuid
	end

	-- 6. Potions -> Tank / Warrior / Mage / Rogue based on potion bonus
	if
		cat == "potions"
		or sIdLower:find("potion", 1, true)
		or tmplLower:find("potion", 1, true)
		or sIdLower:find("^con_potion")
		or sIdLower:find("elixir", 1, true)
	then
		local potRecip = GetPotionRecipient(itemGuid, sIdLower, tmplLower, pickerGuid)
		if potRecip and potRecip ~= "" and tostring(potRecip):lower() ~= "s_player" then
			return potRecip
		end
	end

	-- 7. Bombs & Grenades -> Rogue (highest Scoundrel/Finesse) or highest Wits
	if
		cat == "bombs"
		or cat == "grenades"
		or sIdLower:find("grenade", 1, true)
		or tmplLower:find("grenade", 1, true)
		or sIdLower:find("bomb", 1, true)
		or tmplLower:find("bomb", 1, true)
		or sIdLower:find("^grn_")
		or tmplLower:find("^grn_")
	then
		if cfg and cfg.SMART_GRENADE_ROUTING == false then
			return effectivePicker or pickerGuid
		end
		local bombChar = GetBestRogue(pickerGuid) or GetBestWitsMember(pickerGuid)
		if bombChar and bombChar ~= "" and tostring(bombChar):lower() ~= "s_player" then
			return bombChar
		end
	end

	-- 8a. Elemental Essences -> STAY with picker!
	-- USER DIRECTIVE: Элементальные сущности должны оставаться у того, кто их подобрал.
	if cat == "essence" or sIdLower:find("essence", 1, true) or tmplLower:find("essence", 1, true) then
		return effectivePicker or pickerGuid
	end

	-- 8b. Runes & Pixie dust -> Mage / Enchanter
	if
		cat == "runes"
		or sIdLower:find("rune", 1, true)
		or tmplLower:find("rune", 1, true)
		or sIdLower:find("pixie", 1, true)
		or tmplLower:find("pixie", 1, true)
	then
		local enchanter = GetBestMage(pickerGuid)
		if enchanter and enchanter ~= "" and tostring(enchanter):lower() ~= "s_player" then
			return enchanter
		end
	end

	-- 9. Gems & Valuable Minerals -> Treasurer (highest Barter for best prices)
	-- USER DIRECTIVE: Ruby is for crafting, must stay with picker! Other gems go to treasurer.
	if sIdLower:find("ruby", 1, true) or tmplLower:find("ruby", 1, true) then
		return effectivePicker or pickerGuid
	end
	if
		cat == "gems"
		or sIdLower:find("gem", 1, true)
		or tmplLower:find("gem", 1, true)
		or sIdLower:find("diamond", 1, true)
		or tmplLower:find("diamond", 1, true)
		or sIdLower:find("sapphire", 1, true)
		or tmplLower:find("sapphire", 1, true)
		or sIdLower:find("emerald", 1, true)
		or tmplLower:find("emerald", 1, true)
		or sIdLower:find("pearl", 1, true)
		or tmplLower:find("pearl", 1, true)
	then
		local treasurer = GetBestTreasurer(pickerGuid)
		if treasurer and treasurer ~= "" and tostring(treasurer):lower() ~= "s_player" then
			return treasurer
		end
	end

	-- 10. Crafting Materials, Ingredients & Tools:
	-- USER DIRECTIVE: All crafting materials, herbs, mushrooms, ores, ingots, scraps, thread, nails, tools, broken bottles, fish bones
	-- (EXCEPT arrow crafting components, which were routed to Archer above) MUST STAY with whoever picked them up!
	if
		cat == "materials"
		or cat == "ingredients"
		or sIdLower:find("ore_", 1, true)
		or sIdLower:find("_ore", 1, true)
		or sIdLower:find("ingot", 1, true)
		or tmplLower:find("ingot", 1, true)
		or sIdLower:find("nail", 1, true)
		or tmplLower:find("nail", 1, true)
		or sIdLower:find("tongs", 1, true)
		or tmplLower:find("tongs", 1, true)
		or sIdLower:find("thread", 1, true)
		or tmplLower:find("thread", 1, true)
		or sIdLower:find("leather_scrap", 1, true)
		or tmplLower:find("leather_scrap", 1, true)
		or sIdLower:find("cloth_scrap", 1, true)
		or tmplLower:find("cloth_scrap", 1, true)
		or sIdLower:find("herb", 1, true)
		or tmplLower:find("herb", 1, true)
		or sIdLower:find("mushroom", 1, true)
		or tmplLower:find("mushroom", 1, true)
		or sIdLower:find("flower", 1, true)
		or tmplLower:find("flower", 1, true)
		or sIdLower:find("reagent", 1, true)
		or tmplLower:find("reagent", 1, true)
		or sIdLower:find("ingredient", 1, true)
		or tmplLower:find("ingredient", 1, true)
		or sIdLower:find("anvil", 1, true)
		or tmplLower:find("anvil", 1, true)
		or (sIdLower:find("tool", 1, true) and not sIdLower:find("lockpick", 1, true))
	then
		return effectivePicker or pickerGuid
	end

	-- 12. Books, Notes, Letters, Recipes (non-skillbooks) -> Party Trader (highest Barter)
	if
		cat == "books"
		or sIdLower:find("book", 1, true)
		or tmplLower:find("book", 1, true)
		or sIdLower:find("letter", 1, true)
		or tmplLower:find("letter", 1, true)
		or sIdLower:find("tome", 1, true)
		or tmplLower:find("tome", 1, true)
		or sIdLower:find("parchment", 1, true)
		or tmplLower:find("parchment", 1, true)
		or sIdLower:find("journal", 1, true)
		or tmplLower:find("journal", 1, true)
	then
		if IsAutoLootTemplate and IsAutoLootTemplate(tmplLower, itemGuid) then
			return effectivePicker or pickerGuid
		end
		local treasurer = GetBestTreasurer(pickerGuid)
		if treasurer and treasurer ~= "" and tostring(treasurer):lower() ~= "s_player" then
			return treasurer
		end
	end

	-- 13. Shields -> Shield specialist / Tank (highest Shield ability, Constitution, equipped shield)
	if IsShieldItem(itemGuid, sIdLower, tmplLower) or cat == "shields" then
		local shieldMember = GetBestShieldMember(pickerGuid)
		if shieldMember and shieldMember ~= "" and tostring(shieldMember):lower() ~= "s_player" then
			return shieldMember
		end
	end

	-- 14. Bows, Crossbows, Arrows, Quivers -> Archer (highest Huntsman / RangerLore / Ranged / equipped bow)
	if IsArcherItem(itemGuid, sIdLower, tmplLower) or cat == "arrows" or cat == "rangedweapons" then
		local archer = GetBestArcher(pickerGuid)
		if archer and archer ~= "" and tostring(archer):lower() ~= "s_player" then
			return archer
		end
	end

	-- 15. Staves, Wands, Scrolls -> Mage (highest Intelligence / magic schools)
	if IsMageItem(itemGuid, sIdLower, tmplLower) or cat == "scrolls" or cat == "magicweapons" then
		local mage = GetBestMage(pickerGuid)
		if mage and mage ~= "" and tostring(mage):lower() ~= "s_player" then
			return mage
		end
	end

	-- 16. Daggers & Knives -> Rogue (highest Scoundrel / RogueLore)
	if IsRogueItem(itemGuid, sIdLower, tmplLower) then
		local rogue = GetBestRogue(pickerGuid)
		if rogue and rogue ~= "" and tostring(rogue):lower() ~= "s_player" then
			return rogue
		end
	end

	-- 17. Spears (2H Finesse melee weapons) -> Finesse character
	if IsSpearItem(itemGuid, sIdLower, tmplLower) then
		local finMember = GetBestAttributeMember(pickerGuid, "Finesse")
		if finMember and finMember ~= "" and tostring(finMember):lower() ~= "s_player" then
			return finMember
		end
	end

	-- 18. Strength melee weapons (swords, axes, maces, hammers, clubs, greatswords) -> Warrior (highest Strength)
	if
		IsStrengthItem(itemGuid, sIdLower, tmplLower)
		or cat == "bluntweapons"
		or (
			cat == "bladedweapons"
			and not IsSpearItem(itemGuid, sIdLower, tmplLower)
			and not IsRogueItem(itemGuid, sIdLower, tmplLower)
		)
	then
		LogPartyRoutingStats(pickerGuid)
		local strMember = GetBestStrengthMember(pickerGuid)
		if CONFIG and CONFIG.DEBUG then
			Log(
				string.format(
					"[AutoLoot][ROUTE] Strength item %s (cat=%s) -> %s (picker: %s)",
					Short(itemGuid),
					tostring(cat),
					CharLabel(strMember),
					CharLabel(pickerGuid)
				),
				true
			)
		end
		if strMember and strMember ~= "" and tostring(strMember):lower() ~= "s_player" then
			return strMember
		end
	end

	-- 19. Rings, Belts, and Amulets (accessories) -> STAY with picker!
	-- USER DIRECTIVE: Кольца, пояса и амулеты должны оставаться у тех, кто их подобрал.
	if
		cat == "accessories"
		or cat == "beltsandamulets"
		or cat == "rings"
		or sIdLower:find("ring", 1, true)
		or tmplLower:find("ring", 1, true)
		or sIdLower:find("belt", 1, true)
		or tmplLower:find("belt", 1, true)
		or sIdLower:find("amulet", 1, true)
		or tmplLower:find("amulet", 1, true)
		or sIdLower:find("necklace", 1, true)
		or tmplLower:find("necklace", 1, true)
	then
		return effectivePicker or pickerGuid
	end

	-- 20. Armor requiring Finesse / Strength / Intelligence -> character with highest respective attribute
	local armorAttr = GetArmorRequiredAttribute(itemGuid, cat, sIdLower, tmplLower)
	local armorCat = cat == "chestandpants" or cat == "helmetsandgloves" or cat == "bootsandbelts" or cat == "armor"
	if cfg and cfg.SMART_ATTRIBUTE_ROUTING == false and (armorAttr or armorCat) then
		return effectivePicker or pickerGuid
	end
	if armorAttr then
		LogPartyRoutingStats(pickerGuid)
		local attrMember = GetBestAttributeMember(pickerGuid, armorAttr)
		if CONFIG and CONFIG.DEBUG then
			Log(
				string.format(
					"[AutoLoot][ROUTE] Armor %s (cat=%s, req=%s) -> %s (picker: %s)",
					Short(itemGuid),
					tostring(cat),
					tostring(armorAttr),
					CharLabel(attrMember),
					CharLabel(pickerGuid)
				),
				true
			)
		end
		if attrMember and attrMember ~= "" and tostring(attrMember):lower() ~= "s_player" then
			return attrMember
		end
	end

	-- 21. Armor categories fallback (chestandpants, helmetsandgloves, boots, armor) -> Tank / Strength
	if cat == "chestandpants" or cat == "helmetsandgloves" or cat == "bootsandbelts" or cat == "armor" then
		local strMember = GetBestStrengthMember(pickerGuid)
		if strMember and strMember ~= "" and tostring(strMember):lower() ~= "s_player" then
			return strMember
		end
	end

	-- 21b. Lockpicks -> living thief; if the best thief is undead, trader.
	local isLockpick = false
	if AutoLoot.ItemRules and AutoLoot.ItemRules.IsLockpickItem then
		isLockpick = AutoLoot.ItemRules.IsLockpickItem(itemGuid, cat, sIdLower, tmplLower)
	end
	isLockpick = isLockpick or sIdLower:find("lockpick", 1, true) or tmplLower:find("lockpick", 1, true)
	if isLockpick then
		local thief = GetBestThief(pickerGuid)
		if thief and thief ~= "" and tostring(thief):lower() ~= "s_player" and not IsCharacterUndead(thief) then
			return thief
		end
		local treasurer = GetBestTreasurer(pickerGuid)
		if treasurer and treasurer ~= "" and tostring(treasurer):lower() ~= "s_player" then
			return treasurer
		end
	end

	-- 22. Keys and keyrings -> party trader (highest Barter)
	local isKeyWord = false
	local hw = (AutoLoot.HasWord or _G.HasWord)
	if hw then
		isKeyWord = hw(sIdLower, "key") or hw(tmplLower, "key") or hw(sIdLower, "keys") or hw(tmplLower, "keys")
	else
		isKeyWord = sIdLower:find("key", 1, true) or tmplLower:find("key", 1, true)
	end
	if
		(cat == "keys")
		or sIdLower:find("lockpick", 1, true)
		or tmplLower:find("lockpick", 1, true)
		or sIdLower:find("keyring", 1, true)
		or tmplLower:find("keyring", 1, true)
		or isKeyWord
	then
		local treasurer = GetBestTreasurer(pickerGuid)
		if treasurer and treasurer ~= "" and tostring(treasurer):lower() ~= "s_player" then
			return treasurer
		end
	end

	-- 23. Junk / Wares -> Treasurer (highest Barter)
	if cat == "junk" then
		local treasurer = GetBestTreasurer(pickerGuid)
		if treasurer and treasurer ~= "" and tostring(treasurer):lower() ~= "s_player" then
			return treasurer
		end
	end

	-- 24. General unassigned loot: keep on current holder
	return effectivePicker or pickerGuid
end

-- Compact in-module fallback for the explicit rules. Routing.lua is the normal
-- implementation, but this fallback guarantees the same priority even if that
-- module or its context failed to load.
local function ResolveExplicitFallback(itemGuid, pickerGuid, cat, sIdLower, tmplLower)
	local function Has(fn, ...)
		if not fn then
			return false
		end
		local ok, res = pcall(fn, ...)
		-- Osiris predicates return 1/0; pure Lua filters return true/false.
		return ok and (res == true or tonumber(res) == 1)
	end
	local function Valid(g)
		return g and g ~= "" and tostring(g):lower() ~= "s_player"
	end

	local owner = GetUniqueOwnerRecipient and GetUniqueOwnerRecipient(itemGuid, pickerGuid, sIdLower, tmplLower)
	if Valid(owner) then
		Log(
			string.format(
				"[AutoLoot][ROUTE-EXPLICIT] Unique owner %s -> %s (picker: %s)",
				Short(itemGuid),
				CharLabel(owner),
				CharLabel(pickerGuid)
			),
			true
		)
		return owner
	end

	local isArrow = (cat == "arrows") or Has(IsArrowCraftingComponent, itemGuid, sIdLower, tmplLower)
	if isArrow then
		local archer = GetBestArcher(pickerGuid)
		local target = Valid(archer) and archer or pickerGuid
		Log(
			string.format(
				"[AutoLoot][ROUTE-EXPLICIT] Arrow %s -> %s (picker: %s)",
				Short(itemGuid),
				CharLabel(target),
				CharLabel(pickerGuid)
			),
			true
		)
		return target
	end

	-- Crafting ingredients/materials stay with the picker. Archer components
	-- were handled above; prepared meals are excluded by the predicate.
	local ingredientRules = AutoLoot.ItemRules
	if
		ingredientRules
		and ingredientRules.IsCraftingIngredient
		and Has(ingredientRules.IsCraftingIngredient, sIdLower, tmplLower)
	then
		Log(
			string.format(
				"[AutoLoot][ROUTE-EXPLICIT] Ingredient %s -> picker %s",
				Short(itemGuid),
				CharLabel(pickerGuid)
			),
			true
		)
		return pickerGuid
	end

	local isScroll = (cat == "scrolls")
		or Has(IsScrollItem, itemGuid, sIdLower, tmplLower)
		or sIdLower:find("scroll", 1, true)
		or tmplLower:find("scroll", 1, true)
		or sIdLower:find("scrl", 1, true)
		or tmplLower:find("scrl", 1, true)
	if isScroll then
		local mage = GetBestScrollRecipient(pickerGuid)
		local target = Valid(mage) and mage or pickerGuid
		Log(
			string.format(
				"[AutoLoot][ROUTE-EXPLICIT] Scroll %s -> %s (picker: %s)",
				Short(itemGuid),
				CharLabel(target),
				CharLabel(pickerGuid)
			),
			true
		)
		return target
	end

	if Has(IsAlcoholItem, itemGuid, sIdLower, tmplLower) then
		if Has(IsPoisonedFoodOrDrink, itemGuid, sIdLower, tmplLower) then
			return GetUndeadPartyMember(pickerGuid) or pickerGuid
		end
		local lucky = GetBestLuckyMember(pickerGuid)
		if Valid(lucky) and not IsCharacterUndead(lucky) then
			Log(
				string.format(
					"[AutoLoot][ROUTE-EXPLICIT] Alcohol %s -> %s (picker: %s)",
					Short(itemGuid),
					CharLabel(lucky),
					CharLabel(pickerGuid)
				),
				true
			)
			return lucky
		end
		return GetLivingPartyMember(pickerGuid) or pickerGuid
	end

	local isFood = (cat == "food") or (IsFoodOrDrink and IsFoodOrDrink(itemGuid, sIdLower, tmplLower))
	if isFood then
		if Has(IsPoisonedFoodOrDrink, itemGuid, sIdLower, tmplLower) then
			return GetUndeadPartyMember(pickerGuid) or pickerGuid
		end
		local foodAttr = GetFoodTargetAttribute and GetFoodTargetAttribute(itemGuid, cat, sIdLower, tmplLower)
		if foodAttr and foodAttr ~= "Lucky" and foodAttr ~= "Tank" then
			local target = GetHighestLivingAttributeMember and GetHighestLivingAttributeMember(pickerGuid, foodAttr)
			if Valid(target) then
				Log(
					string.format(
						"[AutoLoot][ROUTE-EXPLICIT] Food %s (%s) -> %s (picker: %s)",
						Short(itemGuid),
						tostring(foodAttr),
						CharLabel(target),
						CharLabel(pickerGuid)
					),
					true
				)
				return target
			end
		end
	end

	if cat == "materials" or cat == "ingredients" or Has(IsCraftingMaterial, itemGuid, sIdLower, tmplLower) then
		Log(
			string.format(
				"[AutoLoot][ROUTE-EXPLICIT] Ingredient %s -> picker %s",
				Short(itemGuid),
				CharLabel(pickerGuid)
			),
			true
		)
		return pickerGuid
	end

	if IsAccessoryForRouting and IsAccessoryForRouting(itemGuid, cat, sIdLower, tmplLower) then
		local target, bonusText = nil, ""
		if not (CONFIG and CONFIG.SMART_ACCESSORY_ROUTING == false) and GetBestAccessoryMember then
			local ok, best, text = pcall(GetBestAccessoryMember, itemGuid, pickerGuid, sIdLower)
			if ok then
				target, bonusText = best, text
			end
		end
		if not target or target == "" then
			Log(
				string.format(
					"[AutoLoot][ROUTE-EXPLICIT] Accessory %s%s -> picker %s",
					Short(itemGuid),
					bonusText or "",
					CharLabel(pickerGuid)
				),
				true
			)
			return pickerGuid
		end
		Log(
			string.format(
				"[AutoLoot][ROUTE-EXPLICIT] Accessory %s%s -> %s (picker: %s)",
				Short(itemGuid),
				bonusText or "",
				CharLabel(target),
				CharLabel(pickerGuid)
			),
			true
		)
		return target
	end

	if Has(IsGrenadeItem, itemGuid, cat, sIdLower, tmplLower) then
		if CONFIG and CONFIG.SMART_GRENADE_ROUTING == false then
			return pickerGuid
		end
		local target, talentText = GetBestGrenadeMember(pickerGuid)
		if not target or target == "" then
			Log(
				string.format(
					"[AutoLoot][ROUTE-EXPLICIT] Grenade %s -> picker %s",
					Short(itemGuid),
					CharLabel(pickerGuid)
				),
				true
			)
			return pickerGuid
		end
		Log(
			string.format(
				"[AutoLoot][ROUTE-EXPLICIT] Grenade %s [%s] -> %s (picker: %s)",
				Short(itemGuid),
				talentText or "",
				CharLabel(target),
				CharLabel(pickerGuid)
			),
			true
		)
		return target
	end

	local isStrength = Has(IsStrengthItem, itemGuid, sIdLower, tmplLower)
	local smartAttr = not (CONFIG and CONFIG.SMART_ATTRIBUTE_ROUTING == false)
	local gearAttr = nil
	local okAttr, requiredAttr = pcall(GetGearRequiredAttribute, itemGuid, cat, sIdLower, tmplLower)
	if okAttr then
		gearAttr = requiredAttr
	end
	local armorCat = cat == "chestandpants" or cat == "helmetsandgloves" or cat == "bootsandbelts" or cat == "armor"
	if not smartAttr and (isStrength or Valid(gearAttr) or armorCat) then
		return pickerGuid
	end
	if isStrength and not gearAttr then
		gearAttr = "Strength"
	end
	if gearAttr then
		local target = nil
		if gearAttr == "Archer" then
			target = GetBestArcher(pickerGuid)
		else
			target = GetBestAttributeMember(pickerGuid, gearAttr)
		end
		if not Valid(target) and gearAttr == "Strength" then
			target = GetBestStrengthMember(pickerGuid)
		end
		target = Valid(target) and target or pickerGuid
		Log(
			string.format(
				"[AutoLoot][ROUTE-EXPLICIT] Gear %s (%s) -> %s (picker: %s)",
				Short(itemGuid),
				gearAttr,
				CharLabel(target),
				CharLabel(pickerGuid)
			),
			true
		)
		return target
	end

	return nil
end

-- Overload guard -------------------------------------------------------------
-- Script Extender's server side has no Character.GetCarryWeight/Item.GetWeight
-- (those are client-side game APIs). Capacity is therefore computed from the
-- same numbers the game uses: CarryWeightBase + CarryWeightPerStr * Strength,
-- both exposed through Ext.ExtraData (the mod raises Base for its carry-weight
-- boost). The engine default is 900000 g, so Strength 10 gives 1000 kg and
-- Strength 13 gives 1030 kg. Item weight is the "Weight" field of the stats
-- entry, in grams. Anything we cannot read is "unknown" and the transfer
-- proceeds exactly as before: the guard must never block a pickup just because
-- a stat is missing.
local overloadItemWeights = {}
local overloadCharWeights = {}
local overloadLeftLogged = {}
local overloadItemWeightCount = 0
local OVERLOAD_ITEM_WEIGHT_CACHE_MAX = 4096
local OVERLOAD_WEIGHT_CACHE_MS = 2000
local OVERLOAD_LEFT_LOG_MS = 5000
-- A scan can drain a large pile over several seconds. The batch floor below has
-- to outlive the whole drain, so it is tied to the last transfer, not to the
-- 2 s read cache. It still expires, so an overestimate can never stick.
local OVERLOAD_MOVED_TTL_MS = 15000
-- Weight the mod has already moved but the inventory read does not report yet.
-- A scan empties a whole pile in one synchronous loop, and both the 2 s cache
-- and (inside one tick) the entity inventory snapshot still show the weight
-- from before the batch. Every item of the pile therefore looked like it fit,
-- and one scan could push a member far past the limit without a single
-- [OVERLOAD] decision. `overloadMoved[norm] = { base, extra }` keeps our own
-- transfers visible until the inventory read catches up with `base + extra`.
local overloadMoved = {}
local overloadLastTotal = {}
local overloadGuardOffLogged = false

-- A full inventory makes every scan retry the same item; log the "left in the
-- world" decision once every few seconds instead of on each scan.
local function LogOverloadLeft(itemGuid, message)
	local now = Ext.Utils.MonotonicTime()
	local key = tostring(itemGuid or "")
	if overloadLeftLogged[key] and (now - overloadLeftLogged[key]) < OVERLOAD_LEFT_LOG_MS then
		return
	end
	overloadLeftLogged[key] = now
	Log(message, true)
end

-- One throttle per diagnostic category: a single global timer used to hide the
-- capacity/carried/item-weight messages behind whichever fired first.
local overloadUnknownLoggedAt = {}
local function LogUnknownCapacity(category, message)
	local key = tostring(category or "unknown")
	local now = Ext.Utils.MonotonicTime()
	if (now - (overloadUnknownLoggedAt[key] or 0)) < OVERLOAD_LEFT_LOG_MS then
		return
	end
	overloadUnknownLoggedAt[key] = now
	Log(message, true)
end

local function InvalidateCarriedWeight()
	overloadCharWeights = {}
end

local function GetItemUnitWeight(itemGuid, fallbackStatsId)
	if not itemGuid or itemGuid == "" then
		return nil
	end
	local norm = NormalizeGuid(itemGuid) or itemGuid
	local cached = overloadItemWeights[norm]
	if cached ~= nil then
		return cached or nil
	end

	local weight = nil
	local item, statsId = nil, fallbackStatsId
	pcall(function()
		item = (_G.SafeGetItemEntity and _G.SafeGetItemEntity(itemGuid))
			or (AutoLoot.SafeGetItemEntity and AutoLoot.SafeGetItemEntity(itemGuid))
	end)
	if item and not statsId then
		pcall(function()
			if item.StatsId and item.StatsId ~= "" then
				statsId = item.StatsId
			elseif item.Stats and item.Stats.Name and item.Stats.Name ~= "" then
				statsId = item.Stats.Name
			elseif item.RootTemplate and item.RootTemplate.Stats and item.RootTemplate.Stats ~= "" then
				statsId = item.RootTemplate.Stats
			end
		end)
	end
	-- World items may not resolve through SafeGetItemEntity yet. Osiris can
	-- always give the template, which is enough to read the stats Weight field.
	if not statsId or statsId == "" then
		pcall(function()
			statsId = Osi.GetTemplate(itemGuid)
		end)
	end

	local sources = {}
	if item and item.Stats then
		sources[#sources + 1] = item.Stats
	end
	if statsId and statsId ~= "" and Ext.Stats and Ext.Stats.Get then
		local stat = nil
		pcall(function()
			stat = Ext.Stats.Get(statsId)
		end)
		if stat then
			sources[#sources + 1] = stat
		end
	end
	for _, source in ipairs(sources) do
		local value = nil
		pcall(function()
			value = source.Weight
		end)
		local num = tonumber(value)
		if num and num >= 0 then
			weight = num
			break
		end
	end

	-- Cache nil as false so an item without a Weight field is not re-probed.
	-- The cache is bounded: a long session can see tens of thousands of world
	-- item GUIDs, and keeping every one forever is an unnecessary leak.
	if overloadItemWeightCount >= OVERLOAD_ITEM_WEIGHT_CACHE_MAX then
		overloadItemWeights = {}
		overloadItemWeightCount = 0
	end
	overloadItemWeightCount = overloadItemWeightCount + 1
	overloadItemWeights[norm] = weight or false
	return weight
end

local function GetCarryCapacity(charGuid)
	if not charGuid or charGuid == "" or tostring(charGuid):lower() == "s_player" then
		return nil
	end
	local cfgBoost, engineBase, perStr = nil, nil, nil
	-- The engine has one global CarryWeightBase for the whole party; the mod
	-- keeps it at the party maximum (UpdatePartyCarryWeight). A lower per-character setting therefore
	-- cannot actually cap that character in game. Use the real engine value
	-- (or the larger configured boost while sync is pending) so the guard
	-- never refuses a transfer the game would accept. The engine default is
	-- 900000 g plus 10000 g per Strength: Strength 10 gives 1000 kg and
	-- Strength 13 gives 1030 kg. Using only the personal setting made a
	-- companion with a stale 0 boost look full at 30 kg while the engine
	-- still gave them the party base.
	cfgBoost = tonumber(AutoLoot.GetPlayerSettings(charGuid).CARRY_WEIGHT_BOOST)
	pcall(function()
		if Ext.ExtraData then
			engineBase = tonumber(Ext.ExtraData["CarryWeightBase"])
			perStr = tonumber(Ext.ExtraData["CarryWeightPerStr"])
		end
	end)
	local base = engineBase
	if cfgBoost and (base == nil or cfgBoost > base) then
		base = cfgBoost
	end
	if base == nil then
		base = 0
	end
	if perStr == nil or perStr <= 0 then
		perStr = 10000
	end

	local strength = nil
	pcall(function()
		strength = tonumber(Osi.CharacterGetAttribute(charGuid, "Strength"))
	end)
	if strength == nil then
		pcall(function()
			strength = tonumber(Osi.CharacterGetBaseAttribute(charGuid, "Strength"))
		end)
	end
	if strength == nil then
		return nil
	end
	if strength < 0 then
		strength = 0
	end
	return base + perStr * strength
end

-- A visited set handles cyclic or repeated inventory references. The work
-- list lets ordinary deeply nested bags use the same guard as shallow bags.
local function WalkWeighedInventory(roots, visit)
	local pending, seen = {}, {}
	local function Queue(items)
		for _, guid in ipairs(items) do
			local key = NormalizeGuid(guid) or guid
			if not IsNullGuid(key) and not seen[key] then
				seen[key] = true
				pending[#pending + 1] = guid
			end
		end
	end
	Queue(roots)
	while #pending > 0 do
		local guid = table.remove(pending)
		visit(guid)
		local checked, isContainer = pcall(Osi.ItemIsContainer, guid)
		if checked and isContainer == 1 then
			local ok, contents, empty, confirmed = pcall(GetContainerContents, guid, false, true)
			if not ok or type(contents) ~= "table" or not (confirmed or empty) then
				return false
			end
			Queue(contents)
		end
	end
	return true
end

local function GetStackWeight(guid, unit)
	local ok, amount = pcall(Osi.ItemGetAmount, guid)
	if not ok or type(amount) ~= "number" or amount <= 0 then
		amount = 1
	end
	return unit * amount
end

local function GetCarriedWeight(charGuid)
	if not charGuid or charGuid == "" or tostring(charGuid):lower() == "s_player" then
		return nil
	end
	local norm = NormalizeGuid(charGuid) or charGuid
	local now = Ext.Utils.MonotonicTime()
	local cached = overloadCharWeights[norm]
	if cached and (now - cached.t) < OVERLOAD_WEIGHT_CACHE_MS then
		return cached.g, cached.known
	end

	local ok, contents, empty, confirmed = pcall(GetContainerContents, charGuid, true, true)
	if not ok or type(contents) ~= "table" or not (confirmed or empty) then
		overloadCharWeights[norm] = { t = now, g = nil }
		return nil
	end

	local total, counted, unknown = 0, 0, 0
	local complete = WalkWeighedInventory(contents, function(guid)
		local unit = GetItemUnitWeight(guid)
		if unit == nil then
			unknown = unknown + 1
			-- Estimate the whole stack at 10 kg per unit, matching
			-- CanCharacterCarryItem. Counting a stack entry once made a large
			-- unknown stack look almost free to the carried-weight check.
			total = total + GetStackWeight(guid, 10000)
		else
			total = total + GetStackWeight(guid, unit)
			counted = counted + 1
		end
	end)
	if not complete then
		overloadCharWeights[norm] = { t = now, g = nil }
		return nil
	end

	-- Apply our own not-yet-visible transfers before the empty/unknown early
	-- returns: a stale inventory read can even come back empty right after a
	-- transfer, and returning 0 there would disable the guard for the batch.
	local moved = overloadMoved[norm]
	if moved then
		-- Credit every gram the inventory read has gained since the last check
		-- against the weight the mod moved itself. The floor then follows the
		-- real read instead of waiting for an exact match, and the double count
		-- a pure accumulator would keep is removed on the way.
		local read = total
		if read > moved.base then
			local grew = read - moved.base
			moved.base = read
			moved.extra = math.max(0, moved.extra - grew)
		elseif read < moved.base then
			moved.base = read
		end
		if moved.extra <= 0.5 then
			overloadMoved[norm] = nil
		elseif (now - (moved.t or 0)) > OVERLOAD_MOVED_TTL_MS then
			-- Hard safety cap: never hold a floor longer than one batch window.
			overloadMoved[norm] = nil
		else
			total = moved.base + moved.extra
		end
	end

	if counted == 0 and unknown == 0 and total == 0 then
		overloadLastTotal[norm] = 0
		overloadCharWeights[norm] = { t = now, g = 0, known = true }
		return 0, true
	end
	-- An item with no readable Weight must not be counted as free. Apply the
	-- same 10 kg conservative estimate as CanCharacterCarryItem even when the
	-- whole inventory is unreadable; returning nil used to make the caller
	-- defer every transfer instead of using the conservative total.
	if unknown > 0 then
		LogUnknownCapacity(
			"carried:" .. tostring(norm),
			string.format(
				"[AutoLoot][OVERLOAD] %s: %d item(s) have no readable Weight; estimating 10 kg each",
				Short(norm),
				unknown
			)
		)
	end
	if counted == 0 and unknown == 0 then
		overloadLastTotal[norm] = total
		overloadCharWeights[norm] = { t = now, g = total, known = true }
		return total, true
	end
	overloadLastTotal[norm] = total
	overloadCharWeights[norm] = { t = now, g = total, known = (unknown == 0) }
	return total, unknown == 0
end

-- A portable container carries its contents with it.
local function ItemInclusiveWeight(itemGuid, rootWeight)
	local total = rootWeight
	local root = NormalizeGuid(itemGuid) or itemGuid
	local complete = WalkWeighedInventory({ itemGuid }, function(guid)
		if (NormalizeGuid(guid) or guid) ~= root then
			total = total + GetStackWeight(guid, GetItemUnitWeight(guid) or 10000)
		end
	end)
	if complete then
		return total
	end
end

-- Records weight the mod just moved into a character inventory. The capacity
-- guard adds it on top of the inventory read until that read catches up, so a
-- pile collected in one scan tick cannot slip past the weight limit.
local function NoteMovedWeight(charGuid, itemGuid, amount, gramsHint)
	if not charGuid or charGuid == "" or tostring(charGuid):lower() == "s_player" then
		return
	end
	local norm = NormalizeGuid(charGuid) or charGuid
	amount = tonumber(amount) or 1
	if amount <= 0 then
		amount = 1
	end
	local grams = gramsHint
	if grams == nil then
		grams = ItemInclusiveWeight(itemGuid, (GetItemUnitWeight(itemGuid) or 10000) * amount)
	end
	if not grams then
		return
	end
	local state = overloadMoved[norm]
	if not state then
		local base = overloadLastTotal[norm]
		if base == nil then
			-- Without a pre-transfer weight, let the next read measure the item.
			return
		end
		state = { base = base, extra = 0, t = 0 }
		overloadMoved[norm] = state
	end
	state.extra = state.extra + grams
	state.t = Ext.Utils.MonotonicTime()
	-- Force the next check to recompute and apply the new floor.
	overloadCharWeights[norm] = nil
end

-- Returns fits(boolean), info(table). An unreadable inventory is retried
-- instead of treating it as empty.
local function CanCharacterCarryItem(charGuid, itemGuid, amount)
	local info = { fits = true, known = false }
	if not charGuid or charGuid == "" or tostring(charGuid):lower() == "s_player" then
		return true, info
	end
	amount = tonumber(amount) or 1
	if amount <= 0 then
		amount = 1
	end

	local unit = GetItemUnitWeight(itemGuid)
	if unit == nil then
		-- An item without a readable Weight must not disable the guard. Treat it
		-- as 10 kg: conservative enough that an over-limit character never gets
		-- an unknown-weight item, while ordinary pickups below the limit still
		-- work instead of being blocked outright.
		LogUnknownCapacity(
			"item-weight",
			string.format(
				"[AutoLoot][OVERLOAD] %s: weight unknown for %s; counting as 10 kg",
				Short(itemGuid),
				Short(charGuid)
			)
		)
		unit = 10000
	end
	local capacity = GetCarryCapacity(charGuid)
	if capacity == nil then
		LogUnknownCapacity(
			"capacity:" .. tostring(Short(charGuid)),
			string.format(
				"[AutoLoot][OVERLOAD] %s: carry capacity unknown for %s; allowing transfer",
				Short(itemGuid),
				Short(charGuid)
			)
		)
		return true, info
	end
	local carried, weightKnown = GetCarriedWeight(charGuid)
	if carried == nil then
		LogUnknownCapacity(
			"carried-unknown:" .. tostring(Short(charGuid)),
			string.format(
				"[AutoLoot][OVERLOAD] %s: carried weight unknown for %s; deferring transfer",
				Short(itemGuid),
				Short(charGuid)
			)
		)
		info.fits = false
		return false, info
	end

	local weight = ItemInclusiveWeight(itemGuid, unit * amount)
	if not weight then
		info.fits = false
		return false, info
	end
	info.weight = weight
	info.carried = carried
	info.capacity = capacity
	info.slack = capacity - carried
	-- GetCarriedWeight already adds a conservative 10 kg per item whose Weight
	-- is unreadable; expose that fact instead of claiming the total is exact.
	info.known = (weightKnown == true)
	info.fits = (carried + weight) <= capacity
	return info.fits, info
end

-- Union of the picker's party members and the raw player cache, deduplicated by
-- normalized GUID. Same rule as GetBestPartyCandidate: never re-filter through
-- CharacterIsInPartyWith, or a four-member party collapses to two.
local function GetPartyCandidates(pickerGuid)
	local list, seen = {}, {}
	local livingCheck = AutoLoot.IsLivingCurrentPartyMember or _G.IsLivingCurrentPartyMember
	local function add(g, strict)
		if not g or g == "" or tostring(g):lower() == "s_player" then
			return
		end
		local norm = NormalizeGuid(g) or g
		if #norm ~= 36 or seen[norm] then
			return
		end
		if strict and livingCheck and not livingCheck(norm) then
			return
		end
		local dead = false
		pcall(function()
			dead = (Osi.CharacterIsDead(norm) == 1)
		end)
		if dead then
			return
		end
		seen[norm] = true
		list[#list + 1] = norm
	end

	add(pickerGuid, true)
	local strictCurrent = AutoLoot.WorldReady == true
	local okMembers, members = pcall(GetPartyMembers, pickerGuid)
	if okMembers and type(members) == "table" then
		for _, g in ipairs(members) do
			add(g, strictCurrent)
		end
	end
	local cached = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
		or (_G.GetCachedPlayers and _G.GetCachedPlayers())
		or AutoLoot.CachedPlayers
		or {}
	for _, g in ipairs(cached) do
		add(g, true)
	end
	return list
end

-- An overload sink is a member who is already over capacity, not merely a
-- member who lacks room for this particular item. This helper is used only
-- after every normal candidate has been exhausted.
local function GetOverloadInfo(charGuid)
	if not charGuid or charGuid == "" or tostring(charGuid):lower() == "s_player" then
		return false, nil
	end
	local carried = GetCarriedWeight(charGuid)
	local capacity = GetCarryCapacity(charGuid)
	local statusOver = false
	pcall(function()
		statusOver = (Osi.HasActiveStatus and Osi.HasActiveStatus(charGuid, "OVERENCUMBERED") == 1)
	end)
	if type(carried) ~= "number" or type(capacity) ~= "number" then
		if statusOver then
			return true, { carried = carried, capacity = capacity, excess = 1 }
		end
		return false, nil
	end
	if carried > capacity then
		return true, {
			carried = carried,
			capacity = capacity,
			excess = carried - capacity,
		}
	end
	-- The engine status is authoritative when the cached inventory total is
	-- exactly at, or temporarily behind, the displayed capacity.
	if statusOver then
		return true, { carried = carried, capacity = capacity, excess = 1 }
	end
	return false, nil
end

local function FindOverloadedSink(pickerGuid, exclude, opts)
	opts = opts or {}
	local pickerNorm = pickerGuid and (NormalizeGuid(pickerGuid) or pickerGuid) or nil
	local best, bestInfo = nil, nil
	for _, g in ipairs(GetPartyCandidates(pickerGuid)) do
		local skip = false
		if exclude then
			local key = NormalizeGuid(g) or g
			if exclude[g] or exclude[key] then
				skip = true
			end
		end
		if not skip and (opts.onlyLiving or opts.onlyUndead) then
			local undead = false
			pcall(function()
				undead = IsCharacterUndead(g)
			end)
			if opts.onlyLiving and undead then
				skip = true
			end
			if opts.onlyUndead and not undead then
				skip = true
			end
		end
		if not skip then
			local over, info = GetOverloadInfo(g)
			if over and info then
				local better = (best == nil) or (info.excess > bestInfo.excess)
				if not better and best and info.excess == bestInfo.excess and g == pickerNorm then
					better = true
				end
				if better then
					best, bestInfo = g, info
				end
			end
		end
	end
	return best, bestInfo
end

-- Ranked list of party members that may receive the item, best free capacity
-- first, picker winning ties. Members that fit come before members whose own
-- carry guard is off; the latter are a last-resort fallback. opts.onlyLiving/
-- onlyUndead restrict the list for food (non-poisoned food never goes to an
-- undead member).
local function RankCandidatesForItem(itemGuid, pickerGuid, exclude, opts)
	opts = opts or {}
	local pickerNorm = pickerGuid and (NormalizeGuid(pickerGuid) or pickerGuid) or nil
	local ranked, details = {}, {}
	for _, g in ipairs(GetPartyCandidates(pickerGuid)) do
		local skip = false
		if exclude then
			local key = NormalizeGuid(g) or g
			if exclude[g] or exclude[key] then
				skip = true
			end
		end
		if not skip and (opts.onlyLiving or opts.onlyUndead) then
			local undead = false
			pcall(function()
				undead = IsCharacterUndead(g)
			end)
			if opts.onlyLiving and undead then
				skip = true
			end
			if opts.onlyUndead and not undead then
				skip = true
			end
		end
		if not skip then
			local fits, info = CanCharacterCarryItem(g, itemGuid, opts.amount)
			-- A guard-off member is included even when full. Sort by the fit
			-- flag before slack: a fitting member with unknown capacity has no
			-- slack value, and must still stay ahead of a guard-off fallback.
			local fitsOk = (fits == true)
			if fitsOk or OverloadGuardEnabledFor(g) == false then
				ranked[#ranked + 1] = {
					guid = g,
					fits = fitsOk,
					slack = info.slack or -math.huge,
					picker = (g == pickerNorm) and 1 or 0,
				}
				details[g] = info
			end
		end
	end
	table.sort(ranked, function(a, b)
		if a.fits ~= b.fits then
			return a.fits
		end
		if a.slack ~= b.slack then
			return a.slack > b.slack
		end
		if a.picker ~= b.picker then
			return a.picker > b.picker
		end
		return a.guid < b.guid
	end)
	local out = {}
	for _, entry in ipairs(ranked) do
		out[#out + 1] = entry.guid
	end
	return out, details
end

AutoLoot.GetItemUnitWeight = GetItemUnitWeight
AutoLoot.GetCarryCapacity = GetCarryCapacity
AutoLoot.GetCarriedWeight = GetCarriedWeight
AutoLoot.CanCharacterCarryItem = CanCharacterCarryItem
AutoLoot.GetPartyCandidates = GetPartyCandidates
AutoLoot.RankCandidatesForItem = RankCandidatesForItem
AutoLoot.InvalidateCarriedWeight = InvalidateCarriedWeight
_G.CanCharacterCarryItem = CanCharacterCarryItem
_G.GetCarryCapacity = GetCarryCapacity

-- Routing priority hook. `CollectItem` sets `AutoLoot.RoutingItem` for one item;
-- a member who cannot carry that item scores 0 instead of winning a rule on
-- stats and only then being rerouted by the capacity guard. Unknown capacity
-- changes nothing; a member whose own guard is off keeps normal priority.
local function CapacityBlocksForRouting(charGuid)
	-- The guard is per character. A member whose own carry guard is off
	-- explicitly accepts overload, so capacity must not zero their routing
	-- priority before the final destination check can honor that setting.
	if OverloadGuardEnabledFor(charGuid) == false then
		return false
	end
	local route = AutoLoot.RoutingItem
	if not route or not route.guid or route.enabled == false then
		return false
	end
	-- Story items follow quest logic and bypass the guard, so they keep their
	-- normal priority as well (soul jars, quest gear).
	if route.story == nil then
		local story = false
		pcall(function()
			story = (Osi.ItemIsStoryItem(route.guid) == 1)
		end)
		route.story = story and true or false
	end
	if route.story then
		return false
	end
	local ok, fits = pcall(CanCharacterCarryItem, charGuid, route.guid, route.amount)
	if not ok then
		-- A routing-time failure must not be silent: it silently restores the
		-- old behaviour of letting an overloaded member win the rule.
		if CONFIG and CONFIG.DEBUG then
			LogOverloadLeft(
				"prioerr:" .. tostring(route.guid) .. ":" .. tostring(charGuid),
				string.format(
					"[AutoLoot][OVERLOAD] capacity check failed for %s while routing %s: %s",
					Short(charGuid),
					Short(route.guid),
					tostring(fits)
				)
			)
		end
		return false
	end
	if fits == false then
		if CONFIG and CONFIG.DEBUG then
			LogOverloadLeft(
				"prio:" .. tostring(route.guid) .. ":" .. tostring(charGuid),
				string.format(
					"[AutoLoot][OVERLOAD] %s gets 0 routing priority for %s (no free weight)",
					Short(charGuid),
					Short(route.guid)
				)
			)
		end
		return true
	end
	return false
end
AutoLoot.CapacityBlocksForRouting = CapacityBlocksForRouting
_G.CapacityBlocksForRouting = CapacityBlocksForRouting

-- Explicit pickup rules. These are intentionally checked before the generic
-- category routing so that scrolls/arrows/alcohol/materials/strength gear are
-- resolved even if DetermineItemCategory puts an item into a neighbouring
-- category (e.g. garlic/mushroom being both "food" and "materials").
local function FindBestPartyMemberForItemEx(itemGuid, pickerGuid, cat, sIdLower, tmplLower, cfg, excludeSet, amount)
	local players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
		or (_G.GetCachedPlayers and _G.GetCachedPlayers())
		or AutoLoot.CachedPlayers
		or {}
	local effectivePicker = (
		pickerGuid
		and pickerGuid ~= ""
		and tostring(pickerGuid):lower() ~= "s_player"
		and pickerGuid
	)
		or (AutoLoot.GetPartyLeaderGuid and AutoLoot.GetPartyLeaderGuid())
		or (_G.GetPartyLeaderGuid and _G.GetPartyLeaderGuid())
		or (players and players[1])
		or pickerGuid

	-- Party distribution is a hard switch. When it is off, no item may leave
	-- the picker, including food/drink that used to be rerouted away from an
	-- undead picker by the post-routing food override in CollectItem.
	if not cfg or cfg.SMART_PARTY_DISTRIBUTION == false then
		if not AutoLoot.PartyDistributionOffLogged then
			AutoLoot.PartyDistributionOffLogged = true
			Log("[AutoLoot][ROUTE-DISABLED] party distribution is OFF; items stay with the picker", true)
		end
		if
			OverloadGuardEnabledFor(effectivePicker) and not CanCharacterCarryItem(effectivePicker, itemGuid, amount)
		then
			local isStory = false
			pcall(function()
				isStory = Osi.ItemIsStoryItem(itemGuid) == 1
			end)
			if isStory then
				return effectivePicker, "overload-story-kept"
			end
			return nil, "overload"
		end
		return effectivePicker
	end

	-- The settings book must never travel to another companion: the player
	-- needs it in their own inventory to reopen the menu.
	if
		(IsModSettingsBook and IsModSettingsBook(itemGuid, sIdLower, tmplLower))
		or sIdLower:find("autoloot_settings", 1, true)
		or tmplLower:find("autoloot_settings", 1, true)
	then
		Log(
			string.format(
				"[AutoLoot][ROUTE-EXPLICIT] Settings book %s -> picker %s",
				Short(itemGuid),
				CharLabel(effectivePicker)
			),
			true
		)
		return effectivePicker
	end

	-- Containers stay with the picker. Their contents are routed separately.
	-- Osi.ItemIsContainer() is not reliable for every world container (for
	-- example CONT_Barrel_A_Water), so also use the same detection helpers as
	-- the scanner and a conservative name/template fallback.
	local isContainer = false
	pcall(function()
		isContainer = (Osi.ItemIsContainer(itemGuid) == 1)
	end)
	if not isContainer and IsContainerLike then
		local ok, res = pcall(IsContainerLike, itemGuid, effectivePicker)
		if ok and res then
			isContainer = true
		end
	end
	if not isContainer and IsPortableContainer then
		local ok, res = pcall(IsPortableContainer, itemGuid)
		if ok and res then
			isContainer = true
		end
	end
	if not isContainer then
		local cText = tostring(sIdLower or "") .. " " .. tostring(tmplLower or "")
		if
			cText:find("cont_", 1, true)
			or cText:find("barrel", 1, true)
			or cText:find("chest", 1, true)
			or cText:find("basket", 1, true)
			or cText:find("crate", 1, true)
			or cText:find("pouch", 1, true)
			or cText:find("backpack", 1, true)
			or cText:find("bucket", 1, true)
			or cText:find("cookingpot", 1, true)
			or cText:find("cooking_pot", 1, true)
		then
			isContainer = true
		end
	end
	if isContainer then
		-- Containers still belong to the picker (their contents are routed
		-- separately), but a container that does not fit must stay in the
		-- world instead of creating an overload state. Distribution-off
		-- already returned above, so this only runs when it is on.
		local containerStory = false
		pcall(function()
			containerStory = (Osi.ItemIsStoryItem(itemGuid) == 1)
		end)
		local containerGuard = OverloadGuardEnabledFor(effectivePicker)
		if containerGuard and not containerStory then
			local fits, info = CanCharacterCarryItem(effectivePicker, itemGuid, amount)
			if fits == false then
				-- The picker cannot take the container. Prefer a fitting
				-- companion, then a guard-off member as an explicit fallback,
				-- before leaving the container in the world.
				local ranked, rankedDetails =
					RankCandidatesForItem(itemGuid, effectivePicker, excludeSet, { amount = amount })
				local pickerKey = NormalizeGuid(effectivePicker) or effectivePicker
				local alternative = nil
				for _, g in ipairs(ranked) do
					local key = NormalizeGuid(g) or g
					if g ~= effectivePicker and key ~= pickerKey then
						alternative = g
						break
					end
				end
				if alternative then
					local altInfo = rankedDetails and rankedDetails[alternative]
					if altInfo and altInfo.fits == false then
						Log(
							string.format(
								"[AutoLoot][OVERLOAD] container %s: %s -> %s (carry guard disabled for recipient)",
								Short(itemGuid),
								CharLabel(effectivePicker),
								CharLabel(alternative)
							),
							true
						)
						return alternative, "overload-guard-off"
					end
					Log(
						string.format(
							"[AutoLoot][OVERLOAD] container %s: %s -> %s (free capacity fallback)",
							Short(itemGuid),
							CharLabel(effectivePicker),
							CharLabel(alternative)
						),
						true
					)
					return alternative, "overload-rerouted"
				end
				-- If every normal candidate is full and one member is already
				-- over capacity, that member is the designated sink. Do not use
				-- a merely full member: only an actual carried > capacity
				-- character qualifies.
				local sink, sinkInfo = FindOverloadedSink(effectivePicker, excludeSet, { amount = amount })
				if sink then
					Log(
						string.format(
							"[AutoLoot][OVERLOAD] container %s: %s -> %s (overloaded sink, %.0f g over)",
							Short(itemGuid),
							CharLabel(effectivePicker),
							CharLabel(sink),
							sinkInfo and sinkInfo.excess or 0
						),
						true
					)
					return sink, "overload-sink"
				end
				Log(
					string.format(
						"[AutoLoot][OVERLOAD] container %s: %s cannot carry it (%.0f/%.0f g, item %.0f g); no free member, leaving it in the world",
						Short(itemGuid),
						CharLabel(effectivePicker),
						info.carried or 0,
						info.capacity or 0,
						info.weight or 0
					),
					true
				)
				return nil, "container-overload"
			end
			if not (info and info.known) then
				-- Unknown capacity stays permissive, but it
				-- must not be silent: this is the one container path that can
				-- hide a real overload.
				LogOverloadLeft(
					itemGuid,
					string.format(
						"[AutoLoot][OVERLOAD] container %s: weight of %s is unknown; keeping it with the picker",
						Short(itemGuid),
						CharLabel(effectivePicker)
					)
				)
			end
		end
		Log(
			string.format(
				"[AutoLoot][ROUTE-EXPLICIT] Container %s -> picker %s",
				Short(itemGuid),
				CharLabel(effectivePicker)
			),
			true
		)
		return effectivePicker
	end

	LogPartyRoutingStats(effectivePicker)

	AutoLoot.LastRouteReason = nil
	local routing = AutoLoot.Routing
	local ctx = AutoLoot.RoutingContext
	local target = nil
	if routing and routing.Resolve and ctx then
		local ok, resolved = pcall(routing.Resolve, ctx, itemGuid, effectivePicker, cat, sIdLower, tmplLower, cfg)
		if ok then
			target = resolved
		end
		if not ok then
			Log("[AutoLoot][ROUTE-EXPLICIT-ERR] " .. tostring(resolved), true)
		end
	else
		Log("[AutoLoot][ROUTE-EXPLICIT-FALLBACK] Routing module/context missing; using inline rules", true)
	end

	if not (target and target ~= "") then
		target = ResolveExplicitFallback(itemGuid, effectivePicker, cat, sIdLower, tmplLower)
	end
	if not (target and target ~= "") then
		target = FindBestPartyMemberForItem(itemGuid, effectivePicker, cat, sIdLower, tmplLower, cfg)
	end
	target = (target and target ~= "" and target) or effectivePicker

	-- Overload guard: if the routed recipient cannot carry the item, walk the
	-- rest of the party in free-capacity order. If nobody fits and one member is
	-- already above capacity, that member becomes the overload sink; otherwise
	-- return nil so CollectItem leaves the item in the world instead of dropping
	-- it at the picker's feet. Settings books and containers returned above
	-- unchanged.
	local targetGuard = target and OverloadGuardEnabledFor(target) or false
	-- The engine also flags ordinary mod items as story items (seen in game:
	-- TOOL_Market_Wagon_Wheel_A, FUR_CraftingStation_Event_A), so a story flag
	-- must not switch the guard off entirely. Story items may be handed to a
	-- companion with free weight, but they are never left lying in the world:
	-- when nobody fits they stay with the routed holder, as before.
	local isStoryItem = false
	pcall(function()
		isStoryItem = (Osi.ItemIsStoryItem(itemGuid) == 1)
	end)
	local status = "ok"
	-- A disabled guard must leave a trace: otherwise an item that lands on a
	-- heavy character looks like a broken guard instead of a setting.
	if target and not targetGuard and not overloadGuardOffLogged then
		overloadGuardOffLogged = true
		Log(
			"[AutoLoot][OVERLOAD] capacity guard is disabled for the recipient; routed items go to the recipient unchanged",
			true
		)
	end
	if targetGuard and target then
		local primary = target
		local primaryKey = NormalizeGuid(primary) or primary
		local primaryExcluded = false
		if excludeSet then
			primaryExcluded = (excludeSet[primary] or excludeSet[primaryKey]) and true or false
		end

		local fits = false
		local info = nil
		if not primaryExcluded then
			-- CanCharacterCarryItem returns (fits, info), so pcall yields three
			-- values: ok, fits, info. Capturing only two made `info` a boolean
			-- and every routed item raised "attempt to index a boolean value".
			local okFit, fitResult, fitInfo = pcall(CanCharacterCarryItem, primary, itemGuid, amount)
			if not okFit then
				-- Never let a broken capacity check silently hand the item to
				-- an overloaded member: keep the legacy transfer, leave a trace.
				Log(
					string.format(
						"[AutoLoot][OVERLOAD] %s: capacity check failed for %s: %s; allowing transfer",
						Short(itemGuid),
						CharLabel(primary),
						tostring(fitResult)
					),
					true
				)
				fits = true
			else
				fits = (fitResult ~= false)
				info = fitInfo
			end
			if okFit and info and info.known and not fits then
				Log(
					string.format(
						"[AutoLoot][OVERLOAD] %s: %s cannot carry it (%.0f/%.0f g, item %.0f g)",
						Short(itemGuid),
						CharLabel(primary),
						info.carried or 0,
						info.capacity or 0,
						info.weight or 0
					),
					true
				)
			elseif okFit and info and info.known and fits then
				-- Near the limit the decision must be checkable from the log:
				-- "the item stayed on a heavy character" is otherwise
				-- indistinguishable from a guard that never looked.
				local slack = (info.capacity or 0) - (info.carried or 0) - (info.weight or 0)
				if slack < 30000 then
					Log(
						string.format(
							"[AutoLoot][OVERLOAD] %s: %s fits with %.0f g spare (%.0f+%.0f/%.0f g)",
							Short(itemGuid),
							CharLabel(primary),
							slack,
							info.carried or 0,
							info.weight or 0,
							info.capacity or 0
						),
						true
					)
				end
			end
		end

		if primaryExcluded or not fits then
			local ranked, rankedDetails =
				RankCandidatesForItem(itemGuid, effectivePicker, excludeSet, { amount = amount })
			local alternative = nil
			for _, g in ipairs(ranked) do
				local key = NormalizeGuid(g) or g
				if g ~= primary and key ~= primaryKey then
					alternative = g
					break
				end
			end
			if alternative then
				target = alternative
				local altInfo = rankedDetails and rankedDetails[alternative]
				if altInfo and altInfo.fits == false then
					-- A guard-off member is an explicit override, not free
					-- capacity. Keep the log honest.
					status = "overload-guard-off"
					Log(
						string.format(
							"[AutoLoot][OVERLOAD] %s: %s -> %s (carry guard disabled for recipient)",
							Short(itemGuid),
							CharLabel(primary),
							CharLabel(target)
						),
						true
					)
				else
					status = "overload-rerouted"
					Log(
						string.format(
							"[AutoLoot][OVERLOAD] %s: %s -> %s (free capacity fallback)",
							Short(itemGuid),
							CharLabel(primary),
							CharLabel(target)
						),
						true
					)
				end
			elseif isStoryItem then
				-- Quest safety: a story item is never left in the world, and it
				-- is never moved to an overload sink either.
				target = primary
				status = "overload-story-kept"
				LogOverloadLeft(
					itemGuid,
					string.format(
						"[AutoLoot][OVERLOAD] %s: story item, no free member; staying with %s",
						Short(itemGuid),
						CharLabel(primary)
					)
				)
			else
				-- If all normal candidates are full, route ordinary loot to a
				-- member who is already over capacity. This keeps the rest of
				-- the party from crossing the limit; a member who merely lacks
				-- room for this item is not a sink.
				local sink, sinkInfo = FindOverloadedSink(effectivePicker, excludeSet, { amount = amount })
				if sink then
					target = sink
					status = "overload-sink"
					Log(
						string.format(
							"[AutoLoot][OVERLOAD] %s: %s -> %s (overloaded sink, %.0f g over)",
							Short(itemGuid),
							CharLabel(primary),
							CharLabel(sink),
							sinkInfo and sinkInfo.excess or 0
						),
						true
					)
				else
					target = nil
					status = "overload"
					LogOverloadLeft(
						itemGuid,
						string.format(
							"[AutoLoot][OVERLOAD] %s: no party member can carry it; leaving it in the world",
							Short(itemGuid)
						)
					)
				end
			end
		end
	end

	local routeReason = AutoLoot.LastRouteReason or "legacy category router"
	if status == "overload" then
		routeReason = routeReason .. " | overloaded: no recipient"
	elseif status == "overload-story-kept" then
		routeReason = routeReason .. " | overloaded: story item kept"
	elseif status == "overload-rerouted" then
		routeReason = routeReason .. " | overload fallback"
	elseif status == "overload-guard-off" then
		routeReason = routeReason .. " | carry guard off"
	elseif status == "overload-sink" then
		routeReason = routeReason .. " | overloaded sink"
	end
	AutoLoot.LastRoute = {
		item = Short(itemGuid),
		guid = itemGuid,
		template = tmplLower,
		category = cat,
		picker = effectivePicker,
		target = target or "",
		overload = (status ~= "ok") or nil,
		reason = routeReason,
	}
	return target, status
end

-- Dependencies injected into Routing.lua. Keeping them in one table makes the
-- routing module testable with mocks and avoids exposing every helper globally.
AutoLoot.RoutingContext = {
	GetUniqueOwnerRecipient = GetUniqueOwnerRecipient,
	GetBestArcher = GetBestArcher,
	GetBestScrollRecipient = GetBestScrollRecipient,
	GetBestLuckyMember = GetBestLuckyMember,
	GetBestAttributeMember = GetBestAttributeMember,
	GetBestStrengthMember = GetBestStrengthMember,
	GetUndeadPartyMember = GetUndeadPartyMember,
	GetLivingPartyMember = GetLivingPartyMember,
	IsCharacterUndead = IsCharacterUndead,
	IsArrowCraftingComponent = IsArrowCraftingComponent,
	IsScrollItem = IsScrollItem,
	IsAlcoholItem = IsAlcoholItem,
	IsPoisonedFoodOrDrink = IsPoisonedFoodOrDrink,
	IsFoodOrDrink = IsFoodOrDrink,
	GetFoodTargetAttribute = GetFoodTargetAttribute,
	GetHighestLivingAttributeMember = GetHighestLivingAttributeMember,
	IsAccessoryForRouting = IsAccessoryForRouting,
	GetBestAccessoryMember = GetBestAccessoryMember,
	IsGrenadeItem = IsGrenadeItem,
	GetBestGrenadeMember = GetBestGrenadeMember,
	GetBestTreasurer = GetBestTreasurer,
	GetBestThief = GetBestThief,
	IsReadableBookOrNote = IsReadableBookOrNote,
	IsKeyItem = AutoLoot.ItemRules and AutoLoot.ItemRules.IsKeyItem,
	IsLockpickItem = AutoLoot.ItemRules and AutoLoot.ItemRules.IsLockpickItem,
	IsCraftingMaterial = IsCraftingMaterial,
	IsCraftingIngredient = function(guid, sIdLower, tmplLower)
		local rules = AutoLoot.ItemRules
		return rules and rules.IsCraftingIngredient and rules.IsCraftingIngredient(sIdLower, tmplLower) or false
	end,
	IsStrengthItem = IsStrengthItem,
	GetArmorRequiredAttribute = GetArmorRequiredAttribute,
	GetGearRequiredAttribute = GetGearRequiredAttribute,
	IsShieldItem = IsShieldItem,
	GetBestShieldMember = GetBestShieldMember,
	IsSkillbook = IsSkillbook,
	GetSkillbookRecipient = GetSkillbookRecipient,
	SetRouteReason = function(reason)
		AutoLoot.LastRouteReason = reason
	end,
	FindBestPartyMemberForItem = FindBestPartyMemberForItem,
	CharLabel = CharLabel,
	Short = Short,
	Log = Log,
}
if Ext and Ext.Utils and Ext.Utils.Print then
	Ext.Utils.Print("[AutoLoot] Routing context ready")
end

local function ItemInContainer(cg, ig, forceChar, exhaustive)
	if not cg or not ig then
		return false
	end
	local normIg = NormalizeGuid(ig) or ig
	if forceChar ~= nil then
		local list = GetContainerContents(cg, forceChar, exhaustive)
		for _, g in ipairs(list) do
			if g == ig or g == normIg then
				return true
			end
		end
		return false
	end
	local isChar = false
	pcall(function()
		if Osi.ObjectIsCharacter and Osi.ObjectIsCharacter(cg) == 1 then
			isChar = true
		elseif Osi.CharacterIsDead and Osi.CharacterIsDead(cg) == 1 then
			isChar = true
		end
	end)
	local list = GetContainerContents(cg, isChar, exhaustive)
	for _, g in ipairs(list) do
		if g == ig or g == normIg then
			return true
		end
	end
	return false
end

-- Items equipped on a corpse are part of the character entity, but the
-- inventory item list can expose them as loot. Looting them is what put
-- `_FTJ_*` / `_GEN_*` / `_Undead_*` NPC weapons into party inventories. Cache
-- the equipped set per corpse for a couple of seconds; scanning ten slots for
-- every item of a large corpse would be wasteful.
local EQUIPPED_SLOTS = {
	"Helmet",
	"Breast",
	"Leggings",
	"Boots",
	"Gloves",
	"Belt",
	"Ring",
	"Ring2",
	"Amulet",
	"Weapon",
	"Offhand",
	"Shield",
	"Wings",
	"Horns",
	"Overhead",
}
local equippedSets = {}
local EQUIPPED_SET_CACHE_MS = 2000

local function GetEquippedItemSet(charGuid, force)
	local norm = NormalizeGuid(charGuid) or charGuid
	local now = Ext.Utils.MonotonicTime()
	local cached = equippedSets[norm]
	if not force and cached and (now - cached.t) < EQUIPPED_SET_CACHE_MS then
		return cached.set
	end
	local set = {}
	for _, slot in ipairs(EQUIPPED_SLOTS) do
		local equipped = nil
		pcall(function()
			equipped = Osi.CharacterGetEquippedItem(norm, slot)
		end)
		if equipped and equipped ~= "" and not IsNullGuid(equipped) then
			set[NormalizeGuid(equipped) or equipped] = true
		end
	end
	-- Also ask the dedicated weapon/shield queries. Some item types are not
	-- returned by CharacterGetEquippedItem for every slot spelling; these two
	-- queries give the secondary check an independent path.
	pcall(function()
		local weapon = Osi.CharacterGetEquippedWeapon(norm)
		if weapon and weapon ~= "" and not IsNullGuid(weapon) then
			set[NormalizeGuid(weapon) or weapon] = true
		end
	end)
	pcall(function()
		local shield = Osi.CharacterGetEquippedShield(norm)
		if shield and shield ~= "" and not IsNullGuid(shield) then
			set[NormalizeGuid(shield) or shield] = true
		end
	end)
	equippedSets[norm] = { t = now, set = set }
	return set
end

local function PruneEquippedSets(now)
	now = now or Ext.Utils.MonotonicTime()
	for k, v in pairs(equippedSets) do
		if type(v) ~= "table" or type(v.t) ~= "number" or (now - v.t) > 60000 then
			equippedSets[k] = nil
		end
	end
end
_G.PruneEquippedSets = PruneEquippedSets
AutoLoot.PruneEquippedSets = PruneEquippedSets

local function IsItemEquippedOnCharacter(itemGuid, charGuid)
	if not itemGuid or not charGuid then
		return false
	end
	local set = GetEquippedItemSet(charGuid)
	return set[NormalizeGuid(itemGuid) or itemGuid] == true
end

local function MarkItemPickedUp(itemGuid)
	if itemGuid and itemGuid ~= "" then
		MarkDeadGuid(itemGuid)
		local norm = NormalizeGuid(itemGuid)
		if norm and norm ~= itemGuid then
			MarkDeadGuid(norm)
		end
	end
end

-- Also report whether the item is confirmed to still be at its source.
-- Only that state permits a fallback to a different destination.
local function SafeTransferItem(itemGuid, targetGuid, amount)
	if IsNullGuid(itemGuid) or IsNullGuid(targetGuid) or tostring(targetGuid):lower() == "s_player" then
		return false, false, false, false
	end
	amount = math.max(1, amount or 1)
	local normItem = NormalizeGuid(itemGuid) or itemGuid
	local normTarget = NormalizeGuid(targetGuid) or targetGuid
	-- ItemToInventory(item, item) is not a valid move. IsValidBagContainer also
	-- accepts cont_io_* items that ItemIsContainer rejects, so callers can pick
	-- the item itself as its category bag. Report that the item is still at the
	-- source so the caller can fall back to the character/treasurer.
	if normItem == normTarget then
		return false, false, true, false
	end
	local function ReadOwner()
		local ok, owner = pcall(Osi.GetInventoryOwner, normItem)
		if ok and not IsNullGuid(owner) then
			return true, NormalizeGuid(owner) or owner
		end
		return ok
	end
	local ownerKnown, source = ReadOwner()
	if source == normTarget then
		-- The item is already in the requested destination. It was not moved,
		-- but callers can distinguish this no-op from a failed transfer.
		return false, false, false, true
	end
	local existed, before = pcall(Osi.ObjectExists, normItem)
	local containerOk, container = pcall(Osi.ItemIsContainer, normTarget)
	local targetIsBag = containerOk and container == 1
	local function VerifyMove(mayHaveMerged)
		local read, owner = ReadOwner()
		if owner == normTarget then
			return true, false, false, false
		end
		if targetIsBag then
			-- GetInventoryOwner can report the top-level character for an item
			-- inside a bag, so the exhaustive containment check is the only
			-- reliable proof that the move landed in the target bag. If it
			-- reports true, the move succeeded regardless of what owner says.
			if ItemInContainer(normTarget, normItem, false, true) then
				return true, false, false, false
			end
		else
			local checked, inInventory = pcall(Osi.ItemIsInCharacterInventory, normItem, normTarget)
			if checked and (inInventory == 1 or inInventory == true) then
				return true, false, false, false
			end
		end
		local checked, after = pcall(Osi.ObjectExists, normItem)
		if mayHaveMerged and existed and before == 1 and checked and after == 0 then
			return true, true, false, false
		end
		local atSource = ownerKnown and read and owner == source and checked and after == 1
		if atSource and not source then
			local known, inInventory = pcall(Osi.ItemIsInInventory, normItem)
			atSource = known and inInventory == 0
		end
		return false, false, atSource, false
	end
	local ok, result = AutoLoot.RunItemInventoryMove(normItem, function()
		return Osi.ItemToInventory(normItem, normTarget, amount, 0, 0)
	end)
	local accepted = ok and result ~= false
	local moved, merged, atSource = VerifyMove(accepted)
	if not accepted and atSource and (itemGuid ~= normItem or targetGuid ~= normTarget) then
		ok, result = AutoLoot.RunItemInventoryMove(normItem, function()
			return Osi.ItemToInventory(itemGuid, targetGuid, amount, 0, 0)
		end)
		accepted = ok and result ~= false
		moved, merged, atSource = VerifyMove(accepted)
	end
	if moved or accepted then
		InvalidateCarriedWeight()
	end
	return moved, merged, atSource, false
end

-- Items that must never be moved by the automatic wares pipeline. Story and
-- quest items are the important case: reading a book or picking up a unique
-- quest object must not send it to another character's wares bag, where it
-- looks as if the item was deleted. Equipment is protected too: a client-side
-- wares flag (or a stale flag from an older build) must never teleport a
-- weapon or armour off the character who has it equipped or is using it.
local function IsWaresContainer(guid)
	local container = false
	pcall(function()
		container = Osi.ItemIsContainer(guid) == 1
	end)
	if not container then
		local ent = SafeGetItemEntity and SafeGetItemEntity(guid) or nil
		if ent then
			pcall(function()
				container = (ent.IsContainer == true)
			end)
		end
	end
	return container
		or (IsContainerLike and IsContainerLike(guid))
		or (IsValidBagContainer and IsValidBagContainer(guid))
		or (IsFlowerPotItem and IsFlowerPotItem(guid))
end

local function IsProtectedFromWaresTransfer(itemGuid, allowManual)
	if not itemGuid or itemGuid == "" then
		return false, nil
	end
	local norm = NormalizeGuid(itemGuid) or itemGuid

	if IsModSettingsBook and IsModSettingsBook(norm) then
		return true, "settings_book"
	end
	if IsPassionOfLucian and IsPassionOfLucian(norm) then
		return true, "quest_item"
	end

	local isStory = false
	pcall(function()
		isStory = (Osi.ItemIsStoryItem(norm) == 1)
	end)
	if isStory then
		return true, "story_item"
	end

	-- Some quest items are not flagged as story items but carry a quest tag.
	-- Never let the automatic wares pipeline move them to a trader bag.
	local taggedQuest = false
	pcall(function()
		if Osi.IsTagged then
			taggedQuest = Osi.IsTagged(norm, "QUEST") == 1
				or Osi.IsTagged(norm, "QUESTITEM") == 1
				or Osi.IsTagged(norm, "STORY") == 1
				or Osi.IsTagged(norm, "PLOT") == 1
		end
	end)
	if taggedQuest then
		return true, "quest_item"
	end

	if IsWaresContainer(norm) then
		local flowerPot = (IsFlowerPotItem and IsFlowerPotItem(norm)) or false
		local ok, _, empty = pcall(GetContainerContents, norm, false, true)
		if not ok or not empty then
			return true, "container_contents"
		end
		-- Empty flower pots are automatic sale goods. Other empty containers
		-- are allowed only when the player explicitly marked them as wares;
		-- non-empty containers are always protected because the native wares
		-- refresh can spill their contents.
		if not allowManual and not flowerPot then
			return true, "container"
		end
	end

	local isEquip = false
	pcall(function()
		isEquip = (Osi.ItemIsEquipable(norm) == 1)
	end)
	if not isEquip and IsEquipmentItem then
		pcall(function()
			isEquip = (IsEquipmentItem(norm) == true)
		end)
	end
	if isEquip and not allowManual then
		return true, "equipment"
	end

	-- Quest books are not always flagged as story items. The two "Dwarven
	-- Customs & Traditions" books in the tutorial are the reported case:
	-- reading them marked them as wares and immediately moved them away.
	local ent = SafeGetItemEntity(norm)
	local sId, tmpl, disp = "", "", ""
	if ent then
		pcall(function()
			sId = tostring(ent.StatsId or "")
		end)
		pcall(function()
			tmpl = tostring(ent.RootTemplate and ent.RootTemplate.Name or "")
		end)
		pcall(function()
			disp = tostring(ent.CustomDisplayName or ent.DisplayName or "")
		end)
	end
	-- DisplayName may be a localization handle rather than text. Resolve it
	-- when possible so the quest-book guard also works under non-English
	-- locales (the book is "Dwarven Customs & Traditions").
	if disp ~= "" and Ext.L10N and Ext.L10N.GetTranslatedString then
		local resolved = nil
		pcall(function()
			resolved = Ext.L10N.GetTranslatedString(disp, disp)
		end)
		if resolved and resolved ~= "" then
			disp = tostring(resolved)
		end
	end
	local combined = (sId .. " " .. tmpl .. " " .. disp):lower()
	local sIdLower = sId:lower()
	local tmplLower = tmpl:lower()

	-- Generic quest/plot/journal items and keys must never be sold
	-- automatically, even when the game did not set the story flag.
	if
		combined:find("quest", 1, true)
		or combined:find("plot", 1, true)
		or combined:find("story", 1, true)
		or combined:find("journal", 1, true)
	then
		return true, "quest_item"
	end
	if not allowManual then
		-- Readable notes, letters, paper and parchment are often quest-related
		-- but do not always carry the story flag. Keep them out of the automatic
		-- wares pipeline; a manual mark is still allowed.
		if
			combined:find("letter", 1, true)
			or combined:find("note", 1, true)
			or combined:find("paper", 1, true)
			or combined:find("parchment", 1, true)
			or combined:find("document", 1, true)
			or combined:find("diary", 1, true)
		then
			return true, "readable_note"
		end
	end
	if not allowManual then
		if
			sIdLower:match("^key_")
			or tmplLower:match("^key_")
			or sIdLower:find("_key_", 1, true)
			or tmplLower:find("_key_", 1, true)
		then
			return true, "key_item"
		end
		if AutoLoot.ItemRules and AutoLoot.ItemRules.IsKeyItem then
			local isKey = false
			pcall(function()
				isKey = AutoLoot.ItemRules.IsKeyItem(norm, nil, sIdLower, tmplLower) == true
			end)
			if isKey then
				return true, "key_item"
			end
		end
	end

	if
		(
			combined:find("dwarf", 1, true)
			or combined:find("dwarven", 1, true)
			or combined:find("дварф", 1, true)
			or combined:find("гном", 1, true)
		)
		and (
			combined:find("custom", 1, true)
			or combined:find("tradition", 1, true)
			or combined:find("обыча", 1, true)
			or combined:find("традиц", 1, true)
		)
	then
		return true, "quest_book"
	end

	return false, nil
end

local function BroadcastWaresState(itemGuid, ent, mark)
	pcall(function()
		local netId = ent and ent.NetID or nil
		local payload = Ext.Json.Stringify({
			NetID = netId,
			ItemGuid = itemGuid,
			Mark = (mark == true),
		})
		if Ext.Net and Ext.Net.BroadcastMessage then
			Ext.Net.BroadcastMessage("AutoLoot_SetWares", payload)
		elseif Ext.PostMessageToClient then
			local host = Osi.CharacterGetHostCharacter()
			if host and host ~= "" then
				Ext.PostMessageToClient(host, "AutoLoot_SetWares", payload)
			end
		end
	end)
end

-- Undo a wares mark. Used when a protected item was flagged by an older build
-- or by a client inventory action; clearing the flag keeps the item visible in the
-- normal inventory instead of the "For Sale" category.
local function ClearItemWaresState(itemGuid, reason)
	if not itemGuid or itemGuid == "" then
		return false
	end
	local norm = NormalizeGuid(itemGuid) or itemGuid

	if AutoLoot.MarkedWares then
		AutoLoot.MarkedWares[norm] = nil
	end
	if AutoLoot.WaresMarkedByMod then
		AutoLoot.WaresMarkedByMod[norm] = nil
	end

	local ent = SafeGetItemEntity(norm)
	local native = AutoLoot.NativeItem or _G.AutoLootNativeItem
	-- The native refresh removes/re-adds the item through ItemToInventory. For
	-- a bag that detaches the container and spills its whole contents, so never
	-- run it on a container. Clearing only the flags/tag is safe.
	local isContainer = IsWaresContainer(norm)
	local isEquipment = IsEquipmentItem and IsEquipmentItem(norm)
	if not isContainer and not isEquipment and native and type(native.SetMarkedAsWares) == "function" then
		pcall(native.SetMarkedAsWares, ent or norm, false)
	else
		if ent then
			pcall(function()
				ent.DontAddToHotbar = false
				ent.ForceClientSync = true
				-- Restore the normal "already in inventory" border for every
				-- item type; containers also need it to avoid a re-add spill.
				ent.InPartyInventory = true
			end)
			pcall(function()
				ent.DontAddToBottomBar = false
			end)
			pcall(function()
				if ent.Flags then
					ent.Flags["DontAddToBottomBar"] = false
				end
			end)
		end
	end
	pcall(function()
		Osi.ClearTag(norm, "PIP_ITEMTAGGING_WARES")
	end)

	BroadcastWaresState(norm, ent, false)
	if reason and AutoLoot.Log then
		AutoLoot.Log(
			string.format("[AutoLoot][WARES] cleared protected item %s (%s)", Short(norm), tostring(reason)),
			true
		)
	end
	return true
end

-- Items inside a bag can report the bag as their inventory owner. Walk up
-- through nested containers until we reach a party member, so per-character
-- settings (party sharing) are read from the actual character rather than a
-- container GUID that would fall back to default settings.
local function ResolveWaresOwner(itemGuid)
	local current = itemGuid
	local visited = {}
	while not IsNullGuid(current) and not visited[current] do
		visited[current] = true
		local parent = nil
		pcall(function()
			parent = Osi.GetInventoryOwner(current)
		end)
		current = NormalizeGuid(parent) or parent
		if not IsNullGuid(current) and IsPlayerOrPartyMember and IsPlayerOrPartyMember(current, true) then
			return current
		end
	end
end

-- Resolve the equipped state from the owner's actual equipment slots and the
-- dedicated weapon/shield queries. ItemGetEquipmentSlot returns the item's
-- static slot type and Item.Slot is the original inventory slot, so neither can
-- distinguish an equipped item from the same item in a backpack.
local function GetEquippedSlotValue(guid, item, force)
	if not guid or guid == "" then
		return nil
	end
	local norm = NormalizeGuid(guid) or guid
	-- Last-resort independent signal: an item currently in use by a character
	-- must not be moved by sorting or a manual wares transfer. Check it before
	-- owner resolution because equipped items may not report an inventory owner.
	local itemEnt = item or SafeGetItemEntity(guid)
	if itemEnt and itemEnt.InUseByCharacterHandle ~= nil then
		local inUse = itemEnt.InUseByCharacterHandle
		if inUse ~= 0 and inUse ~= "" then
			return norm
		end
	end
	local owner = nil
	pcall(function()
		owner = Osi.GetInventoryOwner(guid)
	end)
	if IsNullGuid(owner) then
		pcall(function()
			owner = Osi.ItemGetOwner(guid)
		end)
	end
	if IsNullGuid(owner) then
		return nil
	end
	local isCharacter = false
	pcall(function()
		isCharacter = (Osi.ObjectIsCharacter(owner) == 1)
	end)
	if not isCharacter then
		return nil
	end
	local set = GetEquippedItemSet(owner, force)
	if set[norm] == true or set[guid] == true then
		return norm
	end
end

local function GetWaresEquippedSlot(guid, item)
	-- Manual wares marking can happen immediately after equipping, so bypass
	-- the two-second equipped-set cache for this safety check.
	return GetEquippedSlotValue(guid, item, true)
end

local function TransferWaresItemToTreasurer(itemGuid, force, allowManual)
	local isReady = AutoLoot.WorldReady == true
	local hasLvl = (AutoLoot and AutoLoot.HasActiveLevel and AutoLoot.HasActiveLevel())
		or (_G.HasActiveLevel and _G.HasActiveLevel())
	if not isReady or not hasLvl then
		return false
	end
	if Ext.Osiris.IsCallable and not Ext.Osiris.IsCallable() then
		return false
	end

	if not itemGuid or itemGuid == "" then
		return false
	end
	local norm = NormalizeGuid(itemGuid) or itemGuid
	if (IsModSettingsBook and IsModSettingsBook(norm)) or (IsAutoLootTemplate and IsAutoLootTemplate(nil, norm)) then
		return false
	end
	local protected, protectReason = IsProtectedFromWaresTransfer(norm, allowManual)
	if protected then
		-- Equipment is left marked when the caller did not explicitly allow a
		-- manual wares transfer; an equipped item is still never moved below.
		-- it simply stays on its owner. Story/quest books are unmarked so they
		-- return to the normal inventory instead of the "For Sale" category.
		if protectReason ~= "equipment" then
			local marked = (AutoLoot.MarkedWares and AutoLoot.MarkedWares[norm])
				or (AutoLoot.IsItemMarkedAsWares and AutoLoot.IsItemMarkedAsWares(norm))
			if marked then
				ClearItemWaresState(norm, protectReason)
			end
		end
		return false
	end
	-- Server-side authority: only items that carry an actual wares mark may be
	-- moved. The client flag alone is not trusted; callers that accept a client
	-- request mark the item first via MarkItemAsWares.
	local marked = (AutoLoot.MarkedWares and AutoLoot.MarkedWares[norm])
		or (AutoLoot.IsItemMarkedAsWares and AutoLoot.IsItemMarkedAsWares(norm))
	if not marked then
		Log("[AutoLoot] Wares transfer skipped (not marked): " .. Short(norm))
		return false
	end
	local normOwner = ResolveWaresOwner(norm)
	if not normOwner then
		return false
	end
	local itEnt = SafeGetItemEntity(norm)
	if not itEnt and AutoLoot.NativeItem and AutoLoot.NativeItem.Get then
		pcall(function()
			itEnt = AutoLoot.NativeItem.Get(norm)
		end)
	end
	if not itEnt then
		return false
	end
	local amt = 1
	pcall(function()
		amt = itEnt.Amount or Osi.ItemGetAmount(norm) or 1
	end)
	amt = math.max(1, tonumber(amt) or 1)

	-- Let the treasurer selector see the actual item. Without it, the
	-- CapacityBlocksForRouting hook is a no-op and an overloaded high-Barter
	-- member wins, only for the later guard to leave the wares in place.
	local treasurer = (AutoLoot.GetBestTreasurer and AutoLoot.GetBestTreasurer(normOwner, norm, amt))
		or (_G.GetBestTreasurer and _G.GetBestTreasurer(normOwner, norm, amt))
		or (AutoLoot.GetPartyLeaderGuid and AutoLoot.GetPartyLeaderGuid())
	local normTreasurer = NormalizeGuid(treasurer)
	if IsNullGuid(normTreasurer) or tostring(normTreasurer):lower() == "s_player" then
		local players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
			or (_G.GetCachedPlayers and _G.GetCachedPlayers())
			or {}
		normTreasurer = nil
		local livingCheck = AutoLoot.IsLivingCurrentPartyMember or _G.IsLivingCurrentPartyMember
		for _, p in ipairs(players) do
			if not livingCheck or livingCheck(p) then
				normTreasurer = NormalizeGuid(p) or p
				break
			end
		end
		normTreasurer = normTreasurer or normOwner
	end
	if normOwner == normTreasurer then
		return true
	end
	local ownerCfg = AutoLoot.GetPlayerSettings(normOwner)
	if not force and ownerCfg and ownerCfg.SMART_PARTY_DISTRIBUTION == false then
		return false
	end

	local guard = OverloadGuardEnabledFor(normTreasurer)
	if guard and not CanCharacterCarryItem(normTreasurer, norm, amt) then
		-- Wares already have a home. If the selected trader is full, try the
		-- next fitting living party member before leaving them in place.
		local ranked, rankedDetails = nil, nil
		if AutoLoot.RankCandidatesForItem then
			ranked, rankedDetails = AutoLoot.RankCandidatesForItem(norm, normOwner, nil, { amount = amt })
		end
		if ranked then
			for _, candidate in ipairs(ranked) do
				local key = NormalizeGuid(candidate) or candidate
				if key ~= normOwner and key ~= normTreasurer then
					normTreasurer = key
					local info = rankedDetails and rankedDetails[key]
					if info and info.fits == false then
						Log(
							string.format(
								"[AutoLoot][OVERLOAD] wares %s: %s has the carry guard disabled; using it as the fallback recipient",
								Short(norm),
								Short(key)
							),
							true
						)
					end
					break
				end
			end
		end
		if not CanCharacterCarryItem(normTreasurer, norm, amt) and OverloadGuardEnabledFor(normTreasurer) then
			return false
		end
	end

	local equippedSlot = GetWaresEquippedSlot(norm, itEnt)
	if equippedSlot ~= nil then
		if not allowManual then
			return false
		end
		local ok = pcall(Osi.CharacterUnequipItem, normOwner, norm)
		if not ok or GetWaresEquippedSlot(norm, itEnt) ~= nil then
			return false
		end
	end
	local cfg = AutoLoot.GetPlayerSettings(normTreasurer)
	local targetBag = nil
	if cfg and cfg.SMART_BAG_SORTING == true then
		-- Never use the item being moved as its own destination bag. Empty
		-- purses/wares bags are valid containers and used to pass this check,
		-- which sent ItemToInventory(item, item).
		local bag = FindBagForCategory(normTreasurer, "junk", norm)
		if
			not IsNullGuid(bag)
			and bag ~= normTreasurer
			and (NormalizeGuid(bag) or bag) ~= norm
			and ResolveWaresOwner(bag) == normTreasurer
		then
			targetBag = bag
		end
	end

	local moved, merged, alreadyThere
	local atSource = true
	if targetBag then
		moved, merged, atSource, alreadyThere = SafeTransferItem(norm, targetBag, amt)
	end
	if not moved and atSource then
		moved, merged, atSource, alreadyThere = SafeTransferItem(norm, normTreasurer, amt)
	end
	if moved then
		if not merged and not alreadyThere then
			NoteMovedWeight(normTreasurer, norm, amt)
		end
		Log(
			string.format("[AutoLoot] Wares transferred to party trader %s: item %s", Short(normTreasurer), Short(norm))
		)
	elseif atSource and equippedSlot ~= nil and ResolveWaresOwner(norm) == normOwner then
		pcall(Osi.CharacterEquipItem, normOwner, norm)
	end
	return moved
end

-- Collect a character's top-level inventory and the contents of any bags
-- inside it (up to maxDepth). Wares audit/repair must see items inside bags;
-- the old top-level-only scan silently missed them.
local function CollectInventoryTree(rootGuid, maxDepth)
	local out = {}
	local seenItems = {}
	local visitedContainers = {}
	maxDepth = maxDepth or 2

	local function walk(ownerGuid, depth)
		if not ownerGuid or ownerGuid == "" or visitedContainers[ownerGuid] then
			return
		end
		visitedContainers[ownerGuid] = true

		local items
		if depth == 0 then
			items = (GetContainerContents and GetContainerContents(ownerGuid, true))
				or (AutoLoot.GetContainerContents and AutoLoot.GetContainerContents(ownerGuid, true))
				or {}
		else
			items = (GetContainerContents and GetContainerContents(ownerGuid, false))
				or (AutoLoot.GetContainerContents and AutoLoot.GetContainerContents(ownerGuid, false))
				or {}
		end

		for _, itemGuid in ipairs(items) do
			if itemGuid and itemGuid ~= "" and not seenItems[itemGuid] then
				seenItems[itemGuid] = true
				out[#out + 1] = itemGuid
				if depth < maxDepth then
					local isContainer = false
					pcall(function()
						isContainer = (Osi.ItemIsContainer(itemGuid) == 1)
					end)
					if isContainer then
						walk(itemGuid, depth + 1)
					end
				end
			end
		end
	end

	walk(rootGuid, 0)
	return out
end

AutoLoot.MarkedWares = AutoLoot.MarkedWares or {}

local function IsItemMarkedAsWares(itemGuid)
	if not itemGuid or itemGuid == "" then
		return false
	end
	local norm = NormalizeGuid(itemGuid) or itemGuid
	if AutoLoot.MarkedWares and AutoLoot.MarkedWares[norm] then
		return true
	end
	local itEnt = SafeGetItemEntity(norm)
	local native = AutoLoot.NativeItem or _G.AutoLootNativeItem
	if native and type(native.IsMarkedAsWares) == "function" then
		local ok, isW = pcall(native.IsMarkedAsWares, itEnt or norm)
		if ok and isW == true then
			return true
		end
	end
	return false
end
_G.IsItemMarkedAsWares = IsItemMarkedAsWares
AutoLoot.IsItemMarkedAsWares = IsItemMarkedAsWares

MarkItemAsWares = function(itemGuid, charGuid, itemEntity, force, allowManual)
	if not itemGuid or itemGuid == "" then
		return false
	end
	local norm = NormalizeGuid(itemGuid) or itemGuid
	if (IsModSettingsBook and IsModSettingsBook(norm)) or (IsAutoLootTemplate and IsAutoLootTemplate(nil, norm)) then
		return false
	end
	local protected = IsProtectedFromWaresTransfer(norm, allowManual)
	if protected then
		return false
	end

	local native = AutoLoot.NativeItem or _G.AutoLootNativeItem
	local itEnt = itemEntity or SafeGetItemEntity(norm)
	if not itEnt and native and type(native.Get) == "function" then
		pcall(function()
			itEnt = native.Get(norm)
		end)
	end
	if not itEnt then
		return false
	end

	-- Automatic wares must never mark containers: the native wares refresh
	-- detaches a container and can spill its contents. A manual mark may move an
	-- emptied container, but never a non-empty one.
	-- Explicit force is used only by the targeted auto-wares feature. It may be
	-- true (re-check the entity) or one of the narrow categories returned by
	-- ItemRules.ClassifyAutoWaresJunk. Never pass anything else here.
	local forceKind = nil
	if force == "tableware" or force == "gem" or force == "arrow" or force == "painting" then
		forceKind = force
	elseif force == true then
		local forceSId, forceTmpl = "", ""
		pcall(function()
			forceSId = tostring(itEnt.StatsId or "")
		end)
		pcall(function()
			if itEnt.RootTemplate and itEnt.RootTemplate.Name then
				forceTmpl = tostring(itEnt.RootTemplate.Name)
			end
		end)
		local rules = AutoLoot.ItemRules
		if rules and rules.ClassifyAutoWaresJunk then
			forceKind = rules.ClassifyAutoWaresJunk(forceSId:lower(), forceTmpl:lower())
		end
	end

	-- Equipment and consumables require a manual mark or an eligible junk rule.
	local isEquipmentProtected = (IsEquipmentItem and IsEquipmentItem(norm))
		or (AutoLoot.IsEquipmentItem and AutoLoot.IsEquipmentItem(norm))
		or GetWaresEquippedSlot(norm, itEnt) ~= nil
	local isConsumableProtected = (IsFishBoneItem and IsFishBoneItem(norm))
		or (AutoLoot.IsFishBoneItem and AutoLoot.IsFishBoneItem(norm))
		or (IsCupOrMugItem and IsCupOrMugItem(norm))
		or (AutoLoot.IsCupOrMugItem and AutoLoot.IsCupOrMugItem(norm))
		or (IsFoodOrDrink and IsFoodOrDrink(norm))
		or (AutoLoot.IsFoodOrDrink and AutoLoot.IsFoodOrDrink(norm))
	if (isEquipmentProtected and not allowManual) or (isConsumableProtected and not forceKind and not allowManual) then
		return false
	end

	AutoLoot.MarkedWares = AutoLoot.MarkedWares or {}
	-- Timestamp the entry so the 60 s reconciliation can distinguish a fresh
	-- mark from a stale marker left by a sold/untagged item.
	AutoLoot.MarkedWares[norm] = Ext.Utils.MonotonicTime()

	if AutoLoot.PlayerDropped then
		AutoLoot.PlayerDropped[norm] = nil
		AutoLoot.PlayerDropped[itemGuid] = nil
	end
	if AutoLoot.RecentlyRemovedFromPlayer then
		AutoLoot.RecentlyRemovedFromPlayer[norm] = nil
		AutoLoot.RecentlyRemovedFromPlayer[itemGuid] = nil
	end

	-- Suppress the ObjectWasTagged handler BEFORE calling native.SetMarkedAsWares
	-- or Osi.SetTag so a synchronous tag event cannot re-enter with allowManual=true.
	-- Keep a timestamp so a marker that never sees its event expires instead of
	-- swallowing a later genuine manual tag for the same GUID.
	AutoLoot.WaresMarkedByMod = AutoLoot.WaresMarkedByMod or {}
	AutoLoot.WaresMarkedByMod[norm] = Ext.Utils.MonotonicTime()

	-- Re-adding containers can spill them. Re-adding equipped gear can unequip
	-- it before the transfer path checks the owner's sharing and capacity.
	local nativeCalled = false
	if
		not IsWaresContainer(norm)
		and not isEquipmentProtected
		and native
		and type(native.SetMarkedAsWares) == "function"
	then
		nativeCalled = pcall(native.SetMarkedAsWares, itEnt, true)
	end
	-- Containers and equipped gear deliberately skip the native ItemToInventory
	-- refresh (it would spill/unequip them), but the inventory UI still needs
	-- the authoritative flags. There is no Osi.ItemSetWares binding in DOS2 DE.
	if itEnt then
		pcall(function()
			itEnt.DontAddToHotbar = true
			itEnt.ForceClientSync = true
			itEnt.InPartyInventory = false
		end)
		pcall(function()
			itEnt.DontAddToBottomBar = true
		end)
		pcall(function()
			if itEnt.Flags then
				itEnt.Flags["DontAddToBottomBar"] = true
			end
		end)
	end
	local alreadyTagged = false
	pcall(function()
		alreadyTagged = (Osi.IsTagged(norm, "PIP_ITEMTAGGING_WARES") == 1)
	end)
	local tagOk = alreadyTagged
	if not alreadyTagged then
		tagOk = pcall(function()
			Osi.SetTag(norm, "PIP_ITEMTAGGING_WARES")
		end)
	end
	-- Only keep the suppression marker when our own SetTag will emit an
	-- ObjectWasTagged event (or native refresh succeeded). If the tag was
	-- already present, clearing it prevents swallowing a genuine manual re-tag
	-- during the TTL window.
	if (alreadyTagged or not tagOk) and not nativeCalled then
		AutoLoot.WaresMarkedByMod[norm] = nil
	end

	-- The transfer rechecks sharing on the current inventory owner. Return it as
	-- a second value so callers can distinguish "marked" from "actually moved"
	-- without running the transfer a second time.
	local transferred = TransferWaresItemToTreasurer(norm, nil, allowManual)
	-- Keep the marker on failure: the ObjectWasTagged event from our own SetTag
	-- is still queued and must not re-enter as a genuine manual tag. The 10 s
	-- TTL in HandleWaresTag expires it if the event never arrives.

	-- Notify client
	pcall(function()
		local netId = itEnt.NetID
		local payload = Ext.Json.Stringify({ NetID = netId, ItemGuid = norm })
		if Ext.Net and Ext.Net.BroadcastMessage then
			Ext.Net.BroadcastMessage("AutoLoot_SetWares", payload)
		elseif Ext.PostMessageToClient then
			local host = Osi.CharacterGetHostCharacter()
			if host and host ~= "" then
				Ext.PostMessageToClient(host, "AutoLoot_SetWares", payload)
			end
		end
	end)

	return true, transferred == true
end

-- Wares marking paths that set PIP_ITEMTAGGING_WARES on the item should route
-- immediately. The client UI forwards explicit marks when the engine changes
-- only the client-side item flag.
local waresTagHandling = false
-- A marker is only meant to suppress the event caused by our own SetTag. If the
-- event never arrives, expire it so a later manual tag is processed normally.
local WARES_MARKED_BY_MOD_TTL = 10000
-- Reconciliation of the server-side wares table. There is no ObjectWasUntagged
-- event in DOS2 DE, so stale entries are removed once the native flag and tag
-- both confirm the item is no longer marked (or the item is gone).
local WARES_STALE_MIN_AGE = 10000

local function PruneWaresState(now)
	now = now or Ext.Utils.MonotonicTime()
	if AutoLoot.WaresMarkedByMod then
		for key, stamped in pairs(AutoLoot.WaresMarkedByMod) do
			if type(stamped) ~= "number" or (now - stamped) > WARES_MARKED_BY_MOD_TTL then
				AutoLoot.WaresMarkedByMod[key] = nil
			end
		end
	end
	if type(AutoLoot.MarkedWares) ~= "table" then
		return
	end
	for guid in pairs(AutoLoot.MarkedWares) do
		local norm = NormalizeGuid(guid) or guid
		local stamped = AutoLoot.MarkedWares[guid]
		local oldEnough = type(stamped) ~= "number" or (now - stamped) >= WARES_STALE_MIN_AGE
		if oldEnough then
			local destroyed = AutoLoot.SafeItemIsDestroyed and AutoLoot.SafeItemIsDestroyed(norm)
			local inInventory = AutoLoot.SafeItemIsInInventory and AutoLoot.SafeItemIsInInventory(norm)
			local nativeKnown, nativeMarked = false, false
			local native = AutoLoot.NativeItem or _G.AutoLootNativeItem
			if native and type(native.IsMarkedAsWares) == "function" then
				local it = SafeGetItemEntity(norm)
				local ok, value = pcall(native.IsMarkedAsWares, it or norm)
				if ok then
					nativeKnown = true
					nativeMarked = value == true
				end
			end
			local tagKnown, tagMarked = false, false
			pcall(function()
				local value = Osi.IsTagged(norm, "PIP_ITEMTAGGING_WARES")
				if value ~= nil then
					tagKnown = true
					tagMarked = value == 1
				end
			end)
			local stale = false
			if destroyed then
				stale = true
			elseif inInventory ~= nil then
				if nativeKnown and tagKnown and not nativeMarked and not tagMarked then
					stale = true
				end
			end
			if stale then
				AutoLoot.MarkedWares[guid] = nil
				if norm ~= guid then
					AutoLoot.MarkedWares[norm] = nil
				end
			end
		end
	end
end
AutoLoot.PruneWaresState = PruneWaresState
_G.PruneWaresState = PruneWaresState

local function HandleWaresTag(object, tag)
	if waresTagHandling or tag ~= "PIP_ITEMTAGGING_WARES" then
		return
	end
	if not object or object == "" then
		return
	end
	local norm = NormalizeGuid(object) or object
	-- Our own mark already ran the transfer explicitly. Consume the suppressed
	-- event so it cannot transfer the same item a second time. A stale marker
	-- (no event arrived) must not swallow a genuine manual tag.
	if AutoLoot.WaresMarkedByMod and AutoLoot.WaresMarkedByMod[norm] then
		local markedAt = AutoLoot.WaresMarkedByMod[norm]
		AutoLoot.WaresMarkedByMod[norm] = nil
		if type(markedAt) ~= "number" or (Ext.Utils.MonotonicTime() - markedAt) <= WARES_MARKED_BY_MOD_TTL then
			return
		end
	end
	local current = nil
	pcall(function()
		current = Osi.GetInventoryOwner(norm)
	end)
	-- Ignore world containers and dropped items; only a party inventory item
	-- may be transferred. This is the same ownership boundary as the network
	-- path.
	if not current or current == "" then
		return
	end
	local owner = NormalizeGuid(ResolveWaresOwner(norm))
	if not owner or owner == "" then
		return
	end
	if IsPlayerOrPartyMember and not IsPlayerOrPartyMember(owner, true) then
		return
	end
	-- A wares tag is a player-facing wares mark. Treat it as the explicit manual
	-- path even when AutoLoot previously recorded a MarkedWares entry for the
	-- same item. Automatic marking only uses safe junk categories, so this does
	-- not bypass the automatic equipment/key/food protections.
	local protected, protectReason = IsProtectedFromWaresTransfer(norm, true)
	if protected then
		-- The engine/client already moved the item to the For Sale category.
		-- Clear that visual mark; the item is never transferred. Container and
		-- equipment safety is handled inside ClearItemWaresState.
		pcall(ClearItemWaresState, norm, protectReason)
		return
	end
	local cfg = AutoLoot.GetPlayerSettings(owner)
	if cfg and cfg.SMART_PARTY_DISTRIBUTION == false then
		return
	end

	waresTagHandling = true
	local ok, err = pcall(function()
		AutoLoot.MarkedWares = AutoLoot.MarkedWares or {}
		AutoLoot.MarkedWares[norm] = Ext.Utils.MonotonicTime()
		TransferWaresItemToTreasurer(norm, nil, true)
	end)
	waresTagHandling = false
	if not ok then
		Log("[AutoLoot][WARES] tag transfer error for " .. Short(norm) .. ": " .. tostring(err))
	end
end

if Ext.Osiris and Ext.Osiris.RegisterListener then
	Ext.Osiris.RegisterListener("ObjectWasTagged", 2, "after", HandleWaresTag)
end

-- Targeted post-pickup wares. Runs immediately after a successful CollectItem,
-- independent of MARK_JUNK_AS_WARES, and only for the explicit categories in
-- ItemRules.ClassifyAutoWaresJunk (tableware, gems, paintings).
-- Transfer to the highest-Barter party member is performed by MarkItemAsWares
-- -> TransferWaresItemToTreasurer.
local function AutoMarkSelectedJunkAsWares(itemGuid, charGuid, sIdLower, tmplLower)
	if not itemGuid or itemGuid == "" then
		return false, nil
	end
	-- Respect both the global Config.lua switch and the per-character copy.
	-- Old saves may not contain the key at all: nil must default to enabled,
	-- so only an explicit false disables the feature.
	if CONFIG and CONFIG.AUTO_WARES_SELECTED_JUNK == false then
		return false, nil
	end
	local cfg = AutoLoot.GetPlayerSettings(charGuid)
	if cfg and cfg.AUTO_WARES_SELECTED_JUNK == false then
		return false, nil
	end
	-- MARK_JUNK_AS_WARES is the master switch shown on the main book page.
	-- Keep the specialized auto-wares pass behind it so turning the main
	-- toggle off really stops all automatic wares marking.
	if cfg and cfg.MARK_JUNK_AS_WARES == false then
		return false, nil
	end
	local rules = AutoLoot.ItemRules
	if not (rules and rules.ClassifyAutoWaresJunk) then
		return false, nil
	end

	local kind = rules.ClassifyAutoWaresJunk(sIdLower, tmplLower)

	-- Paintings whose StatsId/template uses only an art prefix, or whose name
	-- is a subject ("Пейзаж", "Натюрморт"), can still be recognised by the
	-- entity signals in Filters.IsPaintingItem (Stats.ObjectCategory, display
	-- name, tags). Only use that fallback when the pure classifier found
	-- nothing and the name is not a known quest painting.
	if not kind and IsPaintingItem then
		local okPaint, isPainting = pcall(IsPaintingItem, itemGuid, sIdLower, tmplLower)
		if
			okPaint
			and isPainting
			and not (rules.IsPaintingQuestText and rules.IsPaintingQuestText(sIdLower, tmplLower))
		then
			kind = "painting"
		end
	end
	if not kind then
		return false, nil
	end

	-- Basic arrows are ammunition, not vendor junk. Auto-selling an archer's
	-- only stack left ranged characters unable to attack.
	if kind == "arrow" then
		return false, nil
	end

	-- Quest/story wall art must never be force-marked as wares. The Passion of
	-- Lucian is protected by name as well as by the story flag because some
	-- placements do not set Osi.ItemIsStoryItem.
	if kind == "painting" then
		local isStory = false
		pcall(function()
			isStory = (Osi.ItemIsStoryItem(itemGuid) == 1)
		end)
		if isStory then
			return false, nil
		end
		if IsPassionOfLucian and IsPassionOfLucian(itemGuid, sIdLower, tmplLower) then
			return false, nil
		end
	end

	-- Already marked by the generic junk block or a previous manual mark: do
	-- not re-mark, but still make sure it reaches the wares/trader bag. This
	-- is the path that left bowls inside a companion's food bag.
	if IsItemMarkedAsWares(itemGuid) then
		local transferred = TransferWaresItemToTreasurer(itemGuid)
		return true, kind, transferred == true
	end

	local ok, transferred = MarkItemAsWares(itemGuid, charGuid, nil, kind)
	return ok == true, kind, transferred == true
end

CollectItem = function(itemGuid, charGuid, mode, isFromContainer, containerGuid)
	-- Collection stays suspended after a load until the player toggles an
	-- AutoLoot mode. This is the last line of defence for event-driven paths
	-- (containers, shovels) that bypass RunScan.
	if AutoLoot.CollectionArmed ~= true then
		return false
	end
	if not itemGuid or itemGuid == "" then
		return false
	end

	-- Event-driven collection paths (containers, shovels, corpse hooks) can
	-- reach CollectItem without IsValidPickupItem. Keep story items out of
	-- the automatic pipeline unless the player disabled the protection.
	local collectCfg = AutoLoot.GetPlayerSettings(charGuid)
	if collectCfg and collectCfg.PROTECT_STORY_ITEMS ~= false then
		local isStory = false
		pcall(function()
			isStory = (Osi.ItemIsStoryItem(itemGuid) == 1)
		end)
		if isStory then
			local tmplStory = nil
			pcall(function()
				tmplStory = Osi.GetTemplate(itemGuid)
			end)
			if not IsGoldItem(itemGuid, nil, tmplStory) then
				return false
			end
		end
	end

	if IsBuriedOrDirtMound(itemGuid) then
		return false
	end
	local norm = NormalizeGuid(itemGuid)
	if norm and norm ~= itemGuid and IsBuriedOrDirtMound(norm) then
		return false
	end
	if containerGuid and IsBuriedOrDirtMound(containerGuid) then
		return false
	end
	if AutoLoot.SafeItemIsDestroyed and AutoLoot.SafeItemIsDestroyed(itemGuid) then
		return false
	end

	if mode ~= MODE_STEAL then
		if IsItemForbiddenInNormalMode(itemGuid, charGuid, isFromContainer and containerGuid) then
			return false
		end
		if containerGuid and IsItemForbiddenInNormalMode(containerGuid, charGuid) then
			return false
		end
	end
	local tmpl = (AutoLoot.SafeGetTemplate and AutoLoot.SafeGetTemplate(itemGuid)) or ""
	local item = SafeGetItemEntity(itemGuid)
	local sId = (item and IsItemProxy(item)) and tostring(item.StatsId or "") or ""
	local isGold = IsGoldItem(itemGuid, sId, tmpl)

	-- Defence in depth: even if a scanner path bypasses Filters, a hidden NPC
	-- natural weapon must not be transferred into an inventory.
	local rulesItem = AutoLoot.ItemRules or _G.ItemRules
	if rulesItem and rulesItem.IsHiddenNpcTemplateItem and rulesItem.IsHiddenNpcTemplateItem(sId, tmpl) then
		Log("[AutoLoot][HIDDEN] skipped hidden NPC item " .. Short(itemGuid) .. " (" .. tostring(tmpl) .. ")", true)
		return false
	end

	-- Equipment slots are exposed by the corpse inventory list. Looting a
	-- corpse must not strip the gear it is wearing; this is the source of the
	-- `_FTJ_*` / `_GEN_*` / `_Undead_*` items that later filled a party bag.
	if not isGold and isFromContainer and containerGuid then
		local containerIsCharacter = false
		pcall(function()
			containerIsCharacter = (Ext.Entity.GetCharacter(containerGuid) ~= nil)
		end)
		if containerIsCharacter and IsItemEquippedOnCharacter(itemGuid, containerGuid) then
			Log("[AutoLoot][HIDDEN] skipped equipped item " .. Short(itemGuid) .. " on " .. Short(containerGuid), true)
			return false
		end
	end

	if not isGold then
		if not item and not isFromContainer then
			return false
		end
		if item and not IsItemProxy(item) then
			return false
		end
	end

	if isGold then
		local players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
			or (_G.GetCachedPlayers and _G.GetCachedPlayers())
			or AutoLoot.CachedPlayers
			or {}
		local treasurer = charGuid
		if not collectCfg or collectCfg.SMART_PARTY_DISTRIBUTION ~= false then
			treasurer = GetBestTreasurer(charGuid) or charGuid
		end
		if not treasurer or treasurer == "" or tostring(treasurer):lower() == "s_player" then
			treasurer = (AutoLoot.GetPartyLeaderGuid and AutoLoot.GetPartyLeaderGuid())
				or (_G.GetPartyLeaderGuid and _G.GetPartyLeaderGuid())
				or (players and players[1])
		end
		if not treasurer or tostring(treasurer):lower() == "s_player" then
			if players and players[1] and tostring(players[1]):lower() ~= "s_player" then
				treasurer = players[1]
			end
		end

		local amount = 1
		local okAmt, amt = pcall(function()
			return Osi.ItemGetAmount(itemGuid)
		end)
		if okAmt and type(amt) == "number" and amt > 0 then
			amount = amt
		elseif item and type(item.Amount) == "number" and item.Amount > 0 then
			amount = item.Amount
		end
		-- ItemGetGoldValue is the item's gold value, not its stack count. Never
		-- use it as the transfer amount: a valuable non-gold item or a gold
		-- stack whose amount is reported separately could over-transfer.
		if amount <= 0 then
			amount = 1
		end

		-- Move the original stack. Never mint a second stack when the
		-- inventory or balance cannot yet confirm what happened.
		local collected = SafeTransferItem(itemGuid, treasurer, amount)

		if collected then
			MarkItemPickedUp(itemGuid)
			pcall(function()
				Osi.PlaySound(treasurer, "UI_Game_Inventory_Coin_Big_Added")
			end)
			TryNotify(treasurer, "Gold (" .. tostring(amount) .. ")", "Common", itemGuid)
			return true
		else
			return false
		end
	end

	local amount = 1
	local okAmount, rawAmount = pcall(Osi.ItemGetAmount, itemGuid)
	if okAmount and tonumber(rawAmount) then
		amount = math.max(1, tonumber(rawAmount))
	end
	if amount <= 0 then
		amount = 1
	end
	local itemRarity = nil
	local isLuckyItem = false
	if item and IsItemProxy(item) then
		pcall(function()
			itemRarity = item.Rarity
			if item.Flags and item.Flags.LuckyFind then
				isLuckyItem = true
			end
		end)
	end
	if not isFromContainer then
		local inventoryState = AutoLoot.SafeItemIsInInventory(itemGuid)
		if inventoryState == nil or inventoryState == 1 then
			return true
		end
	end

	-- Smart routing: wares/junk go to the party treasurer when available.
	local sIdLower = sId:lower()
	local tmplLower = tostring(tmpl or ""):lower()
	local cfg = collectCfg
	local distributionOn = cfg and cfg.SMART_PARTY_DISTRIBUTION == true
	local cat = nil
	pcall(function()
		cat = DetermineItemCategory(itemGuid, sIdLower, tmplLower, cfg)
	end)

	local isJunk = (cat == "junk")
	if not isJunk and cfg and cfg.MARK_JUNK_AS_WARES and IsJunkItem(itemGuid) then
		isJunk = true
		cat = "junk"
	end
	if IsBodyPartItem(itemGuid, sIdLower, tmplLower) then
		isJunk = false
		if cat == "junk" then
			cat = "food"
		end
	end

	-- Containers are cargo, never junk/wares. Osi.ItemIsContainer can be
	-- unreliable for world containers, so use the same portable-container
	-- predicate that authorised the pickup.
	local isPortableContainerItem = false
	if cfg and cfg.PICKUP_PORTABLE_CONTAINERS and AutoLoot.IsPortableContainer then
		local okPC, resPC = pcall(AutoLoot.IsPortableContainer, itemGuid)
		isPortableContainerItem = okPC and resPC or false
	end
	if not isPortableContainerItem and IsContainerLike then
		local okCL, resCL = pcall(IsContainerLike, itemGuid, charGuid)
		isPortableContainerItem = okCL and resCL or false
	end
	local isFlowerPotItem = (IsFlowerPotItem and IsFlowerPotItem(itemGuid)) or false
	if isPortableContainerItem then
		isJunk = false
		if cat == "junk" and not isFlowerPotItem then
			cat = "misc"
		end
	end

	local players = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
		or (_G.GetCachedPlayers and _G.GetCachedPlayers())
		or AutoLoot.CachedPlayers
		or {}
	local effectivePicker = (charGuid and charGuid ~= "" and tostring(charGuid):lower() ~= "s_player" and charGuid)
		or (AutoLoot.GetPartyLeaderGuid and AutoLoot.GetPartyLeaderGuid())
		or (_G.GetPartyLeaderGuid and _G.GetPartyLeaderGuid())
		or (players and players[1])
	local recipientChar = effectivePicker or charGuid

	-- The routing scorers give a member who cannot carry this item zero
	-- priority (CapacityBlocksForRouting), so a rule picks the next fitting
	-- specialist instead of the picker and lets the guard reroute afterwards.
	-- Scoped routing context. The previous value is restored before any logging,
	-- so a router error can never leave a stale item behind for the next
	-- pickup, and a nested CollectItem call cannot clobber an outer decision.
	local savedRoutingItem = AutoLoot.RoutingItem
	local routingItem = {
		guid = itemGuid,
		amount = amount,
		-- Global switch only: each candidate's own guard is consulted when the
		-- destination is chosen, never the picker's setting.
		enabled = not (CONFIG and CONFIG.OVERLOAD_GUARD == false),
	}
	AutoLoot.RoutingItem = routingItem
	local okEx, best, exStatus =
		pcall(FindBestPartyMemberForItemEx, itemGuid, effectivePicker, cat, sIdLower, tmplLower, cfg, nil, amount)
	local routeError = (not okEx) and best or nil
	AutoLoot.RoutingItem = savedRoutingItem
	if routeError then
		Log("[AutoLoot][ROUTE-EXPLICIT-ERR] " .. tostring(routeError), true)
		if not distributionOn then
			return false
		end
		AutoLoot.RoutingItem = routingItem
		local okOld, oldBest =
			pcall(FindBestPartyMemberForItem, itemGuid, effectivePicker, cat, sIdLower, tmplLower, cfg)
		AutoLoot.RoutingItem = savedRoutingItem
		if okOld then
			best = oldBest
		end
	end

	-- Nobody in the party has capacity and no overloaded sink was found. Leave
	-- the item exactly where it is (world or container); the scanner retries
	-- after weight frees up. Do not fall through to the picker and do not mark
	-- it uncollectable.
	if okEx and best == nil and exStatus == "container-overload" then
		-- FindBestPartyMemberForItemEx already logged the specific container
		-- weight; leave it exactly where it is.
		return false
	end
	if okEx and best == nil and exStatus == "overload" then
		LogOverloadLeft(
			itemGuid,
			string.format(
				"[AutoLoot][OVERLOAD] item %s (%s) left in the world: no party member has capacity",
				Short(itemGuid),
				tostring(sId)
			)
		)
		return false
	end
	if best and best ~= "" and tostring(best):lower() ~= "s_player" then
		recipientChar = best
	end
	if not recipientChar or recipientChar == "" or tostring(recipientChar):lower() == "s_player" then
		recipientChar = effectivePicker
	end
	if not recipientChar or recipientChar == "" or tostring(recipientChar):lower() == "s_player" then
		if players and players[1] and tostring(players[1]):lower() ~= "s_player" then
			recipientChar = players[1]
		end
	end
	-- USER DIRECTIVE: No food may stay on an undead companion unless it is
	-- poisoned. Crafting ingredients are excluded: they belong to the picker
	-- even when the picker is undead. The predicate also excludes prepared
	-- meals, so those still follow the food rule.
	-- Containers, scrolls, potions and alcohol are not food for this rule.
	local isScrollLike = (cat == "scrolls") or (IsScrollItem and IsScrollItem(itemGuid, sIdLower, tmplLower))
	local isPotionLike = (cat == "potions") or sIdLower:find("potion", 1, true) or tmplLower:find("potion", 1, true)
	local isAlcoholLike = (IsAlcoholItem and IsAlcoholItem(itemGuid, sIdLower, tmplLower))
	local isContainerFood = false
	pcall(function()
		isContainerFood = (Osi.ItemIsContainer(itemGuid) == 1)
	end)
	if not isContainerFood and IsContainerLike then
		local ok, res = pcall(IsContainerLike, itemGuid, charGuid)
		if ok and res then
			isContainerFood = true
		end
	end
	if not isContainerFood then
		local cText = tostring(sIdLower or "") .. " " .. tostring(tmplLower or "")
		if
			cText:find("cont_", 1, true)
			or cText:find("barrel", 1, true)
			or cText:find("chest", 1, true)
			or cText:find("basket", 1, true)
			or cText:find("crate", 1, true)
			or cText:find("pouch", 1, true)
			or cText:find("backpack", 1, true)
			or cText:find("bucket", 1, true)
			or cText:find("cookingpot", 1, true)
			or cText:find("cooking_pot", 1, true)
		then
			isContainerFood = true
		end
	end
	local isRawFood = AutoLoot.ItemRules
		and AutoLoot.ItemRules.IsRawFoodIngredient
		and AutoLoot.ItemRules.IsRawFoodIngredient(sIdLower, tmplLower)
	local isFoodItem = distributionOn
		and not isContainerFood
		and not isRawFood
		and not isScrollLike
		and not isPotionLike
		and not isAlcoholLike
		and (IsFoodOrDrink and IsFoodOrDrink(itemGuid, sIdLower, tmplLower))
	local overloadStory = false
	pcall(function()
		overloadStory = (Osi.ItemIsStoryItem(itemGuid) == 1)
	end)
	if isFoodItem then
		local isPoisoned = (IsPoisonedFoodOrDrink and IsPoisonedFoodOrDrink(itemGuid, sIdLower, tmplLower))
		if isPoisoned then
			if not IsCharacterUndead(recipientChar) then
				local undeadTarget = GetUndeadPartyMember(recipientChar)
				if undeadTarget and undeadTarget ~= "" then
					recipientChar = undeadTarget
				end
			end
		else
			if IsCharacterUndead(recipientChar) then
				local foodAttr = GetFoodTargetAttribute and GetFoodTargetAttribute(itemGuid, cat, sIdLower, tmplLower)
				local livingTarget = nil
				if foodAttr and foodAttr ~= "Lucky" and foodAttr ~= "Tank" and GetHighestLivingAttributeMember then
					livingTarget = GetHighestLivingAttributeMember(recipientChar, foodAttr)
				elseif GetBalancedLivingFoodRecipient then
					livingTarget = GetBalancedLivingFoodRecipient(recipientChar)
				end
				if not livingTarget or livingTarget == "" then
					livingTarget = GetLivingPartyMember(recipientChar)
				end
				if livingTarget and livingTarget ~= "" then
					recipientChar = livingTarget
				end
			end
		end

		-- The food override may pick a member the router did not consider.
		-- Re-check capacity here so a full undead/living recipient cannot make
		-- the transfer silently fail; if nobody suitable has room, the item
		-- stays in the world. Story items keep their original recipient.
		if routingItem.enabled and not overloadStory and OverloadGuardEnabledFor(recipientChar) then
			local foodFits, foodInfo = CanCharacterCarryItem(recipientChar, itemGuid, amount)
			if not foodFits then
				local poisoned = (IsPoisonedFoodOrDrink and IsPoisonedFoodOrDrink(itemGuid, sIdLower, tmplLower))
				local foodOpts = {
					amount = amount,
					onlyLiving = not poisoned,
					onlyUndead = poisoned,
				}
				local ranked = RankCandidatesForItem(itemGuid, effectivePicker, nil, foodOpts)
				if poisoned and #ranked == 0 then
					-- No undead member has room: a living member is better than
					-- leaving poisoned food in the world. Allow any member for
					-- the overloaded-sink fallback below as well.
					foodOpts = { amount = amount }
					ranked = RankCandidatesForItem(itemGuid, effectivePicker, nil, foodOpts)
				end
				local replacement = nil
				for _, g in ipairs(ranked) do
					if g ~= recipientChar then
						replacement = g
						break
					end
				end
				if replacement then
					Log(
						string.format(
							"[AutoLoot][OVERLOAD] food %s: %s is full (%.0f/%.0f g) -> %s",
							Short(itemGuid),
							Short(recipientChar),
							(foodInfo and foodInfo.carried) or 0,
							(foodInfo and foodInfo.capacity) or 0,
							Short(replacement)
						),
						true
					)
					recipientChar = replacement
				else
					-- Food follows the same sink rule, but only a sink that
					-- satisfies the living/undead food restriction qualifies.
					local sink, sinkInfo = FindOverloadedSink(effectivePicker, nil, foodOpts)
					if sink then
						recipientChar = sink
						Log(
							string.format(
								"[AutoLoot][OVERLOAD] food %s: -> %s (overloaded sink, %.0f g over)",
								Short(itemGuid),
								Short(sink),
								sinkInfo and sinkInfo.excess or 0
							),
							true
						)
					else
						LogOverloadLeft(
							itemGuid,
							string.format(
								"[AutoLoot][OVERLOAD] food %s left in the world: no suitable member has capacity",
								Short(itemGuid)
							)
						)
						return false
					end
				end
			end
		end
	end

	if recipientChar ~= charGuid and recipientChar ~= effectivePicker then
		Log(
			string.format(
				"[AutoLoot] Smart distribution: item %s (%s) routed to %s (picker: %s, cat: %s)",
				Short(itemGuid),
				sId,
				Short(recipientChar),
				Short(charGuid),
				tostring(cat)
			),
			true
		)
	end

	local isFish = IsFishItem(itemGuid, sIdLower, tmplLower)
	local isModSettingsBookItem = (IsModSettingsBook and IsModSettingsBook(itemGuid, sIdLower, tmplLower))
		or sIdLower:find("autoloot_settings", 1, true)
		or tmplLower:find("autoloot_settings", 1, true)

	-- Bag sorting is a per-character setting. The routed recipient (and the
	-- owner of a party bag, when different) must have it enabled; using the
	-- picker's setting moved items into a companion's bags against that
	-- companion's choice.
	local function BagSortingEnabledFor(g)
		if not g or g == "" then
			return false
		end
		local c = AutoLoot.GetPlayerSettings and AutoLoot.GetPlayerSettings(g)
		return c ~= nil and c.SMART_BAG_SORTING == true
	end

	local recipientBagSorting = BagSortingEnabledFor(recipientChar)
	local targetBag = nil
	local targetBagOwner = nil
	if recipientBagSorting and not isFish and cat and not isModSettingsBookItem then
		local bag = FindBagForCategory(recipientChar, cat)
		if bag and bag ~= "" and bag ~= recipientChar then
			targetBag = bag
			targetBagOwner = recipientChar
			Log(
				string.format(
					"[AutoLoot] Bag search: found bag %s for category '%s' on %s",
					Short(targetBag),
					tostring(cat),
					Short(recipientChar)
				)
			)
		else
			-- USER DIRECTIVE: Ингредиенты НЕ переносятся в сумки других персонажей! Они остаются у подобравшего.
			local isMat = (cat == "materials")
				or (cat == "ingredients")
				or (IsCraftingMaterial and IsCraftingMaterial(itemGuid, sIdLower, tmplLower))
			-- Bags owned by other party members are only used when party
			-- distribution is enabled and the bag owner also enabled bag
			-- sorting; otherwise an item must never leave the picker's own
			-- inventory or enter a companion's bags.
			if not isMat and distributionOn then
				local partyBag, bagOwner = FindBagInParty(recipientChar, cat)
				if partyBag and partyBag ~= "" and partyBag ~= recipientChar and BagSortingEnabledFor(bagOwner) then
					-- Non-poisoned food must never go into an undead bag, and
					-- poisoned food must never go into a living member's bag.
					local isFoodItem = (cat == "food")
						or (IsFoodOrDrink and IsFoodOrDrink(itemGuid, sIdLower, tmplLower))
					local isPoisoned = (IsPoisonedFoodOrDrink and IsPoisonedFoodOrDrink(itemGuid, sIdLower, tmplLower))
					if
						isFoodItem
						and bagOwner
						and (
							(not isPoisoned and IsCharacterUndead(bagOwner))
							or (isPoisoned and not IsCharacterUndead(bagOwner))
						)
					then
						-- skip placing incompatible food in another member's bag
					else
						targetBag = partyBag
						targetBagOwner = bagOwner or recipientChar
						Log(
							string.format(
								"[AutoLoot] Bag search (party): found bag %s for category '%s' on %s",
								Short(targetBag),
								tostring(cat),
								Short(bagOwner or "")
							)
						)
					end
				end
			end
		end
	end

	local movedToBag = false

	-- A party bag may belong to a different member than the routed recipient.
	-- The inventory weight belongs to the bag owner, so do not accept the move
	-- if the owner has no free capacity.
	if targetBag and targetBagOwner and targetBagOwner ~= recipientChar and OverloadGuardEnabledFor(targetBagOwner) then
		local bagOwnerFits, bagOwnerInfo = CanCharacterCarryItem(targetBagOwner, itemGuid, amount)
		if bagOwnerFits == false then
			Log(
				string.format(
					"[AutoLoot][OVERLOAD] party bag %s belongs to %s, who cannot carry %s (%.0f/%.0f g); falling back to %s",
					Short(targetBag),
					Short(targetBagOwner),
					Short(itemGuid),
					bagOwnerInfo.carried or 0,
					bagOwnerInfo.capacity or 0,
					Short(recipientChar)
				),
				true
			)
			targetBag = nil
			targetBagOwner = nil
		end
	end

	-- Capture the weight before the move. When a stack merges, the item GUID
	-- disappears and the post-move weight read would otherwise be impossible.
	local movedWeightHint = nil
	if OverloadGuardEnabledFor(recipientChar) or (targetBagOwner and OverloadGuardEnabledFor(targetBagOwner)) then
		movedWeightHint = ItemInclusiveWeight(itemGuid, (GetItemUnitWeight(itemGuid) or 10000) * amount)
	end

	-- SafeTransferItem verifies the destination or a consumed stack for both paths.
	local collected, destroyed
	local atSource = true
	local alreadyThere = false
	if targetBag and targetBag ~= recipientChar then
		collected, destroyed, atSource, alreadyThere = SafeTransferItem(itemGuid, targetBag, amount)
		movedToBag = collected == true
	end
	if not collected and atSource == true then
		collected, destroyed, atSource, alreadyThere = SafeTransferItem(itemGuid, recipientChar, amount)
	end
	if alreadyThere then
		-- Already in the destination inventory; there is nothing to move, but
		-- this is not a transfer failure and must not be retried or logged.
		collected = true
	end
	item = nil

	if not collected and not destroyed then
		Log(
			string.format(
				"[AutoLoot][TRANSFER] verify failed item=%s recipient=%s",
				Short(itemGuid),
				Short(recipientChar)
			),
			true
		)
	end
	if distributionOn and not collected and atSource == true and not overloadStory then
		local failed = {}
		local function markFailed(g)
			if not g or g == "" then
				return
			end
			failed[g] = true
			failed[NormalizeGuid(g) or g] = true
		end
		markFailed(recipientChar)
		markFailed(targetBag)

		local retryOpts = { amount = amount }
		local retryPoisoned = false
		if isFoodItem then
			retryPoisoned = (IsPoisonedFoodOrDrink and IsPoisonedFoodOrDrink(itemGuid, sIdLower, tmplLower))
			retryOpts.onlyLiving = not retryPoisoned
			retryOpts.onlyUndead = retryPoisoned
		end
		local retryList = RankCandidatesForItem(itemGuid, effectivePicker, failed, retryOpts)
		if retryPoisoned and #retryList == 0 then
			-- No undead member has room for the retry; allow a living member
			-- rather than leaving the poisoned food in the world.
			retryOpts = { amount = amount }
			retryList = RankCandidatesForItem(itemGuid, effectivePicker, failed, retryOpts)
		end
		local attempts = 0
		for _, candidate in ipairs(retryList) do
			if attempts >= 3 then
				break
			end
			attempts = attempts + 1
			Log(
				string.format(
					"[AutoLoot][OVERLOAD] transfer to %s failed; retrying %s",
					Short(recipientChar),
					Short(candidate)
				),
				true
			)
			local moved, merged, stillAtSource = SafeTransferItem(itemGuid, candidate, amount)
			if moved then
				recipientChar = candidate
				collected, destroyed = true, merged
			end
			if moved or not stillAtSource then
				break
			end
		end
	end

	-- Keep the weight of this pickup visible to the capacity guard even when the
	-- inventory read has not caught up yet (see overloadMoved). Without it a
	-- whole pile collected in one scan is judged against the pre-batch weight.
	if collected and not alreadyThere then
		local weightOwner = recipientChar
		if movedToBag and targetBagOwner and targetBagOwner ~= "" then
			weightOwner = targetBagOwner
		end
		NoteMovedWeight(weightOwner, itemGuid, amount, movedWeightHint)
	end

	if collected then
		MarkItemPickedUp(itemGuid)
		if not destroyed then
			local identifyItem = function()
				local okIdentify, identified =
					pcall(AutoLoot.AutoIdentifyItem, itemGuid, recipientChar or charGuid, true)
				if not okIdentify then
					Log("[AutoLoot] Auto-identification failed for " .. Short(itemGuid) .. ": " .. tostring(identified))
				end
			end
			if ScheduleCheck then
				ScheduleCheck(200, identifyItem)
			else
				identifyItem()
			end
		end
		Log(
			string.format(
				"[AutoLoot] Picked up: %s (%s) for %s",
				Short(itemGuid),
				tostring(tmpl or ""),
				Short(recipientChar or charGuid)
			)
		)
		if isLuckyItem then
			pcall(function()
				Osi.PlaySound(charGuid, "UI_Game_LuckyFind")
				local luckyText = GetLuckyText()
				Osi.CharacterStatusText(charGuid, luckyText)
			end)
		end
		TryNotify(charGuid, sId, itemRarity, itemGuid)

		-- Mark Junk as Wares: if item is junk or tagged as junk by the game, tag it for quick selling
		local autoWares = (cfg == nil) or (cfg.MARK_JUNK_AS_WARES ~= false)
		local isJunkForWares = autoWares
			and (isFlowerPotItem or not isPortableContainerItem)
			and (
				(cat == "junk")
				or (IsGameJunkItem and IsGameJunkItem(itemGuid, sId, tmpl))
				or (IsJunkItem and IsJunkItem(itemGuid, sId, tmpl))
			)
		if isJunkForWares and not destroyed then
			local marked = MarkItemAsWares(itemGuid, charGuid)
			if marked then
				Log("Marked as wares (junk): " .. tostring(sId) .. " for " .. Short(charGuid))
			elseif isFlowerPotItem then
				Log(
					"[AutoLoot][WARES] flower pot kept in inventory (contents not drained or protected): "
						.. Short(itemGuid),
					true
				)
			end
		end

		-- Targeted auto-wares: plates/forks/bowls/dishes/platters, non-ruby
		-- gems and paintings (including subject-only names).
		-- Runs immediately after pickup, independently of the generic junk
		-- classifier, but still behind the MARK_JUNK_AS_WARES master switch.
		if not destroyed then
			local callOk, targetedOk, targetedKind, targetedTransferred =
				pcall(AutoMarkSelectedJunkAsWares, itemGuid, charGuid, sIdLower, tmplLower)
			if not callOk then
				Log("[AutoLoot][AUTO-WARES] error: " .. tostring(targetedOk))
				targetedOk, targetedKind, targetedTransferred = false, nil, false
			end
			if targetedKind and (not targetedOk or not isJunkForWares) then
				if targetedOk and targetedTransferred then
					local treasurer = GetBestTreasurer(charGuid) or charGuid
					Log(
						string.format(
							"[AutoLoot][AUTO-WARES] %s %s -> wares for %s",
							tostring(targetedKind),
							tostring(sId),
							Short(treasurer)
						)
					)
				elseif targetedOk then
					Log(
						string.format(
							"[AutoLoot][AUTO-WARES] %s %s marked as wares; transfer failed",
							tostring(targetedKind),
							tostring(sId)
						)
					)
				else
					Log(
						string.format(
							"[AutoLoot][AUTO-WARES] %s %s mark/transfer failed",
							tostring(targetedKind),
							tostring(sId)
						)
					)
				end
			end
		end
	else
		DebugLog(
			"fail_collect_" .. itemGuid,
			string.format("Item %s (%s) transfer failed", Short(itemGuid), tostring(tmpl or ""))
		)
	end
	return collected
end

GetContainerContents = function(entityGuid, isCharacter, exhaustive)
	local result, seen = {}, {}
	local mergeAllSources = (exhaustive == true)
	local confirmedSnapshot, observedEntry = false, false

	local function addItems(list)
		return pcall(function()
			for k, v in pairs(list) do
				observedEntry = true
				local g = nil
				if type(v) == "string" and #v >= 32 then
					g = NormalizeGuid(v) or v
				elseif type(v) == "number" and v ~= 0 then
					pcall(function()
						local it = Ext.Entity.GetItem(v)
						if it and it.MyGuid then
							g = NormalizeGuid(it.MyGuid) or tostring(it.MyGuid)
						end
					end)
				elseif type(v) == "userdata" then
					pcall(function()
						if v.MyGuid then
							g = NormalizeGuid(v.MyGuid) or tostring(v.MyGuid)
						end
					end)
					if not g and Ext.Entity and Ext.Entity.GetItem then
						local hInt = (Ext.Utils and Ext.Utils.HandleToInteger and Ext.Utils.HandleToInteger(v))
						if hInt and hInt ~= 0 then
							pcall(function()
								local it = Ext.Entity.GetItem(v)
								if it and it.MyGuid then
									g = NormalizeGuid(it.MyGuid) or tostring(it.MyGuid)
								end
							end)
						end
					end
				elseif type(k) == "string" and #k >= 32 then
					g = NormalizeGuid(k) or k
				elseif type(v) == "string" and v ~= "" then
					g = NormalizeGuid(v) or v
				end
				if g and #g == 36 and not seen[g] then
					seen[g] = true
					table.insert(result, g)
				end
			end
		end)
	end

	local function CollectFrom(obj)
		if not obj then
			return
		end
		-- 1. GetInventoryItemGuids (fastest, returns string GUIDs directly).
		local ok, list = pcall(function()
			return obj:GetInventoryItemGuids()
		end)
		local readGuids = ok and type(list) == "table" and addItems(list)
		-- 2. GetInventoryItems: a different binding that sometimes reports
		--    equipped slots or a bag's contents the first one omits. The merge is
		--    opt-in (`exhaustive`): weight and destructive operations need
		--    all sources; ordinary looting can use the first non-empty list.
		if #result > 0 and not mergeAllSources then
			return
		end
		ok, list = pcall(function()
			return obj:GetInventoryItems()
		end)
		local readItems = ok and type(list) == "table" and addItems(list)
		if #result > 0 and not mergeAllSources then
			return
		end
		-- 3. InventoryHandle -> ItemsBySlot can expose entries omitted by both bindings.
		local okH, invH = pcall(function()
			return obj.InventoryHandle
		end)
		if okH and invH and invH ~= 0 then
			if Ext.Utils.HandleToInteger and type(invH) == "userdata" then
				local okInt, asInt = pcall(Ext.Utils.HandleToInteger, invH)
				if okInt and asInt == 0 then
					return readGuids and readItems
				end
			end
			local okInv, inv = pcall(Ext.Entity.GetInventory, invH)
			if okInv and inv then
				local okSlots, slots = pcall(function()
					return inv.ItemsBySlot
				end)
				if okSlots and type(slots) == "table" then
					return addItems(slots)
				end
			end
			-- If ItemsBySlot is unavailable on this SE build, preserve
			-- confirmation when both independent inventory bindings succeeded.
			return readGuids and readItems
		end
		-- If no inventory handle is exposed, require both independent bindings.
		return readGuids and readItems
	end

	if isCharacter then
		local ch = SafeGetCharacterEntity(entityGuid)
		if ch then
			confirmedSnapshot = CollectFrom(ch) == true
		end
		if #result == 0 then
			local norm = NormalizeGuid(entityGuid)
			if norm and norm ~= entityGuid then
				local ch2 = SafeGetCharacterEntity(norm)
				if ch2 then
					confirmedSnapshot = CollectFrom(ch2) == true or confirmedSnapshot
				end
			end
		end
	else
		local ent = GetContainerEntity(entityGuid)
		if ent then
			confirmedSnapshot = CollectFrom(ent) == true
		end
		if #result == 0 then
			local norm = NormalizeGuid(entityGuid)
			if norm and norm ~= entityGuid then
				local ent2 = GetContainerEntity(norm)
				if ent2 then
					confirmedSnapshot = CollectFrom(ent2) == true or confirmedSnapshot
				end
			end
		end
	end

	return result, confirmedSnapshot and not observedEntry, confirmedSnapshot and (#result > 0 or not observedEntry)
end

local STUCK_NPC_LOOT_STATS = {
	undead_skeleton_ = true,
	animals_ = true,
	summon_ = true,
	ftj_animals_ = true,
	ftj_brutes_ = true,
	summon_cat_ = true,
}

local function GetStuckNpcLootStat(itemGuid)
	local item = SafeGetItemEntity(itemGuid)
	if not item then
		return nil
	end

	local candidates = {}
	pcall(function()
		candidates[#candidates + 1] = tostring(item.StatsId or "")
	end)
	pcall(function()
		candidates[#candidates + 1] = tostring(item.Stats and item.Stats.Name or "")
	end)
	pcall(function()
		candidates[#candidates + 1] = tostring(item.RootTemplate and item.RootTemplate.Name or "")
	end)
	pcall(function()
		candidates[#candidates + 1] = tostring(item.CurrentTemplate and item.CurrentTemplate.Name or "")
	end)

	for _, candidate in ipairs(candidates) do
		local normalized = candidate:lower():gsub("^_+", "")
		for prefix in pairs(STUCK_NPC_LOOT_STATS) do
			local start = normalized:find(prefix, 1, true)
			if start then
				return normalized:sub(start)
			end
		end
	end
	return nil
end

-- Read an engine flag from the item proxy or its template. Some item entities
-- expose flags directly, others only through Flags / RootTemplate.
local function GetStuckNpcLootFlag(item, flagName)
	if not item or not flagName then
		return nil
	end
	local value = nil
	pcall(function()
		if item[flagName] ~= nil then
			value = item[flagName]
		elseif item.Flags and item.Flags[flagName] ~= nil then
			value = item.Flags[flagName]
		elseif item.RootTemplate and item.RootTemplate[flagName] ~= nil then
			value = item.RootTemplate[flagName]
		elseif item.RootTemplate and item.RootTemplate.Flags and item.RootTemplate.Flags[flagName] ~= nil then
			value = item.RootTemplate.Flags[flagName]
		end
	end)
	return value
end

-- A prefix match alone is not proof that an item is unusable junk:
-- Keys can be identified by a KEY tag, a root-template IsKey flag, or their
-- stats/template name. Keep all three paths in one place so the stuck/hidden
-- cleanup cannot lose a key merely because the tag is absent.
local function IsKeyItemWithFallback(guid, item)
	local isKey = false
	pcall(function()
		isKey = Osi.IsTagged(guid, "KEY") == 1 or Osi.IsTagged(guid, "Key") == 1
	end)
	if isKey then
		return true
	end
	item = item or SafeGetItemEntity(guid)
	local sId = item and tostring(item.StatsId or ""):lower() or ""
	local tmpl = item and tostring(item.RootTemplate and item.RootTemplate.Name or ""):lower() or ""
	if AutoLoot.ItemRules and AutoLoot.ItemRules.IsKeyItem then
		local ok, result = pcall(AutoLoot.ItemRules.IsKeyItem, guid, nil, sId, tmpl)
		if ok and result == true then
			return true
		end
	end
	return sId:match("^key_") ~= nil
		or tmpl:match("^key_") ~= nil
		or sId:find("_key_", 1, true) ~= nil
		or tmpl:find("_key_", 1, true) ~= nil
end

-- undead_skeleton_sword_1h is a perfectly normal weapon. Only remove an item
-- when the engine explicitly marks it as both non-pickable and non-movable,
-- and never touch story items, keys, containers, destroyed items, equipment
-- currently worn by a character, or any equipable weapon/armor.
local function GetStuckNpcLootBlockReason(itemGuid)
	local item = SafeGetItemEntity(itemGuid)
	if not item then
		return "no_item_entity"
	end

	local isStory = false
	pcall(function()
		isStory = Osi.ItemIsStoryItem and Osi.ItemIsStoryItem(itemGuid) == 1
	end)
	if isStory then
		return "story_item"
	end

	if IsKeyItemWithFallback(itemGuid, item) then
		return "key_item"
	end

	local isContainer = false
	pcall(function()
		isContainer = Osi.ItemIsContainer and Osi.ItemIsContainer(itemGuid) == 1
	end)
	if isContainer then
		return "container"
	end

	local isDestroyed = false
	pcall(function()
		isDestroyed = Osi.ItemIsDestroyed and Osi.ItemIsDestroyed(itemGuid) == 1
	end)
	if isDestroyed then
		return "destroyed"
	end

	local isEquipable = false
	local isEquipped = false
	pcall(function()
		if Osi.ItemIsEquipable and Osi.ItemIsEquipable(itemGuid) == 1 then
			isEquipable = true
			isEquipped = GetEquippedSlotValue(itemGuid) ~= nil
		end
	end)
	if isEquipped then
		return "equipped"
	end
	if isEquipable then
		return "equipable"
	end

	local function isExplicitFalse(value)
		return value == false or value == 0
	end

	local canPick = GetStuckNpcLootFlag(item, "CanBePickedUp")
	local canMove = GetStuckNpcLootFlag(item, "CanBeMoved")
	if not isExplicitFalse(canPick) or not isExplicitFalse(canMove) then
		return string.format("not_stuck(pick=%s, move=%s)", tostring(canPick), tostring(canMove))
	end

	return nil
end

local function RemoveStuckNpcLootFromParty()
	local players = {}
	local seenPlayers = {}
	local function addPlayer(guid)
		if not guid or guid == "" then
			return
		end
		local normalized = NormalizeGuid(guid) or guid
		if #normalized == 36 and not seenPlayers[normalized] then
			seenPlayers[normalized] = true
			players[#players + 1] = normalized
		end
	end
	for _, guid in
		ipairs(
			(AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
				or (_G.GetCachedPlayers and _G.GetCachedPlayers())
				or {}
		)
	do
		addPlayer(guid)
	end
	if #players == 0 then
		pcall(function()
			addPlayer(Osi.CharacterGetHostCharacter())
		end)
	end
	if #players == 0 then
		local ok, characters = pcall(Ext.Entity.GetAllCharacters)
		if ok and characters then
			for _, character in pairs(characters) do
				local guid = character and (character.MyGuid or character.Guid)
				if guid then
					local isPartyMember = false
					pcall(function()
						isPartyMember = Osi.CharacterIsPlayer(guid) == 1 or Osi.CharacterIsPartyMember(guid) == 1
					end)
					if isPartyMember then
						addPlayer(guid)
					end
				end
			end
		end
	end
	local visited = {}
	local inspected = 0
	local matched = 0
	local skipped = 0
	local dryRunMatched = 0
	local removalAttempts = 0
	local removed = 0

	local function scanInventory(ownerGuid, isCharacter, depth)
		if depth > 8 or visited[ownerGuid] then
			return
		end
		visited[ownerGuid] = true

		local ok, items = pcall(GetContainerContents, ownerGuid, isCharacter)
		if not ok or type(items) ~= "table" then
			Log("[AutoLoot] Could not inspect inventory during stuck NPC loot cleanup: " .. tostring(ownerGuid))
			return
		end

		for _, itemGuid in ipairs(items) do
			inspected = inspected + 1
			local stat = GetStuckNpcLootStat(itemGuid)
			if stat then
				matched = matched + 1
				local blockReason = GetStuckNpcLootBlockReason(itemGuid)
				if blockReason then
					skipped = skipped + 1
					Log("[AutoLoot] Kept NPC loot " .. stat .. " in " .. tostring(ownerGuid) .. ": " .. blockReason)
				elseif CONFIG and CONFIG.STUCK_NPC_LOOT_DRY_RUN then
					dryRunMatched = dryRunMatched + 1
					Log(
						"[AutoLoot] DRY-RUN would remove inaccessible NPC loot "
							.. stat
							.. " from "
							.. tostring(ownerGuid)
					)
				else
					local okRemove, err = pcall(function()
						Osi.ItemRemove(itemGuid)
					end)
					if not okRemove then
						Log("[AutoLoot] Failed to remove inaccessible NPC loot " .. stat .. ": " .. tostring(err))
					else
						removalAttempts = removalAttempts + 1
						local okVerify, remainingItems = pcall(GetContainerContents, ownerGuid, isCharacter)
						local remains = false
						if okVerify and type(remainingItems) == "table" then
							for _, remainingGuid in ipairs(remainingItems) do
								if remainingGuid == itemGuid then
									remains = true
									break
								end
							end
						end
						if okVerify and type(remainingItems) == "table" and not remains then
							removed = removed + 1
							Log("[AutoLoot] Removed inaccessible NPC loot " .. stat .. " from " .. tostring(ownerGuid))
						else
							Log(
								"[AutoLoot] Removal not confirmed for inaccessible NPC loot "
									.. stat
									.. " from "
									.. tostring(ownerGuid)
							)
						end
					end
				end
			else
				local isContainer = false
				pcall(function()
					isContainer = Osi.ItemIsContainer(itemGuid) == 1
				end)
				if isContainer then
					scanInventory(itemGuid, false, depth + 1)
				end
			end
		end
	end

	for _, playerGuid in ipairs(players) do
		scanInventory(playerGuid, true, 0)
	end

	Log(
		string.format(
			"[AutoLoot] Stuck NPC loot cleanup complete: scanned %d player(s), inspected %d item(s), matched %d, kept %d, dry-run candidates %d, removal calls completed %d, verified removed %d",
			#players,
			inspected,
			matched,
			skipped,
			dryRunMatched,
			removalAttempts,
			removed
		)
	)
	return ((CONFIG and CONFIG.STUCK_NPC_LOOT_DRY_RUN) and dryRunMatched or removed)
end

-- Structural classification for items that are already in an inventory. The
-- explicit family list is the fast path; these checks catch a new junk family
-- without treating every `_`/`_FTJ_` template as junk. Only already-leaked items
-- use this (cleanup/scan), not the pickup filter.
local function GetItemStatEntry(statsId, template)
	local id = statsId
	if not id or id == "" then
		id = template
	end
	if not id or id == "" then
		return nil
	end
	local stat = nil
	pcall(function()
		stat = Ext.Stats.Get(id)
	end)
	return stat
end

local function GetHiddenNpcReason(statsId, template, itemGuid)
	local rules = AutoLoot.ItemRules or _G.ItemRules
	if rules and rules.IsHiddenNpcTemplateItem and rules.IsHiddenNpcTemplateItem(statsId, template) then
		return "npc-family"
	end

	local stat = GetItemStatEntry(statsId, template)
	if stat then
		local tab = nil
		pcall(function()
			tab = tostring(stat.InventoryTab or "")
		end)
		if tab and tab:lower() == "hidden" then
			return "inventory-tab-hidden"
		end
		-- ItemGroup == "EMPTY" is intentionally not used: too broad, can match real items.
	end

	local item = nil
	pcall(function()
		item = SafeGetItemEntity(itemGuid)
	end)
	if item and IsItemProxy(item) then
		local canMove = nil
		pcall(function()
			canMove = item.CanBeMoved
		end)
		local tmplLower = tostring(template or ""):lower()
		local sidLower = tostring(statsId or ""):lower()
		local internal = tmplLower:sub(1, 1) == "_"
			or sidLower:sub(1, 1) == "_"
			or tmplLower:sub(1, 1) == "-"
			or sidLower:sub(1, 1) == "-"
		if internal and canMove == false then
			return "internal-cannot-move"
		end
	end
	return nil
end
AutoLoot.GetHiddenNpcReason = GetHiddenNpcReason

-- Hidden NPC natural weapons (`_Animals_*`) already sitting in a party
-- inventory are invisible, cannot be dropped or equipped, and still count
-- toward carry weight. Delete them on load and on demand. Story items, keys and
-- containers are always kept; two bag levels are scanned.
local function RemoveHiddenNpcTemplateItemsFromParty(pickerGuid, dryRun)
	local enabled = not (CONFIG and CONFIG.REMOVE_ANIMAL_TEMPLATE_ITEMS == false)
	if enabled == false and not dryRun then
		Log("[AutoLoot][HIDDEN] cleanup disabled by REMOVE_ANIMAL_TEMPLATE_ITEMS")
		return 0
	end
	local rules = AutoLoot.ItemRules or _G.ItemRules
	if not (rules and rules.IsHiddenNpcTemplateItem) then
		return 0
	end

	local players, seen = {}, {}
	local function addPlayer(g)
		if not g or g == "" then
			return
		end
		local norm = NormalizeGuid(g) or g
		if #norm == 36 and not seen[norm] then
			seen[norm] = true
			players[#players + 1] = norm
		end
	end
	addPlayer(pickerGuid)
	pcall(function()
		local cached = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
			or (_G.GetCachedPlayers and _G.GetCachedPlayers())
			or {}
		for _, g in ipairs(cached) do
			addPlayer(g)
		end
	end)
	pcall(function()
		local party = (AutoLoot.GetPartyMembers and AutoLoot.GetPartyMembers(pickerGuid)) or {}
		for _, g in ipairs(party) do
			addPlayer(g)
		end
	end)
	if #players == 0 then
		pcall(function()
			addPlayer(Osi.CharacterGetHostCharacter())
		end)
	end

	local scanned, matched, removed, kept, wouldRemove = 0, 0, 0, 0, 0
	local function scanOwner(ownerGuid, isCharacter, depth)
		if depth > 2 then
			return
		end
		local ok, contents = pcall(GetContainerContents, ownerGuid, isCharacter)
		if not ok or type(contents) ~= "table" then
			return
		end
		for _, g in ipairs(contents) do
			scanned = scanned + 1
			local tmpl, sid = nil, nil
			pcall(function()
				tmpl = Osi.GetTemplate(g)
			end)
			pcall(function()
				local it = SafeGetItemEntity(g)
				if it and IsItemProxy(it) then
					sid = it.StatsId
				end
			end)
			local reason = GetHiddenNpcReason(sid, tmpl, g)
			if reason then
				matched = matched + 1
				local story, key, container, destroyed, equipped = false, false, false, false, false
				pcall(function()
					story = (Osi.ItemIsStoryItem(g) == 1)
				end)
				pcall(function()
					if Osi.ItemIsEquipable and Osi.ItemIsEquipable(g) == 1 then
						equipped = GetEquippedSlotValue(g) ~= nil
					end
				end)
				key = IsKeyItemWithFallback(g, SafeGetItemEntity(g))
				pcall(function()
					container = (Osi.ItemIsContainer(g) == 1)
				end)
				pcall(function()
					destroyed = (Osi.ItemIsDestroyed(g) == 1)
				end)
				if story or key or container or destroyed or equipped then
					kept = kept + 1
					Log(
						"[AutoLoot][HIDDEN] kept "
							.. Short(g)
							.. " ("
							.. tostring(tmpl)
							.. ", "
							.. tostring(reason)
							.. ") from "
							.. Short(ownerGuid)
							.. ": protected"
					)
				else
					if dryRun then
						wouldRemove = wouldRemove + 1
						Log(
							"[AutoLoot][HIDDEN] would remove "
								.. Short(g)
								.. " ("
								.. tostring(tmpl)
								.. ", "
								.. tostring(reason)
								.. ") from "
								.. Short(ownerGuid),
							true
						)
					else
						local okRemove, err = pcall(function()
							Osi.ItemRemove(g)
						end)
						local gone = false
						if okRemove then
							pcall(function()
								gone = (Osi.ObjectExists(g) == 0)
							end)
							if not gone then
								local still = false
								pcall(function()
									still = (Osi.ItemIsInInventory(g) == 1)
								end)
								gone = not still
							end
						end
						if gone then
							removed = removed + 1
							Log(
								"[AutoLoot][HIDDEN] removed "
									.. Short(g)
									.. " ("
									.. tostring(tmpl)
									.. ", "
									.. tostring(reason)
									.. ") from "
									.. Short(ownerGuid)
							)
						else
							kept = kept + 1
							Log(
								"[AutoLoot][HIDDEN] failed to remove "
									.. Short(g)
									.. " ("
									.. tostring(tmpl)
									.. ", "
									.. tostring(reason)
									.. ") from "
									.. Short(ownerGuid)
									.. ": "
									.. tostring(err or "still present")
							)
						end
					end
				end
			else
				-- Walk nested containers at any level; the depth limit at the
				-- top of scanOwner keeps this bounded to two bag levels.
				local isContainer = false
				pcall(function()
					isContainer = (Osi.ItemIsContainer(g) == 1)
				end)
				if isContainer then
					scanOwner(g, false, depth + 1)
				end
			end
		end
	end
	for _, g in ipairs(players) do
		scanOwner(g, true, 0)
	end
	Log(
		string.format(
			"[AutoLoot][HIDDEN] cleanup complete: players=%d scanned=%d matched=%d removed=%d kept=%d would=%d",
			#players,
			scanned,
			matched,
			removed,
			kept,
			wouldRemove
		)
	)
	if dryRun then
		return wouldRemove
	end
	return removed
end
AutoLoot.RemoveHiddenNpcTemplateItemsFromParty = RemoveHiddenNpcTemplateItemsFromParty
_G.RemoveHiddenNpcTemplateItemsFromParty = RemoveHiddenNpcTemplateItemsFromParty

-- Story/quest containers must never be opened or looted automatically. A
-- container can carry the story flag while its contents are ordinary items;
-- opening it may still advance a quest script or consume a one-shot trigger.
local function IsStoryContainer(itemGuid)
	if not itemGuid or itemGuid == "" then
		return false
	end
	local story = false
	pcall(function()
		story = (Osi.ItemIsStoryItem(itemGuid) == 1)
	end)
	if story then
		return true
	end
	local norm = NormalizeGuid(itemGuid)
	if norm and norm ~= itemGuid then
		pcall(function()
			story = (Osi.ItemIsStoryItem(norm) == 1)
		end)
	end
	return story
end

-- A container inside another party member's inventory belongs to that player.
-- Do not silently empty a co-op partner's bag just because someone else opened
-- the same container or because the event lost its opener.
local function IsContainerOwnedByOtherPartyMember(cg, g)
	if not cg or cg == "" or not g or g == "" then
		return false
	end
	local owner = nil
	pcall(function()
		owner = Osi.GetInventoryOwner(cg)
	end)
	local normOwner = NormalizeGuid(owner)
	local normG = NormalizeGuid(g)
	if not normOwner or normOwner == "" then
		return false
	end
	if normG and normOwner == normG then
		return false
	end
	return (IsPlayerOrPartyMember and IsPlayerOrPartyMember(normOwner)) == true
end

local function ExtractFromContainer(cg, g, mode, cfg, maxMs)
	if IsProtectedContainer(cg) then
		return 0, 0
	end
	if IsStoryContainer(cg) then
		return 0, 0
	end
	if IsContainerOwnedByOtherPartyMember(cg, g) then
		return 0, 0
	end
	local normCg = NormalizeGuid(cg)
	if normCg and normCg ~= cg and IsProtectedContainer(normCg) then
		return 0, 0
	end

	-- NEVER extract items from a locked container!
	if IsContainerLocked(cg) or (normCg and IsContainerLocked(normCg)) then
		return 0, 0
	end

	cfg = cfg or AutoLoot.GetPlayerSettings(g)

	if mode ~= MODE_STEAL then
		if
			IsItemForbiddenInNormalMode(cg, g) or (normCg and normCg ~= cg and IsItemForbiddenInNormalMode(normCg, g))
		then
			Log("skip owned container: " .. Short(cg))
			return 0, 0
		end
	end

	local count = 0
	local failed = 0
	local more = false
	local deadline = maxMs and (Ext.Utils.MonotonicTime() + maxMs) or nil
	local contents, _, confirmed = GetContainerContents(cg, false, true)
	if #contents == 0 and not confirmed and normCg and normCg ~= cg then
		contents, _, confirmed = GetContainerContents(normCg, false, true)
	end

	if #contents == 0 and confirmed then
		local rolled = LuckyCharmRolled[cg] or (normCg and LuckyCharmRolled[normCg])
		local opened = IsContainerOpened(cg) or (normCg and IsContainerOpened(normCg))
		if not rolled and not opened then
			local curTime = Ext.Utils.MonotonicTime()
			LuckyCharmRolled[cg] = curTime
			if normCg then
				LuckyCharmRolled[normCg] = curTime
			end
			pcall(GenerateFullTreasure, cg, g)
			if normCg and normCg ~= cg then
				pcall(GenerateFullTreasure, normCg, g)
			end
		end
		MarkContainerKnown(cg)
		contents, _, confirmed = GetContainerContents(cg, false, true)
		if #contents == 0 and not confirmed and normCg and normCg ~= cg then
			contents, _, confirmed = GetContainerContents(normCg, false, true)
		end
	end

	for _, cg2 in ipairs(contents) do
		-- A second inventory binding can still show an item already moved by Osiris.
		local ownerOk, owner = pcall(Osi.GetInventoryOwner, cg2)
		local inSource = not ownerOk or IsNullGuid(owner) or NormalizeGuid(owner) == normCg
		if inSource and IsValidPickupItem(cg2, g, mode, true, cfg, cg) then
			if CollectItem(cg2, g, mode, true, cg) then
				count = count + 1
			else
				failed = failed + 1
			end
			if deadline and Ext.Utils.MonotonicTime() >= deadline then
				more = true
				break
			end
		end
	end
	return count, confirmed and failed or math.max(failed, 1), more
end

local function IsWithinLootRadius(guid, charGuid, cfg, allowPortableMargin)
	local ok, x, y, z = pcall(Osi.GetPosition, guid)
	local playerOk, px, py, pz = pcall(Osi.GetPosition, charGuid)
	if not ok or not playerOk or not x or not y or not z or not px or not py or not pz then
		return false
	end
	local radius = cfg.RADIUS
	if allowPortableMargin and cfg.PICKUP_PORTABLE_CONTAINERS and IsPortableContainer(guid) then
		radius = radius + (CONFIG.NEARBY_CONTAINER_RADIUS or 4.0)
	end
	return (x - px) ^ 2 + (y - py) ^ 2 + (z - pz) ^ 2 <= radius ^ 2
end

local function ExtractNearbyContainer(cg, g, mode, cfg, maxMs)
	if IsProtectedContainer(cg) then
		return 0
	end
	if IsStoryContainer(cg) then
		return 0
	end
	local normCg = NormalizeGuid(cg)
	if normCg and normCg ~= cg and IsProtectedContainer(normCg) then
		return 0
	end
	if mode ~= MODE_STEAL then
		if
			IsItemForbiddenInNormalMode(cg, g) or (normCg and normCg ~= cg and IsItemForbiddenInNormalMode(normCg, g))
		then
			return 0
		end
	end
	local tmpl = tostring((AutoLoot.SafeGetTemplate and AutoLoot.SafeGetTemplate(cg)) or ""):lower()
	local isHinted = false
	for _, kw in ipairs(CONFIG.NEARBY_TEMPLATE_HINTS) do
		if tmpl:find(kw, 1, true) then
			isHinted = true
			break
		end
	end
	if not isHinted then
		return 0
	end
	local posOk, px, py, pz = pcall(Osi.GetPosition, cg)
	if not posOk or not px then
		return 0
	end
	local ok, items = pcall(Ext.Entity.GetItemGuidsAroundPosition, px, py, pz, CONFIG.NEARBY_CONTAINER_RADIUS)
	if not ok or not items then
		return 0
	end
	local count = 0
	local deadline = maxMs and (Ext.Utils.MonotonicTime() + maxMs) or nil
	for _, gi in pairs(items) do
		if gi ~= cg and IsWithinLootRadius(gi, g, cfg, false) then
			if IsValidPickupItem(gi, g, mode, false, cfg) then
				if CollectItem(gi, g, mode, false, nil) then
					count = count + 1
				end
				if deadline and Ext.Utils.MonotonicTime() >= deadline then
					return count, true
				end
			end
		end
	end
	return count, false
end

local function ExtractFromCharacter(tg, g, mode, cfg, maxMs)
	local isDead = false
	pcall(function()
		isDead = (Osi.CharacterIsDead(tg) == 1)
	end)
	if not isDead then
		return 0, false
	end
	cfg = cfg or AutoLoot.GetPlayerSettings(g)
	local count = 0
	local more = false
	local deadline = maxMs and (Ext.Utils.MonotonicTime() + maxMs) or nil
	local equippedItems = GetEquippedItemSet(tg, true)
	for _, gi in ipairs(GetContainerContents(tg, true)) do
		local itemGuid = NormalizeGuid(gi) or gi
		local isEquipped = equippedItems[itemGuid] == true or equippedItems[gi] == true
		pcall(function()
			if not isEquipped and Osi.ItemIsEquipable and Osi.ItemIsEquipable(gi) == 1 then
				isEquipped = GetEquippedSlotValue(gi) ~= nil
			end
		end)
		if not isEquipped then
			local item = SafeGetItemEntity(gi)
			local statsId = item and tostring(item.StatsId or ""):lower() or ""
			local template = ""
			pcall(function()
				template = tostring(Osi.GetTemplate(gi) or ""):lower()
			end)
			local isQuestItem = statsId:find("quest", 1, true) or template:find("quest", 1, true)
			if not isQuestItem and Osi.ItemIsStoryItem then
				pcall(function()
					isQuestItem = (Osi.ItemIsStoryItem(gi) == 1)
				end)
			end
			if not isQuestItem and IsProtectedWorldQuestItem then
				local okProt, protected = pcall(IsProtectedWorldQuestItem, gi, statsId, template, "")
				if okProt and protected then
					isQuestItem = true
				end
			end
			if isQuestItem then
				DebugLog(
					"npc_quest_" .. gi,
					string.format(
						"Item %s (%s) skipped: quest item in NPC inventory",
						Short(gi),
						statsId ~= "" and statsId or template
					)
				)
			elseif IsValidPickupItem(gi, g, mode, true, cfg) then
				if CollectItem(gi, g, mode, true, tg) then
					count = count + 1
				end
				if deadline and Ext.Utils.MonotonicTime() >= deadline then
					more = true
					break
				end
			end
		end
	end
	return count, more
end

function IsContainerOpened(g)
	local t = AutoLoot.OpenedContainers[g]
	if not t then
		return false
	end
	if (Ext.Utils.MonotonicTime() - t) > CONFIG.OPENED_CONTAINER_TTL then
		AutoLoot.OpenedContainers[g] = nil
		return false
	end
	return true
end
local function MarkContainerOpened(g)
	AutoLoot.OpenedContainers[g] = Ext.Utils.MonotonicTime()
end
local function IsEmptyMarked(g)
	local t = EmptyContainers[g]
	if not t then
		return false
	end
	if Ext.Utils.MonotonicTime() >= t then
		EmptyContainers[g] = nil
		ContainerAttempts[g] = nil
		return false
	end
	return true
end
local function MarkEmpty(g, delay)
	EmptyContainers[g] = Ext.Utils.MonotonicTime() + (delay or CONFIG.EMPTY_RECHECK_TTL)
	ContainerAttempts[g] = nil
end

local LEVEL_CONTAINER_APIS = {
	{
		name = "GetAllItemGuids",
		fn = function()
			return Ext.Entity.GetAllItemGuids()
		end,
	},
}

local function ExtractGuid(k, v)
	if type(k) == "string" and #k >= 32 then
		return k
	end
	if type(v) == "string" and #v >= 32 then
		return v
	end
	if type(v) == "table" then
		if type(v.GetGuid) == "function" then
			local ok, g = pcall(function()
				return v:GetGuid()
			end)
			if ok and type(g) == "string" and #g >= 32 then
				return g
			end
		end
		if type(v.Guid) == "string" and #v.Guid >= 32 then
			return v.Guid
		end
	end
	return nil
end

GenerateFullTreasure = function(guid, charGuid)
	if IsUncollectable(guid) then
		return false
	end
	if IsProtectedContainer(guid) then
		return false
	end
	local norm = NormalizeGuid(guid)
	if norm and norm ~= guid and IsProtectedContainer(norm) then
		return false
	end

	local e = GetContainerEntity(guid)
	local alreadyGen = false
	if e then
		pcall(function()
			if e.TreasureGenerated == true then
				alreadyGen = true
			end
			if e.Flags and (e.Flags.TreasureGenerated or e.Flags.WasOpened) then
				alreadyGen = true
			end
			if e.ItemFlags2 and e.ItemFlags2.TreasureGenerated then
				alreadyGen = true
			end
		end)
	end
	if alreadyGen or IsContainerOpened(guid) or (norm and IsContainerOpened(norm)) then
		local curTime = Ext.Utils.MonotonicTime()
		LuckyCharmRolled[guid] = curTime
		if norm then
			LuckyCharmRolled[norm] = curTime
		end
		return false
	end

	local tmpl = GetAnyTemplate(guid)

	local level = -1
	if tmpl then
		pcall(function()
			level = tmpl.TreasureLevel or -1
		end)
	end
	local usePartyLvl = false
	if tmpl then
		pcall(function()
			usePartyLvl = (tmpl.UsePartyLevelForTreasureLevel == true)
		end)
	end
	if usePartyLvl or level < 1 then
		local best = 0
		for _, pg in ipairs(GetCachedPlayers()) do
			local ch = SafeGetCharacterEntity(pg)
			if ch and ch.Stats and type(ch.Stats.Level) == "number" and ch.Stats.Level > best then
				best = ch.Stats.Level
			end
		end
		if best > 0 then
			level = best
		end
	end

	local beforeCount = GetContainerItemCount(guid)
	local genCount = 0
	local tablesSeen = {}

	local function runTreasureTable(tID)
		if type(tID) == "string" and tID ~= "" and not tablesSeen[tID] then
			tablesSeen[tID] = true
			local okGen = pcall(function()
				Osi.GenerateTreasure(guid, tID, level, charGuid)
			end)
			if okGen then
				genCount = genCount + 1
			end
		end
	end

	local function scanTables(obj)
		if not obj then
			return
		end
		pcall(function()
			if obj.TreasureTable then
				runTreasureTable(obj.TreasureTable)
			end
		end)
		pcall(function()
			local list = obj.Treasures
			if list then
				for _, t in pairs(list) do
					runTreasureTable(t)
				end
			end
		end)
		pcall(function()
			local list = obj.TradeTreasures
			if list then
				for _, t in pairs(list) do
					runTreasureTable(t)
				end
			end
		end)
	end

	-- 1. Scan item entity itself and its templates
	if e then
		scanTables(e)
		pcall(function()
			scanTables(e.CurrentTemplate)
		end)
		pcall(function()
			scanTables(e.RootTemplate)
		end)
	end

	-- 2. Scan template proxy
	if tmpl then
		scanTables(tmpl)
	end

	-- 3. Party Lucky Charm roll
	local lt = GetPartyLuckTable(charGuid)
	if lt then
		local beforeLuckCount = GetContainerItemCount(guid)
		pcall(function()
			Osi.GenerateTreasure(guid, lt, level, charGuid)
		end)
		genCount = genCount + 1
		local afterLuckCount = GetContainerItemCount(guid)
		if afterLuckCount > beforeLuckCount then
			pcall(function()
				Osi.PlaySound(charGuid, "UI_Game_LuckyFind")
				local luckyText = GetLuckyText()
				Osi.CharacterStatusText(charGuid, luckyText)
			end)
		end
	end

	local afterCount = GetContainerItemCount(guid)
	if afterCount > beforeCount then
		MarkContainerKnown(guid)
		pcall(function()
			if e then
				e.TreasureGenerated = true
				if e.Flags then
					e.Flags.TreasureGenerated = true
				end
				if e.ItemFlags2 then
					e.ItemFlags2.TreasureGenerated = true
				end
			end
		end)
	end
	local curTime = Ext.Utils.MonotonicTime()
	LuckyCharmRolled[guid] = curTime
	if norm then
		LuckyCharmRolled[norm] = curTime
	end

	return genCount > 0 or afterCount > beforeCount
end

local function HasConfirmedEmptyContents(guid)
	local _, empty = GetContainerContents(guid, false, true)
	return empty == true
end

local function LootContainerContents(guid, originalGuid, picker, mode, cfg)
	local batchMs = (CONFIG and CONFIG.CONTAINER_BATCH_MS) or 20
	local count, failed, more = ExtractFromContainer(guid, picker, mode, cfg, batchMs)
	if more then
		return count, failed, true
	end
	if count == 0 and failed == 0 and guid ~= originalGuid then
		count, failed, more = ExtractFromContainer(originalGuid, picker, mode, cfg, batchMs)
		if more then
			return count, failed, true
		end
	end
	if count == 0 and failed == 0 and cfg.SEARCH_CONTAINERS ~= false then
		local nearbyMore = nil
		count, nearbyMore = ExtractNearbyContainer(guid, picker, mode, cfg, batchMs)
		if nearbyMore then
			return count, failed, true
		end
	end
	return count, failed, false
end

local function RemoveConvertedPot(guid)
	local ok, exists = pcall(function()
		return Osi.ObjectExists(guid)
	end)
	local wasVisible = ok and exists == 1
	if not wasVisible and not SafeGetItemEntity(guid) then
		-- Absence from the current level does not prove the copy was deleted.
		local checked, destroyed = pcall(Osi.ItemIsDestroyed, guid)
		return checked and destroyed == 1
	end
	local _, confirmedEmpty = GetContainerContents(guid, false, true)
	if not confirmedEmpty then
		return false
	end
	pcall(function()
		Osi.ItemRemove(guid)
	end)
	ok, exists = pcall(Osi.ObjectExists, guid)
	if not ok then
		return false, true
	end
	return exists == 0 and (wasVisible or not SafeGetItemEntity(guid))
end

local function PickupPortableContainer(guid, picker, mode, cfg)
	-- If rollback was refused, retry cleanup first. Never construct another
	-- pot while the previous copy may still exist.
	local saveState = AutoLoot.GetSaveState()
	saveState.FlowerPotRollbacks = saveState.FlowerPotRollbacks or {}
	local rollbacks = saveState.FlowerPotRollbacks
	local key = NormalizeGuid(guid) or guid
	local leftover = rollbacks[key]
	if leftover then
		local leftoverGuid = type(leftover) == "table" and leftover.guid or leftover
		local expectedOwner = type(leftover) == "table" and leftover.recipient or nil
		local curOwner = ResolveWaresOwner(leftoverGuid)
		if expectedOwner and curOwner and curOwner ~= expectedOwner then
			-- The player moved or traded the spawned copy; never delete it.
			Log(
				"[AutoLoot][FLOWER] keeping rollback pot moved by player: " .. Short(leftoverGuid),
				true
			)
			rollbacks[key] = nil
		elseif not RemoveConvertedPot(leftoverGuid) then
			-- If the original pot is gone, the rollback can never be used
			-- again. Drop the stale entry so it does not persist in the save
			-- forever; keep it while the original still exists to avoid
			-- duplicating a non-empty pot.
			local sourceOk, sourceExists = pcall(Osi.ObjectExists, key)
			if sourceOk and sourceExists == 0 then
				rollbacks[key] = nil
			end
			return false
		else
			rollbacks[key] = nil
		end
	end
	if not IsValidPickupItem(guid, picker, mode, false, cfg) then
		return false
	end
	local guard = OverloadGuardEnabledFor(picker)
	if guard and cfg.SMART_PARTY_DISTRIBUTION == false and not CanCharacterCarryItem(picker, guid, 1) then
		return false
	end
	if CollectItem(guid, picker, mode, false, nil) then
		return true
	end
	if not (IsFlowerPotItem and IsFlowerPotItem(guid) and Ext.CreateItemConstructor) then
		return false
	end

	-- Construct from the root rather than copying the placed object's inventory.
	-- The new GUID lets us verify or roll back this specific item.
	local _, confirmedEmpty = GetContainerContents(guid, false, true)
	local sourceInventoryState = AutoLoot.SafeItemIsInInventory(guid)
	if
		sourceInventoryState == nil
		or sourceInventoryState ~= 0
		or not SafeGetItemEntity(guid)
		or not confirmedEmpty
	then
		return false
	end
	local template = AutoLoot.SafeGetTemplate(guid)
	if IsNullGuid(template) then
		return false
	end
	local recipient, status = FindBestPartyMemberForItemEx(guid, picker, "junk", "", template:lower(), cfg, nil, 1)
	if
		not recipient
		or (
			status ~= "overload-sink"
			and OverloadGuardEnabledFor(recipient)
			and not CanCharacterCarryItem(recipient, guid, 1)
		)
	then
		return false
	end
	local ok, spawned = pcall(function()
		local constructor = Ext.CreateItemConstructor(template)
		local pot = constructor and constructor:Construct()
		return pot and pot.MyGuid
	end)
	if not ok or IsNullGuid(spawned) then
		return false
	end
	local normRecipient = NormalizeGuid(recipient) or recipient
	rollbacks[key] = { guid = spawned, recipient = normRecipient }
	SafeTransferItem(spawned, recipient, 1)
	local sourceInventoryStateAfterSpawn = AutoLoot.SafeItemIsInInventory(guid)
	if ResolveWaresOwner(spawned) == normRecipient and sourceInventoryStateAfterSpawn == 0 then
		local removed, uncertain = RemoveConvertedPot(guid)
		if removed then
			rollbacks[key] = nil
			local autoWares = (cfg == nil) or (cfg.MARK_JUNK_AS_WARES ~= false)
			local transferred = false
			if autoWares then
				local _, tx = pcall(MarkItemAsWares, spawned, recipient)
				local newOwner = ResolveWaresOwner(spawned)
				transferred = (tx == true) and newOwner ~= nil and newOwner ~= normRecipient
			end
			if not transferred then
				NoteMovedWeight(recipient, spawned, 1)
			end
			return true
		end
		if uncertain then
			-- The original may already have been removed. Keep the copy.
			return false
		end
	end
	if RemoveConvertedPot(spawned) then
		rollbacks[key] = nil
	else
		Log("[AutoLoot][FLOWER] could not roll back conversion of " .. Short(guid), true)
	end
	InvalidateCarriedWeight()
	return false
end

local function IsItemInInventorySafe(guid)
	if not guid or guid == "" then
		return false
	end
	local inInventory = false
	pcall(function()
		inInventory = (Osi.ItemIsInInventory(guid) == 1)
	end)
	return inInventory
end

local openingFromScan
-- Failures seen in earlier slices of one large container. The scanner requeues
-- the container after a bounded slice; the final slice must still treat any
-- earlier failed transfer as a reason not to mark the container opened.
local containerBatchFailures = {}
function AutoLoot.ClearContainerBatchFailures()
	for k in pairs(containerBatchFailures) do
		containerBatchFailures[k] = nil
	end
end
_G.ClearContainerBatchFailures = AutoLoot.ClearContainerBatchFailures
local function ProcessContainer(guid, charGuid, mode, cfg)
	cfg = cfg or AutoLoot.GetPlayerSettings(charGuid)
	local workGuid = NormalizeGuid(guid)

	-- Containers already in an inventory are handled by the inventory/sorting
	-- paths. Opening a backpack must never start a world-container loot pass.
	if IsItemInInventorySafe(guid) or (workGuid and workGuid ~= guid and IsItemInInventorySafe(workGuid)) then
		return 0
	end

	if IsProtectedContainer(workGuid) then
		return 0
	end
	if workGuid ~= guid and IsProtectedContainer(guid) then
		return 0
	end
	if IsStoryContainer(guid) or (workGuid and workGuid ~= guid and IsStoryContainer(workGuid)) then
		return 0
	end
	if IsContainerOwnedByOtherPartyMember(workGuid or guid, charGuid) then
		return 0
	end

	if mode ~= MODE_STEAL and IsItemForbiddenInNormalMode(workGuid, charGuid) then
		DebugLog(
			"owned_container_" .. tostring(workGuid),
			"Container " .. Short(workGuid) .. " skipped: owned in normal mode"
		)
		return 0
	end

	local isUsefulBarrel = cfg.PICKUP_USEFUL_BARRELS and IsUsefulBarrel and IsUsefulBarrel(workGuid)
	if isUsefulBarrel then
		if IsValidPickupItem(workGuid, charGuid, mode, false, cfg) then
			if CollectItem(workGuid, charGuid, mode, false, nil) then
				return 1
			end
		end
		return 0
	end

	local isPortable = cfg.PICKUP_PORTABLE_CONTAINERS and IsPortableContainer(workGuid)
	if cfg.GROUND_ONLY then
		return 0
	end
	if cfg.SEARCH_CONTAINERS == false then
		if isPortable and not IsContainerLocked(guid) and not IsContainerLocked(workGuid) then
			return PickupPortableContainer(workGuid, charGuid, mode, cfg) and 1 or 0
		end
		return 0
	end

	if cfg.PICKUP_PORTABLE_CONTAINERS then
		local nowP = Ext.Utils.MonotonicTime()
		AutoLoot.PortableLogAt = AutoLoot.PortableLogAt or {}
		local lastP = AutoLoot.PortableLogAt[workGuid]
		if not lastP or (nowP - lastP) > 10000 then
			AutoLoot.PortableLogAt[workGuid] = nowP
			local pIt = SafeGetItemEntity(workGuid)
			local pTmpl = SafeGetTemplate(workGuid)
			local pPick = pIt and pIt.CanBePickedUp
			local pFlags = pIt and pIt.Flags and pIt.Flags.CanBePickedUp
			local pCont = false
			local pEquip = false
			local pInv = 0
			pcall(function()
				pCont = (Osi.ItemIsContainer(workGuid) == 1)
				pEquip = (Osi.ItemIsEquipable(workGuid) == 1)
				pInv = Osi.ItemIsInInventory(workGuid) or 0
			end)
			Log(
				string.format(
					"[AutoLoot][PORTABLE] %s tmpl=%s canPick=%s flags=%s cont=%s equip=%s inInv=%s -> %s",
					Short(workGuid),
					pTmpl,
					tostring(pPick),
					tostring(pFlags),
					tostring(pCont),
					tostring(pEquip),
					tostring(pInv),
					tostring(isPortable)
				)
			)
		end
	end

	local alreadyProcessed = IsContainerOpened(guid)
		or IsEmptyMarked(guid)
		or IsContainerOpened(workGuid)
		or IsEmptyMarked(workGuid)
	if alreadyProcessed then
		containerBatchFailures[workGuid] = nil
		if
			isPortable
			and HasConfirmedEmptyContents(workGuid)
			and PickupPortableContainer(workGuid, charGuid, mode, cfg)
		then
			Log("Collected container/barrel: " .. Short(workGuid) .. " for " .. Short(charGuid))
			return 1
		end
		return 0
	end

	local isLocked = IsContainerLocked(guid) or (workGuid and IsContainerLocked(workGuid))
	local justUnlocked = false
	if isLocked then
		-- CanUnlockContainer enforces STEAL mode or the explicit
		-- UNLOCK_IN_NORMAL_MODE setting; do not duplicate that policy here.
		local unlocked = CanUnlockContainer(workGuid or guid, charGuid, mode, cfg)
		if not unlocked then
			return 0 -- Container is locked and cannot be unlocked; DO NOT LOOT!
		end
		justUnlocked = true
	end

	if not justUnlocked and (IsContainerLocked(guid) or (workGuid and IsContainerLocked(workGuid))) then
		return 0 -- Still locked; DO NOT LOOT!
	end

	local previous = openingFromScan
	openingFromScan = workGuid
	pcall(Osi.ItemOpen, workGuid)
	openingFromScan = previous
	MarkContainerKnown(workGuid)

	if justUnlocked then
		pcall(GenerateFullTreasure, workGuid, charGuid)
	end

	local extracted, failed, more = LootContainerContents(workGuid, guid, charGuid, mode, cfg)
	local pendingFailed = (containerBatchFailures[workGuid] or 0) + (failed or 0)
	if pendingFailed > 0 then
		containerBatchFailures[workGuid] = pendingFailed
	end
	if more then
		-- Keep the container retryable and let the scanner requeue this entry.
		-- No opened/empty marker may be written until the final slice.
		return extracted, true
	end
	failed = pendingFailed
	containerBatchFailures[workGuid] = nil
	if failed > 0 then
		ContainerAttempts[workGuid] = nil
		EmptyContainers[workGuid] = nil
		return extracted
	end

	local empty = HasConfirmedEmptyContents(workGuid)
	if extracted == 0 and empty and (justUnlocked or not ContainerAttempts[workGuid]) then
		for _, d in ipairs({ CONFIG.OPEN_RECHECK_DELAY, CONFIG.OPEN_RECHECK_DELAY * 3 }) do
			ScheduleCheck(d, function()
				if AutoLoot.CollectionArmed ~= true or AutoLoot.State[charGuid] ~= mode then
					return
				end
				if not IsPlayerOrPartyMember(charGuid, true) then
					return
				end
				if IsContainerOpened(workGuid) or IsEmptyMarked(workGuid) then
					return
				end
				local currentCfg = AutoLoot.GetPlayerSettings(charGuid)
				if
					currentCfg.GROUND_ONLY
					or currentCfg.SEARCH_CONTAINERS == false
					or not IsWithinLootRadius(workGuid, charGuid, currentCfg, true)
				then
					return
				end
				local late, lateFailed = ExtractFromContainer(
					workGuid,
					charGuid,
					mode,
					currentCfg,
					(CONFIG and CONFIG.CONTAINER_BATCH_MS) or 20
				)
				if late > 0 or lateFailed > 0 then
					ContainerAttempts[workGuid] = nil
					EmptyContainers[workGuid] = nil
				end
				if late > 0 and lateFailed == 0 and HasConfirmedEmptyContents(workGuid) then
					MarkContainerOpened(workGuid)
				end
			end)
		end
	end

	if not isPortable and cfg.PICKUP_PORTABLE_CONTAINERS then
		-- Re-evaluate after opening/extraction. Several world containers only
		-- become pickable once their contents have been removed.
		local okP, resP = pcall(IsPortableContainer, workGuid)
		if okP then
			isPortable = resP
		end
	end

	local pickedUp = isPortable and empty and PickupPortableContainer(workGuid, charGuid, mode, cfg)
	if pickedUp or (extracted > 0 and empty) then
		containerBatchFailures[workGuid] = nil
		MarkContainerOpened(workGuid)
		ContainerAttempts[workGuid] = nil
		EmptyContainers[workGuid] = nil
		MarkContainerKnown(workGuid)
	elseif not empty then
		-- A confirmed pass found no failed pickups. Filtered contents can
		-- remain; revisit soon so other pickers or changed settings can loot.
		containerBatchFailures[workGuid] = nil
		MarkEmpty(workGuid, CONFIG.SCAN_INTERVAL_CONTAINER * 4)
	elseif not justUnlocked then
		containerBatchFailures[workGuid] = nil
		local n = (ContainerAttempts[workGuid] or 0) + 1
		ContainerAttempts[workGuid] = n
		if n >= CONFIG.EMPTY_RECHECK_ATTEMPTS then
			MarkEmpty(workGuid)
		end
	end
	return extracted + (pickedUp and 1 or 0)
end

local function OnContainerOpenedDelayed(cg, opener)
	if AutoLoot.CollectionArmed ~= true then
		return 0
	end
	if IsItemInInventorySafe(cg) then
		return 0
	end
	if IsProtectedContainer(cg) then
		return 0
	end
	if IsStoryContainer(cg) then
		return 0
	end
	local g = opener
	if not g or g == "" or tostring(g):lower() == "s_player" then
		g = GetAnyActivePlayerGuid()
	end
	if not IsPlayerOrPartyMember(g, true) then
		return 0
	end
	if IsContainerOwnedByOtherPartyMember(cg, g) then
		return 0
	end
	local mode = AutoLoot.State[g] or MODE_OFF
	if mode == MODE_OFF then
		return 0
	end

	if mode ~= MODE_STEAL and IsItemForbiddenInNormalMode(cg, g) then
		return 0
	end

	local normGuid = NormalizeGuid(cg)
	if IsProtectedContainer(normGuid) then
		return 0
	end
	local cfg = AutoLoot.GetPlayerSettings(g)
	if not IsWithinLootRadius(normGuid, g, cfg, true) then
		return 0
	end
	local isPortable = cfg.PICKUP_PORTABLE_CONTAINERS and IsPortableContainer(normGuid)
	local isUsefulBarrel = cfg.PICKUP_USEFUL_BARRELS and IsUsefulBarrel and IsUsefulBarrel(normGuid)
	if cfg.GROUND_ONLY then
		return 0
	end
	if cfg.SEARCH_CONTAINERS == false then
		if (isPortable or isUsefulBarrel) and not IsContainerLocked(cg) and not IsContainerLocked(normGuid) then
			return PickupPortableContainer(normGuid, g, mode, cfg) and 1 or 0
		end
		return 0
	end
	if IsContainerLocked(cg) or IsContainerLocked(normGuid) then
		return 0
	end
	local alreadyProcessed = IsContainerOpened(cg)
		or IsEmptyMarked(cg)
		or IsContainerOpened(normGuid)
		or IsEmptyMarked(normGuid)
	if alreadyProcessed then
		if
			(isPortable or isUsefulBarrel)
			and HasConfirmedEmptyContents(normGuid)
			and PickupPortableContainer(normGuid, g, mode, cfg)
		then
			MarkContainerOpened(normGuid)
			Log("Collected container/barrel: " .. Short(normGuid) .. " for " .. Short(g))
			return 1
		end
		return 0
	end
	MarkContainerKnown(normGuid)

	local extracted, failed, more = LootContainerContents(normGuid, cg, g, mode, cfg)
	if more then
		-- Container hit the batch time slice; leave it retryable and never mark
		-- it empty or opened until the final slice completes.
		EmptyContainers[normGuid] = nil
		return extracted
	end
	if failed > 0 then
		ContainerAttempts[normGuid] = nil
		EmptyContainers[normGuid] = nil
		return extracted
	end

	if not isPortable and cfg.PICKUP_PORTABLE_CONTAINERS then
		local okP, resP = pcall(IsPortableContainer, normGuid)
		if okP then
			isPortable = resP
		end
	end

	local empty = HasConfirmedEmptyContents(normGuid)
	local pickedUp = isPortable and empty and PickupPortableContainer(normGuid, g, mode, cfg)
	if pickedUp then
		extracted = extracted + 1
	end

	if pickedUp or (extracted > 0 and empty) then
		MarkContainerOpened(normGuid)
		ContainerAttempts[normGuid] = nil
		EmptyContainers[normGuid] = nil
	elseif not empty then
		MarkEmpty(normGuid, CONFIG.SCAN_INTERVAL_CONTAINER * 4)
	end
	return extracted
end

local function IsMultiplayerSession()
	if AutoLoot.IsSinglePlayerSession then
		return not AutoLoot.IsSinglePlayerSession()
	end
	local mp = false
	pcall(function()
		if type(Ext.IsMultiplayer) == "function" then
			mp = Ext.IsMultiplayer() == true
		end
	end)
	return mp
end

local function OnContainerOpened(cg, opener)
	if not cg or cg == "" or (openingFromScan and NormalizeGuid(cg) == openingFromScan) then
		return
	end
	if IsItemInInventorySafe(cg) then
		return
	end
	if AutoLoot.CollectionArmed ~= true then
		return
	end
	if (not opener or opener == "") and IsMultiplayerSession() then
		-- ItemOpened carries no opener. In co-op we cannot know whose container
		-- this is; let the player loot it manually instead of guessing.
		return
	end
	if IsProtectedContainer(cg) then
		return
	end
	if IsStoryContainer(cg) then
		return
	end
	local normGuid = NormalizeGuid(cg) or cg
	if normGuid ~= cg and IsProtectedContainer(normGuid) then
		return
	end

	local now = Ext.Utils.MonotonicTime()
	local last = LastHookProcess[cg] or 0
	if (now - last) < CONFIG.HOOK_DEBOUNCE then
		return
	end
	LastHookProcess[cg] = now

	AutoLoot.OpenedContainers[cg] = nil
	AutoLoot.OpenedContainers[normGuid] = nil
	EmptyContainers[cg] = nil
	ContainerAttempts[cg] = nil
	if normGuid ~= cg then
		EmptyContainers[normGuid] = nil
		ContainerAttempts[normGuid] = nil
	end

	local isCont = IsContainerLike(cg, opener) or (normGuid ~= cg and IsContainerLike(normGuid, opener))
	if not isCont then
		return
	end

	for _, delay in ipairs(CONFIG.HOOK_RETRY_DELAYS) do
		ScheduleCheck(delay, function()
			if IsProtectedContainer(cg) then
				return
			end
			OnContainerOpenedDelayed(cg, opener)
		end)
	end
end

Ext.Osiris.RegisterListener("ItemOpened", 1, "after", function(g)
	-- No opener in this event. OnContainerOpened ignores it in multiplayer.
	OnContainerOpened(g, nil)
end)
Ext.Osiris.RegisterListener("ItemTemplateOpening", 3, "after", function(tmpl, item, char)
	OnContainerOpened(item, char)
end)
Ext.Osiris.RegisterListener("CharacterUsedItem", 2, "after", function(char, item)
	if IsContainerLike(item, char) then
		OnContainerOpened(item, char)
	end
end)
-- ItemUnLock is an Osiris call, not an event; handled via CanUnlockContainer / ItemOpened

-- Herb Gardens harvest support. Planted crops are item-script objects: the
-- vanilla OnUseItem handler adds the herb and transforms the crop. Never use
-- CollectItem on a crop; trigger the item use instead.
local gardenHarvestState = {}
local gardenUseInProgress
-- Empty plots (bucket with soil, crop already harvested) are collectable only
-- after a short grace period; see IsEmptyGardenPlot below.
local gardenEmptyPlotSeen = {}
-- Crops whose instant (inventory) harvest failed are never retried in instant
-- mode for the rest of the session; the world-use fallback stays available.
local gardenInstantFailed = {}
-- Timestamps of recent instant harvests. The instant path has no animation, so
-- several crops may be handled in one scan; this caps the burst.
local gardenInstantStamps = {}

local function GardenHasStatus(guid, status)
	local found = false
	pcall(function()
		if Osi.HasActiveStatus and Osi.HasActiveStatus(guid, status) == 1 then
			found = true
		end
	end)
	if not found then
		pcall(function()
			local ent = SafeGetItemEntity(guid)
			local statuses = ent and ent.Statuses
			if statuses then
				for _, st in pairs(statuses) do
					local sid = tostring(st.StatusId or st.Name or st.Status or "")
					if sid:lower() == status:lower() then
						found = true
						break
					end
				end
			end
		end)
	end
	return found
end

local function GetGardenCropInfo(guid)
	local ent = SafeGetItemEntity(guid)
	if not ent then
		return nil
	end
	local sId, tmpl, root = "", "", ""
	pcall(function()
		sId = tostring(Osi.NRD_ItemGetStatsId(guid) or "")
	end)
	if sId == "" then
		sId = tostring(ent.StatsId or "")
	end
	pcall(function()
		tmpl = tostring(Osi.GetTemplate(guid) or "")
	end)
	if tmpl == "" then
		tmpl = tostring(ent.Template or "")
	end
	pcall(function()
		root = tostring(ent.RootTemplate and ent.RootTemplate.Name or "")
	end)
	local rules = (AutoLoot and AutoLoot.ItemRules) or _G.ItemRules
	if not rules or not rules.IsGardenCrop then
		return nil
	end
	local sL, tL, rL = sId:lower(), tmpl:lower(), root:lower()
	local isCrop = rules.IsGardenCrop(sL, tL, rL) and true or false
	local ripe = rules.IsGardenCropRipe and rules.IsGardenCropRipe(sL, tL, rL) and true or false
	local growing = GardenHasStatus(guid, "GROWING")
	local inInventory = false
	pcall(function()
		inInventory = Osi.ItemIsInInventory(guid) == 1
	end)
	return {
		guid = guid,
		statsId = sId,
		template = tmpl,
		root = root,
		isCrop = isCrop,
		ripe = ripe,
		growing = growing,
		active = isCrop and (ripe or growing) and true or false,
		inInventory = inInventory,
	}
end

local function ResetGardenHarvestState()
	gardenHarvestState = {}
	gardenUseInProgress = nil
	gardenEmptyPlotSeen = {}
	gardenInstantFailed = {}
	gardenInstantStamps = {}
end

-- True when the item is an empty Herb Gardens plot: the planting bucket is in
-- the world, its crop is gone and no GROWING status is running. Such a plot may
-- be collected like ordinary loot (the pot with soil), but only after
-- CONFIG.GARDEN_EMPTY_PLOT_GRACE: a freshly planted bucket can be visible for a
-- moment before the item script applies GROWING, and uprooting it then would
-- silently destroy the garden.
local function IsEmptyGardenPlot(guid)
	local info = GetGardenCropInfo(guid)
	if not info or not info.isCrop then
		return false
	end
	local norm = NormalizeGuid(guid) or guid
	if info.active or info.inInventory then
		gardenEmptyPlotSeen[norm] = nil
		return false
	end
	local rules = (AutoLoot and AutoLoot.ItemRules) or _G.ItemRules
	if not (rules and rules.IsGardenSeedling) then
		return false
	end
	if not rules.IsGardenSeedling(info.statsId, info.template, info.root) then
		return false
	end
	local now = Ext.Utils.MonotonicTime()
	local seen = gardenEmptyPlotSeen[norm]
	if not seen then
		gardenEmptyPlotSeen[norm] = now
		return false
	end
	local grace = CONFIG.GARDEN_EMPTY_PLOT_GRACE
	if grace == nil then
		grace = 2000
	end
	if (now - seen) < grace then
		return false
	end
	return true
end

local function IsGardenCropItem(guid)
	local info = GetGardenCropInfo(guid)
	return info and info.active or false, info
end

local function TryHarvestGardenCrop(guid, charGuid)
	-- Cheap reject before touching the entity/status components for every
	-- nearby item. A normal seed on the ground is NOT a garden crop: only a
	-- grown crop or an item carrying the GROWING status is handled here.
	local early = ""
	pcall(function()
		early = tostring(Osi.NRD_ItemGetStatsId(guid) or "") .. " " .. tostring(Osi.GetTemplate(guid) or "")
	end)
	early = early:lower()
	if
		early ~= ""
		and not (early:find("con_seed_", 1, true) or early:find("_grown", 1, true) or early:find("con_gyh_", 1, true))
	then
		return false, false
	end

	local info = GetGardenCropInfo(guid)
	if not info or not info.isCrop then
		return false, false
	end
	-- A plain seed on the ground is ordinary loot. An empty plot (the planting
	-- bucket after a harvest) is ordinary loot too now: return "not handled" so
	-- the normal pickup path collects the pot with soil once the grace period
	-- in IsEmptyGardenPlot has passed.
	if not info.active then
		return false, false
	end
	if AutoLoot.CollectionArmed ~= true then
		return true, false
	end
	local cfg = AutoLoot.GetPlayerSettings(charGuid)
	if cfg.AUTO_HARVEST_GARDEN == false or (AutoLoot.CONFIG and AutoLoot.CONFIG.AUTO_HARVEST_GARDEN == false) then
		return true, false
	end
	local picker = NormalizeGuid(charGuid) or charGuid
	local mode = AutoLoot.State[picker] or AutoLoot.State[charGuid] or MODE_OFF
	if mode == MODE_OFF or (mode ~= MODE_STEAL and IsItemForbiddenInNormalMode(guid, charGuid)) then
		return true, false
	end
	if info.inInventory and ResolveWaresOwner(guid) ~= picker then
		return true, false
	end
	local norm = NormalizeGuid(guid) or guid
	local st = gardenHarvestState[norm]
	if not st then
		st = { tries = 0 }
		gardenHarvestState[norm] = st
	end
	if not st.logged then
		Log(
			string.format(
				"[AutoLoot][GARDEN] crop %s stats=%s template=%s root=%s ripe=%s growing=%s active=%s",
				Short(guid),
				tostring(info.statsId),
				tostring(info.template),
				tostring(info.root),
				tostring(info.ripe),
				tostring(info.growing),
				tostring(info.active)
			)
		)
		st.logged = true
	end
	if not info.ripe then
		DebugLog("garden_unripe", string.format("Item %s (%s) is not ripe yet", Short(guid), tostring(info.template)))
		return true, false
	end

	local now = Ext.Utils.MonotonicTime()
	if st.busy or (st.nextAt and now < st.nextAt) then
		return true, false
	end

	-- Burst limiter for the instant path: a bed of ripe crops is reaped in one
	-- scan, but never more than GARDEN_INSTANT_BURST uses inside
	-- GARDEN_INSTANT_WINDOW. The world fallback stays serialized through
	-- gardenUseInProgress below.
	local function GardenInstantSlot()
		local burst = tonumber(CONFIG and CONFIG.GARDEN_INSTANT_BURST) or 8
		local window = tonumber(CONFIG and CONFIG.GARDEN_INSTANT_WINDOW) or 400
		local kept = {}
		for i = 1, #gardenInstantStamps do
			if now - gardenInstantStamps[i] < window then
				kept[#kept + 1] = gardenInstantStamps[i]
			end
		end
		if #kept >= burst then
			gardenInstantStamps = kept
			return false
		end
		kept[#kept + 1] = now
		gardenInstantStamps = kept
		return true
	end

	local function canContinue()
		local current = AutoLoot.GetPlayerSettings(charGuid)
		return gardenHarvestState[norm] == st
			and AutoLoot.CollectionArmed == true
			and (AutoLoot.State[picker] or AutoLoot.State[charGuid]) == mode
			and IsPlayerOrPartyMember(picker, true)
			and current.AUTO_HARVEST_GARDEN ~= false
			and (not AutoLoot.CONFIG or AutoLoot.CONFIG.AUTO_HARVEST_GARDEN ~= false)
	end

	local function putCropInInventory()
		local inventoryState = AutoLoot.SafeItemIsInInventory(guid)
		if inventoryState == nil then
			return false
		end
		if inventoryState == 1 then
			return ResolveWaresOwner(guid) == picker
		end
		if OverloadGuardEnabledFor(picker) and not CanCharacterCarryItem(picker, guid, 1) then
			return false, "overloaded"
		end
		local ok = SafeTransferItem(guid, picker, 1)
		return ok and ResolveWaresOwner(guid) == picker
	end

	local function useCrop(event)
		local ok, err = pcall(function()
			return Osi.CharacterUseItem(charGuid, guid, event)
		end)
		if not ok then
			Log("[AutoLoot][GARDEN] CharacterUseItem error: " .. tostring(err))
		end
	end

	local instant = true
	if cfg.GARDEN_INSTANT_HARVEST == false then
		instant = false
	end
	if AutoLoot.CONFIG and AutoLoot.CONFIG.GARDEN_INSTANT_HARVEST == false then
		instant = false
	end
	if st.instantFailed or gardenInstantFailed[norm] then
		instant = false
	end

	if instant then
		-- Instant harvest: move the ripe crop into the picker's inventory and
		-- use it from there. The gift bag goal takes its "item is in the
		-- inventory" branch: the crop is destroyed and the empty bucket (pot
		-- with soil) is added to the inventory immediately - no use_loot
		-- animation, no walking, and the pot is collected automatically.
		-- There is no animation to serialize, so only the burst limiter applies.
		if not GardenInstantSlot() then
			return true, false
		end
		local moved, reason = putCropInInventory()
		if not moved then
			if reason ~= "overloaded" then
				gardenInstantFailed[norm] = true
			end
			return true, false
		end
		st.busy = true
		st.polls = 0
		st.instantTries = 0
		st.nextAt = now + (CONFIG.GARDEN_INSTANT_INTERVAL or 60)
		Log(string.format("[AutoLoot][GARDEN] instant harvest %s (%s)", Short(guid), tostring(info.statsId)))
		useCrop("")

		local function checkInstant()
			if not canContinue() or AutoLoot.GetPlayerSettings(charGuid).GARDEN_INSTANT_HARVEST == false then
				if gardenHarvestState[norm] == st then
					gardenHarvestState[norm] = nil
				end
				return
			end
			local after = GetGardenCropInfo(guid)
			if not after or not after.isCrop or not after.ripe then
				-- The crop item is gone or transformed back into an empty pot.
				Log(
					string.format(
						"[AutoLoot][GARDEN] instant harvest done %s (%s)",
						Short(guid),
						tostring(info.statsId)
					)
				)
				gardenHarvestState[norm] = nil
				return
			end
			if after.inInventory and ResolveWaresOwner(guid) == picker then
				st.instantTries = (st.instantTries or 0) + 1
				if st.instantTries <= 2 then
					-- The move worked but the use was not consumed yet.
					useCrop("Use")
					ScheduleCheck(150, checkInstant)
					return
				end
			end
			st.polls = (st.polls or 0) + 1
			if st.polls < 8 then
				ScheduleCheck(150, checkInstant)
				return
			end
			st.busy = false
			st.instantFailed = true
			gardenInstantFailed[norm] = true
			st.nextAt = 0
			Log("[AutoLoot][GARDEN] instant harvest failed; falling back to world use for " .. Short(guid))
		end

		ScheduleCheck(150, checkInstant)
		return true, true
	end

	-- The vanilla world use plays the harvest animation, so only one may run at
	-- a time.
	if gardenUseInProgress then
		return true, false
	end

	gardenUseInProgress = st
	st.busy, st.nextAt = true, now + (CONFIG.GARDEN_USE_TIMEOUT or 5000)
	st.tries = (st.tries or 0) + 1
	st.polls = 0
	local events = { "", "Use", "OnUseItem" }
	local event = events[((st.tries - 1) % #events) + 1]

	Log(
		string.format("[AutoLoot][GARDEN] harvest attempt %s (%s) event=%q", Short(guid), tostring(info.statsId), event)
	)
	useCrop(event)

	-- Poll instead of assuming an 800 ms completion: the vanilla action needs
	-- a few seconds (walk, harvest animation, crop transform). Only when the
	-- plot changed do we release the queue and start the next plant.
	local function checkHarvest()
		if not canContinue() then
			if gardenUseInProgress == st then
				gardenUseInProgress = nil
			end
			if gardenHarvestState[norm] == st then
				gardenHarvestState[norm] = nil
			end
			return
		end
		local after = GetGardenCropInfo(guid)
		if not after or not after.isCrop or not after.ripe then
			Log("[AutoLoot][GARDEN] harvested " .. Short(guid) .. " (" .. tostring(info.statsId) .. ")")
			gardenHarvestState[norm] = nil
			gardenUseInProgress = nil
			return
		end
		if after.inInventory and ResolveWaresOwner(guid) == picker then
			-- The crop was moved into the inventory but the item-use event did
			-- not fire yet; use it once more from there, but keep the retry
			-- bounded.
			useCrop("Use")
			st.polls = (st.polls or 0) + 1
			if st.polls < 7 then
				ScheduleCheck(700, checkHarvest)
				return
			end
			st.busy = false
			gardenUseInProgress = nil
			gardenHarvestState[norm] = nil
			return
		end
		st.polls = (st.polls or 0) + 1
		if st.polls < 7 then
			ScheduleCheck(700, checkHarvest)
			return
		end
		st.busy = false
		gardenUseInProgress = nil
		if st.tries >= #events then
			-- Direct ground use did not work. Move the ripe crop into the
			-- inventory and use it there. Surface-based special loot may be
			-- lost in this fallback, so it is a last resort.
			local current = AutoLoot.GetPlayerSettings(charGuid)
			if
				current.GARDEN_INSTANT_HARVEST ~= false
				and (not AutoLoot.CONFIG or AutoLoot.CONFIG.GARDEN_INSTANT_HARVEST ~= false)
				and putCropInInventory()
			then
				useCrop("Use")
			end
			gardenHarvestState[norm] = nil
		end
	end

	ScheduleCheck(700, checkHarvest)
	return true, true
end

-- One bounded legacy-food sweep. The pickup router handles new food, but items
-- acquired before the undead fix (or food stored inside a container) can stay
-- on the wrong character. This is invoked only from the explicit manual sort
-- (SortPartyInventories) and the console/dialog trigger; it is never scheduled
-- from load and never runs per frame. One container level is inspected; nested
-- containers are left untouched.
local isLegacyFoodSweeping = false
local function SweepLegacyFoodFromUndead(triggerCharGuid)
	if isLegacyFoodSweeping then
		return 0
	end
	isLegacyFoodSweeping = true

	local moved = 0
	local okAll, errAll = pcall(function()
		local cfg = nil
		if triggerCharGuid and triggerCharGuid ~= "" then
			pcall(function()
				cfg = AutoLoot.GetPlayerSettings(triggerCharGuid)
			end)
		end
		cfg = cfg or AutoLoot.CONFIG or _G.CONFIG or CONFIG or {}
		if cfg.LEGACY_FOOD_SWEEP == false then
			return
		end
		if AutoLoot.CONFIG and AutoLoot.CONFIG.LEGACY_FOOD_SWEEP == false then
			return
		end
		if cfg.SMART_PARTY_DISTRIBUTION == false then
			return
		end
		if AutoLoot.CONFIG and AutoLoot.CONFIG.SMART_PARTY_DISTRIBUTION == false then
			return
		end
		if CONFIG and CONFIG.SMART_PARTY_DISTRIBUTION == false then
			return
		end

		local function DistributionEnabledFor(g)
			local c = AutoLoot.GetPlayerSettings and AutoLoot.GetPlayerSettings(g)
			if c and c.SMART_PARTY_DISTRIBUTION == false then
				return false
			end
			if AutoLoot.CONFIG and AutoLoot.CONFIG.SMART_PARTY_DISTRIBUTION == false then
				return false
			end
			if CONFIG and CONFIG.SMART_PARTY_DISTRIBUTION == false then
				return false
			end
			return true
		end

		local function LegacyFoodEnabledFor(g)
			local c = AutoLoot.GetPlayerSettings and AutoLoot.GetPlayerSettings(g)
			if c and c.LEGACY_FOOD_SWEEP == false then
				return false
			end
			if AutoLoot.CONFIG and AutoLoot.CONFIG.LEGACY_FOOD_SWEEP == false then
				return false
			end
			if CONFIG and CONFIG.LEGACY_FOOD_SWEEP == false then
				return false
			end
			return true
		end

		pcall(RefreshPlayerCache, true)
		local party = nil
		if GetPartyMembers then
			pcall(function()
				party = GetPartyMembers(triggerCharGuid)
			end)
		end
		if not party or #party == 0 then
			party = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
				or (_G.GetCachedPlayers and _G.GetCachedPlayers())
				or AutoLoot.CachedPlayers
				or {}
		end
		if AutoLoot.WorldReady == true then
			local livingCheck = AutoLoot.IsLivingCurrentPartyMember or _G.IsLivingCurrentPartyMember
			if livingCheck then
				local filtered = {}
				for _, g in ipairs(party or {}) do
					if livingCheck(g) then
						filtered[#filtered + 1] = g
					end
				end
				party = filtered
			end
		end
		if not party or #party == 0 then
			return
		end

		local function GetFoodTargetForSweep(ownerGuid, itemGuid, sIdLower, tmplLower)
			local attr = GetFoodTargetAttribute and GetFoodTargetAttribute(itemGuid, nil, sIdLower, tmplLower)
			local target = nil
			if attr and attr ~= "Lucky" and attr ~= "Tank" and GetHighestLivingAttributeMember then
				pcall(function()
					target = GetHighestLivingAttributeMember(ownerGuid, attr)
				end)
			end
			if (not target or target == "") and GetBalancedLivingFoodRecipient then
				pcall(function()
					target = GetBalancedLivingFoodRecipient(ownerGuid)
				end)
			end
			if (not target or target == "") and GetLivingPartyMember then
				pcall(function()
					target = GetLivingPartyMember(ownerGuid)
				end)
			end
			if target and target ~= "" and not IsCharacterUndead(target) then
				return NormalizeGuid(target) or target
			end
			return nil
		end

		local function GetPoisonedTargetForSweep(ownerGuid)
			local target = GetUndeadPartyMember and GetUndeadPartyMember(ownerGuid)
			if target and target ~= "" and IsCharacterUndead(target) then
				return NormalizeGuid(target) or target
			end
			return nil
		end

		local function TrySweepItem(ownerGuid, ownerIsUndead, itemGuid)
			if not itemGuid or itemGuid == "" then
				return
			end
			local normItem = NormalizeGuid(itemGuid) or itemGuid
			local it = SafeGetItemEntity(normItem) or SafeGetItemEntity(itemGuid)
			if not it then
				return
			end

			local isContainer = false
			pcall(function()
				isContainer = (Osi.ItemIsContainer(normItem) == 1 or Osi.ItemIsContainer(itemGuid) == 1)
			end)
			if isContainer then
				return
			end

			local isStory = false
			pcall(function()
				isStory = (Osi.ItemIsStoryItem(normItem) == 1 or Osi.ItemIsStoryItem(itemGuid) == 1)
			end)
			if isStory then
				return
			end

			local sId = tostring(it.StatsId or "")
			local sIdLower = sId:lower()
			local tmpl = SafeGetTemplate(normItem)
			if tmpl == "" then
				tmpl = SafeGetTemplate(itemGuid)
			end
			local tmplLower = tmpl:lower()

			-- Herb Gardens items (seeds, planted seedlings, empty buckets) keep
			-- their owner even if a name-based food check would classify one.
			if sIdLower:find("con_gyh_", 1, true) or tmplLower:find("con_gyh_", 1, true) then
				return
			end

			if AutoLoot.ItemRules and AutoLoot.ItemRules.IsCraftingIngredient then
				local okIng, isIngredient = pcall(AutoLoot.ItemRules.IsCraftingIngredient, sIdLower, tmplLower)
				if okIng and isIngredient then
					return
				end
			end

			local isScroll = (IsScrollItem and IsScrollItem(normItem, sIdLower, tmplLower))
				or sIdLower:find("scroll", 1, true)
				or tmplLower:find("scroll", 1, true)
			local isPotion = sIdLower:find("potion", 1, true) or tmplLower:find("potion", 1, true)
			local isAlcohol = (IsAlcoholItem and IsAlcoholItem(normItem, sIdLower, tmplLower))
			if isScroll or isPotion or isAlcohol then
				return
			end

			local isFood = (IsFoodOrDrink and IsFoodOrDrink(normItem, sIdLower, tmplLower))
			if not isFood then
				return
			end

			local isPoisoned = (IsPoisonedFoodOrDrink and IsPoisonedFoodOrDrink(normItem, sIdLower, tmplLower))
			local target = nil
			if isPoisoned then
				if ownerIsUndead then
					return
				end
				target = GetPoisonedTargetForSweep(ownerGuid)
			else
				if not ownerIsUndead then
					return
				end
				target = GetFoodTargetForSweep(ownerGuid, normItem, sIdLower, tmplLower)
			end

			local normOwner = NormalizeGuid(ownerGuid) or ownerGuid
			if not target or target == "" or target == normOwner then
				return
			end
			-- SMART_PARTY_DISTRIBUTION is a hard switch for routing. The
			-- legacy sweep must not move food when either side opted out.
			-- LEGACY_FOOD_SWEEP is also per-character: respect both the owner
			-- and the destination instead of only the triggering character.
			if not DistributionEnabledFor(normOwner) or not DistributionEnabledFor(target) then
				return
			end
			if not LegacyFoodEnabledFor(normOwner) or not LegacyFoodEnabledFor(target) then
				return
			end

			local amount = 1
			pcall(function()
				amount = Osi.ItemGetAmount(normItem) or Osi.ItemGetAmount(itemGuid) or 1
			end)
			if amount <= 0 then
				amount = 1
			end
			if OverloadGuardEnabledFor(target) and not CanCharacterCarryItem(target, normItem, amount) then
				return
			end
			local movedOk, _merged, _atSource, alreadyThere = SafeTransferItem(normItem, target, amount)
			if movedOk then
				if not alreadyThere then
					NoteMovedWeight(target, normItem, amount)
				end
				moved = moved + 1
				Log(
					string.format(
						"[AutoLoot][LEGACY-FOOD] %s (%s) %s -> %s (owner was %s; %s)",
						Short(normItem),
						sId,
						isPoisoned and "poisoned" or "food",
						Short(target),
						Short(normOwner),
						isPoisoned and "undead target" or "living target"
					),
					true
				)
			end
		end

		for _, pg in ipairs(party) do
			local normPg = NormalizeGuid(pg) or pg
			if normPg and normPg ~= "" and tostring(normPg):lower() ~= "s_player" then
				local isDead = false
				pcall(function()
					isDead = (Osi.CharacterIsDead(normPg) == 1)
				end)
				if not isDead then
					local ownerIsUndead = IsCharacterUndead(normPg)
					local inv = GetContainerContents(normPg, true) or {}
					for _, ig in ipairs(inv) do
						pcall(function()
							local normIg = NormalizeGuid(ig) or ig
							local isContainer = false
							pcall(function()
								isContainer = (Osi.ItemIsContainer(normIg) == 1 or Osi.ItemIsContainer(ig) == 1)
							end)
							if isContainer then
								-- One level only: food inside a bag/backpack/chest.
								local contents = GetContainerContents(normIg, false) or {}
								for _, child in ipairs(contents) do
									pcall(TrySweepItem, normPg, ownerIsUndead, child)
								end
							else
								TrySweepItem(normPg, ownerIsUndead, normIg)
							end
						end)
					end
				end
			end
		end
	end)

	isLegacyFoodSweeping = false
	if not okAll then
		Log("[AutoLoot][LEGACY-FOOD] sweep error: " .. tostring(errAll), true)
	elseif moved > 0 then
		Log(string.format("[AutoLoot][LEGACY-FOOD] sweep complete: %d item(s) moved", moved), true)
		FlushLogToFile()
	end
	return moved
end
_G.SweepLegacyFoodFromUndead = SweepLegacyFoodFromUndead
AutoLoot.SweepLegacyFoodFromUndead = SweepLegacyFoodFromUndead
AutoLoot.IsGardenCropItem = IsGardenCropItem
_G.IsGardenCropItem = IsGardenCropItem
AutoLoot.IsEmptyGardenPlot = IsEmptyGardenPlot
_G.IsEmptyGardenPlot = IsEmptyGardenPlot
AutoLoot.TryHarvestGardenCrop = TryHarvestGardenCrop
_G.TryHarvestGardenCrop = TryHarvestGardenCrop
AutoLoot.ResetGardenHarvestState = ResetGardenHarvestState
_G.ResetGardenHarvestState = ResetGardenHarvestState

local isPartySorting = false
local function SortPartyInventories(triggerCharGuid, force)
	if isPartySorting then
		return 0
	end
	isPartySorting = true
	Log("[AutoLoot] SortPartyInventories start (" .. Short(triggerCharGuid) .. ")")

	local totalSorted = 0
	local okTotal, err = pcall(function()
		pcall(RefreshPlayerCache, true)
		local party = nil
		if GetPartyMembers then
			pcall(function()
				party = GetPartyMembers(triggerCharGuid)
			end)
		end
		if not party or #party == 0 then
			party = (AutoLoot.GetCachedPlayers and AutoLoot.GetCachedPlayers())
				or (_G.GetCachedPlayers and _G.GetCachedPlayers())
				or AutoLoot.CachedPlayers
				or {}
		end
		local strictLiving = nil
		if AutoLoot.WorldReady == true then
			strictLiving = AutoLoot.IsLivingCurrentPartyMember or _G.IsLivingCurrentPartyMember
		end
		if strictLiving then
			local filtered = {}
			for _, g in ipairs(party or {}) do
				if strictLiving(g) then
					filtered[#filtered + 1] = g
				end
			end
			party = filtered
		end
		if triggerCharGuid and triggerCharGuid ~= "" and tostring(triggerCharGuid):lower() ~= "s_player" then
			local normT = NormalizeGuid(triggerCharGuid) or triggerCharGuid
			local f = false
			for _, p in ipairs(party) do
				if p == triggerCharGuid or p == normT then
					f = true
					break
				end
			end
			if not f and (not strictLiving or strictLiving(normT)) then
				table.insert(party, normT)
			end
		end
		if not party or #party == 0 then
			return
		end

		local leaderGuid = triggerCharGuid or party[1]
		local cfg = AutoLoot.GetPlayerSettings(leaderGuid)
		if not cfg then
			cfg = AutoLoot.CONFIG or _G.CONFIG or CONFIG
		end

		local isDistributionEnabled = false -- Перераспределение между персонажами ТОЛЬКО при подборе, не при фоновой сортировке!
		-- Bag sorting is a per-character setting. An explicit manual sort
		-- (AutoLoot_SortNow / autoloot_sort) still runs for every member, but a
		-- normal sort must not move one member's items because another member
		-- enabled the option.
		local function BagSortingEnabledFor(g)
			if force == true then
				return true
			end
			local c = AutoLoot.GetPlayerSettings and AutoLoot.GetPlayerSettings(g)
			return c ~= nil and c.SMART_BAG_SORTING == true
		end
		local anyBagSorting = false
		for _, pg in ipairs(party) do
			local normPg = NormalizeGuid(pg) or pg
			if BagSortingEnabledFor(normPg) then
				anyBagSorting = true
				break
			end
		end

		-- Legacy food is corrected even when bag sorting is disabled. This is
		-- the explicit/manual path only: the bootstrap never schedules this
		-- sweep from load or a region event, and it is not part of any frame
		-- loop.
		pcall(SweepLegacyFoodFromUndead, leaderGuid)

		if not anyBagSorting then
			return
		end

		Log(string.format("[AutoLoot] Starting party inventory sorting for %d member(s)...", #party), true)

		-- Pre-gather equipped items and bags for all party members
		local equippedMap = {}
		for _, pg in ipairs(party) do
			local normPg = NormalizeGuid(pg) or pg
			equippedMap[normPg] = GetEquippedItemSet(normPg, true)
		end

		local isDebug = (cfg and cfg.DEBUG) or (AutoLoot.CONFIG and AutoLoot.CONFIG.DEBUG) or false
		if isDebug and DumpPartyBagDiagnostics then
			pcall(function()
				local diagChar = (AutoLoot.GetPartyLeaderGuid and AutoLoot.GetPartyLeaderGuid())
					or (_G.GetPartyLeaderGuid and _G.GetPartyLeaderGuid())
					or party[1]
				DumpPartyBagDiagnostics(diagChar)
			end)
		end

		for _, pg in ipairs(party) do
			local normPg = NormalizeGuid(pg) or pg
			local isDead = false
			pcall(function()
				isDead = (Osi.CharacterIsDead(normPg) == 1)
			end)
			if not isDead then
				local eqSet = equippedMap[normPg] or {}
				-- A normal sort only touches members who enabled bag sorting.
				-- Manual SortNow/force intentionally sorts the whole party.
				local memberSorting = BagSortingEnabledFor(normPg)
				local invItems = memberSorting and (GetContainerContents(normPg, true) or {}) or {}
				if isDebug then
					Log(
						string.format(
							"[AutoLoot][SORT-DEBUG] Scanning inventory of %s: %d item(s)",
							Short(normPg),
							#invItems
						),
						true
					)
				end

				for _, ig in ipairs(invItems) do
					pcall(function()
						local normIg = NormalizeGuid(ig) or ig
						local skip = false
						local skipReason = nil

						if eqSet[ig] or eqSet[normIg] then
							skip = true
							skipReason = "equipped"
						end

						-- Slot-name coverage varies by item type (for example
						-- a wand may not be returned by CharacterGetEquippedItem
						-- for every slot spelling). Ask the engine directly so
						-- an equipped weapon can never be moved into a bag.
						if not skip then
							pcall(function()
								if GetEquippedSlotValue(ig) ~= nil then
									skip = true
									skipReason = "equipped_slot"
								end
							end)
						end

						if not skip then
							pcall(function()
								if Osi.ItemIsStoryItem(ig) == 1 or Osi.ItemIsStoryItem(normIg) == 1 then
									skip = true
									skipReason = "story_item"
								end
							end)
						end
						if not skip then
							pcall(function()
								if Osi.ItemIsDestroyed(ig) == 1 or Osi.ItemIsDestroyed(normIg) == 1 then
									skip = true
									skipReason = "destroyed"
								end
							end)
						end
						if not skip then
							pcall(function()
								if Osi.ItemIsContainer(ig) == 1 or Osi.ItemIsContainer(normIg) == 1 then
									skip = true
									skipReason = "container"
								end
							end)
						end

						if not skip then
							local it = SafeGetItemEntity(normIg) or SafeGetItemEntity(ig)
							local tmpl = SafeGetTemplate(normIg)
							if tmpl == "" then
								tmpl = SafeGetTemplate(ig)
							end
							local sId = (it and it.StatsId and tostring(it.StatsId)) or tmpl
							local sIdLower = sId:lower()
							local tmplLower = tmpl:lower()

							-- Skip Dwarf Customs quest books even if lacking ItemIsStoryItem
							local combinedBook = sIdLower .. " " .. tmplLower
							if it then
								pcall(function()
									if it.CustomDisplayName and it.CustomDisplayName ~= "" then
										combinedBook = combinedBook .. " " .. tostring(it.CustomDisplayName):lower()
									end
									if it.DisplayName and it.DisplayName ~= "" then
										combinedBook = combinedBook .. " " .. tostring(it.DisplayName):lower()
									end
									if it.RootTemplate and it.RootTemplate.DisplayName and Ext.L10N and Ext.L10N.GetTranslatedString then
										combinedBook = combinedBook
											.. " "
											.. tostring(Ext.L10N.GetTranslatedString(it.RootTemplate.DisplayName) or ""):lower()
									end
								end)
							end
							local isDwarfQuestBook = (
								combinedBook:find("dwarf", 1, true)
								or combinedBook:find("dwarven", 1, true)
								or combinedBook:find("дварф", 1, true)
								or combinedBook:find("гном", 1, true)
							)
								and (
									combinedBook:find("custom", 1, true)
									or combinedBook:find("tradition", 1, true)
									or combinedBook:find("обыча", 1, true)
									or combinedBook:find("традиц", 1, true)
								)

							-- Skip critical player essentials, mod settings books, sleeping bags, and heavy environment objects:
							if
								isDwarfQuestBook
								or (IsModSettingsBook and IsModSettingsBook(normIg, sIdLower, tmplLower))
								or sIdLower:find("autoloot_settings", 1, true)
								or tmplLower:find("autoloot_settings", 1, true)
								or sIdLower:find("pyramid", 1, true)
								or tmplLower:find("pyramid", 1, true)
								or sIdLower:find("bedroll", 1, true)
								or tmplLower:find("bedroll", 1, true)
								or sIdLower:find("sleepingbag", 1, true)
								or tmplLower:find("sleepingbag", 1, true)
								or sIdLower:find("sleeping_bag", 1, true)
								or tmplLower:find("sleeping_bag", 1, true)
								or sIdLower:find("camping_sleepingbag", 1, true)
								or tmplLower:find("camping_sleepingbag", 1, true)
								or sIdLower:find("shovel", 1, true)
								or tmplLower:find("shovel", 1, true)
								or sIdLower:find("settings", 1, true)
								or tmplLower:find("settings", 1, true)
								or sIdLower:find("book_settings", 1, true)
								or tmplLower:find("book_settings", 1, true)
								or sIdLower:find("_animals_", 1, true)
								or tmplLower:find("_animals_", 1, true)
								or sIdLower:find("veryheavy", 1, true)
								or tmplLower:find("veryheavy", 1, true)
								or sIdLower:find("barrel_deathfog", 1, true)
								or tmplLower:find("barrel_deathfog", 1, true)
								or sIdLower:find("barrel_ooze", 1, true)
								or tmplLower:find("barrel_ooze", 1, true)
								or sIdLower:find("barrel_oil", 1, true)
								or tmplLower:find("barrel_oil", 1, true)
							then
								skip = true
								skipReason = "essential_or_protected"
							end

							if skip and isDebug and skipReason == "essential_or_protected" then
								Log(
									string.format(
										"[AutoLoot][SORT-DEBUG] SKIP protected: %s (%s) on %s",
										Short(normIg),
										sId,
										Short(normPg)
									),
									true
								)
							end

							if not skip then
								local cat = DetermineItemCategory(normIg, sIdLower, tmplLower, cfg)
								local amount = 1
								pcall(function()
									amount = Osi.ItemGetAmount(normIg) or Osi.ItemGetAmount(ig) or 1
								end)
								if amount <= 0 then
									amount = 1
								end

								-- Gold handling:
								local ownerCfg = (AutoLoot.GetPlayerSettings and AutoLoot.GetPlayerSettings(normPg))
									or cfg
								local ownerSharesParty = (not ownerCfg) or (ownerCfg.SMART_PARTY_DISTRIBUTION ~= false)
								if
									cat == "gold"
									or sIdLower:find("loot_gold", 1, true)
									or sIdLower:find("loot_leadergold", 1, true)
								then
									if ownerSharesParty then
										local treasurer = GetBestTreasurer(normPg, normIg, amount)
										if
											treasurer
											and treasurer ~= normPg
											and NormalizeGuid(treasurer) ~= normPg
											and (
												not OverloadGuardEnabledFor(treasurer)
												or CanCharacterCarryItem(treasurer, normIg, amount)
											)
										then
											local hint = nil
											if OverloadGuardEnabledFor(treasurer) then
												hint = ItemInclusiveWeight(
													normIg,
													(GetItemUnitWeight(normIg) or 0) * amount
												)
											end
											local moved, merged, _, alreadyThere =
												SafeTransferItem(normIg, treasurer, amount)
											if moved then
												if not merged and not alreadyThere then
													NoteMovedWeight(treasurer, normIg, amount, hint)
												end
												totalSorted = totalSorted + 1
												Log(
													string.format(
														"[AutoLoot] Gold sorted: %d coins transferred from %s -> %s",
														amount,
														Short(normPg),
														Short(treasurer)
													),
													true
												)
											end
										end
									end
								else
									-- Regular items:
									local recipient = normPg
									local bagSortingForRecipient = false
									local isMat = (cat == "materials")
										or (cat == "ingredients")
										or (IsCraftingMaterial and IsCraftingMaterial(normIg, sIdLower, tmplLower))
									if isMat then
										-- USER DIRECTIVE: Ингредиенты всегда остаются у текущего владельца!
										recipient = normPg
									elseif isDistributionEnabled then
										local best =
											FindBestPartyMemberForItem(normIg, normPg, cat, sIdLower, tmplLower, cfg)
										if best and best ~= "" and tostring(best):lower() ~= "s_player" then
											recipient = NormalizeGuid(best) or best
										end
									end

									-- Check food for undead in inventory sort only when owner allows
									-- party sharing and legacy food sweep, and exclude ingredients,
									-- Herb Gardens items, scrolls, potions, and alcohol.
									local isGardenItem = sIdLower:find("con_gyh_", 1, true)
										or tmplLower:find("con_gyh_", 1, true)
									local isIng = AutoLoot.ItemRules
										and AutoLoot.ItemRules.IsCraftingIngredient
										and AutoLoot.ItemRules.IsCraftingIngredient(sIdLower, tmplLower)
									local isNonFoodConsumable = sIdLower:find("scroll", 1, true)
										or tmplLower:find("scroll", 1, true)
										or sIdLower:find("potion", 1, true)
										or tmplLower:find("potion", 1, true)
										or (IsAlcoholItem and IsAlcoholItem(normIg, sIdLower, tmplLower))
									local isFoodItem = (cat == "food")
										or (IsFoodOrDrink and IsFoodOrDrink(normIg, sIdLower, tmplLower))
									local ownerAllowsFoodSweep = ownerSharesParty
										and ownerCfg
										and ownerCfg.LEGACY_FOOD_SWEEP == true
									if
										not isMat
										and not isIng
										and not isGardenItem
										and not isNonFoodConsumable
										and isFoodItem
										and ownerAllowsFoodSweep
									then
										local isPoisoned = (
											IsPoisonedFoodOrDrink
											and IsPoisonedFoodOrDrink(normIg, sIdLower, tmplLower)
										)
										local candidate = nil
										if isPoisoned then
											if not IsCharacterUndead(recipient) then
												candidate = GetUndeadPartyMember(recipient)
											end
										else
											if IsCharacterUndead(recipient) then
												candidate = GetLivingPartyMember(recipient)
											end
										end
										if candidate and candidate ~= "" then
											local targetCfg = AutoLoot.GetPlayerSettings
												and AutoLoot.GetPlayerSettings(candidate)
											if targetCfg and targetCfg.LEGACY_FOOD_SWEEP == true then
												recipient = NormalizeGuid(candidate) or candidate
											end
										end
									end

									local recipientGuard = OverloadGuardEnabledFor(recipient)
									if
										not recipient
										or (
											recipient ~= normPg
											and recipientGuard
											and not CanCharacterCarryItem(recipient, normIg, amount)
										)
									then
										recipient = normPg
									end
									bagSortingForRecipient = BagSortingEnabledFor(recipient)
									local targetBag = nil
									if
										bagSortingForRecipient
										and cat
										and not IsFishItem(normIg, sIdLower, tmplLower)
									then
										local bag = FindBagForCategory(recipient, cat)
										if bag and bag ~= "" and bag ~= recipient then
											targetBag = bag
										end
									end

									local bagOwner = targetBag and ResolveWaresOwner(targetBag)
									if
										targetBag
										and (
											not bagOwner
											or (
												bagOwner ~= normPg
												and OverloadGuardEnabledFor(bagOwner)
												and not CanCharacterCarryItem(bagOwner, normIg, amount)
											)
										)
									then
										targetBag = nil
									end
									if targetBag then
										local moved, merged = SafeTransferItem(normIg, targetBag, amount)
										if moved then
											if bagOwner ~= normPg and not merged then
												NoteMovedWeight(bagOwner, normIg, amount)
											end
											totalSorted = totalSorted + 1
											Log(
												string.format(
													"[AutoLoot] Inventory sort: %s (%s) from %s -> bag %s on %s (cat: %s)",
													Short(normIg),
													sId,
													Short(normPg),
													Short(targetBag),
													Short(recipient),
													tostring(cat)
												),
												true
											)
										elseif isDebug then
											Log(
												string.format(
													"[AutoLoot][SORT-DEBUG] Bag item already in place: %s (%s) in bag %s on %s",
													Short(normIg),
													sId,
													Short(targetBag),
													Short(recipient)
												),
												true
											)
										end
									elseif recipient ~= normPg and NormalizeGuid(recipient) ~= normPg then
										local moved, merged = SafeTransferItem(normIg, recipient, amount)
										if moved then
											if not merged then
												NoteMovedWeight(recipient, normIg, amount)
											end
											totalSorted = totalSorted + 1
											Log(
												string.format(
													"[AutoLoot] Inventory sort: %s (%s) from %s -> %s (cat: %s)",
													Short(normIg),
													sId,
													Short(normPg),
													Short(recipient),
													tostring(cat)
												),
												true
											)
										end
									elseif
										recipient == normPg
										and bagSortingForRecipient
										and cat
										and not IsFishItem(normIg, sIdLower, tmplLower)
									then
										local ownBag = FindBagForCategory(normPg, cat)
										if ownBag and ownBag ~= "" and ownBag ~= normPg then
											if SafeTransferItem(normIg, ownBag, amount) then
												totalSorted = totalSorted + 1
												Log(
													string.format(
														"[AutoLoot] Inventory sort: %s (%s) placed into bag %s on %s (cat: %s)",
														Short(normIg),
														sId,
														Short(ownBag),
														Short(normPg),
														tostring(cat)
													),
													true
												)
											elseif isDebug then
												Log(
													string.format(
														"[AutoLoot][SORT-DEBUG] Item already in own bag: %s (%s) in bag %s on %s",
														Short(normIg),
														sId,
														Short(ownBag),
														Short(normPg)
													),
													true
												)
											end
										elseif isDebug then
											Log(
												string.format(
													"[AutoLoot][SORT-DEBUG] Kept on current holder %s: %s (%s) | cat: %s (no bag)",
													Short(normPg),
													Short(normIg),
													sId,
													tostring(cat)
												),
												true
											)
										end
									elseif isDebug then
										Log(
											string.format(
												"[AutoLoot][SORT-DEBUG] Kept on %s: %s (%s) | cat: %s",
												Short(normPg),
												Short(normIg),
												sId,
												tostring(cat)
											),
											true
										)
									end
								end
							end
						end
					end)
				end
			end
		end

		if totalSorted > 0 then
			Log(
				string.format(
					"[AutoLoot] Party inventory sorting complete: %d item(s) redistributed across party!",
					totalSorted
				),
				true
			)
			FlushLogToFile()
		else
			Log(
				"[AutoLoot] Party inventory sorting complete: all items are already in their optimal inventories/bags.",
				true
			)
		end
	end)

	isPartySorting = false
	if not okTotal then
		Log("[AutoLoot] SortPartyInventories error: " .. tostring(err), true)
	end
	return totalSorted
end

-- Export loot helpers to _G
_G.IsUncollectable = IsUncollectable
_G.MarkUncollectable = MarkUncollectable
_G.IsDroppedItem = IsDroppedItem
_G.TryNotify = TryNotify
_G.GetBarterLevel = GetBarterLevel
_G.LEVEL_CONTAINER_APIS = LEVEL_CONTAINER_APIS
AutoLoot.LEVEL_CONTAINER_APIS = LEVEL_CONTAINER_APIS
_G.GetBestTreasurer = GetBestTreasurer
_G.GetBagIdentifier = GetBagIdentifier
_G.FindBagForCategory = FindBagForCategory
_G.FindBestPartyMemberForItem = FindBestPartyMemberForItem
_G.IsFishItem = IsFishItem
_G.GetHighestIntelligenceMember = GetHighestIntelligenceMember
_G.GetBestArcher = GetBestArcher
_G.GetBestThief = GetBestThief
_G.GetBestShieldMember = GetBestShieldMember
_G.GetBestStrengthMember = GetBestStrengthMember
_G.GetBestLoremasterMember = GetBestLoremasterMember
_G.IsIdentifyingGlass = IsIdentifyingGlass
_G.IsArrowCraftingComponent = IsArrowCraftingComponent
_G.IsValidBagContainer = IsValidBagContainer
_G.IsShieldItem = IsShieldItem
_G.IsSkillbook = IsSkillbook
_G.IsArcherItem = IsArcherItem
_G.ItemInContainer = ItemInContainer
_G.MarkItemPickedUp = MarkItemPickedUp
_G.CollectItem = CollectItem
_G.GetContainerContents = GetContainerContents
_G.GetAllInventoryItems = CollectInventoryTree
_G.RemoveStuckNpcLootFromParty = RemoveStuckNpcLootFromParty
_G.ExtractFromContainer = ExtractFromContainer
_G.ExtractNearbyContainer = ExtractNearbyContainer
_G.ExtractFromCharacter = ExtractFromCharacter
_G.IsContainerOpened = IsContainerOpened
_G.MarkContainerOpened = MarkContainerOpened
_G.IsEmptyMarked = IsEmptyMarked
_G.MarkEmpty = MarkEmpty
_G.ExtractGuid = ExtractGuid
_G.GenerateFullTreasure = GenerateFullTreasure
_G.ProcessContainer = ProcessContainer
_G.OnContainerOpenedDelayed = OnContainerOpenedDelayed
_G.OnContainerOpened = OnContainerOpened
_G.GetBestLuckyMember = GetBestLuckyMember
_G.GetBestWitsMember = GetBestWitsMember
_G.GetBestConstitutionMember = GetBestConstitutionMember
_G.IsAlcoholItem = IsAlcoholItem
_G.GetFoodTargetAttribute = GetFoodTargetAttribute

AutoLoot.IsUncollectable = IsUncollectable
AutoLoot.MarkUncollectable = MarkUncollectable
AutoLoot.IsDroppedItem = IsDroppedItem
AutoLoot.TryNotify = TryNotify
AutoLoot.GetBarterLevel = GetBarterLevel
AutoLoot.GetBestTreasurer = GetBestTreasurer
AutoLoot.GetBagIdentifier = GetBagIdentifier
AutoLoot.FindBagForCategory = FindBagForCategory
AutoLoot.FindBestPartyMemberForItem = FindBestPartyMemberForItem
AutoLoot.IsFishItem = IsFishItem
AutoLoot.GetHighestIntelligenceMember = GetHighestIntelligenceMember
AutoLoot.GetBestArcher = GetBestArcher
AutoLoot.GetBestThief = GetBestThief
AutoLoot.GetBestShieldMember = GetBestShieldMember
AutoLoot.GetBestStrengthMember = GetBestStrengthMember
AutoLoot.GetBestLoremasterMember = GetBestLoremasterMember
AutoLoot.IsIdentifyingGlass = IsIdentifyingGlass
AutoLoot.IsArrowCraftingComponent = IsArrowCraftingComponent
AutoLoot.IsValidBagContainer = IsValidBagContainer
AutoLoot.IsShieldItem = IsShieldItem
AutoLoot.GetBestLuckyMember = GetBestLuckyMember
AutoLoot.GetBestWitsMember = GetBestWitsMember
AutoLoot.GetBestConstitutionMember = GetBestConstitutionMember
AutoLoot.IsAlcoholItem = IsAlcoholItem
AutoLoot.GetFoodTargetAttribute = GetFoodTargetAttribute
AutoLoot.IsSkillbook = IsSkillbook
AutoLoot.IsArcherItem = IsArcherItem
AutoLoot.ItemInContainer = ItemInContainer
AutoLoot.MarkItemPickedUp = MarkItemPickedUp
AutoLoot.CollectItem = CollectItem
AutoLoot.GetContainerContents = GetContainerContents
AutoLoot.GetAllInventoryItems = CollectInventoryTree
AutoLoot.RemoveStuckNpcLootFromParty = RemoveStuckNpcLootFromParty
AutoLoot.ExtractFromContainer = ExtractFromContainer
AutoLoot.ExtractNearbyContainer = ExtractNearbyContainer
AutoLoot.ExtractFromCharacter = ExtractFromCharacter
AutoLoot.IsContainerOpened = IsContainerOpened
AutoLoot.MarkContainerOpened = MarkContainerOpened
AutoLoot.IsEmptyMarked = IsEmptyMarked
AutoLoot.MarkEmpty = MarkEmpty
AutoLoot.ExtractGuid = ExtractGuid
AutoLoot.GenerateFullTreasure = GenerateFullTreasure
AutoLoot.ProcessContainer = ProcessContainer
_G.GetBestPackMule = GetBestPackMule
_G.GetSkillbookRecipient = GetSkillbookRecipient
_G.GetPotionRecipient = GetPotionRecipient
_G.SortPartyInventories = SortPartyInventories

AutoLoot.GetBestPackMule = GetBestPackMule
AutoLoot.GetSkillbookRecipient = GetSkillbookRecipient
AutoLoot.GetPotionRecipient = GetPotionRecipient
AutoLoot.OnContainerOpenedDelayed = OnContainerOpenedDelayed
AutoLoot.OnContainerOpened = OnContainerOpened
AutoLoot.SortParty = SortPartyInventories
_G.SortParty = SortPartyInventories
_G.IsSkillbook = IsSkillbook
AutoLoot.IsSkillbook = IsSkillbook
_G.IsReadableBookOrNote = IsReadableBookOrNote
AutoLoot.IsReadableBookOrNote = IsReadableBookOrNote
_G.MarkItemAsWares = MarkItemAsWares
AutoLoot.MarkItemAsWares = MarkItemAsWares
_G.TransferWaresItemToTreasurer = TransferWaresItemToTreasurer
AutoLoot.TransferWaresItemToTreasurer = TransferWaresItemToTreasurer
_G.IsProtectedFromWaresTransfer = IsProtectedFromWaresTransfer
AutoLoot.IsProtectedFromWaresTransfer = IsProtectedFromWaresTransfer
_G.ClearItemWaresState = ClearItemWaresState
AutoLoot.ClearItemWaresState = ClearItemWaresState
_G.ResolveWaresOwner = ResolveWaresOwner
AutoLoot.ResolveWaresOwner = ResolveWaresOwner
_G.IsItemMarkedAsWares = IsItemMarkedAsWares
AutoLoot.IsItemMarkedAsWares = IsItemMarkedAsWares
