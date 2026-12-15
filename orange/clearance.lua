-- A motion frame tells us *when* to evaluate. Release a roll only
-- against evidence for this actor, this attack and this short interval.
local C={}
local Target=require("orange.rey_target")
local D=require("orange.discharge")
local G=require("orange.hit_geometry")
local abs,min,max=math.abs,math.min,math.max
local narrow={cRailgunMiddle="middle",cRailgunPetitFly="small",cRailgunPetitDouble="small"}
local function eligible(c,o,t,d,far)
    if not d.offense or not c.config or c.config.input_backend~="gamepad" or not Target.assigned(o)
        or o.target_id~=23 or o.target_legendary~=2 or not o.target_object_address or not o.target_unique_index
        or o.weapon_type~=0 or not o.in_combat or o.mounted~=false or o.prone or o.damage_action
        or o.guard_active or o.slinger_aim_active or o.wakeup or o.sleep_active or o.gs_sensor_error
        or o.body_attack_read_error or o.ground_sensor_error or o.rail_sensor_error
        or o.storm or o.ground_escape or d.ground or d.spark or o.rey_spark_frame or o.rail_escape
        or (o.health_ratio or 0)<=0 or not far and o.health_ratio<.31
        or not o.bearing_deg or not o.player_position or not o.target_position
        or c.charge_until or c.offset_cast or c.tackle_setup or c.block_carry
        or t<(c.guard_until or 0) or c.expected_defense
        or o.enemy_intent and (o.enemy_intent.change_requested or o.enemy_intent.next_name)
        then return end
    return D.pose(o,t) or false
end

-- ground_events is a 12 m sensor query, not a damage radius. Check the
-- two observed capsules against each point's own radius, deadline and
-- possible displacement. A recently missed sensor read is not clearance.
function C.floor(o,t,v,span)
    if o.ground_sensor_error or o.storm or o.ground_escape then return false end
    if not o.ground_events then return true end
    if not v or not o.target_unique_index or o.ground_uid~=o.target_unique_index then return false end
    for _,e in ipairs(o.ground_events) do
        if not e.x or not e.y or not e.z or not e.at or not e.radius or e.radius<=0 then return false end
        local dt=e.at-v.at
        if dt>=-.32 and e.at-t<=span then
            local reach=.52+7.8*min(span+t-v.at,max(0,dt+.32))
            if D.gap(v,e,0)<=reach then return false end
        end
    end
    return true
end

local function claim(o,d,kind,clear,mode)
    local p=d.offense
    o.clearance={source=kind,margin=clear,mode=mode}
    p.spatial=kind
    if mode=="press" then
        p.open=true
        o.pressure={mode="press",reason=kind,ready=p.ready}
    end
    return mode
end

-- Recheck a narrow shot after it has stopped tracking. A projected
-- warning is less accurate than a live beam. Its clearance must survive
-- a second reading and both a stationary and a moving hurt volume.
function C.ray(c,o,t,d)
    local q=o.beam_risk
    if not q or not narrow[d.move] or q.family~=narrow[d.move] or q.count~=1
        or not q.shapes or not q.shapes[1] or not q.event_at or q.event_at>t
        or q.stage=="impact" or q.mounted or not q.gap or not q.age or q.age<0 or q.age>.95
        or q.source~="terrain" and q.source~="transformed" or o.beam_uid~=o.target_unique_index
        or d.nearby_shape or d.body_eta or (o.body_attack_shapes or 0)>0
        or not q.lead or q.lead<0 or q.lead>.35 then c.narrow_sample=nil;return end
    local critical=(o.health_ratio or 0)<.31
    local v=eligible(c,o,t,d,q.gap>6)
    if not v or not C.floor(o,t,v,.40) then c.narrow_sample=nil;return end
    local phase=(o.threat_timeline or {}).phase
    local prior=c.narrow_sample
    c.narrow_sample={at=t,event=q.event_at,id=q.id,motion=o.motion_id,phase=phase,stage=q.stage,
        uid=o.target_unique_index,owner=o.target_object_address,gap=q.gap}
    -- Warning 12 becomes shell 7, and 11 becomes 9. The first live
    -- sample must still be clear. Never carry a decision across phases.
    local fired=prior and q.stage=="fire" and q.age<=.14
        and (q.source=="transformed" or q.source=="terrain" and min(q.gap,prior.gap)>=3.3)
        and prior.stage=="warning" and prior.event<=q.event_at
        and (q.family=="small" and prior.id==12 and q.id==7
            or q.family=="middle" and prior.id==11 and q.id==9)
    -- At handover the long terrain preview is replaced by the actual
    -- shorter beam. Their distance delta is not a closing velocity.
    -- Require measured clearance on both samples and every stick lane.
    local live=fired and q.source=="transformed" and prior.gap>=2.4 and q.gap>=1.95
        and q.lead==0 and q.scores and #q.scores==8
    if live then
        for _,gap in ipairs(q.scores) do if gap<1.5 then live=false;break end end
    end
    if not prior or not fired and (prior.event~=q.event_at or prior.id~=q.id) or prior.uid~=o.target_unique_index
        or prior.owner~=o.target_object_address or prior.phase~=phase or prior.motion~=o.motion_id
        or t<=prior.at or t-prior.at>.18 or q.lead>.19 or prior.gap<1.7 or q.gap<2.4 and not live then return end
    -- Judge an inward shift by the room remaining at contact. The
    -- live small ray moved .46 m from its warning at a 12.68 m gap.
    local closing=live and 0 or max(0,prior.gap-q.gap)/(t-prior.at)
    if q.gap-closing*max(.22,q.lead+.14)<1.85 then return end
    local shape=q.shapes[1]
    if (shape[7] or 99)>(q.family=="small" and .85 or 1.25) then return end
    local vel=v.velocity
    if not vel or not vel[1] or not vel[2] or not vel[3] then return end
    local span=t-v.at+max(.22,q.lead+.14)
    local pathway={0,0,0,vel[1],vel[2],vel[3]}
    local risk={gap=100,lower=100,quick=true}
    for _,h in ipairs(v.hunter) do G.sweep(h,shape,nil,nil,pathway,0,span,risk) end
    if risk.lower<1.85 then return end
    -- Moving in a new direction is a distinct path. Limit the new step
    -- to .14 s. If it would cut through the line preserve the drift.
    local yaw=o.aim_bearing_deg or o.bearing_deg
    if (o.aim_age or 1)>.18 or abs((yaw-o.bearing_deg+180)%360-180)>40 then yaw=o.bearing_deg end
    local p,r=o.player_position,o.target_position
    local a=math.atan(r.z-p.z,r.x-p.x)+math.rad(yaw-o.bearing_deg)
    local speed=o.drawn and 2.25 or 7.7
    local vx,vz=speed*math.cos(a),speed*math.sin(a)
    local lag=t-v.at+.07
    local newpath={(vel[1]-vx)*lag,vel[2]*lag,(vel[3]-vz)*lag,vx,0,vz}
    local advance={gap=100,lower=100,quick=true}
    for _,h in ipairs(v.hunter) do G.sweep(h,shape,nil,nil,newpath,lag,span,advance) end
    local clear=min(q.gap,risk.lower)
    if critical then
        -- A low-health escape is not a reason to spend a free dodge
        -- on a distant ray. Never redirect the escape into the monster.
        if prior.gap>6 and clear>5 then return claim(o,d,"distant_beam",clear,"keep") end
        return
    end
    local kind=advance.lower>=1.55 and "advance" or "keep"
    if advance.lower>=1.95 and d.offense.ready and not (phase==1 or o.ground_events)
        and (o.health_ratio or 0)>.42 then kind="press" end
    claim(o,d,"narrow_beam",clear,kind)
    o.clearance.advance=advance.lower
    o.clearance.yaw=yaw
    return kind
end

-- Only a timed electrical after-effect is eligible. A fresh position
-- sample of a discharge supersedes the old five-metre proximity timer.
local function residual(o,t,d)
    local m,b,i,f=d.move,o.motion_bank_id,o.motion_id,o.action_frame
    if b~=2 or not f or not i then return end
    local expired=(m=="cTailSlam" and (i==256 or i==257) and f>74)
        or (m=="cTurningBite" and (i==128 or i==129) and f>36)
        or ((m=="cBladeSwingFly" or m=="cBladeSwingFromGlide" or m=="cBladeSwing")
            and (i==96 or i==99) and f>22)
        or ((m=="cToBladeGlideFromGroundToGroundAttack" or m=="cBladeGlideFromGlideToGround")
            and (i==151 or i==152) and f>50)
    local seen=o.ground_status or o.ground_diag
    local diag=o.body_attack_diag
    return expired and seen and seen.spawn and seen.last_ready and seen.last_ready<=t
        and t-seen.last_ready<=1.32 and (o.body_attack_shapes or 0)==0
        and diag and (diag.state=="no_current_request" or diag.state=="disabled")
end

-- Retain the emergency selector for an overlap, a missing track or
-- a newly active body. A clear joint preview is valid only through
-- the short swept horizon, never for the entire named motion.
function C.body(c,o,t,d)
    if d.timed_shot or d.close_beam or d.fireball or d.body_eta or o.beam_risk or o.beam_events
        or not d.timely or d.dive or o.guard_active or o.storm or o.ground_escape
        or c.evaded or (c.next_evade or 0)>t then return end
    local pose=eligible(c,o,t,d)
    if pose==nil then return end
    local q=o.hit_forecast
    if q and (q.eta or q.entry or q.overlap or q.state=="stale" or q.state=="preview_risk") then return end
    local wing=o.wing_plan
    local leaf=o.motion_leaf
    if not d.nearby_shape and d.move=="cBladeGlideFromGroundToGround"
        and o.motion_bank_id==50 and (o.motion_id==212 or o.motion_id==213)
        and (o.body_attack_shapes or 0)==0 and not q and o.body_attack_diag
        and o.body_attack_diag.state=="no_current_request" and leaf and leaf.bank==2
        and leaf.tree_end and o.action_frame and leaf.tree_end-o.action_frame>=12
        and wing and wing.mode=="jump" and wing.left and wing.left>=1.15 and wing.yaw
        and (wing.block=="outside_lane" or wing.block=="reserve") and C.floor(o,t,pose,.20) then
        -- The departure is a wind-up. Turn toward the pass and check
        -- its real activation again, instead of rolling into the wall.
        claim(o,d,"wing_setup",nil,"turn")
        o.clearance.yaw=wing.yaw
        o.clearance.seconds=wing.left
        return "turn"
    end
    if not C.floor(o,t,pose,.45) then return end
    if not d.nearby_shape and residual(o,t,d) then
        return claim(o,d,"discharge_outside",nil,"press")
    end
    if not pose or not q or q.uid~=o.target_unique_index or not q.at or q.at~=pose.at
        or t<q.at or t-q.at>.06 or not q.total or q.tracks~=q.total or q.total<1
        or q.request~=q.danger_set or not q.window_end or not q.horizon
        or q.window_end<0 or q.window_end>q.horizon+.015
        or q.motion and (q.motion.weak or (q.motion.error or 0)>.65)
        or not q.gap or q.gap<3.6 then return end
    local no_pair=q.pairs==0 and q.gap>=4.25
    local separated=q.lower and q.lower>1.4 and q.stay and q.stay>1.4 and q.continue and q.continue>1.4
    if q.source=="joints" and q.state=="preview" and not d.nearby_shape then
        if (o.body_attack_shapes or 0)>0 or not (no_pair or separated)
            or not q.destination or (q.destination~=o.motion_id and q.from~=o.motion_id) then return end
        if q.request~=5 and q.request~=8 and q.request~=9 and q.request~=6 then return end
    elseif q.source=="active" and q.state=="uncertain" then
        if o.body_attack_at~=q.at or o.body_attack_set~=q.request or o.body_attack_shapes~=q.total
            or not separated or q.window_end>.24 or not q.motion then return end
    else return end
    -- Previews can prove clearance for a short step. Re-evaluate the
    -- next active sample before authorising a long attack or a roll.
    if q.request==2 or q.request==0 or q.request==7 then
        return claim(o,d,"clear_recovery",q.lower,"keep")
    end
    local ready=d.offense.ready and q.request~=5 and q.request~=9
    return claim(o,d,"clear_sweep",q.lower,ready and "press" or "keep")
end

-- Feed the result back into the original input pipeline. A safe close
-- may still be replaced by a real guard or dodge on the next game tick.
function C.advance(c,o,t,mode)
    if mode=="press" then return end
    local ready=t>=(c.next_input or 0) or (c.last_input=="strafe" or c.last_input=="approach")
            and t-(c.last_input_at or 0)>=.055
    if mode=="turn" and o.move_action_enabled and ready and abs(o.clearance.yaw)>9 then
        return c:emit(t,.08,"turn","face the approaching pass without spending the roll",
            {degrees=max(-37,min(37,o.clearance.yaw*.62)),duration=.11})
    end
    if mode=="advance" and o.move_action_enabled and not o.drawn and ready and o.clearance.yaw then
        local angle=o.clearance.yaw
        return c:emit(t,.065,"approach","close along clear beam flank",
            {move_yaw=angle,steer_degrees=max(-16,min(16,angle*.55)),sprint=(o.stamina_ratio or 0)>.25,
             duration=.137,beam_step=true})
    end
    return nil,"preserve movement outside measured attack"
end

function C.points_outside(o,t,sweep)
    local status=o.ground_status or o.ground_diag
    if not status or not status.spawn or status.error or o.ground_sensor_error or o.storm
        or o.ground_escape or not status.last_ready or status.last_ready>t
        or o.mounted or o.target_id~=23 or o.target_legendary~=2 or not Target.assigned(o)
        or not o.target_found or not o.player_position then return false end
    -- A good spawn read with no selected points means no live point
    -- in the sensor's 12 m disc. If present, test every point through
    -- the end of its lifetime, not just the nearest centre.
    -- last_ready timestamps the warning, not the sensor heartbeat.
    -- Once the last warning expires, a frame timer must not revive
    -- that same remote pulse. Recheck new child volumes every tick.
    local same=sweep and sweep.uid==o.target_unique_index and sweep.at and sweep.at<=t
        and t-sweep.at<=207/60 and status.last_ready>=sweep.at
    if t-status.last_ready>1.32 and not (same and sweep.cleared==status.last_ready
        and sweep.checked and t>=sweep.checked and t-sweep.checked<=.20) then return false end
    if not C.floor(o,t,D.pose(o,t),1.1) then return false end
    if same then sweep.cleared,sweep.checked=status.last_ready,t end
    return true
end

return C
