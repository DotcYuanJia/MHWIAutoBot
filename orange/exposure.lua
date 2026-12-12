-- Collect point evidence from the assigned enemy. The monster can expose
-- a temporary weak collider independently of its ordinary wound states.
local X={}
local function call(o,k,...)
    if not o then return nil end
    local ok,v=pcall(o.call,o,k,...)
    if ok then return v end
    return nil
end
local function count(t)
    if not t then return end
    local ok,n=pcall(function()return t:get_size() end)
    if not ok or type(n)~="number" then n=call(t,"get_Count") end
    if type(n)~="number" then n=call(t,"get_Length") end
    if type(n)~="number" then
        local counted,value=pcall(function()return #t end)
        if counted then n=value end
    end
    if type(n)=="number" and n>=0 and n<=256 then return n end
end
local function at(t,i)
    local ok,v=pcall(function()return t:get_element(i) end)
    if ok and v~=nil then return v end
    v=call(t,"get_Item",i)
    if v~=nil then return v end
    local found,item=pcall(function()return t[i] end)
    if found then return item end
end
local function integer(v)
    -- Scar keys come from the game list. They need not be small
    -- contiguous indices into the array of all configured scars.
    if type(v)=="number" and v>=0 and v<2147483647 and math.floor(v)==v then return v end
end
local function field(o,k)
    if not o then return nil end
    local ok,v=pcall(o.get_field,o,k)
    if ok then return v end
    return nil
end
local function valid(p,root)
    return p and type(p.x)=="number" and type(p.y)=="number" and type(p.z)=="number"
        and (p.x-root.x)^2+(p.y-root.y)^2+(p.z-root.z)^2<=30^2
end
function X.read(em,browser,head,root,raw,rey,add,enemy,owner)
    local s={weak=0,wounds=0}
    local same={}
    local function take(v,kind,k,via)
        local key=kind.."/"..tostring(k)
        local ok,good=pcall(valid,v,root)
        if not ok or not good or same[key] then return end
        same[key]=true
        local name=kind=="open_wound" and "wounds" or "weak"
        s[name]=s[name]+1
        s[name.."_source"]=via
        add(v,kind,k)
    end
    local weak=call(browser,"getActiveWeakPointPos")
    local kind=rey and "active_head" or "active_weak_point"
    s.native_count=count(weak)
    for i=0,math.min(s.native_count or 0,8)-1 do take(at(weak,i),kind,i,"active_positions") end
    if rey and s.weak==0 then
        local parts=call(em,"get_Parts")
        local ids=call(browser,"getActiveWeakPointIndexList") or call(parts,"getActiveWeakPointIndexList")
        s.indices=count(ids)
        for i=0,math.min(s.indices or 0,8)-1 do
            local index=integer(at(ids,i))
            if index then
                local pos=call(browser,"getWeakPointPosList",index,true)
                for j=0,math.min(count(pos) or 0,4)-1 do
                    take(at(pos,j),kind,index,"active_index")
                end
                -- Rey has exactly one weak-point definition tied to Head.
                if s.weak==0 then take(head,kind,index,"active_index_head") end
            end
        end
        if s.weak==0 then
            local list=call(parts,"get__WeakPointParts")
            s.collider_count=count(list)
            if s.collider_count==1 then
                s.collider=call(at(list,0),"isColEnable")
                if s.collider==true then take(head,kind,0,"active_collider") end
            end
        end
    end
    if raw==nil then return s end
    local wounds=call(browser,"getScarIndexListFromState",raw)
    s.raw_count=count(wounds)
    local function add_scar(k,source)
        if not k then return end
        local state=call(browser,"getScarState",k)
        s.first_key,s.first_state=s.first_key or k,s.first_state or state
        if state~=nil and state~=raw then return end
        local p=call(browser,"getScarPos",k)
        local ok,good=pcall(valid,p,root)
        if ok and good then take(p,"open_wound",k,source);return end
        local matrix=call(browser,"getScarWorldMatrix",k)
        local converted,v=pcall(function()return matrix[3] end)
        if converted then take(v,"open_wound",k,"scar_matrix") end
    end
    for i=0,math.min(s.raw_count or 0,12)-1 do
        local key=at(wounds,i)
        s.key_type=type(key)
        add_scar(integer(key),"raw_list")
    end
    if rey and s.wounds==0 then
        local scar=call(em,"get_Scar")
        s.has_raw=call(browser,"isHasRawScar",false)
        if s.has_raw~=false or (s.raw_count or 0)>0 then
            local list=call(scar,"get_ScarParts") or call(scar,"get__ScarParts")
            s.scar_count=count(list)
            for i=0,math.min(s.scar_count or 0,32)-1 do
                local part=at(list,i)
                if call(part,"get_State")==raw and call(part,"get_IsEnableColliderState")==true
                    and call(part,"get_IsForceDisableCollision")~=true then
                    local k=integer(call(part,"get_ScarIndex"))
                    add_scar(k,"live_scar")
                end
            end
        end
    end
    -- 727f67 at 603.34 s: the browser reported one RAW wound but its
    -- list yielded no usable world point. Read that same monster's
    -- live scar components, never substitute the nearest ordinary foot.
    if rey and enemy and s.wounds==0 and (s.has_raw or (s.raw_count or 0)>0) then
        local manager=call(enemy,"get_ScarManager")
        local holders=call(manager,"get_ScarList") or call(manager,"get__ScarList")
        s.holders=count(holders)
        for i=0,math.min(s.holders or 0,48)-1 do
            local holder=at(holders,i)
            local part=call(holder,"get_Parts") or call(holder,"get__Parts")
            if part and call(part,"get_State")==raw and call(part,"get_IsForceDisableCollision")~=true then
                local components=call(holder,"get__ScarCompList") or field(holder,"_ScarCompList")
                s.raw_holders=(s.raw_holders or 0)+1
                s.holder_setup=call(holder,"isSetuped")
                s.holder_enabled=call(part,"get_IsEnableColliderState")
                s.holder_index=integer(call(part,"get_ScarIndex"))
                s.component_count=count(components) or call(holder,"get_ScarCompNum")
                local before=s.wounds
                for j=0,math.min(count(components) or 0,6)-1 do
                    local active=at(components,j)
                    local body=call(active,"get_Owner")
                    local verified=not body or not owner or body:get_address()==owner:get_address()
                    local entry=call(active,"get_Parts")
                    if verified and entry and call(entry,"get_State")==raw
                        and call(entry,"get_IsForceDisableCollision")==false
                        and call(entry,"get_IsEnableColliderState")~=false then
                        local k=integer(call(entry,"get_ScarIndex"))
                        if k then take(call(active,"get_Pos"),"open_wound",k,"scar_component") end
                    end
                end
                -- Use only this enemy's initialized RAW holder. A center
                -- indicates a wound position, not a focus-strike receipt.
                if before==s.wounds and s.holder_index and s.holder_setup==true
                    and call(part,"get_IsForceDisableCollision")==false then
                    local center=call(holder,"getCenterPos")
                    if center then take(center,"open_wound",s.holder_index,"scar_center") end
                    if before==s.wounds then
                        local points=call(holder,"getPosList")
                        s.holder_points=count(points)
                        for j=0,math.min(s.holder_points or 0,6)-1 do
                            take(at(points,j),"open_wound",s.holder_index,"scar_point")
                            if s.wounds>before then break end
                        end
                    end
                end
            end
        end
    end
    return s
end
return X
