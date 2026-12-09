
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local LastTradePartner = nil
if setthreadidentity then pcall(setthreadidentity, 2) end
local function tryRequire(instance)
	if not instance then return nil end
	local ok, module = pcall(require, instance)
	if ok and module ~= nil then return module end
	return nil
end
local function stubSignal()
	return {
		Fire = function() end,
		Connect = function() return { Disconnect = function() end } end,
	}
end
local replicated = game:FindFirstChild("ReplicatedStorage")
local modules = replicated and replicated:FindFirstChild("Modules")
local database = replicated and replicated:FindFirstChild("Database")
local clientServices = replicated and replicated:FindFirstChild("ClientServices")
local ProfileData = tryRequire(modules and modules:FindFirstChild("ProfileData"))
local InventoryModule = tryRequire(modules and modules:FindFirstChild("InventoryModule"))
local ItemModule = tryRequire(modules and modules:FindFirstChild("ItemModule"))
local Sync = tryRequire(database and database:FindFirstChild("Sync"))
local ItemPopupService = tryRequire(clientServices and clientServices:FindFirstChild("ItemPopupService"))
local missing = {}
if not ProfileData then
	ProfileData = { Weapons = { Owned = {} }, Pets = { Owned = {} } }
	table.insert(missing, "ProfileData")
end
if not InventoryModule then
	InventoryModule = {
		CreateBlankTradeInventoryTable = function() return { Weapons = {}, Pets = {} } end,
		GenerateInventory = function() return { Data = {} } end,
	}
	table.insert(missing, "InventoryModule")
end
if not ItemModule then
	ItemModule = { DisplayItem = function() end }
	table.insert(missing, "ItemModule")
end
if not Sync then
	Sync = { Weapons = {}, Item = {} }
	table.insert(missing, "Sync")
end
if not ItemPopupService then
	ItemPopupService = { ItemReceived = stubSignal() }
	table.insert(missing, "ItemPopupService")
end
if #missing > 0 then
	warn("[mm2run] missing game modules: " .. table.concat(missing, ", ") .. "; using stubs")
end
if setthreadidentity then pcall(setthreadidentity, 8) end
local TradeRemotes = replicated and replicated:FindFirstChild("Trade")
local TradeGUI
local TheirOffer
local YourOffer
local LocalPlayer = game.Players.LocalPlayer
if LocalPlayer and LocalPlayer.PlayerGui then
	TradeGUI = LocalPlayer.PlayerGui:FindFirstChild("TradeGUI")
end
if TradeGUI then
	local ok, offer2, offer1 = pcall(function()
		return TradeGUI.Container.Trade.TheirOffer, TradeGUI.Container.Trade.YourOffer
	end)
	if ok and offer2 and offer1 then
		TheirOffer = offer2
		YourOffer = offer1
	else
		TradeGUI = nil
	end
end
local TradeAvailable = TradeGUI ~= nil
if not TradeAvailable then
	warn("[mm2run] native TradeGUI unavailable; F7/F8 menu stays active and trading is disabled")
end
local SearchTextSignal
local TradeInventory
local functions = {}
local FakePlayers = {}
local HiddenItems = {}
local function CountOf(value)
	if type(value) == "number" then return value end
	if type(value) == "string" then return tonumber(value) or 0 end
	if type(value) == "table" then
		return tonumber(value.Amount) or tonumber(value.amount)
			or tonumber(value.Count) or tonumber(value.count) or 1
	end
	return 0
end
function functions.OwnedCount(value)
	return CountOf(value)
end
local function OwnedAmount(key)
	local types = { "Weapons", "Pets" }
	for _, itemType in ipairs(types) do
		local owned = ProfileData[itemType] and ProfileData[itemType].Owned
		if owned and owned[key] ~= nil then
			return CountOf(owned[key])
		end
	end
	return 0
end
function functions.GetHiddenCount(key)
	return HiddenItems[key] or 0
end
function functions.HideItem(key, amount)
	amount = tonumber(amount) or 1
	if amount <= 0 then return 0 end
	local owned = OwnedAmount(key)
	local current = HiddenItems[key] or 0
	local total = math.min(owned, current + amount)
	local added = total - current
	HiddenItems[key] = total > 0 and total or nil
	return added
end
function functions.UnhideItem(key, amount)
	amount = tonumber(amount) or 1
	local current = HiddenItems[key] or 0
	local left = math.max(0, current - amount)
	HiddenItems[key] = left > 0 and left or nil
	return current - left
end
function functions.ResetHiddenItems()
	for key in pairs(HiddenItems) do
		HiddenItems[key] = nil
	end
end
local Config = {
	["item"] = "",
	["in_trade"] = false,
	["player2"] = nil,
	["enabled"] = false,
}
local WeaponCatalog = {}
local WeaponByKey = {}
local WeaponByName = {}
local RareWeaponKeys = {}
local RareRarities = { Godly = true, Ancient = true, Unique = true, Chroma = true, Legendary = true, Classic = true }
local Theme = {
	window = Color3.fromRGB(27, 27, 27),
	panel = Color3.fromRGB(32, 32, 32),
	surface = Color3.fromRGB(43, 43, 43),
	surfaceAlt = Color3.fromRGB(54, 54, 54),
	stroke = Color3.fromRGB(64, 64, 64),
	accent = Color3.fromRGB(113, 135, 156),
	accentAlt = Color3.fromRGB(90, 108, 126),
	text = Color3.fromRGB(235, 235, 235),
	textDim = Color3.fromRGB(176, 176, 176),
	textMuted = Color3.fromRGB(132, 132, 132),
	good = Color3.fromRGB(122, 208, 156),
	warn = Color3.fromRGB(224, 184, 96),
	bad = Color3.fromRGB(204, 98, 98),
	badge = Color3.fromRGB(197, 138, 58),
	black = Color3.fromRGB(18, 18, 18),
}
do
	local source = Sync.Weapons or Sync.Item
	for key, data in pairs(source) do
		if type(data) == "table"
		 and (data.ItemType == "Knife" or data.ItemType == "Gun") then
			local rarity = data.Rarity or "Common"
			local isChroma = data.Chroma == true
			local effectiveRarity = isChroma and "Chroma" or rarity
			local entry = {
				key = key,
				name = data.ItemName or key,
				rarity = effectiveRarity,
				type = data.ItemType,
				chroma = isChroma,
			}
			table.insert(WeaponCatalog, entry)
			WeaponByKey[key] = entry
			WeaponByName[string.lower(entry.name)] = entry
			if RareRarities[effectiveRarity] then
				table.insert(RareWeaponKeys, key)
			end
		end
	end
	local rarityOrder = {
		Chroma = 1, Godly = 2, Ancient = 3, Unique = 4, Legendary = 5, Classic = 6,
		Vintage = 7, Rare = 8, Uncommon = 9, Common = 10,
	}
	table.sort(WeaponCatalog, function(a, b)
		local ra = rarityOrder[a.rarity] or 99
		local rb = rarityOrder[b.rarity] or 99
		if ra ~= rb then return ra < rb end
		if a.type ~= b.type then return a.type < b.type end
		return a.name < b.name
	end)
end
local function CheckForItem(ItemName, Type)
	local Owned = ProfileData[Type].Owned
	local hidden = HiddenItems[ItemName] or 0
	for Index, Value in pairs(Owned) do
		if Index == ItemName then
			if hidden > 0 then
				local visible = functions.OwnedCount(Value) - hidden
				if visible > 0 then return true, visible end
				return false
			end
			return true, Value
		end
		if Value == ItemName then
			if hidden > 0 then return false end
			return true, 1
		end
	end
	return false
end
local function CheckForItem2(ItemName, Type)
	return true, math.huge
end
local function NotifyInventoryChanged()
	game.ReplicatedStorage.Remotes.Inventory.InventoryDataChanged:Fire()
end
local function SpawnItem(ItemName, Amount, ItemType)
	Amount = Amount or 1
	ItemType = ItemType or "Weapons"
	pcall(function()
		if ProfileData[ItemType].Owned[ItemName] == nil then
			ProfileData[ItemType].Owned[ItemName] = Amount
		else
			ProfileData[ItemType].Owned[ItemName] = ProfileData[ItemType].Owned[ItemName] + Amount
		end
		NotifyInventoryChanged()
	end)
end
local function GiveItem(ItemName, Amount, ItemType)
	pcall(function()
		if ProfileData[ItemType].Owned[ItemName] == nil then
			ProfileData[ItemType].Owned[ItemName] = Amount
		else
			ProfileData[ItemType].Owned[ItemName] = ProfileData[ItemType].Owned[ItemName] + Amount
		end
		ItemPopupService.ItemReceived:Fire(ItemName, ItemType)
		NotifyInventoryChanged()
	end)
end
local function RemoveItem(ItemName, Amount, ItemType)
	pcall(function()
		local owned = ProfileData[ItemType].Owned[ItemName]
		if not owned then
			print("doesn't have the item")
			return
		end
		if owned - Amount > 0 then
			ProfileData[ItemType].Owned[ItemName] = owned - Amount
		else
			ProfileData[ItemType].Owned[ItemName] = nil
		end
		NotifyInventoryChanged()
	end)
end
local TradeTable = {
	["LastOffer"] = os.time(),
	["Locked"] = false,
	["Player1"] = {
		["Player"] = game.Players.LocalPlayer,
		["Accepted"] = false,
		["Offer"] = {}
	},
	["Player2"] = {
		["Player"] = "4lastbreno",
		["Accepted"] = false,
		["Offer"] = {}
	},
}
local offerSlotConnections = {}
local function HideOfferSlots(container)
	for _, child in pairs(container:GetChildren()) do
		if child:IsA("Frame") then
			child.Visible = false
			if offerSlotConnections[child] then
				offerSlotConnections[child]:Disconnect()
				offerSlotConnections[child] = nil
			end
		end
	end
end
local function AcceptTrade()
	if Config.enabled == false then return end
	if not TradeTable then return end
	if TradeTable["Player1"]["Accepted"] == true and TradeTable["Player2"]["Accepted"] == true then
		TradeTable["Locked"] = true
		task.wait(0.2)
		local partner = "m0_3a"
		if TradeTable.Player2 and TradeTable.Player2.Player then
			partner = TradeTable.Player2.Player
		end
		local fakeTrade = FakePlayers[partner]
		local fakeContext = fakeTrade
		if not fakeContext and TradeTable.Fake and TradeTable.Fake.name == partner then
			fakeContext = TradeTable.Fake
		end
		local isFakeTrade = fakeContext ~= nil
		local fakeItemKeys = {}
		if fakeContext then
			if fakeContext.items then
				for _, item in ipairs(fakeContext.items) do
					fakeItemKeys[item.key] = true
				end
			end
			if fakeContext.itemKey then
				fakeItemKeys[fakeContext.itemKey] = true
			end
		end
		if TradeTable["Player1"]["Offer"] and next(TradeTable["Player1"]["Offer"]) ~= nil then
			for _, item in pairs(TradeTable["Player1"]["Offer"]) do
				local itemName = item[1]
				local amount = item[2]
				local itemType = item[3]
				if isFakeTrade then
					pcall(function() functions.HideItem(itemName, amount) end)
				else
					pcall(function()
						RemoveItem(itemName, amount, itemType)
					end)
				end
			end
		end
		local fakeReturned = false
		if TradeTable["Player2"]["Offer"] and next(TradeTable["Player2"]["Offer"]) ~= nil then
			for _, item in pairs(TradeTable["Player2"]["Offer"]) do
				local itemName = item[1]
				local amount = item[2]
				local itemType = item[3]
				if isFakeTrade then
					if fakeItemKeys[itemName] then fakeReturned = true end
					pcall(function() functions.UnhideItem(itemName, amount) end)
				else
					pcall(function()
						GiveItem(itemName, amount, itemType)
					end)
					pcall(function()
						_G.NewItem(itemName, "You Got...", nil, itemType, amount)
					end)
				end
			end
		end
		if fakeTrade and fakeReturned then
			fakeTrade.itemKey = nil
			fakeTrade.itemName = nil
			fakeTrade.itemRarity = nil
			fakeTrade.amount = nil
			fakeTrade.items = nil
		end
		pcall(function()
			TradeGUI.Enabled = false
		end)
		if partner and partner ~= "" and partner ~= "m0_3a" then
			LastTradePartner = partner
			pcall(function()
				if PartnerUserBox then
					PartnerUserBox.Text = partner
				end
			end)
		end
		TradeTable = {
			["LastOffer"] = os.time(),
			["Locked"] = false,
			["Player1"] = {
				["Player"] = game.Players.LocalPlayer,
				["Accepted"] = false,
				["Offer"] = {}
			},
			["Player2"] = {
				["Player"] = partner,
				["Accepted"] = false,
				["Offer"] = {}
			},
		}
		Config.in_trade = false
		if isFakeTrade then
			if functions.RefreshPlayers then
				pcall(functions.RefreshPlayers)
			end
			if functions.RefreshFakeItems then
				pcall(functions.RefreshFakeItems)
			end
		end
	end
end
local cooldownRunning = false
local function OfferItemLocalPlayer(ItemName,ItemType)
	if not TradeTable then return end
	if TradeTable["Locked"] == true then
		return
	end
	local AlreadyOffered = 0
	for _,Item in pairs(TradeTable["Player1"]["Offer"]) do
		if Item[1] == ItemName and Item[3] == ItemType then
			AlreadyOffered = Item[2]
		end
	end
	local HasItem,Amount = CheckForItem(ItemName,ItemType)
	if HasItem and Amount-AlreadyOffered > 0 then
		if AlreadyOffered == 0 then
			if #TradeTable["Player1"]["Offer"] < 4 then
				table.insert(TradeTable["Player1"]["Offer"], {ItemName,1,ItemType})
			end
		else
			for Index,Item in pairs(TradeTable["Player1"]["Offer"]) do
				if Item[1] == ItemName then
					TradeTable["Player1"]["Offer"][Index][2] = TradeTable["Player1"]["Offer"][Index][2] + 1
					break
				end
			end
		end
	end
	TradeTable["LastOffer"] = os.time()
	TradeTable["Player1"]["Accepted"] = false
	TradeTable["Player2"]["Accepted"] = false
	pcall(function()
		functions.UpdateTrade()
	end)
end
local function RemoveItemLocalPlayer(ItemName, ItemType)
	if not TradeTable then return end
	if TradeTable["Locked"] == true then
		return
	end
	if TradeTable["Player1"]["Accepted"] then
		return
	end
	TradeTable["LastOffer"] = os.time()
	TradeTable["Player1"]["Accepted"] = false
	TradeTable["Player2"]["Accepted"] = false
	for Index,Item in pairs(TradeTable["Player1"]["Offer"]) do
		if Item[1] == ItemName and Item[3] == ItemType then
			TradeTable["Player1"]["Offer"][Index][2] = TradeTable["Player1"]["Offer"][Index][2] - 1
			if TradeTable["Player1"]["Offer"][Index][2] <= 0 then
				table.remove(TradeTable["Player1"]["Offer"],Index)
			end
			break
		end
	end
	pcall(function()
		functions.UpdateTrade()
	end)
end
local function OfferItemAnotherPlayer(ItemName, ItemType)
	if not ItemName or ItemName == "" then
		return false
	end
	if not TradeTable then
		return false
	end
	if TradeTable["Locked"] == true then
		return false
	end
	if #TradeTable["Player2"]["Offer"] >= 4 then
		local foundExisting = false
		for _, Item in pairs(TradeTable["Player2"]["Offer"]) do
			if Item[1] == ItemName and Item[3] == ItemType then
				foundExisting = true
				break
			end
		end
		if not foundExisting then
			return false
		end
	end
	local AlreadyOffered = 0
	for _, Item in pairs(TradeTable["Player2"]["Offer"]) do
		if Item[1] == ItemName and Item[3] == ItemType then
			AlreadyOffered = Item[2]
		end
	end
	if AlreadyOffered == 0 then
		table.insert(TradeTable["Player2"]["Offer"], {ItemName, 1, ItemType})
	else
		for Index, Item in pairs(TradeTable["Player2"]["Offer"]) do
			if Item[1] == ItemName and Item[3] == ItemType then
				TradeTable["Player2"]["Offer"][Index][2] = TradeTable["Player2"]["Offer"][Index][2] + 1
				break
			end
		end
	end
	TradeTable["LastOffer"] = os.time()
	TradeTable["Player1"]["Accepted"] = false
	TradeTable["Player2"]["Accepted"] = false
	pcall(function()
		functions.UpdateTrade()
	end)
	return true
end
local function RemoveItemAnotherPlayer()
	if not TradeTable then return end
	if not TradeTable["Player2"] then return end
	if not TradeTable["Player2"]["Offer"] then return end
	if #TradeTable["Player2"]["Offer"] > 0 then
		if TradeTable["Player2"]["Accepted"] then
			return
		end
		local LastIndex = #TradeTable["Player2"]["Offer"]
		TradeTable["Player2"]["Offer"][LastIndex][2] = TradeTable["Player2"]["Offer"][LastIndex][2] - 1
		if TradeTable["Player2"]["Offer"][LastIndex][2] <= 0 then
			table.remove(TradeTable["Player2"]["Offer"], LastIndex)
		end
		TradeTable["LastOffer"] = os.time()
		TradeTable["Player1"]["Accepted"] = false
		TradeTable["Player2"]["Accepted"] = false
		pcall(function()
			functions.UpdateTrade()
		end)
	end
end
local function RenderOffer(offerSlotRoot, offerList)
	for slotIndex, offerEntry in pairs(offerList) do
		local ItemID = offerEntry[1] or offerEntry.ItemID
		local Amount = offerEntry[2] or offerEntry.Amount
		local ItemType = offerEntry[3] or offerEntry.ItemType
		local slot = offerSlotRoot.Container["NewItem" .. slotIndex]
		if slot then
			pcall(function()
				if Sync[ItemType] and Sync[ItemType][ItemID] then
					local displayData = {}
					for key, value in pairs(Sync[ItemType][ItemID]) do
						displayData[key] = value
					end
					displayData.DataType = ItemType
					displayData.Amount = Amount
					ItemModule.DisplayItem(slot, displayData)
				end
			end)
			pcall(function()
				if offerSlotConnections[slot] then
					offerSlotConnections[slot]:Disconnect()
				end
				if slot.Container and slot.Container:FindFirstChild("ActionButton") then
					offerSlotConnections[slot] = slot.Container.ActionButton.MouseButton1Click:Connect(function()
						RemoveItemLocalPlayer(ItemID, ItemType)
					end)
				end
			end)
			slot.Visible = true
		end
	end
end
local cooldownSeconds = 6
local function ResetCooldown(arg1)
	if arg1 then
		TradeGUI.Container.Trade.Actions.Accept.Cooldown.Visible = false
		cooldownSeconds = 0
		cooldownRunning = false
		return
	else
		TradeGUI.Container.Trade.Actions.Accept.Cooldown.Visible = true
		cooldownSeconds = 6
		TradeGUI.Container.Trade.Actions.Accept.Cooldown.Title.Text = " Please wait (" .. cooldownSeconds .. ") before accepting."
		if not cooldownRunning then
			TradeGUI.Container.Trade.Actions.Accept.Cooldown.Visible = true
			cooldownRunning = true
			repeat
				wait(1)
				cooldownSeconds = cooldownSeconds - 1
				TradeGUI.Container.Trade.Actions.Accept.Cooldown.Title.Text = " Please wait (" .. cooldownSeconds .. ") before accepting."
			until cooldownSeconds <= 0
			cooldownRunning = false
			TradeGUI.Container.Trade.Actions.Accept.Cooldown.Visible = false
			return
		else
			cooldownSeconds = 6
			return
		end
	end
end
local function UpdateTradeInventory()
	pcall(function()
		if not TradeInventory or not TradeInventory.Data then return end
		local localOffer = TradeTable["Player1"].Offer
		for itemType, typeData in pairs(TradeInventory.Data) do
			for _, bucket in pairs(typeData) do
				for itemKey, inventoryItem in pairs(bucket) do
					local itemFrame = inventoryItem.Frame
					local amount = inventoryItem.Amount
					local hidden = functions.GetHiddenCount and functions.GetHiddenCount(itemKey) or 0
					if hidden > 0 then
						amount = functions.OwnedCount(amount) - hidden
					end
					for _, offerEntry in pairs(localOffer) do
						local offeredKey = offerEntry[1] or offerEntry.ItemID
						local offeredAmount = offerEntry[2] or offerEntry.Amount
						local offeredType = offerEntry[3] or offerEntry.ItemType
						if offeredKey == itemKey and offeredType == itemType then
							amount = amount - offeredAmount
						end
					end
					if amount == 1 then
						itemFrame.Container.Amount.Text = ""
						itemFrame.Visible = true
					elseif amount > 1 then
						itemFrame.Container.Amount.Text = "x" .. amount
						itemFrame.Visible = true
					elseif amount < 1 then
						itemFrame.Visible = false
					end
				end
			end
		end
	end)
end
local acceptStage = "Accept"
functions.UpdateTrade = function()
	pcall(function()
		local Offer1 = TradeTable.Player1.Offer
		local Offer2 = TradeTable.Player2.Offer
		HideOfferSlots(YourOffer.Container)
		HideOfferSlots(TheirOffer.Container)
		RenderOffer(YourOffer, Offer1)
		RenderOffer(TheirOffer, Offer2)
		acceptStage = "Accept"
		TradeGUI.Container.Trade.Actions.Accept.Confirm.Visible = false
		TradeGUI.Container.Trade.Actions.Accept.Cancel.Visible = false
		YourOffer.Accepted.Visible = false
		TheirOffer.Accepted.Visible = false
		local addItemButton = TradeGUI.Container.Trade.Actions.Accept.AddItem
		local showAddItem = false
		if #Offer1 < 1 then
			showAddItem = #Offer2 < 1
		end
		addItemButton.Visible = showAddItem
		UpdateTradeInventory()
		ResetCooldown(showAddItem)
	end)
end
function DeclineTrade()
	pcall(function()
		TradeGUI.Enabled = false
	end)
	local partner = "m0_3a"
	if TradeTable and TradeTable.Player2 and TradeTable.Player2.Player then
		partner = TradeTable.Player2.Player
	end
	TradeTable = {
		["LastOffer"] = os.time(),
		["Locked"] = false,
		["Player1"] = {
			["Player"] = game.Players.LocalPlayer,
			["Accepted"] = false,
			["Offer"] = {}
		},
		["Player2"] = {
			["Player"] = partner,
			["Accepted"] = false,
			["Offer"] = {}
		},
	}
	Config.in_trade = false
	pcall(function()
		UnConnections()
	end)
end
local acceptConfirmOpenedAt = time()
local Connections = {}
function SetupConnections(tradeInventory)
	pcall(function()
		if tradeInventory and tradeInventory.Data then
			for itemType, typeData in pairs(tradeInventory.Data) do
				for _, bucket in pairs(typeData) do
					for itemKey, inventoryItem in pairs(bucket) do
						local itemFrame = inventoryItem.Frame
						if itemFrame then
							Connections.Connection0 = itemFrame.Container.ActionButton.MouseButton1Click:Connect(function()
								OfferItemLocalPlayer(itemKey, itemType)
							end)
						end
					end
				end
			end
		end
	end)
	pcall(function()
		Connections.Connection1 = TradeGUI.Container.Trade.Actions.Accept.ActionButton.MouseButton1Click:connect(function()
			if cooldownSeconds <= 0 and acceptStage == "Accept" then
				acceptStage = "Confirm"
				acceptConfirmOpenedAt = time()
				TradeGUI.Container.Trade.Actions.Accept.Confirm.Visible = true
			end
		end)
	end)
	pcall(function()
		Connections.Connection2 = TradeGUI.Container.Trade.Actions.Accept.Confirm.ActionButton.MouseButton1Click:connect(function()
			if cooldownSeconds <= 0 and time() - acceptConfirmOpenedAt >= 0.4 and acceptStage == "Confirm" then
				acceptStage = "Waiting"
				YourOffer.Accepted.Visible = true
				TradeGUI.Container.Trade.Actions.Accept.Cancel.Visible = true
				TradeTable["Player1"]["Accepted"] = true
				AcceptTrade()
			end
		end)
	end)
	pcall(function()
		Connections.Connection3 = TradeGUI.Container.Trade.Actions.Accept.Cancel.ActionButton.MouseButton1Click:connect(function()
			TradeTable["LastOffer"] = os.time()
			TradeTable["Player1"]["Accepted"] = false
			TradeTable["Player2"]["Accepted"] = false
			pcall(function() functions.UpdateTrade() end)
		end)
	end)
	pcall(function()
		Connections.Connection4 = TradeGUI.Container.Trade.Actions.Decline.ActionButton.MouseButton1Click:connect(function()
			DeclineTrade()
		end)
	end)
end
function UnConnections()
	pcall(function()
		for i,v in pairs(Connections) do
			v:disconnect()
		end
	end)
end
function StartTrade(offerDelay)
	if Config.enabled == false then return end
	if not TradeAvailable or not TradeGUI then
		warn("[mm2run] StartTrade skipped: native TradeGUI unavailable")
		return
	end
	if Config.in_trade == true then
		return
	end
	Config.in_trade = true
	local function AbortStart(reason)
		Config.in_trade = false
		pcall(function() UnConnections() end)
		pcall(function() TradeGUI.Enabled = false end)
		warn("[mm2run] StartTrade aborted: " .. tostring(reason))
	end
	pcall(function()
		for _, itemType in pairs({"Weapons", "Pets"}) do
			for itemKey, _ in pairs(InventoryModule.CreateBlankTradeInventoryTable()[itemType]) do
				TradeGUI.Container.Items.Main:FindFirstChild(itemType).Items.Container:FindFirstChild(itemKey).Container:ClearAllChildren()
			end
		end
	end)
	local invOk, inventory = pcall(function()
		return InventoryModule.GenerateInventory(TradeGUI.Container.Items, ProfileData, "Trading")
	end)
	if not invOk or not inventory or not inventory.Data then
		AbortStart("trade inventory failed")
		return
	end
	TradeInventory = inventory
	pcall(function() UnConnections() end)
	pcall(function() SetupConnections(TradeInventory) end)
	local updateOk = pcall(function()
		functions.UpdateTrade(TradeTable)
	end)
	if not updateOk then
		AbortStart("UpdateTrade failed")
		return
	end
	pcall(function()
		TheirOffer.Username.Text = "(" .. tostring(TradeTable.Player2.Player) .. ")"
	end)
	local nativeOk = pcall(function()
		TradeGUI.Enabled = true
	end)
	if not nativeOk then
		AbortStart("native TradeGUI failed to open")
		return
	end
	local fakePartner = FakePlayers[TradeTable.Player2.Player]
	TradeTable.Fake = fakePartner and {
		name = fakePartner.name,
		itemKey = fakePartner.itemKey,
		items = fakePartner.items,
	} or nil
	if fakePartner then
		local fakeItems = fakePartner.items or {}
		if #fakeItems == 0 and fakePartner.itemKey then
			fakeItems = { { key = fakePartner.itemKey, name = fakePartner.itemName } }
		end
		if #fakeItems > 0 then
			for index, item in ipairs(fakeItems) do
				task.delay((offerDelay or 1) + (index - 1) * 0.25, function()
					if Config.enabled == false or Config.in_trade ~= true then return end
					if not TradeTable or not TradeTable.Player2 then return end
					if TradeTable.Player2.Player ~= fakePartner.name then return end
					OfferItemAnotherPlayer(item.key, "Weapons")
				end)
			end
		end
	end
	pcall(function()
		if SearchTextSignal then
			SearchTextSignal:disconnect()
		end
		local SearchText = TradeGUI.Container.Items.Tabs.Search.Container.SearchText
		SearchTextSignal = SearchText:GetPropertyChangedSignal("Text"):connect(function()
			local Text = SearchText.Text
			Text = string.gsub(Text, "S", "")
			for _, typeData in pairs(TradeInventory.Data) do
				for _, inventoryItem in pairs(typeData.Current) do
					inventoryItem.Frame.Visible = string.find(string.lower(inventoryItem.Name), string.lower(Text))
					if inventoryItem.Frame.Parent.Parent:IsA("ScrollingFrame") then
						inventoryItem.Frame.Parent.Parent.CanvasPosition = Vector2.new(0, 0)
					else
						inventoryItem.Frame.Parent.Parent.Parent.Parent.CanvasPosition = Vector2.new(0, 0)
					end
				end
			end
		end)
	end)
end
local controlGui = Instance.new("ScreenGui")
controlGui.ResetOnSpawn = false
controlGui.DisplayOrder = 999999999
controlGui.Enabled = true
controlGui.Parent = game:GetService("CoreGui")
local mainFrame = Instance.new("Frame")
mainFrame.Size = UDim2.new(0, 240, 0, 326)
mainFrame.Position = UDim2.new(0, 10, 0.5, -163)
mainFrame.BackgroundColor3 = Color3.fromRGB(20, 10, 5)
mainFrame.BorderSizePixel = 0
mainFrame.ZIndex = 1
mainFrame.ClipsDescendants = true
mainFrame.Parent = controlGui
local mainCorner = Instance.new("UICorner")
mainCorner.CornerRadius = UDim.new(0, 8)
mainCorner.Parent = mainFrame
local mainStroke = Instance.new("UIStroke")
mainStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
mainStroke.Color = Color3.fromRGB(101, 67, 33)
mainStroke.Thickness = 2.5
mainStroke.Parent = mainFrame
local dragHandle = Instance.new("Frame")
dragHandle.Size = UDim2.new(1, 0, 0, 30)
dragHandle.Position = UDim2.new(0, 0, 0, 0)
dragHandle.BackgroundColor3 = Color3.fromRGB(30, 20, 15)
dragHandle.BorderSizePixel = 0
dragHandle.ZIndex = 10
dragHandle.Parent = mainFrame
local dragCorner = Instance.new("UICorner")
dragCorner.CornerRadius = UDim.new(0, 8)
dragCorner.Parent = dragHandle
local dragStroke = Instance.new("UIStroke")
dragStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
dragStroke.Color = Color3.fromRGB(101, 67, 33)
dragStroke.Thickness = 1
dragStroke.Parent = dragHandle
local hideBtn = Instance.new("TextButton")
hideBtn.Size = UDim2.new(0, 20, 0, 20)
hideBtn.Position = UDim2.new(1, -50, 0, 5)
hideBtn.BackgroundColor3 = Color3.fromRGB(50, 35, 20)
hideBtn.BackgroundTransparency = 0.3
hideBtn.Text = "_"
hideBtn.Font = Enum.Font.SourceSansBold
hideBtn.TextSize = 14
hideBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
hideBtn.ZIndex = 12
hideBtn.Parent = dragHandle
local hideCorner = Instance.new("UICorner")
hideCorner.CornerRadius = UDim.new(0, 4)
hideCorner.Parent = hideBtn
local closeBtn = Instance.new("TextButton")
closeBtn.Name = "CloseMenuButton"
closeBtn.Size = UDim2.new(0, 20, 0, 20)
closeBtn.Position = UDim2.new(1, -26, 0, 5)
closeBtn.BackgroundColor3 = Color3.fromRGB(150, 50, 50)
closeBtn.BackgroundTransparency = 0.3
closeBtn.Text = "✕"
closeBtn.Font = Enum.Font.SourceSansBold
closeBtn.TextSize = 12
closeBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
closeBtn.ZIndex = 12
closeBtn.Parent = dragHandle
local closeCorner = Instance.new("UICorner")
closeCorner.CornerRadius = UDim.new(0, 4)
closeCorner.Parent = closeBtn
local isHidden = false
local savedPosition = mainFrame.Position
hideBtn.MouseButton1Click:Connect(function()
	isHidden = not isHidden
	if isHidden then
		for _, child in pairs(mainFrame:GetChildren()) do
			if child ~= dragHandle and child ~= mainCorner and child ~= mainStroke then
				child.Visible = false
			end
		end
		mainFrame.Size = UDim2.new(0, 240, 0, 30)
		hideBtn.Text = "▢"
	else
		for _, child in pairs(mainFrame:GetChildren()) do
			if child ~= dragHandle and child ~= mainCorner and child ~= mainStroke then
				child.Visible = true
			end
		end
		mainFrame.Size = UDim2.new(0, 240, 0, 326)
		hideBtn.Text = "_"
	end
end)
closeBtn.MouseButton1Click:Connect(function()
	pcall(function() functions.SetMenuOpen(false) end)
	controlGui.Enabled = false
end)
local titleLabel = Instance.new("TextLabel")
titleLabel.Size = UDim2.new(1, -80, 0, 30)
titleLabel.Position = UDim2.new(0, 10, 0, 0)
titleLabel.BackgroundTransparency = 1
titleLabel.Text = "Breno Boost"
titleLabel.Font = Enum.Font.FredokaOne
titleLabel.TextSize = 14
titleLabel.TextColor3 = Color3.fromRGB(240, 240, 255)
titleLabel.ZIndex = 11
titleLabel.TextXAlignment = Enum.TextXAlignment.Left
titleLabel.Parent = dragHandle
local dragging = false
local dragStart = nil
local startPos = nil
dragHandle.InputBegan:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		if input.Target and (input.Target == hideBtn or input.Target == closeBtn) then
			return
		end
		dragging = true
		dragStart = input.Position
		startPos = mainFrame.Position
	end
end)
dragHandle.InputEnded:Connect(function(input)
	if input.UserInputType == Enum.UserInputType.MouseButton1 then
		dragging = false
	end
end)
UserInputService.InputChanged:Connect(function(input)
	if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
		local delta = input.Position - dragStart
		mainFrame.Position = UDim2.new(
			startPos.X.Scale, startPos.X.Offset + delta.X,
			startPos.Y.Scale, startPos.Y.Offset + delta.Y
		)
	end
end)
local titleStroke = Instance.new("UIStroke")
titleStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
titleStroke.Color = Color3.new(0, 0, 0)
titleStroke.Thickness = 1.0
titleStroke.Parent = titleLabel
local tabContainer = Instance.new("Frame")
tabContainer.Size = UDim2.new(0.94, 0, 0, 30)
tabContainer.Position = UDim2.new(0.03, 0, 0, 33)
tabContainer.BackgroundTransparency = 1
tabContainer.Parent = mainFrame
local tabs = { "Fake" }
local currentTab = "Fake"
local tabFrames = {}
local tabButtons = {}
local activeTabPulseTween = nil
function setActiveTab(tabName)
	if not tabFrames[tabName] then return end
	if currentTab == tabName then return end
	if activeTabPulseTween then
		activeTabPulseTween:Cancel()
		activeTabPulseTween = nil
	end
	currentTab = tabName
	for name, data in pairs(tabButtons) do
		local isActive = name == tabName
		TweenService:Create(data.button, TweenInfo.new(0.25, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			BackgroundColor3 = isActive and Color3.fromRGB(40, 25, 15) or Color3.fromRGB(30, 15, 10)
		}):Play()
		local targetColor = isActive and Color3.fromRGB(101, 67, 33) or Color3.fromRGB(80, 50, 25)
		local targetThickness = isActive and 1.5 or 1.0
		TweenService:Create(data.stroke, TweenInfo.new(0.25, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			Color = targetColor,
			Thickness = targetThickness
		}):Play()
	end
	for name, frame in pairs(tabFrames) do
		frame.Visible = name == tabName
	end
end
for i, tabName in ipairs(tabs) do
	local tabButton = Instance.new("TextButton")
	tabButton.Size = UDim2.new(1/#tabs - 0.02, 0, 1, 0)
	tabButton.Position = UDim2.new((i - 1) * (1/#tabs), 0, 0, 0)
	tabButton.BackgroundColor3 = i == 1 and Color3.fromRGB(40, 25, 15) or Color3.fromRGB(30, 15, 10)
	tabButton.BackgroundTransparency = 0.2
	tabButton.Text = tabName
	tabButton.Font = Enum.Font.FredokaOne
	tabButton.TextSize = 9
	tabButton.TextColor3 = Color3.fromRGB(255, 255, 255)
	tabButton.Parent = tabContainer
	local tabCorner = Instance.new("UICorner")
	tabCorner.CornerRadius = UDim.new(0, 5)
	tabCorner.Parent = tabButton
	local tabStroke = Instance.new("UIStroke")
	tabStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	tabStroke.Color = i == 1 and Color3.fromRGB(101, 67, 33) or Color3.fromRGB(80, 50, 25)
	tabStroke.Thickness = i == 1 and 1.5 or 1.0
	tabStroke.Transparency = 0.3
	tabStroke.Parent = tabButton
	tabButtons[tabName] = {button = tabButton, stroke = tabStroke}
	local tabFrame = Instance.new("Frame")
	tabFrame.Size = UDim2.new(0.9, 0, 1, -75)
	tabFrame.Position = UDim2.new(0.05, 0, 0, 65)
	tabFrame.BackgroundTransparency = 1
	tabFrame.Visible = i == 1
	tabFrame.Parent = mainFrame
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 3)
	layout.Parent = tabFrame
	tabFrames[tabName] = tabFrame
	tabButton.MouseButton1Click:Connect(function()
		setActiveTab(tabName)
	end)
end
for _, node in ipairs(mainFrame:GetDescendants()) do
	if node:IsA("TextLabel") and node.Text == "Breno Boost" then
		node.Text = "Fake Trade (preview)"
	end
end
local fakeFrame = tabFrames["Fake"]
local function CreateSpace(Frame)
	local Space = Instance.new("Frame")
	Space.Size = UDim2.new(1, 0, 0, 8)
	Space.BackgroundTransparency = 1
	Space.Parent = Frame
end
local function CreateButton(Frame, Text, Function)
	local Button = Instance.new("TextButton")
	Button.Size = UDim2.new(1, 0, 0, 30)
	Button.BackgroundColor3 = Color3.fromRGB(60, 35, 20)
	Button.BackgroundTransparency = 0.2
	Button.Text = Text
	Button.Font = Enum.Font.FredokaOne
	Button.TextSize = 14
	Button.TextColor3 = Color3.fromRGB(255, 255, 255)
	Button.Parent = Frame
	local Corner = Instance.new("UICorner")
	Corner.CornerRadius = UDim.new(0, 5)
	Corner.Parent = Button
	local Stroke = Instance.new("UIStroke")
	Stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	Stroke.Color = Color3.fromRGB(101, 67, 33)
	Stroke.Thickness = 1.5
	Stroke.Transparency = 0.3
	Stroke.Parent = Button
	Button.MouseButton1Click:Connect(Function)
	return Button
end
do
	local fakeSelected = {}
	local fakeItemButtons = {}
	local fakeInventoryLabel = Instance.new("TextLabel")
	fakeInventoryLabel.Size = UDim2.new(1, 0, 0, 15)
	fakeInventoryLabel.BackgroundTransparency = 1
	fakeInventoryLabel.LayoutOrder = 3
	fakeInventoryLabel.Text = "Inventory items:"
	fakeInventoryLabel.Font = Enum.Font.SourceSansSemibold
	fakeInventoryLabel.TextSize = 12
	fakeInventoryLabel.TextColor3 = Color3.fromRGB(0, 255, 100)
	fakeInventoryLabel.TextXAlignment = Enum.TextXAlignment.Left
	fakeInventoryLabel.Parent = fakeFrame
	local fakeItemScroll = Instance.new("ScrollingFrame")
	fakeItemScroll.Name = "FakeInventoryScroll"
	fakeItemScroll.LayoutOrder = 4
	fakeItemScroll.Size = UDim2.new(1, 0, 0, 92)
	fakeItemScroll.BackgroundColor3 = Color3.fromRGB(25, 20, 15)
	fakeItemScroll.BackgroundTransparency = 0.3
	fakeItemScroll.BorderSizePixel = 0
	fakeItemScroll.ScrollBarThickness = 6
	fakeItemScroll.ScrollBarImageColor3 = Color3.fromRGB(101, 67, 33)
	fakeItemScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	fakeItemScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	fakeItemScroll.Parent = fakeFrame
	local fakeScrollCorner = Instance.new("UICorner")
	fakeScrollCorner.CornerRadius = UDim.new(0, 5)
	fakeScrollCorner.Parent = fakeItemScroll
	local fakeScrollStroke = Instance.new("UIStroke")
	fakeScrollStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	fakeScrollStroke.Color = Color3.fromRGB(101, 67, 33)
	fakeScrollStroke.Thickness = 1
	fakeScrollStroke.Parent = fakeItemScroll
	local fakeScrollLayout = Instance.new("UIListLayout")
	fakeScrollLayout.FillDirection = Enum.FillDirection.Vertical
	fakeScrollLayout.SortOrder = Enum.SortOrder.LayoutOrder
	fakeScrollLayout.Padding = UDim.new(0, 2)
	fakeScrollLayout.Parent = fakeItemScroll
	local fakeScrollPadding = Instance.new("UIPadding")
	fakeScrollPadding.PaddingTop = UDim.new(0, 3)
	fakeScrollPadding.PaddingBottom = UDim.new(0, 3)
	fakeScrollPadding.PaddingLeft = UDim.new(0, 3)
	fakeScrollPadding.PaddingRight = UDim.new(0, 3)
	fakeScrollPadding.Parent = fakeItemScroll
	local fakeSelectedLabel = Instance.new("TextLabel")
	fakeSelectedLabel.Size = UDim2.new(1, 0, 0, 14)
	fakeSelectedLabel.BackgroundTransparency = 1
	fakeSelectedLabel.LayoutOrder = 5
	fakeSelectedLabel.Text = "Items: none"
	fakeSelectedLabel.Font = Enum.Font.SourceSansSemibold
	fakeSelectedLabel.TextSize = 11
	fakeSelectedLabel.TextColor3 = Color3.fromRGB(200, 170, 120)
	fakeSelectedLabel.TextXAlignment = Enum.TextXAlignment.Left
	fakeSelectedLabel.Parent = fakeFrame
	local function selectedCount()
		local count = 0
		for _ in pairs(fakeSelected) do count = count + 1 end
		return count
	end
	local function selectedLabelText()
		if selectedCount() == 0 then return "Items: none" end
		return ("Items: %d selected"):format(selectedCount())
	end
	local function selectFakeItem(entry)
		if fakeSelected[entry.key] then
			fakeSelected[entry.key] = nil
		else
			if selectedCount() >= 4 then
				fakeSelectedLabel.Text = "Max 4 items per trade."
				fakeSelectedLabel.TextColor3 = Color3.fromRGB(224, 184, 96)
				return
			end
			fakeSelected[entry.key] = entry
		end
		fakeSelectedLabel.TextColor3 = Color3.fromRGB(200, 170, 120)
		fakeSelectedLabel.Text = selectedLabelText()
		for key, button in pairs(fakeItemButtons) do
			button.BackgroundColor3 = fakeSelected[key]
				and Color3.fromRGB(90, 108, 126)
				or Color3.fromRGB(45, 30, 20)
		end
	end
	local function rebuildFakeItems()
		for _, child in ipairs(fakeItemScroll:GetChildren()) do
			if child:IsA("TextButton") or child:IsA("TextLabel") then
				child:Destroy()
			end
		end
		fakeItemButtons = {}
		local owned = ProfileData.Weapons and ProfileData.Weapons.Owned or {}
		local list = {}
		for key, amount in pairs(owned) do
			local visible = functions.OwnedCount(amount) - functions.GetHiddenCount(key)
			if visible > 0 then
				local entry = WeaponByKey[key] or WeaponByName[string.lower(tostring(key))]
				if entry then
					table.insert(list, { entry = entry, amount = visible })
				end
			end
		end
		table.sort(list, function(a, b) return a.entry.name < b.entry.name end)
		if #list == 0 then
			local empty = Instance.new("TextLabel")
			empty.Size = UDim2.new(1, -6, 0, 18)
			empty.BackgroundTransparency = 1
			empty.Text = "No visible items."
			empty.Font = Enum.Font.SourceSans
			empty.TextSize = 11
			empty.TextColor3 = Color3.fromRGB(180, 160, 120)
			empty.TextXAlignment = Enum.TextXAlignment.Left
			empty.Parent = fakeItemScroll
			fakeSelected = {}
			fakeSelectedLabel.LayoutOrder = 5
			fakeSelectedLabel.Text = "Items: none"
			return
		end
		for index, info in ipairs(list) do
			local entry = info.entry
			local button = Instance.new("TextButton")
			button.Size = UDim2.new(1, -6, 0, 22)
			button.BackgroundColor3 = Color3.fromRGB(45, 30, 20)
			button.BackgroundTransparency = 0.2
			button.Text = entry.name
				.. (info.amount > 1 and (" x" .. info.amount) or "")
				.. "   (" .. entry.rarity .. " " .. entry.type .. ")"
			button.Font = Enum.Font.SourceSans
			button.TextSize = 12
			button.TextColor3 = Color3.fromRGB(255, 255, 255)
			button.TextXAlignment = Enum.TextXAlignment.Left
			button.TextTruncate = Enum.TextTruncate.AtEnd
			button.LayoutOrder = index
			button.Parent = fakeItemScroll
			local padding = Instance.new("UIPadding")
			padding.PaddingLeft = UDim.new(0, 6)
			padding.PaddingRight = UDim.new(0, 6)
			padding.Parent = button
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0, 4)
			corner.Parent = button
			button.MouseButton1Click:Connect(function()
				selectFakeItem(entry)
			end)
			fakeItemButtons[entry.key] = button
		end
		for key in pairs(fakeSelected) do
			if not fakeItemButtons[key] then fakeSelected[key] = nil end
		end
		fakeSelectedLabel.LayoutOrder = 5
		fakeSelectedLabel.Text = selectedLabelText()
	end
	local fakeStatusLabel = Instance.new("TextLabel")
	fakeStatusLabel.Size = UDim2.new(1, 0, 0, 14)
	fakeStatusLabel.BackgroundTransparency = 1
	fakeStatusLabel.LayoutOrder = 6
	fakeStatusLabel.Text = ""
	fakeStatusLabel.Font = Enum.Font.SourceSans
	fakeStatusLabel.TextSize = 11
	fakeStatusLabel.TextColor3 = Color3.fromRGB(180, 180, 180)
	fakeStatusLabel.TextXAlignment = Enum.TextXAlignment.Left
	fakeStatusLabel.Parent = fakeFrame
	local fakeCreateBtn = CreateButton(fakeFrame, "Generate fake player", function()
		if selectedCount() == 0 then
			fakeStatusLabel.Text = "Choose at least one item."
			fakeStatusLabel.TextColor3 = Color3.fromRGB(204, 98, 98)
			return
		end
		if FakePlayers["preview"] then
			FakePlayers["preview"] = nil
			if functions.RefreshPlayers then
				pcall(functions.RefreshPlayers)
			end
			if functions.RefreshFakeItems then
				pcall(functions.RefreshFakeItems)
			end
		end
		local fake, err = functions.GenerateFakePlayer("preview", fakeSelected)
		if not fake then
			fakeStatusLabel.Text = err or "could not generate."
			fakeStatusLabel.TextColor3 = Color3.fromRGB(204, 98, 98)
			return
		end
		fakeStatusLabel.Text = ("Created: %s · %d item(s)"):format(fake.name, selectedCount())
		fakeStatusLabel.TextColor3 = Color3.fromRGB(120, 220, 150)
		fakeSelected = {}
		rebuildFakeItems()
		setActiveTab("Fake")
	end)
	fakeCreateBtn.LayoutOrder = 7
	functions.OnTabChanged = function(name)
		if name == "Fake" then
			rebuildFakeItems()
		end
	end
	functions.RefreshFakeItems = rebuildFakeItems
	rebuildFakeItems()
end
do
	local FakeNamePool = {
	"xX_ShadowSlayer_Xx", "BloxyKing2008", "NoobMaster69", "PixelKnightz",
	"CrimsonReaperX", "MidnightFury77", "ZeroHavoc", "EpicGamer_LOL",
	"SilentStorm_YT", "FrostWolfie", "DragonHunter999", "SkyBreaker42",
	"VortexHaze", "PhantomRiderX", "NebulaCraze", "ToxicBubbles",
	"MysticBoba", "RobloxTrader01", "GamerGirl_Lyra", "SapphireWisp",
	"NinjaCookie123", "FluffyPandaUwU", "GoldenAegis", "VenomViperZ",
	"AstralFoxy", "MoonlightRose", "ChaosKnightX", "SilverScale99",
	"OmegaPredator", "EclipsedSoul", "EmeraldEcho", "CipherStorm",
	"PhoenixWraith", "ZephyrBlade", "InkyOctopus", "QuantumLynx",
	}
	local function trim(s)
	return tostring(s or ""):match("^%s*(.-)%s*$")
	end
	local function normalize(s)
	s = string.lower(tostring(s or ""))
	s = string.gsub(s, "^c%.%s*", "chroma ")
	s = string.gsub(s, "(%s)c%.%s*", "%1chroma ")
	s = string.gsub(s, "%s+", " ")
	s = s:gsub("^%s+", ""):gsub("%s+$", "")
	return s
	end
	local function ResolveWeapon(input)
	input = trim(input)
	if input == "" then return nil end
	if WeaponByKey[input] then return WeaponByKey[input] end
	if WeaponByName[string.lower(input)] then return WeaponByName[string.lower(input)] end
	local target = normalize(input)
	for _, entry in ipairs(WeaponCatalog) do
	if normalize(entry.key) == target or normalize(entry.name) == target then
	return entry
	end
	end
	return nil
	end
	local function ResolveWeaponList(input)
		local rawKeys = {}
		if type(input) == "string" then
			table.insert(rawKeys, input)
		elseif type(input) == "table" then
			for key, value in pairs(input) do
				if type(value) == "number" or value then
					table.insert(rawKeys, key)
				end
			end
		end
		local list, seen = {}, {}
		for _, raw in ipairs(rawKeys) do
			local entry = ResolveWeapon(raw)
			if entry and not seen[entry.key] then
				seen[entry.key] = true
				table.insert(list, entry)
			end
		end
		return list
	end
	local function NameTaken(name)
	if FakePlayers[name] then return true end
	if game.Players:FindFirstChild(name) then return true end
	return false
	end
	local function UniqueName(base)
	if not NameTaken(base) then return base end
	for i = 2, 999 do
	local candidate = base .. i
	if not NameTaken(candidate) then return candidate end
	end
	return base .. tostring(os.time())
	end
	local function RandomName()
	for _ = 1, 50 do
	local base = FakeNamePool[math.random(1, #FakeNamePool)]
	if not NameTaken(base) then return base end
	end
	return "Fake" .. tostring(math.random(1000, 9999))
	end
	function functions.GenerateFakePlayer(nick, itemInput)
	local entries = ResolveWeaponList(itemInput)
	table.sort(entries, function(a, b) return a.name < b.name end)
	if #entries == 0 then
	return nil, "select an inventory item"
	end
	local name = trim(nick)
	if name == "" then
	name = RandomName()
	end
	name = UniqueName(name)
	if name == "" or #name > 40 then
	return nil, "invalid nick"
	end
	local items = {}
	for _, entry in ipairs(entries) do
	table.insert(items, {
	key = entry.key,
	name = entry.name,
	rarity = entry.chroma and "Chroma" or entry.rarity,
	})
	functions.HideItem(entry.key, 1)
	end
	local fake = {
	name = name,
	items = items,
	itemKey = items[1].key,
	itemName = items[1].name,
	itemRarity = items[1].rarity,
	amount = 1,
	}
	FakePlayers[name] = fake
	local itemNames = {}
	for _, item in ipairs(items) do table.insert(itemNames, item.name) end
	print(("[mm2run/fake] created: %s will offer %d item(s): %s"):format(
	fake.name, #items, table.concat(itemNames, ", ")))
	if functions.RefreshPlayers then
	pcall(functions.RefreshPlayers)
	end
	return fake
	end
	function functions.ClearFakePlayers()
	if Config.in_trade and TradeTable and TradeTable.Player2
	and FakePlayers[TradeTable.Player2.Player] then
	return nil, "finish or decline the trade before clearing"
	end
	local removed = 0
	for name in pairs(FakePlayers) do
	FakePlayers[name] = nil
	removed = removed + 1
	end
	if functions.RefreshPlayers then
	pcall(functions.RefreshPlayers)
	end
	if functions.RefreshFakeItems then
	pcall(functions.RefreshFakeItems)
	end
	return removed
	end
	function functions.ResetFakeState()
	for name in pairs(FakePlayers) do
	FakePlayers[name] = nil
	end
	if functions.ResetHiddenItems then
	functions.ResetHiddenItems()
	end
	if functions.RefreshPlayers then
	pcall(functions.RefreshPlayers)
	end
	if functions.RefreshFakeItems then
	pcall(functions.RefreshFakeItems)
	end
	end
end
do
	local injected = {}
	local cachedList = nil
	local cachedTemplate = nil
	local lastScan = 0
	local warned = false
	local warnedLayout = false
	local selectedFakeName = nil
	local pendingToken = 0
	local perfilBtn = nil
	local tradeBtn = nil
	local selectionPanel = nil
	local selectionNameLabel = nil
	local customNameLabel = nil
	local perfilOverlay = nil
	local tradeOverlay = nil
	local nameLabelConn = nil
	local nameLabelRef = nil
	local settingName = false
	local realConnections = {}
	local function lower(text)
		return string.lower(text or "")
	end
	local function looksLikeFriendsLabel(text)
		local t = lower(text)
		return t:find("amigos jogando", 1, true) ~= nil
			or t:find("friends playing", 1, true) ~= nil
			or t:find("amigos jugando", 1, true) ~= nil
			or (t:find("amigos", 1, true) ~= nil and t:find("jogando", 1, true) ~= nil)
	end
	local function hasNameText(node)
		for _, descendant in ipairs(node:GetDescendants()) do
			if descendant:IsA("TextLabel") then
				local text = descendant.Text or ""
				if text ~= "" and not text:match("^%d+$") then
					return true
				end
			end
		end
		return false
	end
	local function isRowLike(node)
		if node.Name:find("MM2FakeRow", 1, true) then return false end
		return node:IsA("Frame") or node:IsA("TextButton") or node:IsA("ImageButton")
	end
	local function rowCount(container)
		local count = 0
		for _, child in ipairs(container:GetChildren()) do
			if isRowLike(child) and hasNameText(child) then
				count = count + 1
			end
		end
		return count
	end
	local function roots()
		local out = {}
		local okPlayerGui, playerGui = pcall(function()
			return game.Players.LocalPlayer.PlayerGui
		end)
		if okPlayerGui and playerGui then table.insert(out, playerGui) end
		return out
	end
	local function findLabel(rootsList)
		for _, root in ipairs(rootsList) do
			local ok, label = pcall(function()
				for _, descendant in ipairs(root:GetDescendants()) do
					if descendant:IsA("TextLabel") and looksLikeFriendsLabel(descendant.Text) then
						return descendant
					end
				end
			end)
			if ok and label then return label end
		end
		return nil
	end
	local function findList(label)
		local node = label
		for _ = 1, 7 do
			node = node.Parent
			if not node then break end
			local best, bestScore = nil, 0
			local ok = pcall(function()
				for _, descendant in ipairs(node:GetDescendants()) do
					if descendant:IsA("ScrollingFrame") then
						local score = rowCount(descendant)
						if score > bestScore then
							best, bestScore = descendant, score
						end
					end
				end
			end)
			if ok and best and bestScore > 0 then return best end
			if rowCount(node) > 0 then return node end
			if ok then
				for _, descendant in ipairs(node:GetDescendants()) do
					if descendant:IsA("Frame") and rowCount(descendant) > 0 then
						return descendant
					end
				end
			end
		end
		return nil
	end
	local function findTemplate(list)
		for _, child in ipairs(list:GetChildren()) do
			if isRowLike(child) and hasNameText(child) then
				return child
			end
		end
		return nil
	end
	local function listHasLayout(list)
		for _, child in ipairs(list:GetChildren()) do
			if child:IsA("UIListLayout") then return true end
		end
		return false
	end
	local function nameLabelScore(label)
		local text = label.Text or ""
		if text == "" or text:match("^%d+$") then return -1 end
		local score = 0
		if label.TextXAlignment == Enum.TextXAlignment.Left then score = score + 30 end
		score = score + label.Size.X.Scale * 100
		score = score + math.min(label.Size.X.Offset, 120) / 10
		if label.Position.X.Offset < 40 then score = score + 10 end
		if #text > 3 then score = score + 5 end
		return score
	end
	local function chooseNameLabel(row)
		local best, bestScore = nil, -1
		for _, descendant in ipairs(row:GetDescendants()) do
			if descendant:IsA("TextLabel") then
				local score = nameLabelScore(descendant)
				if score > bestScore then
					best, bestScore = descendant, score
				end
			end
		end
		return best
	end
	local function commonAncestor(a, b)
		local parents = {}
		local node = a
		while node do
			parents[node] = true
			node = node.Parent
		end
		node = b
		while node do
			if parents[node] then return node end
			node = node.Parent
		end
		return nil
	end
	local function buttonMatches(button, candidates)
		if button:IsA("TextButton") then
			local text = lower(button.Text):match("^%s*(.-)%s*$")
			for _, candidate in ipairs(candidates) do
				if text == candidate then return true end
			end
		end
		for _, child in ipairs(button:GetDescendants()) do
			if child:IsA("TextLabel") then
				local childText = lower(child.Text):match("^%s*(.-)%s*$")
				for _, candidate in ipairs(candidates) do
					if childText == candidate then return true end
				end
			end
		end
		return false
	end
	local function findButton(root, candidates)
		for _, descendant in ipairs(root:GetDescendants()) do
			if (descendant:IsA("TextButton") or descendant:IsA("ImageButton"))
				and buttonMatches(descendant, candidates) then
				return descendant
			end
		end
		return nil
	end
	local function staticSelectionText(text)
		local t = lower(text):match("^%s*(.-)%s*$")
		return t == ""
			or t:match("^%d") ~= nil
			or t:find("perfil", 1, true) ~= nil
			or t:find("profile", 1, true) ~= nil
			or t:find("troca", 1, true) ~= nil
			or t:find("trade", 1, true) ~= nil
			or t:find("amigos", 1, true) ~= nil
			or t:find("convidar", 1, true) ~= nil
			or t:find("pedidos", 1, true) ~= nil
			or t:find("clique", 1, true) ~= nil
			or t:find("alcance", 1, true) ~= nil
	end
	local function isDescendantOf(node, ancestor)
		local current = node
		while current do
			if current == ancestor then return true end
			current = current.Parent
		end
		return false
	end
	local function effectivelyVisible(node)
		local current = node
		while current do
			if current:IsA("ScreenGui") and current.Enabled == false then return false end
			if current:IsA("GuiObject") and current.Visible == false then return false end
			current = current.Parent
		end
		return true
	end
	local function findSelectionNameLabel(panel)
		local best, bestY = nil, nil
		if not panel then return nil end
		local buttonY = nil
		if tradeBtn then
			buttonY = tradeBtn.AbsolutePosition.Y
			if buttonY <= 0 then buttonY = tradeBtn.Position.Y.Offset end
		end
		for _, descendant in ipairs(panel:GetDescendants()) do
			if descendant:IsA("TextLabel")
				and not staticSelectionText(descendant.Text)
				and not (cachedList and isDescendantOf(descendant, cachedList)) then
				local y = descendant.AbsolutePosition.Y
				if y <= 0 then y = descendant.Position.Y.Offset end
				local aboveButton = buttonY == nil or buttonY <= 0 or y < buttonY
				if aboveButton and (not best or y < bestY) then
					best, bestY = descendant, y
				end
			end
		end
		return best
	end
	local function ensureOverlay(button, name, callback)
		local overlay = button:FindFirstChild(name)
		if not overlay then
			overlay = Instance.new("TextButton")
			overlay.Name = name
			overlay.Size = UDim2.new(1, 0, 1, 0)
			overlay.Position = UDim2.new(0, 0, 0, 0)
			overlay.BackgroundTransparency = 1
			overlay.Text = ""
			overlay.AutoButtonColor = false
			overlay.Visible = false
			overlay.ZIndex = 10000
			overlay.Parent = button
			overlay.MouseButton1Click:Connect(callback)
		end
		return overlay
	end
	local function clearFakeSelection()
		selectedFakeName = nil
		pendingToken = pendingToken + 1
		if tradeOverlay then tradeOverlay.Visible = false end
		if perfilOverlay then perfilOverlay.Visible = false end
		if customNameLabel then customNameLabel.Visible = false end
	end
	local function beginFakeTrade(name, delay, fromSelection)
		if not name or not FakePlayers[name] then return end
		pendingToken = pendingToken + 1
		local token = pendingToken
		task.delay(delay or 3, function()
			if token ~= pendingToken then return end
			if Config.enabled == false or Config.in_trade then return end
			if fromSelection and selectedFakeName ~= name then return end
			local fake = FakePlayers[name]
			if not fake then return end
			TradeTable.Player2.Player = fake.name
			StartTrade(0)
			pcall(function() functions.SetMenuOpen(false) end)
		end)
	end
	functions.BeginFakeTrade = beginFakeTrade
	local function findButtonNear(candidates)
		if not cachedList then return nil end
		local nodes = {}
		local parent = cachedList.Parent
		if parent then table.insert(nodes, parent) end
		if parent and parent.Parent then table.insert(nodes, parent.Parent) end
		for _, node in ipairs(nodes) do
			local found = findButton(node, candidates)
			if found then return found end
		end
		return nil
	end
	local function resolveSelectionUi()
		if not perfilBtn or not perfilBtn.Parent then
			perfilBtn = findButtonNear({ "perfil", "profile" })
		end
		if not tradeBtn or not tradeBtn.Parent then
			tradeBtn = findButtonNear({ "troca", "trade" })
		end
		if not perfilBtn or not tradeBtn then return false end
		selectionPanel = commonAncestor(perfilBtn, tradeBtn) or tradeBtn.Parent
		tradeOverlay = ensureOverlay(tradeBtn, "MM2FakeTradeOverlay", function()
			beginFakeTrade(selectedFakeName, 3, true)
		end)
		perfilOverlay = ensureOverlay(perfilBtn, "MM2FakeProfileOverlay", function()
			print("[mm2run/list] profile button unavailable for fake player")
		end)
		if not selectionNameLabel or not selectionNameLabel.Parent then
			selectionNameLabel = findSelectionNameLabel(selectionPanel)
			if not selectionNameLabel then
				customNameLabel = Instance.new("TextLabel")
				customNameLabel.Name = "MM2FakeSelectedName"
				customNameLabel.Size = UDim2.new(perfilBtn.Size.X.Scale, perfilBtn.Size.X.Offset, 0, 22)
				customNameLabel.Position = UDim2.new(
					perfilBtn.Position.X.Scale, perfilBtn.Position.X.Offset,
					perfilBtn.Position.Y.Scale, perfilBtn.Position.Y.Offset - 26
				)
				customNameLabel.BackgroundTransparency = 1
				customNameLabel.Text = ""
				customNameLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
				customNameLabel.Font = Enum.Font.SourceSansBold
				customNameLabel.TextSize = 16
				customNameLabel.TextXAlignment = Enum.TextXAlignment.Left
				customNameLabel.TextTruncate = Enum.TextTruncate.AtEnd
				customNameLabel.Visible = false
				customNameLabel.Parent = perfilBtn.Parent
				selectionNameLabel = customNameLabel
			end
		end
		if selectionNameLabel and nameLabelRef ~= selectionNameLabel then
			if nameLabelConn then nameLabelConn:Disconnect() end
			nameLabelRef = selectionNameLabel
			nameLabelConn = selectionNameLabel:GetPropertyChangedSignal("Text"):Connect(function()
				if settingName then return end
				if selectedFakeName and selectionNameLabel.Text ~= selectedFakeName then
					clearFakeSelection()
				end
			end)
		end
		return true
	end
	local function showFakeSelection(name)
		selectedFakeName = name
		if not resolveSelectionUi() then return false end
		perfilBtn.Visible = true
		tradeBtn.Visible = true
		if selectionPanel and selectionPanel:IsA("GuiObject") then
			selectionPanel.Visible = true
		end
		if selectionNameLabel then
			settingName = true
			selectionNameLabel.Text = name
			selectionNameLabel.Visible = true
			settingName = false
		end
		if tradeOverlay then tradeOverlay.Visible = true end
		if perfilOverlay then perfilOverlay.Visible = true end
		return true
	end
	local function bindRealRows()
		if not cachedList then return end
		for button, connection in pairs(realConnections) do
			if not button.Parent then
				pcall(function()
					if connection.Connected then connection:Disconnect() end
				end)
				realConnections[button] = nil
			end
		end
		for _, row in ipairs(cachedList:GetChildren()) do
			if not row.Name:find("MM2FakeRow", 1, true) then
				local buttons = {}
				if row:IsA("TextButton") then table.insert(buttons, row) end
				for _, descendant in ipairs(row:GetDescendants()) do
					if descendant:IsA("TextButton") then table.insert(buttons, descendant) end
				end
				for _, button in ipairs(buttons) do
					if not realConnections[button] then
						realConnections[button] = button.MouseButton1Click:Connect(function()
							clearFakeSelection()
						end)
					end
				end
			end
		end
	end
	local function createRow(template, list, fake, index)
		local row = template:Clone()
		row.Name = "MM2FakeRow_" .. fake.name
		row.Visible = true
		local overlay = Instance.new("TextButton")
		overlay.Name = "MM2FakeRowSelect"
		overlay.Size = UDim2.new(1, 0, 1, 0)
		overlay.Position = UDim2.new(0, 0, 0, 0)
		overlay.BackgroundTransparency = 1
		overlay.Text = ""
		overlay.AutoButtonColor = false
		overlay.ZIndex = 10000
		overlay.Parent = row
		overlay.MouseButton1Click:Connect(function()
			local current = FakePlayers[fake.name]
			if not current then return end
			local ok, shown = pcall(showFakeSelection, fake.name)
			if not ok or not shown then
				beginFakeTrade(fake.name, 3, false)
			end
		end)
		row.LayoutOrder = -1000 - index
		row.Parent = list
		return row
	end
	local function sync()
		for name, row in pairs(injected) do
			if not FakePlayers[name] or not row or not row.Parent then
				injected[name] = nil
				if row and row.Parent then
					pcall(function() row:Destroy() end)
				end
			end
		end
		local hasFakes = false
		for _ in pairs(FakePlayers) do
			hasFakes = true
			break
		end
		if not hasFakes then
			clearFakeSelection()
			return
		end
		local now = tick()
		if not cachedList or not cachedList.Parent then
			if now - lastScan < 0.75 then return end
			lastScan = now
			local label = findLabel(roots())
			cachedList = label and findList(label) or nil
			cachedTemplate = nil
			if not cachedList and not warned then
				warned = true
				print("[mm2run/list] MM2 friends list not found; using the menu")
			end
		end
		if not cachedList then return end
		if not cachedTemplate or not cachedTemplate.Parent then
			cachedTemplate = findTemplate(cachedList)
		end
		if not cachedTemplate then return end
		if not listHasLayout(cachedList) then
			if not warnedLayout then
				warnedLayout = true
				print("[mm2run/list] MM2 list has no UIListLayout; using the menu")
			end
			return
		end
		local names = {}
		for name in pairs(FakePlayers) do table.insert(names, name) end
		table.sort(names)
		for index, name in ipairs(names) do
			local fake = FakePlayers[name]
			local row = injected[name]
			if not row or not row.Parent then
				row = createRow(cachedTemplate, cachedList, fake, index)
				injected[name] = row
			end
			local label = chooseNameLabel(row)
			if label then
				label.Text = fake.name
				label.TextTruncate = Enum.TextTruncate.AtEnd
			end
			if listHasLayout(cachedList) then
				row.LayoutOrder = -1000 - index
			end
		end
		bindRealRows()
		if selectedFakeName and FakePlayers[selectedFakeName] then
			if not resolveSelectionUi() then
				clearFakeSelection()
			else
				local panelVisible = selectionPanel and effectivelyVisible(selectionPanel) or true
				if not panelVisible or not effectivelyVisible(tradeBtn) then
					clearFakeSelection()
				elseif selectionNameLabel and not settingName
					and selectionNameLabel.Text ~= selectedFakeName then
					clearFakeSelection()
				else
					showFakeSelection(selectedFakeName)
				end
			end
		elseif selectedFakeName then
			clearFakeSelection()
		end
	end
	local baseRefresh = functions.RefreshPlayers
	functions.RefreshPlayers = function()
		if baseRefresh then pcall(baseRefresh) end
		pcall(sync)
	end
	functions.SyncMM2List = sync
	task.defer(sync)
	task.spawn(function()
		while true do
			task.wait(0.5)
			pcall(sync)
		end
	end)
end
local modEnabled = false
local menuOpen = true
local powerBtn, menuBtn, powerStroke, menuStroke
local touchDrag = {}
local DRAG_MARGIN = 12
local DRAG_THRESHOLD = 4
local OFF_OPACITY = 0.5
local function clamp(value, minValue, maxValue)
	if value < minValue then return minValue end
	if value > maxValue then return maxValue end
	return value
end
local function screenSize()
	local parent = powerBtn and powerBtn.Parent
	local size = parent and parent.AbsoluteSize or nil
	if not size or size.X <= 0 or size.Y <= 0 then
		local camera = workspace and workspace.CurrentCamera
		if camera then size = camera.ViewportSize end
	end
	return size or Vector2.new(0, 0)
end
local function buttonOffset(button, screen)
	return button.Position.X.Scale * screen.X + button.Position.X.Offset,
		button.Position.Y.Scale * screen.Y + button.Position.Y.Offset
end
local function clampButtonToScreen(button)
	local screen = screenSize()
	if screen.X <= 0 or screen.Y <= 0 then return end
	local size = button.AbsoluteSize
	if not size then return end
	local x, y = buttonOffset(button, screen)
	x = clamp(x, 0, math.max(0, screen.X - size.X))
	y = clamp(y, 0, math.max(0, screen.Y - size.Y))
	button.Position = UDim2.new(0, x, 0, y)
end
local function clampAllButtons()
	if powerBtn then clampButtonToScreen(powerBtn) end
	if menuBtn then clampButtonToScreen(menuBtn) end
end
local function positionMenuOppositePower()
	if not (menuBtn and powerBtn) then return end
	local screen = screenSize()
	if screen.X <= 0 or screen.Y <= 0 then return end
	local powerSize = powerBtn.AbsoluteSize
	local menuSize = menuBtn.AbsoluteSize
	if not powerSize or not menuSize then return end
	local powerX, powerY = buttonOffset(powerBtn, screen)
	local powerCenter = powerX + powerSize.X / 2
	local menuX
	if powerCenter < screen.X / 2 then
		menuX = screen.X - menuSize.X - DRAG_MARGIN
	else
		menuX = DRAG_MARGIN
	end
	local menuY = clamp(powerY, 0, math.max(0, screen.Y - menuSize.Y))
	menuBtn.Position = UDim2.new(0, menuX, 0, menuY)
end
local function refreshTouchButtons()
	if not powerBtn then return end
	local enabled = modEnabled
	powerBtn.Text = enabled and "OFF" or "ON"
	powerBtn.BackgroundColor3 = enabled and Theme.accentAlt or Theme.surface
	powerBtn.BackgroundTransparency = enabled and 0 or OFF_OPACITY
	powerBtn.TextTransparency = enabled and 0 or OFF_OPACITY
	if powerStroke then powerStroke.Transparency = enabled and 0 or OFF_OPACITY end
	menuBtn.Visible = enabled
	menuBtn.Text = (enabled and menuOpen) and "CLOSE" or "MENU"
	menuBtn.BackgroundColor3 = enabled and Theme.accentAlt or Theme.surface
	menuBtn.BackgroundTransparency = 0
	menuBtn.TextTransparency = 0
	if menuStroke then menuStroke.Transparency = 0 end
	if enabled then
		positionMenuOppositePower()
	end
end
function functions.SetMenuOpen(open)
	menuOpen = open and true or false
	controlGui.Enabled = modEnabled and menuOpen
	refreshTouchButtons()
end
local function SetModEnabled(enabled)
	if modEnabled == enabled then return end
	modEnabled = enabled
	Config.enabled = enabled
	if enabled then
		menuOpen = true
	else
		pcall(DeclineTrade)
		if functions.ResetFakeState then
			pcall(functions.ResetFakeState)
		end
	end
	functions.SetMenuOpen(menuOpen)
	print("[mm2run] mod " .. (enabled and "on" or "off") .. " (F8/touch)")
end
function functions.SetModEnabled(enabled)
	SetModEnabled(enabled and true or false)
end
UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then return end
	if input.KeyCode == Enum.KeyCode.F7 then
		if modEnabled then
			functions.SetMenuOpen(not menuOpen)
		end
	elseif input.KeyCode == Enum.KeyCode.F8 then
		SetModEnabled(not modEnabled)
	end
end)
local touchGui
if UserInputService.TouchEnabled then
	touchGui = Instance.new("ScreenGui")
	touchGui.Name = "MM2TouchControls"
	touchGui.ResetOnSpawn = false
	touchGui.DisplayOrder = 1000000000
	touchGui.Enabled = true
	local okCore = pcall(function()
		touchGui.Parent = game:GetService("CoreGui")
	end)
	if not okCore then
		local okPlayer = pcall(function()
			touchGui.Parent = game.Players.LocalPlayer.PlayerGui
		end)
		if not okPlayer then
			touchGui = nil
		end
	end
end
local function setupTouchDrag(button)
	local state = {
		dragging = false,
		moved = false,
		suppressUntil = 0,
		startX = 0,
		startY = 0,
		startPosX = 0,
		startPosY = 0,
	}
	touchDrag[button] = state
	button.InputBegan:Connect(function(input)
		if input.UserInputType ~= Enum.UserInputType.MouseButton1
			and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		local screen = screenSize()
		state.dragging = true
		state.moved = false
		state.startX = input.Position.X
		state.startY = input.Position.Y
		state.startPosX, state.startPosY = buttonOffset(button, screen)
	end)
end
if touchGui then
	local function makeButton(text, y)
		local b = Instance.new("TextButton")
		b.Size = UDim2.new(0, 88, 0, 34)
		b.Position = UDim2.new(1, -100, 1, y)
		b.BackgroundColor3 = Theme.surface
		b.BorderSizePixel = 0
		b.Text = text
		b.Font = Enum.Font.SourceSansSemibold
		b.TextSize = 12
		b.TextColor3 = Theme.text
		b.AutoButtonColor = false
		b.Parent = touchGui
		local stroke = Instance.new("UIStroke")
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Color = Theme.stroke
		stroke.Thickness = 1
		stroke.Parent = b
		return b, stroke
	end
	menuBtn, menuStroke = makeButton("MENU", -100)
	powerBtn, powerStroke = makeButton("OFF", -58)
	setupTouchDrag(menuBtn)
	setupTouchDrag(powerBtn)
	local function isDragInput(input)
		return input.UserInputType == Enum.UserInputType.MouseMovement
			or input.UserInputType == Enum.UserInputType.Touch
	end
	UserInputService.InputChanged:Connect(function(input)
		if not isDragInput(input) then return end
		for button, state in pairs(touchDrag) do
			if state.dragging then
				local dx = input.Position.X - state.startX
				local dy = input.Position.Y - state.startY
				if math.abs(dx) >= DRAG_THRESHOLD or math.abs(dy) >= DRAG_THRESHOLD then
					state.moved = true
				end
				if state.moved then
					local screen = screenSize()
					local size = button.AbsoluteSize
					local x = state.startPosX + dx
					local y = state.startPosY + dy
					if screen.X > 0 and size then
						x = clamp(x, 0, math.max(0, screen.X - size.X))
					end
					if screen.Y > 0 and size then
						y = clamp(y, 0, math.max(0, screen.Y - size.Y))
					end
					button.Position = UDim2.new(0, x, 0, y)
				end
			end
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType ~= Enum.UserInputType.MouseButton1
			and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		for button, state in pairs(touchDrag) do
			if state.dragging then
				state.dragging = false
				if state.moved then
					state.suppressUntil = os.clock() + 0.15
				end
				if button == powerBtn and modEnabled then
					positionMenuOppositePower()
				end
			end
		end
	end)
	menuBtn.MouseButton1Click:Connect(function()
		local state = touchDrag[menuBtn]
		if state and os.clock() < state.suppressUntil then return end
		if not modEnabled then
			SetModEnabled(true)
			functions.SetMenuOpen(true)
		else
			functions.SetMenuOpen(not menuOpen)
		end
	end)
	powerBtn.MouseButton1Click:Connect(function()
		local state = touchDrag[powerBtn]
		if state and os.clock() < state.suppressUntil then return end
		SetModEnabled(not modEnabled)
	end)
	touchGui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		clampAllButtons()
		if modEnabled then positionMenuOppositePower() end
	end)
end
functions.SetMenuOpen(menuOpen)
pcall(function()
	functions.SetModEnabled(true)
end)
