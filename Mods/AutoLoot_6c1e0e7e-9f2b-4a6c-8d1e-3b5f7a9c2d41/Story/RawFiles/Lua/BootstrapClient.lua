local function DetectClientLanguage()
	local function GetStr(key)
		if Ext.L10N and Ext.L10N.GetTranslatedString then
			local ok, s = pcall(Ext.L10N.GetTranslatedString, key, "")
			if ok and s and s ~= "" then
				return s
			end
		end
		if Ext.Loca and Ext.Loca.GetTranslatedString then
			local ok, s = pcall(Ext.Loca.GetTranslatedString, key, "")
			if ok and s and s ~= "" then
				return s
			end
		end
		if Ext.GetTranslatedString then
			local ok, s = pcall(Ext.GetTranslatedString, key, "")
			if ok and s and s ~= "" then
				return s
			end
		end
		return nil
	end

	local function ReadLanguageName()
		if not (Ext.IO and Ext.IO.LoadFile) then
			return nil
		end
		local ok, text = pcall(Ext.IO.LoadFile, "Localization/language.lsx", "data")
		if not (ok and text and text ~= "") then
			local okUser, userText = pcall(Ext.IO.LoadFile, "Localization/language.lsx")
			if okUser and userText and userText ~= "" then
				text = userText
			end
		end
		if not (text and text ~= "") then
			return nil
		end
		local name = text:match('id="Value"%s+value="([^"]+)"')
		if not name then
			name = text:match('id="Language".-value="([^"]+)"')
		end
		return name
	end

	local function DetectSpanishVariant()
		local skills = GetStr("h017b6518gef7ag4d61ga1aeg7c7e0681094f")
		if skills and skills ~= "" then
			if skills:find("Costo de las habilidades", 1, true) then
				return "Amlatspanish"
			end
			if skills:find("Coste de las habilidades", 1, true) then
				return "Spanish"
			end
		end
		local edit = GetStr("h009063fdgb80cg4f36ga2d3gba36e9ef471c")
		if edit and edit ~= "" then
			if edit:find("Editar clase predeterminada", 1, true) then
				return "Amlatspanish"
			end
			if edit:find("Editar clase inicial", 1, true) then
				return "Spanish"
			end
		end
		local custom = GetStr("h0001d8b9g13d6g4605g85e9g708fe1e537c8")
		if custom == "Personalizado" then
			return "Amlatspanish"
		end
		if custom == "Personalizada" then
			return "Spanish"
		end
		return nil
	end

	-- Prefer translated game UI strings over language.lsx, which may contain a stale value.
	-- 1. Try querying standard VANILLA BASE GAME string handles (immune to mod string conflicts)
	-- "h24a169deg3fbdg42a3gae4fg2756eb48a404" = "Inventory" in vanilla DOS2
	local inv = GetStr("h24a169deg3fbdg42a3gae4fg2756eb48a404")
	if inv and inv ~= "" then
		if inv == "Inventory" then
			return "English"
		end
		if inv:find("Inventário", 1, true) then
			return "Portuguesebrazil"
		end
		if inv:find("Inventario", 1, true) then
			if ReadLanguageName() == "Amlatspanish" then
				return "Amlatspanish"
			end
			local variant = DetectSpanishVariant()
			if variant then
				return variant
			end
		end
		if inv:find("Inventář") then
			return "Czech"
		end
		if inv:find("Рюкзак") or inv:find("Инвентарь") then
			return "Russian"
		end
		if inv:find("Інвентар") then
			return "Ukrainian"
		end
		if inv:find("Inventaire") then
			return "French"
		end
		if inv:find("Ekwipunek") then
			return "Polish"
		end
		if inv:find("物品栏") then
			return "Chinese"
		end
		if inv:find("소지품") then
			return "Korean"
		end
		if inv:find("インベントリ") then
			return "Japanese"
		end
		if inv:find("Envanter") then
			return "Turkish"
		end
		if inv:find("Hátizsák") or inv:find("Leltár") then
			return "English" -- no Hungarian localization folder; use English fallback
		end
		if inv:find("Túi") or inv:find("Kho đồ") then
			return "Vietnamese"
		end
		if
			inv:find("รายการสิ่งของ")
			or inv:find("กระเป๋า")
			or inv:find("ช่องเก็บของ")
		then
			return "Thai"
		end
		if inv:find("Inventaris") then
			return "Indonesian"
		end
	end

	-- "h19d0ff4bgd4d3g4d93gbcdaga7e6a1b1f125" = "Options" in vanilla DOS2
	local opt = GetStr("h19d0ff4bgd4d3g4d93gbcdaga7e6a1b1f125")
	if opt and opt ~= "" then
		if opt == "Options" then
			return "English"
		end
		if opt:find("Opções") or opt:find("Opcoes") then
			return "Portuguesebrazil"
		end
		if opt:find("Nastavení") or opt:find("Možnosti") then
			return "Czech"
		end
		if opt:find("Настройки") then
			return "Russian"
		end
		if opt:find("Налаштування") then
			return "Ukrainian"
		end
		if opt:find("Optionen") then
			return "German"
		end
		if opt:find("Opciones") then
			if ReadLanguageName() == "Amlatspanish" then
				return "Amlatspanish"
			end
			local variant = DetectSpanishVariant()
			if variant then
				return variant
			end
			return "Spanish"
		end
		if opt:find("Opzioni") then
			return "Italian"
		end
		if opt:find("Opcje") then
			return "Polish"
		end
		if (inv and inv:find("物品欄")) or opt:find("選項") then
			return "Chinesetraditional"
		end
		if opt:find("选项") then
			return "Chinese"
		end
		if opt:find("옵션") then
			return "Korean"
		end
		if opt:find("オプション") then
			return "Japanese"
		end
		if opt:find("Ayarlar") then
			return "Turkish"
		end
		if opt:find("Beállítások") then
			return "English" -- no Hungarian localization folder; use English fallback
		end
		if opt:find("Cài đặt") then
			return "Vietnamese"
		end
		if opt:find("Setări") then
			return "English" -- no Romanian localization folder; use English fallback
		end
		if opt:find("ตัวเลือก") or opt:find("การตั้งค่า") then
			return "Thai"
		end
		if opt:find("Pengaturan") then
			return "Indonesian"
		end
	end

	-- 2. Fallback to mod title
	local title = GetStr("hAutoLootTitle")
	if title and title ~= "" then
		if title:find("Настройки") then
			return "Russian"
		end
		if title:find("Configurações") or title:find("Configuracoes") then
			return "Portuguesebrazil"
		end
		if title:find("Nastavení") then
			return "Czech"
		end
		if title:find("Налаштування") then
			return "Ukrainian"
		end
		if title:find("Settings") then
			return "English"
		end
		if title:find("Paramètre") or title:find("Parametre") then
			return "French"
		end
		if title:find("Einstellungen") then
			return "German"
		end
		if title:find("Impostazioni") then
			return "Italian"
		end
		if title:find("Ajustes") then
			if ReadLanguageName() == "Amlatspanish" then
				return "Amlatspanish"
			end
			local variant = DetectSpanishVariant()
			if variant then
				return variant
			end
			return "Spanish"
		end
		if title:find("Ustawienia") then
			return "Polish"
		end
		if title:find("设置") then
			return "Chinese"
		end
		if title:find("設置") then
			return "Chinesetraditional"
		end
		if title:find("설정") then
			return "Korean"
		end
		if title:find("設定") then
			return "Japanese"
		end
		if title:find("Ayarlar") then
			return "Turkish"
		end
		if title:find("Beállítások") then
			return "English" -- no Hungarian localization folder; use English fallback
		end
		if title:find("Cài đặt") then
			return "Vietnamese"
		end
		if title:find("Setări") then
			return "English" -- no Romanian localization folder; use English fallback
		end
		if title:find("การตั้งค่า") then
			return "Thai"
		end
		if title:find("Pengaturan") then
			return "Indonesian"
		end
	end

	-- language.lsx is a last resort: some installations have a stale value in the
	-- language-specific copy even when the active game UI is in another language.
	local name = ReadLanguageName()
	if name and name ~= "" then
		if name == "Spanish" then
			return DetectSpanishVariant() or name
		end
		return name
	end

	return "English"
end

-- ClientL10n is loaded once at module startup; Ext.Require after startup is deprecated.
pcall(function()
	if Ext.Require then
		Ext.Require("AutoLoot/ClientL10n.lua")
	end
end)

-- Script Extender v56 renamed Ext.Loca to Ext.L10N. CreateTranslatedStringHandle
-- writes into the repository's override table, so it replaces an already loaded
-- handle; Ext.CreateTranslatedString (without "Handle") only creates a new key.
local function GetTranslatedStringHandleSetter()
	if Ext.L10N and Ext.L10N.CreateTranslatedStringHandle then
		return Ext.L10N.CreateTranslatedStringHandle
	end
	if Ext.CreateTranslatedStringHandle then
		return Ext.CreateTranslatedStringHandle
	end
	if Ext.Loca and Ext.Loca.CreateTranslatedString then
		return Ext.Loca.CreateTranslatedString
	end
	return nil
end

-- Runtime localization for fan packs that keep another game locale. The Turkish
-- translation replaces English.pak, so its strings must be applied by handle.
local function ApplyRuntimeLocalization()
	local language = DetectClientLanguage()
	local strings = AutoLoot and AutoLoot.ClientL10n and AutoLoot.ClientL10n[language]
	if not strings then
		if language == "Turkish" then
			Ext.Utils.Print("[AutoLoot] Runtime localization: Turkish table not loaded")
		end
		return
	end

	local setter = GetTranslatedStringHandleSetter()
	if not setter then
		Ext.Utils.Print("[AutoLoot] Runtime localization unavailable: no translated-string API")
		return
	end

	local applied, failed = 0, 0
	for handle, text in pairs(strings) do
		if pcall(setter, handle, text) then
			applied = applied + 1
		else
			failed = failed + 1
		end
	end
	Ext.Utils.Print(
		string.format("[AutoLoot] Runtime localization: %s (%d strings, %d failed)", language, applied, failed)
	)
end

ApplyRuntimeLocalization()

local function SendLanguageToServer(token)
	local lang = DetectClientLanguage()
	local payload = lang
	-- The server asks with the character GUID as a token; echo it so the reply
	-- can be stored per character instead of letting the last client win.
	if type(token) == "string" and token ~= "" then
		payload = token .. "|" .. lang
	end
	pcall(function()
		if Ext.Net and Ext.Net.PostMessageToServer then
			Ext.Net.PostMessageToServer("AutoLoot_ClientLanguage", payload)
		elseif Ext.PostMessageToServer then
			Ext.PostMessageToServer("AutoLoot_ClientLanguage", payload)
		end
	end)
end

if Ext.Events and Ext.Events.GameStateChanged then
	Ext.Events.GameStateChanged:Subscribe(function(ev)
		if ev.ToState == "Running" then
			ApplyRuntimeLocalization()
			SendLanguageToServer()
		end
	end)
end

pcall(function()
	if Ext.RegisterNetListener then
		Ext.RegisterNetListener("AutoLoot_RequestLanguage", function(channel, payload)
			ApplyRuntimeLocalization()
			SendLanguageToServer(payload)
		end)
	elseif Ext.Events and Ext.Events.NetMessageReceived then
		Ext.Events.NetMessageReceived:Subscribe(function(e)
			if e.Channel == "AutoLoot_RequestLanguage" then
				SendLanguageToServer(e.Payload)
			end
		end)
	end
end)

local function OnContainerOpenedMsg(channel, payload)
	local netId = tonumber(payload)
	if netId then
		local it = Ext.Entity.GetItem(netId)
		if it then
			pcall(function()
				it.WasOpened = true
			end)
			pcall(function()
				if it.Flags then
					it.Flags.WasOpened = true
				end
			end)
		end
	end
end

pcall(function()
	if Ext.RegisterNetListener then
		Ext.RegisterNetListener("AutoLoot_ContainerOpened", OnContainerOpenedMsg)
	elseif Ext.Events and Ext.Events.NetMessageReceived then
		Ext.Events.NetMessageReceived:Subscribe(function(e)
			if e.Channel == "AutoLoot_ContainerOpened" then
				OnContainerOpenedMsg(e.Channel, e.Payload)
			end
		end)
	end
end)

pcall(function()
	Ext.Utils.Print("[AutoLoot] Client script loaded. Detected language: " .. DetectClientLanguage())
end)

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
	return MERCHANT_NAMES[DetectClientLanguage()] or MERCHANT_NAMES.English
end

pcall(function()
	local setter = GetTranslatedStringHandleSetter()
	if setter then
		local merchantName = GetMerchantName()
		pcall(setter, "hAutoLoot_JunkMerchant_Name", merchantName)
		pcall(setter, "hAutoLootMerchant_Name", merchantName)
		pcall(setter, "AutoLoot_JunkMerchant_Name", merchantName)

		local keySetter = (Ext.L10N and Ext.L10N.CreateTranslatedStringKey) or Ext.CreateTranslatedStringKey
		if keySetter then
			pcall(keySetter, "AutoLoot_JunkMerchant_Name", "hAutoLootMerchant_Name")
			pcall(keySetter, "hAutoLootMerchant_Name", "hAutoLootMerchant_Name")
		end
	end
end)

pcall(function()
	if Ext.Stats and Ext.Stats.Get then
		local sN = Ext.Stats.Get("Shout_AutoLoot_Normal")
		if sN then
			sN.ActionPoints = 0
			sN.Requirements = ""
		end
		local sS = Ext.Stats.Get("Shout_AutoLoot_Steal")
		if sS then
			sS.ActionPoints = 0
			sS.Requirements = ""
		end
	end
end)

local knownMerchantGuid = nil

local function SetClientMerchantName(guid)
	if not guid or guid == "" then
		return
	end
	knownMerchantGuid = guid
	pcall(function()
		local ch = Ext.Entity.GetCharacter(guid)
		if ch then
			ch.CustomDisplayName = GetMerchantName()
			if ch.PlayerData then
				ch.PlayerData.HelmetOptionState = true
			end
		end
	end)
end

pcall(function()
	if Ext.RegisterNetListener then
		Ext.RegisterNetListener("AutoLoot_SyncMerchant", function(channel, payload)
			SetClientMerchantName(payload)
		end)
	elseif Ext.Events and Ext.Events.NetMessageReceived then
		Ext.Events.NetMessageReceived:Subscribe(function(e)
			if e.Channel == "AutoLoot_SyncMerchant" then
				SetClientMerchantName(e.Payload)
			end
		end)
	end
end)

local lastClientMerchantCheck = 0
Ext.Events.Tick:Subscribe(function()
	if not knownMerchantGuid then
		return
	end
	local now = Ext.Utils.MonotonicTime()
	if (now - lastClientMerchantCheck) < 3000 then
		return
	end
	lastClientMerchantCheck = now

	pcall(function()
		local ch = Ext.Entity.GetCharacter(knownMerchantGuid)
		if ch then
			local merchantName = GetMerchantName()
			if ch.CustomDisplayName ~= merchantName then
				ch.CustomDisplayName = merchantName
			end
			if ch.PlayerData and ch.PlayerData.HelmetOptionState ~= true then
				ch.PlayerData.HelmetOptionState = true
			end
		else
			knownMerchantGuid = nil
		end
	end)
end)

-- Client-side native item resolution (no EpipEncounters required). The server
-- already refreshed the item; the client only needs the entity flags so the
-- inventory UI moves it into the wares category.
local function ResolveItemEntityClient(guidOrNetID)
	if guidOrNetID == nil or guidOrNetID == "" then
		return nil
	end
	if type(guidOrNetID) == "userdata" then
		if guidOrNetID.MyGuid or guidOrNetID.Stats or guidOrNetID.ItemType then
			return guidOrNetID
		end
		return nil
	end
	local ok, ent = pcall(Ext.Entity.GetItem, guidOrNetID)
	if ok and ent then
		return ent
	end
	local ok2, ent2 = pcall(Ext.Entity.Get, guidOrNetID)
	if ok2 and ent2 then
		return ent2
	end
	return nil
end

local function MarkItemAsWaresClient(ent)
	if not ent then
		return false
	end
	local ok = pcall(function()
		ent.DontAddToHotbar = true
		ent.ForceClientSync = true
		ent.InPartyInventory = false
	end)
	return ok
end

-- Items already reported by this client, or marked by the server itself
-- (server marks are echoed through AutoLoot_SetWares and need no request).
local waresReported = {}

local function HandleClientSetWares(payload)
	if not payload or payload == "" then
		return
	end
	local data = nil
	pcall(function()
		data = Ext.Json.Parse(payload)
	end)
	if not data then
		return
	end
	local item = nil
	if data.NetID then
		item = ResolveItemEntityClient(data.NetID)
	end
	if not item and data.ItemGuid then
		item = ResolveItemEntityClient(data.ItemGuid)
	end
	if data.Mark == false then
		-- Server cleared a protected item's wares flag; mirror that on the
		-- client so the inventory returns to its normal category.
		if item then
			pcall(function()
				item.DontAddToHotbar = false
				item.ForceClientSync = true
				item.InPartyInventory = true
			end)
		end
		if type(data.ItemGuid) == "string" and data.ItemGuid ~= "" then
			pcall(function()
				Osi.ItemSetWares(data.ItemGuid, 0)
			end)
			waresReported[data.ItemGuid:lower()] = nil
		end
		return
	end
	MarkItemAsWaresClient(item)
	if type(data.ItemGuid) == "string" and data.ItemGuid ~= "" then
		pcall(function()
			Osi.ItemSetWares(data.ItemGuid, 1)
		end)
		waresReported[data.ItemGuid:lower()] = { suppressed = true, count = 0, last = 0 }
	end
end

pcall(function()
	if Ext.RegisterNetListener then
		Ext.RegisterNetListener("AutoLoot_SetWares", function(channel, payload)
			HandleClientSetWares(payload)
		end)
	elseif Ext.Events and Ext.Events.NetMessageReceived then
		Ext.Events.NetMessageReceived:Subscribe(function(e)
			if e.Channel == "AutoLoot_SetWares" then
				HandleClientSetWares(e.Payload)
			end
		end)
	end
end)

-- Vanilla single-item "Mark as wares" only flips a client-side item flag; the
-- server never sees it through polling. Scan the client's party inventory and
-- ask the server to perform the transfer for each newly marked item.
local WARES_SCAN_INTERVAL = 5000
local WARES_RETRY_INTERVAL = 5000
local WARES_MAX_REPORTS = 3
-- Keep a margin below the server's ten-request window. UI hooks and the
-- fallback scan share this budget.
local waresSendTimes = {}

local function ClientInventoryItemIsWares(ent)
	if not ent then
		return false
	end
	local marked = false
	pcall(function()
		-- DontAddToBottomBar is the real wares flag (same check as
		-- EpipEncounters). DontAddToHotbar is set on ordinary quest items and
		-- equipment too, so it must not be treated as "wares".
		if ent.Flags then
			local bottom = ent.Flags["DontAddToBottomBar"]
			if bottom == true or bottom == 1 then
				marked = true
			end
		end
	end)
	if not marked then
		-- Some vanilla mark paths persist the PIP_ITEMTAGGING_WARES tag but
		-- do not expose the bottom-bar flag on the client entity. The tag is
		-- authoritative for wares; the server still rejects protected items.
		local guid = nil
		pcall(function()
			guid = ent.MyGuid
		end)
		if guid and guid ~= "" then
			pcall(function()
				if Osi and Osi.IsTagged and Osi.IsTagged(guid, "PIP_ITEMTAGGING_WARES") == 1 then
					marked = true
				end
			end)
		end
	end
	return marked
end

local function ResolveInventoryItemClient(ref)
	if ref == nil then
		return nil
	end
	if type(ref) == "userdata" then
		if ref.MyGuid or ref.Stats or ref.ItemType then
			return ref
		end
		local ok, ent = pcall(Ext.Entity.GetItem, ref)
		if ok and ent then
			return ent
		end
		return nil
	end
	return ResolveItemEntityClient(ref)
end

local function ReportClientWaresItem(ent, guid, now)
	local key = guid:lower()
	local rec = waresReported[key]
	if not rec then
		rec = { count = 0, last = -math.huge }
		waresReported[key] = rec
	end
	if rec.suppressed then
		return
	end
	if rec.count >= WARES_MAX_REPORTS then
		return
	end
	if (now - rec.last) < WARES_RETRY_INTERVAL then
		return
	end
	while waresSendTimes[1] and now - waresSendTimes[1] >= WARES_RETRY_INTERVAL do
		table.remove(waresSendTimes, 1)
	end
	if #waresSendTimes >= 8 then
		return
	end

	local payload = nil
	pcall(function()
		payload = Ext.Json.Stringify({ ItemGuid = guid, NetID = ent.NetID })
	end)
	if not payload then
		return
	end
	local send = Ext.Net and Ext.Net.PostMessageToServer or Ext.PostMessageToServer
	if send and pcall(send, "AutoLoot_RequestWaresTransfer", payload) then
		rec.last = now
		rec.count = rec.count + 1
		waresSendTimes[#waresSendTimes + 1] = now
	end
end

local function ScanClientWares()
	local now = Ext.Utils.MonotonicTime()
	local seenMarked, candidates = {}, {}
	local scannedChars = {}
	local scannedContainers = {}

	local function ScanItemEntity(ent, depth)
		if not ent then
			return
		end
		local guid = nil
		pcall(function()
			guid = ent.MyGuid
		end)
		if not guid or guid == "" then
			return
		end
		local key = guid:lower()
		if not seenMarked[key] and ClientInventoryItemIsWares(ent) then
			seenMarked[key] = true
			local rec = waresReported[key]
			if not rec or (not rec.suppressed and rec.count < WARES_MAX_REPORTS) then
				candidates[#candidates + 1] = { entity = ent, guid = guid, last = rec and rec.last or -math.huge }
			end
		end
		-- Wares can be marked while inside a bag. The direct-inventory scan
		-- missed those items; walk containers a couple of levels deep.
		if depth >= 2 or scannedContainers[key] then
			return
		end
		scannedContainers[key] = true
		local ok, items = pcall(function()
			return ent:GetInventoryItems()
		end)
		if not ok or type(items) ~= "table" then
			return
		end
		for _, ref in pairs(items) do
			ScanItemEntity(ResolveInventoryItemClient(ref), depth + 1)
		end
	end

	local function ScanCharacter(ch)
		if not ch then
			return
		end
		local charGuid = nil
		pcall(function()
			charGuid = ch.MyGuid
		end)
		if charGuid then
			if scannedChars[charGuid] then
				return
			end
			scannedChars[charGuid] = true
		end

		local ok, items = pcall(function()
			return ch:GetInventoryItems()
		end)
		if not ok or type(items) ~= "table" then
			return
		end

		for _, ref in pairs(items) do
			ScanItemEntity(ResolveInventoryItemClient(ref), 0)
		end
	end

	-- Local player (works on every client).
	pcall(function()
		local pm = Ext.Entity.GetPlayerManager()
		local data = pm and pm.ClientPlayerData
		if data then
			for _, playerData in pairs(data) do
				local netID = playerData and (playerData.CharacterNetId or playerData.CharacterNetID)
				if netID then
					local okCh, ch = pcall(Ext.Entity.GetCharacter, netID)
					if okCh then
						ScanCharacter(ch)
					end
				end
			end
		end
	end)

	-- Other party members (their items share the same party inventory UI).
	pcall(function()
		local okAll, chars = pcall(Ext.Entity.GetAllCharacters)
		if okAll and type(chars) == "table" then
			for _, ch in pairs(chars) do
				local isPlayer = false
				pcall(function()
					isPlayer = (ch.IsPlayer == true)
				end)
				if isPlayer then
					ScanCharacter(ch)
				end
			end
		end
	end)

	-- Prioritize items that have been waiting longest when a burst exceeds
	-- the per-window budget.
	table.sort(candidates, function(a, b)
		return a.last < b.last
	end)
	for _, candidate in ipairs(candidates) do
		ReportClientWaresItem(candidate.entity, candidate.guid, now)
	end

	-- Forget items that are no longer marked so re-marking reports again.
	for key, _ in pairs(waresReported) do
		if not seenMarked[key] then
			waresReported[key] = nil
		end
	end
end

local lastWaresScan = 0
local pendingWares = nil
local waresUIHooked = false
local waresMenuHooked = false
local lastPartyHoveredHandle = nil

-- Shift is the vanilla IE UIMarkWares binding. The vanilla party inventory
-- toggle is client-side, so wait one tick and report the item only if the
-- client actually ended up with the wares flag/tag set. This also avoids
-- re-marking an item when the same shortcut is used to unmark it.
local function TryHookWaresUI()
	if waresUIHooked then
		return
	end
	local client = _G.Client
	local partyInventory = client and client.UI and client.UI.PartyInventory
	if not partyInventory or not partyInventory.RegisterCallListener then
		return
	end
	local function hoveredItem()
		local select = _G.MultiSelect
		local handle = lastPartyHoveredHandle
		if not handle or handle == 0 then
			handle = select and select._CurrentHoveredItemHandle
		end
		if not handle or handle == 0 then
			return nil
		end
		local isRange = false
		pcall(function()
			if select and select.HasSelection and select.IsSelectingRange then
				isRange = select.HasSelection() and select.IsSelectingRange()
			end
		end)
		if isRange then
			return nil
		end
		local item = nil
		pcall(function()
			local api = _G.Item
			if api and api.Get then
				item = api.Get(handle)
			end
		end)
		return item
	end
	local ok = pcall(function()
		partyInventory:RegisterCallListener("slotOver", function(_, flashItemHandle)
			if flashItemHandle and flashItemHandle ~= 0 then
				lastPartyHoveredHandle = flashItemHandle
			end
		end)
		partyInventory:RegisterCallListener("slotOut", function(_, _)
			lastPartyHoveredHandle = nil
		end)
		partyInventory:RegisterCallListener("slotUp", function(_)
			local input = _G.Input or (client and client.Input)
			local shift = false
			pcall(function()
				if input and input.IsShiftPressed then
					shift = input.IsShiftPressed() == true
				end
			end)
			if not shift then
				return
			end
			local item = hoveredItem()
			local guid = nil
			pcall(function()
				guid = item and item.MyGuid
			end)
			if guid and guid ~= "" then
				local wasMarked = false
				pcall(function()
					local ent = ResolveItemEntityClient(guid) or item
					wasMarked = ClientInventoryItemIsWares(ent) == true
				end)
				pendingWares = { guid = guid, ent = item, wasMarked = wasMarked }
				lastWaresScan = 0
			end
		end)
	end)
	if ok then
		waresUIHooked = true
	end
end

-- Vanilla context-menu action 50 is "Add to wares". EE exposes it through its
-- ContextMenu wrapper; use the same deferred state check as the Shift path.
local function TryHookWaresMenu()
	if waresMenuHooked then
		return
	end
	local client = _G.Client
	local contextMenu = _G.ContextMenu or (client and client.UI and client.UI.ContextMenu)
	if not contextMenu or not contextMenu.Events or not contextMenu.Events.EntryPressed then
		return
	end
	local ok = pcall(function()
		contextMenu.Events.EntryPressed:Subscribe(function(ev)
			if tonumber(ev.ID) ~= 50 then
				return
			end
			local item = nil
			pcall(function()
				if contextMenu.GetCurrentEntity then
					item = contextMenu.GetCurrentEntity()
				end
			end)
			local guid = nil
			pcall(function()
				guid = item and item.MyGuid
			end)
			if not guid or guid == "" then
				return
			end
			local wasMarked = false
			local ent = nil
			pcall(function()
				ent = ResolveItemEntityClient(guid) or item
				wasMarked = ClientInventoryItemIsWares(ent) == true
			end)
			-- Action 50 is explicitly "Add to wares"; report it directly in
			-- addition to the deferred state check so a client-only menu action
			-- cannot leave the item on its owner.
			if ent then
				ReportClientWaresItem(ent, guid, Ext.Utils.MonotonicTime())
			end
			pendingWares = { guid = guid, ent = item, wasMarked = wasMarked }
			lastWaresScan = 0
		end)
	end)
	if ok then
		waresMenuHooked = true
	end
end

Ext.Events.Tick:Subscribe(function()
	TryHookWaresUI()
	TryHookWaresMenu()
	local now = Ext.Utils.MonotonicTime()
	if pendingWares then
		local pending = pendingWares
		pendingWares = nil
		local ent = ResolveItemEntityClient(pending.guid) or pending.ent
		local marked = false
		if ent then
			marked = ClientInventoryItemIsWares(ent)
			if not marked and not pending.wasMarked then
				-- Some shift-mark paths only expose DontAddToHotbar briefly.
				-- Do not use this fallback when the item was already marked, so
				-- an unmark action cannot be mistaken for a new mark.
				pcall(function()
					marked = ent.DontAddToHotbar == true
				end)
			end
		end
		if marked and ent then
			ReportClientWaresItem(ent, pending.guid, now)
		end
	end
	if (now - lastWaresScan) < WARES_SCAN_INTERVAL then
		return
	end
	lastWaresScan = now
	pcall(ScanClientWares)
end)
