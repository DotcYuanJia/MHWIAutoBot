local ItemBusy=require("orange.policy.items").busy
-- Great Sword offset selection for the assigned arch-tempered Rey Dau.
-- Public inputs are ordinary LS, LT + RS, RT and Y+B. Times are seconds
-- from the current observation. The model never certifies a safe volume.
local W={}
local Offset=require("orange.offset")
local Attention=require("orange.rey_target")
local Ground=require("orange.discharge")
local Plan=require("orange.gs_planner")
local abs,min,max,sqrt=math.abs,math.min,math.max,math.sqrt
local function clamp(v,a,b) return max(a,min(b,v)) end
local function angle(v) return (v+180)%360-180 end
local function point(v) return v and v.x and v.y and v.z end
local function short(o) return (o.hunter_action_name or ""):match("([%w_]+)$") end
local steps={cMove=true,cMoveStop=true,cIdle=true,cIdleTurn=true,cAimIdle=true,cAimWalk=true,
    cAimWalkStop=true,cAttackToWalk=true,cAttackToWalkLater=true}
local running={cDash=true,cRun=true,cDashStop=true,cRunStop=true,cWalk=true,cIdle=true}
-- Direction is the *active* wing, not the first word of the second
-- action. 179/86 uses slots 0..15 and 180/87 uses slots 16..31.
local ground={
    cSlashLeftDouble={179,86,1,"sweep"},cSlashRightDouble={180,87,-1,"sweep"},
    cToSlashLeftDoubleSecond={180,87,-1,"return"},cToSlashRightDoubleSecond={179,86,1,"return"}
}
local lift={cBladeGlideFromGroundToGround="cToBladeGlideFromGroundToGroundAttack",
    cBladeGlideFromGround="cToBladeGlideFromGroundAttack"}
local direct={cBladeGlideFromGlide=true,cBladeGlideFromGlideToGround=true}
local function actor(c,o)
    return c.config and c.config.input_backend=="gamepad" and Attention.assigned(o) and o.target_id==23
        and o.target_legendary==2 and o.target_profile=="rey_dau" and o.weapon_type==0
        and o.target_unique_index and o.target_object_address and o.target_found and o.mounted==false
        and o.in_combat and o.target_hp and o.target_hp>0 and o.rey_tempo and o.rey_tempo.serial
        and o.bearing_deg and o.facing_bearing_deg and point(o.player_position) and point(o.target_position)
        and not (o.ending or o.loading or o.wakeup or o.result or o.sleep_active or o.prone or o.damage_action)
end
function W.selected(c,o,m)
    return c.config and c.config.input_backend=="gamepad" and Attention.assigned(o)
        and o.target_profile=="rey_dau" and (ground[m]~=nil or lift[m]~=nil or direct[m] or m=="cBladeGlideToGround")
end
function W.owns(c,o,m)
    return W.selected(c,o,m) and actor(c,o)
end

-- Attack clocks from the live blend-tree end to the first close capsule.
-- These are rounded centres of distance bins (see wing_intercepts.py).
-- A 1.6 m advance is part of the 474 -> 476 path, not a free dodge.
local knots={
    sweep={{3,68},{5,81},{7,92},{9,101},{11,106},{14,110}},
    ["return"]={{3,57},{5,73},{7,86},{9,98},{11,107},{14,110}},
    jump={{4,82},{7,88},{10,91},{13,100},{16,111},{20,124}},
    glide={{6,48},{9,55},{14,57},{18,60},{23,67},{28,80}},
    dash={{6,52},{10,63},{14,75},{20,96}}
}
local function interpolate(k,d)
    local a=k[1]
    if d<=a[1] then return a[2] end
    for i=2,#k do
        local b=k[i]
        if d<=b[1] then return a[2]+(d-a[1])*(b[2]-a[2])/(b[1]-a[1]) end
        a=b
    end
    return a[2]
end
local function tree(o,default,low,high)
    local n=o.motion_leaf
    if n and n.bank==2 and n.tree_end then
        if n.tree_end<low or n.tree_end>high then return end
        return n.tree_end
    end
    return default
end
local function geometry(o,side)
    local p,t,h=o.player_position,o.target_position,o.head_position
    local x,z=t.x-p.x,t.z-p.z
    local d=sqrt(x*x+z*z)
    if d<.5 then return end
    local theta
    if point(h) and (o.head_age or 99)<=.18 and o.head_age>=0 then
        local dx,dz=h.x-t.x,h.z-t.z
        if dx*dx+dz*dz>1.44 then
            theta=side*math.deg(math.atan(dz*x-dx*z,-dx*x-dz*z))
        end
    end
    return d,t.y-p.y,theta,math.deg(math.atan(z,x))-o.bearing_deg
end

-- A class alone cannot distinguish the sliding blade from an overhead
-- slam. Never arm on attack 5 (2/96,99) or attack 9 (2/301..304).
function W.read(o,m)
    local b,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    local r=ground[m]
    if not b or not i or not f or f<0 or not o.rey_tempo or not o.rey_tempo.rate
        or not point(o.player_position) or not point(o.target_position) or not o.bearing_deg
        or not o.facing_bearing_deg then return end
    local mode,side,remain,follow
    if r then
        mode,side=r[4],r[3]
        if b==50 and i==r[1] then
            local ending=tree(o,mode=="return" and 38 or 41,30,58)
            if not ending or f>ending+1 then return end
            remain=ending-f
        elseif b==2 and i==r[2] and f<=27 then remain=-f
        else return end
    elseif lift[m] and b==50 and i>=212 and i<=215 then
        side,mode,follow=i%2==0 and 1 or -1,"jump",lift[m]
        local ending=33
        if i<=213 then ending=tree(o,49,44,71) end
        if not ending or f>ending+1 then return end
        -- The second tree lasts 33 frames and is already part of the
        -- fitted jump duration. Never count it a second time.
        remain=i<=213 and (ending-f) or -f
    elseif direct[m] and b==50 and (i==217 or i==218) then
        side,mode=i==217 and 1 or -1,"glide"
        local ending=tree(o,36.5,32,48)
        if not ending or f>ending then return end
        remain=ending-f
    elseif m=="cBladeGlideToGround" and b==50 and (i==157 or i==158) then
        side,mode=i==157 and 1 or -1,"dash"
        local ending=tree(o,57,45,80)
        if not ending or f>ending then return end
        remain=ending-f
    else return end
    local d,y,theta,cam=geometry(o,side)
    if not d then return end
    local rate=clamp(o.rey_tempo.rate,56,75)
    local phase=interpolate(knots[mode],d)
    if r and b==2 then
        -- Later body samples already include the monster's wind-up
        -- translation. Avoid repeatedly adding the backwards step.
        phase=phase-3
    end
    local left=(remain+phase)/rate
    local set=r and 2 or side==1 and 0 or 7
    -- Aim short of the crossing point. The physical wing approaches
    -- from opposite sides on the ground and in a horizontal fly-by.
    local bias=r and side*clamp(34-1.95*d,9,23) or -side*(mode=="jump" and 9 or 14)
    -- The side bias cannot turn a good approach to the root into a
    -- back-facing one, particularly out of 20/341 after a hit.
    if r and abs(o.facing_bearing_deg)<=53 and abs(o.bearing_deg)<=42 and
        abs(o.facing_bearing_deg+bias)>abs(o.facing_bearing_deg) then
        bias=side*min(abs(bias),max(0,43-abs(o.facing_bearing_deg)))
    end
    return {mode=mode,side=side,set=set,left=left,phase=phase,rate=rate,range=d,dy=y,theta=theta,
        cam=cam,follow=follow,yaw=angle(o.bearing_deg+bias),rel=angle(o.facing_bearing_deg+bias),bias=bias}
end

local function pending(o)
    local e=o.enemy_intent
    return e and (e.change_requested or e.end_requested or e.end_trigger or e.next_name)
end

-- d1bf55 L2468. The returning wing changed from request 0 to 7
-- between 2/167 and 2/27. A distance of 7.41 m was closing at 61.6
-- m/s, but the new set had no history. Releasing RT during 128
-- produced 122 and an early roll. Only extend an active frontal guard.
function W.carry(c,o,t,h,m)
    local f,id=o.action_frame,o.motion_id
    if not actor(c,o) or not o.drawn or not o.guard_active or not o.gs_flags or not o.gs_flags.guard
        or o.gs_flags.guard_locked or o.gs_sensor_error or c.charge_until or c.offset_cast or c.tackle_setup
        or (o.stamina_ratio or 0)<.46 or (o.stamina or 0)<46 or abs(o.facing_bearing_deg)>38
        or not (m=="cToBladeGlideFromGroundToGroundAttack" or m=="cToBladeGlideFromGroundAttack"
            or m=="cBladeGlideFromGlide" or m=="cBladeGlideFromGlideToGround")
        or not (h=="cGuardReaction_Middle" and o.hunter_motion_id==128
            or h=="cGuardReaction_Large" and o.hunter_motion_id==127)
        or o.hunter_motion_bank_id~=20 or not o.hunter_action_frame or o.hunter_action_frame<37
        or o.motion_bank_id~=2 or not f or (id~=166 and id~=167) or f<14 or f>26
        or o.storm or o.ground_escape or o.rail_escape or o.beam_risk or pending(o)
        or o.body_attack_read_error or o.ground_sensor_error then return end
    local q=o.hit_forecast
    if not q or q.source~="active" or q.state~="uncertain" or q.entry or q.eta
        or not q.at or t<q.at or t-q.at>.06 or q.at~=o.body_attack_at
        or o.body_attack_set~=0 or q.danger_set~=0 or q.uid~=o.target_unique_index
        or q.tracks~=23 or q.total~=23 or o.body_attack_shapes~=23 or not q.activation
        or q.activation~=q.danger_activation or (q.closing_speed or 0)<24
        or abs(q.angle or 180)>50 or q.flank or (q.gap or 99)>11.4 or q.gap<=0
        or q.gap/q.closing_speed>.28 then return end
    local left=(26-f+35)/clamp(o.rey_tempo.rate or 63,56,75)
    o.wing_carry={request=id==166 and 0 or 7,gap=q.gap,speed=q.closing_speed,left=left}
    return clamp(left+.15,.54,.9),"glide"
end
local function pulse_clear(o,t)
    if not o.ground_events then return true end
    if o.ground_uid~=o.target_unique_index then return false end
    local pose=Ground.pose(o,t)
    if not pose then return false end
    for _,g in ipairs(o.ground_events) do
        if not g.at or not g.x or not g.y or not g.z or not g.radius then return false end
        if g.at>=t-.17 and (Ground.gap(pose,g,0)<1.45 or
            Ground.gap(pose,g,clamp(g.at-pose.at,0,.22))<1.40) then return false end
    end
    return true
end
local function permitted(o,q)
    local d,theta=q.range,q.theta
    if not theta then return false end
    local player=Attention.player(o)
    local confirmed=player==true
    -- A Palico-targeted wing can cross the hunter. Restrict this
    -- exception to a narrow, near-side geometry on a physical sweep.
    if q.mode=="sweep" or q.mode=="return" then
        if abs(q.dy)>(confirmed and 4.55 or 3.45) or d<3.45 or d>14.65 then return false end
        local ret=q.mode=="return"
        if confirmed then return d<12.9 and theta> (ret and -50 or -120) and theta<(ret and 124 or 70) end
        if player==nil then return false end
        return d>=5.15 and d<=10.7 and (o.health_ratio or 0)>=.67 and
            theta>(ret and -5 or -68) and theta<(ret and 85 or 39)
    end
    if not confirmed then return false end
    if q.mode=="jump" then
        return d>=4.1 and d<=16.5 and abs(q.dy)<4 and abs(theta)<=60
    end
    if q.mode=="glide" then
        return d>=7.2 and d<=26 and q.dy>=1.2 and q.dy<16 and theta>=-62 and theta<=22
    end
    return q.mode=="dash" and d>=7.5 and d<=16.0 and q.dy>1.5 and q.dy<10 and theta>=-48 and theta<=5
end

local function lag(o,h,delay)
    -- The post-tech 338 route needs 72f. The post-parry 345
    -- route can consume Y+B as true charge. Neither is a neutral 474.
    local id=o.hunter_motion_id
    if h:match("^cGuard") or id==338 or id==345 or id==346 then return end
    if o.hunter_motion_bank_id==21 and o.focus_active and o.aim_type==3
        and (h=="cAimWalk" or h=="cAimWalkStop" or h=="cAimIdle")
        and o.move_action_enabled and not o.gs_flags.guard_locked then return .06,"focus" end
    if not delay or delay<0 or delay>.52 then return end
    if h=="cVerticalSlash" or h=="cStrongVerticalSlash" or h=="cTackle" or Plan.roll(h,id) then
        local bit=Plan.measured(o,"offset")
        if bit and not (bit.open or bit.pre) then return end
        if (o.gs_clock or {}).frozen and (o.gs_clock.frozen or 0)>.07 then return end
    end
    return delay,delay>.04 and "buffer" or "direct"
end

-- Only the current activation can own a step, a draw or a release.
-- There is no timer which presses Y+B after a blind approach.
local function plan(c,o,t,m,q)
    local a=c.wing_plan
    if not a or a.actor~=o.target_object_address or a.uid~=o.target_unique_index
        or a.serial~=o.rey_tempo.serial or a.move~=m or a.side~=q.side
        or t<a.last or t-a.last>.30 or o.action_frame+5<a.frame and a.clip==o.motion_id then
        local p=o.player_position
        a={uid=o.target_unique_index,actor=o.target_object_address,serial=o.rey_tempo.serial,
            side=q.side,move=m,at=t,x=p.x,z=p.z,frame=o.action_frame}
        c.wing_plan=a
    end
    a.last,a.frame,a.clip=t,o.action_frame,o.motion_id
    return a
end

-- Check the path of the proposed step against the live independent
-- discharges. A safe starting point does not imply a safe endpoint.
local function can_step(o,t,q,yaw,length)
    local p=o.player_position
    local a=math.rad(q.cam+yaw)
    local dx,dz=length*math.cos(a),length*math.sin(a)
    for _,g in ipairs(o.ground_events or {}) do
        if g.at>=t-.2 then
            local x,z=g.x-p.x,g.z-p.z
            local k=clamp((x*dx+z*dz)/max(.001,length*length),0,1)
            if (x-k*dx)^2+(z-k*dz)^2<(g.radius+1.05)^2 then return false end
        end
    end
    return true
end

function W.clear_trail(c,o,t,m)
    local g=ground[m]
    if not g or g[4]~="return" or not actor(c,o) or not c.spark or c.spark.second~=false
        or c.spark.uid~=o.target_unique_index or not o.drawn or not o.ground_events
        or #o.ground_events<2 or o.storm or o.ground_escape or o.ground_sensor_error
        or o.body_attack_read_error or (o.body_attack_shapes or 0)>0
        or not pulse_clear(o,t) then return end
    local q=W.read(o,m)
    if not q or q.left<1.18 or not permitted(o,q) or not can_step(o,t,q,q.yaw,1.85)
        or not Ground.commit(o,t,"cut",.1) then return end
    o.wing_trail="outside_measured_fields"
    return true
end

-- After an offset with no stagger, the first wing's pulse may use
-- the available parry time. Turn the *hunter* out of 345/346 instead
-- of pivoting the camera and strafing away from the next block.
function W.return_stance(c,o,t,m,h)
    local r=ground[m]
    if not r or r[4]~="return" or not actor(c,o) or o.motion_bank_id~=2 or o.motion_id~=r[2]
        or not o.action_frame or o.action_frame<18 or o.action_frame>56 or not o.drawn
        or not o.gs_flags or o.gs_sensor_error or not o.move_action_enabled
        or abs(o.facing_bearing_deg)<38 or abs(o.facing_bearing_deg)>125 or o.distance>14
        or c.offset_cast or c.charge_until or c.tackle_setup or c.block_carry or t<(c.guard_until or 0)
        or o.storm or o.ground_escape or o.rail_escape or o.beam_risk or o.rey_spark_frame
        or o.body_attack_read_error or o.ground_sensor_error or pending(o)
        or o.hit_forecast and (o.hit_forecast.eta or o.hit_forecast.entry)
        or (o.body_attack_shapes or 0)>0 and (o.body_attack_set~=2 or (o.body_attack_distance or 0)<3.35)
        or (o.stamina_ratio or 0)<.22 or o.hunter_motion_bank_id~=20 then return end
    local id=o.hunter_motion_id
    if not ((h=="cAttackToWalk" or h=="cAttackToWalkLater") and (id==345 or id==346)
        or h=="cGuardReaction_Tech" and id==129 and (o.hunter_action_frame or 0)>=25) then return end
    if o.ground_events and o.ground_uid~=o.target_unique_index then return end
    for _,e in ipairs(o.ground_events or {}) do
        if not e.at or e.at>=t-.20 then return end
    end
    if c.return_step and c.return_step.serial==o.rey_tempo.serial and c.return_step.uid==o.target_unique_index
        and t>=c.return_step.at and t-c.return_step.at<.89 then return end
    c.return_step={serial=o.rey_tempo.serial,uid=o.target_unique_index,at=t}
    local yaw=angle(o.bearing_deg+r[3]*8)
    o.wing_prep={mode="return_face",range=o.distance,yaw=yaw,from=o.facing_bearing_deg}
    return c:emit(t,.072,"approach","turn out of offset recovery toward the returning wing",
        {move_yaw=yaw,wing_step=true,steer_degrees=clamp(yaw*.7,-18,18),duration=.121,
            exit_focus=not not o.focus_active})
end

local function align(c,o,t,h,q,a,reason)
    if not steps[h] or not o.move_action_enabled or o.guard_active or o.gs_flags.guard_locked
        or t-a.at>.64 or abs(q.yaw)>112 or (c.last_input=="attack" and t-(c.last_input_at or 0)<.23)
        or (h=="cAttackToWalk" or h=="cAttackToWalkLater") and o.hunter_motion_id==345 then return end
    local p=o.player_position
    local travelled=sqrt((p.x-a.x)^2+(p.z-a.z)^2)
    local air=q.mode=="jump" or q.mode=="dash" or q.mode=="glide"
    local room=q.left-1.22
    if room<.085 then return end
    local drive=q.range>(air and 8.5 or 9.6)
    -- Probe results: inside 8 m a 1 m wing-side step improved both
    -- halves. Farther out the return is more central. For a retreating
    -- takeoff use the flight line, not the approaching wingtip.
    local side=q.side
    -- The near sweep crosses laterally. At range close the radius,
    -- keeping a slight bias to the wing that will arrive. Avoid a
    -- second full step under the jaw or over the old discharge.
    local steer=(q.mode=="jump" or q.mode=="dash") and 0 or
        q.mode=="glide" and 42 or q.range<8 and 67 or q.mode=="return" and 0 or 16
    local yaw=angle(o.bearing_deg+side*steer)
    local turn=clamp(q.yaw*.77,-18,18)
    local distance=drive and min(1.6,max(0,q.range-8.4)) or air and .58 or .92
    local shift=(drive or steer~=0) and travelled<distance and q.range>=4.1
        and abs(q.rel)<72 and can_step(o,t,q,yaw,.82)
    if not shift and abs(q.yaw)<8 and abs(q.rel)<=25 then return end
    if (a.adjust or 0)>t then return nil,"finish the current wing alignment" end
    a.adjust=t+.068
    q.choice,q.adjust,q.travel=shift and "step" or "face",reason,travelled
    q.step_yaw=shift and yaw or nil
    if shift then
        return c:emit(t,.072,"approach","take a short step onto the wing line",
            {move_yaw=yaw,face_step=true,steer_degrees=turn,duration=clamp(room,.082,.145),
                stick=drive and 1 or .91,wing_step=true})
    end
    return c:emit(t,.06,"turn","face the incoming wing without retreating",
        {degrees=turn,track_blade=true,blade_yaw=turn,maintain_focus=true,wing_step=true})
end
-- Across the recorded 1/28 -> 1/29 takeoffs, 52 of 60 were followed
-- by a horizontal pass. The turning 101/102 instead led to migration.
-- This prior may preserve a drawn weapon or prepare RT. It never
-- supplies the direction, timing or permission for an offset.
local function prepare_pass(o,t,m)
    local b,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    if not f or not i then return end
    if m=="cTakeOffDash" and b==1 and (i==28 or i==29) and f<=42 then
        return "takeoff",i==29 and f>16
    end
    -- In d1bf55 L4647 the hunter was running forward with the blade
    -- away when 51/11 preceded a second low pass. 62/7 also led to
    -- small projectiles. RT here only prepares a block. It never
    -- selects Y+B until a new observed 217/218 and an eligible pose.
    if m~="cToBladeGlideFromGlideEnd" or b~=50 or i<159 or i>162 or f>70 then return end
    local a,j=o.rey_ai,o.enemy_intent
    local k=a and a.main
    if not k or not j or not a.at or t<a.at or t-a.at>.17 or not j.sample_at or t<j.sample_at or t-j.sample_at>.11
        or k.runtime~=342003122 or a.state~=2 or a.table_id~=1 or a.interrupt~=-1
        or (a.next_interrupt or -1)~=-1 or a.update or a.attack_stay or a.move~=o.action_name
        or a.arg_category~=0 or a.arg_index~=131 or j.current_index~=a.arg_index or j.current_category~=0
        or not (k.index==51 and k.row==11 or k.index==62 and k.row==7)
        or not o.rey_attention or o.rey_attention.source~="module_and_command"
        or o.rey_attention.player~=true then return end
    return "repeat_pass",f>33
end

function W.ready(c,o,t,m,h)
    local kind,late=prepare_pass(o,t,m)
    if not kind or not actor(c,o)
        or o.distance<7.5 or o.distance>29 or not o.move_action_enabled or not h
        or o.guard_active or o.slinger_aim_active or ItemBusy(o) or c.offset_cast or c.charge_until
        or c.block_carry or c.tackle_setup or c.rescue or t<(c.guard_until or 0)
        or o.ground_events or o.storm or o.ground_escape or o.beam_risk or o.rail_escape or o.rey_spark_frame
        or o.body_attack_read_error or o.ground_sensor_error or o.gs_sensor_error or pending(o)
        or o.hit_forecast and (o.hit_forecast.eta or o.hit_forecast.entry) or (o.body_attack_shapes or 0)>0
        or (o.health_ratio or 0)<.58 or (o.stamina_ratio or 0)<.36 or (o.aim_decision or {}).ready
        or (o.head_age or 1)>.18 or (o.targeting_player~=true and Attention.player(o)~=true) then return end
    local simple=steps[h] and o.drawn and o.gs_flags and not o.gs_flags.guard_locked
    if not simple and not (o.drawn==false and running[h] and not o.aim_active) then return end
    local s=c.wing_ready
    if not s or s.uid~=o.target_unique_index or s.actor~=o.target_object_address
        or s.serial~=o.rey_tempo.serial or t<s.at or t-s.at>1.65 then
        s={at=t,actor=o.target_object_address,uid=o.target_unique_index,serial=o.rey_tempo.serial}
        c.wing_ready=s
    end
    if s.draw and t-s.draw<.23 then return nil,"await takeoff guard draw" end
    if s.next and t<s.next then return nil,"hold takeoff alignment" end
    local d,dy=geometry(o,1)
    if not d or d<6.2 or d>27 or abs(dy)>15 or not simple and d>22 and o.motion_id==28 then return end
    local yaw=o.bearing_deg
    local repeated=kind=="repeat_pass"
    if not simple and not s.draw and not late and d<(repeated and 25.5 or 22)
        and abs(yaw)<40 and abs(o.facing_bearing_deg)<48 and t>=(c.next_evade or 0)
        and (o.health_ratio or 0)>=(repeated and .60 or .65) then
        s.draw=t
        o.wing_prep={mode="draw",range=d,source=kind}
        return c:emit(t,.1,"guard",repeated and "prepare blade for possible repeated pass"
            or "prepare drawn guard during takeoff",{duration=.095,wing_draw=true})
    end
    s.next=t+.083
    o.wing_prep={mode=simple and "face" or "close",range=d,source=kind}
    if simple and d<10.5 then
        return c:emit(t,.075,"turn","retain blade facing during takeoff",
            {degrees=clamp(yaw*.78,-25,25),track_blade=true,blade_yaw=clamp(yaw*.78,-25,25),
             wing_step=true,maintain_focus=true})
    end
    return c:emit(t,.078,"approach","align on the takeoff line",
        {move_yaw=yaw,duration=.14,steer_degrees=clamp(yaw*.72,-19,19),
            face_step=not not simple,wing_step=true,sprint=not simple and d>17})
end

-- In 5732fa the head thrust was perfectly blocked at the transition
-- to the first wing. Clip 129 permits an offset at f10 -> f32, but
-- 338 needs 72 more frames before 476 can swing. Never use 474's clock.
local function guard_link(c,o,t,m,h)
    local p=c.jab_sweep
    if not p or h~="cGuardReaction_Tech" or o.hunter_motion_bank_id~=20 or o.hunter_motion_id~=129
        or not o.drawn or not o.guard_active or not o.just_guard_action or not o.gs_flags
        or o.gs_flags.guard_locked or not o.hunter_action_frame or o.hunter_action_frame<10
        or o.hunter_action_frame>26 or not o.rey_tempo or o.rey_tempo.previous~="cStungun"
        or o.rey_tempo.serial~=p.serial or p.uid~=o.target_unique_index or p.owner~=o.target_object_address
        or m~=p.move or t<p.at or t-p.at>.46 or not ground[m] or ground[m][4]~="sweep"
        or o.motion_bank_id~=50 or o.motion_id~=ground[m][1] or o.action_frame>25 or o.ground_events
        or o.beam_events or not o.rey_attention or o.rey_attention.player~=true
        or (o.health_ratio or 0)<.72 or (o.stamina_ratio or 0)<.51 then return end
    local bit=Plan.measured(o,"offset")
    if bit and bit.index==56 and (bit.open or bit.pre) then return (32-o.hunter_action_frame)/60 end
end
function W.route(c,o,t,m,h,delay)
    local tech=guard_link(c,o,t,m,h)
    if not W.owns(c,o,m) or not h or short(o)~=h or c.offset_cast or c.tackle_setup or c.charge_until
        or c.block_carry or (c.move_started and c.offset_tried_at==c.move_started)
        or (o.health_ratio or 0)<.51 or (o.stamina_ratio or 0)<.31 or o.drawn~=false and not o.gs_flags
        or o.guard_active and not tech or o.gs_sensor_error or o.body_attack_read_error or o.ground_sensor_error
        or o.rail_sensor_error
        or o.ground_escape or o.rail_escape or o.storm or o.rey_spark_frame or o.beam_risk
        or ItemBusy(o) or o.slinger_aim_active or (o.body_attack_shapes or 0)>0
        or o.hit_forecast and (o.hit_forecast.eta or o.hit_forecast.entry)
        or pending(o) or not tech and (c.guard_until or 0)>t then return end
    local q=W.read(o,m)
    if not q or q.left<.96 or q.left>2.85 then return end
    o.wing_plan=q
    local inside=permitted(o,q)
    if tech and (not inside or abs(q.yaw)>35 or abs(q.rel)>46 or q.range>10.4
        or q.left<tech+1.615 or q.left>2.12) then q.block="post_guard_timing";return end
    local outer=not inside and q.theta and o.motion_bank_id==50 and q.left>=1.69 and
        Attention.player(o)==true and abs(q.yaw)<70 and abs(q.theta)<72 and abs(q.dy)<3.45 and
        (q.set==2 and q.range>=12.9 and q.range<16.4 or q.mode=="jump" and q.range>16.5 and q.range<20)
    if not inside and not outer then q.block="outside_lane";return end
    if not pulse_clear(o,t) or not Ground.commit(o,t,"cut",.12) then q.block="residual";return end
    local a=plan(c,o,t,m,q)
    if a.armed then q.block="already_sent";return end
    local aerial=q.mode=="jump" or q.mode=="dash" or q.mode=="glide"
    if aerial and ((o.health_ratio or 0)<.60 or (o.stamina_ratio or 0)<.38) then q.block="reserve";return end
    if outer then
        if o.drawn then
            local step,note=align(c,o,t,h,q,a,"outer_lane")
            if note then return step,note end
        elseif o.drawn==false and running[h] and o.move_action_enabled and not o.aim_active
            and not o.ground_events and t-a.at<.47 and not a.draw then
            if (a.adjust or 0)>t then return nil,"observe radial approach" end
            a.adjust,q.choice,q.adjust=t+.081,"step","outer_lane"
            return c:emit(t,.08,"approach","cross into wing reach before deciding",
                {duration=.14,move_yaw=o.bearing_deg,steer_degrees=clamp(q.yaw*.74,-18,18),
                    sprint=true,wing_step=true})
        end
        q.block="outside_lane"
        return
    end
    -- A stationary draw via RT has a short recovery. No offset until
    -- the game confirms both the draw and a valid new input window.
    if o.drawn==false then
        -- The weapon controller exposes no GS flags while sheathed.
        -- Only free on-foot motion can start the short RT draw.
        if a.draw and t-a.draw<.26 then return nil,"wait for wing guard draw" end
        if a.draw or not running[h] or not o.move_action_enabled or o.aim_active or q.left<1.94
            or q.mode=="glide" or q.mode=="dash"
            or q.range>(aerial and 14 or 11.85) or abs(q.rel)>37 or abs(q.yaw)>42
            or Attention.player(o)~=true or (o.health_ratio or 0)<.64 or o.ground_events
            or c.last_input=="attack" and t-(c.last_input_at or 0)<.36 then
            q.block="sheathed";return
        end
        a.draw=t
        q.choice="draw"
        return c:emit(t,.10,"guard","draw before the measured wing approach",{duration=.091,wing_draw=true})
    end
    if o.drawn~=true or not o.gs_flags then q.block="no_draw_state";return end
    local buffer,kind=lag(o,h,delay)
    if tech then buffer,kind=tech,"guard_338" end
    local linked=kind=="direct" and h=="cAttackToWalk" and o.hunter_motion_id==341
    local offaxis=abs(q.yaw)>43 or abs(q.rel)>(linked and 53 or 47)
    local spare=q.left-(buffer or 0)
    local early=spare>(linked and 1.94 or q.mode=="jump" and 1.84 or aerial and 1.69 or 1.78)
    local settle=not linked and o.motion_bank_id==50 and o.action_frame<16 and spare>1.58 and steps[h]
        and q.mode~="glide" and (abs(q.yaw)>10 or q.range>5.1)
    -- Already on the near wing's line: spend the lead on the blade.
    -- Far, crossed, airborne and post-guard entries keep their own clocks.
    local lead=q.mode=="glide" and .47 or q.mode=="return" and .537 or aerial and .57 or .585
    -- Rolling toward the first sweep reduces the available charge.
    -- Advance release within the live 474 floor instead of finishing
    -- the arc at the moment the leading edge touches the hunter.
    if q.mode=="sweep" and buffer and Plan.roll(h,o.hunter_motion_id) and q.range<7.5
        and o.quest_asset_id=="650002" and q.rate>=65 then
        lead=math.min(.655,math.max(lead,q.left-math.max(Offset.charge_floor(o,buffer),buffer+.64)))
    end
    local direct=not aerial and not tech and buffer and not offaxis and not o.ground_events
        and q.range<=8 and abs(q.yaw)<=26 and abs(q.rel)<=30 and abs(q.dy)<2
        and Attention.player(o)==true and Offset.charge_window(q.left,buffer,lead,o)
    if direct then early,settle=false,false end
    if early or offaxis or settle then
        local step,note=align(c,o,t,h,q,a,offaxis and "off_axis" or "lead_time")
        if note then return step,note end
        if (early or settle) and not offaxis and buffer and steps[h] and t-a.at<.57 and q.range>=4.8 then
            q.choice="wait"
            return nil,"reserve rising slash for wing contact"
        end
    end
    if not buffer or offaxis then q.block=offaxis and "facing" or "cancel";return end
    -- A normal 474 can release once frame 30 has passed. Commit at
    -- 476 f25..40 with room for the transition and input delivery.
    local hold=direct or q.left-lead
    local minimum=kind=="direct" and .61 or .64
    if q.mode=="sweep" and o.quest_asset_id=="650002" and Plan.roll(h,o.hunter_motion_id)
        and q.range<=8 and q.rate and q.phase and not tech then
        -- The near edge can arrive at f60 while the wing centre is
        -- still approaching. Don't spend an available guard on a 474
        -- which cannot reach the active rising slash by that edge.
        local first=q.left-math.max(0,q.phase-60)/q.rate
        local latest=first-.34
        local floor=math.max(Offset.charge_floor(o,buffer),buffer+minimum)
        if latest<floor then q.block,q.first="early_sweep",first;return end
        hold=math.min(hold,latest)
    end
    if not tech and hold<Offset.charge_floor(o,buffer) then q.block="charge_level";return end
    if not direct and (hold-buffer<minimum or hold-buffer>1.49 or hold>1.60) then q.block="timing";return end
    if q.mode=="return" and (o.rey_chain and o.rey_chain.kind=="burst"
        or o.ground_events and not can_step(o,t,q,q.yaw,1.7))
        then q.block="first_discharge";return end
    if c.last_input=="attack" and t-(c.last_input_at or 0)<.18 then q.block="prior_button";return end
    a.armed=true
    if tech then c.guard_until,c.jab_sweep=nil,nil end
    c.offset_tried_at=c.move_started
    local cast={uid=a.uid,owner=a.actor,move=m,follow=q.follow,serial=a.serial,started=t,
        wing=q.mode,side=q.side,set=q.set,ack=t+buffer+.39,release=t+hold,finish=t+hold+1.015,
        aim=angle(q.cam+q.yaw),phase=q.phase,expected=t+q.left}
    c.offset_cast=cast
    Offset.begin(c,o,t,m,hold,q.set,q.left*60)
    c.offset_probe.wing=q.mode
    q.choice,q.hold,q.buffer,q.route="offset",hold,buffer,kind
    if direct then q.on_line=true end
    local tracking=clamp(q.yaw*.8,-32,32)
    o.duel={choice="wing_offset",set=q.set,hold=hold,part=q.mode,side=q.side}
    return c:emit(t,.082,"offset","intercept the measured wing with rising slash",
        {duration=hold,track_blade=true,blade_yaw=tracking,wing_offset=true})
end

-- d1bf55 L6802..6809. The retreating monster was 35 m away
-- with one frame of 215 left. Sprinting began a 51f sheathe and
-- spent the roll before the return. Preserve movement *toward*
-- the selected pass, then hand control back to the live hit reader.
function W.return_line(c,o,t,h,m)
    if not actor(c,o) or o.distance<24 or o.distance>41.5 or not o.drawn
        or not o.move_action_enabled or not steps[h] or not o.gs_flags or o.gs_flags.guard_locked
        or o.gs_sensor_error or o.guard_active or o.body_attack_read_error or o.ground_sensor_error
        or ItemBusy(o) or o.ground_events or o.storm or o.ground_escape or o.beam_risk or o.rail_escape
        or c.charge_until or c.block_carry or c.offset_cast or c.tackle_setup or (c.guard_until or 0)>t
        or (o.body_attack_shapes or 0)>0 or (o.stamina_ratio or 0)<.22
        or not o.action_frame or (o.head_age or 1)>.18 or o.targeting_player~=true
        or abs(o.bearing_deg)>60 or not o.head_axis_offset or o.head_axis_offset>11.5 then return end
    local i,b,f=o.motion_id,o.motion_bank_id,o.action_frame
    local jump=m=="cBladeGlideFromGroundToGround" and b==50 and (i==214 or i==215)
    local pass=m=="cToBladeGlideFromGroundToGroundAttack" and b==2 and (i==166 or i==167) and f<15
    if not jump and not pass then return end
    local cmd=o.enemy_intent
    if cmd and cmd.next_name and not (jump and cmd.next_name:match("cToBladeGlideFromGroundToGroundAttack$"))
        then return end
    if o.rey_attention and o.rey_attention.player==false then return end
    if (c.return_pivot or 0)>t then return nil,"hold drawn stance for returning glide" end
    c.return_pivot=t+.061
    local yaw=o.bearing_deg
    o.wing_prep={mode="glide_face",range=o.distance,yaw=yaw,from=o.facing_bearing_deg}
    return c:emit(t,.066,"approach","keep blade facing returning glide",
        {move_yaw=yaw,duration=.132,steer_degrees=clamp(yaw*.65,-16,16),
            exit_focus=o.focus_active and abs(o.facing_bearing_deg)>40,wing_step=true})
end

-- During charge, continue following the incoming side rather than
-- switching to an unrelated wound or the passing tail. In the last
-- part of a glide the head passes behind us: keep the approach heading.
function W.guide(c,o,t,i,reason)
    if i and (i.wing_offset or i.wing_step or i.wing_draw) then return true,i,reason end
    local a=c.offset_cast
    if not a or not a.wing or not actor(c,o) or a.uid~=o.target_unique_index or a.owner~=o.target_object_address
        or t<a.started or t>=a.finish then return false end
    if i then return false end
    local h=c.hunter_move
    if o.guard_active or not o.drawn or o.storm or o.ground_escape or o.rail_escape or o.beam_risk
        or h~="cIdleToParryCharge" and h~="cParryCharge" and h~="cParrySlash" then return true,nil,reason end
    if t<(a.turn_after or 0) then return true,nil,reason end
    local d,_,_,cam=geometry(o,a.side)
    if not d then return true,nil,reason end
    local remain=a.expected-t
    local swing=a.set==2
    local off=swing and a.side*clamp(33-1.92*d,8,24) or -a.side*(a.wing=="jump" and 9 or 15)
    local goal=angle(cam+o.bearing_deg+off)
    local change=angle(goal-a.aim)
    if remain>(swing and .10 or .21) and d>(swing and 2.5 or 5.6) and abs(change)<76 then
        a.aim=angle(a.aim+clamp(change*.52,-11,11))
    end
    local yaw=angle(a.aim-cam)
    if abs(yaw)>88 or remain<-.12 then return true,nil,reason end
    if o.focus_active and abs(yaw)<3 and t<(a.keep or 0) then return true,nil,reason end
    a.turn_after,a.keep=t+.072,t+.20
    o.blade_track={part="incoming_wing",side=a.side,yaw=yaw,distance=d,active=o.focus_active,anchor=true}
    return true,{action="blade_aim",track_blade=true,blade_yaw=clamp(yaw*.76,-32,32)},
        "track the inbound blade through the offset"
end

-- If the tree ran ahead of its original clock, do not hang on to Y+B
-- with a live incoming wing. No re-grip or extra Y+B press is allowed.
function W.tighten(c,o,t,h,m,cast)
    if o.charge_type==5 and o.charge_level==0 then return end
    if not cast.wing or cast.set~=2 or not actor(c,o) or cast.move~=m or not ground[m]
        or o.motion_bank_id~=2 or o.motion_id~=ground[m][2] or not o.action_frame
        or h~="cParryCharge" or o.hunter_motion_bank_id~=20 or o.hunter_motion_id~=474
        or not o.hunter_action_frame or o.hunter_action_frame<30 or o.hunter_action_frame>84
        or o.body_attack_set~=2 or not o.body_attack_at or t<o.body_attack_at or t-o.body_attack_at>.075
        or (o.body_attack_shapes or 0)<1 or o.body_attack_read_error or not o.body_attack_distance
        or o.body_attack_distance>7 or cast.release-t<.048 or cast.release-t>.23 or o.storm
        or cast.uid~=o.target_unique_index or cast.owner~=o.target_object_address or pending(o) then return end
    local left=(cast.phase-o.action_frame)/clamp(o.rey_tempo.rate or 63,56,75)
    local q=o.hit_forecast
    local approaching=q and q.uid==cast.uid and q.source=="active" and q.at==o.body_attack_at
        and (q.gap or 99)<6 and (q.closing_speed or 0)>5
    if not approaching or left>.477 then return end
    local elapsed=t-cast.started
    o.offset_timing={reason="sweep_closing",lead=left,rate=o.rey_tempo.rate,
        earlier=cast.release-t,old_hold=cast.release-cast.started,hold=elapsed}
    cast.release,cast.finish=t,t+1.02
    if c.offset_probe then c.offset_probe.actual_hold=elapsed end
    return c:emit(t,.05,"release","release into measured closing wing")
end
return W
