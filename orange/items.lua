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

-- A tool uses an ordinary item ID but does not consume a pouch stack.
function Items.id(name)
    if name=="whetstone" then
        local t=sdk.find_type_definition("app.ItemDef.ID")
        local f=t and t:get_field("ITEM_0019")
        return f and f:get_data(nil)
    end
    return bind() and ids[name]
end
-- Ordinary GUI request used only when a shortcut cannot be verified.
local function request(name, evidence)
    if name~="whetstone" and not symbols[name] then return false, "Unknown item" end
    if not bind() then return false, "Item API unavailable" end
    local player = hunter()
    if not player then return false, "Hunter unavailable" end
    local id = Items.id(name)
    if type(id)~="number" then return false,"Item ID unavailable" end
    local count = name~="whetstone" and pouch_count(id) or nil
    evidence.item_id, evidence.before = id, count
    if name~="whetstone" and count == nil then return false, "Pouch unreadable" end
    if count and count <= 0 then return false, "Pouch empty" end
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

return Items
