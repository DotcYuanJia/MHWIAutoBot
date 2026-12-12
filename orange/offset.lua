local Attention=require("orange.rey_target")
-- Great Sword only. The setup, the game-confirmed offset, entry into
-- the follow-up route and a subsequent hit are four different events.
local M={}
local function timed(o)
    return o.target_profile=="rey_dau" and o.target_id==23 and o.quest_id==450
        and o.target_legendary==2 and o.target_found and o.target_unique_index and o.target_object_address
        and o.drawn==true and o.in_combat==true and o.mounted==false and o.weapon_type==0
        and o.motion_bank_id==50 and o.action_frame and o.motion_id and o.rey_tempo
        and o.rey_tempo.rate and o.rey_tempo.rate>=42 and o.rey_tempo.rate<=90
        and not (o.prone or o.damage_action or o.storm or o.ground_escape or o.beam_risk or o.rail_escape
            or o.body_attack_read_error or o.ground_sensor_error or o.rey_spark_frame or o.item_pending
            or (o.body_attack_shapes or 0)>0 or o.guard_active or o.gs_sensor_error
            or o.enemy_intent and (o.enemy_intent.change_requested or o.enemy_intent.next_name))
        and (o.health_ratio or 0)>=.53 and (o.stamina_ratio or 0)>.32 and (o.head_age or 99)<.175
        and o.facing_bearing_deg and o.bearing_deg
end

-- Eligible physical attacks only. The corresponding contact distributions
-- were measured independently of their electrical follow-ups. Never use
-- these estimates for the slam, the electrified glide blade or a shell.
function M.intercept(c,o,t,m,delay)
    if not c.config or c.config.input_backend~="gamepad" or not delay or delay>.48 or not timed(o)
        or c.tackle_setup or c.offset_cast or c.charge_until or (c.guard_until or 0)>t
        or c.block_carry or c.post_tech and t-c.post_tech<1.25 and o.hunter_motion_id==346
        or o.hunter_motion_id==345 or o.hunter_motion_id==338 or o.ground_events
        or math.abs(o.facing_bearing_deg)>49 or math.abs(o.bearing_deg)>62
        or Attention.player(o)~=true then return end
    local i,f=o.motion_id,o.action_frame
    local rate=math.min(75,math.max(58,o.rey_tempo.rate))
    local target,set,follow
    if m=="cTailSlam" and (i==280 or i==281) and o.distance<11.5
        and (o.aim_distance or 99)<6.9 and (o.health_ratio or 0)>=.62 then
        target,set=106,8
    elseif m=="cStungun" and (i==175 or i==176) and o.distance<=10.75
        and (o.head_axis_offset or 99)<2.7 and (o.head_axis_along or 0)>0
        and (o.health_ratio or 0)>=.71 then
        target,set=104,1
    elseif (m=="cTailAttackBackStep" or m=="cTailAttackBackStepToFly") and (i==187 or i==188)
        and o.distance<10 and (o.aim_distance or 99)<5.8 then
        target,set=117,3
    elseif m=="cBladeGlideFromGroundToGround" and i>=212 and i<=215 and o.distance<24
        and o.distance>=5.5 and (o.health_ratio or 0)>=.72
        and math.abs(o.facing_bearing_deg)<=26 and math.abs(o.bearing_deg)<32
        and (o.head_facing_player_deg or 180)<36 then
        target,set=i<=213 and 122 or 84,i%2==0 and 0 or 7
        follow="cToBladeGlideFromGroundToGroundAttack"
    end
    if not target then return end
    local left=(target-f)/rate
    -- Release the charged offset so 476 f24..56 covers the predicted
    -- body contact. A buffered route spends extra time reaching 474.
    local hold=left-.535
    if hold-delay<.59 or hold-delay>1.39 then return end
    return hold,set,left*60,follow
end

function M.same_cast(o,m,cast)
    if not cast then return false end
    if cast.wing then
        if cast.uid~=o.target_unique_index or cast.owner~=o.target_object_address then return false end
        if cast.move==m and (not o.rey_tempo or cast.serial~=o.rey_tempo.serial) then return false end
        local i=o.motion_id
        local left=cast.side==1
        if o.motion_bank_id==50 and m==cast.move then
            if cast.set==2 then return i==(left and 179 or 180) end
            if cast.wing=="jump" then return i==(left and 212 or 213) or i==(left and 214 or 215) end
            if cast.wing=="glide" then return i==(left and 217 or 218) end
            if cast.wing=="dash" then return i==(left and 157 or 158) end
            return false
        end
        if o.motion_bank_id~=2 or m~=(cast.follow or cast.move) then return false end
        if cast.set==2 then return i==(left and 86 or 87) end
        if left then return i==166 or i==24 or i==26 or i==28 or i==151 end
        return i==167 or i==25 or i==27 or i==29 or i==152
    end
    if m==cast.move then return true end
    if not cast.follow or m~=cast.follow or cast.uid~=o.target_unique_index or cast.owner~=o.target_object_address
        or o.motion_bank_id~=2 then return false end
    local i=o.motion_id
    return cast.set==0 and (i==166 or i==26) or cast.set==7 and (i==167 or i==27)
end

function M.sweep_hold(o,move,delay,remaining)
    if not timed(o) or o.hunter_motion_id==345 or o.hunter_motion_id==346
        or o.hunter_motion_id==129 or o.hunter_motion_id==131 or o.distance>10 then return end
    local aim=move:match("Second$") and 78 or 86
    local left=(remaining+aim)/math.min(75,math.max(58,o.rey_tempo.rate))
    local hold=left-.56
    if hold>=delay+.62 and hold<=delay+1.42 then return hold end
end
local short_tells={
    cHook={[261]=6,[262]=6},
    cHookLeftWing={[263]=6,[264]=6},
    cHookRightWing={[265]=6,[266]=6},
    cTurningBite={[201]=12,[202]=12},
}

function M.short_tell(o,move,delay)
    local moves=short_tells[move]
    local set=moves and moves[o.motion_id]
    -- A hook can cross the hunter en route to the Palico.
    local point=o.aim_decision or {}
    local crossing=set==6 and Attention.player(o)==false and point.ready
        and (point.distance or 99)<=3.6 and math.abs(point.relative or 180)<=36 and (o.health_ratio or 0)>=.70
        and math.abs(o.facing_bearing_deg or 180)<=30 and (o.head_facing_player_deg or 180)<=58
    -- dc59b0 870.062: row 61/13 targeted the Palico, but the forearm
    -- crossed the hunter and produced a confirmed offset. Allow this
    -- narrow frontal interception even if the head is still to one side.
    if not crossing and set==6 and move=="cHook" and o.rey_attention and o.rey_attention.different
        and o.rey_attention.player==false and o.hostile_target_is_player==true and (o.distance or 99)<=7.0
        and math.abs(o.facing_bearing_deg or 180)<=22 and (o.health_ratio or 0)>=.70
        and (o.head_age or 1)<=.16 and (o.head_facing_player_deg or 180)<98
        and o.rey_ai and o.rey_ai.main and o.rey_ai.main.index==61 and o.rey_ai.main.row==13
        and not o.storm and not o.ground_events then crossing=true end
    if not set or o.target_profile~="rey_dau" or not o.target_found or o.quest_id~=450
        or o.motion_bank_id~=50 or not o.action_frame or o.action_frame<0
        or not o.target_unique_index or not delay or (Attention.player(o)~=true and not crossing)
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
        actor=o.target_object_address,windup=o.motion_id,serial=(o.rey_tempo or {}).serial,
        set=set,lead=lead,count=o.target_parry_activated_count,previous=o.parry_success}
end

-- a7c512: the first 201 led to 476 f25.6 at contact, the enraged
-- 202 to f18.2. A static speed estimate ran late by 167 ms. Keep
-- the original button-up edge unless we actually see the fast bite
-- AND the short parry charge. In particular, clip 338 is not 474.
function M.release_bite(c,o,t,h,m,cast)
    local p,n,tempo=c.offset_probe,o.motion_leaf,o.rey_tempo
    if not c.config or c.config.input_backend~="gamepad" or not p or p.ok or p.adjusted
        or not p.started or m~="cTurningBite" or p.origin~=m or p.set~=12 or cast.set~=12
        or p.actor~=o.target_object_address or p.uid~=o.target_unique_index
        or p.windup~=o.motion_id or (p.windup~=201 and p.windup~=202)
        or not tempo or not tempo.measured or not tempo.serial or p.serial~=tempo.serial
        or not (o.enemy_state and o.enemy_state.angry) or not timed(o)
        or (o.motion_speed or 1)~=1 or tempo.rate<68 or tempo.rate>74 or o.ground_events
        or h~="cParryCharge" or o.hunter_motion_bank_id~=20 or o.hunter_motion_id~=474
        or (o.hunter_action_frame or 0)<30 or o.hunter_action_frame>77
        or not n or n.bank~=2 or not n.tree_end or n.tree_end<50 or n.tree_end>94
        -- The 79f leaf runs inside a shorter blended tree. Compare
        -- normalized progress (5316: 67.69/79 == 57.69/67.27).
        or not n.frame or not n.finish or n.finish<50 or n.finish>94 or (n.weight or 0)<.50
        or math.abs(n.frame/n.finish-o.action_frame/n.tree_end)>.045
        or t-p.at<.54 or t-p.at>1.37 or cast.release-t<.043 or cast.release-t>.21 then return end
    local left=(n.tree_end-o.action_frame+21)/tempo.rate
    if left<.315 or left>.461 or n.tree_end-o.action_frame<.9 then return end
    p.adjusted,p.actual_hold=true,t-p.at
    o.offset_timing={reason="fast_bite",lead=left,rate=tempo.rate,old_hold=p.hold,hold=p.actual_hold,
        earlier=cast.release-t,from=o.hunter_action_frame}
    cast.release,cast.finish=t,t+1.02
    return c:emit(t,.045,"release","release rising slash on measured fast bite")
end

local hit_actions={cParrySlashHitS=true,cParrySlashHitM=true,cParrySlashHitL=true}
local hit_window={[477]={42,86,216},[479]={42,86,216},[480]={42,58,216}}
local chase_window={[481]={20,42,270},[482]={83,106,160},[484]={0,0,139}}

function M.observe(c,o,now,h)
    o.offset_response=nil
    local p=c.offset_probe
    if not p then return end
    if not h or not o.target_found or p.uid~=o.target_unique_index or p.actor and p.actor~=o.target_object_address
        or o.loading or o.mounted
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
        state=state,changed=state~=p.state,follow=p.observed,actual_hold=p.actual_hold}
    o.offset_response,p.state=info,state
    local airborne=(o.action_name or ""):match("cDamageParryFly$")~=nil
    local grounded=(o.action_name or ""):match("cDamageParry$")~=nil
    if p.ok and (grounded or airborne) then
        info.stagger=airborne and "air" or "ground"
    end
    if p.wing then
        if hit_actions[h] then p.wing_reaction=h end
        info.wing,info.reaction=p.wing,p.wing_reaction
        -- cParrySlashHitM can mitigate the body while the monster
        -- continues the return sweep. Only actual stagger or chase
        -- permits another attack. Let the electric field own RT.
        if not p.ok or not (grounded or airborne or h=="cCloseMove")
            or o.storm or o.ground_escape or o.beam_risk or o.rey_spark_frame then return end
        -- d1bf55: 482 led into CloseMove before the successful two-hit
        -- chase. Do not use the ground extension during the shorter
        -- airborne reaction.
        if airborne and hit_actions[h] then return nil,"wait for airborne offset chase" end
    end
    if p.ok and c.offset_probe and grounded
        and hit_actions[h] and not hit_window[o.hunter_motion_id] and not o.storm then
        -- The old physical set can remain visible on the success frame.
        -- Let the game enter CloseMove before issuing any new input.
        return nil,"wait for confirmed offset movement"
    end
    if p.ok and p.observed=="cCloseSlash" and c.offset_probe and not p.extension
        and h=="cCloseSlash" and o.hunter_motion_bank_id==20 and o.hunter_motion_id==483
        and o.hunter_action_frame and o.hunter_action_frame>=63 and o.hunter_action_frame<=108
        and grounded and not o.storm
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
