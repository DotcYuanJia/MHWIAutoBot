local ItemBusy=require("orange.policy.items").busy
-- Controller-specific close combat for the assigned Rey Dau events. Keep aiming separate from
-- permission to attack: the input layer preserves the original release edge.
local D={}
local Ground=require("orange.discharge")
local Life=require("orange.action_lifecycle")
local Attention=require("orange.rey_target")
local Finish=require("orange.finishers")
local GS=require("orange.gs_planner")
local Defense=require("orange.gs_defense")
local Terrain=require("orange.field_route")
local abs,min,max=math.abs,math.min,math.max
local function angle(n) return (n+180)%360-180 end
local function clamp(n,l,h)return max(l,min(h,n))end
local weak={active_head=true,open_wound=true,active_weak_point=true}
local lock={cCharge=true,cStrongCharge=true,cSpiritCharge=true,cIdleToCharge=true,
    cVerticalSlash=true,cStrongVerticalSlash=true,cSpiritVerticalSlash=true,cSpiritVerticalSlash2=true,
    cParryCharge=true,cIdleToParryCharge=true,cParrySlash=true,cCloseMove=true,cCloseSlash=true,
    cTackle=true,cSpiritSideSlash=true,cStrongSideSlash=true,cWpMoveOn=true}
local aim_order={attack=true,charge=true,offset=true,secondary=true,tackle=true,focus_strike=true}
local function active(c,o)
    -- A receipt alone cannot lock the blade after control has returned.
    local h=c.hunter_move
    local waiting=ItemBusy(o) and not (o.drawn and lock[h]
        or o.move_action_enabled and (h=="cDash" or h=="cRun"))
    return c.config and c.config.input_backend=="gamepad" and Attention.assigned(o)
        and o.target_profile=="rey_dau" and o.target_legendary==2 and o.target_id==23
        and o.target_unique_index and o.target_object_address and o.target_found and o.weapon_type==0
        and o.mounted==false and not (o.loading or o.ending or o.result or o.prone or o.damage_action
            or o.wakeup or o.sleep_active or o.sleep_self or waiting or o.guard_sensor_error)
        and o.in_combat and o.bearing_deg and o.facing_bearing_deg and (o.health_ratio or 0)>0
        and o.target_hp and o.target_hp>0 and o.distance and o.distance<42
end

local function clear(o)
    local f=o.hit_forecast
    return not (o.storm or o.ground_escape or o.rail_escape or o.rey_spark_frame or o.ground_sensor_error
        or o.body_attack_read_error or (o.body_attack_shapes or 0)>0 or o.beam_risk
        or f and (f.entry or f.eta) or o.enemy_intent and (o.enemy_intent.change_requested
        or o.enemy_intent.change_trigger or o.enemy_intent.next_name or o.enemy_intent.end_trigger))
end

-- Once the fall has actually started, changing the chosen part with
-- every wing flap can reverse LS just as Y is pressed (a8f64d L7961).
-- Tie the approach, draw and camera to one *live* head. The old action
-- or an unobserved sleep loop never grants a new opening.
local function grounded_head(c,o)
    local q,x=c.topple,o.exchange
    if not q or not x or x.stage~="topple" or (x.frames or 0)<74
        or q.uid~=o.target_unique_index or q.owner~=o.target_object_address
        or o.motion_bank_id~=3 or not o.rey_tempo or q.serial and q.serial~=o.rey_tempo.serial
        or not (x.move=="cToDamageFallDown" and q.fall or x.move=="cDamageTrapIvy" and q.ivy
            or x.move=="cDamageDown" and q.id)
        or not o.head_age or o.head_age>.15 or o.head_age<0 or not o.head_distance
        or o.head_distance<1.10 or o.head_distance>19 or not o.head_bearing_deg
        or not o.head_facing_bearing_deg or not o.head_height or o.head_height>3.28
        or o.head_height< -1.36 or o.ground_events or o.beam_events or not clear(o) then return end
    return {kind="head",d=o.head_distance,yaw=o.head_bearing_deg,rel=o.head_facing_bearing_deg,
        height=o.head_height,anchored=true}
end

function D.reset_line(c,o)
    if not active(c,o) or not o.drawn or c.block_carry or (o.health_ratio or 0)<.38
        or not o.exchange or (o.exchange.frames or 0)<155 then return end
    local p=grounded_head(c,o)
    if not p or p.d>10.8 then return end
    -- During the tumble the nearest wing may be behind the hunter.
    -- End a roughly 4 m roll about 3.2 m to the side of the jaw.
    local arc=math.deg(math.acos(clamp((p.d*p.d+16-3.2^2)/(8*p.d),-1,1)))
    local sign=abs(p.rel)>7 and (p.rel<0 and 1 or -1) or (c.side=="left" and -1 or 1)
    local yaw=angle(p.yaw+sign*arc)
    o.duel={choice="down_reset",part="head",yaw=yaw,rel=p.rel,left=o.exchange.frames}
    return yaw,p.yaw
end

-- The hunter often passes through the horn on the high Focus Strike.
-- Reface during the remaining animation rather than starting a true
-- charge at the old heading. The direct follow-up has already had its
-- chance on this frame. Never override it, a defense, or a live field.
function D.pierce_line(c,o,t,h,m)
    if h~="cPenetrateSlashHighHitWeakGround" and h~="cPenetrateSlashHighHitWeakGroundR"
        and h~="cPenetrateSlashHighHitFinish" and h~="cPenetrateSlashHitWeak" then return end
    local id,f=o.hunter_motion_id,o.hunter_action_frame
    local x=o.exchange
    if not f or f<36 or o.hunter_motion_bank_id~=20 or not x or x.reserve
        or not active(c,o) or not o.drawn or not clear(o) or o.ground_events or o.beam_events
        or o.guard_active or o.gs_sensor_error or o.slinger_aim_active or c.block_carry
        or c.tackle_setup or c.offset_cast or c.charge_until or c.recovery_sent
        or c.pierce_follow==c.hunter_since or o.aim_candidate_uid~=o.target_unique_index
        or (o.health_ratio or 0)<.38 or (o.aim_age or 1)>.18 then return end
    local stagger=x.stage=="topple" or x.stage=="stagger"
    if not stagger and m~="cDamagePrePointHit" and m~="cDamageMin" then return end
    local w=Defense.window(h,id,"dodge")
    if not w then return end
    local p=D.point(c,o)
    -- During 3/79 the joint rises more than ten metres above the
    -- hunter. Track its bearing in the ground plane. This grants a
    -- reposition only; reach and Y permission are re-read on landing.
    if o.head_age and o.head_age>=0 and o.head_age<=.15 and o.head_distance
        and o.head_bearing_deg and o.head_facing_bearing_deg and o.head_height
        and (o.head_height>=-1.25 and o.head_height<=3.6 or stagger and (x.frames or 0)>=155)
        and o.head_distance>=abs(o.head_height)
        and (o.head_distance<=6 or not p or stagger and (x.frames or 0)>=155) then
        local d=math.sqrt(math.max(0,o.head_distance^2-o.head_height^2))
        if d>=1.2 and d<=17 then
            p={kind="head",d=d,yaw=o.head_bearing_deg,rel=o.head_facing_bearing_deg}
        end
    end
    if not p or p.d<1 or p.d>17 or not p.rel then return end
    local roll=GS.measured(o,"dodge")
    if stagger and (x.frames or 0)>=155 and f>=w[1] and (f<=w[3] or roll and roll.open)
        and roll and roll.index==3 and (roll.pre or roll.open) and o.cancel_pre_dodge~=false
        and (o.stamina_ratio or 0)>=.46 and t>=(c.next_evade or 0)
        and (p.d>=6.7 or p.d>=2.1 and abs(p.rel)>65) then
        local yaw=p.yaw
        if p.d<6.7 then
            local arc=math.deg(math.acos(clamp((p.d*p.d+16-3.2^2)/(8*p.d),-1,1)))
            yaw=angle(p.yaw+(p.rel<0 and arc or -arc))
        end
        local map=Terrain.opening_roll(o,yaw)
        if map then
            c.recovery_sent,c.next_evade=true,t+.55
            o.duel={choice="pierce_roll",part=p.kind,yaw=yaw,left=x.frames,terrain=map}
            return c:emit(t,.14,"dodge","close during the confirmed focus-strike exit",
                {move_yaw=yaw,direction="forward",duration=.14,steer_degrees=clamp(p.yaw*.5,-24,24),
                    close_route="pierce_roll"})
        end
    end
    if (c.aim_again or 0)>t or abs(p.yaw)<6 and (abs(p.rel)<26 or o.focus_active) then return end
    local yaw=clamp(p.yaw*.74,-39,39)
    c.aim_again=t+.075
    o.duel={choice="pierce_face",part=p.kind,yaw=p.yaw,rel=p.rel,left=x.frames}
    -- A second RB in the early resolve window can end the multi-hit
    -- attack. Move the camera only until that window has closed.
    local finish=Defense.window(h,id,"finish")
    if finish and f<=finish[3] then
        return c:emit(t,.045,"turn","frame the next cut during focus strike",{degrees=yaw})
    end
    return c:emit(t,.045,"blade_aim","face the live joint on focus-strike exit",
        {track_blade=true,blade_yaw=yaw})
end

-- a7c512 L2208. A real strong hit on a passing wing, but the head
-- was 9 m away and the wing now 100 degrees behind. After f69 the
-- hunter spent almost two seconds in 237 with an open roll. Close
-- the gap with a forward roll instead of treating any hit as a link.
function D.down_step(c,o,t,h)
    if not active(c,o) or h~="cStrongVerticalSlash" or o.hunter_motion_bank_id~=20
        or o.hunter_motion_id~=237 or not c.stroke_hit or not o.drawn or c.recovery_sent
        or c.charge_until or c.offset_cast or c.block_carry or c.tackle_setup or not o.exchange
        or o.exchange.stage~="topple" or (o.exchange.frames or 0)<160
        or (o.health_ratio or 0)<.43 or (o.stamina_ratio or 0)<.5 or t<c.next_evade
        or not o.hunter_action_frame or o.hunter_action_frame<62 or o.hunter_action_frame>118
        or o.gs_sensor_error or o.cancel_pre_dodge~=true or not o.aim_decision
        or o.aim_decision.ready or weak[o.aim_decision.selected] then return end
    local bit=GS.measured(o,"dodge")
    local p=grounded_head(c,o)
    if not p or not bit or not (bit.open or bit.pre) or p.d<6.65 or p.d>10.35
        or abs(p.yaw)>30 or abs(p.rel)>45 or p.height>2.65 then return end
    c.down_roll={uid=o.target_unique_index,owner=o.target_object_address,at=t,seq=o.rey_tempo.serial}
    c.recovery_sent=true
    o.duel={choice="down_step",part="head",yaw=p.yaw,rel=p.rel,left=o.exchange.frames}
    return c:emit(t,.14,"dodge","roll from spent strong slash toward the jaw",
        {direction="forward",move_yaw=p.yaw,steer_degrees=clamp(p.yaw*.52,-14,14),duration=.14})
end

function D.down_shoulder(c,o,t,h)
    local r=c.down_roll
    if not r then return end
    if t<r.at or t-r.at>1.09 or not active(c,o) or not o.rey_tempo or o.rey_tempo.serial~=r.seq
        or o.target_unique_index~=r.uid or o.target_object_address~=r.owner or not o.drawn
        or c.charge_until or c.block_carry or c.offset_cast then c.down_roll=nil;return end
    if not GS.roll(h,o.hunter_motion_id) or o.hunter_motion_bank_id~=20 or o.gs_sensor_error
        or c.roll_entry==c.hunter_since or (o.stamina_ratio or 0)<.30 then return end
    local p=grounded_head(c,o)
    local start,route=GS.shoulder(o,h)
    if not p or p.d>6.3 or p.height>3 or abs(p.yaw)>24 or abs(p.rel)>45
        or route~="roll_tackle" or not start or o.exchange.frames<start+94 then return end
    c.roll_entry,c.down_roll=c.hunter_since,nil
    o.duel={choice="down_shoulder",part="head",left=o.exchange.frames,yaw=p.yaw}
    o.gs_route,o.tackle_lead_frames=route,start
    return c:emit(t,.17,"tackle","shoulder from roll toward grounded jaw",
        {tackle_source=route,duration=.11})
end

function D.down_draw(c,o,t,h)
    if not active(c,o) or o.drawn~=false or not o.move_action_enabled or o.slinger_aim_active
        or o.guard_active or c.charge_until or c.offset_cast or c.tackle_setup or c.block_carry
        or not (h=="cDash" or h=="cRun" or h=="cDashTurn" or h=="cRunTurn")
        or (o.health_ratio or 0)<.30 or (o.stamina_ratio or 0)<.20
        or (t<c.next_input and (c.last_input~="approach" or t-c.last_input_at<.042)) then return end
    local p=grounded_head(c,o)
    if not p or p.d<2 or o.exchange.frames<150 or abs(p.yaw)>99 then return end
    if p.d>5.85 or abs(p.rel)>37 or abs(p.yaw)>40 then
        if p.d<3.25 then return end
        local run=p.d>6.2
        o.duel={choice="down_run",part=p.kind,left=o.exchange.frames,yaw=p.yaw,rel=p.rel}
        return c:emit(t,.078,"approach","close on grounded head",
            {duration=.18,move_yaw=p.yaw,steer_degrees=clamp(p.yaw*.62,-18,18),sprint=run})
    end
    if h~="cRun" and h~="cDash" or not Ground.commit(o,t,"cut",0) then return end
    o.duel={choice="down_draw",part=p.kind,left=o.exchange.frames,yaw=p.yaw,rel=p.rel}
    c.aligned_at=t
    return c:emit(t,.48,"attack","draw toward grounded head",
        {draw_yaw=p.yaw,duration=.10})
end

-- Value the nearest open wound, then the head or horn. Once a cut is
-- committed, avoid switching to a passing foot solely because it is closer.
function D.point(c,o)
    if not active(c,o) or not o.aim_candidates or o.aim_candidate_uid~=o.target_unique_index then return end
    if o.horn_line then return o.horn_line end
    local fixed=grounded_head(c,o)
    if fixed and fixed.d<10.4 then return fixed end
    local chasing=c.hunter_move=="cCloseMove" or c.hunter_move=="cCloseSlash"
    -- In 7d5a01 the cross slash went head -> leg as an open wound on
    -- the far side took over the camera between the two hits. A pierce
    -- is not available during the dash: stay on the actual head.
    if chasing and (o.head_age or 1)<.17 and o.head_distance and o.head_distance>.75
        and o.head_distance<=14.8 and o.head_bearing_deg and o.head_facing_bearing_deg
        and o.head_height and o.head_height<5.8 and o.head_height>=-1.8 then
        return {kind="head",d=o.head_distance,yaw=o.head_bearing_deg,rel=o.head_facing_bearing_deg,
            height=o.head_height,anchored=true}
    end
    local a=o.aim_decision or {}
    local chosen,best
    for _,p in ipairs(o.aim_candidates) do
        if p.bearing_deg and p.height and p.height>=-1.65 and p.height<=4.25 and p.distance
            and p.distance>=.60 and p.distance<=8.7 and (p.age or 99)<=.17 then
            local rel=angle(o.facing_bearing_deg+p.bearing_deg-o.bearing_deg)
            local w=weak[p.kind]
            local priority=(w and p.distance<=5.9 and abs(p.bearing_deg)<=65 and 5
                or p.kind=="head" and p.distance<=5.7 and 2.5 or 0)
                +(p.kind==a.selected and .68 or 0)
            local value=priority-p.distance*.55-abs(p.bearing_deg)*.012-abs(rel)*.007
                -max(0,abs(p.bearing_deg)-78)*.032
            if not best or value>best then
                best=value
                chosen={kind=p.kind,d=p.distance,yaw=p.bearing_deg,rel=rel,height=p.height,weak=w}
            end
        end
    end
    return chosen
end

function D.riposte(c,o,t,h,m,near,eta,ground,spark)
    local x=o.exchange
    if not (x and x.riposte and x.frames and x.frames>=81) or not active(c,o)
        or not o.drawn or not clear(o) or near or eta or ground or spark or x.reserve
        or o.rey_chain and o.rey_chain.kind=="hook" or c.last_counter==c.hunter_since
        or c.block_carry or c.charge_until or c.offset_cast or (o.health_ratio or 0)<.39
        or o.hunter_motion_bank_id~=20 or not (h=="cGuardReaction_Tech" and o.hunter_motion_id==129
            or h=="cGuardReaction_TechMiddle" and o.hunter_motion_id==131) then return end
    if not (x.stage=="roar" or x.stage=="recovery" or x.stage=="topple" or x.stage=="stagger"
        or x.stage=="tail_end") or not o.gs_flags or not o.hunter_action_frame then return end
    local p=D.point(c,o)
    if not p or p.d>5.05 or p.height>3.05 or abs(p.yaw)>43 then return end
    local pivot=x.stage=="roar" and m=="cRoar" and o.just_guard_action and abs(p.yaw)<25
        and p.kind=="head" and p.d<4.15
    if abs(p.rel)>48 and not pivot then return end
    local delay=max(0,(x.start or 40)-o.hunter_action_frame)/60
    if x.frames<(pivot and 81 or 91)+delay*60 or not Ground.commit(o,t,"cut",delay) then return end
    for _,q in ipairs(o.ground_events or {}) do
        if not q.at or q.at>=t-.06 then return end
    end
    if p.weak then return end
    c.last_counter,c.guard_until,c.ground_guard=c.hunter_since,nil,nil
    if c.storm then c.storm.cover=nil end
    o.duel={choice="guard_cut",part=p.kind,left=x.frames,yaw=p.yaw,rel=p.rel}
    return c:emit(t,.38,"attack","take confirmed guard recovery",
        {guard_punish=true,duration=.115,forward=pivot or p.d>=4 and abs(p.yaw)<=14})
end

-- Close diagonally while the next hit is still far away. Earlier pilots
-- strafed away even through the early, still-tracking part of the beam.
local moving={cDash=true,cRun=true,cWalk=true,cRunStop=true,cDashStop=true,cIdle=true,cWalkStop=true}
local side_step={cMove=true,cMoveStop=true,cAimWalk=true,cAimIdle=true,cAimWalkStop=true,
    cIdle=true,cIdleTurn=true,cAttackToWalk=true,cAttackToWalkLater=true}

-- A long cannon shot only predicts when to look. It cannot certify a
-- wound. On 50/163..166 the live active_head appeared at f264..274
-- in twelve separate openings. L4123 in a7c512 queued a strong charge
-- at f228, covering the entire time the weak collider was available.
function D.horn(c,o,t,h,m)
    local b,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    if not b or not i or not f or not active(c,o) or not clear(o)
        or c.charge_until or c.offset_cast or c.block_carry or c.tackle_setup
        or (c.guard_until or 0)>t or o.guard_active or o.slinger_aim_active
        or o.aim_candidate_uid~=o.target_unique_index or o.gs_sensor_error or not o.exchange
        or o.exchange.reserve or not o.exchange.frames or o.exchange.frames<85
        or o.ground_events or (o.stamina_ratio or 0)<.23 or (o.health_ratio or 0)<.34
        or not o.head_distance or not o.head_bearing_deg or not o.head_facing_bearing_deg
        or not o.head_height or (o.head_age or 99)>.16 or o.head_age<0 then return end
    local cannon=m=="cToRailgunAttack" and b==50 and i>=163 and i<=166 and f>=146
    if not cannon and not (b==2 and (
        m=="cToRailgunAttack" and (i==46 or i==47) or
        m=="cToRailgunFly" and (i==64 or i==65) and f>=44 or
        m=="cToRailgunBackStepAttack" and (i==248 or i==249) and f>=35)) then return end
    local p={kind="head",yaw=o.head_bearing_deg,rel=o.head_facing_bearing_deg,
        height=o.head_height,d=o.head_distance}
    for _,point in ipairs(o.aim_candidates or {}) do
        if point.kind=="active_head" and (point.age or 1)<=.15 and point.age>=0 and point.bearing_deg
            and point.height and point.distance and point.distance>0 then
            p={kind="active_head",weak=true,yaw=point.bearing_deg,d=point.distance,
                rel=angle(o.facing_bearing_deg+point.bearing_deg-o.bearing_deg),height=point.height}
            break
        end
    end
    if not cannon and not p.weak or p.height< -1.22 or p.height>3.55 or p.d<1.05 or p.d>21
        or abs(p.yaw)>94 then return end
    local a=o.aim_decision or {}
    if a.ready and weak[a.selected] and a.selected~="active_head" then return end
    if o.drawn==false and moving[h] and o.move_action_enabled and p.d>5.7 then
        if t<c.next_input and c.last_input~="approach" or (c.horn_step or 0)>t then return end
        if not p.weak and f>302 and a.ready then return end
        if p.d>max(6,4+(o.exchange.frames-45)*.125) then return end
        c.horn_step=t+.073
        o.duel={choice="horn_run",part=p.kind,left=o.exchange.frames,yaw=p.yaw}
        return c:emit(t,.076,"approach","run toward the horn during cannon recovery",
            {sprint=p.d>6.45,move_yaw=p.yaw,steer_degrees=clamp(p.yaw*.64,-19,19),duration=.19})
    end
    if not o.drawn or not o.gs_flags or (c.next_focus_strike or 0)>t
        or (c.finisher and c.finisher.kind=="pierce" and t<(c.finisher.expires or 0)) then return end
    local slash=h=="cVerticalSlash" and o.hunter_motion_bank_id==20 and o.hunter_motion_id==213
        and o.hunter_action_frame and o.hunter_action_frame>=32 and o.hunter_action_frame<=127
    local strong=h=="cStrongVerticalSlash" and o.hunter_motion_bank_id==20 and o.hunter_motion_id==237
        and o.hunter_action_frame and o.hunter_action_frame>=54 and o.hunter_action_frame<=141
    local can_walk=side_step[h] and o.move_action_enabled
    if not slash and not strong and not can_walk then return end
    local align=abs(p.yaw)<=24 and abs(p.rel)<=36
    if p.weak and c.melee_focus and o.focus_active and p.d<=5.70 and align and p.height>=-1 then
        local action,why=Finish.trigger(c,o,t,h,p.kind,"pierce live horn from a legal recovery")
        if action then
            o.horn_line=p
            o.duel={choice="horn_pierce",part=p.kind,left=o.exchange.frames,yaw=p.yaw}
        end
        return action,why
    end
    local expect=cannon and slash and f>=208 and f<=276 and not p.weak
        and p.d<5.75 and abs(p.rel)<52 and abs(p.yaw)<44 and p.height>=-1
        and o.hunter_action_frame+(277-f)<138
    if not expect and not (p.weak and (p.d<=5.9 or can_walk and p.d<=9.6)) then return end
    o.horn_line=p
    if p.weak and can_walk and p.d>5.55 and abs(p.yaw)<70 and t>=c.next_input then
        o.duel={choice="horn_step",part=p.kind,left=o.exchange.frames,yaw=p.yaw}
        return c:emit(t,.083,"approach","step into active horn reach",
            {move_yaw=p.yaw,face_step=true,steer_degrees=clamp(p.yaw*.64,-17,17),duration=.17})
    end
    if p.d>5.95 or not expect and abs(p.rel)>82 then return end
    if (c.horn_turn or 0)>t then return nil,"keep horn in focus" end
    c.horn_turn=t+.074
    local yaw=clamp(p.yaw*.73,-33,33)
    o.duel={choice=expect and "horn_inspect" or "horn_face",part=p.kind,left=o.exchange.frames,yaw=p.yaw}
    return c:emit(t,.06,"turn","align horn during vertical cancel",
        {degrees=yaw,track_blade=true,blade_yaw=yaw,maintain_focus=true})
end

-- A legacy timer orders a sideways roll when the first wing's trail
-- expires. In e6c607 L1794 the nearest live gap was +0.73 m, and the
-- roll itself entered the previous discharge. Brake on verified dry ground.
function D.sweep_edge(c,o,t,m,spark)
    if not spark or spark<142 or spark>207 or not active(c,o) or not side_step[c.hunter_move]
        or not o.drawn or not o.move_action_enabled or o.guard_active or o.storm
        or o.ground_escape or o.ground_sensor_error or o.body_attack_read_error
        or (o.body_attack_shapes or 0)>0 or c.offset_cast or c.charge_until or c.tackle_setup
        or (m~="cToSlashLeftDoubleSecond" and m~="cToSlashRightDoubleSecond")
        or not (o.motion_bank_id==50 and (o.motion_id==179 or o.motion_id==180)
            or o.motion_bank_id==2 and (o.motion_id==86 or o.motion_id==87) and (o.action_frame or 999)<43)
        or o.hit_forecast and (o.hit_forecast.eta or o.hit_forecast.entry) then return end
    -- L876.77 s: two live capsules were clear by .52 m. 110 ms
    -- later, the final field aged past the old .22 s cutoff. Its
    -- fallback roll exposed the hunter to the second wing. Retain
    -- only that stationary, observed clearance on the very same pass.
    local p,prev=o.player_position,c.clear_edge
    if prev and c.spark and c.spark.second==false and prev.uid==o.target_unique_index
        and prev.actor==o.target_object_address and prev.move==m and prev.start==c.spark.at
        and t>prev.at and t-prev.at<=.32 and t-prev.last>.15 and spark>=174
        and p and p.x and p.z and (p.x-prev.x)^2+(p.z-prev.z)^2<.12
        and o.motion_bank_id==2 and not (o.rail_escape or o.beam_risk) then
        local ended=not o.ground_events or o.ground_uid==o.target_unique_index
        for _,e in ipairs(o.ground_events or {}) do
            if not e.at or e.at>prev.last+.01 then ended=false;break end
        end
        if ended then
            c.clear_edge,c.spark=nil,nil
            o.rey_spark_frame,o.rey_spark_second=nil,nil
            o.duel={choice="past_sweep",elapsed=t-prev.last}
            return nil,"hold position after measured discharge expires"
        end
    end
    if not o.ground_events or o.ground_uid~=o.target_unique_index then return end
    local pose=Ground.pose(o,t)
    if not pose then return end
    local margin,drift,count,last=99,99,0,0
    for _,e in ipairs(o.ground_events) do
        if not e.at then return end
        last=max(last,e.at)
        if e.at>=t-.22 and e.at<=t+.65 then
            count=count+1
            margin=min(margin,Ground.gap(pose,e,0))
            drift=min(drift,Ground.gap(pose,e,min(.116,max(0,e.at-pose.at))))
        end
    end
    if count==0 or margin<.48 or drift<.32 then return end
    if p and p.x and p.z and c.spark and c.spark.second==false then
        c.clear_edge={uid=o.target_unique_index,actor=o.target_object_address,move=m,
            start=c.spark.at,at=t,last=last,x=p.x,z=p.z}
    end
    o.duel={choice="hold_clear_edge",gap=margin,drift=drift,count=count}
    if (c.edge_until or 0)>t then return nil,"monitor return sweep from clear ground" end
    c.edge_until=t+.08
    return c:emit(t,.042,"turn","hold the measured gap and face the next sweep",
        {track_blade=true,blade_yaw=clamp(o.bearing_deg*.85,-43,43),degrees=0})
end

-- During an upper-body swing, a premature second Y+B can route to a
-- true charge from clip 345. Keep RT available for the return half.
function D.after_parry(c,o,t,m)
    if not active(c,o) or not o.drawn or not o.exchange or not o.gs_flags
        or not (m=="cToSlashLeftDoubleSecond" or m=="cToSlashRightDoubleSecond")
        or o.hunter_motion_bank_id~=20 or o.hunter_motion_id~=345
        or (c.hunter_move~="cAttackToWalk" and c.hunter_move~="cAttackToWalkLater")
        or not (c.before_hunter or ""):find("^cParrySlashHit") then return end
    o.offset_declined={source=345,why="parry_exit_to_spirit"}
    return true
end

-- Measured sequences e6c607 and 96af2f: 537 -> 326 -> 248. The
-- active wound alone does not grant this input. Wait for the real
-- stagger, native spirit bit, and more than four seconds of recovery.
function D.critical(c,o,t,h,m)
    local x=o.exchange
    -- 5732fa L7953: a finished head wound also enters 537, the
    -- native spirit buffer was visible at f89.
    if not (h=="cPenetrateSlashHighHitWeakGround" or h=="cPenetrateSlashHighHitFinish")
        or m~="cDamageCriticalHit" or not active(c,o)
        or not o.drawn or not x or x.stage~="stagger" or (x.frames or 0)<255
        or o.motion_bank_id~=3 or o.motion_id~=79 or (o.action_frame or 999)>48
        or o.hunter_motion_bank_id~=20 or o.hunter_motion_id~=537
        or not o.hunter_action_frame or o.hunter_action_frame<87 or o.hunter_action_frame>122
        or c.charge_until or c.pierce_follow==c.hunter_since or o.ground_events
        or o.gs_sensor_error or not o.weak_damage_action or (o.health_ratio or 0)<.40
        or (o.head_age or 99)>.17 or (o.head_distance or 99)>5.65 then return end
    local bit=GS.measured(o,"spirit")
    local transition=o.enemy_intent and o.enemy_intent.change_trigger
        and not o.enemy_intent.change_requested and not o.enemy_intent.next_name and o.action_frame<=9
    if bit and (not (bit.open or bit.pre) or transition) and o.hunter_action_frame<94 and not o.storm
        and not o.ground_escape and not o.beam_risk and (o.body_attack_shapes or 0)==0 then
        return nil,"wait for native critical charge buffer"
    end
    if not clear(o) or not bit or not (bit.open or bit.pre) or not Ground.commit(o,t,"strong",.36) then return end
    local budget=min(2.83,2.37+max(0,110-o.hunter_action_frame)/60)
    c.pierce_follow,c.charge_until,c.charge_action=c.hunter_since,t+budget,"cSpiritCharge"
    Life.charge_request(c,o,t)
    c.ordinary_charge.critical=true
    o.duel={choice="critical_spirit",left=x.frames,from=o.hunter_action_frame}
    return c:emit(t,.16,"charge","charge true slash on confirmed critical stagger",
        {duration=budget+.055,critical_spirit=true})
end

-- d1bf55 L5159..5202. A wound stagger changed to a real knockdown
-- during 326. The selected wing briefly went from 2.7 m to 15.3 m,
-- then came back while over six seconds remained. Keep the existing Y
-- hold through this transition only; the original deadline never moves.
function D.keep_on_fall(c,o,t,h,m)
    local q,p,x=c.topple,c.ordinary_charge,o.exchange
    if not p or not p.critical or not q or not q.id or not x or x.stage~="topple"
        or m~="cDamageDown" or o.motion_bank_id~=3 or (o.motion_id~=14 and o.motion_id~=15
            and o.motion_id~=17 and o.motion_id~=18) or (x.frames or 0)<275
        or h~="cSpiritCharge" or not active(c,o) or not o.drawn or not clear(o)
        or o.ground_events or o.beam_events or o.gs_sensor_error or not o.rey_tempo
        or q.uid~=o.target_unique_index or p.uid~=q.uid or q.owner~=o.target_object_address
        or q.serial~=o.rey_tempo.serial or p.expected~=h or not p.entered or not p.until_at
        or t<p.entered or t-p.entered>2.36 or t>=p.until_at or c.charge_until~=p.until_at
        or not o.charge_request or o.charge_request.state~="confirmed"
        or (o.head_distance or 99)>8.75 or (o.head_age or 99)>.16 or (o.distance or 99)>13.4
        or o.max_charge or (o.charge_level or 0)>=3 then return end
    x.keep_on_fall=true
    return true
end

-- The primary after a strong tackle (category 2, index 17) can cost
-- over 3.5 s before impact. If only a short confirmed opening remains,
-- take the normal rising slash via a tap instead of waiting out 217.
-- A tap is an attack, not an attempted or confirmed offset.
local function quick_rise(c,o,t,h)
    local x,f=o.exchange,o.hunter_action_frame
    if not x or not x.frames or x.reserve or x.frames>170
        or not (x.stage=="roar" or x.stage=="stagger" or x.stage=="topple" or x.stage=="tail_end")
        or o.hunter_motion_bank_id~=20 or o.hunter_motion_id~=217 or not f or f<30 or f>75
        or not active(c,o) or not o.drawn or not clear(o) or o.ground_events or o.beam_events
        or o.guard_active or o.slinger_aim_active or o.gs_sensor_error or o.target_airborne
        or c.charge_until or c.offset_cast or c.tackle_setup or c.strong_end==c.hunter_since
        or (o.health_ratio or 0)<.46 or (o.stamina_ratio or 0)<.25 or GS.chain(o,h)~="spirit" then return end
    local pre=max(0,42-f)
    local bit=GS.measured(o,"offset")
    -- The first action visible in 215 after a short release can already
    -- be f26. In a stable roar with spare health take a ten-frame
    -- risk margin, but retain the larger budget for a moving stagger.
    local need=x.stage=="roar" and (o.health_ratio or 0)>=.70 and 102 or 112
    if x.frames<need+pre or not bit or not (bit.open or bit.pre) then return end
    local p=D.point(c,o)
    if not p or p.weak or p.d>3.85 or p.height>2.85 or abs(p.yaw)>35 or abs(p.rel)>38
        or not Ground.commit(o,t,"cut",pre/60) then return end
    c.strong_end,c.next_chain=c.hunter_since,t+.35
    o.duel={choice="quick_rise",part=p.kind,rel=p.rel,left=x.frames}
    if o.offense then o.offense.goal="quick_rise" end
    return c:emit(t,.33,"attack","tap rising slash in a short tackle opening",{quick_rise=true,duration=.105})
end

function D.short_end(c,o,t,h,m)
    if h=="cTackle" then return quick_rise(c,o,t,h) end
    -- A real 237->216 route (84 ms in both local pad-independent trials).
    -- Use the wider, shorter attack only when the 248 heavy hit cannot fit.
    if h~="cStrongVerticalSlash" or o.hunter_motion_id~=237 or o.hunter_motion_bank_id~=20
        or not active(c,o) or not o.drawn or not clear(o) or o.ground_events or o.beam_events
        or c.charge_until or c.offset_cast or c.strong_end==c.hunter_since
        or (o.health_ratio or 0)<.41 or (o.stamina_ratio or 0)<.2
        or not o.hunter_action_frame or o.hunter_action_frame<54 or o.hunter_action_frame>113 then return end
    local x=o.exchange
    if not x or not x.frames or x.frames<127 or x.frames>202 or x.reserve then return end
    if not (x.stage=="topple" or x.stage=="stagger" or x.stage=="recovery"
        and (m=="cToRailgunAttack" or m=="cToRailgunFly" or m=="cToRailgunBackStepAttack"
        or m=="cBladeSwingFly")) then return end
    local p=D.point(c,o)
    if not p or p.weak or p.d>5.3 or p.height>2.85 or abs(p.rel)>58 or abs(p.yaw)>40 then return end
    local bit=GS.measured(o,"strong_side")
    if bit and not (bit.open or bit.pre) then return end
    if not Ground.commit(o,t,"strong",.13) then return end
    c.strong_end,c.next_chain=c.hunter_since,t+.4
    o.duel={choice="short_end",part=p.kind,rel=p.rel,left=x.frames}
    return c:emit(t,.36,"secondary","strong sweep before the end of the opening",
        {duration=.12,strong_side=true})
end

-- Allow a closing attack volume to trigger a guard before a real contact,
-- rather than a roll across a second live wing. No heavy slam/rail shots.
function D.frontal(c,o,t,h,m,q,delay)
    if not active(c,o) or not delay or delay>.17 or not o.drawn or o.guard_active or c.offset_cast
        or c.charge_until or c.tackle_setup or o.storm or o.ground_escape or o.rail_escape
        or t<(c.next_evade or 0) or t<(c.guard_until or 0) or not o.exchange
        or (o.stamina_ratio or 0)<.35 or o.motion_bank_id~=2 or o.distance>15
        or not q or q.source~="active" or q.uid~=o.target_unique_index or (q.tracks or 0)<1
        or (q.total or 0)<1 or not o.body_attack_distance or o.body_attack_distance>6.2
        or not (side_step[h] or h=="cGuardEnd") or abs(o.facing_bearing_deg)>60 then return end
    local i,f=o.motion_id,o.action_frame
    if not f or not m then return end
    local sweep=q.danger_set==2 and (i==86 or i==87) and m:match("Slash[LR]%a*Double") and f>=41 and f<=111
    local pass=(q.danger_set==0 or q.danger_set==7) and (i==26 or i==27 or i==166 or i==167)
        and m:find("Glide",1,true)
    local hook=q.danger_set==6 and (i==225 or i==226) and f>=10 and f<34 and m:find("Hook",1,true)
    if not (sweep or pass or hook) then return end
    local eta=q.entry or q.eta
    if eta and (eta>delay+.225 or eta<delay-.045) then return end
    -- be0595 L2194: centre-to-closest attack gap was still 4.38 m,
    -- swept lower bound only .02 m. A roll ended before the wing arrived.
    -- Use the guard already available in aim walk, after offset decisions.
    local crossing=sweep and not eta and h=="cAimWalk" and o.move_action_enabled and delay<=.11
        and f>=86 and f<=100 and q.state=="uncertain" and q.complete and q.total==16 and q.tracks==16
        and q.activation and q.activation==q.danger_activation and q.at==o.body_attack_at and q.at
        and t>=q.at and t-q.at<=.06 and not (q.overlap or o.body_attack_ambiguous or o.ground_events)
        and o.gs_flags and not o.gs_flags.guard_locked and (q.lower or 9)<.27
        and q.gap and q.gap>=3.5 and q.gap<=5 and (q.closing_speed or 0)>9
        and abs(o.facing_bearing_deg)<=34 and abs(q.angle or 180)<68
    if not eta and not crossing and not (sweep and q.tracks==q.total and f>=61 and f<=96 and q.gap and q.gap<3.5
        and (q.closing_speed or 0)>2) then return end
    if q.flank and abs(q.impact_angle or q.angle or 180)>76 then return end
    -- d1bf55 L466..472. RT at f63 lasted .40 s before contact,
    -- beyond the guard point. Only spend one short observation interval
    -- if all 16 live sweep shapes are presently well separated and a
    -- fresh guard is immediately available on 346. Re-evaluate on ETA.
    if sweep and not eta and f<74 and q.state=="uncertain" and q.total==16 and q.tracks==16
        and q.at==o.body_attack_at and q.at and t>=q.at and t-q.at<.055
        and q.activation and q.activation==q.danger_activation and q.overlap==false and (q.lower or 0)>.48
        and q.gap>2.6 and (q.closing_speed or 99)<13 and o.hunter_motion_id==346
        and (h=="cAttackToWalk" or h=="cAttackToWalkLater") and delay<=.075
        and abs(o.facing_bearing_deg)<34 and not o.ground_events and not o.body_attack_read_error
        and (GS.measured(o,"guard") or {}).open and not c.block_carry and o.rey_tempo and o.rey_tempo.serial then
        local prev=c.aimed_guard
        if not prev or prev.uid~=q.uid or prev.owner~=o.target_object_address or prev.serial~=o.rey_tempo.serial
            or prev.activation~=q.activation then
            c.aimed_guard={uid=q.uid,owner=o.target_object_address,serial=o.rey_tempo.serial,activation=q.activation}
            o.duel={choice="time_return_guard",gap=q.gap,speed=q.closing_speed}
            return nil,"wait one sample on the separated return wing"
        end
    end
    local hold=sweep and clamp((117-f)/61+.115,.39,.86) or max(.38,(eta or .23)+.25)
    c.guard_until,c.next_evade,c.evaded,c.body_reacted=t+hold,t+.32,true,true
    o.duel={choice="face_block",yaw=o.facing_bearing_deg,entry=eta,hold=hold,set=q.danger_set}
    if crossing then o.duel.crossing_gap=q.lower end
    return c:emit(t,.095,"guard","block crossing attack from facing stance",{duration=hold+.045})
end

local function face_step(c,o,i)
    local exit=c.hunter_move=="cGuardReaction_Tech" or c.hunter_move=="cGuardReaction_TechMiddle"
        or c.hunter_move=="cGuardEnd"
    if i.action~="strafe" or i.sprint or i.exit_focus or i.side_item or o.distance>28
        or not exit and (not o.move_action_enabled or not side_step[c.hunter_move] or o.guard_active)
        or o.rail_escape or o.gs_flags and o.gs_flags.guard_locked or i.use_selected then return end
    local m=(o.action_name or ""):match("([%w_]+)$") or ""
    local swing=m:find("Slash",1,true) or m:find("Glide",1,true) or m:find("Hook",1,true)
        or m:find("Blade",1,true) or m=="cTurningBite" or m=="cStungun" or m=="cTailSlam"
        or m:find("Railgun",1,true) or o.storm or o.rey_spark_frame
    if not swing then return end
    local yaw=o.bearing_deg
    if o.head_age and o.head_age<=.15 and o.head_bearing_deg and (o.head_distance or 0)>2 then
        local part=angle(o.head_bearing_deg-yaw)
        if abs(part)<52 then yaw=angle(yaw+.32*part) end
    end
    i.face_step=true
    i.steer_degrees=clamp(yaw*.76,-24,24)
    o.face_step={yaw=yaw,rel=o.facing_bearing_deg,source=c.hunter_move}
    return true
end

-- Require two fresh matching samples, a committed narrow projectile,
-- non-player attention, and a wide gap to the actual projected capsule.
-- The 8m explosion and fanning shells are deliberately excluded.
function D.free_lane(c,o,t,m)
    local e,x=o.beam_risk,o.exchange
    if not active(c,o) or (m~="cRailgunMiddle" and m~="cRailgunPetitFly" and m~="cRailgunPetitDouble")
        or not e or not x or (e.family~="middle" and e.family~="small") or e.mounted
        or (e.source~="terrain" and e.source~="transformed") or e.stage=="impact"
        or e.age<0 or e.age>.6 or o.beam_uid~=o.target_unique_index or e.gap<4.8
        or not o.rey_tempo or Attention.player(o)~=false or (o.head_age or 1)>.15
        or not o.head_axis_along or not o.head_axis_offset
        or (o.head_axis_along> -2 and o.head_axis_offset<5.4)
        or o.ground_events or o.rey_spark_frame or o.ground_escape or o.storm or o.rail_escape
        or o.guard_active or (o.body_attack_shapes or 0)>0 or o.body_attack_read_error
        or o.ground_sensor_error or (o.health_ratio or 0)<.42 or c.offset_cast or c.tackle_setup
        or t<(c.guard_until or 0) then c.free_lane=nil;return end
    local prev=c.free_lane
    c.free_lane={uid=o.target_unique_index,owner=o.target_object_address,at=t,gap=e.gap,
        id=e.id,serial=o.rey_tempo.serial,motion=o.motion_id,phase=(o.threat_timeline or {}).phase}
    if not prev or prev.uid~=o.target_unique_index or prev.owner~=o.target_object_address
        or prev.id~=e.id or prev.serial~=o.rey_tempo.serial or prev.motion~=o.motion_id
        or prev.phase~=c.free_lane.phase or t<=prev.at or t-prev.at>.16 or e.gap<prev.gap-.39 then return end
    if m=="cRailgunMiddle" then
        if o.motion_bank_id~=50 or not (o.motion_id==246 or o.motion_id==247)
            or o.action_frame<85 or o.action_frame>126 then return end
    elseif e.lead>.125 then return end
    o.duel={choice="beam_flank",gap=e.gap,prev=prev.gap,axis=o.head_axis_offset}
    o.pressure={mode="press",reason="two clear narrow beam samples",ready=(o.aim_decision or {}).ready}
    return true
end

-- During a zone departure the exchange is gone but a foot can remain
-- within reach for one more frame. d1bf55 L771.70 spent four seconds
-- in a true slash while the root travelled over 70 m. On the observed
-- exit clips, use the legal running cancel before ordinary target scoring.
function D.depart(c,o,t,h,m)
    local leaving=o.rey_ai and (o.rey_ai.state==8 or o.rey_ai.state==9)
    local takeoff=m=="cTakeOffDashTurn" and
        (o.motion_bank_id==1 and (o.motion_id==101 or o.motion_id==102 or o.motion_id==124 or o.motion_id==125)
        or leaving and o.motion_bank_id==50 and o.motion_id and o.motion_id>=101 and o.motion_id<=104)
    local leaving_roar=leaving and m=="cRoarShort" and o.motion_bank_id==4
        and (o.motion_id==63 or o.motion_id==64) and (o.action_frame or 0)>=130
    if not c.config or c.config.input_backend~="gamepad" or not (takeoff or leaving_roar)
        or not Attention.assigned(o) or o.target_profile~="rey_dau" or o.target_legendary~=2 or o.target_id~=23
        or o.in_combat~=false or not o.target_found or not o.target_unique_index or not o.target_object_address
        or o.weapon_type~=0 or o.mounted~=false or o.prone or o.damage_action or ItemBusy(o)
        or o.loading or o.ending or o.wakeup or not o.distance or o.distance>28 or not o.bearing_deg
        or not clear(o) or o.ground_events or o.beam_events or o.gs_sensor_error or o.guard_active
        or c.tackle_setup or c.offset_cast or c.charge_until or t<(c.guard_until or 0) then return end
    if h=="cStrongVerticalSlash" and o.hunter_motion_id==237 and o.hunter_motion_bank_id==20 then
        if not o.hunter_action_frame or o.hunter_action_frame<81 then
            return nil,"skip true slash on confirmed zone departure"
        end
    elseif not (h=="cAttackToWalk" or h=="cAttackToWalkLater" or h=="cMove" or h=="cAimWalk"
        or h=="cIdle" or h=="cMoveStop" or h=="cAimIdle" or h=="cVerticalSlash") then return end
    if h=="cVerticalSlash" and (o.hunter_motion_id~=213 or (o.hunter_action_frame or 0)<62) then
        return nil,"skip strong charge on confirmed zone departure"
    end
    if o.move_action_enabled~=true or t<c.next_input or (o.stamina_ratio or 0)<.18 then
        return nil,"wait for movement on zone departure"
    end
    o.duel={choice="depart",from=h}
    return c:emit(t,.105,"approach","run after confirmed departing monster",
        {sprint=true,move_yaw=o.bearing_deg,steer_degrees=clamp(o.bearing_deg*.5,-18,18),duration=.22})
end

-- The return sweep, tail slam and airborne wing continue playing long
-- after the body volumes close. Only take a cut after checking each
-- remaining live field against the hunter's current and advancing pose.
function D.reclaim(c,o,t,m,h)
    if not active(c,o) or not o.exchange or not clear(o) or o.motion_bank_id~=2
        or not o.action_frame or not o.motion_id or c.charge_until or c.tackle_setup
        or c.offset_cast or c.block_carry or o.gs_sensor_error
        or (o.health_ratio or 0)<.30 or (o.stamina_ratio or 0)<.24 then return end
    local id,f=o.motion_id,o.action_frame
    local left
    if (m=="cToSlashLeftDoubleSecond" or m=="cToSlashRightDoubleSecond")
        and (id==86 or id==87) and f>=128 then left=323-f
    elseif m=="cTailSlam" and (id==256 or id==257) and f>=90 then left=252-f
    elseif m=="cBladeSwingFly" and (id==96 or id==99) and f>=66 then left=339-f
    end
    if not left or left<=12 then return end
    local pose=Ground.pose(o,t)
    if o.ground_events then
        if o.ground_uid~=o.target_unique_index or not pose then return end
        for _,q in ipairs(o.ground_events) do
            if q.at>=t-.3 and (Ground.gap(pose,q,0)<1.4 or
                Ground.gap(pose,q,min(.22,max(0,q.at-pose.at)))<1.38) then return end
        end
    end
    if not Ground.commit(o,t,"cut",0) then return end
    local p=D.point(c,o)
    if not p then return end
    local ready=(o.aim_decision or {}).ready
    if not ready and o.drawn and p.d>6.6 then return end
    local tech=o.exchange.riposte and o.just_guard_action and o.guard_active
        and o.hunter_motion_bank_id==20 and o.hunter_motion_id==129 and h=="cGuardReaction_Tech"
    if tech and left>108 and p.d<=5.35 and p.height<=3.2 and abs(p.rel)<48 and abs(p.yaw)<62
        and c.last_counter~=c.hunter_since and not p.weak and not o.exchange.reserve
        and not (c.storm and c.storm.cover and (o.ground_events or o.storm))
        and not (o.threat_timeline and o.threat_timeline.phase)
        and (o.health_ratio or 0)>=.44 and (o.hunter_action_frame or 0)>=18 then
        c.last_counter,c.guard_until,c.ground_guard=c.hunter_since,nil,nil
        if c.storm then c.storm.cover=nil end
        c.counter_edge={at=t,expires=t+.29,move=m,uid=o.target_unique_index,owner=o.target_object_address,
            id=id,bank=2,serial=o.rey_tempo.serial}
        o.duel={choice="last_pulse_cut",part=p.kind,left=left}
        return c:emit(t,.37,"attack","counter at end of wing volume",
            {guard_punish=true,forward=p.d>=3.95 and abs(p.yaw)<18,duration=.105})
    end
    if t<(c.guard_until or 0) then return end
    if o.guard_active or not (side_step[h] or moving[h]) then return end
    if left<64 and o.drawn and ready then return end
    o.duel={choice="reclaim",part=p.kind,left=left}
    o.pressure={mode="press",reason="past live wing and residual current",ready=ready or false}
    return nil,nil,true
end

-- At the edge of the warning sphere the next roll can move back into
-- the delayed blast. This particular request accepts an all-angle block.
function D.burst(c,o,t,h,m,delay)
    local q=o.rail_escape
    -- a7c512 L8098. The ground marker was missing until after
    -- release. Set 13/14 is blockable from either side, even with
    -- the hunter turned away after a previous guard. Do not assume
    -- this is a perfect-guard opportunity or ask for an early roll.
    if active(c,o) and q and q.source=="geometry" and not q.ground_gap and m=="cRailgunShortRange"
        and o.motion_bank_id==2 and (o.motion_id==363 or o.motion_id==364)
        and o.drawn and side_step[h] and not o.guard_active and not o.storm and not o.ground_escape
        and (o.body_attack_shapes or 0)==0 and not o.body_attack_read_error and not o.gs_sensor_error
        and (o.health or 0)>32 and (o.stamina_ratio or 0)>=.55 and (o.stamina or 99)>49
        and (o.head_age or 1)<.16 and (o.head_axis_along or -1)>=0 and (o.head_axis_offset or 99)<7.3
        and o.distance<=13.4 and (q.range or 99)<=12.25 and not c.block_carry
        and not c.charge_until and not c.tackle_setup and not c.offset_cast
        and delay and delay<=.17 and q.lead and q.lead>=delay*60+1 and q.lead<=delay*60+16 then
        o.duel={choice="burst_no_marker",gap=q.range,left=q.lead}
        return "hold",q.lead/60+.52
    end
    if not active(c,o) or not q or m~="cRailgunShortRange" or not o.drawn
        or not side_step[h] or o.motion_bank_id~=2 or (o.motion_id~=363 and o.motion_id~=364)
        or q.source~="warning" or (o.rail_point_age or 99)>.7 or not q.ground_gap or q.ground_gap>6.65
        or not delay or delay>.17 or not q.lead or q.lead<delay*60+1 or q.lead>delay*60+18
        or (o.stamina_ratio or 0)<.55 or (o.health or 0)<35 or o.storm then return end
    o.duel={choice="burst_edge",gap=q.ground_gap,left=q.lead}
    return "hold",q.lead/60+.54
end

-- 7d5a01 L5160: beam aimed off the player, but its first intersection
-- with the ground moved 12.5 m horizontally by the instant of release.
-- Only widen the uncertain warning margin in front of a ready guard.
function D.rail_guard(c,o,t,h,m,delay)
    local b=o.beam_risk
    -- The two parts of the air shot produced contacts .22 s apart,
    -- longer than a single free roll. Use RT from running only with a
    -- deep, fresh two-part projection, enough stamina and no active LT.
    -- Both guard parameters are all-angle, not a parry opportunity.
    if active(c,o) and o.drawn==false and not o.slinger_aim_active and not o.aim_active
        and (h=="cDash" or h=="cRun" or h=="cDashStop" or h=="cRunStop")
        and o.move_action_enabled and not o.guard_active and o.distance>=12 and o.distance<=33
        and m=="cToRailgunFly" and o.motion_bank_id==50 and o.motion_id and o.motion_id>=169 and o.motion_id<=172
        and b and b.family=="fan" and b.source=="terrain" and b.stage=="warning" and b.count==5
        and b.sector and o.target_unique_index==o.beam_uid and b.age and b.age>=0 and b.age<=.53
        and (b.direct_gap or 99)<-.55 and (b.fan_gap or 99)<-.18 and b.lead and b.lead>=.088 and b.lead<=.236
        and (o.stamina_ratio or 0)>=.58 and (o.stamina or 0)>=68 and (o.health or 0)>=54
        and not (o.ground_escape or o.storm or o.rail_escape or ItemBusy(o) or o.gs_sensor_error
            or c.offset_cast or c.charge_until or o.body_attack_read_error or (o.body_attack_shapes or 0)>0)
        and abs(o.facing_bearing_deg)<=90 then
        o.duel={choice="guard_both_rays",gap=b.direct_gap,fan=b.fan_gap,left=b.lead}
        return b.lead+.74
    end
    if not active(c,o) or not o.drawn or not side_step[h] or o.guard_active or o.distance>19
       or m~="cToRailgunAttack" or o.motion_bank_id~=50 or not o.motion_id or o.motion_id<163 or o.motion_id>166
       or not delay or delay>.11 or not b or b.family~="large" or b.source~="terrain"
       or b.stage~="warning" or not b.sector or (b.age or 9)>.55 or (b.gap or 99)>4.6
       or o.beam_uid~=o.target_unique_index or (o.head_age or 1)>.18 or (o.head_axis_along or 0)<1
       or (o.head_axis_offset or 99)>7 or abs(o.facing_bearing_deg)>42
       or (o.stamina_ratio or 0)<.57 or (o.stamina or 99)<53 or (o.health or 0)<35
       or o.ground_escape or o.storm or o.rail_escape or c.charge_until or c.offset_cast
       or b.lead<delay-.012 or b.lead>delay+.175 then return end
    o.duel={choice="uncertain_rail",gap=b.gap,left=b.lead}
    return b.lead+.60
end

-- When the live wing is closing rapidly the short linear forecast
-- can still have no crossing time. Guard before an evasive step rotates
-- the runner away. Only one response per distinct action activation.
function D.draw_guard(c,o,t,h,m,q)
    if not active(c,o) or o.drawn~=false or not o.move_action_enabled or c.evaded
        or not (moving[h] or h=="cDashTurn" or h=="cRunTurn") or o.storm or o.ground_escape
        or t<c.next_evade or (o.stamina_ratio or 0)<.35 or abs(o.facing_bearing_deg)>43
        or not q or not q.complete or q.source~="active" or q.uid~=o.target_unique_index
        or q.tracks~=q.total or q.total~=16 or q.danger_set~=2 or o.body_attack_set~=2
        or o.motion_bank_id~=2 or (o.motion_id~=86 and o.motion_id~=87)
        or not m or not m:match("Slash[LR]%a*Double") or not o.action_frame
        or o.action_frame<54 or o.action_frame>103 or q.flank or abs(q.angle or 180)>54
        or (q.closing_speed or 0)<6 or (q.gap or 99)>4.35 or (q.lower or 99)>.94 then return end
    local projected=q.gap/q.closing_speed
    if projected<.055 or projected>.29 then return end
    local hold=clamp((119-o.action_frame)/63+.14,.42,.90)
    c.evaded,c.body_reacted,c.next_evade,c.guard_until=true,true,t+.31,t+hold
    o.duel={choice="draw_sweep",gap=q.gap,hold=hold,projected=projected}
    return c:emit(t,.10,"guard","draw guard as returning wing closes",{duration=hold+.045})
end
function D.advance(c,o,t,m,near,eta,ground,spark,timely)
    if timely or near or eta and eta<=.56 or ground or spark or not active(c,o) or o.drawn~=false
        or not o.exchange or not moving[c.hunter_move] or o.move_action_enabled~=true
        or (o.health_ratio or 0)<.43 or (o.stamina_ratio or 0)<.24 or o.guard_active or o.distance<11
        or not clear(o) or o.ground_events or o.beam_events or c.tackle_setup or c.offset_cast
        or c.charge_until or (c.guard_until or 0)>t then return end
    local b,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    if not b or not f or not i or b~=50 then return end
    local left
    if m=="cToRailgunFly" and i>=169 and i<=172 then left=107-f
    elseif m=="cToRailgunAttack" and i>=163 and i<=166 then left=111-f
    elseif m=="cRailgunMiddle" and (i==246 or i==247) then left=101-f
    elseif m=="cRailgun" and (i==151 or i==152) then left=160-f
    elseif m=="cBladeSlam" and (i==315 or i==316) then left=115-f
    end
    if not left or left<42 or not o.head_age or o.head_age>.16 then return end
    local yaw=o.bearing_deg
    local margin=angle((o.head_bearing_deg or yaw)-yaw)
    local hand=abs(margin)>3 and abs(margin)<82 and (margin>0 and -1 or 1)
        or ((c.escape_side or c.side)=="left" and -1 or 1)
    local aim=angle(yaw+hand*(o.distance>20 and 24 or left>80 and 34 or 49))
    o.duel={choice="cut_in",yaw=aim,left=left}
    return c:emit(t,.087,"approach","close diagonally during early tracking",
        {duration=.162,sprint=true,move_yaw=aim,steer_degrees=clamp(yaw*.47,-17,17)})
end

function D.guide(c,o,t,i,detail)
    if i and (i.action=="guard" or i.action=="dodge" or i.action=="focus_strike"
        or i.action=="mount" or i.action=="sheathe") then
        c.block_aim_until=t+(i.duration or .16)+.035
    end
    if active(c,o) and o.drawn and i and face_step(c,o,i) then return i,detail end
    if not i and t<(c.block_aim_until or 0) then return i,detail end
    local turn_guard=i and i.action=="turn" and o.just_guard_action and o.exchange
        and o.exchange.stage=="roar" and (o.exchange.frames or 0)>80 and clear(o)
    if not active(c,o) or o.drawn~=true or o.guard_active and not (turn_guard or i and i.guard_punish)
        or o.slinger_aim_active or o.distance>15 or c.block_carry or o.rail_escape then return i,detail end
    local h=c.hunter_move
    local a=i and i.action
    if a and not (aim_order[a] or turn_guard or a=="turn" and lock[h] or a=="release" and lock[h]
        or a=="approach" and h=="cTackle" and not i.sprint) then return i,detail end
    if not a and (not lock[h] or (c.aim_again or 0)>t) then return i,detail end
    if not a and (o.ground_escape or o.storm or o.gs_route or c.armor_hold==c.hunter_since and h~="cTackle")
        then return i,detail end
    if a=="tackle" and i.tackle_source=="roll_tackle" or (a=="release" and o.damage_action) then return i,detail end
    local p=D.point(c,o)
    if not p then return i,detail end
    if a=="offset" and abs(p.yaw)>58 then return i,detail end
    -- Keep the camera anchored on the actual opening. Turn toward an
    -- off-axis horn while recovering without issuing another Y edge.
    local yaw=p.yaw
    if p.anchored and i and i.offset_follow and i.forward and abs(yaw)<73 then i.draw_yaw=yaw end
    if p.anchored and h=="cCloseSlash" and (o.hunter_action_frame or 0)>34 and abs(yaw)>110 then
        -- A rapid head pass may cross the ±180 seam. Do not chase
        -- behind the hunter during the final active frames.
        yaw=0
    end
    if a=="turn" and i.maintain_focus then yaw=i.degrees end
    local wide=abs(yaw)>75 and abs(p.rel)<=25
    if wide and h~="cTackle" and not o.focus_active and not turn_guard then return i,detail end
    if not a and o.focus_active and abs(yaw)<3.5 and (c.aim_renew or 0)>t then return i,detail end
    if not a or a=="approach" then
        i={action="blade_aim"}
        detail="track joint during committed swing"
    end
    i.track_blade=true
    i.blade_yaw=clamp(yaw*(abs(yaw)<16 and .68 or .87),-43,43)
    if abs(yaw)<2.6 then i.blade_yaw=0 end
    c.aim_again,c.aim_renew=t+.070,t+.21
    o.blade_track={part=p.kind,yaw=yaw,rel=p.rel,distance=p.d,active=o.focus_active,anchor=p.anchored}
    return i,detail
end

return D
