-- Resolve the selected quest's single large monster without iterating the
-- entire streaming roster. All IDs are normal game enums, not fixed hashes.
local T = {}
local function call(o, k, ...)
    if type(o)~="userdata" and type(o)~="table" then return end
    local ok,v=pcall(o.call,o,k,...)
    if ok then return v end
end
local function valid(v)
    return type(v)=="number" and v>=0
end
local function fieldpair(em,b,name)
    local v=call(em,name)
    if v==nil then return call(b,name) end
    return v
end
function T.inspect(info)
    if not info then return end
    local holder=call(info,"get_Context")
    local em=call(holder,"get_Em")
    local b=call(info,"get_Browser")
    local obj=call(info,"get_Object")
    return {species=fieldpair(em,b,"get_EmID"),legendary=fieldpair(em,b,"get_LegendaryID"),
        role=fieldpair(em,b,"get_RoleID"),uid=fieldpair(em,b,"get_UniqueIndex"),
        story=fieldpair(em,b,"get_StoryTargetID"),main=call(em,"get_IsMainTarget"),
        boss=fieldpair(em,b,"get_IsBoss"),address=obj and tostring(obj:get_address())},
        holder,em,b
end
function T.compatible(c,g)
    return c and g and c.species==g.enemy_id and c.boss~=false
        and (not g.training_only or (valid(c.uid) and (not valid(g.legendary_id) or c.legendary==g.legendary_id)))
        and not (valid(c.legendary) and valid(g.legendary_id) and c.legendary~=g.legendary_id)
        and not (valid(c.role) and valid(g.role_id) and c.role~=g.role_id)
end
function T.matches_instance(c,uid,address)
    if valid(uid) and valid(c.uid) then return c.uid==uid end
    return address~=nil and c.address==address
end
local function count(list)
    if not list then return end
    local ok,n=pcall(function()return list:get_size()end)
    if not ok or type(n)~="number" then n=call(list,"get_Count") end
    if type(n)=="number" and n>=0 and n<=16 then return n end
end
local function at(list,i)
    local ok,v=pcall(function()return list:get_element(i)end)
    if ok and v then return v end
    return call(list,"get_Item",i)
end
local function assigned_uids(director,goal)
    local list=call(director,"getQuestTargetEmBrowsers")
    local n=count(list)
    local result={}
    for i=0,(n or 0)-1 do
        local b=at(list,i)
        local c={uid=call(b,"get_UniqueIndex"),species=call(b,"get_EmID"),role=call(b,"get_RoleID"),
                 legendary=call(b,"get_LegendaryID"),boss=call(b,"get_IsBoss")}
        if valid(c.uid) and T.compatible(c,goal) then result[c.uid]=true end
    end
    return result
end
function T.find(goal, uid, address, director)
    if not goal or not valid(goal.enemy_id) then return nil end
    local manager=sdk.get_managed_singleton("app.EnemyManager")
    local locked=valid(uid) or address~=nil
    if valid(uid) then
        local info=call(manager,"findEnemy_UniqueIndex(System.Int32)",uid)
        local c=T.inspect(info)
        if T.compatible(c,goal) and T.matches_instance(c,uid,address) then
            return info,"tracked_instance"
        end
    end
    local list=call(manager,"findEnemyList_EmID(app.EnemyDef.ID)",goal.enemy_id)
    local n=count(list)
    if not n then return end
    local assigned=assigned_uids(director,goal)
    local has_assigned=next(assigned)~=nil
    local best, proof, best_priority, ties=nil,nil,0,0
    local diagnostic={}
    for i=0,n-1 do
        local info=at(list,i)
        local c,_,_,b=T.inspect(info)
        if T.compatible(c,goal) then
            diagnostic[#diagnostic+1]=c
            local priority,reason=0,nil
            if locked then
                if T.matches_instance(c,uid,address) then priority,reason=5,"tracked_instance" end
            elseif has_assigned then
                if valid(c.uid) and assigned[c.uid] then priority,reason=4,"director_uid" end
            else
                local key=call(b,"get_ThisTargetAccessKey")
                local own
                if call(key,"get_Valid")==true then own=call(director,"isQuestTarget(app.TARGET_ACCESS_KEY)",key) end
                if own==true then priority,reason=3,"director_target" end
                local marker=c.main==true or (valid(goal.story_target_id) and goal.story_target_id>0 and c.story==goal.story_target_id)
                if priority==0 and marker and (own~=false or goal.asset_id=="600100") then
                    priority,reason=2,"main_target"
                end
                -- The pilot's shipped layout and first live hunt established
                -- this fallback while remote target markers were unavailable.
                if priority==0 and goal.asset_id=="600100" and goal.enemy_symbol=="EM0156_00_0"
                    and goal.legendary=="KING" and c.legendary==goal.legendary_id then
                    priority,reason=1,"unique_quest_species_and_rank"
                end
            end
            if priority>best_priority then
                best,proof,best_priority,ties=info,reason,priority,1
            elseif priority>0 and priority==best_priority then ties=ties+1 end
        end
    end
    if ties~=1 then return nil,nil,diagnostic,n end
    return best,proof,diagnostic,n
end
return T
