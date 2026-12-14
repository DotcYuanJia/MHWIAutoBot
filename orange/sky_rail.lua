-- Arch-tempered Rey Dau, 600100. The airborne cannon has a retreat,
-- a tracking shot, a recoil and a landing. Its landing point is NOT
-- the foot of the ray. Never aim at an airborne head using 3D range.
local A={}
local Geo=require("orange.hit_geometry")
local Beam=require("orange.beam_geometry")
local Field=require("orange.discharge")
local Life=require("orange.action_lifecycle")
local GS=require("orange.gs_planner")
local Finish=require("orange.finishers")
local Terrain=require("orange.field_route")
local abs,min,max,sqrt=math.abs,math.min,math.max,math.sqrt
local function angle(v)return (v+180)%360-180 end
local function clamp(x,a,b)return max(a,min(b,x))end
local function length(x,z)return sqrt(x*x+z*z)end
local free={cIdle=true,cIdleTurn=true,cMove=true,cMoveStop=true,cAimIdle=true,cAimWalk=true,
    cDash=true,cDashStop=true,cDashTurn=true,cRun=true,cRunStop=true,cRunTurn=true,
    cWpMoveOff=true,cWalk=true,cWalkStop=true,cDodgeToDash=true,cDodgeToRun=true,
    cAttackToWalk=true,cAttackToWalkLater=true,cGuardEnd=true}
local function pilot(c,o,riding)
    return c.config and c.config.input_backend=="gamepad" and o.quest_id==450
        and o.target_id==23 and o.target_legendary==2 and o.target_profile=="rey_dau"
        and o.weapon_type==0 and o.target_found and o.target_unique_index and o.target_object_address
        and o.in_combat and o.mounted==(riding==true) and o.target_hp and o.target_hp>0 and (o.health_ratio or 0)>.33
        and not (o.loading or o.ending or o.result or o.failed or o.prone or o.damage_action
            or o.wakeup or o.sleep_active or o.sleep_self or o.guard_sensor_error or o.gs_sensor_error)
end
local function phase(o,m)
    local f,i,b=o.action_frame,o.motion_id,o.motion_bank_id
    if not i or not f or f<0 then return end
    if m=="cRailgunFly" and o.target_airborne==true then
        if b==50 and (i==167 or i==168) and f<=33 then return "rise",180-f end
        if b==2 and (i==54 or i==55) and f<=43 then return "pivot",148-f end
    end
    if m~="cToRailgunFly" then return end
    if b==50 and i>=169 and i<=172 and f<=178 and o.target_airborne==true then
        return f<137 and "shot" or "recoil",107-f
    end
    if b==2 and i==60 and f<=40 then return "descent" end
    if b==2 and (i==64 or i==65) and f<=327 then return "land" end
end

-- The short-range burst leads into 365/366 and then the aerial shot.
-- A large guard reaction occupied the first .8 s of the retreat. Against
-- a fresh stationary warning and a free sword, move RT nearer to contact.
-- Keep the original hold length. The next hit can still be a normal block.
function A.wait_guard(c,o,h,m,delay)
    local e=o.rail_escape
    if m~="cRailgunShortRange" or not pilot(c,o) or o.motion_bank_id~=2
        or not (o.motion_id==363 or o.motion_id==364) or not o.action_frame
        or not o.drawn or o.guard_active or not free[h] or not delay or delay>.094
        or (o.stamina_ratio or 0)<.61 or (o.health_ratio or 0)<.45
        or not e or e.source~="warning" or not e.lead or not e.ground_gap or e.ground_gap>6.65
        or not o.rail_point_age or o.rail_point_age<0 or o.rail_point_age>.66
        or o.ground_events or o.ground_escape or o.storm or o.body_attack_read_error
        or (o.body_attack_shapes or 0)>0 or o.ground_sensor_error or o.item_pending
        or c.charge_until or c.tackle_setup or c.offset_cast or c.block_carry
        or o.gs_flags and o.gs_flags.guard_locked then return end
    if not (o.move_action_enabled or h=="cAttackToWalk" or h=="cAttackToWalkLater") then return end
    if o.action_frame<40 or o.action_frame>60 or abs(o.action_frame+e.lead-71)>1.1 then return end
    local ready=delay*60+13
    e.guard_at=71-ready
    return e.lead>ready and e.lead<=31
end

-- A short-range burst can begin while the previous tap is still in
-- 20/321. Its nominal end is 41, but the strong tackle bit remained
-- open at 49.9 and closed as the hunter entered 237 in 9b535f.
function A.leave_charge(c,o,h,m)
    if not pilot(c,o) or h~="cStrongCharge" or m~="cRailgunShortRange"
        or not o.drawn or o.guard_active or o.hunter_motion_bank_id~=20 or o.hunter_motion_id~=321
        or not o.hunter_action_frame or o.hunter_action_frame<42 or o.hunter_action_frame>53
        or o.motion_bank_id~=50 or not (o.motion_id==355 or o.motion_id==356)
        or not o.action_frame or o.action_frame<0 or o.action_frame>11
        or o.storm or o.ground_escape or o.ground_events or o.beam_events or o.body_attack_read_error
        or (o.body_attack_shapes or 0)>0 or c.offset_cast or c.tackle_setup
        or (o.stamina or 0)<55 or (o.stamina_ratio or 0)<.50 then return end
    local bit=GS.measured(o,"strong_tackle")
    if bit and bit.index==29 and bit.open and bit.pre then return 6 end
end
local function yaw(o,dx,dz)
    local p,t=o.player_position,o.target_position
    return angle(o.bearing_deg+math.deg(math.atan(dz,dx)-math.atan(t.z-p.z,t.x-p.x)))
end

-- Position in the horizontal body-to-head basis. A high head creates an
-- illusory extra several metres of distance if we use obs.distance here.
function A.observe(c,o,t,m)
    o.air_rail=nil
    local stage,left=phase(o,m)
    local ride=o.mounted==true and c.hunter_move and c.hunter_move:match("^cPorterRide")~=nil
    local p,r,h=o.player_position,o.target_position,o.head_position
    if not stage or not pilot(c,o,ride) or not o.bearing_deg or not o.facing_bearing_deg
        or not Geo.valid(p) or not Geo.valid(r) or not Geo.valid(h)
        or not o.head_age or o.head_age<0 or o.head_age>.185 then c.sky=nil;return end
    local x,z=p.x-r.x,p.z-r.z
    local dx,dz=h.x-r.x,h.z-r.z
    local l,d=length(dx,dz),length(x,z)
    if d<.10 or d>47 or l<.85 or l>10 then c.sky=nil;return end
    local u,v=dx/l,dz/l
    local side,along=-x*v+z*u,x*u+z*v
    local q=c.sky
    if not q or t<q.last or t-q.last>.34 or q.uid~=o.target_unique_index or q.owner~=o.target_object_address
        or q.clip==o.motion_id and q.frame>o.action_frame+8 or stage=="rise" and q.stage~="rise" then
        q={uid=o.target_unique_index,owner=o.target_object_address}
        c.sky=q
    end
    if stage=="shot" and o.action_frame>=24 and not q.flank then
        q.flank=abs(side)>.8 and (side>0 and 1 or -1) or (c.side=="left" and -1 or 1)
    end
    if q.lane and q.lane.at~=q.last then q.lane=nil end
    if q.shelter and q.shelter.at~=q.last then q.shelter=nil end
    q.last,q.stage,q.frame,q.clip=t,stage,o.action_frame,o.motion_id
    local a={stage=stage,left=left,range=d,along=along,side=side}
    o.air_rail=a
    -- Across four local runs the head at 2/64 f70 was typically 9.8 m
    -- ahead of the root at 50/169-172 f154. Predict in this frame only,
    -- updating on every observation. At landing blend out to the joint.
    local ahead,across
    if stage=="recoil" then
        ahead,across=clamp(9.15+(o.action_frame-139)*.035,9.1,9.70),-.40
    elseif stage=="descent" then
        ahead,across=clamp(9.0-o.action_frame*.111,6.9,8.9),-.34
    elseif stage=="land" then
        local k=clamp((64-o.action_frame)/58,0,1)
        ahead,across=l+min(2.85,k*(1.2+1.46*k)),-.63*k
    end
    if ahead then
        local fx,fz=u*ahead-v*across-x,v*ahead+u*across-z
        a.jaw,a.yaw=length(fx,fz),yaw(o,fx,fz)
        a.face=angle(o.facing_bearing_deg+a.yaw-o.bearing_deg)
        a.ahead=ahead
    end
    q.u,q.v=u,v
end
-- A warning can be 12 m away, often behind the runner. Compare the
-- whole horizontal corridor from the current pose to the intended jaw
-- position with each child until it expires. Both capsule endpoints are
-- checked. Ignoring height here overestimates danger on uneven ground.
function A.corridor(o,t,a)
    if not o.ground_events then return true end
    if not a.jaw or not a.yaw or o.ground_uid~=o.target_unique_index or o.ground_sensor_error then return false end
    local v=Field.pose(o,t)
    if not v then return false end
    local p,r=o.player_position,o.target_position
    local heading=math.atan(r.z-p.z,r.x-p.x)+math.rad(a.yaw-o.bearing_deg)
    local ux,uz=math.cos(heading),math.sin(heading)
    local low=100
    for _,e in ipairs(o.ground_events) do
        if not (e.at and e.x and e.z and e.radius and e.radius>=2 and e.radius<=3)
            or e.at-t>1.06 then return false end
        if e.at+.33>=t then
            local span=min(a.jaw+1.5,max(2.8,8.6*(e.at+.40-v.at)))
            for _,h in ipairs(v.hunter) do
                for j=1,4,3 do
                    local x,z=e.x-h[j],e.z-h[j+2]
                    local along=clamp(x*ux+z*uz,0,span)
                    low=min(low,length(x-along*ux,z-along*uz)-e.radius-h[7])
                end
            end
        end
    end
    a.ground_margin=low
    return low>1.34
end
local function protected(c,o,t)
    local hit=o.hit_forecast
    return o.storm or o.ground_escape or o.rail_escape or o.rey_spark_frame or o.ground_sensor_error
        or o.body_attack_read_error or (o.body_attack_shapes or 0)>0
        or hit and (hit.entry or hit.eta) or o.item_pending
        or c.offset_cast or c.tackle_setup or c.block_carry or (c.guard_until or 0)>t
        or o.enemy_intent and (o.enemy_intent.change_requested or o.enemy_intent.change_trigger
            or o.enemy_intent.next_name or o.enemy_intent.end_trigger)
end
local function mobile(o,h)
    return o.move_action_enabled==true and (free[h] or h=="cGuardReaction_TechMiddle"
        and o.hunter_motion_id==131 and (o.hunter_action_frame or 0)>=55)
        and (not o.guard_active or h=="cIdle" or h=="cGuardReaction_TechMiddle" or h=="cGuardEnd")
end
local function move(c,o,t,q,a,dir,look,style,run)
    a.choice,a.heading,a.control=style,dir,true
    if t<(q.again or 0) then return nil,"maintain airborne cannon approach" end
    q.again=t+.063
    local reason=style=="level" and "take recorded level approach before beam lock" or "cut toward airborne cannon landing"
    return c:emit(t,.06,"approach",reason,
        {move_yaw=dir,duration=.172,sprint=run,steer_degrees=clamp(look*.48,-19,19),air_rail=style})
end
local function turn(c,o,t,q,a,k,y)
    a.control,a.choice=true,k
    if t<(q.turn or 0) then return nil,"wait at cannon flank" end
    q.turn=t+.086
    if abs(y)<4 then
        if q.stopped then return nil,"hold at cannon flank" end
        q.stopped=true
        return c:emit(t,.05,"release","stop at cannon flank")
    end
    q.stopped=nil
    return c:emit(t,.061,"turn","turn toward predicted cannon landing",
        {degrees=clamp(y*.8,-40,40),exit_focus=true})
end
-- Reproject both live hunter capsules over the braking distance. A
-- shooting target alone, stale warning or missing fan is insufficient.
function A.clearance(o,t,dx,dz)
    local pose=Field.pose(o,t)
    if not pose or not o.beam_events or o.beam_uid~=o.target_unique_index then return end
    local low,fire=99,false
    local measured,origin,unsettled,endpoint=false
    for _,e in ipairs(o.beam_events) do
        if not e.at or e.at>t or e.family~="fan" then return end
        local age=t-e.at
        if e.stage=="warning" and age<=.58 or e.stage=="fire" and age<=.46 or e.stage=="impact" and age<=.46 then
            local shapes,src=Beam.model(e,t)
            if e.stage=="impact" then
                -- In d1bf55 all the impact-spawn transforms still had the
                -- identity axes. Reuse the fan projected from the actual
                -- firing ray only when its endpoint matches this child.
                if e.unsettled then
                    if not Geo.valid(e.center) or unsettled then return end
                    unsettled=e.center
                    shapes={}
                elseif #shapes~=4 then return end
            elseif #shapes~=5 or not (src=="transformed" or src=="terrain")
                or not e.terrain_at or t<e.terrain_at or t-e.terrain_at>(e.stage=="fire" and age>=.32 and .155 or .115) then
                if e.stage~="warning" or o.action_frame<108 then return end
                shapes={}
            else
                measured=true
                if e.stage=="fire" then
                    fire=true
                    if e.live and e.live_at and t>=e.live_at and t-e.live_at<=.46 then
                        endpoint=e.live
                        if (e.live[4]-e.terrain.x)^2+(e.live[5]-e.terrain.y)^2+(e.live[6]-e.terrain.z)^2<.16 then
                            origin=e.terrain
                        end
                    end
                end
            end
            for _,s in ipairs(shapes) do
                for _,h in ipairs(pose.hunter) do
                    local v=pose.velocity or Geo.zero
                    local x,z=dx or clamp(v[1]*.21,-1.6,1.6),dz or clamp(v[3]*.21,-1.6,1.6)
                    local steps=max(2,math.ceil(length(x,z)))
                    for j=0,steps do
                        local gap=Geo.gap(h,s,x*j/steps,0,z*j/steps,0)
                        low=min(low,gap)
                    end
                end
            end
        end
    end
    if unsettled then
        if not endpoint or (unsettled.x-endpoint[4])^2+(unsettled.y-endpoint[5])^2+(unsettled.z-endpoint[6])^2>.16 then return end
        if origin and (unsettled.x-origin.x)^2+(unsettled.y-origin.y)^2+(unsettled.z-origin.z)^2<=.16 then
            low=low-.92
        else
            -- ca85c7 L4830: the physical ray ended exactly at the child
            -- while the terrain sample extended 1.66 m past it. Enclose
            -- all orientations of the fan, including the front crossbar.
            local x,y,z=unsettled.x,unsettled.y,unsettled.z
            local sphere={x,y,z,x,y,z,sqrt(11.5^2+4^2)+2}
            local v=pose.velocity or Geo.zero
            for _,h in ipairs(pose.hunter) do
                local extent=dx or clamp(v[1]*.21,-1.6,1.6)
                local side=dz or clamp(v[3]*.21,-1.6,1.6)
                local steps=max(1,math.ceil(length(extent,side)/.24))
                for k=0,steps do
                    local gap=Geo.gap(h,sphere,extent*k/steps,0,side*k/steps,0)
                    low=min(low,gap-.12)
                end
            end
        end
    end
    if measured then return low,fire end
end
-- The shot can be observed before the first collider update. This check
-- can preserve an existing stick or neutral report for one sample only.
local function first_tick(o,t,a,prior)
    if not prior or not prior.clear or t<=prior.at or t-prior.at>.092
        or not o.beam_events or a.left>0 or a.left< -4 or #o.beam_events~=2
        or o.beam_uid~=o.target_unique_index or not Field.pose(o,t)
        or o.targeting_player~=false or (o.enemy_target_age or 1)>.18 then return false end
    local w,e=o.beam_events[1],o.beam_events[2]
    return w.family=="fan" and w.stage=="warning" and w.at==prior.warn
        and e.family=="fan" and e.stage=="fire" and not e.terrain and not e.live
        and e.at and e.at<=t and t-e.at<.045 and Geo.valid(e.start) and Geo.valid(w.start)
        and (e.start.x-w.start.x)^2+(e.start.y-w.start.y)^2+(e.start.z-w.start.z)^2<1.56
end
-- 9b535f, L2378..2384: a ray aimed off the player missed by
-- over 5 m. The old roll increased range from 20 to 25 m. Keep
-- running only with two fresh checks of the entire approach corridor.
local function off_axis(c,o,t,q,a,h)
    if o.drawn~=false or (h~="cDash" and h~="cRun") or not o.beam_events
        or a.range<7 or a.range>32 or abs(a.side)<5.85 or a.along<3
        or o.targeting_player~=false or (o.enemy_target_age or 9)>.18 or o.head_age>.16 then
        q.lane=nil;return
    end
    local sign=a.side>0 and 1 or -1
    local across=sign*3.25-a.side
    local dx,dz=-a.along*q.u-across*q.v,-a.along*q.v+across*q.u
    local dist=length(dx,dz)
    local travel=min(dist,clamp((a.left/60+.42)*8.6,1.35,7.5))
    local gap,fire=A.clearance(o,t,dx*travel/dist,dz*travel/dist)
    local prior=q.lane
    -- One update (16 ms after spawn in 9b535f) may contain a fresh
    -- muzzle but no transformed ray. Do not start a new action on this
    -- read. Let the preceding short sprint finish, once, only with
    -- two clear projections, the same owner and an unchanged muzzle.
    if not gap and prior and prior.side==sign and abs(a.side)>=7 and first_tick(o,t,a,prior) then
        q.lane={at=t,side=sign}
        a.choice,a.control="wait_ray",true
        return nil,"keep existing run until the live fan arrives"
    end
    -- Spacing of the path samples is <=1 m. Subtract half a step
    -- to bound clearance between two samples.
    if not gap or gap-.50<(fire and 1.20 or 2.90) or a.left<0 and not fire then
        q.lane=nil;return
    end
    q.lane={at=t,side=sign,warn=o.beam_events[1].at}
    a.path_gap=gap-.5
    if not prior or prior.side~=sign or t<=prior.at or t-prior.at>.16 then return end
    q.lane.clear=a.path_gap>=4
    return move(c,o,t,q,a,yaw(o,dx,dz),o.bearing_deg,"pass",true)
end
local function approach(c,o,t,q,a,h)
    if not mobile(o,h) or c.charge_until or (o.stamina_ratio or 0)<.20 or c.evaded
        or o.slinger_aim_active or (o.health or 0)<42 then return end
    local d=a.range
    if a.stage=="shot" and a.left<=28 then
        local input,note=off_axis(c,o,t,q,a,h)
        if note then return input,note end
        -- Staying put only wins over the regular RT/roll policy with a
        -- measured clear lane behind the muzzle, not merely a short range.
        local late=q.proven and a.left< -5 and t-q.proven<=.37
        if not o.head_height then return end
        local flank=d<=6.6 and a.along<=4.65 and abs(a.side)>=3.25 and o.head_height>=3.7
        if not late and (d>7.0 or a.along>1.45 and not flank) then return end
        local slope=o.head_height<3.5
        if slope and (a.along> -1.4 or d>5.5 or o.head_height<1.5) then return end
        local gap,live=A.clearance(o,t)
        a.gap=gap
        local pad=slope and 2.9 or live and .98 or flank and 2.35 or 1.32
        -- f107 is an estimate, not the fire event. At 85fbaf L9770
        -- f107.6 still showed the same warning 5.6 m away. Preserve
        -- the stance across at most four frames if the same warning
        -- agrees on successive reads. Fresh fire always takes precedence.
        local prior=q.shelter
        q.shelter=nil
        local w=o.beam_events and o.beam_events[1]
        -- 5732fa L2512: stationary 1.9 m from the body. At f108.8
        -- the fire was 16 ms old, the actual impact had not spawned.
        local tucked=d<=4.1 and a.along<=.8 and not slope
        if not gap and tucked and first_tick(o,t,a,prior) then
            a.choice,a.control="wait_under",true
            return nil,"keep neutral until the first beam update"
        end
        local waiting=gap and gap>=(tucked and 3.10 or 3.50) and not live and w and w.stage=="warning"
            and #o.beam_events==1 and a.left>=-4 and (o.enemy_target_age or 1)<=.18
            and o.targeting_player==false
        local stable=waiting and prior and prior.warn==w.at and t>prior.at and t-prior.at<=.105
        if gap and gap>pad and (a.left>=0 or live or stable) then
            if live then q.proven=t elseif waiting then q.shelter={at=t,warn=w.at,clear=stable==true} end
        else return end
        return turn(c,o,t,q,a,"under",o.head_bearing_deg or o.bearing_deg)
    end
    local u,v=q.u,q.v
    local dir=o.bearing_deg
    if a.stage=="shot" and o.action_frame>=20 then
        -- Runners cover about 7.6 m/s, a moving sheath covers only 5 m
        -- over the first 1.86 s. Cut off centre when we cannot get behind
        -- the muzzle. The ordinary guard/evade decision still owns release.
        local secs=max(0,a.left/63-.20)
        local slow=h=="cWpMoveOff" and max(0,110-(o.hunter_action_frame or 0))/60 or o.drawn and 1.86 or 0
        local reach=min(slow,secs)*2.7+max(0,secs-slow)*7.25
        local side=q.flank or (a.side>0 and 1 or -1)
        local lateral=side*(d<6 and 2.42 or clamp(2.8+(d-reach)*.24,2.8,5.8))
        local fore=d<6 and -.35 or .10
        local x,z=fore-a.along,lateral-a.side
        a.reach=reach
        if d<4.2 and a.along<.9 and abs(a.side)>1.18 then
            return turn(c,o,t,q,a,"stage",o.head_bearing_deg or dir)
        end
        dir=yaw(o,x*u-z*v,x*v+z*u)
        if d>6 then dir=angle(o.bearing_deg+clamp(angle(dir-o.bearing_deg),-40,40)) end
        -- A ledge can turn the intended last dodge into a jump. While
        -- outside attainable cover, spend the targeting phase on a known
        -- flatter approach. The live beam always takes back control.
        if d<=32 and d-reach>7 and a.along>7 and o.targeting_player==true
            and (o.enemy_target_age or 1)<=.18 and o.enemy_target_age>=0
            and not o.beam_events and not o.beam_risk and (o.drawn==false or h=="cWpMoveOff") then
            local heading,side=Terrain.approach_lane(o,dir,min(8,max(3.5,reach)),q.level_side)
            if heading then
                q.level_side=side
                return move(c,o,t,q,a,heading,o.bearing_deg,"level",true)
            end
        end
    elseif d<3.6 then return end
    -- A distant, already aimed flash is still worthwhile.
    if d>32 or not o.drawn and d>24 and a.stage~="shot" then return end
    q.stopped=nil
    return move(c,o,t,q,a,dir,o.bearing_deg,"in",d>4.6)
end

local function aim(c,o,t,q,a,choice)
    a.control,a.choice=true,choice
    if o.drawn and not o.slinger_aim_active and (t>=(q.look or 0))
        and (not o.focus_active or abs(a.yaw)>3 or t>=(q.renew or 0)) then
        q.look,q.renew=t+.073,t+.22
        return {action="blade_aim",track_blade=true,blade_yaw=clamp(a.yaw*.76,-42,42)},
            "track projected head through cannon recoil"
    end
    return nil,"keep current blade input through landing"
end
local function charge(c,o,t,q,a,h)
    if not (c.ordinary_charge and c.ordinary_charge.sky==q) then return end
    local lost=Life.charge_check(c,o,t,h)
    local ready=h=="cCharge" and (o.max_charge or (o.charge_level or 0)>=3)
    local late=a.stage=="land" and o.action_frame>=105
    local height=a.stage=="land" and o.action_frame>29 and o.head_height
    local bad=height and (height>3.65 or height< -1.6)
    if lost or t>=c.charge_until or ready or late or bad or a.jaw>8.25 then
        c.charge_until,c.charge_action=nil,nil
        a.control,a.choice,a.ready=true,lost and "cancel" or "release",ready or false
        return c:emit(t,.21,"release","release draw charge on cannon landing",
            {track_blade=o.drawn==true and not lost,blade_yaw=clamp(a.yaw*.78,-30,30)})
    end
    return aim(c,o,t,q,a,h=="cCharge" and "charge" or "draw")
end

-- After the live projectile and its child have expired, run to the
-- landing head, not to the recoiling root. Leave exposed-head execution
-- and the normal follow-up policy in control once the first hit goes out.
local function punish(c,o,t,q,a,h)
    if o.beam_events then
        for _,e in ipairs(o.beam_events) do
            if e.family~="fan" or e.stage~="warning" or not e.at or t-e.at<.84 then return end
        end
    end
    if c.charge_until then return charge(c,o,t,q,a,h) end
    -- 85fbaf: on foot by 57/22 f8, the old landing check waited to f159.
    -- Allow only movement here. No Y until the next free on-foot action.
    if h=="cPorterDismountLandMoving" and o.move_action_enabled and o.drawn==false
        and o.hunter_motion_bank_id==57 and o.hunter_motion_id==22 and (o.hunter_action_frame or 0)>=8
        and a.stage=="land" and o.action_frame<210 and a.jaw>6 and a.jaw<27
        and (o.stamina_ratio or 0)>.22 and not o.slinger_aim_active then
        return move(c,o,t,q,a,a.yaw,a.yaw,"land_run",true)
    end
    if q.attempt or Finish.in_range(o) or not mobile(o,h) or o.slinger_aim_active
        or a.stage=="land" and o.action_frame>76 then return end
    local d=a.jaw
    if (h=="cDodgeToDash" or h=="cDodgeToRun") and d<=6.85 then
        return turn(c,o,t,q,a,"exit_roll",a.yaw)
    end
    if d>6.85 then
        if d>34 or (o.stamina_ratio or 0)<.17 then return end
        return move(c,o,t,q,a,a.yaw,a.yaw,"close",d>7.25)
    end
    if d<1.70 or o.guard_active or t<(c.next_charge_allowed or 0)
        or (o.stamina_ratio or 0)<.23 or (o.health_ratio or 0)<.40
        or (o.drawn and h=="cWpMoveOff") or a.stage=="land" and o.action_frame>=24 then return end
    if abs(a.yaw)>36 or o.drawn and abs(a.face)>58 and not o.focus_active then
        if o.drawn and abs(a.yaw)<=36 then return aim(c,o,t,q,a,"align") end
        return turn(c,o,t,q,a,"face",a.yaw)
    end
    local rate=o.charge_time_rate or 1
    local budget=min(2.62,.24+2.3/max(1,rate))
    q.attempt=t
    a.control,a.choice=true,"precharge"
    c.charge_until,c.charge_action=t+budget,"cCharge"
    Life.charge_request(c,o,t)
    c.ordinary_charge.sky=q
    return c:emit(t,.10,"charge","draw toward predicted cannon landing",
        {duration=budget+.08,draw_yaw=a.yaw,air_rail="precharge",
        track_blade=o.drawn==true,blade_yaw=clamp(a.yaw*.7,-23,23)})
end
function A.drive(c,o,t,h)
    local a,q=o.air_rail,c.sky
    if not a or not q or not h or o.mounted or protected(c,o,t) or not A.corridor(o,t,a) then return end
    if a.jaw then return punish(c,o,t,q,a,h) end
    return approach(c,o,t,q,a,h)
end

-- Aim a healthy Seikret at the projected landing rather than circling
-- the airborne root. Leave the tracking and firing interval to Beam.ride.
function A.ride(c,o,t,sign)
    local a=o.air_rail
    if not a or not o.mounted or (o.health_ratio or 0)<.58 or o.ground_events or o.beam_events
        or protected(c,o,t) or o.sharpening or c.sharpening or c.sharpen_select
        or t<(c.next_mount or 0) or (o.body_attack_distance or 99)<7 or o.slinger_aim_active then return end
    local dir,err,far
    if a.jaw and (a.stage~="land" or o.action_frame<115) then
        if a.jaw<=10.5 and abs(o.player_position.y-o.target_position.y)<6 then
            a.choice,a.control="land_at_jaw",true
            return "dismount"
        end
        if a.jaw<8 or a.jaw>33 then return end
        dir,err,far=a.yaw,a.yaw,a.jaw>14
    elseif a.left and a.left>62 and a.range>10 and a.range<31 then
        dir,err,far=angle(o.bearing_deg+sign*27),o.bearing_deg,a.range>18
    else return end
    a.choice,a.heading,a.control="ride_in",dir,true
    return "strafe",{move_yaw=dir,steer_degrees=clamp(err*.48,-18,18),sprint=far,duration=.22}
end

-- Break near ties between the two safest stick directions by keeping
-- the component towards the monster. Never change an RT or roll direction.
function A.flank(c,o,t)
    local a,b=o.air_rail,o.beam_risk
    if not a or a.stage~="shot" or a.left<12 or a.left>28 or a.range>9.2 or a.range<4.3
        or o.ground_events or protected(c,o,t) or o.drawn~=false or c.evaded
        or (c.hunter_move~="cDash" and c.hunter_move~="cRun") or (o.stamina_ratio or 0)<.24
        or not b or b.family~="fan" or b.source~="terrain" or b.stage~="warning" or b.count~=5
        or not b.sector or not b.scores or (b.gap or 0)<.65 then return end
    local function toward(i)return math.cos(math.rad(i*45-o.bearing_deg))end
    local best=b.sector
    local score=b.scores[best+1]
    if not score or score<2.1 or toward(best)>.22 then return end
    local p,r=o.player_position,o.target_position
    local camera=math.atan(r.z-p.z,r.x-p.x)-math.rad(o.bearing_deg)
    for _,i in ipairs({(best+1)%8,(best+7)%8}) do
        if b.scores[i+1] and b.scores[i+1]>=score-.28 and toward(i)>.23 then
            local theta=camera+math.rad(45*i)
            local gap=A.clearance(o,t,3.1*math.cos(theta),3.1*math.sin(theta))
            if gap and gap>.62 then
                a.control,a.choice,a.gap,a.heading=true,"flank",gap,angle(i*45)
                return i
            end
        end
    end
end
return A
