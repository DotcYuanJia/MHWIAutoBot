local ItemBusy=require("orange.policy.items").busy
local Attention=require("orange.rey_target")
-- Route defensive inputs in transitions where movement availability and
-- weapon availability disagree. No normal attack is authorised here.
local Plan=require("orange.gs_planner")
local Defense=require("orange.gs_defense")
local Hit=require("orange.hit_policy")
local Storm=require("orange.storm_guard")
local Windows=require("orange.instinct_windows")
local R={}
local moving={cRun=true,cDash=true,cRunStop=true,cDashStop=true,cWalkStop=true,cIdle=true}
local rise={cDownFaceUpStandUp=true,cDownFaceDownStandUp=true,cDownFaceUpToMove=true,cDownFaceDownToMove=true,
    cSlidingSlash2Land=true}
local function pilot(o)
    return o.target_found and o.target_unique_index and o.target_profile=="rey_dau" and o.target_id==23
        and o.target_legendary==2 and Attention.assigned(o) and o.weapon_type==0 and o.mounted==false
        and o.target_object_address and (o.health_ratio or 0)>0 and not (o.result or o.ending or o.loading)
end

local function short_impact(o,m)
    if o.motion_bank_id~=2 or not o.action_frame or o.distance>20 or not o.rail_point
        or o.rail_point_source~="warning" or (o.rail_point_age or 1)>.90 or not o.player_position then return end
    local p,r=o.player_position,o.rail_point
    if not (p.x and p.z and r.x and r.z) or (p.x-r.x)^2+(p.z-r.z)^2>7.65^2 then return end
    local i=o.motion_id
    local frame=m=="cRailgunShortRange" and (i==363 or i==364) and 71
        or m=="cToRailgunShortRangeTakeOff" and (i==365 or i==366) and 11
    if frame then return (frame-o.action_frame)/((o.rey_tempo or {}).rate or 63) end
end

local function block(c,o,t,hold,why)
    c.guard_until,c.next_evade,c.charge_until=t+hold,t+.26,nil
    o.gs_route=why
    return c:emit(t,.09,"guard",why,{duration=hold+.045})
end

-- The move flag is false throughout the prone loop. A brief left-stick
-- input requests a rise without the sprint, sheathe or dodge edge.
local function grounded(c,o,t,h,m,category)
    local p=o.player_position
    if not (c.config and c.config.input_backend=="gamepad" and o.quest_asset_id=="650002"
        and o.prone and not o.damage_action and m and h and o.bearing_deg and o.distance
        and (h:match("^cLandSmash") or h:match("^cSmashSmallLand"))
        and (o.hunter_motion_bank_id==14 or o.hunter_motion_bank_id==7)
        and p and p.x and p.y and p.z) then c.rise_probe=nil;return end
    local a=c.rise_probe
    if not a or a.h~=h or a.uid~=o.target_unique_index or t<a.at or t-a.at>.35 then
        a={h=h,uid=o.target_unique_index,at=t,x=p.x,y=p.y,z=p.z}
        c.rise_probe=a
    end
    local dt=t-a.at
    if dt>=.046 then
        local speed=((p.x-a.x)^2+(p.y-a.y)^2+(p.z-a.z)^2)/dt^2
        a.still=speed<=2.5^2 and (a.still or 0)+dt or 0
        a.x,a.y,a.z,a.at=p.x,p.y,p.z,t
    end
    if c.charge_until then
        c.charge_until,c.charge_action,c.ordinary_charge=nil,nil,nil
        return c:emit(t,.05,"release","clear charge on landing")
    end
    if c.rescue and not c.rescue.riding_since and t-(c.rescue.requested or t)<2.1 then
        return nil,"allow the requested Seikret pickup"
    end
    -- Static and projected fields are checked separately. Distant
    -- traces behind the hunter must not consume the entire get-up.
    local q=o.hit_forecast
    local reason
    if (a.still or 0)<.10 then reason="landing"
    elseif o.body_attack_read_error or o.ground_sensor_error or o.rail_sensor_error then reason="sensor"
    elseif o.storm or o.ground_escape or o.rail_escape or o.beam_risk then reason="field"
    elseif q and (q.entry or q.eta or q.overlap) or (o.body_attack_shapes or 0)>0
        and (o.body_attack_distance or 0)<6 then reason="contact" end
    if not reason then
        for _,e in ipairs(o.ground_events or {}) do
            if not e.at or not e.x or not e.z or not e.radius
                or e.at>=t-.32 and e.at<t+1.42 and (e.x-p.x)^2+(e.z-p.z)^2<(e.radius+1.4)^2 then
                reason="discharge";break
            end
        end
    end
    local w=not reason and o.rey_tempo and Windows.read(c,o,t,m)
    if not reason and (o.enemy_intent and o.enemy_intent.change_requested
        or m=="cSlashRightDouble" or m=="cSlashLeftDouble" or m=="cToRailgunShortRangeTakeOff"
        or category=="aim" or category=="glide" and (not w or w.phase~="after")
        or category=="beam" and (not w or w.phase~="after")
        or (category=="swing" or category=="area") and not (w and w.phase=="after")
            and (o.distance<18 or m:find("BladeSwing",1,true))) then reason="follow_up" end
    if not reason and w and w.phase=="before" and w.left<1.25 then reason="impact" end
    if not reason and o.drawn==nil then reason="posture" end
    if reason then
        o.ground_recovery={choice="hold",why=reason}
        return nil,"stay down through a pending attack or landing"
    end
    if t<(a.again or 0) then return nil,"await the observed stand-up transition" end
    local yaw=o.bearing_deg
    if o.distance<4.5 or (o.health_ratio or 1)<.30 then
        yaw=yaw+(c.side=="left" and -90 or 90)
    end
    a.again=t+.26
    o.ground_recovery={choice="rise",from=h,clip=o.hunter_motion_id,frame=o.hunter_action_frame,yaw=yaw}
    return c:emit(t,.06,"strafe","stand up on a clear line",
        {duration=.17,move_yaw=yaw,stick=.86,sprint=false,exit_focus=true})
end
function R.rise(c,o,t,h,m,category)
    o.ground_recovery=nil
    if pilot(o) then
        local i,note=grounded(c,o,t,h,m,category)
        if note then return i,note end
    else c.rise_probe=nil end
    if not pilot(o) or not h or not o.drawn or o.damage_action then return end
    -- L2709 sent Shift during a prone 14/65 and locked 20/169 into
    -- sheathing in the middle of the close railgun. No movement lease
    -- may leave a grounded pose without an enabled transition.
    if o.prone and o.move_action_enabled==false and h:match("^cLandSmash") then
        if c.charge_until then c.charge_until=nil;return c:emit(t,.06,"release","release while grounded") end
        return nil,"keep sprint out of prone recovery"
    end
    if o.prone or not rise[h] or o.hunter_motion_bank_id~=20 or not o.hunter_action_frame
        or not o.gs_flags or o.gs_flags.guard_locked or o.gs_sensor_error then return end
    local id,f=o.hunter_motion_id,o.hunter_action_frame
    local w,bit=Defense.window(h,id,"guard"),Plan.measured(o,"guard")
    local delay=Plan.guard(o,h)
    if not w or not bit or not delay or f<w[1] or f>w[3] or not (bit.pre or bit.open)
        or (o.stamina_ratio or 0)<.25 then return end
    local eta=delay/60
    local burst=short_impact(o,m)
    -- 1c9c96 L4898. The wall was behind the hunter. The guard bit
    -- opened before the movement bit. One strafe started a wall climb.
    local rising_burst=not burst and not o.rail_point and c.config and c.config.input_backend=="gamepad"
        and m=="cRailgunShortRange" and o.motion_bank_id==2 and (o.motion_id==363 or o.motion_id==364)
        and o.action_frame and (h=="cDownFaceUpStandUp" or h=="cDownFaceDownStandUp")
        and bit.open and f>=w[2] and (o.distance or 99)<11 and o.targeting_player==true
        and (o.enemy_target_age or 1)<.18 and (o.head_age or 1)<.16 and (o.head_axis_along or 0)>2
        and (o.head_axis_offset or 99)<5.6 and math.abs(o.facing_bearing_deg or 0)>95
        and not (o.storm or o.ground_escape or o.body_attack_read_error or o.guard_active)
        and (o.body_attack_shapes or 0)==0 and (o.health or 0)>32
    if rising_burst then burst=(71-o.action_frame)/((o.rey_tempo or {}).rate or 63) end
    if burst and c.burst_guard and c.burst_sent and t<c.burst_guard and
        (o.guard_active or t-c.burst_sent<.2 or bit.open and t-c.burst_sent<.32) then
        return nil,"carry guard through landing"
    end
    if (c.rise_hold or 0)>t and (o.guard_active or t-(c.rise_sent or 0)<.24) then
        return nil,"reserve buffered wake guard"
    end
    if burst and burst>=eta-.018 and burst<=eta+(rising_burst and .44 or .28) and (o.stamina_ratio or 0)>=.51 then
        -- Requests 13/14 guard in all directions. The turn is often
        -- still locked. Cover both shots, not just the warning sphere.
        local hold=burst+.55
        c.burst_guard,c.burst_sent,c.rise_hold,c.rise_sent=t+hold,t,t+hold,t
        return block(c,o,t,hold,"buffer guard during rising railgun")
    end
    local q=Hit.read(o,t)
    local left=q and q.entry
    if left and left>=eta-.019 and left<=eta+.16 and Hit.guardable(q)
        and not q.flank and math.abs(o.facing_bearing_deg or 180)<53
        and math.abs(q.impact_angle or q.angle or 180)<55 then
        local hold=math.max(.33,left+.24)
        c.rise_hold,c.rise_sent=t+hold,t
        return block(c,o,t,hold,"buffer guard through get-up")
    end
    if o.storm and o.storm.source=="point" and not (left and left<o.storm.lead)
        and o.storm.lead<=eta+.23 and o.storm.lead>=eta-.04 then
        local input,note=Storm.guard(c,o,t,h,eta,false)
        if input and input.action=="guard" then
            o.gs_route="guard_rising_current"
            c.rise_hold,c.rise_sent=c.guard_until,t
        end
        if note then return input,note end
    end
    if left and left<=.27 and q.tracks==q.total and (q.flank or math.abs(o.facing_bearing_deg or 0)>85)
        and t>=c.next_evade then
        local dodge=Plan.measured(o,"dodge")
        local win=Defense.window(h,id,"dodge")
        if dodge and win and (dodge.pre or dodge.open) and f>=win[1] and f<=win[3] then
            local wait=math.max(3,win[2]-f+2)/60
            if left>=wait-.02 and left<=wait+.104 then
                local dirs={"forward","forward_right","right","back_right","back","back_left","left","forward_left"}
                local dir=Hit.route(q,"roll") and q.roll.sector and dirs[q.roll.sector+1] or c.side
                c.next_evade=t+.46
                o.gs_route="roll_rising"
                return c:emit(t,.11,"dodge","roll on get-up cancel",{direction=dir,duration=.14})
            end
        end
    end
end

-- R from sheathed locomotion was seen at cGuard in 31/32 observations.
-- Only use it on a front-facing, measured contact; not a raw aim point.
function R.running_guard(c,o,t,h,m,q)
    if not pilot(o) or o.drawn~=false or o.prone or o.damage_action or o.guard_active
        or not moving[h] or o.move_action_enabled~=true or math.abs(o.facing_bearing_deg or 180)>40
        or (o.health_ratio or 0)<.19 or (o.stamina_ratio or 0)<.42 or ItemBusy(o) or c.tackle_setup
        or c.charge_until or c.offset_cast or t<(c.next_evade or 0) or t<(c.guard_until or 0)
        or o.ground_escape or o.storm or (o.enemy_intent and o.enemy_intent.change_requested) then return end
    if q and q.source=="active" and q.entry and q.entry>=.063 and q.entry<=.285
        and q.tracks==q.total and not q.flank and math.abs(q.impact_angle or q.angle or 180)<=53
        and (q.danger_set==0 or q.danger_set==7 or q.danger_set==1 or q.danger_set==2 or q.danger_set==6)
        and not (Hit.route(q,"walk") and q.walk.clear) then
        if q.entry>.185 and (q.gap or 0)>2.5 and not q.overlap then
            return nil,"track incoming body before running guard"
        end
        c.evaded,c.body_reacted=true,true
        return block(c,o,t,q.entry+.28,"draw guard into measured contact")
    end
    local beam=o.beam_risk
    -- d1bf55 L6221: the large shot had an owned warning without
    -- a terrain point or an aim endpoint. Within four metres of the
    -- jaw, the roll at f108 expired before the live beam at f127.
    -- Only propose RT from real sheathed running with no slinger aim.
    if not beam and c.config and c.config.input_backend=="gamepad" and m=="cToRailgunAttack"
        and o.motion_bank_id==50 and o.motion_id and o.motion_id>=163 and o.motion_id<=166
        and o.action_frame and o.action_frame>=96 and o.action_frame<=105 and o.beam_uid==o.target_unique_index
        and o.aim_active==false and o.slinger_aim_active==false and o.in_combat and not o.rail_escape
        and not o.ground_events and (o.body_attack_shapes or 0)==0 and not o.body_attack_read_error
        and (h=="cRun" or h=="cDash") and math.abs(o.facing_bearing_deg)<=34
        and (o.head_age or 1)<=.16 and (o.head_distance or 99)<=5.4 and (o.head_axis_offset or 99)<3.65
        and (o.head_axis_along or -1)>=.6 and (o.health or 0)>=54 and (o.stamina_ratio or 0)>.56
        and (o.stamina or 0)>59 then
        for _,v in ipairs(o.beam_events or {}) do
            if v.id==2 and v.family=="large" and v.stage=="warning" and v.start and not v.target and not v.terrain
                and v.at and t>=v.at and t-v.at<.55 then
                local hold=(111-o.action_frame)/63+.64
                c.evaded=true
                c.beam_guard={move=c.move_started,until_at=t+hold,sent=t}
                return block(c,o,t,hold,"draw guard under cannon with no terrain endpoint")
            end
        end
    end
    if beam and beam.family=="middle" and m=="cRailgunMiddle" and beam.source~="aim"
        and beam.sector~=nil and beam.gap<=.55 and beam.lead>=.064 and beam.lead<=.21 then
        local hold=beam.lead+.43
        c.beam_guard={move=c.move_started,until_at=t+hold,sent=t}
        c.evaded=true
        return block(c,o,t,hold,"draw guard on middle railgun")
    end
    if m=="cStungun" and o.motion_bank_id==2 and (o.motion_id==78 or o.motion_id==79)
        and o.action_frame>=21 and o.action_frame<=29 and o.distance<=14
        and (o.head_axis_offset or 99)<2.2 and (o.head_age or 1)<.15 and (o.head_axis_along or -1)>0
        and Attention.player(o)==true then
        c.evaded=true
        return block(c,o,t,.505,"draw guard into close electric thrust")
    end
    if m=="cToRailgunBackStepAttack" and o.motion_bank_id==50 and o.motion_id>=274 and o.motion_id<=277
        and o.action_frame>=67 and o.action_frame<=76 and o.distance>=12 and o.distance<=25
        and (o.head_axis_offset or 99)<1.9 and (o.head_axis_along or -1)>0 and (o.head_age or 1)<=.14
        and math.abs(o.facing_bearing_deg)<=26 and Attention.player(o)==true and (o.stamina_ratio or 0)>=.57 then
        local hold=(78-o.action_frame)/60+.61
        c.evaded=true
        c.beam_guard={move=c.move_started,until_at=t+hold,sent=t}
        return block(c,o,t,hold,"draw guard after beam tracking ends")
    end
end

-- 998c5a L807. Start-to-contact was .263 s, beyond a .20 s
-- invincibility timer. Only delay a *free* lateral roll for the final
-- frames of a slam aimed elsewhere. Real short TTC overrides this.
function R.slam(c,o,t,h,m,q)
    if not pilot(o) or m~="cBladeSlam" or not o.exchange or o.prone or o.damage_action or o.mounted
        or o.storm or o.ground_escape or o.ground_events or o.beam_risk or o.guard_active
        or c.charge_until or c.offset_cast or c.tackle_setup or o.body_attack_read_error
        or (o.enemy_intent and (o.enemy_intent.change_requested or o.enemy_intent.next_name))
        or (o.stamina_ratio or 0)<.25 then return end
    local b,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    local a=o.rey_attention
    local bit=Plan.measured(o,"dodge")
    local free=moving[h] and o.move_action_enabled or (h=="cAttackToWalk" or h=="cAttackToWalkLater")
        and o.hunter_motion_bank_id==20 and bit and bit.open and (o.hunter_action_frame or 0)>15
    local n=o.motion_leaf
    local raw=o.hit_forecast
    if not f or not i or (b==50 and raw and raw.source=="joints" and (raw.total~=24 or raw.tracks~=24
        or raw.from~=i or raw.destination~=i-14 or raw.eta and not q)) then return end
    local function world_angle()
        local p,r=o.player_position,o.target_position
        if p and r and o.bearing_deg and p.z and r.z and p.x and r.x then
            return math.deg(math.atan(r.z-p.z,r.x-p.x))-o.bearing_deg
        end
    end
    if b==50 and (i==315 or i==316) and n and n.bank==2 and n.tree_end and n.tree_end>=114 and n.tree_end<=141
        and free and a and a.source=="module_and_command" and a.player==false
        and (o.body_attack_shapes or 0)==0 and n.tree_end-f>.85 and n.tree_end-f<=6.5
        and not (q and (q.source=="active" or q.entry and q.entry<=.127)) then
        c.slam_wait={at=t,uid=o.target_unique_index,owner=o.target_object_address,id=i-14}
        local cam=world_angle()
        if cam and q and Hit.route(q,"roll") and q.roll.sector and (q.roll.margin or -1)>.12 and q.from==i then
            c.slam_wait.angle=cam+q.roll.sector*45
        end
        o.exchange.delay="passing_wing"
        return "wait"
    end
    if q and q.danger_set==9 and Hit.route(q,"roll") and q.roll.sector and q.tracks==q.total and q.total==24
        and (q.source=="active" or q.source=="joints" and q.from==i) then
        o.exchange.slam_source=q.source
        return "sector",q.roll.sector
    end
    local plan=c.slam_wait
    if plan and plan.angle and plan.owner==o.target_object_address and plan.uid==o.target_unique_index
        and b==2 and i==plan.id and t>=plan.at and t-plan.at<=.16 and f<=10 and not q then
        local cam=world_angle()
        if cam then
            o.exchange.slam_source="prior_joints"
            return "sector",math.floor((plan.angle-cam+22.5)/45)%8
        end
    end
end

function R.slope(c,o,t,h,category)
    if not pilot(o) or h~="cSlidingSign" or o.move_action_enabled~=false or o.drawn~=false
        or o.prone or o.damage_action or o.distance>42 or not category or o.storm then return end
    if category~="glide" and category~="swing" and category~="area" and category~="beam" then return end
    if c.stopped_slide~=c.hunter_since then
        c.stopped_slide=c.hunter_since
        c.next_input=t+.04
        return c:emit(t,.04,"release","stop sprint on a sliding slope")
    end
    return nil,"await mobile frame after sliding"
end
return R
