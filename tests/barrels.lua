package.path="./?.lua;"..package.path
local B=require("orange.barrels")
local function object(methods,fields)
    return {call=function(_,k,...)return methods[k](...)end,
        get_field=function(_,k)return (fields or {})[k]end}
end
local function val(v)return function()return v end end
local function list(values)
    return object({get_Count=val(#values),get_Item=function(i)return values[i+1]end})
end
local function key(id)
    return {id=id,call=function(_,n,other)
        if n=="get_Valid" then return id~=nil end
        if n=="Equals(app.TARGET_ACCESS_KEY)" then return other.id==id end
    end}
end
local function holder(uid,id,owner)
    return object({get_Gimmick=val(object({get_UniqueIndex=val(uid),get_GmID=val(id),get_RequestSetOwnerKey=val(key(owner))}))})
end
local placement=true
local player=object({get_Item=val(object({["canPutBomb()"]=function()return placement end}))})
local actor=object({getMasterPlayer=val(object({get_Character=val(player)}))})
local scene={holder(3,200,9),holder(4,201,8),holder(2,201,9)}
local function gimmicks()
    local groups=list({object({get_Group=val(7)},{_GimmickList=list(scene)})})
    return object({get_CountManager=val(object({},{_GimmickCountList=groups})),findGimmick_UniqueIndex=val(nil)})
end
local ids={BOMB=7,ITEM_0223=196,ITEM_0013=14}
sdk={get_managed_singleton=function(n)return n=="app.PlayerManager" and actor or gimmicks() end,
    find_type_definition=function(t)return {get_field=function(_,k)return {get_data=val(ids[k])}end,
        get_method=function(_,k)return {call=function(_,_,id)
            if t=="app.TargetAccessKeyUtil" then return key(9) end
            if t=="app.GimmickUtil" then return id==196 and 200 or 201 end
        end}end}end}
local o={player_ready=true}
B.sample(o)
assert(o.barrel_can_place==true and o.barrel_owned_count==2)
assert(o.barrel_entities[1].uid==2 and o.barrel_entities[1].kind=="large_barrel_bomb")
assert(o.barrel_entities[2].uid==3 and o.barrel_entities[2].kind=="mega_barrel_bomb")
scene={};placement=false;B.sample(o)
assert(o.barrel_can_place==false and o.barrel_owned_count==0)
scene={holder(3,200,nil)};B.sample(o)
assert(o.barrel_owned_count==nil and o.barrel_entities==nil and o.barrel_can_place==false)
o.loading=true;B.sample(o);assert(o.barrel_can_place==nil and o.barrel_feedback=="player_unavailable")
print("Barrels: typed local-player entities, other owners, empty, unknown and stale-state guards passed")
