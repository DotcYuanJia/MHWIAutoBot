-- Read the *equipped* palette, never the stored shortcut presets.
-- This module reads only when a use is requested. It never edits a slot.
local R={}
local Items=require("orange.items")
local Stow=require("orange.stow")
local heals={potion=true,mega_potion=true,max_potion=true,ancient_potion=true,lifepowder=true,dust_of_life=true}
R.heals=heals
local point={{-1,-1},{0,-1},{1,-1},{-1,0},{1,0},{-1,1},{0,1},{1,1}}
local direction={[-1]={[-1]="up_left",[0]="left",[1]="down_left"},
                 [0]={[-1]="up",[1]="down"},[1]={[-1]="up_right",[0]="right",[1]="down_right"}}
local function field(o,k)
    if o then return o:get_field(k) end
end
local function symbol(name,k)
    local t=sdk.find_type_definition(name)
    local f=t and t:get_field(k)
    if f then return f:get_data(nil) end
end
-- CurrentIndex can carry more than one device's page (1024 observed).
-- Ask the game for the PAD value, never mask an unverified bit range.
local function pad_index(pallet)
    local kind=symbol("app.ItemDef.PALLET_TYPE","PAD")
    local t=sdk.find_type_definition("app.savedata.cShortcutPalletParam")
    if type(kind)~="number" or not t then return end
    for _,method in ipairs({"getCurrentIndex","get_CurrentIndex","getCurrentPalletIndex","getSelectIndex"}) do
        local f=t:get_method(method.."(app.ItemDef.PALLET_TYPE)")
        if f then
            local ok,v=pcall(f.call,f,pallet,kind)
            if ok and type(v)=="number" and v%1==0 and v>=0 and v<=7 then return v,method end
        end
    end
end
local function read(name)
    local save=sdk.get_managed_singleton("app.SaveDataManager"):call("getCurrentUserSaveData")
    local data=save:call("get_Item") or field(save,"_Item")
    local pallet=field(data,"_ShortcutPallet")
    local pages=field(pallet,"_ShortcutData")
    local count=pages:get_size()
    if count~=8 then return end
    local opt=sdk.find_type_definition("app.OptionUtil"):get_method("getOptionValue(app.Option.ID)")
    local function option(key)
        local id=symbol("app.Option.ID",key)
        if id then return opt:call(nil,id) end
    end
    local raw=field(pallet,"CurrentIndex")
    local ok,index,method=pcall(pad_index,pallet)
    if not ok or not method then index,method=raw,"field" end
    local view={current=index,raw=raw,index_source=method,pages={},decision=option("CONTROL_CUSTOM_SC_DECISION"),
        origin=option("CONTROL_CUSTOM_SC_TYPE"),layout=option("DKEY_AND_BUTTON_OP"),
        swap=option("REPLACEMENT_L1_R1"),id=Items.id(name),
        health=symbol("app.Menu.ID_Fixed","MENU_0103")}
    for page=0,count-1 do
        local cells=field(pages:get_element(page),"_Items")
        if cells and cells:get_size()==12 then
            local slots={}
            for index=0,11 do
                local x=cells:get_element(index)
                slots[index+1]={kind=field(x,"Type"),value=field(x,"Value")}
            end
            view.pages[page+1]=slots
        end
    end
    return view
end

local function whole(x,lo,hi)
    return type(x)=="number" and x%1==0 and x>=lo and x<=hi
end
local function select_page(v,target)
    if v.layout~=0 and v.layout~=3 or v.origin~=0 and v.origin~=1 then return end
    local here,want=point[v.current+1],point[target+1]
    local dx,dy=want[1],want[2]
    if v.origin==0 then dx,dy=dx-here[1],dy-here[2] end
    -- A diagonal in the field opened the Seikret pouch instead of a
    -- palette. Never let autonomous item use issue an unverified D-pad
    -- chord, even if the item press itself would have been guarded.
    if math.abs(dx)+math.abs(dy)==1 then return direction[dx][dy] end
end

local function locate(v,name,allow_auto,page)
    local slots=v.pages[page+1]
    if not slots or #slots~=12 then return end
    local n,slot,auto=0,nil,nil
    local ended=false
    for index,x in ipairs(slots) do
        if x.kind==-1 then ended=true
        else
            if ended or not whole(x.kind,0,8) or not whole(x.value,0,2147483647) then return end
            n=n+1
            if x.kind==0 and x.value==v.id then slot=index-1 end
            -- Menu values and inventory values belong to different enums.
            if allow_auto and heals[name] and x.kind==2 and v.health==105 and x.value==v.health then auto=index-1 end
        end
    end
    if n<2 or not (slot or auto) then return end
    local arrow=page~=v.current and select_page(v,page) or nil
    if arrow and (v.mounted or v.in_hunt) then return end
    if page~=v.current and not arrow then return end
    return {name=name,page=page,current=v.current,slot=slot or auto,size=n,arrow=arrow,
        confirm=v.decision==0 and "release" or "click",auto=not slot or nil,
        kind=slot and 0 or 2,value=slot and v.id or v.health}
end

function R.select(v,name,allow_auto)
    if not v or not whole(v.current,0,7) or v.swap~=0 or not whole(v.decision,0,1)
        or not whole(v.id,1,2147483647) or not v.pages then return end
    local at=locate(v,name,allow_auto,v.current)
    if at and not at.auto then return at end
    for page=0,7 do
        if page~=v.current then
            local hit=locate(v,name,allow_auto,page)
            if hit and not hit.auto then return hit end
            at=at or hit
        end
    end
    return at
end

-- Optional camp inspection. Report only the supported actions and
-- controls. Never log user-created names or unrelated shortcuts.
function R.inspect()
    local ok,info=pcall(function()
        local v=read("max_potion")
        if not v then return end
        local result={current=v.current,raw=v.raw,index_source=v.index_source,decision=v.decision,origin=v.origin,
            layout=v.layout,swap=v.swap,routes={}}
        if not whole(v.current,0,7) then
            local getters={}
            pcall(function()
                for _,method in ipairs(sdk.find_type_definition("app.savedata.cShortcutPalletParam"):get_methods()) do
                    local k=method:get_name()
                    if k:match("^get") then getters[#getters+1]=k end
                end
            end)
            result.readers=getters
        end
        for _,name in ipairs({"max_potion","ancient_potion","lifepowder","dust_of_life","mega_potion",
            "potion","whetstone","mega_barrel_bomb","large_barrel_bomb"}) do
            v.id=Items.id(name)
            local entry=R.select(v,name,true)
            if entry then result.routes[name]=entry end
        end
        return result
    end)
    return ok and info or {unavailable=true}
end

function R.clear(c)
    if c then c.radial_queue=nil end
end
local function safe(o,name)
    if not o.playing or not o.target_found or not o.target_unique_index or not o.target_object_address
        or o.damage_action or o.prone or o.drawn~=false or o.loading or o.ending or o.result
        or o.slinger_aim_active or o.guard_active or o.focus_active or (o.health_ratio or 0)<=0
        or (Stow.lock(o) or 0)>0 or o.ground_escape or o.storm or o.rey_spark_frame
        or o.beam_risk or o.rail_escape or o.body_attack_read_error or (o.body_attack_shapes or 0)>0
        or (o.hit_forecast and (o.hit_forecast.entry or o.hit_forecast.eta)) then return false end
    if heals[name] then return o.health_ratio<=.68 and ((o.inventory or {})[name] or 0)>0 end
    if name=="whetstone" then return o.mounted and o.mount_navigating and not o.sharpness_full end
    return (name=="large_barrel_bomb" or name=="mega_barrel_bomb") and o.mounted==false
        and o.wakeup and o.wakeup.stage=="verify" and o.barrel_can_place==true
end

local function route(c,o,now,name,allow_auto,reader)
    local job=c.radial_queue
    if job and (job.name~=name or job.uid~=o.target_unique_index or job.owner~=o.target_object_address
        or job.mounted~=o.mounted or now<job.at or now-job.at>.64) then
        R.clear(c)
        return nil,"cancel"
    end
    if not safe(o,name) then R.clear(c);return nil,"cancel" end
    if job and now-job.at<.205 then return nil,"wait" end
    local ok,v=pcall(reader or read,name)
    if ok and v then v.mounted,v.in_hunt=o.mounted,o.playing==true end
    local candidate=ok and R.select(v,name,allow_auto)
    if job then
        if not candidate or v.current~=job.page or candidate.page~=job.page or candidate.kind~=job.kind
            or candidate.value~=job.value or candidate.size~=job.size or candidate.slot~=job.slot
            or candidate.confirm~=job.confirm then
            if now-job.at<.37 then return nil,"wait" end
            R.clear(c)
            return nil,"fallback"
        end
        R.clear(c)
    end
    if not candidate then return nil,"fallback" end
    candidate.uid=o.target_unique_index
    candidate.at=now
    if candidate.arrow then
        candidate.owner,candidate.mounted=o.target_object_address,o.mounted
        c.radial_queue=candidate
        return candidate,"page"
    end
    return candidate,"use"
end

-- L/R assignment and the stick are checked at both ends of the bridge.
-- Controller arbitration still gives a fresh combat input precedence.
function R.order(c,o,now,name,primary,reader)
    o.radial,o.radial_status=nil,nil
    if not c.config or c.config.input_backend~="gamepad" then return nil,"fallback" end
    local auto=not (primary and primary.sprint and not o.mounted)
    for k in pairs(heals) do
        if c.config.items and c.config.items[k]==false then auto=false end
    end
    local choice,stage=route(c,o,now,name,auto,reader)
    o.radial_status=stage
    if not choice then return nil,stage end
    o.radial=choice
    local input={action=stage=="page" and "radial_page" or "radial_use",item=name,
        page=choice.page,slot=choice.slot,size=choice.size,confirm=choice.confirm,
        arrow=choice.arrow,auto=choice.auto,at=now}
    if primary and (primary.action=="approach" or primary.action=="strafe" or primary.action=="sprint") then
        input.direction,input.move_yaw,input.stick=primary.direction,primary.move_yaw,primary.stick
        input.moving,input.forward,input.sprint=true,primary.forward,primary.sprint
    end
    return input,stage
end
return R
