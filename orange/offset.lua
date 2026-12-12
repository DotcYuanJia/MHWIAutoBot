-- Great Sword only. The setup, the game-confirmed offset, entry into
-- the follow-up route and a subsequent hit are four different events.
local M={}
local short_tells={
    cHook={[261]=6,[262]=6},
    cHookLeftWing={[263]=6,[264]=6},
    cHookRightWing={[265]=6,[266]=6},
    cTurningBite={[201]=12,[202]=12},
}

function M.short_tell(o,move,delay)
    local moves=short_tells[move]
    local set=moves and moves[o.motion_id]
    -- A hook can cross the hunter en route to the Palico. Allow a
    -- non-targeted hook only with a close, reachable, frontal point.
    local point=o.aim_decision or {}
    local crossing=set==6 and o.hostile_target_is_player==false and point.ready
        and (point.distance or 99)<=3.6 and math.abs(point.relative or 180)<=36 and (o.health_ratio or 0)>=.70
        and math.abs(o.facing_bearing_deg or 180)<=30 and (o.head_facing_player_deg or 180)<=58
    if not set or o.target_profile~="rey_dau" or not o.target_found or o.quest_id~=450
        or o.motion_bank_id~=50 or not o.action_frame or o.action_frame<0
        or not o.target_unique_index or not delay or (o.hostile_target_is_player~=true and not crossing)
        or o.damage_action or o.prone or (o.guard_active and not o.just_guard_action) or o.mounted or o.rey_spark_frame
        or (o.health_ratio or 0)<.65 or (o.stamina_ratio or 0)<.3
        or math.abs(o.facing_bearing_deg or 180)>42 or (o.aim_age or 1)>.18
        or (o.aim_distance or 99)>6 or (o.distance or 99)>10 or (o.body_attack_shapes or 0)>0
        or (o.enemy_intent and o.enemy_intent.change_requested) then return end
    -- The hook windup ended around f46 before request 6 at ~f31.
    -- Turning bite uses a longer windup before request 12 at ~f21.
    -- 3319f3: release after .90 s reached the first hit at 1.267 s.
    local lead=(set==6 and 77 or 91)-o.action_frame
    local hold=(lead-22)/60
    local n=o.motion_leaf
    if n and n.bank==2 and n.tree_end then
        -- The live end includes blending. In 096685 the highest weighted
        -- bite node ended at 52 while the tree ended at 63.87.
        local low,high=set==6 and 44 or 50,set==6 and 66 or 94
        if n.tree_end<low or n.tree_end>high or n.tree_end<=o.action_frame then return end
        local speed=math.max(.90,math.min(1.25,o.motion_speed or 1))
        lead=(n.tree_end-o.action_frame+(set==6 and 29 or 21))/(speed*1.05)
        hold=(lead-25)/60
        if hold-delay<.66 or hold-delay>1.28 then return end
    elseif set==6 and n and n.bank==2 then
        local stop=({[219]=45,[221]=65,[222]=45,[224]=65})[n.id]
        if not stop or not n.finish or math.abs(n.finish-stop)>1 or not n.frame or n.frame<0
            or n.frame>stop or not n.weight or n.weight<.64 then return end
        -- Leave 22 frames from release to blade contact and one input
        -- update. 95fea6 at 942.62 was struck at only slash frame 12.
        local speed=math.max(.90,math.min(1.25,o.motion_speed or 1.05))
        lead=(stop-n.frame+29)/speed
        hold=(lead-25)/60
        if hold-delay<.66 or hold-delay>1.28 then return end
    elseif hold-delay<.72 or hold-delay>1.28 then return end
    return hold,set,lead
end

function M.begin(c,o,now,move,hold,set,lead)
    if not o.target_unique_index then return end
    c.offset_probe={uid=o.target_unique_index,at=now,seen=now,origin=move,hold=hold,
        set=set,lead=lead,count=o.target_parry_activated_count,previous=o.parry_success}
end

local hit_actions={cParrySlashHitS=true,cParrySlashHitM=true,cParrySlashHitL=true}
local hit_window={[477]={42,86,216},[479]={42,86,216},[480]={42,58,216}}
local chase_window={[481]={20,42,270},[482]={83,106,160},[484]={0,0,139}}

function M.observe(c,o,now,h)
    o.offset_response=nil
    local p=c.offset_probe
    if not p then return end
    if not h or not o.target_found or p.uid~=o.target_unique_index or o.loading or o.mounted
        or now<p.seen or now-p.seen>.5 or o.damage_action or o.prone or (o.health_ratio or 0)<=0
        or (o.parry_target_address and o.target_object_address~=o.parry_target_address) then
        c.offset_probe,c.offset_cast=nil,nil
        return
    end
    p.seen=now
    local age=now-p.at
    local confirmed=o.parry_success and not p.previous and o.parry_target_address~=nil
    local delta=p.count and o.target_parry_activated_count and o.target_parry_activated_count>p.count
    if h=="cIdleToParryCharge" or h=="cParryCharge" or h=="cParrySlash" or h=="cParrySlashForward" then
        p.started=true
    end
    if not p.ok and p.started and (confirmed or (delta and (hit_actions[h] or h=="cCloseMove"))) then
        p.ok=now
        p.proof=confirmed and "hunter_success_and_target" or "enemy_count_and_action"
        c.offset_cast=nil
    end
    local state=p.ok and "confirmed" or p.started and "startup" or "requested"
    if p.follow and (h=="cCloseSlash" or h=="cSpiritVerticalSlash" or h=="cSpiritCharge") then
        p.observed=h
    end
    if p.observed then state="follow_observed"
    elseif p.follow then state="follow_requested" end
    if (not p.ok and age>p.hold+1.37) or (p.ok and now-p.ok>(p.observed and 4.8 or 3.3)) then
        if not p.ok then state="unconfirmed" end
        c.offset_probe=nil
    end
    local info={source=p.origin,set=p.set,age=age,hold=p.hold,lead=p.lead,proof=p.proof,
        state=state,changed=state~=p.state,follow=p.observed}
    o.offset_response,p.state=info,state
    if p.ok and c.offset_probe and (o.action_name or ""):match("cDamageParry$")
        and hit_actions[h] and not hit_window[o.hunter_motion_id] and not o.storm then
        -- The old physical set can remain visible on the success frame.
        -- Let the game enter CloseMove before issuing any new input.
        return nil,"wait for confirmed offset movement"
    end
    if p.ok and p.observed=="cCloseSlash" and c.offset_probe and not p.extension
        and h=="cCloseSlash" and o.hunter_motion_bank_id==20 and o.hunter_motion_id==483
        and o.hunter_action_frame and o.hunter_action_frame>=63 and o.hunter_action_frame<=108
        and (o.action_name or ""):match("cDamageParry$") and not o.storm
        and not (o.enemy_intent and o.enemy_intent.change_requested) and (o.body_attack_shapes or 0)==0
        and o.aim_reachable and (o.aim_distance or 99)<=4.8 and (o.aim_age or 1)<=.18
        and o.facing_bearing_deg and o.bearing_deg and o.aim_bearing_deg
        and math.abs((o.facing_bearing_deg+o.aim_bearing_deg-o.bearing_deg+180)%360-180)<=30
        and (o.health_ratio or 0)>=.45 then
        p.extension=now
        return c:emit(now,.30,"attack","extend confirmed cross slash during stagger",
            {duration=.11,offset_extension=true})
    end
    if not p.ok or not c.offset_probe or p.follow or o.weapon_type~=0 or o.hunter_motion_bank_id~=20
        or o.hunter_action_frame==nil or not o.target_hp or o.target_hp<=0 or o.rey_spark_frame
        or (o.enemy_intent and o.enemy_intent.change_requested)
        or (o.body_attack_shapes or 0)>0 or (o.health_ratio or 0)<.4 then return end
    local close=h=="cCloseMove"
    local w=close and chase_window[o.hunter_motion_id] or hit_actions[h] and hit_window[o.hunter_motion_id]
    if not w or o.hunter_action_frame>w[3] or math.abs(o.facing_bearing_deg or 180)>55
        or (o.aim_distance or 99)>(close and 10 or 6.5) then return end
    if o.hunter_action_frame<w[1] then return nil,"await confirmed offset follow-up window" end
    p.follow=now
    info.state,info.changed="follow_requested",true
    return c:emit(now,.32,"attack",close and "follow confirmed offset with cross slash"
        or "follow confirmed offset with spirit slash",{forward=close,duration=.13,offset_follow=true})
end

function M.reaction(h)
    return hit_actions[h] or h=="cCloseMove" or h=="cCloseSlash"
end
return M
