local ItemBusy=require("orange.policy.items").busy
local ReyTarget=require("orange.rey_target")
-- Reclose on the takeoff, outside both the short ray and its ground child.
-- No inferred permission to counter from distance to the monster alone.
local B={}
local Geo=require("orange.hit_geometry")
local Ground=require("orange.discharge")
local abs,min,max=math.abs,math.min,math.max
local free={cIdle=true,cRun=true,cMove=true,cWalk=true,cDash=true,cDashTurn=true,cDashStop=true,cMoveStop=true,
    cRunStop=true,cWalkStop=true,cAimIdle=true,cAimWalk=true,cAimWalkStop=true}
local function shape(s,r)
    if not s or s.box then return false end
    for i=1,7 do
        if type(s[i])~="number" or not (abs(s[i])<100000) then return false end
    end
    return abs(s[7]-r)<.035
end
local function same(s,i,u,j,d)
    return (s[i]-u[j])^2+(s[i+1]-u[j+1])^2+(s[i+2]-u[j+2])^2<=d*d
end
local function pair(o,t)
    local fire,impact,warn
    if not o.beam_events or not o.target_unique_index or o.beam_uid~=o.target_unique_index then return end
    for _,e in ipairs(o.beam_events) do
        if e.family~="close" or not e.at or t<e.at then return end
        if e.stage=="warning" and e.id==20 and not warn then warn=e
        elseif e.stage=="fire" and e.id==18 and e.request==13 and not fire then fire=e
        elseif e.stage=="impact" and e.id==19 and e.request==14 and not impact then impact=e
        else return end
    end
    if impact or fire then
        if not (fire and impact and fire.live_at and t>=fire.live_at and t-fire.live_at<=.135
            and t-fire.at<=.46 and t-impact.at<=.40 and abs(fire.at-impact.at)<=.16
            and shape(fire.live,1.2) and impact.source=="live_impact" and impact.shapes
            and #impact.shapes==1 and shape(impact.shapes[1],6.5)) then return end
        local sphere=impact.shapes[1]
        if not same(sphere,1,sphere,4,.03) or not same(fire.live,4,sphere,1,.6) then return end
        return fire.live,sphere,"live"
    end
    -- In 150 paired casts the initial terrain marker differed by up to
    -- 5.53 m in XZ. Only walk outside an expanded envelope before fire.
    local r=o.rail_escape
    if warn and r and r.lead and r.lead>=9 and r.source=="warning"
        and Geo.valid(warn.terrain) and Geo.valid(warn.start) and t-warn.at<=.92
        and o.targeting_player==false and (o.enemy_target_age or 1)<=.18
        and (o.head_axis_along or 99)<-4 and (o.head_facing_player_deg or 0)>110
        and (o.head_age or 1)<=.15 and (r.range or 0)>=9 then
        local p=warn.terrain
        return Geo.capsule(warn.start,p,3.2),{p.x,p.y-12,p.z,p.x,p.y+12,p.z,12.35},"warning"
    end
end
function B.clearance(o,t)
    local v=Ground.pose(o,t)
    if not v then return end
    local ray,field,source=pair(o,t)
    if not ray then return end
    local beam,blast=100,100
    for _,h in ipairs(v.hunter) do
        -- Geo.gap also returns the offset vector. Only reduce the distance.
        beam=min(beam,(Geo.gap(h,ray,0,0,0)))
        blast=min(blast,(Geo.gap(h,field,0,0,0)))
    end
    return min(beam,blast),source,beam,blast
end

-- 32add4 L11053: the previous tech exited facing 168 degrees away.
-- Repeated outward steps entered cStepUp2 and disabled the guard through
-- the flash. Recover blade control while 20/346 is still available.
local function turn_back(c,o,t,h,m)
    local r=o.rail_escape
    if m~="cRailgunShortRange" or not o.drawn or not o.facing_bearing_deg
        or not (o.motion_bank_id==50 and (o.motion_id==355 or o.motion_id==356)
            or o.motion_bank_id==2 and (o.motion_id==363 or o.motion_id==364))
        or r.lead<29 or r.lead>104 or (r.range or 99)>12.4 or (o.stamina_ratio or 0)<.44
        or o.targeting_player~=true or (o.enemy_target_age or 1)>.2 or not o.gs_flags
        or o.gs_flags.guard_locked or (o.head_age or 1)>.17 then return end
    local prev=c.burst_turn
    local same_cast=prev and prev.uid==o.target_unique_index and prev.owner==o.target_object_address
        and t>=prev.at and t-prev.at<1.3 and r.lead<=prev.lead+1
    local recovering=(h=="cAttackToWalk" or h=="cAttackToWalkLater")
        and o.hunter_motion_bank_id==20 and o.hunter_motion_id==346
    if not (same_cast and (recovering or free[h])) then
        if not recovering or not o.move_action_enabled or r.lead<45 or abs(o.facing_bearing_deg)<83 then return end
        c.burst_turn={at=t,uid=o.target_unique_index,owner=o.target_object_address,lead=r.lead}
    end
    if r.ground_gap and r.ground_gap>8.2 then return end
    local aim=o.bearing_deg
    if o.head_bearing_deg and abs(o.head_bearing_deg-aim)<53 then aim=aim*.78+o.head_bearing_deg*.22 end
    local steer=max(-44,min(44,aim*.81))
    if abs(steer)<2 then steer=0 end
    r.response="face"
    local arm=c.burst_turn
    if arm.sent and t>=arm.sent and t-arm.sent<.135 and abs(steer-arm.steer)<2.5
        and o.focus_active then return nil,"maintain burst facing" end
    arm.sent,arm.steer=t,steer
    return c:emit(t,.065,"turn","face the burst after guard recovery",
        {degrees=steer,blade_yaw=steer,track_blade=true,rear_step=true})
end
function B.step(c,o,t,h,m)
    local r=o.rail_escape
    if not r or not r.lead or not c.config or c.config.input_backend~="gamepad"
        or not ReyTarget.assigned(o) or o.weapon_type~=0 or o.target_profile~="rey_dau" or o.target_id~=23
        or o.target_legendary~=2 or not o.target_found or not o.target_object_address or not o.in_combat
        or (o.target_hp or 0)<=0 or (o.health_ratio or 0)<.40 or (o.stamina_ratio or 0)<.22
        or not o.bearing_deg or o.mounted~=false
        or o.prone or o.damage_action or o.loading or o.ending or o.result or o.wakeup or ItemBusy(o)
        or o.storm or o.ground_events or o.ground_escape or o.rey_spark_frame or o.beam_risk
        or o.body_attack_read_error or o.ground_sensor_error or o.gs_sensor_error or o.guard_sensor_error
        or o.hit_forecast or (o.body_attack_shapes or 0)>0 or o.slinger_aim_active or o.guard_active
        or c.rescue or c.charge_until or c.offset_cast or c.tackle_setup or c.block_carry
        or (c.guard_until or 0)>t or o.enemy_intent and o.enemy_intent.change_requested then return end
    if t<(c.next_input or 0) and not (c.last_input=="turn" or c.last_input=="approach"
        or c.last_input=="strafe") then return end
    local order,detail=turn_back(c,o,t,h,m)
    if detail then return order,detail end
    if not free[h] or not o.move_action_enabled or o.motion_bank_id~=2 or not o.motion_id
        or o.motion_id<363 or o.motion_id>368
        or (m~="cRailgunShortRange" and m~="cToRailgunShortRangeTakeOff") then return end
    local gap,source,beam,blast=B.clearance(o,t)
    if h=="cDashTurn" and source~="live" then return end
    -- The maximum displacement before new input also bounds the loss
    -- of capsule clearance in every direction, including a turn.
    if not gap or gap<(o.drawn and 2.35 or 3.95) then return end
    local yaw=o.bearing_deg
    local steer=max(-36,min(36,yaw*.65))
    r.response,r.path_source,r.ray_margin,r.blast_margin="rejoin",source,beam,blast
    if abs(yaw)>56 or o.drawn and abs(o.facing_bearing_deg or 180)>82 then
        return c:emit(t,.055,"turn","turn back beyond the takeoff burst",
            {track_blade=o.drawn,degrees=steer,blade_yaw=steer,rear_step=true})
    end
    return c:emit(t,.063,"approach","rejoin outside both takeoff volumes",
        {move_yaw=yaw,sprint=not o.drawn,steer_degrees=steer,duration=.143,rear_step=true})
end
return B
