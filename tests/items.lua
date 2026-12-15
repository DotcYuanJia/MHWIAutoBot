-- Ordinary item request. A void return confirms dispatch; the game can still
-- interrupt the use, so the caller separately observes the actual effect.
local ids = {ITEM_0000=1, ITEM_0001=2, ITEM_0003=4, ITEM_0007=8, ITEM_0152=125,
    ITEM_0019=20,
    ITEM_0194=167, ITEM_0196=169, ITEM_0202=175, ITEM_0223=196, ITEM_0013=14,
    ITEM_0004=5, ITEM_0010=11, ITEM_0204=177}
local stock, usable, has_hunter, has_gui = 3, true, true, true
local issued, counts, inspected_types = {}, 0, 0
local throw = false
local can_place,drawn=false,false
local player = {call=function(_, method, id)
    if method=="get_Item" then return {call=function(_,name) assert(name=="canPutBomb()");return can_place end} end
    if method=="get_IsWeaponOn" then return drawn end
    assert(method=="canUseItem(app.ItemDef.ID)" and type(id)=="number")
    return usable
end}
local manager = {call=function(_, method)
    assert(method=="getMasterPlayer()")
    if has_hunter then return {call=function(_, name) assert(name=="get_Character()"); return player end} end
end}
local gui = {call=function(_, method, id)
    assert(method=="requestUseItem(app.ItemDef.ID)")
    if throw then error("engine refused request") end
    issued[#issued+1] = id
end}
sdk = {}
function sdk.get_managed_singleton(t)
    if t=="app.PlayerManager" then return manager end
    assert(t=="app.GUIManager")
    if has_gui then return gui end
end
function sdk.find_type_definition(t)
    inspected_types = inspected_types+1
    if t=="app.ItemUtil" then return {get_method=function(_, method)
        assert(method=="getItemNum(app.ItemDef.ID, app.ItemUtil.STOCK_TYPE)")
        return {call=function(_, instance, id, loc)
            assert(instance==nil and type(id)=="number" and loc==0)
            counts=counts+1
            return stock
        end}
    end} end
    local f = t=="app.ItemDef.ID" and ids or t=="app.ItemUtil.STOCK_TYPE" and {POUCH=0}
    assert(f)
    return {get_field=function(_, symbol) assert(f[symbol]~=nil);return {get_data=function()return f[symbol]end} end}
end
local items=require("orange.items")
local sent,detail,ev=items.quick_use("dust_of_life")
assert(sent and detail and ev.route=="native_gui_item_request" and ev.executed)
assert(ev.item_id==177 and ev.before==3 and issued[1]==177 and stock==3 and counts==1)
local bindings=inspected_types
assert(items.use("max_potion") and issued[2]==4 and inspected_types==bindings)
stock=0; sent,detail,ev=items.quick_use("dust_of_life");assert(not sent and ev.before==0 and not ev.executed)
stock=nil;sent,detail,ev=items.quick_use("lifepowder");assert(not sent and ev.before==nil and not ev.executed)
stock=3;usable=false;assert(not items.use("potion"))
usable=true;has_hunter=false;assert(not items.quick_use("dust_of_life"))
has_hunter=true;has_gui=false;assert(not items.quick_use("dust_of_life"))
has_gui=true;throw=true;sent,detail,ev=items.quick_use("dust_of_life");assert(not sent and not ev.executed and detail:find("engine refused"))
assert(not items.quick_use("unknown") and #issued==2)
throw=false
assert(not items.quick_use("mega_barrel_bomb"))
can_place,drawn=true,true
assert(not items.quick_use("large_barrel_bomb"))
drawn=false
assert(items.quick_use("mega_barrel_bomb") and issued[#issued]==196)
assert(items.quick_use("large_barrel_bomb") and issued[#issued]==14)
for name,id in pairs({ancient_potion=5,dust_of_life=177,lifepowder=11}) do
    local ok,_,evidence=items.quick_use(name)
    assert(ok and evidence.item_id==id and issued[#issued]==id and evidence.before==stock)
end
print("Native single-dispatch item identity, telemetry, stock, action and exception gates passed")
