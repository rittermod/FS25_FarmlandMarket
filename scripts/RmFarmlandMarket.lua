--[[
    RmFarmlandMarket.lua
    Main module for FarmlandMarket mod.
    Contains all mod logic, state, and game integration hooks.
]]

-- Module declaration
RmFarmlandMarket = {}
RmFarmlandMarket.modDirectory = g_currentModDirectory
RmFarmlandMarket.modName = g_currentModName

-- Module constants
RmFarmlandMarket.DEFAULT_PRICE_PER_HA = nil -- nil = use game default
RmFarmlandMarket.isColorBlindMode = false -- updated in onLoadMapFinished

-- Hotspot colors: boolean-keyed [false]=normal, [true]=colorBlind
RmFarmlandMarket.COLOR_FOR_SALE = {}
RmFarmlandMarket.COLOR_FOR_SALE[false] = {0.10, 0.22, 0.01, 1}           -- green
RmFarmlandMarket.COLOR_FOR_SALE[true]  = {0.0423, 0.2502, 0.8069, 1}     -- blue (CB)

RmFarmlandMarket.COLOR_NOT_FOR_SALE = {}
RmFarmlandMarket.COLOR_NOT_FOR_SALE[false] = {0.4, 0.05, 0.05, 1}        -- red
RmFarmlandMarket.COLOR_NOT_FOR_SALE[true]  = {0.9473, 0.5271, 0.0, 1}    -- orange (CB)

-- Will not sell: hotspot tint and legend swatch
RmFarmlandMarket.COLOR_WILL_NOT_SELL = {}
RmFarmlandMarket.COLOR_WILL_NOT_SELL[false] = {0.45, 0.15, 0.60, 1}      -- purple
RmFarmlandMarket.COLOR_WILL_NOT_SELL[true]  = {0.60, 0.60, 0.60, 1}      -- pale grey (CB)

-- Watchlist row text colors (used by RmWatchlistDialog.populateCellForItemInSection).
-- Sibling tables to the hotspot palette above; values tuned for body text on
-- the dark dialog background, not for the bright map markers.
RmFarmlandMarket.COLOR_WATCHLIST_LISTED_PRICE = {}
RmFarmlandMarket.COLOR_WATCHLIST_LISTED_PRICE[false] = {0.49, 0.93, 0.0, 1}   -- bright green
RmFarmlandMarket.COLOR_WATCHLIST_LISTED_PRICE[true]  = {0.40, 0.70, 1.00, 1}  -- light blue (CB)

RmFarmlandMarket.COLOR_WATCHLIST_NOT_FOR_SALE = {}
RmFarmlandMarket.COLOR_WATCHLIST_NOT_FOR_SALE[false] = {0.7, 0.7, 0.7, 1}     -- light grey
RmFarmlandMarket.COLOR_WATCHLIST_NOT_FOR_SALE[true]  = {0.95, 0.60, 0.20, 1}  -- light orange (CB)

-- Will not sell: watchlist row text
RmFarmlandMarket.COLOR_WATCHLIST_WILL_NOT_SELL = {}
RmFarmlandMarket.COLOR_WATCHLIST_WILL_NOT_SELL[false] = {0.50, 0.50, 0.50, 1}   -- mid grey
RmFarmlandMarket.COLOR_WATCHLIST_WILL_NOT_SELL[true]  = {0.85, 0.85, 0.85, 1}   -- pale grey (CB)

-- Overlay colors: boolean-keyed [false]=normal, [true]=colorBlind
RmFarmlandMarket.OVERLAY_COLOR_AVAILABLE_SELECTED = {}
RmFarmlandMarket.OVERLAY_COLOR_AVAILABLE_SELECTED[false] = {0.10, 0.22, 0.01}      -- green
RmFarmlandMarket.OVERLAY_COLOR_AVAILABLE_SELECTED[true]  = {0.0423, 0.2502, 0.8069} -- blue (CB)

RmFarmlandMarket.OVERLAY_COLOR_AVAILABLE = {}
RmFarmlandMarket.OVERLAY_COLOR_AVAILABLE[false] = {0.06, 0.13, 0.005}    -- dim green
RmFarmlandMarket.OVERLAY_COLOR_AVAILABLE[true]  = {0.03, 0.15, 0.49}     -- dim blue (CB)

RmFarmlandMarket.OVERLAY_COLOR_UNAVAILABLE_SELECTED = {}
RmFarmlandMarket.OVERLAY_COLOR_UNAVAILABLE_SELECTED[false] = {0.4, 0.05, 0.05}     -- red
RmFarmlandMarket.OVERLAY_COLOR_UNAVAILABLE_SELECTED[true]  = {0.9473, 0.5271, 0.0}  -- orange (CB)

RmFarmlandMarket.OVERLAY_COLOR_UNAVAILABLE = {}
RmFarmlandMarket.OVERLAY_COLOR_UNAVAILABLE[false] = {0.25, 0.04, 0.04}   -- dim red
RmFarmlandMarket.OVERLAY_COLOR_UNAVAILABLE[true]  = {0.58, 0.32, 0.0}    -- dim orange (CB)

-- Will not sell: area overlay of the selected farmland
RmFarmlandMarket.OVERLAY_COLOR_WILL_NOT_SELL_SELECTED = {}
RmFarmlandMarket.OVERLAY_COLOR_WILL_NOT_SELL_SELECTED[false] = {0.65, 0.30, 0.85}   -- light purple
RmFarmlandMarket.OVERLAY_COLOR_WILL_NOT_SELL_SELECTED[true]  = {0.90, 0.90, 0.90}   -- near white (CB)

-- Will not sell: area overlay of every other farmland
RmFarmlandMarket.OVERLAY_COLOR_WILL_NOT_SELL = {}
RmFarmlandMarket.OVERLAY_COLOR_WILL_NOT_SELL[false] = {0.45, 0.15, 0.60}   -- purple
RmFarmlandMarket.OVERLAY_COLOR_WILL_NOT_SELL[true]  = {0.65, 0.65, 0.65}   -- pale grey (CB)

-- Cached pricing details per farmland id (populated during updatePrice)
RmFarmlandMarket.priceData = {}

-- XML schema for savegame persistence (lazy-registered)
RmFarmlandMarket.xmlSchema = nil

-- Configure logging (per-mod instance with multiplayer context)
local Log = RmLogging.getLogger("FarmlandMarket")

-- ============================================================================
-- CORE FUNCTIONALITY: Crop Value Calculation
-- ============================================================================

--- Get peak seasonal price for a fill type across all 12 periods.
--- Falls back to current pricePerLiter if economy data unavailable.
---@param fillType table FillTypeDesc
---@return number peakPrice Peak price per liter
local function getPeakPrice(fillType)
    Log:trace(">>> getPeakPrice(fillType=%s)", fillType.name or "?")
    local economyManager = g_currentMission.economyManager
    if economyManager == nil then
        Log:trace("<<< getPeakPrice = %.4f (no economyManager, using base)", fillType.pricePerLiter)
        return fillType.pricePerLiter
    end

    local maxFactor = 0
    local bestPeriod = 0
    for period = 1, 12 do
        local factor = EconomyManager.getFillTypeSeasonalFactor(nil, fillType, period, 0)
        if factor ~= nil and factor > maxFactor then
            maxFactor = factor
            bestPeriod = period
        end
    end

    if maxFactor > 0 then
        local peakPrice = fillType.pricePerLiter * maxFactor
        Log:debug("PEAK_PRICE: %s base=%.4f factor=%.2f (period %d) peak=%.4f",
            fillType.name or "?", fillType.pricePerLiter, maxFactor, bestPeriod, peakPrice)
        Log:trace("<<< getPeakPrice = %.4f", peakPrice)
        return peakPrice
    end

    Log:trace("<<< getPeakPrice = %.4f (no seasonal data, using base)", fillType.pricePerLiter)
    return fillType.pricePerLiter
end

--- Calculates estimated crop value for a farmland based on current field state.
--- Uses peak seasonal price to reflect what a farmer would get selling at optimal time.
---@param farmland table The farmland object
---@return table details { cropValue, fruitName, growthRatio, ... }
local function calculateCropValue(farmland)
    Log:trace(">>> calculateCropValue(farmlandId=%d)", farmland.id)
    local details = { cropValue = 0 }

    local field = farmland:getField()
    if field == nil then
        Log:trace("<<< calculateCropValue = 0 (no field for farmland)")
        return details
    end
    details.hasField = true

    local fieldState = field:getFieldState()
    if fieldState == nil or not fieldState.isValid then
        Log:trace("<<< calculateCropValue = 0 (no valid fieldState)")
        return details
    end

    if fieldState.fruitTypeIndex == nil or fieldState.fruitTypeIndex == FruitType.UNKNOWN then
        Log:trace("<<< calculateCropValue = 0 (no fruit planted)")
        return details
    end

    local fruitDesc = g_fruitTypeManager:getFruitTypeByIndex(fieldState.fruitTypeIndex)
    if fruitDesc == nil then
        Log:trace("<<< calculateCropValue = 0 (unknown fruitTypeIndex=%d)", fieldState.fruitTypeIndex)
        return details
    end

    local fillType = g_fruitTypeManager:getFillTypeByFruitTypeIndex(fieldState.fruitTypeIndex)
    if fillType == nil then
        Log:trace("<<< calculateCropValue = 0 (no fillType for fruit=%s)", fruitDesc.name)
        return details
    end

    -- Growth progress ratio (0.0 to 1.0)
    local growthRatio = fieldState.growthState / fruitDesc.maxHarvestingGrowthState
    growthRatio = math.min(growthRatio, 1.0)

    -- Estimated harvest value using peak seasonal price
    local areaHa = field:getAreaHa()
    local areaSqm = areaHa * 10000
    local harvestMultiplier = fieldState:getHarvestScaleMultiplier()
    local harvestLiters = areaSqm * fruitDesc.literPerSqm * harvestMultiplier
    local peakPrice = getPeakPrice(fillType)
    local cropValue = harvestLiters * peakPrice * growthRatio

    details.cropValue = cropValue
    details.fruitName = fruitDesc.name
    details.growthState = fieldState.growthState
    details.maxGrowthState = fruitDesc.maxHarvestingGrowthState
    details.growthRatio = growthRatio
    details.areaHa = areaHa
    details.literPerSqm = fruitDesc.literPerSqm
    details.harvestMultiplier = harvestMultiplier
    details.harvestLiters = harvestLiters
    details.basePricePerLiter = fillType.pricePerLiter
    details.peakPrice = peakPrice

    Log:debug("CROP_VALUE: farmland=%d fruit=%s growth=%.0f%% area=%.1fha liters=%.0f peakPrice=%.2f value=%.0f",
        farmland.id, fruitDesc.name, growthRatio * 100, areaHa,
        harvestLiters, peakPrice, cropValue)
    Log:trace("<<< calculateCropValue = %.0f", cropValue)

    return details
end

-- ============================================================================
-- PRICE OVERRIDES
-- ============================================================================

--- Override Farmland.updatePrice to add crop value on top of base price
Farmland.updatePrice = Utils.overwrittenFunction(Farmland.updatePrice, function(self, superFunc)
    superFunc(self)
    local basePrice = self.price
    Log:trace(">>> updatePrice override (farmlandId=%d, basePrice=%.0f)", self.id, basePrice)
    local details = calculateCropValue(self)
    if details.cropValue > 0 then
        self.price = self.price + details.cropValue
        Log:trace("    price adjusted: %.0f + %.0f = %.0f", basePrice, details.cropValue, self.price)
    end
    RmFarmlandMarket.priceData[self.id] = {
        basePrice = basePrice,
        cropValue = details.cropValue,
        finalPrice = self.price,
        crop = details,
    }
    Log:trace("<<< updatePrice override (finalPrice=%.0f)", self.price)
end)

-- Override base price per hectare with custom price
FarmlandManager.getPricePerHa = Utils.overwrittenFunction(
    FarmlandManager.getPricePerHa,
    function(self, superFunc)
        local customPrice = RmFmSettings.getCustomPricePerHa()
        if customPrice > 0 then
            Log:trace(">>> getPricePerHa: custom=%d", customPrice)
            return customPrice
        end
        local basePrice = superFunc(self)
        Log:trace(">>> getPricePerHa: default=%d", basePrice)
        return basePrice
    end
)

-- ============================================================================
-- BUY FLOW VALIDATION HOOKS
-- ============================================================================

--- Why a Contractor farmer will not sell a farmland to a farm, or nil when no farmer refuses.
---@param farmlandId number Farmland ID
---@param farmId number|nil the asking farm; a sell (0), a spectator or nil is never refused for the farmer's score
---@return string|nil reason "farmer_yard" or "farmer_refused"; nil when no farmer refuses
---@return table|nil farmer "farmer_yard": { id, name }; "farmer_refused": { id, score, refusesBelow }
function RmFarmlandMarket.getFarmerRefusal(farmlandId, farmId)
    Log:trace(">>> getFarmerRefusal(%s, %s)", tostring(farmlandId), tostring(farmId))
    if RmFmAvailability.isFarmerYard(farmlandId) then
        local farmer = RmContractorBridge.getYardFarmer(farmlandId)
        Log:trace("<<< getFarmerRefusal = farmer_yard (farmer #%s)", tostring(farmer ~= nil and farmer.id or nil))
        return "farmer_yard", farmer
    end
    -- Only a buy by a real farm of unowned land; the range also rejects the reserved guided-tour and invalid ids
    local isBuy = g_farmlandManager:getFarmlandOwner(farmlandId) == FarmlandManager.NO_OWNER_FARM_ID
        and type(farmId) == "number" and farmId >= 1 and farmId <= FarmManager.MAX_NUM_FARMS
    if not isBuy then
        Log:trace("<<< getFarmerRefusal = nil (not a buy by a real farm of unowned land)")
        return nil, nil
    end
    local relationship = RmContractorBridge.getRelationship(farmId, farmlandId)
    if relationship == nil then
        Log:trace("<<< getFarmerRefusal = nil (no farmer relationship)")
        return nil, nil
    end
    local refusesBelow = RmContractorBridge.getRefusesBelow()
    if not RmNegotiationEngine.isRefused(relationship.score, refusesBelow) then
        Log:trace("<<< getFarmerRefusal = nil (farmer #%s does not refuse, score %s)",
            tostring(relationship.farmerId), tostring(relationship.score))
        return nil, nil
    end
    Log:trace("<<< getFarmerRefusal = farmer_refused (farmer #%s, score %s below %s)",
        tostring(relationship.farmerId), tostring(relationship.score), tostring(refusesBelow))
    return "farmer_refused", { id = relationship.farmerId, score = relationship.score, refusesBelow = refusesBelow }
end

--- Whether a farmland's Contractor farmer will not sell it to the local farm; display only, the buy paths decide.
---@param farmlandId number Farmland ID
---@return boolean willNotSell
function RmFarmlandMarket.isWillNotSell(farmlandId)
    local farmId = g_currentMission:getFarmId()
    local reason = RmFarmlandMarket.getFarmerRefusal(farmlandId, farmId)
    Log:trace("  isWillNotSell(%s) for farm %s = %s", tostring(farmlandId), tostring(farmId), tostring(reason))
    return reason ~= nil
end

--- Why a farm may not buy a farmland, or nil when the buy may go ahead.
---@param farmlandId number Farmland ID
---@param farmId number|nil the buying farm; a sell (0), a spectator or nil is never refused for the farmer
---@return string|nil reason "farmer_yard", "farmer_refused" or "not_for_sale"; nil when not refused
---@return table|nil farmer "farmer_yard": { id, name }; "farmer_refused": { id, score, refusesBelow }
function RmFarmlandMarket.getBuyRefusal(farmlandId, farmId)
    Log:trace(">>> getBuyRefusal(%s, %s)", tostring(farmlandId), tostring(farmId))
    local reason, farmer = RmFarmlandMarket.getFarmerRefusal(farmlandId, farmId)
    if reason == "farmer_yard" then
        Log:debug("BUY: refusal for farmland %s: farmer_yard", tostring(farmlandId))
        Log:trace("<<< getBuyRefusal = farmer_yard")
        return reason, farmer
    elseif reason == "farmer_refused" then
        Log:debug("BUY: refusal for farmland %s farm %s: farmer_refused (farmer #%s, score %s below %s)",
            tostring(farmlandId), tostring(farmId), tostring(farmer.id),
            tostring(farmer.score), tostring(farmer.refusesBelow))
        Log:trace("<<< getBuyRefusal = farmer_refused")
        return reason, farmer
    end
    if RmFmSettings.isAvailabilityEnabled() and not RmFmAvailability.isForSale(farmlandId) then
        Log:debug("BUY: refusal for farmland %s: not_for_sale", tostring(farmlandId))
        Log:trace("<<< getBuyRefusal = not_for_sale")
        return "not_for_sale", nil
    end
    Log:trace("<<< getBuyRefusal = nil")
    return nil, nil
end

--- On the server's inbound run, refuse what getBuyRefusal names for the requested farm, except a negotiated deal.
---@param self table the FarmlandStateEvent; self.farmId is the requested owner (0 on a sell)
---@param superFunc function the original run
---@param connection table the connection the event arrived on
FarmlandStateEvent.run = Utils.overwrittenFunction(FarmlandStateEvent.run, function(self, superFunc, connection)
    Log:trace(">>> FarmlandStateEvent:run(farmlandId=%d)", self.id)

    -- Bypass: negotiated deal in progress - skip the buy refusal check.
    if RmNegotiationManager.pendingDeals[self.id] then
        Log:info("NEGOTIATION: Executing negotiated deal for farmland %d (bypass buy refusal)", self.id)
        superFunc(self, connection)
        -- Clear the flag on the server's run of the client's request: a purchase can fail there
        -- without a transfer (for example, an active field mission blocks it), and
        -- onOwnershipChanged, the usual clearer, then never fires. A listen server runs the event
        -- again to apply the purchase locally; that run still sees the flag, and
        -- onOwnershipChanged clears it.
        if not connection:getIsServer() then
            RmNegotiationManager.pendingDeals[self.id] = nil
        end
        Log:trace("<<< FarmlandStateEvent:run() [negotiated deal]")
        return
    end

    -- Buy gate: only on the server's run of a client's request. The runs that apply
    -- the purchase on each machine (buyer, other players, the listen server itself) must go
    -- through, or ownership and the map don't refresh live.
    if not connection:getIsServer() then
        local refusal, farmer = RmFarmlandMarket.getBuyRefusal(self.id, self.farmId)
        if refusal == "farmer_yard" then
            Log:warning("Purchase rejected: farmland %d is the farmyard of Contractor farmer #%s",
                self.id, tostring(farmer ~= nil and farmer.id or nil))
            Log:trace("<<< FarmlandStateEvent:run() [rejected: farmer_yard]")
            return
        elseif refusal == "farmer_refused" then
            Log:warning("Purchase rejected: farmland %d - Contractor farmer #%s refuses farm %s"
                .. " (score %s, refuses below %s)", self.id, tostring(farmer.id), tostring(self.farmId),
                tostring(farmer.score), tostring(farmer.refusesBelow))
            Log:trace("<<< FarmlandStateEvent:run() [rejected: farmer_refused]")
            return
        elseif refusal ~= nil then
            Log:warning("Purchase rejected: farmland %d not available for sale", self.id)
            Log:trace("<<< FarmlandStateEvent:run() [rejected: %s]", tostring(refusal))
            return
        end
        Log:debug("AVAIL: Buy check for farmland %d: allowed", self.id)
    end

    superFunc(self, connection)
    Log:trace("<<< FarmlandStateEvent:run() [allowed]")
end)

--- Hide the buy button on a farmyard, and on unlisted farmland unless unlisted offers are on.
InGameMenuMapFrame.setMapInputContext = Utils.overwrittenFunction(
    InGameMenuMapFrame.setMapInputContext,
    function(self, superFunc, canEnter, canReset, canSellVehicle, canVisit, canSetMarker, removeMarker, canBuy, canSell, canManage)
        if canBuy then
            local hotspot = self.currentHotspot
            if hotspot ~= nil and hotspot.getFarmland ~= nil then
                local farmland = hotspot:getFarmland()
                if farmland ~= nil and RmFmAvailability.isFarmerYard(farmland.id) then
                    canBuy = false
                    Log:debug("AVAIL: Suppressed buy button for farmland %d (a farmer's farmyard)", farmland.id)
                end
            end
        end

        if canBuy and RmFmSettings.isAvailabilityEnabled() then
            local hotspot = self.currentHotspot
            if hotspot ~= nil and hotspot.getFarmland ~= nil then
                local farmland = hotspot:getFarmland()
                if farmland ~= nil and not RmFmAvailability.isForSale(farmland.id) then
                    if RmFmSettings.isUnlistedOffersEnabled()
                       and RmFmAvailability.isEligibleForAvailability(farmland) then
                        -- Unlisted offers on: keep canBuy=true for unlisted negotiation
                        Log:debug("AVAIL: Allowing buy for unlisted negotiation on farmland %d", farmland.id)
                    else
                        -- Unlisted offers off: suppress buy
                        canBuy = false
                        Log:debug("AVAIL: Suppressed buy button for unavailable farmland %d", farmland.id)
                    end
                end
            end
        end

        superFunc(self, canEnter, canReset, canSellVehicle, canVisit, canSetMarker, removeMarker, canBuy, canSell, canManage)

        -- Relabel BUY/SELL buttons based on granular negotiation settings.
        -- Use .title for direct text override (takes precedence over .text l10n key)
        -- Always clear/set: previous .title persists on the action object across calls.
        local actions = InGameMenuMapFrame.ACTIONS

        -- BUY button label
        local buyAction = self.contextActions[actions.BUY]
        if canBuy and buyAction.isActive then
            local shouldNegBuy = false
            local hotspot = self.currentHotspot
            if hotspot ~= nil and hotspot.getFarmland ~= nil then
                local farmland = hotspot:getFarmland()
                -- Skip relabel for FM-ineligible farmlands (incl. $0 plots);
                -- vanilla buy handles them and the click interceptor falls through.
                if farmland ~= nil and RmFmAvailability.isEligibleForAvailability(farmland) then
                    local isListed = RmFmAvailability.isForSale(farmland.id)
                    shouldNegBuy = (isListed and RmFmSettings.isNegotiateBuyEnabled())
                        or (not isListed and RmFmSettings.isUnlistedOffersEnabled())
                end
            end
            buyAction.title = shouldNegBuy and g_i18n:getText("rm_fm_btn_makeOffer") or nil
        else
            buyAction.title = nil
        end

        -- SELL button label
        local sellAction = self.contextActions[actions.SELL]
        if canSell and sellAction.isActive and RmFmSettings.isNegotiateSellEnabled() then
            local hotspot = self.currentHotspot
            local farmland = (hotspot ~= nil and hotspot.getFarmland ~= nil)
                and hotspot:getFarmland() or nil
            -- Sell paths bypass eligibility (player-owned land); gate directly
            -- on positive market value so $0 plots fall through to vanilla.
            if RmFmAvailability.hasPositiveMarketValue(farmland) then
                sellAction.title = g_i18n:getText("rm_fm_btn_negotiateSale")
            else
                sellAction.title = nil
            end
        else
            sellAction.title = nil
        end
    end
)

-- ============================================================================
-- CONTEXT BOX DISPLAY
-- ============================================================================

--- Re-apply FM value overrides to the farmlandValue element; also re-run after Precision Farming rewrites it.
---@param contextBox table The context box GUI element
---@param farmlandId number The farmland ID
---@param farmland table The Farmland object
function RmFarmlandMarket.applyFarmlandValueOverrides(contextBox, farmlandId, farmland)
    if contextBox == nil or farmland == nil then return end

    local valueEl = contextBox:getDescendantByName("farmlandValue")
    if valueEl == nil then return end

    -- Listing price override (unowned + listed + negotiate buy on)
    -- Unlisted fields never show a listing price - the buyer makes a blind offer
    local isOwned = farmland.farmId == g_currentMission:getFarmId()
    if not isOwned and RmFmSettings.isNegotiateBuyEnabled()
       and RmFmAvailability.isForSale(farmlandId) then
        local listingPrice = RmNegotiationManager.getListingPrice(farmlandId)
        if listingPrice ~= nil then
            valueEl:setText(g_i18n:formatMoney(listingPrice, 0, true, true))
        end
    end

    -- "Will not sell", then "Not for sale", take precedence over the listing price; Will not sell in both
    -- availability modes and at any price
    if RmFarmlandMarket.isWillNotSell(farmlandId) then
        valueEl:setText(g_i18n:getText("rm_fm_willNotSell"))
        Log:trace("  context box: farmland %d will not sell to the local farm", farmlandId)
    elseif RmFmSettings.isAvailabilityEnabled()
       and RmFmAvailability.isEligibleForAvailability(farmland)
       and not RmFmAvailability.isForSale(farmlandId) then
        valueEl:setText(g_i18n:getText("rm_fm_notForSale"))
    end

    -- Cooldown display (server only - clients get error on attempt).
    -- formatCooldownRemaining owns the single EPSILON liveness gate and the
    -- day/month unit choice, and returns nil when the cooldown is expired.
    if g_server ~= nil and RmFmSettings.isAnyNegotiationEnabled() then
        local playerFarmId = g_currentMission:getFarmId()
        local cooldownInfo = RmNegotiationManager.getCooldownInfo(farmlandId, playerFarmId)
        if cooldownInfo ~= nil then
            -- A cooldown on land the player OWNS is a sell/relist cooldown; on
            -- unowned land it is a buy cooldown (ownership change clears a
            -- farmland's cooldowns, so no buy cooldown lingers onto owned land).
            -- So isOwned selects the correct buy-vs-sell display variant.
            local cooldownText = RmNegotiationManager.formatCooldownRemaining(
                cooldownInfo.remaining, isOwned, nil)
            if cooldownText ~= nil then
                valueEl:setText(valueEl:getText() .. "\n" .. cooldownText)
            end
        end
    end
end

--- The l10n key for the context box's value label: market value, list price or the base value label.
---@param farmland table the selected Farmland
---@return string key "rm_fm_marketValue", "rm_fm_listPrice" or "ui_sellValue"
function RmFarmlandMarket.getContextBoxLabelKey(farmland)
    -- Gates mirror setMapInputContext: buy-relabel on eligibility (excludes $0 plots), sell-relabel on
    -- positive market value (eligibility excludes player-owned by design)
    local isOwned = farmland.farmId == g_currentMission:getFarmId()
    local key
    if isOwned and RmFmSettings.isNegotiateSellEnabled()
       and RmFmAvailability.hasPositiveMarketValue(farmland) then
        key = "rm_fm_marketValue"
    elseif not isOwned and RmFmSettings.isNegotiateBuyEnabled()
           and RmFmAvailability.isEligibleForAvailability(farmland)
           and RmFmAvailability.isForSale(farmland.id)
           and not RmFarmlandMarket.isWillNotSell(farmland.id) then
        key = "rm_fm_listPrice"
    else
        key = "ui_sellValue"
    end
    Log:trace("  context box label for farmland %s: %s", tostring(farmland.id), key)
    return key
end

--- Override the farmland value label and value after the base context box (and Precision Farming) fill it.
---@param contextBox table the context box GUI element
---@param hotspot table|nil the selected map hotspot
---@param description string|nil the base description text
---@param imageFilename string|nil the base image file
---@param uvs table|nil the base image UVs
---@param farmId number|nil the owning farm
---@param playerName string|nil the base player name
---@param isPlaceable boolean|nil true for a placeable
---@param isVehicle boolean|nil true for a vehicle
---@param isFarmland boolean|nil true for a farmland; every other box is left alone
InGameMenuMapUtil.showContextBox = Utils.appendedFunction(
    InGameMenuMapUtil.showContextBox,
    function(contextBox, hotspot, description, imageFilename, uvs, farmId, playerName, isPlaceable, isVehicle, isFarmland)
        if not isFarmland or contextBox == nil then
            return
        end

        -- Cache label + value elements on first find
        if contextBox.rmFmValueLabel == nil then
            local farmlandValueEl = contextBox:getDescendantByName("farmlandValue")
            if farmlandValueEl ~= nil and farmlandValueEl.parent ~= nil then
                contextBox.rmFmValueElement = farmlandValueEl
                local valueLabelText = g_i18n:getText("ui_sellValue") .. ":"
                for _, child in ipairs(farmlandValueEl.parent.elements) do
                    if child ~= farmlandValueEl and child.getText ~= nil
                       and child:getText() == valueLabelText then
                        contextBox.rmFmValueLabel = child
                        break
                    end
                end
            end
        end

        -- Determine label + value override based on field state
        local farmlandId = nil
        local farmland = nil
        if hotspot ~= nil and hotspot.getFarmland ~= nil then
            farmland = hotspot:getFarmland()
            if farmland ~= nil then
                farmlandId = farmland.id
            end
        end

        -- Label override (PF doesn't touch labels, so this only runs here)
        if contextBox.rmFmValueLabel ~= nil and farmland ~= nil then
            contextBox.rmFmValueLabel:setText(g_i18n:getText(RmFarmlandMarket.getContextBoxLabelKey(farmland)) .. ":")
        end

        -- Value overrides; the PF compat hook re-applies them after PF overwrites the value
        RmFarmlandMarket.applyFarmlandValueOverrides(contextBox, farmlandId, farmland)
    end
)

-- ============================================================================
-- FARMLAND LEGEND
-- ============================================================================

-- Two hooks own the Farmlands legend: the populate append below relabels the first two base rows with
-- availability on, and addWillNotSellLegendItem adds its own row in either setting when the list rebuilds.

--- Relabel the first two base legend rows at cell render time.
---@param self table InGameMenuMapFrame instance
---@param list table the list being populated; only the legend list is touched
---@param section number the list section
---@param index number the row index
---@param cell table the row cell
InGameMenuMapFrame.populateCellForItemInSection = Utils.appendedFunction(
    InGameMenuMapFrame.populateCellForItemInSection,
    function(self, list, section, index, cell)
        if list ~= self.filterList then
            return
        end
        if self.mapOverviewSelector:getState() ~= InGameMenuMapFrame.MAP_FARMLANDS then
            return
        end
        if not RmFmSettings.isAvailabilityEnabled() then
            return
        end

        if index == 1 then
            -- "Unowned" -> "For sale" (green)
            cell:getAttribute("name"):setText(g_i18n:getText("rm_fm_forSale"))
            self:assignItemColors(cell:getAttribute("iconBg"),
                { RmFarmlandMarket.COLOR_FOR_SALE[RmFarmlandMarket.isColorBlindMode] })
        elseif index == 2 then
            -- "Currently Selected" -> "Not for sale" (red)
            cell:getAttribute("name"):setText(g_i18n:getText("rm_fm_notForSale"))
            self:assignItemColors(cell:getAttribute("iconBg"),
                { RmFarmlandMarket.COLOR_NOT_FOR_SALE[RmFarmlandMarket.isColorBlindMode] })
        end
    end
)

--- Insert the "Will not sell" row third in the Farmlands legend the selector just rebuilt.
---@param frame table InGameMenuMapFrame instance
---@param state number the selected map overview state
function RmFarmlandMarket.addWillNotSellLegendItem(frame, state)
    if state ~= InGameMenuMapFrame.MAP_FARMLANDS then
        Log:trace("  legend: state %s is not the Farmlands view, no Will not sell row", tostring(state))
        return
    end
    if not RmContractorBridge.isAvailable() then
        Log:trace("  legend: The Contractor not available, no Will not sell row")
        return
    end
    table.insert(frame.farmlandItems, 3, {
        name = g_i18n:getText("rm_fm_willNotSell"),
        color = RmFarmlandMarket.COLOR_WILL_NOT_SELL[RmFarmlandMarket.isColorBlindMode],
    })
    frame.filterList:reloadData()
    Log:debug("LEGEND: added the Will not sell row third (%d rows)", #frame.farmlandItems)
end

InGameMenuMapFrame.onClickMapOverviewSelector = Utils.appendedFunction(
    InGameMenuMapFrame.onClickMapOverviewSelector,
    RmFarmlandMarket.addWillNotSellLegendItem
)

-- ============================================================================
-- HOTSPOT COLOR MANAGEMENT
-- ============================================================================

--- Tint an eligible farmland's hotspot: Will not sell in either availability setting, else red when not for sale.
---@param self table the FarmlandHotspot
FarmlandHotspot.updateColors = Utils.appendedFunction(FarmlandHotspot.updateColors, function(self)
    -- Guard: check log level before trace (performance optimization)
    local isTrace = Log.level <= RmLogging.LOG_LEVEL.TRACE
    if isTrace then
        Log:trace(">>> FarmlandHotspot:updateColors()")
    end

    -- Guard: skip if no farmland
    local farmland = self:getFarmland()
    if farmland == nil then
        if isTrace then
            Log:trace("<<< FarmlandHotspot:updateColors() [no farmland]")
        end
        return
    end

    -- Guard: skip owned and $0 farmland, which keep the game's colors
    if not RmFmAvailability.isEligibleForAvailability(farmland) then
        if isTrace then
            Log:trace("<<< FarmlandHotspot:updateColors() [farmland %d not tinted: owned or no price]", farmland.id)
        end
        return
    end

    local color = nil
    if RmFarmlandMarket.isWillNotSell(farmland.id) then
        color = RmFarmlandMarket.COLOR_WILL_NOT_SELL[RmFarmlandMarket.isColorBlindMode]
        if isTrace then
            Log:trace("  hotspot: farmland %d painted Will not sell", farmland.id)
        end
    elseif RmFmSettings.isAvailabilityEnabled() and not RmFmAvailability.isForSale(farmland.id) then
        color = RmFarmlandMarket.COLOR_NOT_FOR_SALE[RmFarmlandMarket.isColorBlindMode]
    end
    if color ~= nil then
        self:setColor(color[1], color[2], color[3])
        self.colorDisabled[1] = color[1]
        self.colorDisabled[2] = color[2]
        self.colorDisabled[3] = color[3]
        self.colorDisabled[4] = color[4]
    end

    if isTrace then
        Log:trace("<<< FarmlandHotspot:updateColors()")
    end
end)

-- ============================================================================
-- MAP OVERLAY COLOR MANAGEMENT (menu map farmland area overlay)
-- ============================================================================

--- Tint farmland area overlays: Will not sell always; red or green only with availability on.
---@param self table MapOverlayGenerator instance
---@param selectedFarmland table|nil Currently selected Farmland object
local function applyAvailabilityOverlayColors(self, selectedFarmland)
    local overlay = self.farmlandStateOverlay
    if overlay == nil then
        Log:trace("  overlay: no farmland state overlay, nothing tinted")
        return
    end

    local map = self.farmlandManager:getLocalMap()
    if map == nil then
        Log:trace("  overlay: no farmland map, nothing tinted")
        return
    end

    local numChannels = getBitVectorMapNumChannels(map)
    local selectedId = selectedFarmland ~= nil and selectedFarmland.id or nil
    local availabilityOn = RmFmSettings.isAvailabilityEnabled()
    Log:trace("  overlay: tinting with availability %s", availabilityOn and "on" or "off (Will not sell only)")

    local isBlind = RmFarmlandMarket.isColorBlindMode
    for k, farmland in pairs(self.farmlandManager:getFarmlands()) do
        if RmFmAvailability.isEligibleForAvailability(farmland) then
            local isSelected = farmland.id == selectedId
            local color = nil
            if RmFarmlandMarket.isWillNotSell(farmland.id) then
                color = isSelected
                    and RmFarmlandMarket.OVERLAY_COLOR_WILL_NOT_SELL_SELECTED[isBlind]
                    or RmFarmlandMarket.OVERLAY_COLOR_WILL_NOT_SELL[isBlind]
                Log:trace("  overlay: farmland %d painted Will not sell", farmland.id)
            elseif not availabilityOn then
                -- No FM color besides Will not sell with availability off
                color = nil
                Log:trace("  overlay: farmland %d keeps the game's color (availability off)", farmland.id)
            elseif RmFmAvailability.isForSale(farmland.id) then
                color = isSelected
                    and RmFarmlandMarket.OVERLAY_COLOR_AVAILABLE_SELECTED[isBlind]
                    or RmFarmlandMarket.OVERLAY_COLOR_AVAILABLE[isBlind]
            else
                color = isSelected
                    and RmFarmlandMarket.OVERLAY_COLOR_UNAVAILABLE_SELECTED[isBlind]
                    or RmFarmlandMarket.OVERLAY_COLOR_UNAVAILABLE[isBlind]
            end
            if color ~= nil then
                -- The overlay state is the farmlands table key k, not farmland.id
                setDensityMapVisualizationOverlayStateColor(
                    overlay, map, 0, 0, 0, numChannels, k,
                    color[1], color[2], color[3])
            end
        end
    end
end

--- Override MapOverlayGenerator:buildFarmlandsMapOverlay() to tint farmlands by availability
MapOverlayGenerator.buildFarmlandsMapOverlay = Utils.appendedFunction(
    MapOverlayGenerator.buildFarmlandsMapOverlay,
    applyAvailabilityOverlayColors
)

--- Override MapOverlayGenerator:buildSingleFarmlandsMapOverlay() to tint farmlands the same way in other map views
MapOverlayGenerator.buildSingleFarmlandsMapOverlay = Utils.appendedFunction(
    MapOverlayGenerator.buildSingleFarmlandsMapOverlay,
    applyAvailabilityOverlayColors
)

--- Handle color blind mode setting change (subscribed via MessageCenter).
--- MessageCenter passes target as first arg, so read setting directly instead.
function RmFarmlandMarket.onColorBlindModeChanged()
    RmFarmlandMarket.isColorBlindMode =
        g_gameSettings:getValue(GameSettings.SETTING.USE_COLORBLIND_MODE) == true
    Log:debug("Color blind mode changed: %s", tostring(RmFarmlandMarket.isColorBlindMode))
    RmFarmlandMarket.updateAllHotspotColors()
end

--- Update all farmland hotspot colors (called after availability changes)
function RmFarmlandMarket.updateAllHotspotColors()
    Log:trace(">>> updateAllHotspotColors()")
    local count = 0
    -- Farmland hotspots hang off each farmland; the mission's own hotspot list does not hold them
    for _, farmland in pairs(g_farmlandManager:getFarmlands()) do
        if farmland.mapHotspot ~= nil then
            farmland.mapHotspot:updateColors()
            count = count + 1
        end
    end
    Log:debug("Updated %d farmland hotspot colors", count)

    -- Also refresh the farmland area overlay if the map frame is open
    if g_inGameMenu ~= nil and g_inGameMenu.pageMapOverview ~= nil then
        g_inGameMenu.pageMapOverview.needsOverlayUpdate = true
        Log:debug("OVERLAY: Flagged map frame for overlay refresh")
    end

    Log:trace("<<< updateAllHotspotColors()")
end

--- Repaint every farmland hotspot when the map page opens, so a refusal that changed since the last open shows.
InGameMenuMapFrame.onFrameOpen = Utils.appendedFunction(InGameMenuMapFrame.onFrameOpen, function()
    Log:debug("MAP: map page opened, repainting farmland hotspots")
    RmFarmlandMarket.updateAllHotspotColors()
end)

--- Refresh map display after ownership or availability changes.
--- Deferred via Timer.createOneshot(0) to run on the next frame,
--- after all event processing in the current frame has completed.
--- Updates hotspot colors, overlay, and re-selects current hotspot to refresh context box.
function RmFarmlandMarket.refreshMapDisplay()
    Log:trace(">>> refreshMapDisplay()")

    -- Refresh hotspot colors + flag overlay for rebuild
    RmFarmlandMarket.updateAllHotspotColors()

    -- Refresh context box for currently selected hotspot
    local mapFrame = g_inGameMenu ~= nil and g_inGameMenu.pageMapOverview or nil
    if mapFrame ~= nil and mapFrame.currentHotspot ~= nil then
        mapFrame:setMapSelectionItem(mapFrame.currentHotspot)
        Log:debug("DISPLAY: Re-selected current hotspot to refresh context box")
    end

    Log:trace("<<< refreshMapDisplay()")
end

-- ============================================================================
-- DAY CHANGE HANDLER
-- ============================================================================

--- Day change callback (subscribed via MessageCenter)
function RmFarmlandMarket.onDayChanged()
    Log:trace(">>> onDayChanged()")

    -- Server only
    if g_server == nil then
        Log:trace("<<< onDayChanged() [not server]")
        return
    end

    -- Snapshot watched ids' isForSale state BEFORE evaluateDaily mutates the
    -- table. Only need the slice that local watched cares about; for ids the
    -- player isn't watching, the diff result is irrelevant.
    local oldByFarmlandId = {}
    for id in pairs(RmWatchlistUI.watched) do
        local entry = RmFmAvailability.availability[id]
        oldByFarmlandId[id] = type(entry) == "table" and entry.isForSale == true
    end

    -- Detect the "auto-init" path: evaluateDaily self-heals when the table
    -- is empty (preset toggled from off -> active mid-session). On that
    -- tick every entry initialize() lists is a fresh listing, NOT an
    -- organic transition - notifying would flood the player with every
    -- watched + initially-listed parcel. Spec rule: initialize is never a
    -- notification source, including this auto-init branch.
    local availWasEmpty = next(RmFmAvailability.availability) == nil

    RmFmAvailability.evaluateDaily()
    -- ensureListedProfiles writes entry.listingPrice for newly-listed parcels.
    -- It MUST run before the broadcast so the wire payload carries prices.
    RmNegotiationManager.ensureListedProfiles()

    Log:debug("SYNC: Broadcasting availability sync to all clients")
    g_server:broadcastEvent(RmAvailabilitySyncEvent.new())
    RmFarmlandMarket.updateAllHotspotColors()

    if availWasEmpty then
        Log:debug("Watchlist for-sale notify: skipped (mid-session auto-init tick)")
        Log:trace("<<< onDayChanged()")
        return
    end

    -- Compute false->true transitions on the watched slice. listingPrice is
    -- now authoritative because ensureListedProfiles ran above.
    local transitions = {}
    for id, wasForSale in pairs(oldByFarmlandId) do
        local entry = RmFmAvailability.availability[id]
        local nowForSale = type(entry) == "table" and entry.isForSale == true
        if nowForSale and not wasForSale then
            table.insert(transitions, { id = id, listingPrice = entry.listingPrice })
        end
    end
    if #transitions > 0 then
        RmWatchlistUI.notifyForSaleTransitions(transitions)
    end

    Log:trace("<<< onDayChanged()")
end

-- ============================================================================
-- CONSOLE COMMANDS
-- ============================================================================

--- Get owner name for a farmland (player farm, else the NPC farmland:getNPC() reports)
---@param farmland table
---@return string ownerName
local function getOwnerName(farmland)
    -- Player-owned farmland
    if farmland.farmId ~= nil and farmland.farmId ~= FarmlandManager.NO_OWNER_FARM_ID then
        local farm = g_farmManager:getFarmById(farmland.farmId)
        if farm ~= nil then
            Log:trace("getOwnerName(farmland=%d): farm %d '%s'", farmland.id, farmland.farmId, farm.name)
            return farm.name
        end
        local name = string.format("Farm %d", farmland.farmId)
        Log:trace("getOwnerName(farmland=%d): farm %d not found, '%s'", farmland.id, farmland.farmId, name)
        return name
    end
    -- NPC-owned farmland. getNPC(), not npcIndex: a mod that overrides it (such as one
    -- assigning land to named farmers) then names the same owner the negotiation dialog shows.
    local npc = farmland:getNPC()
    if npc ~= nil and npc.title ~= nil then
        Log:trace("getOwnerName(farmland=%d): npc '%s'", farmland.id, npc.title)
        return npc.title
    end
    if farmland.npcIndex ~= nil and farmland.npcIndex > 0 then
        Log:warning("getOwnerName(farmland=%d): npcIndex %d has no titled NPC", farmland.id, farmland.npcIndex)
        local name = string.format("NPC %d", farmland.npcIndex)
        Log:trace("getOwnerName(farmland=%d): npc fallback '%s'", farmland.id, name)
        return name
    end
    Log:trace("getOwnerName(farmland=%d): no owner, no NPC", farmland.id)
    return "(unowned)"
end

--- Get crop status string for a farmland
---@param data table|nil Cached price data
---@return string status
local function getCropStatus(data)
    if data == nil then
        return ""
    end
    local crop = data.crop
    if crop.cropValue > 0 then
        return string.format("%s (%.0f%%)", crop.fruitName, crop.growthRatio * 100)
    elseif crop.hasField then
        return "(empty)"
    else
        return "(no field)"
    end
end

--- Console command: List all farmlands with prices
function RmFarmlandMarket:consoleFmList()
    local farmlands = {}
    for _, farmland in pairs(g_farmlandManager:getFarmlands()) do
        table.insert(farmlands, farmland)
    end
    table.sort(farmlands, function(a, b) return a.id < b.id end)

    print("Farmland Market - Price Overview")
    print(string.format("  %3s  %-14s  %7s  %8s  %7s  %8s  %5s  %s",
        "ID", "Owner", "Area", "Base", "Crop", "Final", "Avail", "Field"))
    print("  ---  --------------  -------  --------  -------  --------  -----  ---------------")

    for _, farmland in ipairs(farmlands) do
        local owner = getOwnerName(farmland)
        local data = RmFarmlandMarket.priceData[farmland.id]
        local basePrice = data and data.basePrice or farmland.price
        local cropValue = data and data.cropValue or 0
        local finalPrice = data and data.finalPrice or farmland.price
        local status = getCropStatus(data)

        -- Availability indicator
        local availStr = "-"
        if RmFmAvailability.isEligibleForAvailability(farmland) then
            availStr = RmFmAvailability.isForSale(farmland.id) and "Y" or "N"
        end

        print(string.format("  %3d  %-14s  %5.1fha  %8.0f  %7.0f  %8.0f  %5s  %s",
            farmland.id, owner, farmland.areaInHa, basePrice, cropValue, finalPrice, availStr, status))
    end

    return string.format("Listed %d farmlands", #farmlands)
end

--- Console command: Show availability status for all farmlands
function RmFarmlandMarket:consoleFmAvail()
    Log:trace(">>> consoleFmAvail()")

    if not RmFmSettings.isAvailabilityEnabled() then
        print("Availability system is DISABLED")
        return "Availability disabled"
    end

    local farmlands = {}
    for _, farmland in pairs(g_farmlandManager:getFarmlands()) do
        if RmFmAvailability.isEligibleForAvailability(farmland) then
            table.insert(farmlands, farmland)
        end
    end
    table.sort(farmlands, function(a, b) return a.id < b.id end)

    print("Farmland Market - Availability Status")
    print(string.format("  %3s  %8s  %10s  %10s  %s",
        "ID", "For Sale", "Listed Day", "Expiry Day", "Status"))
    print("  ---  --------  ----------  ----------  -----------")

    local forSaleCount = 0
    for _, farmland in ipairs(farmlands) do
        local entry = RmFmAvailability.availability[farmland.id]
        if entry ~= nil then
            local forSaleStr = entry.isForSale and "Y" or "N"
            local listingDayStr = entry.listingDay > 0 and tostring(entry.listingDay) or "-"
            local expiryDayStr = entry.expiryDay > 0 and tostring(entry.expiryDay) or "-"
            local statusStr = ""
            if entry.isForSale then
                forSaleCount = forSaleCount + 1
                local daysLeft = entry.expiryDay - RmFmAvailability.getCurrentDay()
                statusStr = string.format("%d days left", daysLeft)
            else
                statusStr = "Not listed"
            end

            print(string.format("  %3d  %8s  %10s  %10s  %s",
                farmland.id, forSaleStr, listingDayStr, expiryDayStr, statusStr))

            Log:debug("AVAIL: farmland %d: forSale=%s listingDay=%d expiryDay=%d",
                farmland.id, forSaleStr, entry.listingDay, entry.expiryDay)
        else
            print(string.format("  %3d  (no entry in availability table)", farmland.id))
        end
    end

    print("")
    print(string.format("Total: %d eligible farmlands, %d for sale", #farmlands, forSaleCount))

    Log:trace("<<< consoleFmAvail()")
    return string.format("%d eligible, %d for sale", #farmlands, forSaleCount)
end

--- Console command: Inspect a farmland's price breakdown
function RmFarmlandMarket:consoleFmInspect(farmlandIdStr)
    if farmlandIdStr == nil then
        return "Usage: fmInspect <farmlandId>"
    end

    local farmlandId = tonumber(farmlandIdStr)
    if farmlandId == nil then
        return "Invalid farmland ID: " .. farmlandIdStr
    end

    local farmland = g_farmlandManager:getFarmlands()[farmlandId]
    if farmland == nil then
        return string.format("Farmland %d not found", farmlandId)
    end

    local owner = getOwnerName(farmland)
    print(string.format("Farmland Market - Farmland %d", farmlandId))
    print(string.format("  Owner:         %s", owner))
    print(string.format("  Area:          %.2f ha", farmland.areaInHa))

    local data = RmFarmlandMarket.priceData[farmlandId]
    if data == nil then
        if farmland.fixedPrice ~= nil then
            print(string.format("  Fixed Price:   %.0f", farmland.price))
        else
            print(string.format("  Price:         %.0f (no cached data)", farmland.price))
        end
        return string.format("Farmland %d: price = %.0f", farmlandId, farmland.price)
    end

    -- Base price breakdown
    local pricePerHa = g_farmlandManager:getPricePerHa()
    local priceFactor = farmland.priceFactor or 0
    print(string.format("  Price Factor:  %.2f", priceFactor))
    print("")
    print(string.format("  Base Price:    %.0f", data.basePrice))
    print(string.format("    = %.0f $/ha x %.2f ha x %.2f factor",
        pricePerHa, farmland.areaInHa, priceFactor))

    -- Crop value breakdown
    print("")
    local crop = data.crop
    if crop.cropValue > 0 then
        print(string.format("  Crop Value:    %.0f", crop.cropValue))
        print(string.format("    Fruit:       %s", crop.fruitName))
        print(string.format("    Growth:      %.0f%% (%d/%d)",
            crop.growthRatio * 100, crop.growthState, crop.maxGrowthState))
        print(string.format("    Harvest:     %.0f L (%.2f ha x %.2f L/sqm x %.2fx)",
            crop.harvestLiters, crop.areaHa, crop.literPerSqm, crop.harvestMultiplier))
        print(string.format("    Peak Price:  %.4f $/L (base: %.4f)",
            crop.peakPrice, crop.basePricePerLiter))
        print(string.format("    = %.0f L x %.4f $/L x %.0f%%",
            crop.harvestLiters, crop.peakPrice, crop.growthRatio * 100))
    elseif crop.hasField then
        print("  Crop Value:    0 (no crop planted)")
    else
        print("  Crop Value:    0 (no field)")
    end

    -- Final price
    print("")
    print(string.format("  Final Price:   %.0f", data.finalPrice))
    if crop.cropValue > 0 then
        print(string.format("    = %.0f base + %.0f crop", data.basePrice, crop.cropValue))
    end

    return string.format("Farmland %d: %.0f (base) + %.0f (crop) = %.0f",
        farmlandId, data.basePrice, data.cropValue, data.finalPrice)
end

--- Console command: Test negotiation dialog with mock data
--- Usage: fmTestDialog [buy|sell|unlisted] [stateNum]
---   mode: buy (default), sell, unlisted
---   stateNum: 1=opening, 2=input, 3=acceptCounter, 4=acceptWalk, 5=proposal, 6=completed, 7=waiting
function RmFarmlandMarket:consoleFmTestDialog(mode, stateNum)
    local dialog = RmNegotiationDialog.getInstance()
    if dialog == nil then
        return "Dialog not registered"
    end

    mode = mode or "buy"
    stateNum = tonumber(stateNum)

    -- If only changing state on an already-open dialog
    if stateNum ~= nil and dialog.currentSnapshot ~= nil then
        dialog:setActionState(stateNum, { statusText = "Test state " .. stateNum })
        return string.format("Switched to state %d", stateNum)
    end

    -- Find first farmland for realistic data
    local farmlandId = 1
    for _, fl in pairs(g_farmlandManager:getFarmlands()) do
        farmlandId = fl.id
        break
    end

    -- Build mock snapshot
    local engineMode
    if mode == "sell" then
        engineMode = RmNegotiationEngine.MODE_SELL
    elseif mode == "unlisted" then
        engineMode = RmNegotiationEngine.MODE_UNLISTED_BUY
    else
        engineMode = RmNegotiationEngine.MODE_LISTED_BUY
    end

    local snapshot = {
        farmlandId = farmlandId,
        mode = engineMode,
        round = 3,
        state = "active",
        anchorPrice = 85000,
        rejectFloor = 60000,
        lastCounter = 78000,
        offers = {},
        pendingProposal = nil,
        outcome = nil,
        finalPrice = nil,
    }

    -- Build mock offer history based on mode
    if engineMode == RmNegotiationEngine.MODE_SELL then
        snapshot.offers = {
            { round = 1, npcOffer = 72000, playerAsk = 95000, npcResponse = 78000 },
            { round = 2, npcOffer = 78000, playerAsk = 88000, npcResponse = 82000 },
        }
    else
        snapshot.offers = {
            { round = 1, offer = 65000, counter = 82000 },
            { round = 2, offer = 75000, counter = 78000 },
        }
    end

    -- Open and populate
    g_gui:showDialog("RmNegotiationDialog")
    dialog:updateFromSnapshot(snapshot)

    -- Set action state
    local targetState = stateNum or RmNegotiationDialog.STATE_ACCEPT_COUNTER
    local statusText = nil
    if targetState == RmNegotiationDialog.STATE_COMPLETED then
        statusText = "Deal completed at $80,000!"
    elseif targetState == RmNegotiationDialog.STATE_OFFER_INPUT then
        statusText = engineMode == RmNegotiationEngine.MODE_SELL
            and "Enter your counter-ask:" or "Enter your offer:"
    end
    dialog:setActionState(targetState, { statusText = statusText })

    -- Wire dummy callbacks so buttons don't crash
    dialog.onMakeOffer = function() print("  [TEST] onMakeOffer") end
    dialog.onSubmitOffer = function(amount) print(string.format("  [TEST] onSubmitOffer(%d)", amount)) end
    dialog.onAcceptPrice = function() print("  [TEST] onAcceptPrice") end
    dialog.onWalkAway = function() print("  [TEST] onWalkAway") end
    dialog.onAcceptProposal = function() print("  [TEST] onAcceptProposal") end
    dialog.onDeclineProposal = function() print("  [TEST] onDeclineProposal") end

    return string.format("Opened dialog: mode=%s state=%d farmland=%d", mode, targetState, farmlandId)
end

-- ============================================================================
-- SAVEGAME PERSISTENCE
-- ============================================================================

--- Register XML schema for savegame files (idempotent)
function RmFarmlandMarket.registerXmlSchema()
    if RmFarmlandMarket.xmlSchema ~= nil then
        return
    end

    local schema = XMLSchema.new("rmFarmlandMarket")

    -- Settings
    schema:register(XMLValueType.INT, "rmFarmlandMarket.settings#availabilityPreset", "Availability preset state")
    schema:register(XMLValueType.INT, "rmFarmlandMarket.settings#customPricePerHa", "Custom base price per hectare (0 = map default)")
    schema:register(XMLValueType.INT, "rmFarmlandMarket.settings#negotiateBuy", "Negotiate buy state")
    schema:register(XMLValueType.INT, "rmFarmlandMarket.settings#negotiateSell", "Negotiate sell state")
    schema:register(XMLValueType.INT, "rmFarmlandMarket.settings#unlistedOffers", "Unlisted offers state")
    -- Legacy: migration from pre-0.6 saves (read-only, never written by new saves)
    schema:register(XMLValueType.INT, "rmFarmlandMarket.settings#negotiationEnabled", "Legacy negotiation toggle (migration)")

    -- Availability entries
    local entryPath = "rmFarmlandMarket.availability.farmland(?)"
    schema:register(XMLValueType.INT, entryPath .. "#id", "Farmland ID")
    schema:register(XMLValueType.BOOL, entryPath .. "#isForSale", "For sale flag")
    schema:register(XMLValueType.INT, entryPath .. "#expiryDay", "Expiry day")
    schema:register(XMLValueType.INT, entryPath .. "#listingDay", "Listing day")
    schema:register(XMLValueType.STRING, RmFmAvailability.DAY_STAMPS_KEY, "Day stamp format (monotonic)")

    -- Negotiations: temperament salt, seller profiles + cooldowns
    schema:register(XMLValueType.INT, "rmFarmlandMarket.negotiations#temperamentSalt",
        "Salt for Contractor farmers' temperaments")
    local negPath = "rmFarmlandMarket.negotiations.farmland(?)"
    schema:register(XMLValueType.INT, negPath .. "#id", "Farmland ID")
    schema:register(XMLValueType.STRING, negPath .. ".sellerProfile#mode", "Profile mode")
    schema:register(XMLValueType.STRING, negPath .. ".sellerProfile#preset", "Profile preset")
    schema:register(XMLValueType.FLOAT, negPath .. ".sellerProfile#marketValue", "Market value")
    schema:register(XMLValueType.FLOAT, negPath .. ".sellerProfile#anchorPrice", "Anchor price")
    schema:register(XMLValueType.FLOAT, negPath .. ".sellerProfile#listingPrice", "Listing price")
    schema:register(XMLValueType.FLOAT, negPath .. ".sellerProfile#reservation", "Reservation price")
    schema:register(XMLValueType.FLOAT, negPath .. ".sellerProfile#stubbornness", "Stubbornness factor")
    schema:register(XMLValueType.FLOAT, negPath .. ".sellerProfile#rejectFloor", "Reject floor price")
    local cdPath = negPath .. ".cooldown(?)"
    schema:register(XMLValueType.INT, cdPath .. "#farmId", "Farm ID")
    schema:register(XMLValueType.FLOAT, cdPath .. "#remaining", "Remaining cooldown periods (fractional; ticks 1/daysPerPeriod per day)")
    schema:register(XMLValueType.STRING, cdPath .. "#lastOutcome", "Last negotiation outcome")

    -- Watchlist: per-farm sets of farmlandIds the player is watching.
    local wlFarmPath = "rmFarmlandMarket.watchlist.farm(?)"
    schema:register(XMLValueType.INT, wlFarmPath .. "#farmId", "Watching farm ID")
    schema:register(XMLValueType.INT, wlFarmPath .. ".entry(?)#farmlandId", "Watched farmland ID")

    RmFarmlandMarket.xmlSchema = schema
    Log:debug("XML schema registered")
end

--- Load mod data from savegame XML (server only). Stores state only; prices are set at mission start.
local function loadFromSavegame()
    Log:trace(">>> loadFromSavegame()")

    if g_server == nil then
        Log:trace("<<< loadFromSavegame() [not server]")
        return
    end

    local savegameDir = g_currentMission.missionInfo.savegameDirectory
    if savegameDir == nil then
        Log:warning("Savegame directory not available, skipping load")
        return
    end

    local filePath = savegameDir .. "/rm_FarmlandMarket.xml"
    RmFarmlandMarket.registerXmlSchema()
    local xmlFile = XMLFile.loadIfExists("fmSavegame", filePath, RmFarmlandMarket.xmlSchema)

    if xmlFile == nil then
        Log:debug("No savegame file found (new save), using defaults")
        return
    end

    Log:debug("Loading savegame from rm_FarmlandMarket.xml")

    -- Delegate to modules
    RmFmSettings.loadFromXMLFile(xmlFile)
    RmFmAvailability.loadFromXMLFile(xmlFile)
    RmNegotiationManager.loadFromXMLFile(xmlFile)
    RmWatchlistStore.loadFromXMLFile(xmlFile)
    Log:trace("  Listing prices are written at mission start (onStartMission), not at load")

    xmlFile:delete()
    Log:debug("Savegame loaded from rm_FarmlandMarket.xml")
    Log:trace("<<< loadFromSavegame()")
end

--- Save mod data to savegame XML
local function saveToSavegame()
    Log:trace(">>> saveToSavegame()")

    -- Server only
    if g_server == nil then
        Log:trace("  Not server, skipping")
        return
    end

    local savegameDir = g_currentMission.missionInfo.savegameDirectory
    if savegameDir == nil then
        Log:warning("Savegame directory not available, skipping save")
        return
    end

    local filePath = savegameDir .. "/rm_FarmlandMarket.xml"
    RmFarmlandMarket.registerXmlSchema()
    local xmlFile = XMLFile.create("fmSavegame", filePath, "rmFarmlandMarket", RmFarmlandMarket.xmlSchema)

    if xmlFile == nil then
        Log:error("Failed to create savegame XML file: %s", filePath)
        return
    end

    Log:debug("Saving to rm_FarmlandMarket.xml")

    -- Delegate to modules
    RmFmSettings.saveToXMLFile(xmlFile)
    RmFmAvailability.saveToXMLFile(xmlFile)
    RmNegotiationManager.saveToXMLFile(xmlFile)
    RmWatchlistStore.saveToXMLFile(xmlFile)

    xmlFile:save()
    xmlFile:delete()

    Log:debug("Savegame saved to rm_FarmlandMarket.xml")
    Log:trace("<<< saveToSavegame()")
end

-- ============================================================================
-- LIFECYCLE HOOKS
-- ============================================================================

local function onLoadMapFinished()
    Log:info("Map loaded, initializing FarmlandMarket")

    -- Register negotiation dialog GUI (before console commands)
    RmNegotiationDialog.register()
    RmWatchlistDialog.register()

    -- Register console commands (development builds only - they expose price
    -- internals the GUI deliberately withholds)
    local ver = RmVersion.forMod(RmFarmlandMarket.modName, Log)
    if ver:isDevelopmentVersion() then
        addConsoleCommand("fmList", "List all farmlands with prices", "consoleFmList", RmFarmlandMarket)
        addConsoleCommand("fmInspect", "Inspect farmland price details", "consoleFmInspect", RmFarmlandMarket, "farmlandId")
        addConsoleCommand("fmAvail", "Show availability status", "consoleFmAvail", RmFarmlandMarket)
        addConsoleCommand("fmTestDialog", "Test negotiation dialog (buy|sell|unlisted|state N)", "consoleFmTestDialog", RmFarmlandMarket, "mode stateNum")
        Log:debug("FarmlandMarket: development console commands registered (%s)", ver:describe())
    end

    -- Subscribe to day change events
    g_messageCenter:subscribe(MessageType.DAY_CHANGED, RmFarmlandMarket.onDayChanged, RmFarmlandMarket)
    Log:debug("Subscribed to DAY_CHANGED message")

    -- Read color blind mode setting and subscribe to live changes
    RmFarmlandMarket.isColorBlindMode =
        Utils.getNoNil(g_gameSettings:getValue(GameSettings.SETTING.USE_COLORBLIND_MODE), false) == true
    g_messageCenter:subscribe(
        MessageType.SETTING_CHANGED[GameSettings.SETTING.USE_COLORBLIND_MODE],
        RmFarmlandMarket.onColorBlindModeChanged,
        RmFarmlandMarket
    )
    Log:debug("Color blind mode: %s", tostring(RmFarmlandMarket.isColorBlindMode))

    -- Precision Farming compatibility: PF's AdditionalFieldBuyInfo:updateContextBox()
    -- asynchronously overwrites farmlandValue after our showContextBox append runs.
    -- Re-apply ALL value overrides (listing price, not-for-sale, cooldown) via shared helper.
    -- PF globals live in its sandboxed mod environment (FS25 mod isolation), not in _G.
    local pfEnv = _G.FS25_precisionFarming
    if pfEnv ~= nil and pfEnv.g_precisionFarming ~= nil then
        local pfBuyInfo = pfEnv.g_precisionFarming.additionalFieldBuyInfo
        if pfBuyInfo ~= nil then
            Log:info("Precision Farming detected, hooking additionalFieldBuyInfo instance")
            local origUpdateContextBox = pfBuyInfo.updateContextBox
            function pfBuyInfo:updateContextBox()
                origUpdateContextBox(self)
                if self.lastContextBox == nil then return end
                local farmlandId = self.selectedFarmlandId
                if farmlandId == nil then return end
                local farmland = g_farmlandManager:getFarmlands()[farmlandId]
                if farmland == nil then return end
                RmFarmlandMarket.applyFarmlandValueOverrides(self.lastContextBox, farmlandId, farmland)
                Log:debug("PF_COMPAT: Re-applied FM value overrides after PF update for farmland %d", farmlandId)
            end
        end
    end

    Log:debug("FarmlandMarket hooks registered")
end

--- Apply crop-value pricing to all farmlands.
--- Called from onStartMission when farmlands and fields are fully loaded.
--- Also called when custom price/ha setting changes.
function RmFarmlandMarket.updateAllFarmlandPrices()
    Log:trace(">>> updateAllFarmlandPrices()")
    local totalFarmlands = 0
    local farmlandsWithCrops = 0
    for _, farmland in pairs(g_farmlandManager:getFarmlands()) do
        totalFarmlands = totalFarmlands + 1
        if farmland.fixedPrice ~= nil then
            Log:trace("  Skipping farmland %d (fixedPrice=%.0f)", farmland.id, farmland.fixedPrice)
        else
            local priceBefore = farmland.price
            farmland:updatePrice()
            if farmland.price > priceBefore then
                farmlandsWithCrops = farmlandsWithCrops + 1
            end
        end
    end

    Log:info("Updated prices for %d farmlands (%d with crop value)", totalFarmlands, farmlandsWithCrops)
    Log:trace("<<< updateAllFarmlandPrices()")
end

local function onStartMission()
    -- Reset the watchlist for-sale notification gate at mission start as
    -- defense in depth: BaseMission.delete normally resets it on session
    -- teardown, but if delete fails to fire (crash recovery, abnormal
    -- shutdown) the flag could carry stale "true" into the next session
    -- and skip the legitimate first-sync suppression.
    RmFmAvailability._initialSyncSeen = false

    RmFarmlandMarket.updateAllFarmlandPrices()
    RmFmAvailability.initialize()
    -- A loaded save can carry a listed farmyard; The Contractor's saved farmers are loaded by now
    RmFmAvailability.delistFarmerYards()
    RmNegotiationManager.ensureListedProfiles()

    -- Host post-load rehydrate of the local watchlist cache. The savegame
    -- load already populated RmWatchlistStore.byFarm; push the local farm's
    -- subset into RmWatchlistUI.watched so the dialog sees persisted state
    -- on first open without a network round-trip.
    if g_server ~= nil then
        local farmId = RmWatchlistUI._localFarmId()
        if farmId ~= nil then
            local ids = RmWatchlistStore.pruneStaleSubset(farmId)
            RmWatchlistUI.replaceFromSync(ids)
            Log:debug("Watchlist host rehydrate: %d entries for farmId=%d", #ids, farmId)
        else
            -- Diagnostic: if a player reports their watchlist appears empty
            -- after load, this line in the log is the smoking gun (e.g.
            -- spectator host, dedicated server, or getFarmId not yet bound).
            Log:warning("Watchlist host rehydrate skipped: _localFarmId returned nil; UI cache stays empty until a sync arrives")
        end
    end

    Log:info("FarmlandMarket initialization complete")
end

local function onDeleteMap()
    Log:debug("Cleaning up FarmlandMarket")

    -- Unsubscribe from day change events
    g_messageCenter:unsubscribe(MessageType.DAY_CHANGED, RmFarmlandMarket)
    g_messageCenter:unsubscribe(
        MessageType.SETTING_CHANGED[GameSettings.SETTING.USE_COLORBLIND_MODE],
        RmFarmlandMarket
    )

    -- Reset color blind mode state
    RmFarmlandMarket.isColorBlindMode = false

    -- Clean up availability state
    RmFmAvailability.reset()

    -- Reset the watchlist for-sale notification gate so a reconnect starts
    -- with a clean first-sync-is-silent posture.
    RmFmAvailability._initialSyncSeen = false

    -- Clean up watchlist server master so the next save load starts fresh.
    -- The local cache (RmWatchlistUI.watched) is wiped by RmWatchlistUI's
    -- own BaseMission.delete hook.
    RmWatchlistStore.reset()

    -- Clean up negotiation dialog
    local dialog = RmNegotiationDialog.getInstance()
    if dialog ~= nil then
        dialog:reset()
    end

    -- Remove console commands
    removeConsoleCommand("fmList")
    removeConsoleCommand("fmInspect")
    removeConsoleCommand("fmAvail")
    removeConsoleCommand("fmTestDialog")

    -- Clear cached data
    RmFarmlandMarket.priceData = {}
end

-- Hook into map loading completion (early init: console commands, settings)
BaseMission.loadMapFinished = Utils.appendedFunction(
    BaseMission.loadMapFinished,
    onLoadMapFinished
)

-- Hook into mission start (farmlands and fields fully loaded)
FSBaseMission.onStartMission = Utils.appendedFunction(
    FSBaseMission.onStartMission,
    onStartMission
)

-- Hook into map cleanup
BaseMission.delete = Utils.appendedFunction(
    BaseMission.delete,
    onDeleteMap
)

-- Hook into savegame load
Mission00.loadItemsFinished = Utils.appendedFunction(
    Mission00.loadItemsFinished,
    loadFromSavegame
)

-- Hook into savegame save
FSCareerMissionInfo.saveToXMLFile = Utils.appendedFunction(
    FSCareerMissionInfo.saveToXMLFile,
    saveToSavegame
)

-- Hook into ownership changes to refresh map display (deferred to next frame)
FarmlandManager.setLandOwnership = Utils.appendedFunction(
    FarmlandManager.setLandOwnership,
    function(_, _, _, isFromSavegame)
        if not isFromSavegame then
            Timer.createOneshot(0, RmFarmlandMarket.refreshMapDisplay)
        end
    end
)

-- Hook into initial client state sync (send availability + watchlist subset
-- to joining clients). RmFmSettings.setupHooks installs a separate hook for
-- settings sync; this hook covers availability and watchlist together.
FSBaseMission.sendInitialClientState = Utils.appendedFunction(
    FSBaseMission.sendInitialClientState,
    function(_, connection)
        if g_server ~= nil then
            RmFmAvailability.sendInitialClientState(connection)
            RmWatchlistStore.sendInitialClientState(connection)
        end
    end
)

Log:info("FarmlandMarket mod loaded (v%s)",
    g_modManager:getModByName(RmFarmlandMarket.modName).version)
