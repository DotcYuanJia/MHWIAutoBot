-- Names joined to app.ItemDef.ID by ItemData._RawName and the game's item.msg.
-- requestUseItem and getItemNum take the ordinary ID, not ID_Fixed.
local Items = {}
local symbols = {
    potion = "ITEM_0000",
    mega_potion = "ITEM_0001",
    max_potion = "ITEM_0003",
    ancient_potion = "ITEM_0004",
    lifepowder = "ITEM_0010",
    dust_of_life = "ITEM_0204",
    well_done_steak = "ITEM_0007",
    might_seed = "ITEM_0152",
    demondrug = "ITEM_0194",
    mega_demondrug = "ITEM_0196",
    demon_powder = "ITEM_0202",
    large_barrel_bomb = "ITEM_0013",
    mega_barrel_bomb = "ITEM_0223",
}

local ids, pouch_type, count_method

local function bind()
    if ids then return true end
    local id_type = sdk.find_type_definition("app.ItemDef.ID")
    local stock_type = sdk.find_type_definition("app.ItemUtil.STOCK_TYPE")
    local util = sdk.find_type_definition("app.ItemUtil")
    if not (id_type and stock_type and util) then return false end
    count_method = util:get_method("getItemNum(app.ItemDef.ID, app.ItemUtil.STOCK_TYPE)")
    local pouch_field = stock_type:get_field("POUCH")
    if not (count_method and pouch_field) then return false end
    pouch_type = pouch_field:get_data(nil)
    if type(pouch_type) ~= "number" then return false end
    local found = {}
    for name, symbol in pairs(symbols) do
        local field = id_type:get_field(symbol)
        local id = field and field:get_data(nil)
        if type(id) ~= "number" then return false end
        found[name] = id
    end
    ids = found
    return true
end

local function hunter()
    local manager = sdk.get_managed_singleton("app.PlayerManager")
    local player = manager and manager:call("getMasterPlayer()")
    return player and player:call("get_Character()")
end

local function pouch_count(id)
    local value = count_method:call(nil, id, pouch_type)
    if type(value) == "number" and value >= 0 then return value end
end

-- A missing key means the count could not be observed. Zero means an empty stack.
function Items.available()
    local counts = {}
    local ok, ready = pcall(function() return bind() and hunter() end)
    if not (ok and ready) then return counts end
    for name, id in pairs(ids) do
        local read, value = pcall(pouch_count, id)
        if read then counts[name] = value end
    end
    return counts
end

-- The same request used by the game UI. The training trial b9a4a9 observed
-- a Demon Powder buff while the hunter kept running; execution is still
-- confirmed per use by the caller from pouch and buff/health observations.
local function request(name, evidence)
    if not symbols[name] then return false, "Unknown item" end
    if not bind() then return false, "Item API unavailable" end
    local player = hunter()
    if not player then return false, "Hunter unavailable" end
    local id = ids[name]
    local count = pouch_count(id)
    evidence.item_id, evidence.before = id, count
    if count == nil then return false, "Pouch unreadable" end
    if count <= 0 then return false, "Pouch empty" end
    if player:call("canUseItem(app.ItemDef.ID)", id) ~= true then
        return false, "Hunter cannot use item now"
    end
    if name=="mega_barrel_bomb" or name=="large_barrel_bomb" then
        local handler=player:call("get_Item")
        evidence.can_place=handler and handler:call("canPutBomb()")
        if evidence.can_place~=true then return false,"Game does not permit barrel placement" end
        if player:call("get_IsWeaponOn")~=false then return false,"Sheathe before placing a barrel" end
    end
    local gui = sdk.get_managed_singleton("app.GUIManager")
    if not gui then return false, "Game UI unavailable" end
    gui:call("requestUseItem(app.ItemDef.ID)", id)
    evidence.executed = true
    return true, "Requested " .. name .. " via native GUI item request"
end

function Items.quick_use(name)
    local evidence = {item=name, route="native_gui_item_request", executed=false}
    local ok, sent, detail = pcall(request, name, evidence)
    if not ok then return false, tostring(sent), evidence end
    return sent, detail, evidence
end

function Items.use(name)
    local sent, detail = Items.quick_use(name)
    return sent, detail
end

-- The regular item bar can be read after each mouse wheel detent. This also
-- respects the user's pouch order and never assumes a numbered shortcut.
function Items.cursor(name)
    local wanted
    if name=="flash_pod" then
        local def=sdk.find_type_definition("app.ItemDef.ID")
        local field=def and def:get_field("ITEM_0014")
        wanted=field and field:get_data(nil)
    elseif name=="whetstone" then
        local def=sdk.find_type_definition("app.ItemDef.ID")
        local field=def and def:get_field("ITEM_0019")
        wanted=field and field:get_data(nil)
    elseif symbols[name] and bind() then wanted=ids[name] end
    if type(wanted)~="number" then return nil end
    local gui = sdk.get_managed_singleton("app.GUIManager")
    local index = sdk.find_type_definition("app.GUIID.ID"):get_field("UI020006"):get_data(nil)
    local bar = gui and gui:call("getGUI", index)
    if not bar and gui then
        local accessor = gui:get_field("_AccessorForGUIFlow")
        bar = accessor and accessor:call("getGUI", index)
    end
    if not bar and gui then
        local accessor = gui:call("get_GUI020006Accessor")
        local views = accessor and accessor:call("get_GUIs")
        if views then
            if views:get_type_definition():get_full_name() == "app.GUI020006" then
                bar = views
            else
                bar = views:call("get_Item", 0)
                if not bar then
                    local found, first = pcall(function() return views:get_element(0) end)
                    if found then bar = first end
                end
                if not bar then error("Item bar view type " .. views:get_type_definition():get_full_name()) end
            end
        end
    end
    assert(bar, "No active item bar")
    local selected = bar:call("get_SelectedItemId")
    if selected == nil then selected = bar:get_field("<SelectedItemId>k__BackingField") end
    local player = hunter()
    if type(selected) ~= "number" or not player then return nil end
    return selected, wanted, player:call("canUseItem(app.ItemDef.ID)",wanted)
end

return Items
