-- Do not confuse the hostility accessor with the target of the current
-- command. The two actor categories may change during the same animation.
local T={}
-- Stable event assets and the runtime MissionID are different namespaces.
-- MissionID is resolved by Quest.resolve for this installation (609 here).
function T.event(asset)
    return asset=="600100" or asset=="650002"
end

-- This identity also works during loading and carving, when the living
-- target is unavailable. Only the old 450 traces may omit the asset.
function T.mission(o)
    if not o then return false end
    if o.selected_mission_id~=nil and o.selected_mission_id~=o.quest_id then return false end
    if o.quest_id==450 then return o.quest_asset_id==nil or o.quest_asset_id=="600100" end
    return o.quest_asset_id=="650002" and type(o.quest_id)=="number"
        and o.quest_id>0 and o.quest_id==o.selected_mission_id
end

function T.assigned(o)
    if not T.mission(o) then return false end
    if o.quest_id==450 then return true end
    return o.playing==true and o.target_id==23 and o.target_profile=="rey_dau"
        and o.target_legendary==2 and o.target_found==true and o.weapon_type==0
        and not (o.loading or o.ending or o.result or o.failed or o.success)
end

function T.observe(o,t)
    o.rey_attention=nil
    if not T.assigned(o) or o.target_id~=23 or o.target_legendary~=2 or o.target_profile~="rey_dau"
        or not o.target_found or not o.target_unique_index or not o.target_object_address then return end
    local a=o.rey_ai
    local cmd=a and a.main
    if not a or not cmd or a.state~=2 or a.table_id~=1 or a.move~=o.action_name
        or a.interrupt~=-1 or not a.at or t<a.at or t-a.at>.17 or (o.enemy_target_age or o.head_age or 1)>.18 then return end
    local cat,hero=o.enemy_target_category,o.targeting_player
    if type(hero)~="boolean" or type(cat)~="number" or not cmd.category then return end
    local same=cat==cmd.category
    local result={source=same and "module_and_command" or "retargeting",category=cat,command=cmd.category}
    if same then
        result.player=hero
        if type(o.hostile_target_is_player)=="boolean" then result.different=hero~=o.hostile_target_is_player end
    end
    o.rey_attention=result
end

function T.player(o)
    -- On disagreement do not assume the monster has turned away. Callers
    -- still have to check a real aim, collider or reaction window.
    if o.rey_attention then return o.rey_attention.player end
    return o.hostile_target_is_player
end
return T
