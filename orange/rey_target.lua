-- Do not confuse the hostility accessor with the target of the current
-- command. The two actor categories may change during the same animation.
local T={}
function T.observe(o,t)
    o.rey_attention=nil
    if o.quest_id~=450 or o.target_id~=23 or o.target_legendary~=2 or o.target_profile~="rey_dau"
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
