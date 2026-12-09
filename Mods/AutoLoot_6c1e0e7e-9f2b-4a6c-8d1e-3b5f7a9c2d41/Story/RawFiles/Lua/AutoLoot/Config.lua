-- AutoLoot/Config.lua
-- Configuration settings, party preferences, JSON persistence, and Osiris flag sync

_G.AutoLoot = _G.AutoLoot or {}
local AutoLoot = _G.AutoLoot

local CONFIG = {
	DEBUG = false,
	RADIUS = 10.0,
	PICKUP_USEFUL_BARRELS = false,
	PICKUP_PORTABLE_CONTAINERS = false,
	PROCESS_CORPSES = true,
	GROUND_ONLY = false,
	UNLOCK_IN_NORMAL_MODE = false,
	ALLOW_OWNED_CONTAINERS_IN_NORMAL = false,
	MIN_RARITY_TO_PICKUP = "Common",
	NOTIFY_VALUABLE_ITEMS = false,
	MARK_JUNK_AS_WARES = true,
	SEARCH_CONTAINERS = true,
	-- Never auto-pick story/quest items from the world, containers, or
	-- corpses. The player can still pick them up manually. nil means enabled
	-- for old saves; only an explicit false restores the old behaviour.
	PROTECT_STORY_ITEMS = true,
	-- Targeted post-pickup wares: only plates/forks/bowls/dishes/platters,
	-- eligible gems and paintings. Independent of MARK_JUNK_AS_WARES.
	AUTO_WARES_SELECTED_JUNK = true,
	-- Automatic bag sorting is opt-in. It is also used when loot is picked
	-- up, so a fresh save must not reorganise the party's inventory by itself.
	-- An explicit AutoLoot_SortNow / autoloot_sort still runs with force=true.
	SMART_BAG_SORTING = false,
	SMART_PARTY_DISTRIBUTION = true,
	-- Never hand an item to a member who cannot carry it (weight + item <=
	-- CarryWeightBase + CarryWeightPerStr * Strength, all in grams). If nobody
	-- has room, the item stays in the world and is retried later. nil means
	-- enabled for old saves; only explicit false restores the blind transfer.
	OVERLOAD_GUARD = true,
	-- Hidden NPC natural weapons (`_Animals_*`) are invisible and undroppable
	-- but still weigh a lot. Never collect them. Destructive cleanup of items
	-- that already reached a party inventory is opt-in: false keeps them;
	-- true removes them on load and via !autoloot_clean_animals. The dry-run
	-- command previews candidates even while this is false.
	REMOVE_ANIMAL_TEMPLATE_ITEMS = false,
	-- Rings/amulets/belts go to the member who already specializes in the
	-- stats they boost (+2 Warfare/+1 Intelligence -> warrior, +1 Thievery ->
	-- thief). Items without an attribute/ability bonus stay with the picker.
	-- nil means enabled for old saves; only explicit false disables it.
	SMART_ACCESSORY_ROUTING = true,
	-- Armor and weapons go to the member who uses their required attribute:
	-- Strength plate/swords -> warrior, Finesse leather/daggers/bows -> rogue
	-- or ranger, Intelligence cloth/staves/wands -> mage. nil means enabled for
	-- old saves; only explicit false disables it (Strength gear still routes).
	SMART_ATTRIBUTE_ROUTING = true,
	-- Shields go to the best shield user: Constitution and an already equipped
	-- shield dominate, SingleHanded is a tie-breaker. nil means enabled; only
	-- explicit false keeps shields with the picker.
	SMART_SHIELD_ROUTING = true,
	-- Grenades go to the party's best thrower, scored only by talents:
	-- Ambidextrous +20, Slingshot +15, Far Out Man +10. No attribute or lore
	-- ability contributes. nil means enabled; only explicit false disables it.
	SMART_GRENADE_ROUTING = true,
	-- Cleanup of food stored on the wrong living/undead member. The sweep is
	-- bounded and runs as part of an explicit manual inventory sort; it is
	-- never scheduled from load or per frame. nil means enabled for old saves;
	-- only explicit false disables it.
	LEGACY_FOOD_SWEEP = true,

	-- Harvest ripe Herb Gardens crops. Instant mode (the default) moves the
	-- ripe crop into the picker's inventory and uses it there: the gift bag
	-- goal then destroys the crop and adds the empty bucket (pot with soil)
	-- straight to the inventory, so there is no "use_loot" animation and no
	-- world plot left behind. Unripe crops are never touched. nil means
	-- enabled for old saves; only explicit false falls back to the vanilla
	-- world-use harvest.
	AUTO_HARVEST_GARDEN = true,
	GARDEN_INSTANT_HARVEST = true,

	-- Per-crop cooldown for the instant path (a retry of the same crop must not
	-- fire in the same frame).
	GARDEN_INSTANT_INTERVAL = 60,

	-- Instant harvest has no `use_loot` animation, so a whole bed can be reaped
	-- in one scan. Processing one plant per scan (SCAN_INTERVAL is 750 ms) felt
	-- slow. GARDEN_INSTANT_BURST is the maximum number of crops used inside a
	-- GARDEN_INSTANT_WINDOW slice of time; the cap keeps a single frame from
	-- queueing an unbounded number of item uses.
	GARDEN_INSTANT_BURST = 8,
	GARDEN_INSTANT_WINDOW = 400,

	-- Minimum time to wait for one vanilla world use action (walk + harvest
	-- animation + crop transform) before another plant is touched. Used only
	-- by the fallback path when instant harvest is disabled or fails.
	GARDEN_USE_TIMEOUT = 5000,

	-- An empty Herb Gardens plot (bucket with soil, crop already harvested) is
	-- collected only after it has been seen empty for this long: a just-planted
	-- bucket can be visible for a moment before its GROWING status is applied,
	-- and uprooting it then would silently destroy the garden.
	GARDEN_EMPTY_PLOT_GRACE = 2000,

	SCAN_INTERVAL = 750,
	SCAN_INTERVAL_CONTAINER = 750,
	SCAN_INTERVAL_ITEM = 1500,
	SCAN_INTERVAL_CORPSE = 1500,
	USE_SPLIT_SCAN = true,
	-- A single scan used to empty a whole pile in one synchronous loop. Work is
	-- now drained in small slices: at most this many entries and this many
	-- milliseconds per tick, with the rest continuing on the next frame.
	SCAN_BATCH_ITEMS = 12,
	SCAN_BATCH_MS = 25,
	-- A large container or corpse is drained in the same kind of bounded
	-- slices. The scanner requeues the entry while this budget is exhausted, so
	-- one oversized inventory cannot freeze the frame.
	CONTAINER_BATCH_MS = 20,

	STEALTH_WINDOW = 800,
	TOGGLE_DEBOUNCE = 400,
	CRIME_SUPPRESS_INTERVAL = 5000,
	LUCK_CACHE_TTL = 2000,
	OPENED_CONTAINER_TTL = 300000,
	DEAD_GUID_TTL = 20000,

	HOOK_DEBOUNCE = 150,
	HOOK_RETRY_DELAYS = { 0, 100, 300, 750, 1500, 3000, 5000, 8000, 12000, 18000 },
	OPEN_RECHECK_DELAY = 250,

	UNCOLLECTABLE_TTL = 300000,
	LEVEL_CONTAINER_REFRESH_INTERVAL = 30000,
	-- Pickup-only mode: dropped items are tracked by Osiris events, not by a
	-- periodic inventory snapshot. The 1 s poll was a second full inventory read.
	USE_DROP_POLLING = false,
	-- An item that just left a player's inventory stays excluded from
	-- auto-collection only for this long. Previously the exclusion was
	-- permanent, so one mass inventory removal (wares transfer, sold or
	-- confiscated bag) blacklisted every nearby item for the rest of the
	-- Lua session and RunScan reported accepted=0.
	DROPPED_ITEM_GRACE = 15000,

	VALIDATE_LUCK_TABLES = true,

	MIN_RARITY_FOR_NOTIFY = "Rare",
	RARITY_RANK = { Common = 0, Uncommon = 1, Rare = 2, Epic = 3, Legendary = 4, Divine = 5, Unique = 6 },

	WHITELIST_KEYWORDS = {
		"potion",
		"painting",
		"torn_painting",
		"flask",
		"bottle",
		"egg",
		"pillow",
		"soap",
		"feather",
		"rcp",
		"recipe",
	},

	USEFUL_BARREL_KEYWORDS = {
		"water",
		"oil",
		"poison",
		"beer",
		"deathfog",
		"death_fog",
		"death",
		"fog",
		"ooze",
		"slime",
		"mud",
		"sap",
		"acid",
		"venom",
		"toxic",
	},
	USEFUL_BARREL_IGNORE_STORY = true,

	PORTABLE_PICKUP_WHITELIST = {
		"crate",
		"chest",
		"basket",
		"barrel",
		"bucket",
		"pouch",
		"backpack",
		"purse",
		"bag",
		"cont_",
	},
	PORTABLE_PICKUP_KNOWN_ROOTS = {
		["cont_arena_humans_citz_barrel_a"] = true,
		["cont_arena_humans_citz_crate_a"] = true,
		["cont_arenachest_blue"] = true,
		["cont_arenachest_green"] = true,
		["cont_arenachest_red"] = true,
		["cont_arenachest_teal"] = true,
		["cont_arenachest_yellow"] = true,
		["cont_barrel_a_blessed"] = true,
		["cont_barrel_a_cursed"] = true,
		["cont_barrel_a_deathfog"] = true,
		["cont_barrel_a_water"] = true,
		["cont_barrel_oil_a"] = true,
		["cont_barrel_ooze_a"] = true,
		["cont_basketbig_a"] = true,
		["cont_basketbig_b"] = true,
		["cont_basketbig_c"] = true,
		["cont_gm_bag_biggold_a"] = true,
		["cont_grain_sack_a"] = true,
		["cont_humans_backpack_merchant_a"] = true,
		["cont_humans_citz_bag_a"] = true,
		["cont_humans_citz_bag_b"] = true,
		["cont_humans_citz_bag_c"] = true,
		["cont_humans_citz_barrel_a"] = true,
		["cont_humans_citz_barrel_a_lid"] = true,
		["cont_humans_citz_barrel_b"] = true,
		["cont_humans_citz_barrel_c"] = true,
		["cont_humans_citz_barrel_marked_a"] = true,
		["cont_humans_citz_basket_a1"] = true,
		["cont_humans_citz_basket_a2"] = true,
		["cont_humans_citz_basket_a3"] = true,
		["cont_humans_citz_basket_b"] = true,
		["cont_humans_citz_basket_c"] = true,
		["cont_humans_citz_basket_c2"] = true,
		["cont_humans_citz_basket_c3"] = true,
		["cont_humans_citz_basket_veggie_a"] = true,
		["cont_humans_citz_basket_veggie_b"] = true,
		["cont_humans_citz_chest_a"] = true,
		["cont_humans_citz_chest_rich_a"] = true,
		["cont_humans_citz_chest_used_a"] = true,
		["cont_humans_citz_crate_a"] = true,
		["cont_humans_citz_crate_a_metal_a"] = true,
		["cont_humans_citz_crate_a_metal_a_skull"] = true,
		["cont_humans_citz_crate_a_skull"] = true,
		["cont_humans_citz_crate_b"] = true,
		["cont_humans_citz_crate_b_metal_a"] = true,
		["cont_humans_citz_crate_b_metal_a_skull"] = true,
		["cont_humans_citz_crate_b_skull"] = true,
		["cont_humans_citz_crate_marked_a"] = true,
		["cont_humans_citz_package_a"] = true,
		["cont_humans_citz_package_b"] = true,
		["cont_jewellerybox"] = true,
		["cont_vase_greek_a"] = true,
		["cont_vase_greek_b"] = true,
		["cont_vase_greek_c"] = true,
		["cont_vase_greek_d"] = true,
		["fur_bar_barrel_small_a"] = true,
		["fur_humans_blacksmith_crate_a"] = true,
		["fur_humans_blacksmith_crate_b"] = true,
		["fur_humans_blacksmith_crate_c"] = true,
		["fur_humans_blacksmith_crate_d"] = true,
		["fur_humans_blacksmith_crate_e"] = true,
		["fur_humans_citz_kitchen_barrel_a"] = true,
		["fur_humans_citz_kitchen_barrel_b"] = true,
		["fur_humans_fishcrate_a"] = true,
		["fur_humans_fishfactory_bucket_a"] = true,
		["fur_humans_fishfactory_bucket_b"] = true,
		["fur_humans_fishfactory_bucket_voidwoken_a"] = true,
		["fur_humans_fishfactory_bucket_voidwoken_b"] = true,
		["fur_humans_pettoy_sleepingbasket"] = true,
		["fur_lizards_citz_vase_a"] = true,
		["fur_lizards_citz_vase_b"] = true,
		["fur_lizards_citz_vase_c"] = true,
		["fur_rich_chest_a"] = true,
		["fur_rich_chest_a_steel"] = true,
		["fur_rich_chest_b"] = true,
		["fur_rich_chest_falling_a"] = true,
		["gamemaster_rewardbag_smallgold"] = true,
		["gamemaster_rewardchest_empty"] = true,
		["gamemaster_rewardchest_gold"] = true,
		["gamemaster_rewardchest_medium"] = true,
		["gamemaster_rewardchest_small"] = true,
		["gamemaster_rewardchest_tiny"] = true,
		["loot_backpack_a"] = true,
		["loot_backpack_a_sourcehunter"] = true,
		["loot_coinpurse_a"] = true,
		["loot_pouch_a"] = true,
		["loot_pouch_a_purple"] = true,
		["ndl_arenachest"] = true,
		["quest_arx_doctorsbarrel"] = true,
		["quest_cos_loot_coinpurse_a"] = true,
		["quest_giftbox"] = true,
		["quest_reward_big"] = true,
		["quest_reward_small"] = true,
		["unique_arx_toyscenery_barrel"] = true,
		["con_gyh_seedling_bucket"] = true,
	},
	PORTABLE_PICKUP_BLACKLIST = {
		"sack",
		"grain",
		"burlap",
		"hay",
		"straw",
		"woodpile",
		"wood_pile",
		"haybale",
		"hay_bale",
		"tinder",
		"firewood",
		"donotuse",
		"ftj_cont",
	},

	NEARBY_CONTAINER_RADIUS = 4.0,
	EMPTY_RECHECK_ATTEMPTS = 8,
	EMPTY_RECHECK_TTL = 300000,

	NEARBY_TEMPLATE_HINTS = {
		"henhouse",
		"bookcase",
		"bookrow",
		"cupboard",
		"shelf",
		"chest",
		"wardrobe",
		"cabinet",
		"bookshelf",
		"vase",
		"urn",
		"amphora",
		"vas_",
		"_vas",
		"cont_vas",
		"basket",
		"cont_basket",
		"fish_rack",
		"rack",
		"cart",
	},
	BANNED_STAT_PREFIXES = {
		"Gen_Door",
		"Gen_Wood",
		"Gen_Stone",
		"Gen_LightSource",
		"Gen_Container",
		"Gen_Wood_Indestructible",
		"Chair_",
		"Stool_",
		"Bench_",
		"Furniture_",
		"Table_",
		"Shelf_",
		"Cupboard_",
		"Wardrobe_",
		"Sarcophagus",
		"Grave_",
		"Tomb_",
		"Candelab",
		"Chandelier",
		"Brazier",
		"Campfire",
		"Fireplace",
		"Anvil",
		"Forge",
		"Loom",
	},
	BANNED_STAT_KEYWORDS = {
		"chair",
		"stool",
		"bench",
		"table_",
		"_table",
		"bed_",
		"_bed",
		"cot",
		"hammock",
		"bunk",
		"candelab",
		"chandelier",
		"brazier",
		"campfire",
		"fireplace",
		"anvil",
		"forge",
		"loom",
		"whetstone",
		"cauldron",
		"furniture",
		"shelf",
		"cupboard",
		"wardrobe",
		"cabinet",
		"bookcase",
		"dresser",
		"nightstand",
		"drawer",
		"sign",
		"banner",
		"lantern_",
		"torch_",
		"statue",
		"monument",
		"pillar",
		"column",
		"fence",
		"gate",
		"door",
		"window",
		"crate_",
		"_crate",
		"barrel_",
		"_barrel",
		"sack_",
		"_sack",
		"basket",
		"citz_stool",
		"citz_bench",
		"citz_table",
		"citz_chair",
		"poor_chair",
		"poor_stool",
		"poor_bench",
		"rich_table",
		"rich_chair",
		"camping_tent",
		"ship_interior_lantern",
		"lightsource",
		"light_source",
		"lts_",
		"candle",
		"candlestick",
		"candelab",
		"candelabra",
		"lantern",
		"torch",
		"vase",
		"urn",
		"amphora",
		"flower_pot",
		"plant_pot",
		"pot_plant",
		"pot_flower",
		"clay_pot",
		"decorative_pot",
		"pot",
		"planter",
		"flowerpot",
		"plantpot",
		"teapot",
		"washtub",
		"wash_tub",
		"washingtub",
		"washing_tub",
		"washboard",
		"wash_board",
		"tubboard",
		"tub_board",
		"washing tub",
		"washing board",
		"bathtub",
		"bath_tub",
		"trough",
		"stove",
		"heater",
		"lizardheater",
	},
	UTILITY_KEYWORDS = {
		"key",
		"magnifyingglass",
		"magnifying_glass",
		"shovel",
		"bedroll",
		"sleepingbag",
		"sleeping_bag",
		"sleeping bag",
		"tent",
		"camping",
		"lockpick",
		"trapkit",
		"trap_kit",
		-- "Саперный набор" / Trap Disarming Kit: stat TOOL_Trap_DisarmToolkit.
		-- Its id contains "trap", so it must be recognised as a tool before the
		-- terrain-trap guard; it is also a quest-relevant tool in Act 3.
		"disarmtoolkit",
		"disarm_toolkit",
		"disarm toolkit",
		"tool_trap",
		"repair",
		"shaft",
		"craft_",
		"hammer",
		"pickaxe",
		"fishing",
		"bucket",
		"rope",
		"shell",
		"clam",
		"oyster",
		"mussel",
		"cockle",
		"scallop",
		"crab_shell",
		"cookingpot",
		"cooking_pot",
		"kitchen_pot",
		"pot_cooking",
		"pillow",
		"cushion",
		"soap",
		"feather",
		"plate",
		"dish",
		"bowl",
		"platter",
		"saucer",
		"tray",
		"fork",
		"spoon",
		"knife",
		"cutlery",
		"tableware",
		"cup",
		"mug",
		"goblet",
		"chalice",
		"glass",
		"relic",
		"ingot",
		"bone",
		"skull",
		"brush",
		"comb",
		"quill",
		"inkpot",
		"bottle",
		"flask",
	},

	PROTECTED_CONTAINER_KEYWORDS = {
		"playerchest",
		"player_chest",
		"playerstash",
		"player_stash",
		"personal_stash",
		"personalstash",
		"personal_chest",
		"personalchest",
		"companion_chest",
		"companionchest",
		"companion_storage",
		"companionstorage",
		"lady_vengeance",
		"ladyvengeance",
		"vengeance_storage",
		"vengeancestorage",
	},

	-- Destructive cleanup for NPC loot stuck in party inventories. A prefix match
	-- alone is not enough: the item must also have CanBePickedUp == false AND
	-- CanBeMoved == false. Story items, keys, containers, equipped items and
	-- all equipable weapons/armor (including normal skeleton weapons) are always
	-- kept. Disabled by default; enable only after checking the cleanup log.
	REMOVE_STUCK_NPC_LOOT = false,
	-- Safety valve: when cleanup is enabled, only log what would be removed.
	-- Set to false only after checking the dry-run log.
	STUCK_NPC_LOOT_DRY_RUN = true,

	LOG_TO_FILE = false,
	LOG_FILE = "AutoLoot_Log.txt",
	LOG_FLUSH_INTERVAL = 1000,
	LOG_FILE_MAX_LINES = 1000,
	LOG_FILE_BUFFER_LINES = 5000,
}

AutoLoot.CONFIG = CONFIG
if _G.CONFIG == nil then
	_G.CONFIG = CONFIG
end

local DEFAULT_PLAYER_CONFIG = {
	DEBUG = false,
	RADIUS = 10.0,
	PICKUP_USEFUL_BARRELS = false,
	PICKUP_PORTABLE_CONTAINERS = false,
	PROCESS_CORPSES = true,
	GROUND_ONLY = false,
	UNLOCK_IN_NORMAL_MODE = false,
	ALLOW_OWNED_CONTAINERS_IN_NORMAL = false,
	MIN_RARITY_TO_PICKUP = "Common",
	NOTIFY_VALUABLE_ITEMS = false,
	MARK_JUNK_AS_WARES = true,
	SEARCH_CONTAINERS = true,
	-- Never auto-pick story/quest items from the world, containers, or
	-- corpses. The player can still pick them up manually. nil means enabled
	-- for old saves; only an explicit false restores the old behaviour.
	PROTECT_STORY_ITEMS = true,
	AUTO_WARES_SELECTED_JUNK = true,
	-- Automatic bag sorting is opt-in; manual sort still runs with force=true.
	SMART_BAG_SORTING = false,
	SMART_PARTY_DISTRIBUTION = true,
	OVERLOAD_GUARD = true,
	-- Destructive hidden-NPC cleanup is opt-in; the dry-run command still works.
	REMOVE_ANIMAL_TEMPLATE_ITEMS = false,
	SMART_ACCESSORY_ROUTING = true,
	SMART_ATTRIBUTE_ROUTING = true,
	-- Shields go to the best shield user: Constitution and an already equipped
	-- shield dominate, SingleHanded is a tie-breaker. nil means enabled; only
	-- explicit false keeps shields with the picker.
	SMART_SHIELD_ROUTING = true,
	SMART_GRENADE_ROUTING = true,
	LEGACY_FOOD_SWEEP = true,
	AUTO_HARVEST_GARDEN = true,
	GARDEN_INSTANT_HARVEST = true,
	-- Base capacity in grams. The effective limit is this value plus
	-- CarryWeightPerStr (10000 g) per point of Strength. The engine uses
	-- 900000 as the base, so Strength 10 gives 1000 kg and Strength 13
	-- gives 1030 kg. Keep the default at 900000 or the displayed capacity
	-- and the overload guard will disagree with the game.
	CARRY_WEIGHT_BOOST = 900000,
	AURA_MODE = 0,
}
AutoLoot.DEFAULT_PLAYER_CONFIG = DEFAULT_PLAYER_CONFIG
if _G.DEFAULT_PLAYER_CONFIG == nil then
	_G.DEFAULT_PLAYER_CONFIG = DEFAULT_PLAYER_CONFIG
end

local function ResolvePlayerGuid(charGuid)
	if not charGuid or charGuid == "" then
		return nil
	end
	local s = tostring(charGuid)
	if s == "S_Player" then
		local leader = (AutoLoot.GetPartyLeaderGuid and AutoLoot.GetPartyLeaderGuid())
			or (_G.GetPartyLeaderGuid and _G.GetPartyLeaderGuid())
		if leader and leader ~= "S_Player" then
			return ResolvePlayerGuid(leader)
		end
		return "s_player"
	end
	local raw = s:match(
		"[a-f0-9]%x%x%x%x%x%x%x%-[a-f0-9]%x%x%x%-[a-f0-9]%x%x%x%-[a-f0-9]%x%x%x%-[a-f0-9]%x%x%x%x%x%x%x%x%x%x%x"
	)
	if raw then
		return raw:lower()
	end
	return s:lower()
end

local function CreateDefaultPlayerConfig()
	local cfg = {}
	for k, v in pairs(DEFAULT_PLAYER_CONFIG) do
		cfg[k] = v
	end
	return cfg
end

AutoLoot.PlayerConfigs = AutoLoot.PlayerConfigs or {}
_G.PlayerConfigs = AutoLoot.PlayerConfigs

AutoLoot.GetPlayerConfig = function(charGuid, createIfMissing)
	local key = ResolvePlayerGuid(charGuid)
	if not key or key == "" then
		local leader = (AutoLoot.GetPartyLeaderGuid and AutoLoot.GetPartyLeaderGuid())
			or (_G.GetPartyLeaderGuid and _G.GetPartyLeaderGuid())
		key = ResolvePlayerGuid(leader) or "default"
	end
	if createIfMissing == false then
		return AutoLoot.PlayerConfigs[key]
	end
	if not AutoLoot.PlayerConfigs[key] then
		local base = AutoLoot.PlayerConfigs["default"] or DEFAULT_PLAYER_CONFIG
		local cfg = {}
		for k, v in pairs(base) do
			cfg[k] = v
		end
		if CONFIG and CONFIG.DEBUG ~= nil then
			cfg.DEBUG = CONFIG.DEBUG
		end
		AutoLoot.PlayerConfigs[key] = cfg
	else
		if CONFIG and CONFIG.DEBUG ~= nil then
			AutoLoot.PlayerConfigs[key].DEBUG = CONFIG.DEBUG
		end
	end
	return AutoLoot.PlayerConfigs[key]
end

-- Read the same defaults a newly initialized character would receive.
function AutoLoot.GetPlayerSettings(charGuid)
	return AutoLoot.GetPlayerConfig(charGuid, false) or AutoLoot.PlayerConfigs.default or DEFAULT_PLAYER_CONFIG
end

AutoLoot.Config = setmetatable({}, {
	__index = function(_, k)
		return AutoLoot.GetPlayerSettings()[k]
	end,
	__newindex = function(_, k, v)
		local cfg = AutoLoot.GetPlayerConfig()
		cfg[k] = v
	end,
})

AutoLoot.SETTINGS_FILE = "AutoLoot_Settings.json"

-- Settings arrive from a user-editable JSON file. Never copy a value blindly:
-- a table RADIUS used to crash math.floor, and an out-of-range value could make
-- every scan query a huge area. Unknown keys are ignored.
local function ClampCarryWeightBoost(value)
	return math.max(0, math.min(10000000, math.floor(tonumber(value) or 900000)))
end
AutoLoot.ClampCarryWeightBoost = ClampCarryWeightBoost

local function SanitizePlayerConfig(input)
	local cfg = CreateDefaultPlayerConfig()
	if type(input) ~= "table" then
		return cfg
	end
	for key, default in pairs(DEFAULT_PLAYER_CONFIG) do
		local value = input[key]
		if value ~= nil then
			local t = type(default)
			if t == "boolean" then
				if type(value) == "boolean" then
					cfg[key] = value
				end
			elseif t == "number" then
				local n = tonumber(value)
				if n ~= nil and n == n and n ~= math.huge and n ~= -math.huge then
					cfg[key] = n
				end
			elseif t == "string" then
				if type(value) == "string" then
					cfg[key] = value
				end
			end
		end
	end
	local radius = math.max(0, math.min(30, tonumber(cfg.RADIUS) or 10))
	local radiusChoices = { 5, 10, 15, 20, 30 }
	local nearest = radiusChoices[1]
	for _, choice in ipairs(radiusChoices) do
		if math.abs(choice - radius) < math.abs(nearest - radius) then
			nearest = choice
		end
	end
	cfg.RADIUS = nearest
	cfg.CARRY_WEIGHT_BOOST = ClampCarryWeightBoost(cfg.CARRY_WEIGHT_BOOST)
	cfg.AURA_MODE = math.floor(math.max(0, math.min(2, tonumber(cfg.AURA_MODE) or 0)))
	if not (AutoLoot.RARITY_FLAGS and AutoLoot.RARITY_FLAGS[1]) then
		-- RARITY_FLAGS is defined below this loader; the whitelist literal is stable.
	end
	local validRarity =
		{ Common = true, Uncommon = true, Rare = true, Epic = true, Legendary = true, Divine = true, Unique = true }
	if not validRarity[cfg.MIN_RARITY_TO_PICKUP] then
		cfg.MIN_RARITY_TO_PICKUP = "Common"
	end
	if type(input.SMART_BAG_SORTING_MIGRATION) == "boolean" then
		cfg.SMART_BAG_SORTING_MIGRATION = input.SMART_BAG_SORTING_MIGRATION
	end
	return cfg
end
AutoLoot.SanitizePlayerConfig = SanitizePlayerConfig

AutoLoot.SETTINGS_BACKUP = AutoLoot.SETTINGS_FILE .. ".bak"
AutoLoot.SETTINGS_PENDING = AutoLoot.SETTINGS_FILE .. ".new"
AutoLoot.SettingsGeneration = tonumber(AutoLoot.SettingsGeneration) or 0

local function ReadSettingsRaw(path)
	local ok, content = pcall(function()
		return Ext.IO.LoadFile(path)
	end)
	if not ok or type(content) ~= "string" or content == "" then
		return nil
	end
	return content
end

local function ParseSettingsRaw(raw)
	if type(raw) ~= "string" or raw == "" then
		return nil
	end
	local ok, data = pcall(function()
		return Ext.Json.Parse(raw)
	end)
	if not ok or type(data) ~= "table" then
		return nil
	end
	return data
end

local function SettingsGeneration(data)
	local value = tonumber(data and data._AUTO_LOOT_SAVE_GEN)
	if not value or value ~= value or value < 0 or value == math.huge then
		return 0
	end
	return math.floor(value)
end

local function WriteSettingsRaw(path, raw, expectedGeneration)
	local ok, result = pcall(function()
		return Ext.IO.SaveFile(path, raw)
	end)
	if not ok or result == false then
		return false
	end
	-- Ext.IO has no rename, so verify every write by reading it back. A
	-- truncated or partially flushed JSON must never replace a good file.
	local data = ParseSettingsRaw(ReadSettingsRaw(path))
	return data ~= nil and SettingsGeneration(data) == expectedGeneration
end

AutoLoot.SaveSettingsToFile = function()
	local payload = {}
	for k, v in pairs(AutoLoot.PlayerConfigs) do
		if type(v) == "table" then
			if AutoLoot.State then
				local st = AutoLoot.State[k] or AutoLoot.State[k:lower()]
				if st ~= nil then
					v.AURA_MODE = st
				end
			end
			payload[k] = v
		end
	end
	local currentRaw = ReadSettingsRaw(AutoLoot.SETTINGS_FILE)
	local currentData = ParseSettingsRaw(currentRaw)
	local currentGeneration = currentData and SettingsGeneration(currentData) or 0
	local generation = math.max(tonumber(AutoLoot.SettingsGeneration) or 0, currentGeneration) + 1
	payload._AUTO_LOOT_SAVE_GEN = generation

	local okJson, json = pcall(function()
		return Ext.Json.Stringify(payload)
	end)
	if not okJson or type(json) ~= "string" or json == "" then
		if AutoLoot.Log then
			AutoLoot.Log("[AutoLoot] Settings serialization failed: " .. tostring(json))
		end
		return false
	end

	-- Snapshot the current valid main file before replacing it. If the main
	-- write is interrupted, the loader can fall back to this copy.
	if currentRaw and currentData then
		local backupOk = WriteSettingsRaw(AutoLoot.SETTINGS_BACKUP, currentRaw, SettingsGeneration(currentData))
		if not backupOk and AutoLoot.Log and CONFIG and CONFIG.DEBUG then
			AutoLoot.Log("[AutoLoot] Settings backup write failed: " .. AutoLoot.SETTINGS_BACKUP)
		end
	end

	-- Write and verify the sidecar first. It always contains the newest
	-- complete payload and survives a failed/truncated main write.
	if not WriteSettingsRaw(AutoLoot.SETTINGS_PENDING, json, generation) then
		if AutoLoot.Log then
			AutoLoot.Log("[AutoLoot] Settings sidecar write failed: " .. AutoLoot.SETTINGS_PENDING)
		end
		return false
	end
	AutoLoot.SettingsGeneration = generation
	if not WriteSettingsRaw(AutoLoot.SETTINGS_FILE, json, generation) then
		if AutoLoot.Log then
			AutoLoot.Log("[AutoLoot] Settings main write failed; newest copy retained in " .. AutoLoot.SETTINGS_PENDING)
		end
		return false
	end
	if AutoLoot.Log and CONFIG and CONFIG.DEBUG then
		AutoLoot.Log("[AutoLoot] Saved individual player settings to " .. AutoLoot.SETTINGS_FILE)
	end
	return true
end

AutoLoot.LoadSettingsFromFile = function()
	local candidates = {}
	for _, path in ipairs({
		AutoLoot.SETTINGS_FILE,
		AutoLoot.SETTINGS_PENDING,
		AutoLoot.SETTINGS_BACKUP,
	}) do
		local raw = ReadSettingsRaw(path)
		local data = ParseSettingsRaw(raw)
		if raw and data then
			candidates[#candidates + 1] = {
				path = path,
				raw = raw,
				data = data,
				generation = SettingsGeneration(data),
			}
		end
	end
	if #candidates == 0 then
		return false
	end

	-- Prefer the newest complete generation. Main wins ties; the sidecar and
	-- backup are recovery copies from interrupted writes.
	local pathOrder = {
		[AutoLoot.SETTINGS_FILE] = 1,
		[AutoLoot.SETTINGS_PENDING] = 2,
		[AutoLoot.SETTINGS_BACKUP] = 3,
	}
	table.sort(candidates, function(a, b)
		if a.generation ~= b.generation then
			return a.generation > b.generation
		end
		return (pathOrder[a.path] or 99) < (pathOrder[b.path] or 99)
	end)
	local chosen = candidates[1]
	AutoLoot.SettingsGeneration = chosen.generation

	if chosen.path ~= AutoLoot.SETTINGS_FILE then
		local restored = WriteSettingsRaw(AutoLoot.SETTINGS_FILE, chosen.raw, chosen.generation)
		if not restored and AutoLoot.Log then
			AutoLoot.Log("[AutoLoot] Could not restore settings from " .. chosen.path)
		end
	end

	local data = chosen.data
	local configs = AutoLoot.PlayerConfigs
	for key in pairs(configs) do
		configs[key] = nil
	end
	-- 1. Check if legacy flat format
	if data.RADIUS ~= nil then
		local def = SanitizePlayerConfig(data)
		-- One-time migration: SMART_BAG_SORTING used to default to true.
		-- Disable it once for old saves so newly looted items are no longer
		-- silently moved into bags. Re-enabling it later sets the marker.
		if def.SMART_BAG_SORTING_MIGRATION ~= true then
			def.SMART_BAG_SORTING = false
			def.SMART_BAG_SORTING_MIGRATION = true
		end
		AutoLoot.PlayerConfigs["default"] = def
		if AutoLoot.Log and CONFIG and CONFIG.DEBUG then
			AutoLoot.Log("[AutoLoot] Loaded legacy flat settings as default from " .. chosen.path)
		end
		return true
	end

	-- 2. Per-player format: { [charKey] = { RADIUS = ..., ... } }
	local count = 0
	local defaultConfig = CreateDefaultPlayerConfig()
	for charKey, pCfg in pairs(data) do
		if charKey ~= "_AURA_MODE" and type(pCfg) == "table" then
			local k = tostring(charKey):lower()
			if k == "default" then
				-- The default entry is real saved state, not just a generated
				-- template. Apply it, then run the same one-time bag-sorting
				-- migration for files written before the marker existed.
				defaultConfig = SanitizePlayerConfig(pCfg)
				if pCfg.SMART_BAG_SORTING_MIGRATION ~= true then
					defaultConfig.SMART_BAG_SORTING = false
					defaultConfig.SMART_BAG_SORTING_MIGRATION = true
				end
			else
				local cfg = SanitizePlayerConfig(pCfg)
				-- Same one-time migration for existing per-character
				-- entries. Without this, old saves keep bag sorting on
				-- even though the new default is off.
				if pCfg.SMART_BAG_SORTING_MIGRATION ~= true then
					cfg.SMART_BAG_SORTING = false
					cfg.SMART_BAG_SORTING_MIGRATION = true
				end
				AutoLoot.PlayerConfigs[k] = cfg
				count = count + 1
			end
		end
	end
	AutoLoot.PlayerConfigs["default"] = defaultConfig
	if AutoLoot.Log and CONFIG and CONFIG.DEBUG then
		AutoLoot.Log(string.format("[AutoLoot] Loaded settings for %d player(s) from %s", count, chosen.path))
	end
	return true
end

AutoLoot.RADIUS_FLAGS = {
	{ "AutoLoot_Radius_5", 5.0 },
	{ "AutoLoot_Radius_10", 10.0 },
	{ "AutoLoot_Radius_15", 15.0 },
	{ "AutoLoot_Radius_20", 20.0 },
	{ "AutoLoot_Radius_30", 30.0 },
}

AutoLoot.RARITY_FLAGS = { "Common", "Uncommon", "Rare", "Epic", "Legendary", "Divine", "Unique" }

local function SyncOsirisFlagsForPlayerImpl(charGuid)
	if not charGuid or charGuid == "" then
		return
	end
	local cfg = AutoLoot.GetPlayerConfig(charGuid)

	local targets = { charGuid }
	local raw = ResolvePlayerGuid(charGuid)
	if raw and raw ~= charGuid then
		table.insert(targets, raw)
		table.insert(targets, "CHARACTERGUID_" .. raw)
	end
	if tostring(charGuid) == "S_Player" or raw == "s_player" then
		table.insert(targets, "S_Player")
	end

	-- Вспомогательная функция: меняет флаг только если он отличается
	local function applyFlag(t, name, state)
		local current
		local ok = pcall(function()
			current = Osi.ObjectGetFlag(t, name)
		end)
		-- On a failed read, write the requested state instead of assuming the
		-- flag is already clear; otherwise a stale On flag can survive.
		if not ok then
			current = nil
		end
		if state then
			if current ~= 1 then
				pcall(function()
					Osi.ObjectSetFlag(t, name, 1)
				end)
			end
		else
			if current ~= 0 then
				pcall(function()
					Osi.ObjectClearFlag(t, name)
				end)
			end
		end
	end

	for _, t in ipairs(targets) do
		-- 1. Радиус
		local curR = math.floor(cfg.RADIUS or 10)
		for _, rf in ipairs(AutoLoot.RADIUS_FLAGS) do
			local rVal = math.floor(rf[2])
			applyFlag(t, rf[1], rVal == curR)
		end

		-- 2. Переключатели (Toggles)
		applyFlag(t, "AutoLoot_On_UsefulBarrels", cfg.PICKUP_USEFUL_BARRELS)
		applyFlag(t, "AutoLoot_Off_UsefulBarrels", not cfg.PICKUP_USEFUL_BARRELS)

		applyFlag(t, "AutoLoot_On_Corpses", cfg.PROCESS_CORPSES)
		applyFlag(t, "AutoLoot_Off_Corpses", not cfg.PROCESS_CORPSES)

		applyFlag(t, "AutoLoot_On_GroundOnly", cfg.GROUND_ONLY)
		applyFlag(t, "AutoLoot_Off_GroundOnly", not cfg.GROUND_ONLY)

		applyFlag(t, "AutoLoot_On_PortableContainers", cfg.PICKUP_PORTABLE_CONTAINERS)
		applyFlag(t, "AutoLoot_Off_PortableContainers", not cfg.PICKUP_PORTABLE_CONTAINERS)

		applyFlag(t, "AutoLoot_On_UnlockNormal", cfg.UNLOCK_IN_NORMAL_MODE)
		applyFlag(t, "AutoLoot_Off_UnlockNormal", not cfg.UNLOCK_IN_NORMAL_MODE)

		applyFlag(t, "AutoLoot_On_Notify", cfg.NOTIFY_VALUABLE_ITEMS)
		applyFlag(t, "AutoLoot_Off_Notify", not cfg.NOTIFY_VALUABLE_ITEMS)

		applyFlag(t, "AutoLoot_On_MarkWares", cfg.MARK_JUNK_AS_WARES)
		applyFlag(t, "AutoLoot_Off_MarkWares", not cfg.MARK_JUNK_AS_WARES)

		applyFlag(t, "AutoLoot_On_BagSorting", cfg.SMART_BAG_SORTING)
		applyFlag(t, "AutoLoot_Off_BagSorting", not cfg.SMART_BAG_SORTING)

		applyFlag(t, "AutoLoot_On_PartyDistribution", cfg.SMART_PARTY_DISTRIBUTION)
		applyFlag(t, "AutoLoot_Off_PartyDistribution", not cfg.SMART_PARTY_DISTRIBUTION)

		applyFlag(t, "AutoLoot_On_AllowOwned", cfg.ALLOW_OWNED_CONTAINERS_IN_NORMAL)
		applyFlag(t, "AutoLoot_Off_AllowOwned", not cfg.ALLOW_OWNED_CONTAINERS_IN_NORMAL)

		-- Advanced toggles. These flags are also used by the settings-book
		-- advanced page; keep them in sync with ObjectFlagSet in BootstrapServer.
		local advancedToggles = {
			{ "AutoLoot_On_SearchContainers", "AutoLoot_Off_SearchContainers", cfg.SEARCH_CONTAINERS },
			{ "AutoLoot_On_ProtectStoryItems", "AutoLoot_Off_ProtectStoryItems", cfg.PROTECT_STORY_ITEMS },
			{ "AutoLoot_On_AutoWaresJunk", "AutoLoot_Off_AutoWaresJunk", cfg.AUTO_WARES_SELECTED_JUNK },
			{ "AutoLoot_On_OverloadGuard", "AutoLoot_Off_OverloadGuard", cfg.OVERLOAD_GUARD },
			{ "AutoLoot_On_AccessoryRouting", "AutoLoot_Off_AccessoryRouting", cfg.SMART_ACCESSORY_ROUTING },
			{ "AutoLoot_On_AttributeRouting", "AutoLoot_Off_AttributeRouting", cfg.SMART_ATTRIBUTE_ROUTING },
			{ "AutoLoot_On_ShieldRouting", "AutoLoot_Off_ShieldRouting", cfg.SMART_SHIELD_ROUTING },
			{ "AutoLoot_On_GrenadeRouting", "AutoLoot_Off_GrenadeRouting", cfg.SMART_GRENADE_ROUTING },
			{ "AutoLoot_On_LegacyFoodSweep", "AutoLoot_Off_LegacyFoodSweep", cfg.LEGACY_FOOD_SWEEP },
			{ "AutoLoot_On_AutoHarvestGarden", "AutoLoot_Off_AutoHarvestGarden", cfg.AUTO_HARVEST_GARDEN },
			{ "AutoLoot_On_GardenInstantHarvest", "AutoLoot_Off_GardenInstantHarvest", cfg.GARDEN_INSTANT_HARVEST },
		}
		for _, toggle in ipairs(advancedToggles) do
			applyFlag(t, toggle[1], toggle[3])
			applyFlag(t, toggle[2], not toggle[3])
		end

		-- 3. Редкость
		local curRar = tostring(cfg.MIN_RARITY_TO_PICKUP or "Common")
		for _, rf in ipairs(AutoLoot.RARITY_FLAGS) do
			local fName = "AutoLoot_Rarity_" .. rf
			applyFlag(t, fName, rf == curRar)
		end
	end

	if AutoLoot.UpdatePartyCarryWeight then
		AutoLoot.UpdatePartyCarryWeight()
		AutoLoot.ClearObsoleteEncumbrance(charGuid)
	end
end

AutoLoot.SyncOsirisFlagsForPlayer = function(charGuid)
	AutoLoot.InFlagSync = true
	local ok, err = pcall(SyncOsirisFlagsForPlayerImpl, charGuid)
	AutoLoot.InFlagSync = false
	if not ok and AutoLoot.Log then
		AutoLoot.Log("[AutoLoot] SyncOsirisFlagsForPlayer failed: " .. tostring(err), true)
	end
end

AutoLoot.SyncInGameSettings = function(char)
	local targets = {}
	if char and char ~= "" then
		table.insert(targets, char)
	elseif AutoLoot.GetCachedPlayers then
		targets = AutoLoot.GetCachedPlayers()
	end

	for _, g in ipairs(targets) do
		if AutoLoot.SyncOsirisFlagsForPlayer then
			pcall(function()
				AutoLoot.SyncOsirisFlagsForPlayer(g)
			end)
		end
	end
end

-- Export to environment
_G.GetPlayerConfig = AutoLoot.GetPlayerConfig
_G.SyncOsirisFlagsForPlayer = AutoLoot.SyncOsirisFlagsForPlayer
_G.SyncInGameSettings = AutoLoot.SyncInGameSettings
_G.ResolvePlayerGuid = ResolvePlayerGuid
AutoLoot.ResolvePlayerGuid = ResolvePlayerGuid
_G.RADIUS_FLAGS = AutoLoot.RADIUS_FLAGS
_G.RARITY_FLAGS = AutoLoot.RARITY_FLAGS
