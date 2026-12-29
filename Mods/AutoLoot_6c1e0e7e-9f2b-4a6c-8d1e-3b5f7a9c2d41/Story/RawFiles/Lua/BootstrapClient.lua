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
		if name == "Indonesia" then
			return "Indonesian"
		end
		if name == "PortugueseBrazil" then
			return "Portuguesebrazil"
		end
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
		if language == "Turkish" or language == "Thai" then
			Ext.Utils.Print(string.format("[AutoLoot] Runtime localization: %s table not loaded", language))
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
				ApplyRuntimeLocalization()
				SendLanguageToServer(e.Payload)
			end
		end)
	end
end)

local function OnContainerOpenedMsg(channel, payload)
	local netId = tonumber(payload)
	if netId then
		local ok, it = pcall(Ext.Entity.GetItem, netId)
		if ok and it then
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
	pcall(function()
		ent.DontAddToBottomBar = true
	end)
	pcall(function()
		if ent.Flags then
			ent.Flags["DontAddToBottomBar"] = true
		end
	end)
	pcall(function()
		local guid = ent.MyGuid
		if guid and guid ~= "" and Osi and Osi.SetTag then
			Osi.SetTag(guid, "PIP_ITEMTAGGING_WARES")
		end
	end)
	return ok
end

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
			pcall(function()
				item.DontAddToBottomBar = false
			end)
			pcall(function()
				if item.Flags then
					item.Flags["DontAddToBottomBar"] = false
				end
			end)
			pcall(function()
				local guid = item.MyGuid
				if guid and guid ~= "" and Osi and Osi.ClearTag then
					Osi.ClearTag(guid, "PIP_ITEMTAGGING_WARES")
				end
			end)
		end
		return
	end
	MarkItemAsWaresClient(item)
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

-- Capture the specific inventory item the player acted on. The same native
-- Flash callbacks are available with and without Epip.
local pendingWares = {}
local waresSendTimes = {}
local hoveredItems = {}
local shiftKeys = {}
local inventoryUI = {
	["partyinventory.swf"] = true,
	["containerinventory.swf"] = true,
	["charactersheet.swf"] = true,
}
local contextUI = {
	["contextmenu.swf"] = true,
	["contextmenu_c.swf"] = true,
}
local ADD_TO_WARES = 50
local WARES_WINDOW_MS = 5000
-- Match the server's HandleWaresTransferRequest limit (10 per window). The
-- old client cap of 8 silently left the ninth and later shift-marked items to
-- expire before they were sent.
local WARES_SEND_LIMIT = 10

local function UIFileName(ui)
	return (ui.Path or ""):lower():match("[^/\\]+$")
end

local function CaptureInventoryCalls(ui)
	local path = UIFileName(ui)
	if inventoryUI[path] or contextUI[path] then
		ui:CaptureExternalInterfaceCalls()
	end
end

if Ext.Events.UIObjectCreated then
	Ext.Events.UIObjectCreated:Subscribe(function(e)
		CaptureInventoryCalls(e.UI)
	end)
end

-- The game's preloaded windows may already exist when the Lua VM starts.
if Ext.Events.SessionLoaded and Ext.UI and Ext.UI.GetByPath then
	Ext.Events.SessionLoaded:Subscribe(function()
		for _, file in ipairs({
			"partyInventory.swf",
			"containerInventory.swf",
			"characterSheet.swf",
			"contextMenu.swf",
			"contextMenu_c.swf",
		}) do
			local ui = Ext.UI.GetByPath("Public/Game/GUI/" .. file)
			if ui then
				CaptureInventoryCalls(ui)
			end
		end
	end)
end

local function ItemFromFlashHandle(value)
	if type(value) == "number" and value ~= 0 then
		local decode = (Ext.UI and Ext.UI.DoubleToHandle) or Ext.DoubleToHandle
		local ok, item = pcall(function()
			return Ext.Entity.GetItem(decode(value))
		end)
		if ok then
			return item
		end
	end
end

local function QueueWaresAction(item, explicit)
	if not item or not item.MyGuid then
		return
	end
	local guid = item.MyGuid
	local key = guid:lower()
	local now = Ext.Utils.MonotonicTime()
	if not explicit and ClientInventoryItemIsWares(item) then
		pendingWares[key] = nil
		return
	end
	pendingWares[key] = {
		guid = guid,
		explicit = explicit,
		wasExcludedFromHotbar = item.DontAddToHotbar == true,
		confirmBy = now + 250,
		-- A large shift-selection drains at WARES_SEND_LIMIT per window. Keep
		-- enough headroom that ordinary "mark all visible wares" bursts do not
		-- silently lose their tail.
		expires = now + 6 * WARES_WINDOW_MS,
	}
end

if Ext.Events.RawInput then
	Ext.Events.RawInput:Subscribe(function(e)
		pcall(function()
			local input = e and e.Input
			local raw = input and input.Input
			local val = input and input.Value
			if not raw or not val or raw.InputId == nil then
				return
			end
			local key = tostring(raw.InputId)
			if key == "lshift" or key == "rshift" then
				shiftKeys[key] = (val.State == "Pressed")
			end
		end)
	end)
end

if Ext.Events.UICall then
	Ext.Events.UICall:Subscribe(function(e)
		local call = e.Function
		if
			e.When ~= "Before"
			or (call ~= "slotOver" and call ~= "slotOut" and call ~= "slotUp" and call ~= "buttonPressed")
		then
			return
		end
		local path = UIFileName(e.UI)
		if inventoryUI[path] then
			if call == "slotOver" then
				hoveredItems[path] = e.Args[1]
			elseif call == "slotOut" then
				hoveredItems[path] = nil
			elseif call == "slotUp" and (shiftKeys.lshift or shiftKeys.rshift) then
				local select = _G.MultiSelect
				if
					select
					and select.HasSelection
					and select.IsSelectingRange
					and select.HasSelection()
					and select.IsSelectingRange()
				then
					return
				end
				QueueWaresAction(ItemFromFlashHandle(hoveredItems[path]), false)
			end
		elseif call == "buttonPressed" and contextUI[path] then
			local action = tonumber(e.Args[2])
			if action ~= ADD_TO_WARES then
				return
			end
			local item = ItemFromFlashHandle(e.Args[3])
			if not item then
				local menu = _G.ContextMenu or (_G.Client and _G.Client.UI and _G.Client.UI.ContextMenu)
				local ok, current = pcall(function()
					return menu and menu.GetCurrentEntity()
				end)
				if ok and current and current.MyGuid then
					item = ResolveItemEntityClient(current.MyGuid)
				end
			end
			QueueWaresAction(item, true)
		end
	end)
end

if Ext.Events.SessionLoading then
	Ext.Events.SessionLoading:Subscribe(function()
		pendingWares, waresSendTimes, hoveredItems, shiftKeys = {}, {}, {}, {}
	end)
end

Ext.Events.Tick:Subscribe(function()
	if not next(pendingWares) then
		return
	end
	local now = Ext.Utils.MonotonicTime()
	while waresSendTimes[1] and now - waresSendTimes[1] >= WARES_WINDOW_MS do
		table.remove(waresSendTimes, 1)
	end
	for key, pending in pairs(pendingWares) do
		if now >= pending.expires then
			pendingWares[key] = nil
		elseif #waresSendTimes < WARES_SEND_LIMIT then
			local item = ResolveItemEntityClient(pending.guid)
			if
				item
				and (
					pending.explicit
					or ClientInventoryItemIsWares(item)
					or (not pending.wasExcludedFromHotbar and item.DontAddToHotbar == true)
				)
			then
				pendingWares[key] = nil
				local send = (Ext.Net and Ext.Net.PostMessageToServer) or Ext.PostMessageToServer
				local ok = pcall(function()
					send(
						"AutoLoot_RequestWaresTransfer",
						Ext.Json.Stringify({ ItemGuid = pending.guid, NetID = item.NetID })
					)
				end)
				if ok then
					waresSendTimes[#waresSendTimes + 1] = now
				end
			elseif now >= pending.confirmBy then
				pendingWares[key] = nil
			end
		end
	end
end)
