-- Only select an item while the Seikret is already auto-navigating.
-- A missed selection never extends the ride or postpones a dismount.
local Edge=require("orange.sharpness")
local R={}
function R.pilot(c,o)
    return c.config and c.config.input_backend=="gamepad" and o.quest_id==450
        and o.target_profile=="rey_dau" and o.target_id==23 and o.target_legendary==2
end
function R.long_flight(c,o)
    -- 32add4 L10090..10121: nearly 40 s of continuous pursuit. The
    -- separation stayed at 100-125 m because both actors were moving.
    return R.pilot(c,o) and Edge.travel(o,true) and o.target_found and (o.distance or 0)>=104
        and (o.action_name or ""):match("^app%.Em0156_00Action[%.%+]cDyingGlide$")~=nil
        and (o.body_attack_shapes or 0)==0 and not o.ground_events and not o.beam_events
        and not (o.enemy_intent and (o.enemy_intent.change_requested or o.enemy_intent.next_name))
end
local function eligible(c,o,t)
    local h=(o.hunter_action_name or ""):match("([%w_]+)$")
    return R.pilot(c,o) and o.playing and o.target_found and o.target_unique_index
        and Edge.travel(o,true) and (o.distance or 0)>95
        and not (o.item_pending or o.prone or o.damage_action or o.loading or o.ending or o.result
            or o.guard_active or c.sharpen_select or c.sharpening or c.rescue or c.wake and c.wake.run)
        and (o.health_ratio or 0)>.58 and (not c.reserve_edge or t>c.reserve_edge)
        and (h=="cPorterRideDash" or h=="cPorterRideRun")
        and not (c.config.items and c.config.items.might_seed==false)
        and ((o.inventory or {}).might_seed or 0)>0 and (o.buffs or {}).seed==0
end

function R.reset(c)
    c.seed_cursor,c.seed_resume=nil,nil
end
local function resume(c,o,t)
    local j=c.seed_resume
    return j and t>=j.after and t<j.expiry and j.uid==o.target_unique_index
        and j.owner==o.target_object_address and o.mounted and o.mount_navigating
end
function R.can_start(c,o,t)
    return eligible(c,o,t) and (o.distance>=151 or R.long_flight(c,o)) and o.distance<=330
        and (t>=(c.seed_after or 0) or resume(c,o,t)) and not c.seed_cursor and c:can_use(o,"might_seed",t)
end
function R.step(c,o,t,cursor,intent,detail)
    local j=c.seed_cursor
    local go=intent and intent.riding_seed
    if not j and go and R.can_start(c,o,t) then
        local prior=resume(c,o,t) and c.seed_resume
        j={uid=o.target_unique_index,owner=o.target_object_address,steps=prior and prior.steps or 0,
            next=t,expiry=prior and prior.expiry or t+5.55,resumed=prior~=nil and prior~=false}
        c.seed_resume=nil
        c.seed_cursor=j
        c.seed_after=t+45
    end
    if not j then return end
    if not eligible(c,o,t) or j.uid~=o.target_unique_index or j.owner~=o.target_object_address
        or t>j.expiry or j.steps>=30 or not go and (intent or detail~="riding to target") then
        c.seed_cursor=nil
        o.ride_seed={state="yield",steps=j.steps}
        -- be0595 L3471 and L9496. Navigation flickered false for one
        -- observation. Release LB immediately. A single restart is valid
        -- only on the same uninterrupted travel budget with fresh reads.
        if not j.resumed and o.mounted and o.mount_navigating==false and (o.distance or 0)>=151
            and o.target_unique_index==j.uid and o.target_object_address==j.owner
            and not intent and detail=="riding to target" and t<j.expiry-.52 and j.steps<27 then
            c.seed_resume={uid=j.uid,owner=j.owner,after=t+.23,expiry=j.expiry,steps=j.steps}
        end
        return
    end
    if t<j.next then return true,nil,"read" end
    local ok,id,wanted,usable=pcall(cursor,"might_seed")
    if not ok or type(id)~="number" or type(wanted)~="number" then
        c.seed_cursor=nil
        return true,nil,"unreadable"
    end
    o.ride_seed={selected=id,wanted=wanted,usable=usable,steps=j.steps,resumed=j.resumed or nil}
    if id~=wanted then
        if j.first and j.changed and id==j.first then c.seed_cursor=nil;return true,nil,"absent" end
        j.first=j.first or id
        if j.first~=id then j.changed=true end
        j.match=nil
        j.steps,j.next=j.steps+1,t+.158
        return true,{action="next_item"},"select"
    end
    if usable~=true or j.match~=id then
        j.match=usable and id or nil
        j.next=t+.105
        j.wait=(j.wait or 0)+1
        if j.wait>5 then c.seed_cursor=nil end
        return true,nil,"verify"
    end
    c.seed_cursor=nil
    return true,{action="use_selected",duration=.12,item="might_seed"},"use"
end
return R
