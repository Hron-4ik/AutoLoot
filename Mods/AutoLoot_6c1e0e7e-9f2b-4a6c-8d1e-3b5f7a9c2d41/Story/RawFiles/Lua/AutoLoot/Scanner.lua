-- AutoLoot/Scanner.lua
-- Proximity scanning, container iteration, aura mode management, shovel rewards, and player sync

_G.AutoLoot = _G.AutoLoot or {}
local AutoLoot = _G.AutoLoot
local CONFIG = AutoLoot.CONFIG or _G.CONFIG
local MODE_OFF = _G.MODE_OFF or 0
local MODE_NORMAL = _G.MODE_NORMAL or 1
local MODE_STEAL = _G.MODE_STEAL or 2
local SKILL_NORMAL = _G.SKILL_NORMAL or "Shout_AutoLoot_Normal"
local SKILL_STEAL = _G.SKILL_STEAL or "Shout_AutoLoot_Steal"
local STATUS_NORMAL = _G.STATUS_NORMAL or "AUTOLOOT_NORMAL"
local STATUS_STEAL = _G.STATUS_STEAL or "AUTOLOOT_STEAL"

local MODE_TEXTS = {
	English = { on = "AutoLoot ON (Radius: %dm)", steal = "AutoLoot with theft ON (Radius: %dm)", off = "AutoLoot OFF" },
	Russian = {
		on = "Автосбор ВКЛЮЧЕН (Радиус: %dм)",
		steal = "Автосбор с кражей ВКЛЮЧЕН (Радиус: %dм)",
		off = "Автосбор ВЫКЛЮЧЕН",
	},
	German = {
		on = "AutoLoot AN (Radius: %dm)",
		steal = "AutoLoot mit Diebstahl AN (Radius: %dm)",
		off = "AutoLoot AUS",
	},
	French = {
		on = "AutoLoot ACTIVÉ (Rayon : %dm)",
		steal = "AutoLoot avec vol ACTIVÉ (Rayon : %dm)",
		off = "AutoLoot DÉSACTIVÉ",
	},
	Spanish = {
		on = "AutoLoot ACTIVADO (Radio: %dm)",
		steal = "AutoLoot con robo ACTIVADO (Radio: %dm)",
		off = "AutoLoot DESACTIVADO",
	},
	Amlatspanish = {
		on = "AutoLoot ACTIVADO (Radio: %dm)",
		steal = "AutoLoot con robo ACTIVADO (Radio: %dm)",
		off = "AutoLoot DESACTIVADO",
	},
	Italian = {
		on = "AutoLoot ATTIVO (Raggio: %dm)",
		steal = "AutoLoot con furto ATTIVO (Raggio: %dm)",
		off = "AutoLoot DISATTIVATO",
	},
	Polish = {
		on = "AutoLoot WŁ. (Promień: %dm)",
		steal = "AutoLoot z kradzieżą WŁ. (Promień: %dm)",
		off = "AutoLoot WYŁ.",
	},
	Chinese = {
		on = "自动拾取开启（半径：%d米）",
		steal = "自动拾取（偷窃）开启（半径：%d米）",
		off = "自动拾取关闭",
	},
	Chinesetraditional = {
		on = "自動拾取開啟（半徑：%d公尺）",
		steal = "自動拾取（偷竊）開啟（半徑：%d公尺）",
		off = "自動拾取關閉",
	},
	Japanese = {
		on = "オートルート ON（範囲: %dm）",
		steal = "盗み付きオートルート ON（範囲: %dm）",
		off = "オートルート OFF",
	},
	Korean = {
		on = "자동 줍기 켬 (반경: %dm)",
		steal = "절도 자동 줍기 켬 (반경: %dm)",
		off = "자동 줍기 끔",
	},
	Turkish = {
		on = "Otomatik Toplama AÇIK (Yarıçap: %dm)",
		steal = "Hırsızlıklı Otomatik Toplama AÇIK (Yarıçap: %dm)",
		off = "Otomatik Toplama KAPALI",
	},
	Ukrainian = {
		on = "Автозбір УВІМКНЕНО (Радіус: %dм)",
		steal = "Автозбір із крадіжкою УВІМКНЕНО (Радіус: %dм)",
		off = "Автозбір ВИМКНЕНО",
	},
	Indonesian = {
		on = "AutoLoot AKTIF (Radius: %dm)",
		steal = "AutoLoot dengan mencuri AKTIF (Radius: %dm)",
		off = "AutoLoot NONAKTIF",
	},
	Vietnamese = {
		on = "Tự động nhặt BẬT (Bán kính: %dm)",
		steal = "Tự động nhặt kèm trộm cắp BẬT (Bán kính: %dm)",
		off = "Tự động nhặt TẮT",
	},
	Thai = {
		on = "เก็บอัตโนมัติ เปิด (รัศมี: %dm)",
		steal = "เก็บอัตโนมัติพร้อมขโมย เปิด (รัศมี: %dm)",
		off = "เก็บอัตโนมัติ ปิด",
	},
	Portuguesebrazil = {
		on = "AutoLoot ATIVADO (Raio: %dm)",
		steal = "AutoLoot com roubo ATIVADO (Raio: %dm)",
		off = "AutoLoot DESATIVADO",
	},
	Czech = {
		on = "AutoLoot ZAPNUTO (Poloměr: %dm)",
		steal = "AutoLoot s krádeží ZAPNUTO (Poloměr: %dm)",
		off = "AutoLoot VYPNUTO",
	},
}

local function GetModeFeedback(charGuid, mode, radius)
	local lang = (AutoLoot.LanguageForCharacter and AutoLoot.LanguageForCharacter(charGuid))
		or _G.ActiveLanguage
		or AutoLoot.ActiveLanguage
		or "English"
	local text = MODE_TEXTS[lang] or MODE_TEXTS.English
	local r = math.floor(tonumber(radius) or 10)
	if mode == MODE_NORMAL then
		return string.format(text.on, r)
	elseif mode == MODE_STEAL then
		return string.format(text.steal, r)
	end
	return text.off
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

local function IterateEntitiesNear(px, py, pz, radius, cb, charGuid)
	if not px or not py or not pz then
		return
	end
	if px ~= px or py ~= py or pz ~= pz then
		return
	end
	if math.abs(px) > 100000 or math.abs(py) > 100000 or math.abs(pz) > 100000 then
		return
	end

	RefreshShovelDatabases(false)

	local okCh, chars = pcall(Ext.Entity.GetCharacterGuidsAroundPosition, px, py, pz, radius)
	if okCh and chars then
		for _, g in pairs(chars) do
			local isChar = true
			if Osi.ObjectIsCharacter then
				local okIsChar, result = pcall(Osi.ObjectIsCharacter, g)
				isChar = okIsChar and result == 1
			end
			if isChar and not IsOffStage(g, nil, true) then
				cb(g, { isCharacter = true })
			end
		end
	end
	local okIt, items = pcall(Ext.Entity.GetItemGuidsAroundPosition, px, py, pz, radius)
	if okIt and items then
		for _, g in pairs(items) do
			local okItem, errItem = pcall(function()
				if
					not IsDeadGuid(g)
					and not IsOffStage(g, nil, false)
					and not IsDirtMound(g)
					and not IsBuriedOrDirtMound(g)
				then
					local isCont = IsContainerLike(g, charGuid)
					if isCont and IsUsefulBarrel(g) then
						isCont = false
					end
					cb(g, { isItem = true, isContainer = isCont })
				end
			end)
			if not okItem then
				LogThrottled(
					"scan_near_item:" .. tostring(g),
					5,
					"[AutoLoot] nearby item scan failed for " .. tostring(g) .. ": " .. tostring(errItem)
				)
			end
		end
	end
end

local function ResetLevelContainers()
	LevelContainers = LevelContainers or {}
	for guid in pairs(LevelContainers) do
		LevelContainers[guid] = nil
	end
	LevelContainersReady = false
	AutoLoot.LevelContainers = LevelContainers
	AutoLoot.LevelContainersReady = false
	_G.LevelContainers = LevelContainers
	_G.LevelContainersReady = false
end
AutoLoot.ResetLevelContainers = ResetLevelContainers

local function RefreshLevelContainers(force)
	local hasLvl = (AutoLoot.HasActiveLevel and AutoLoot.HasActiveLevel())
		or (_G.HasActiveLevel and _G.HasActiveLevel())
	if not hasLvl then
		return
	end
	local now = Ext.Utils.MonotonicTime()
	if
		not force
		and LevelContainersReady
		and (now - lastLevelContainerRefresh) < CONFIG.LEVEL_CONTAINER_REFRESH_INTERVAL
	then
		return
	end
	lastLevelContainerRefresh = now
	ResetLevelContainers()

	RefreshShovelDatabases(false)

	local apisUsed = {}
	local candidates = {}
	for _, entry in ipairs(LEVEL_CONTAINER_APIS) do
		local ok, res = pcall(entry.fn)
		if ok and type(res) == "table" then
			table.insert(apisUsed, entry.name)
			for k, v in pairs(res) do
				local guid = ExtractGuid(k, v)
				if
					guid
					and not IsDeadGuid(guid)
					and not IsOffStage(guid, nil, false)
					and not IsDirtMound(guid)
					and not IsBuriedOrDirtMound(guid)
					and not IsProtectedContainer(guid)
				then
					candidates[guid] = true
				end
			end
		end
	end

	if #apisUsed == 0 then
		LevelContainersReady = true
		AutoLoot.LevelContainersReady = true
		_G.LevelContainersReady = true
		return
	end

	for guid, _ in pairs(candidates) do
		local isFlowerPot = AutoLoot.IsFlowerPotItem and AutoLoot.IsFlowerPotItem(guid)
		local isCont = false
		if
			not isFlowerPot
			and not IsBedrollItem(guid)
			and not IsCookingPotItem(guid)
			and not IsProtectedContainer(guid)
		then
			isCont = IsContainerLike(guid)
		end
		-- Placed flower pots are sometimes items that are not recognised by
		-- IsContainerLike and are absent from the proximity item query. Keep
		-- them in the level index so the portable-container pass can reach them.
		if isCont or isFlowerPot then
			local px, py, pz = SafeGetPosition(guid)
			if px then
				LevelContainers[guid] = { x = px, y = py, z = pz }
			end
		end
	end
	LevelContainersReady = true
	AutoLoot.LevelContainersReady = true
	_G.LevelContainersReady = true
end

local SCAN_BATCH_ITEMS = (CONFIG and CONFIG.SCAN_BATCH_ITEMS) or 12
local SCAN_BATCH_MS = (CONFIG and CONFIG.SCAN_BATCH_MS) or 25
local SCAN_QUEUE_TTL = 5000
local SCAN_QUEUE_MAX_TTL = 15000
local MAX_SCAN_ENTRY_RETRIES = 12
local MAX_ZERO_PROGRESS_RETRIES = 2

-- A big pile used to be emptied in one synchronous loop: 200+ transfers in a
-- single tick froze the game, and every item was judged against the weight the
-- character had before the batch. RunScan now builds a work list and drains a
-- small slice of it per tick, continuing on the next frame until it is empty.
local scanWork = {}
AutoLoot.ClearScanWork = function()
	scanWork = {}
end

local RunScan -- forward declaration: the continuation callback calls it again

local function ScheduleScanContinuation(ctx)
	if not ScheduleCheck or ctx.continuationScheduled then
		return
	end
	local charGuid = ctx.charGuid
	ctx.continuationScheduled = true
	ScheduleCheck(1, function()
		-- Another call may have finished this work list first; a stale
		-- continuation must not start a brand new scan.
		if scanWork[charGuid] ~= ctx then
			return
		end
		ctx.continuationScheduled = false
		if AutoLoot.CollectionArmed ~= true then
			scanWork[charGuid] = nil
			return
		end
		local mode = AutoLoot.State and AutoLoot.State[charGuid]
		if mode ~= ctx.mode then
			scanWork[charGuid] = nil
			return
		end
		local ok, err = pcall(RunScan, charGuid, nil)
		if not ok then
			Log("[AutoLoot] scan continuation error: " .. tostring(err))
		end
	end)
end

local function ScanEntryInRange(entry, px, py, pz)
	local ok, x, y, z = pcall(function()
		return Osi.GetPosition(entry.guid)
	end)
	if not ok or not x or not y or not z then
		return false
	end
	local dx, dy, dz = x - px, y - py, z - pz
	return dx * dx + dy * dy + dz * dz <= entry.radiusSquared
end

-- A large container/corpse is processed in bounded slices. Keep exactly one
-- retry copy behind the current cursor instead of blocking the whole frame.
-- Bound both total retries and consecutive zero-progress slices so a container
-- filled with blocked/heavy items cannot wedge the scanner indefinitely.
local function QueueScanRetry(ctx, entry, progressedCount)
	ctx.retries = ctx.retries or {}
	local key = entry.kind .. ":" .. entry.guid
	local state = ctx.retries[key]
	if not state then
		state = { total = 0, stall = 0 }
		ctx.retries[key] = state
	end
	state.total = state.total + 1
	if (tonumber(progressedCount) or 0) > 0 then
		state.stall = 0
	else
		state.stall = state.stall + 1
	end
	if state.total > MAX_SCAN_ENTRY_RETRIES or state.stall >= MAX_ZERO_PROGRESS_RETRIES then
		return
	end
	for i = ctx.idx + 1, #ctx.entries do
		local queued = ctx.entries[i]
		if queued.kind == entry.kind and queued.guid == entry.guid then
			return
		end
	end
	ctx.entries[#ctx.entries + 1] = {
		kind = entry.kind,
		guid = entry.guid,
		radiusSquared = entry.radiusSquared,
	}
end

local function DrainScanWork(ctx, px, py, pz)
	local started = Ext.Utils.MonotonicTime()
	local processed = 0
	while ctx.idx <= #ctx.entries do
		local entry = ctx.entries[ctx.idx]
		local inRange = ScanEntryInRange(entry, px, py, pz)
		if inRange and entry.kind == "container" then
			local ok, count, more = pcall(ProcessContainer, entry.guid, ctx.charGuid, ctx.mode, ctx.cfg)
			if ok and type(count) == "number" then
				ctx.looted = ctx.looted + count
			elseif not ok then
				LogThrottled(
					"scan_container:" .. entry.guid,
					5,
					"[AutoLoot] container scan failed for " .. Short(entry.guid) .. ": " .. tostring(count)
				)
			end
			if ok and more then
				QueueScanRetry(ctx, entry, count)
			end
		elseif inRange and entry.kind == "corpse" then
			local ok, count, more = pcall(
				ExtractFromCharacter,
				entry.guid,
				ctx.charGuid,
				ctx.mode,
				ctx.cfg,
				(CONFIG and CONFIG.CONTAINER_BATCH_MS) or 20
			)
			if ok and type(count) == "number" then
				ctx.looted = ctx.looted + count
			elseif not ok then
				LogThrottled(
					"scan_corpse:" .. entry.guid,
					5,
					"[AutoLoot] corpse scan failed for " .. Short(entry.guid) .. ": " .. tostring(count)
				)
			end
			if ok and more then
				QueueScanRetry(ctx, entry, count)
			end
		elseif inRange then
			local guid = entry.guid
			ctx.seen = ctx.seen + 1
			local okCall, passedFilter, collectedOk = pcall(function()
				if AutoLoot.TryHarvestGardenCrop then
					local harvestHandled = AutoLoot.TryHarvestGardenCrop(guid, ctx.charGuid)
					if harvestHandled then
						return false, false
					end
				end
				if not IsValidPickupItem(guid, ctx.charGuid, ctx.mode, false, ctx.cfg) then
					return false, false
				end
				return true, CollectItem(guid, ctx.charGuid, ctx.mode, false, nil)
			end)
			if not okCall then
				Log("[DBG] RunScan item error on " .. Short(guid) .. ": " .. tostring(passedFilter))
			else
				if passedFilter then
					ctx.accepted = ctx.accepted + 1
				end
				if collectedOk then
					ctx.collected = ctx.collected + 1
					ctx.looted = ctx.looted + 1
				end
			end
		end
		ctx.idx = ctx.idx + 1
		processed = processed + 1
		if processed >= SCAN_BATCH_ITEMS then
			break
		end
		if (Ext.Utils.MonotonicTime() - started) >= SCAN_BATCH_MS then
			break
		end
	end
	ctx.at = Ext.Utils.MonotonicTime()
	if ctx.idx <= #ctx.entries then
		scanWork[ctx.charGuid] = ctx
		ScheduleScanContinuation(ctx)
		return false
	end
	scanWork[ctx.charGuid] = nil
	Log(
		string.format(
			"[DBG] RunScan %s: mode=%d seen=%d accepted=%d collected=%d looted=%d",
			Short(ctx.charGuid),
			ctx.mode,
			ctx.seen,
			ctx.accepted,
			ctx.collected,
			ctx.looted
		),
		true
	)
	return true
end

function RunScan(charGuid, parts)
	local isReady = AutoLoot.WorldReady == true
	if not isReady then
		-- Pause/menu/dialog transitions clear the readiness flag, but the level
		-- stays loaded. Collection is still gated by CollectionArmed, so it is
		-- safe to recover here instead of staying dead until the next reload.
		if AutoLoot.CollectionArmed ~= true then
			return
		end
		local hasLvl = (AutoLoot.HasActiveLevel and AutoLoot.HasActiveLevel())
		if not hasLvl then
			return
		end
		AutoLoot.WorldReady = true
		LogOnce("world_ready_restore_scan", "[AutoLoot] world-ready restored after pause/dialog")
	end
	-- Safety: after loading a save/game do not touch the world until the
	-- player explicitly toggles an AutoLoot mode. This prevents unwanted
	-- ground pickup before the player has a chance to react.
	if AutoLoot.CollectionArmed ~= true then
		if not AutoLoot.ScanPauseLogged then
			AutoLoot.ScanPauseLogged = true
			Log("[AutoLoot] auto-collection paused after load; toggle AutoLoot mode to start")
		end
		return
	end
	local realGuid = NormalizeGuid(charGuid)
	if not realGuid or tostring(charGuid):lower() == "s_player" or tostring(realGuid):lower() == "s_player" then
		realGuid = (AutoLoot.GetPartyLeaderGuid and AutoLoot.GetPartyLeaderGuid())
			or (_G.GetPartyLeaderGuid and _G.GetPartyLeaderGuid())
			or (GetCachedPlayers and GetCachedPlayers()[1])
	end
	local targetChar = (realGuid and realGuid ~= "" and realGuid) or charGuid
	if not targetChar or targetChar == "" or tostring(targetChar):lower() == "s_player" then
		return
	end
	local mode = AutoLoot.State[targetChar]
		or AutoLoot.State[charGuid]
		or (realGuid and AutoLoot.State[realGuid])
		or MODE_OFF
	if mode == MODE_OFF then
		return
	end
	if not IsPlayerOrPartyMember(targetChar, true) then
		scanWork[targetChar] = nil
		return
	end
	charGuid = targetChar
	local isD = false
	pcall(function()
		isD = (Osi.CharacterIsDead(charGuid) == 1)
	end)
	if isD then
		return
	end
	if mode == MODE_STEAL then
		CrimeSuppressThrottled(charGuid)
	end
	local px, py, pz = SafeGetPosition(charGuid)
	if not px or not py or not pz then
		return
	end

	local cfg = AutoLoot.GetPlayerSettings(charGuid)
	local searchContainers = cfg.SEARCH_CONTAINERS ~= false
	local doCont = ((parts == nil) or parts.containers)
		and (searchContainers or cfg.PICKUP_PORTABLE_CONTAINERS)
		and not cfg.GROUND_ONLY
	local doItems = (parts == nil) or parts.items
	local doCorpses = ((parts == nil) or parts.corpses) and cfg.PROCESS_CORPSES and not cfg.GROUND_ONLY

	local now = Ext.Utils.MonotonicTime()
	local ctx = scanWork[charGuid]
	if
		ctx
		and (
			ctx.mode ~= mode
			or ctx.cfg ~= cfg
			or (now - (ctx.at or 0)) > SCAN_QUEUE_TTL
			or (now - (ctx.started or ctx.at or 0)) > SCAN_QUEUE_MAX_TTL
		)
	then
		ctx = nil
		scanWork[charGuid] = nil
	end
	if ctx then
		-- The scheduler can retry this requested pass after the existing queue drains.
		if parts or ctx.continuationScheduled then
			return false
		end
		DrainScanWork(ctx, px, py, pz)
		return
	end

	ctx = {
		charGuid = charGuid,
		mode = mode,
		cfg = cfg,
		entries = {},
		idx = 1,
		seen = 0,
		accepted = 0,
		collected = 0,
		looted = 0,
		at = now,
		started = now,
		continuationScheduled = false,
		retries = {},
	}
	local radius = cfg.RADIUS
	local radiusSquared = radius * radius
	local portableRadius = radius + (CONFIG.NEARBY_CONTAINER_RADIUS or 4.0)
	local portableRadiusSquared = portableRadius * portableRadius
	local queued = {}
	local function Enqueue(guid, kind, limitSquared)
		if queued[guid] then
			queued[guid].radiusSquared = math.max(queued[guid].radiusSquared, limitSquared)
			return
		end
		local entry = { kind = kind, guid = guid, radiusSquared = limitSquared }
		queued[guid] = entry
		ctx.entries[#ctx.entries + 1] = entry
	end
	local seenContainers = {}

	IterateEntitiesNear(px, py, pz, radius, function(guid, info)
		if info.isCharacter then
			if not doCorpses then
				return
			end
			local isDeadChar = false
			pcall(function()
				isDeadChar = (Osi.CharacterIsDead(guid) == 1)
			end)
			if isDeadChar then
				if IsPlayerOrPartyMember(guid) then
					return
				end
				local ch = SafeGetCharacterEntity(guid)
				if ch and not ch.OffStage then
					Enqueue(guid, "corpse", radiusSquared)
				end
			end
			return
		end
		if info.isContainer then
			if not doCont then
				return
			end
			local isPortable = cfg.PICKUP_PORTABLE_CONTAINERS and IsPortableContainer(guid)
			if not searchContainers and not isPortable then
				return
			end
			seenContainers[guid] = true
			if IsProtectedContainer(guid) then
				return
			end
			if mode ~= MODE_STEAL and IsItemForbiddenInNormalMode(guid, charGuid) then
				return
			end
			Enqueue(guid, "container", isPortable and portableRadiusSquared or radiusSquared)
			return
		end
		if info.isItem then
			if not doItems then
				return
			end
			if IsBuriedOrDirtMound(guid) then
				return
			end
			Enqueue(guid, "item", radiusSquared)
			return
		end
	end, charGuid)

	if doCont then
		RefreshLevelContainers(false)
		for guid, pos in pairs(LevelContainers) do
			if not seenContainers[guid] and not IsDeadGuid(guid) and not IsProtectedContainer(guid) then
				local dx, dy, dz = pos.x - px, pos.y - py, pos.z - pz
				local dist2 = dx * dx + dy * dy + dz * dz
				local isPortable = cfg.PICKUP_PORTABLE_CONTAINERS and IsPortableContainer(guid)
				if (searchContainers and dist2 <= radiusSquared) or (isPortable and dist2 <= portableRadiusSquared) then
					if not (mode ~= MODE_STEAL and IsItemForbiddenInNormalMode(guid, charGuid)) then
						Enqueue(guid, "container", isPortable and portableRadiusSquared or radiusSquared)
					end
					seenContainers[guid] = true
				end
			end
		end

		-- Portable containers often stand in rows; the first and last one can be
		-- just outside the normal collection radius or fail the first pickup pass.
		-- Do a dedicated portable-only retry with a small radius margin.
		if cfg.PICKUP_PORTABLE_CONTAINERS then
			local okP, itemsP = pcall(Ext.Entity.GetItemGuidsAroundPosition, px, py, pz, portableRadius)
			if okP and type(itemsP) == "table" then
				for _, g in pairs(itemsP) do
					-- Only raw Osiris binding in this loop; a throw would abort the
					-- whole scan pass. Default to "already in an inventory".
					local inInventory = 1
					pcall(function()
						inInventory = Osi.ItemIsInInventory(g)
					end)
					if
						not IsDeadGuid(g)
						and not IsOffStage(g, nil, false)
						and not IsProtectedContainer(g)
						and IsPortableContainer(g)
						and inInventory == 0
					then
						if not (IsUsefulBarrel and IsUsefulBarrel(g)) then
							if mode == MODE_STEAL or not IsItemForbiddenInNormalMode(g, charGuid) then
								Enqueue(g, "container", portableRadiusSquared)
							end
						end
					end
				end
			end
		end
	end

	scanWork[charGuid] = ctx
	DrainScanWork(ctx, px, py, pz)
end

local function LootExcavatedTreasure(playerGuid, moundGuid, rewardId, directObjectGuid)
	if AutoLoot.CollectionArmed ~= true then
		return
	end
	local targetPlayer = playerGuid
	if not IsPlayerOrPartyMember(targetPlayer, true) then
		targetPlayer = GetAnyActivePlayerGuid() or GetPartyLeaderGuid()
	end
	local mode = AutoLoot.State[targetPlayer] or MODE_OFF
	if mode == MODE_OFF or not IsPlayerOrPartyMember(targetPlayer, true) then
		mode = MODE_OFF
		for _, pg in ipairs(GetCachedPlayers()) do
			if (AutoLoot.State[pg] or MODE_OFF) ~= MODE_OFF and IsPlayerOrPartyMember(pg, true) then
				targetPlayer = pg
				mode = AutoLoot.State[pg]
				break
			end
		end
	end
	if mode == MODE_OFF then
		return
	end

	local targets = {}
	local nowDug = Ext.Utils.MonotonicTime()
	local function addTarget(g)
		if not g or g == "" then
			return
		end
		targets[g] = true
		local norm = NormalizeGuid(g)
		if norm then
			targets[norm] = true
		end
		-- Store a timestamp so the 60 s cache tick can prune old entries.
		DugUpTreasures[g] = nowDug
		if norm then
			DugUpTreasures[norm] = nowDug
		end
		AutoLoot.OpenedContainers[g] = nil
		AutoLoot.OpenedContainers[norm] = nil
		EmptyContainers[g] = nil
		ContainerAttempts[g] = nil
		DeadGuids[g] = nil
		if norm then
			EmptyContainers[norm] = nil
			ContainerAttempts[norm] = nil
			DeadGuids[norm] = nil
		end
	end

	if directObjectGuid then
		addTarget(directObjectGuid)
		if not rewardId then
			local normObj = NormalizeGuid(directObjectGuid)
			rewardId = ShovelObjectToReward[directObjectGuid] or (normObj and ShovelObjectToReward[normObj])
		end
	end

	if moundGuid and not rewardId then
		local normMound = NormalizeGuid(moundGuid)
		rewardId = ShovelMoundToReward[moundGuid] or (normMound and ShovelMoundToReward[normMound])
	end

	if rewardId and ShovelRewardToObjects[rewardId] then
		for _, ig in ipairs(ShovelRewardToObjects[rewardId].items or {}) do
			addTarget(ig)
		end
		for _, cg in ipairs(ShovelRewardToObjects[rewardId].characters or {}) do
			addTarget(cg)
		end
	end

	local mx, my, mz
	if moundGuid then
		mx, my, mz = SafeGetPosition(moundGuid)
	end
	if not mx and directObjectGuid then
		mx, my, mz = SafeGetPosition(directObjectGuid)
	end
	if not mx then
		for g, _ in pairs(targets) do
			local px, py, pz = SafeGetPosition(g)
			if px then
				mx, my, mz = px, py, pz
				break
			end
		end
	end
	if not mx then
		mx, my, mz = SafeGetPosition(targetPlayer)
	end

	local function doLootPass()
		if not AutoLoot.WorldReady or not IsPlayerOrPartyMember(targetPlayer, true) then
			return
		end
		local curMode = AutoLoot.State[targetPlayer] or MODE_OFF
		if curMode == MODE_OFF then
			return
		end
		local curCfg = AutoLoot.GetPlayerSettings(targetPlayer)
		local collectCorpses = curCfg.PROCESS_CORPSES and not curCfg.GROUND_ONLY

		-- 1. Process specific reward objects
		for g, _ in pairs(targets) do
			if not IsDirtMound(g) then
				if not (curMode ~= MODE_STEAL and IsItemForbiddenInNormalMode(g, targetPlayer)) then
					local isDead = false
					pcall(function()
						isDead = (Osi.CharacterIsDead(g) == 1)
					end)
					if isDead then
						if collectCorpses and not IsPlayerOrPartyMember(g, true) then
							ExtractFromCharacter(
								g,
								targetPlayer,
								curMode,
								curCfg,
								(CONFIG and CONFIG.CONTAINER_BATCH_MS) or 20
							)
						end
					else
						local isCont = IsContainerLike(g, targetPlayer)
						if isCont then
							ProcessContainer(g, targetPlayer, curMode, curCfg)
						else
							local gardenHandled = false
							if AutoLoot.TryHarvestGardenCrop then
								pcall(function()
									gardenHandled = AutoLoot.TryHarvestGardenCrop(g, targetPlayer)
								end)
							end
							if not gardenHandled and IsValidPickupItem(g, targetPlayer, curMode, false, curCfg) then
								CollectItem(g, targetPlayer, curMode, false, nil)
							end
						end
					end
				end
			end
		end

		-- 2. Sweep immediate dig mound vicinity (2.5m) for scattered loot or pouches
		if mx and my and mz then
			local okIt, nearbyItems = pcall(Ext.Entity.GetItemGuidsAroundPosition, mx, my, mz, 2.5)
			if okIt and nearbyItems then
				for _, ig in pairs(nearbyItems) do
					if not targets[ig] and not IsDirtMound(ig) and not IsBuriedOrDirtMound(ig) then
						local forbidden = (curMode ~= MODE_STEAL and IsItemForbiddenInNormalMode(ig, targetPlayer))
						if not forbidden then
							if IsContainerLike(ig, targetPlayer) then
								ProcessContainer(ig, targetPlayer, curMode, curCfg)
							else
								local gardenHandled = false
								if AutoLoot.TryHarvestGardenCrop then
									pcall(function()
										gardenHandled = AutoLoot.TryHarvestGardenCrop(ig, targetPlayer)
									end)
								end
								if
									not gardenHandled and IsValidPickupItem(ig, targetPlayer, curMode, false, curCfg)
								then
									CollectItem(ig, targetPlayer, curMode, false, nil)
								end
							end
						end
					end
				end
			end

			local okCh, nearbyChars
			if collectCorpses then
				okCh, nearbyChars = pcall(Ext.Entity.GetCharacterGuidsAroundPosition, mx, my, mz, 2.5)
			end
			if okCh and nearbyChars then
				for _, cg in pairs(nearbyChars) do
					if not targets[cg] and not IsPlayerOrPartyMember(cg) then
						local isDead = false
						pcall(function()
							isDead = (Osi.CharacterIsDead(cg) == 1)
						end)
						if isDead then
							ExtractFromCharacter(
								cg,
								targetPlayer,
								curMode,
								curCfg,
								(CONFIG and CONFIG.CONTAINER_BATCH_MS) or 20
							)
						end
					end
				end
			end
		end
	end

	-- Pass 1: Immediate execution (0ms)
	doLootPass()

	-- Pass 2: Delay 150ms
	ScheduleCheck(150, doLootPass)

	-- Pass 3: Delay 300ms
	ScheduleCheck(300, doLootPass)

	-- Pass 4: Delay 500ms (as requested by user)
	ScheduleCheck(500, doLootPass)

	-- Pass 5: Delay 1000ms final sweep
	ScheduleCheck(1000, function()
		doLootPass()
		if targetPlayer then
			RunScan(targetPlayer, nil)
		end
	end)
end

pcall(function()
	Ext.Osiris.RegisterListener("CharacterItemEvent", 3, "after", function(player, item, event)
		if event == "clearedMound" then
			Log("[AutoLoot] clearedMound event received! Player: " .. Short(player) .. ", Mound: " .. Short(item))
			RefreshShovelDatabases(true)
			local norm = NormalizeGuid(item)
			local rewardId = ShovelMoundToReward[item] or (norm and ShovelMoundToReward[norm])
			LootExcavatedTreasure(player, item, rewardId)
		end
	end)
end)

pcall(function()
	Ext.Osiris.RegisterListener("StoryEvent", 2, "after", function(player, event)
		if event == "digmound" then
			Log("[AutoLoot] digmound event received for " .. Short(player))
			RefreshShovelDatabases(true)
			ScheduleCheck(100, function()
				LootExcavatedTreasure(player, nil, nil)
			end)
		end
	end)
end)
local function SetAuraMode(charGuid, targetMode)
	local ok, err = pcall(function()
		local origGuid = charGuid
		local normGuid = NormalizeGuid(charGuid)
		if not normGuid or tostring(charGuid):lower() == "s_player" or tostring(normGuid):lower() == "s_player" then
			local leader = (AutoLoot.GetPartyLeaderGuid and AutoLoot.GetPartyLeaderGuid())
				or (_G.GetPartyLeaderGuid and _G.GetPartyLeaderGuid())
				or (GetCachedPlayers and GetCachedPlayers()[1])
			if leader and leader ~= "" then
				charGuid = leader
				normGuid = NormalizeGuid(charGuid) or charGuid
			end
		end

		local cur = AutoLoot.State[charGuid]
			or (normGuid and AutoLoot.State[normGuid])
			or (origGuid and AutoLoot.State[origGuid])
			or MODE_OFF
		-- After a fresh load collection is intentionally disarmed while the
		-- saved aura may still be visible. In that state the first press of
		-- the same mode must ARM collection, not turn the mode off.
		local isTurningOff = (cur == targetMode) and (AutoLoot.CollectionArmed == true)
		local newMode = isTurningOff and MODE_OFF or targetMode

		for alias in pairs(AutoLoot.State) do
			if NormalizeGuid(alias) == normGuid then
				AutoLoot.State[alias] = newMode
			end
		end
		AutoLoot.State[charGuid] = newMode
		if normGuid and normGuid ~= charGuid then
			AutoLoot.State[normGuid] = newMode
		end
		if origGuid and origGuid ~= charGuid then
			AutoLoot.State[origGuid] = newMode
		end

		-- First explicit mode change after a load arms automatic collection.
		if newMode ~= MODE_OFF and not AutoLoot.CollectionArmed then
			AutoLoot.CollectionArmed = true
			AutoLoot.ScanPauseLogged = false
			Log("[AutoLoot] auto-collection armed by mode toggle")
		end

		scanWork[normGuid or charGuid] = nil
		local pCfg = GetPlayerConfig(charGuid)
		if pCfg then
			pCfg.AURA_MODE = newMode
		end
		if AutoLoot.SaveSettingsToFile then
			pcall(AutoLoot.SaveSettingsToFile)
		end

		-- Statuses and crime suppression ONLY for this character
		RemoveStatusSafe(charGuid, STATUS_NORMAL)
		RemoveStatusSafe(charGuid, STATUS_STEAL)
		if normGuid and normGuid ~= charGuid then
			RemoveStatusSafe(normGuid, STATUS_NORMAL)
			RemoveStatusSafe(normGuid, STATUS_STEAL)
		end
		if origGuid and origGuid ~= charGuid then
			RemoveStatusSafe(origGuid, STATUS_NORMAL)
			RemoveStatusSafe(origGuid, STATUS_STEAL)
		end

		if newMode == MODE_NORMAL then
			ApplyStatusSafe(charGuid, STATUS_NORMAL, -1.0, 1)
		elseif newMode == MODE_STEAL then
			CrimeSuppress(charGuid)
			ApplyStatusSafe(charGuid, STATUS_STEAL, -1.0, 1)
		end
		-- Leaving STEAL (to NORMAL or OFF) must restore every NPC that was
		-- muted by CrimeSuppress. Otherwise theft stays unflagged until the
		-- next region change or reload.
		if newMode ~= MODE_STEAL then
			local anotherSteal = false
			for g, st in pairs(AutoLoot.State or {}) do
				if st == MODE_STEAL and IsPlayerOrPartyMember(g, true) then
					anotherSteal = true
					break
				end
			end
			if not anotherSteal then
				CrimeRestoreAll()
			end
		end
		LastCrimeSuppress[charGuid] = nil
		if normGuid then
			LastCrimeSuppress[normGuid] = nil
		end

		if AutoLoot.PollDroppedItems then
			local pollOk, pollErr = pcall(AutoLoot.PollDroppedItems)
			if not pollOk then
				Log("Failed to refresh dropped-item snapshot: " .. tostring(pollErr))
			end
		end
		ClearDroppedItems()
		for guid in pairs(AutoLoot.LuckyCharmRolled) do
			AutoLoot.LuckyCharmRolled[guid] = nil
		end
		for guid in pairs(AutoLoot.LastHookProcess) do
			AutoLoot.LastHookProcess[guid] = nil
		end
		AutoLoot.LastScan[charGuid] = 0
		AutoLoot.LastScanContainer[charGuid] = 0
		AutoLoot.LastScanItem[charGuid] = 0
		AutoLoot.LastScanCorpse[charGuid] = 0

		if AutoLoot.DeadGuids then
			for k in pairs(AutoLoot.DeadGuids) do
				AutoLoot.DeadGuids[k] = nil
			end
		end
		if AutoLoot.UncollectableItems then
			for k in pairs(AutoLoot.UncollectableItems) do
				AutoLoot.UncollectableItems[k] = nil
			end
		end

		-- Floating feedback text on screen for the player. Keep it in the
		-- player's language instead of always showing Russian.
		local rad = (pCfg and pCfg.RADIUS) or (CONFIG and CONFIG.RADIUS) or 10.0
		local modeFeedback = GetModeFeedback(charGuid, newMode, rad)
		pcall(function()
			Osi.CharacterStatusText(charGuid, modeFeedback)
		end)
		Log(Short(charGuid) .. " -> mode changed to " .. tostring(newMode) .. " (" .. modeFeedback .. ")")
	end)
	if not ok then
		Log("SetAuraMode error: " .. tostring(err))
		return
	end

	local activeMode = AutoLoot.State[charGuid] or MODE_OFF
	if activeMode ~= MODE_OFF then
		-- Trigger instant scan without blocking on sorting
		pcall(RunScan, charGuid, nil)
		for _, delay in ipairs({ 50, 150, 400, 1000 }) do
			ScheduleCheck(delay, function()
				if not AutoLoot.WorldReady then
					return
				end
				if (AutoLoot.State[charGuid] or MODE_OFF) == MODE_OFF then
					return
				end
				pcall(RunScan, charGuid, nil)
			end)
		end
	end
end

local function GrantSkillsToPlayer(g)
	if not g or g == "" then
		return false
	end
	if AutoLoot.SkillsGranted[g] then
		return true
	end
	local hN = false
	local hS = false
	pcall(function()
		hN = (Osi.CharacterHasSkill(g, SKILL_NORMAL) == 1)
	end)
	pcall(function()
		hS = (Osi.CharacterHasSkill(g, SKILL_STEAL) == 1)
	end)
	if not hN then
		pcall(function()
			Osi.CharacterAddSkill(g, SKILL_NORMAL, 0)
		end)
	end
	if not hS then
		pcall(function()
			Osi.CharacterAddSkill(g, SKILL_STEAL, 0)
		end)
	end
	local okN = false
	local okS = false
	pcall(function()
		okN = (Osi.CharacterHasSkill(g, SKILL_NORMAL) == 1)
	end)
	pcall(function()
		okS = (Osi.CharacterHasSkill(g, SKILL_STEAL) == 1)
	end)
	if okN and okS then
		AutoLoot.SkillsGranted[g] = true
		return true
	end
	return false
end

-- SyncOsirisFlagsForPlayer

local function SetupPlayer(g)
	if not GrantSkillsToPlayer(g) then
		return
	end
	if SyncOsirisFlagsForPlayer then
		pcall(function()
			SyncOsirisFlagsForPlayer(g)
		end)
	end
	local nG = NormalizeGuid(g)
	-- Settings on disk must not arm a companion: only a mode selected in
	-- this play session survives player synchronization.
	local charMode = MODE_OFF
	if AutoLoot.CollectionArmed == true then
		charMode = AutoLoot.State[nG or g] or AutoLoot.State[g] or MODE_OFF
	end

	AutoLoot.State[g] = charMode
	if nG and nG ~= g then
		AutoLoot.State[nG] = charMode
	end

	RemoveStatusSafe(g, STATUS_NORMAL)
	RemoveStatusSafe(g, STATUS_STEAL)
	if nG and nG ~= g then
		RemoveStatusSafe(nG, STATUS_NORMAL)
		RemoveStatusSafe(nG, STATUS_STEAL)
	end

	if charMode == MODE_NORMAL then
		ApplyStatusSafe(g, STATUS_NORMAL, -1.0, 1)
	elseif charMode == MODE_STEAL then
		CrimeSuppress(g)
		ApplyStatusSafe(g, STATUS_STEAL, -1.0, 1)
	end
end

local function SyncAllPlayers()
	Log("SyncAllPlayers: started")
	AutoLoot.LoadSettingsFromFile()
	pcall(function()
		local updateWeight = AutoLoot.UpdatePartyCarryWeight or _G.UpdatePartyCarryWeight
		if updateWeight then
			updateWeight()
		elseif Ext.ExtraData then
			local defaultCfg = AutoLoot.DEFAULT_PLAYER_CONFIG or _G.DEFAULT_PLAYER_CONFIG
			Ext.ExtraData["CarryWeightBase"] = tonumber(defaultCfg and defaultCfg.CARRY_WEIGHT_BOOST) or 900000
			if (Ext.ExtraData["CarryWeightPerStr"] or 0) < 10000 then
				Ext.ExtraData["CarryWeightPerStr"] = 10000
			end
		end
		if AutoLoot.SyncInGameSettings then
			AutoLoot.SyncInGameSettings()
		end
	end)
	AutoLoot.ClearScanWork()
	AutoLoot.LastScan = {}
	AutoLoot.LastScanContainer = {}
	AutoLoot.LastScanItem = {}
	AutoLoot.LastScanCorpse = {}
	AutoLoot.SkillsGranted = {}
	CrimeRestoreAll()
	LastCrimeSuppress = {}
	LuckCache = {}
	LuckTableCache = {}
	AutoLoot.ContainerAttempts = {}
	_G.ContainerAttempts = AutoLoot.ContainerAttempts
	AutoLoot.EmptyContainers = {}
	_G.EmptyContainers = AutoLoot.EmptyContainers
	AutoLoot.UncollectableItems = {}
	_G.UncollectableItems = AutoLoot.UncollectableItems
	AutoLoot.DroppedItems = {}
	_G.DroppedItems = AutoLoot.DroppedItems
	AutoLoot.InventorySnapshot = {}
	_G.InventorySnapshot = AutoLoot.InventorySnapshot
	AutoLoot.LuckyCharmRolled = {}
	_G.LuckyCharmRolled = AutoLoot.LuckyCharmRolled
	AutoLoot.LastHookProcess = {}
	_G.LastHookProcess = AutoLoot.LastHookProcess
	for guid in pairs(AutoLoot.NormalizeCache) do
		AutoLoot.NormalizeCache[guid] = nil
	end
	ResetLevelContainers()
	lastLevelContainerRefresh = 0
	local hasPlayers = RefreshPlayerCache(true)
	if CONFIG and CONFIG.REMOVE_STUCK_NPC_LOOT and AutoLoot.RemoveStuckNpcLootFromParty then
		local okCleanup, result = pcall(AutoLoot.RemoveStuckNpcLootFromParty)
		if not okCleanup then
			Log("[AutoLoot] Stuck NPC loot cleanup failed: " .. tostring(result))
		end
	end
	if not hasPlayers then
		Log("SyncAllPlayers: player cache is empty")
		return
	end
	local n = 0
	for _, g in ipairs(GetCachedPlayers()) do
		n = n + 1
		SetupPlayer(g)
	end
	Log("SyncAllPlayers: processed " .. n .. " player(s)")
	if AutoLoot.UpdatePartyCarryWeight then
		pcall(AutoLoot.UpdatePartyCarryWeight)
	end
	if AutoLoot.AutoIdentifyPartyInventory then
		local okIdentify, err = pcall(AutoLoot.AutoIdentifyPartyInventory)
		if not okIdentify then
			Log("[AutoLoot] Party inventory auto-identification failed: " .. tostring(err))
		end
	end
end

local function PollDroppedItems()
	local allCur = {}
	local perPlayer = {}
	local players = GetCachedPlayers()
	for _, g in ipairs(players) do
		local cur = {}
		local ok, list = pcall(GetContainerContents, g, true)
		if ok and type(list) == "table" then
			for _, itemGuid in ipairs(list) do
				cur[itemGuid] = true
				allCur[itemGuid] = true
			end
		end
		perPlayer[g] = cur
	end

	for _, g in ipairs(players) do
		local prev = InventorySnapshot[g]
		if prev then
			for itemGuid, _ in pairs(prev) do
				if not allCur[itemGuid] then
					local inInv = 1
					pcall(function()
						inInv = Osi.ItemIsInInventory(itemGuid) or 1
					end)
					local isDest = 0
					pcall(function()
						isDest = Osi.ItemIsDestroyed(itemGuid) or 0
					end)
					if inInv == 0 and isDest == 0 then
						local tNow = Ext.Utils.MonotonicTime()
						DroppedItems[itemGuid] = tNow
						local norm = NormalizeGuid(itemGuid)
						if norm and norm ~= itemGuid then
							DroppedItems[norm] = tNow
						end
						LogOnce(
							"dropped:poll:" .. tostring(itemGuid),
							"Dropped item tracked (snapshot poll): " .. tostring(itemGuid)
						)
					end
				end
			end
		end
		InventorySnapshot[g] = perPlayer[g]
	end
end

-- Export scanner helpers to _G
_G.IterateEntitiesNear = IterateEntitiesNear
_G.RefreshLevelContainers = RefreshLevelContainers
_G.RunScan = RunScan
_G.LootExcavatedTreasure = LootExcavatedTreasure
_G.SetAuraMode = SetAuraMode
_G.GrantSkillsToPlayer = GrantSkillsToPlayer
_G.SetupPlayer = SetupPlayer
_G.SyncAllPlayers = SyncAllPlayers
_G.PollDroppedItems = PollDroppedItems

AutoLoot.IterateEntitiesNear = IterateEntitiesNear
AutoLoot.RefreshLevelContainers = RefreshLevelContainers
AutoLoot.RunScan = RunScan
AutoLoot.LootExcavatedTreasure = LootExcavatedTreasure
AutoLoot.SetAuraMode = SetAuraMode
AutoLoot.GrantSkillsToPlayer = GrantSkillsToPlayer
AutoLoot.SetupPlayer = SetupPlayer
AutoLoot.SyncAllPlayers = SyncAllPlayers
AutoLoot.PollDroppedItems = PollDroppedItems
