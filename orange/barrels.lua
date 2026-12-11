-- Read the game's per-owner BOMB group. Never create or move a game object.
local Barrels = {}

local function static(t, name, ...)
    return assert(sdk.find_type_definition(t):get_method(name),name):call(nil,...)
end

local function enum(t, label)
    return sdk.find_type_definition(t):get_field(label):get_data(nil)
end

local function list_member(obj, field)
    local list=obj:get_field(field)
    if not list then list=obj:call("get_"..field) end
    return assert(list,field)
end

local function size(list)
    local count=list:call("get_Count")
    assert(type(count)=="number" and count>=0 and count<=256,"Unreadable gimmick list length")
    return count
end

local function position(manager, uid, id)
    local gm=manager:call("findGimmick_UniqueIndex",uid)
    if not gm or gm:call("get_UniqueIndex")~=uid then return nil end
    local holder=gm:call("get_ContextHolder") or gm:get_field("_ContextHolder")
    local ctx=holder and holder:call("get_Gimmick")
    if not ctx or ctx:call("get_GmID")~=id then return nil end
    local go=gm:call("get_GameObject")
    local tr=go and go:call("get_Transform")
    local p=tr and tr:call("get_Position")
    return p and {x=p.x,y=p.y,z=p.z} or nil
end

local function read(obs)
    local pm=sdk.get_managed_singleton("app.PlayerManager")
    local player=pm and pm:call("getMasterPlayer")
    local hunter=player and player:call("get_Character")
    assert(hunter,"Local hunter unavailable")
    local item=hunter:call("get_Item")
    local allowed=item and item:call("canPutBomb()")
    if type(allowed)=="boolean" then obs.barrel_can_place=allowed end
    local owner=static("app.TargetAccessKeyUtil","makeTargetAccessKey(app.CharacterBase)",hunter)
    assert(owner and owner:call("get_Valid")==true,"Hunter key unavailable")
    local manager=assert(sdk.get_managed_singleton("app.GimmickManager"))
    local counter=manager:call("get_CountManager") or manager:get_field("_CountManager")
    local groups=list_member(assert(counter,"No gimmick counter"),"_GimmickCountList")
    local bomb=enum("app.GimmickDef.COUNT_MANAGE_GROUP","BOMB")
    local by_gm={}
    for kind, symbol in pairs({mega_barrel_bomb="ITEM_0223",large_barrel_bomb="ITEM_0013"}) do
        local id=static("app.GimmickUtil","getBombID(app.ItemDef.ID)",enum("app.ItemDef.ID",symbol))
        assert(type(id)=="number" and id>=0 and not by_gm[id],"Unresolved barrel type")
        by_gm[id]=kind
    end
    local found,owned,seen=false,{},{}
    for i=0,size(groups)-1 do
        local group=assert(groups:call("get_Item",i))
        local group_id=group:call("get_Group") or group:get_field("_Group")
        assert(type(group_id)=="number","Unreadable group")
        if group_id==bomb then
            found=true
            local placed=list_member(group,"_GimmickList")
            for j=0,size(placed)-1 do
                local holder=assert(placed:call("get_Item",j))
                local ctx=assert(holder:call("get_Gimmick"))
                local key=ctx:call("get_RequestSetOwnerKey")
                assert(key and key:call("get_Valid")==true,"Unresolved placed-bomb owner")
                local own=key:call("Equals(app.TARGET_ACCESS_KEY)",owner)
                assert(type(own)=="boolean","Unresolved owner equality")
                if own then
                    local uid,id=ctx:call("get_UniqueIndex"),ctx:call("get_GmID")
                    assert(type(uid)=="number" and uid>=0 and type(id)=="number","Unreadable placed bomb")
                    if not seen[uid] then
                        seen[uid]=true
                        local ok,p=pcall(position,manager,uid,id)
                        owned[#owned+1]={uid=uid,gm_id=id,kind=by_gm[id] or "other_bomb",
                            position=ok and p or nil}
                    end
                end
            end
        end
    end
    assert(found,"BOMB group not initialized")
    table.sort(owned,function(a,b)return a.uid<b.uid end)
    obs.barrel_entities,obs.barrel_owned_count=owned,#owned
    obs.barrel_feedback="owned_bomb_group"
end

function Barrels.sample(obs)
    obs.barrel_can_place,obs.barrel_entities,obs.barrel_owned_count=nil,nil,nil
    if obs.loading or not obs.player_ready then obs.barrel_feedback="player_unavailable";return end
    local ok,err=pcall(read,obs)
    if not ok then obs.barrel_feedback=tostring(err) end
end

return Barrels
