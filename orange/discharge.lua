local Attention=require("orange.rey_target")
-- Tracked Rey ground current. The ready object is a warning, not a hit.
-- Durations are from rey_motion.json; radii from rey_shell_geometry.json.
local D={}
local Stow=require("orange.stow")
local Defense=require("orange.gs_defense")
local G=require("orange.hit_geometry")
D.types={
    [2925538390]={id=14,collision=-1,radius=2,delay=1,child=10},
    [611639840]={id=16,collision=-1,radius=3,delay=1,child=17},
    [2479762280]={id=29,collision=-1,radius=2,delay=1,child=28},
    [2989982054]={id=10,collision=6,radius=2,delay=0},
    [1029343015]={id=17,collision=12,radius=3,delay=0},
    [3854843489]={id=28,collision=15,radius=2,delay=0},
}
function D.add(w,s,p,now,source)
    if not p or not w.root or now>w.expires or (p.x-w.root.x)^2+(p.z-w.root.z)^2>(w.player and 75 or 48)^2
        or math.abs(p.y-w.root.y)>44 then return end
    local points=w.points
    for i=#points,1,-1 do
        local e=points[i]
        if e.at+.32<now then table.remove(points,i)
        elseif (e.x-p.x)^2+(e.z-p.z)^2<.5^2 and
            (math.abs(e.y-p.y)<.5 or e.child==s.id and math.abs(e.y-p.y)<=18) then
            if e.id==s.id and math.abs(e.at-now-s.delay)<.07 then
                if source=="sphere" then e.source,e.x,e.y,e.z=source,p.x,p.y,p.z end
                return "duplicate"
            end
            if e.child==s.id and math.abs(now-e.at)<.42 then
                w.child_match={from=e.id,to=s.id,delay=now-e.at,dy=p.y-e.y,
                    horizontal=math.sqrt((p.x-e.x)^2+(p.z-e.z)^2),source=e.source}
                table.remove(points,i)
            end
        end
    end
    if #points>=48 then table.remove(points,1) end
    points[#points+1]={id=s.id,child=s.child,radius=s.radius,x=p.x,y=p.y,z=p.z,at=now+s.delay,source=source,
        uncertain_y=s.delay>0 and source~="ground_hint" or nil}
    if s.delay>0 then w.last_ready=now end
    return "added"
end

-- Authoritative for the current pose only. When the upper/lower colliders
-- are disabled or missing we keep a separate proximity fallback.
function D.pose(o,now)
    local v=o.hurt_pose or o.hit_volumes
    if v and v.hunter_source=="live" and v.at and now>=v.at and now-v.at<=.08
        and v.hunter and #v.hunter==2 and v.hunter[1][8]==1 and v.hunter[2][8]==1 then return v end
end
local function sphere(e)
    -- 096685: equal X/Z, but up to 5.05 m vertical discrepancy.
    -- Bound uncertain height until a terrain hint or the child arrives.
    if e.uncertain_y then return {e.x,e.y-12,e.z,e.x,e.y+12,e.z,e.radius} end
    return {e.x,e.y,e.z,e.x,e.y,e.z,e.radius}
end
function D.gap(v,e,dt)
    local s=sphere(e)
    local u=v.velocity or G.zero
    local best=100
    for _,h in ipairs(v.hunter) do
        local gap=G.gap(h,s,u[1]*dt,u[2]*dt,u[3]*dt,0)
        best=math.min(best,gap)
    end
    return best
end
local function path_gap(v,e,path,a,b)
    if b<=a then return 100 end
    local q={gap=100,lower=100,quick=true}
    local s=sphere(e)
    for _,h in ipairs(v.hunter) do G.sweep(h,s,nil,nil,path,a,b,q) end
    return q.lower
end

-- Forward travel from animation entry, sampled every 0.20 s in the
-- recorded 727f67, eeec02, 95fea6 and 096685 clips. Retain a spatial
-- allowance for torso lean, hit-stop and lateral tracking.
local travel={
    pierce={0,.14,.51,.74,1.09,1.37,1.85},
    strong={0,0,.06,.55,1.14,1.29,1.71},
    cut={0,.13,.44,.65,.71,.81,.81},
}
function D.commit(o,now,kind,buffer)
    if not o.ground_events or o.ground_uid~=o.target_unique_index or o.ground_sensor_error
        or not Attention.assigned(o) or o.target_profile~="rey_dau" or not o.target_found
        or o.mounted or not o.facing_bearing_deg then return true end
    local p,t=o.player_position,o.target_position
    local pose=D.pose(o,now)
    local track=travel[kind]
    if not track or not pose or not p or not t then return true end
    local angle=math.atan(t.z-p.z,t.x-p.x)-math.rad(o.facing_bearing_deg)
    local fx,fz=math.cos(angle),math.sin(angle)
    local wait=math.min(.38,math.max(0,buffer or 0))+.04+now-pose.at
    local low,source,contact=100,nil,nil
    for _,field in ipairs(o.ground_events) do
        local at=field.at-pose.at
        if at<1.12 and at>-.28 and D.gap(pose,field,0)<3.4 then
            local a,b=math.max(0,at),at+.30
            for k=1,#track-1 do
                local start=wait+(k-1)*.2
                local left,right=math.max(a,start),math.min(b,start+.20)
                if left<right then
                    local speed=(track[k+1]-track[k])/.2
                    local origin=track[k]-speed*start
                    local path={fx*origin,0,fz*origin,fx*speed,0,fz*speed}
                    local g=path_gap(pose,field,path,left,right)
                    if g<low then low,source,contact=g,field.id,left end
                end
            end
        end
    end
    local pad=.35
    if source then
        o.strike_exposure={action=kind,id=source,margin=low,lead=contact,allow=low>pad}
    end
    return low>pad
end
local function timed_route(v,o,now,cam,prior,check_edge)
    local lag=.070+now-v.at
    local vel=v.velocity or G.zero
    local speed=Stow.walk_speed(o,.18,o.drawn and 1.85 or (o.stamina_ratio or 1)<.22 and 3.5 or 5.6)
    local before={0,0,0,vel[1],vel[2],vel[3]}
    local relevant={}
    local first,margin,moving,continued
    for _,e in ipairs(o.ground_events) do
        local start=e.at-v.at
        local a,b=math.max(0,start),math.min(1.10,start+.30)
        if b>a and e.at-now<=.92 then
            local g=D.gap(v,e,0)
            local drift=D.gap(v,e,math.min(a,.26))
            local pre=path_gap(v,e,before,a,math.min(lag,b))
            -- When a sphere is already live, a==0. Previously the
            -- drift test then inspected the present pose a second time.
            -- Check continued running until expiration or a short turn.
            local onward=100
            if o.target_id==23 and a<.24 and b>lag and g<4 and vel[1]^2+vel[3]^2>=2.25 then
                onward=path_gap(v,e,before,math.max(a,lag),math.min(.24,b))
            end
            relevant[#relevant+1]={e,math.max(a,lag),b,pre}
            local edge=check_edge and e.at-now<.36 and g<2.7
            if (edge or g<.35 or drift<.21 or pre<=.12 or onward<=.23) and (not first or e.at<first.at) then
                first,margin,moving=e,g,drift
                continued=onward<=.23 and onward or nil
            end
        end
    end
    if not first then return end
    local best,score,lower
    for i=0,7 do
        local yaw=cam+math.rad(45*i)
        local vx,vz=speed*math.cos(yaw),speed*math.sin(yaw)
        local path={(vel[1]-vx)*lag,vel[2]*lag,(vel[3]-vz)*lag,vx,0,vz}
        local gap,tail=100,100
        for _,row in ipairs(relevant) do
            local e,a,b,pre=table.unpack(row)
            gap=math.min(gap,pre,path_gap(v,e,path,a,b))
            if b>lag then
                local s=sphere(e)
                for _,h in ipairs(v.hunter) do
                    tail=math.min(tail,(G.gap(h,s,path[1]+vx*b,path[2],path[3]+vz*b,0)))
                end
            end
        end
        local value=math.min(2,gap)+.32*math.min(2,tail)+.12*math.cos(math.rad(i*45-o.bearing_deg))
        if prior and prior.uid==o.ground_uid and now>=prior.at and now-prior.at<.4 then
            value=value+.10*math.cos(yaw-prior.yaw)
        end
        if not score or value>score then best,score,lower=i,value,gap end
    end
    return {id=first.id,lead=first.at-now,margin=margin,drift=moving,at=first.at,sector=best,score=score,
        lower=lower,clear=lower>.22,source="volume",fields=#relevant,onward=continued}
end

-- The actor may be clear while a proposed roll lands in a pulse.
-- Compare its complete path with all eight walking arcs. This only
-- replaces a fallback roll after the physical part of the move passed.
local sectors={forward=0,forward_right=1,right=2,back_right=3,back=4,back_left=5,left=6,forward_left=7}

-- A returning blade can occupy a fresh activation of the same physical
-- request while its earlier discharge is still pending. Check the proposed
-- roll, including the delay before a guard reaction can actually roll.
local function pass_margin(o,v,cam,sector,lag)
    local yaw=cam+math.rad(sector*45)
    local dx,dz=5.1*math.cos(yaw),5.1*math.sin(yaw)
    local path={-dx*lag,0,-dz*lag,dx,0,dz}
    local low,still=100,100
    for _,e in ipairs(o.ground_events) do
        if not e.at or not e.radius or not e.x or not e.y or not e.z then return end
        local a=e.at-v.at
        if a<=1.12 and a+.30>0 then
            local gap=D.gap(v,e,0)
            still=math.min(still,gap)
            if a<=lag then low=math.min(low,gap) end
            low=math.min(low,path_gap(v,e,path,math.max(a,lag),math.min(a+.30,lag+.83)))
            if a+.30>lag+.83 then
                local rest={dx*.83,0,dz*.83,0,0,0}
                low=math.min(low,path_gap(v,e,rest,math.max(a,lag+.83),a+.30))
            end
        end
    end
    return low,still
end

function D.pass_exit(o,t,k)
    if not o.ground_events then return true end
    if o.ground_uid~=o.target_unique_index or not o.drawn then return false end
    local v=D.pose(o,t)
    if not v then return false end
    local p,r=o.player_position,o.target_position
    local cam=math.atan(r.z-p.z,r.x-p.x)-math.rad(o.bearing_deg)
    local margin=pass_margin(o,v,cam,k,t-v.at+.06)
    return margin and margin>.38
end

-- Metres after the A edge at 100 ms intervals, from drawn walking
-- starts in db1b97, 41c2f8 and bd8ffa. A voluntary inward roll travels
-- faster than the end-to-end average during its first 300 ms.
local roll_travel={0,.67,1.28,2.35,2.87,3.33,3.77,4.14,4.34,4.34}
function D.chase_exit(o,t,yaw,delay)
    if not o.ground_events then return yaw end
    local v=D.pose(o,t)
    if not v or o.ground_uid~=o.target_unique_index or #o.ground_events>14 then return end
    local p,r=o.player_position,o.target_position
    local cam=math.atan(r.z-p.z,r.x-p.x)-math.rad(o.bearing_deg)
    local lag=t-v.at+(delay or 0)
    local function clear(degrees)
        local theta=cam+math.rad(degrees)
        local dx,dz=math.cos(theta),math.sin(theta)
        for _,e in ipairs(o.ground_events) do
            if not e.at or not e.radius or not e.x or not e.y or not e.z then return false end
            local a=e.at-v.at
            if a+.32>0 and a<lag+1.1 and D.gap(v,e,0)<5.25 then
                if a<=lag and D.gap(v,e,0)<.4 then return false end
                for i=1,#roll_travel-1 do
                    local start=lag+(i-1)*.1
                    local lo,hi=math.max(a,start),math.min(a+.32,start+.1)
                    if hi>lo then
                        local speed=(roll_travel[i+1]-roll_travel[i])*10
                        local org=roll_travel[i]-speed*start
                        if path_gap(v,e,{dx*org,0,dz*org,dx*speed,0,dz*speed},lo,hi)<.50 then return false end
                    end
                end
                if a+.32>lag+.9 and path_gap(v,e,{dx*4.34,0,dz*4.34,0,0,0},
                    math.max(a,lag+.9),a+.32)<.5 then return false end
            end
        end
        return true
    end
    if clear(yaw) then return yaw end
    -- Still close on the same point from one side if there is room.
    local sign=yaw>0 and -1 or 1
    for _,a in ipairs({yaw+sign*39,yaw-sign*39}) do
        if math.abs(a)<95 and clear(a) then return a end
    end
end

-- On a second glide roll the moving wing can already be passing.
-- Use the measured current exit if it also increases wing clearance.
function D.glide_crossing(o,now,m,hit)
    local e=o.ground_escape
    local landing=(o.motion_id==151 or o.motion_id==152) and
        (m=="cToBladeGlideFromGroundToGroundAttack" or m=="cBladeGlideFromGlideToGround" or m=="cBladeGlideToGround")
    if not e or e.source~="volume" or not e.clear or (e.lower or 0)<(landing and .32 or .48)
        or not e.sector or (e.lead or 0)<.25 or e.lead>.88 or not o.exchange
        or o.ground_uid~=o.target_unique_index or not o.ground_events or not o.drawn
        or o.body_attack_read_error or o.ground_sensor_error or o.beam_risk or o.rail_escape
        or o.motion_bank_id~=2 or not (landing or m=="cBladeGlideFromGlide") or not o.facing_bearing_deg
        or not o.bearing_deg or not hit or hit.uid~=o.target_unique_index or hit.source~="active"
        or hit.request~=o.body_attack_set or hit.danger_set~=hit.request or hit.state~="uncertain"
        or hit.entry or hit.eta or hit.overlap or not hit.angle or not hit.at
        or now<hit.at or now-hit.at>.08 or (hit.stay or 0)<.38 then return end
    local away=math.cos(math.rad(e.sector*45-(o.bearing_deg-o.facing_bearing_deg+hit.angle)))
    if away>-.25 then return end
    -- 8fa389: physical blade had passed, the next pulse was 0.48 s
    -- away. Check a buffered roll at both the immediate and late start.
    if landing then
        if (hit.stay or 0)<.75 or (hit.lower or 0)<.65 or (hit.gap or 0)<1.5 then return end
        local h=(o.hunter_action_name or ""):match("([%w_]+)$")
        local w=h and Defense.window(h,o.hunter_motion_id,"dodge")
        local delay=w and math.max(0,w[2]-(o.hunter_action_frame or 0))/60 or 0
        local yaw=(e.sector*45+180)%360-180
        if D.chase_exit(o,now,yaw,0)==yaw and D.chase_exit(o,now,yaw,delay)==yaw then
            o.exchange.glide_exit={choice="land_cross",to=e.sector,delay=delay,still=hit.stay}
            return e.sector
        end
        return
    end
    local v=D.pose(o,now)
    if not v then return end
    local p,r=o.player_position,o.target_position
    local cam=math.atan(r.z-p.z,r.x-p.x)-math.rad(o.bearing_deg)
    local gap=pass_margin(o,v,cam,e.sector,now-v.at+.065)
    if gap and gap>.27 then
        o.exchange.glide_exit={choice="cross",to=e.sector,roll=gap,still=hit.stay}
        return e.sector
    end
end

function D.glide_roll(o,now,h,m,dir,hit)
    local id=o.motion_id
    if not o.ground_events or not o.drawn or o.mounted or o.motion_bank_id~=2
        or (id~=151 and id~=152) or (o.action_frame or 99)>55
        or not (m=="cToBladeGlideFromGroundToGroundAttack" or m=="cBladeGlideFromGlideToGround"
            or m=="cBladeGlideToGround") or not Attention.assigned(o) or not o.exchange
        or not hit or hit.source~="active" or hit.uid~=o.target_unique_index
        or not hit.at or now<hit.at or now-hit.at>.08 or o.body_attack_read_error
        or o.ground_sensor_error or o.ground_uid~=o.target_unique_index or o.storm or o.ground_escape
        or o.beam_risk or o.rail_escape or not o.bearing_deg or not o.target_position
        or not o.player_position or o.damage_action or o.prone or not sectors[dir] then return end
    local request=id==151 and 0 or 7
    if hit.request~=request or hit.danger_set~=request or o.body_attack_set~=request then return end
    local tech=h=="cGuardReaction_Tech" and o.hunter_motion_bank_id==20 and o.hunter_motion_id==129
        and o.just_guard_action and o.guard_active and o.hunter_action_frame
    local v=D.pose(o,now)
    if not v then return end
    local p,r=o.player_position,o.target_position
    local cam=math.atan(r.z-p.z,r.x-p.x)-math.rad(o.bearing_deg)
    local lag=now-v.at+.055+(tech and math.max(0,40-o.hunter_action_frame)/60 or 0)
    local sector=sectors[dir]
    local margin,still=pass_margin(o,v,cam,sector,lag)
    if not margin or margin>.14 then return end
    if tech and still>.55 and (o.stamina_ratio or 0)>.4 and math.abs(o.facing_bearing_deg or 0)>=115 then
        for _,e in ipairs(o.body_contacts or {}) do
            -- A live 129 can still be locked after the fixed contact
            -- timeout. Match its motion clock to the original contact
            -- until the roll exit opens, without borrowing another hit.
            local age=e.at and now-e.at
            local same=age and tech<=40 and math.abs(tech/60-age)<=.09
            if age and age>=0 and (age<=.40 or same) and e.request==request and e.resource==1
                and e.flags and e.flags.guard and e.flags.tech_window then
                o.exchange.glide_exit={choice="guard",roll=margin,still=still,guard_age=age}
                return "guard"
            end
        end
    end
    -- Without a confirmed guard keep the dodge. Only mirror a lateral
    -- roll when the physical entry is uncertain and the other direction
    -- gives at least as much separation from the observed attack.
    if (sector~=2 and sector~=6) or hit.state~="uncertain" or hit.entry or hit.eta or hit.overlap
        or not hit.angle or not o.facing_bearing_deg or (hit.gap or 0)<2.5
        or not o.move_action_enabled or not (h=="cMove" or h=="cAimWalk" or h=="cIdle") then return end
    local alt=(sector+4)%8
    local facing=o.bearing_deg-o.facing_bearing_deg+hit.angle
    if math.cos(math.rad(alt*45-facing))>math.cos(math.rad(sector*45-facing)) then return end
    local safe=pass_margin(o,v,cam,alt,lag)
    if not safe or safe<.45 then return end
    o.exchange.glide_exit={choice="roll",from=sector,to=alt,roll=margin,other=safe}
    return "roll",alt
end

-- A contact can finish while a *different* point discharge is warming
-- up. The danger test must include the time on the floor after a roll.
-- Only redirect a roll already chosen by the combat policy. A known
-- incoming body contact always keeps its original solution.
function D.delayed_roll(o,now,h,direction)
    local hit=o.hit_forecast
    local sector=sectors[direction]
    if not sector or not o.ground_events or o.ground_uid~=o.target_unique_index
        or not o.exchange or o.exchange.glide_exit or not Attention.assigned(o)
        or o.target_id~=23 or o.target_legendary~=2 or o.weapon_type~=0 or o.mounted~=false
        or o.prone or o.damage_action or o.ground_sensor_error or o.body_attack_read_error or o.gs_sensor_error
        or o.storm or o.ground_escape or o.beam_risk or o.rail_escape or o.rey_spark_frame
        or not o.player_position or not o.target_position or not o.bearing_deg or not o.facing_bearing_deg
        or not hit or hit.uid~=o.target_unique_index or hit.source~="active" or hit.state~="uncertain"
        or hit.request~=hit.danger_set or hit.request~=o.body_attack_set or (hit.gap or 0)<2.5
        or not hit.at or hit.at~=o.body_attack_at or now<hit.at or now-hit.at>.08
        or (o.body_attack_shapes or 0)<1 or hit.entry or hit.eta or hit.overlap or not hit.angle
        or o.hunter_motion_bank_id~=20 or not o.hunter_action_frame then return end
    local bits=o.gs_tracks
    local bit=bits and bits.slot==0 and (bits.dodge_bits or bits.dodge)
    local w=Defense.window(h,o.hunter_motion_id,"dodge")
    if not w or not bit or bit.source~="bits" or bit.index~=3 or not (bit.pre or bit.open)
        or o.hunter_action_frame<w[1] or o.hunter_action_frame>w[3] then return end
    local v=D.pose(o,now)
    if not v then return end
    local lock=Stow.lock(o,h)
    local wait=lock or math.max(0,w[2]-o.hunter_action_frame)/60
    if wait>.4 then return end
    local lag=now-v.at+math.max(.055,wait)
    local speed=(lock or not o.drawn) and 7.25 or 5.1
    local duration=math.min(.83,4.25/speed)
    local finish=lag+duration
    local fields={}
    for _,e in ipairs(o.ground_events) do
        if not e.at or not e.radius or not e.x or not e.y or not e.z then return end
        local a=e.at-v.at
        if a<=1.12 and a+.30>=lag then
            local gap=D.gap(v,e,0)
            if a<lag and gap<.5 then return end
            if gap<=5.1 then fields[#fields+1]=e end
        end
    end
    if #fields==0 or #fields>12 then return end
    local p,t=o.player_position,o.target_position
    local cam=math.atan(t.z-p.z,t.x-p.x)-math.rad(o.bearing_deg)
    local function clearance(k)
        local yaw=cam+math.rad(k*45)
        local dx,dz=speed*math.cos(yaw),speed*math.sin(yaw)
        local path={-dx*lag,0,-dz*lag,dx,0,dz}
        local rest={dx*duration,0,dz*duration,0,0,0}
        local low=100
        for _,e in ipairs(fields) do
            local a=e.at-v.at
            low=math.min(low,path_gap(v,e,path,math.max(lag,a),math.min(finish,a+.30)))
            if a+.30>finish then low=math.min(low,path_gap(v,e,rest,math.max(finish,a),a+.30)) end
        end
        return low
    end
    local gap=clearance(sector)
    if gap>.22 then return end
    local margins={[sector]=gap}
    for k=0,7 do if k~=sector then margins[k]=clearance(k) end end
    local facing=o.bearing_deg-o.facing_bearing_deg+hit.angle
    local toward=math.cos(math.rad(sector*45-facing))
    local best,score,low
    for k=0,7 do
        -- Left-stick direction and actual roll may differ by one sector.
        local worst=math.min(margins[(k+7)%8],margins[k],margins[(k+1)%8])
        if worst>.38 and math.cos(math.rad(k*45-facing))<=toward+.001 then
            local value=math.min(worst,2)+.12*math.min(margins[k],3)
                +.19*math.cos(math.rad(k*45-o.bearing_deg))
            if not best or value>score then best,score,low=k,value,worst end
        end
    end
    if best then
        o.exchange.pulse_roll={from=sector,to=best,delay=lag,original=gap,margin=margins[best],
            lower=low,points=#fields}
        return best
    end
end

function D.alternative(c,o,now,dir,m)
    local i,b,f=o.motion_id,o.motion_bank_id,o.action_frame
    local leaf,wing=o.motion_leaf,o.wing_plan
    -- No blade request during the takeoff. A nearby pulse from
    -- the previous slam can still be live at the end of a roll.
    local lift=b==50 and (i==212 or i==213) and m=="cBladeGlideFromGroundToGround"
        and o.body_attack_diag and o.body_attack_diag.state=="no_current_request"
        and not o.body_attack_read_error and not o.hit_forecast and not o.rail_escape
        and leaf and leaf.bank==2 and leaf.tree_end and f and leaf.tree_end-f>=12
        and wing and wing.mode=="jump" and wing.left and wing.left>=1.15
    if not o.exchange or not o.ground_events or o.ground_uid~=o.target_unique_index or o.ground_sensor_error
        or not o.move_action_enabled or o.guard_active or o.storm or o.ground_escape or o.beam_risk
        or (o.body_attack_shapes or 0)>0 or o.damage_action or o.prone or o.mounted or not sectors[dir]
        or not o.player_position or not o.target_position or not o.bearing_deg or not f or not (lift or b==2) then return end
    local sweep=(i==96 or i==99) and f>=46 and f<=115 and (m=="cBladeSwingFly" or m=="cBladeSwing"
        or m=="cBladeSwingFromGlide")
    local pass=(i==151 or i==152) and f>49 and (m=="cToBladeGlideFromGroundToGroundAttack"
        or m=="cBladeGlideFromGlideToGround" or m=="cBladeGlideToGround")
    local tail=(i==256 or i==257) and f>=90 and m=="cTailSlam"
    local bite=(i==128 or i==129) and f>=40 and m=="cTurningBite"
    if not (lift or sweep or pass or tail or bite) then return end
    local v=D.pose(o,now)
    if not v then return end
    local p,t=o.player_position,o.target_position
    local cam=math.atan(t.z-p.z,t.x-p.x)-math.rad(o.bearing_deg)
    local lag=.055+now-v.at
    local vel=v.velocity or G.zero
    local speed=o.drawn and 5.1 or 7.25
    local yaw=cam+math.rad(45*sectors[dir])
    local dx,dz=speed*math.cos(yaw),speed*math.sin(yaw)
    local path={(vel[1]-dx)*lag,vel[2]*lag,(vel[3]-dz)*lag,dx,0,dz}
    local low=100
    for _,e in ipairs(o.ground_events) do
        local at=e.at-v.at
        if at<(lift and .72 or .41) and at+.30>lag then
            low=math.min(low,path_gap(v,e,path,math.max(at,lag),math.min(lift and .80 or .52,at+.30)))
        end
    end
    local best=timed_route(v,o,now,cam,c.spark_course,true)
    if not best then return end
    local clears=best.lower>.28 and best.margin>.38
    if not clears and (low>.20 or best.lower<.12 or best.lower<low+.20) then return end
    o.exchange.flank={from=sectors[dir],to=best.sector,roll=low,step=best.lower,fields=best.fields,
        reason=clears and "walk_clear" or "roll_overlap"}
    c.spark_course={uid=o.ground_uid,yaw=cam+math.rad(best.sector*45),at=now}
    return best.sector
end

function D.sample(w,o,now)
    local p=o.player_position
    if not p or not p.y then return end
    local found={}
    for i=#w.points,1,-1 do
        local e=w.points[i]
        if e.at+.32<now then table.remove(w.points,i)
        elseif math.abs(p.y-e.y)<=e.radius+(e.uncertain_y and 12 or 2) and (p.x-e.x)^2+(p.z-e.z)^2<12^2 then
            found[#found+1]=e
        end
    end
    if #found>0 then o.ground_events,o.ground_uid=found,w.uid end
end

function D.route(c,o,now)
    local h,t=o.player_position,o.target_position
    if not o.ground_events or not o.target_found or o.ground_uid~=o.target_unique_index
        or o.target_profile~="rey_dau" or not Attention.assigned(o) or o.target_legendary~=2
        or not o.bearing_deg or o.mounted or not h or not t or not h.y then return end
    local dx,dz=t.x-h.x,t.z-h.z
    if dx*dx+dz*dz<.01 then return end
    local cam=math.atan(dz,dx)-math.rad(o.bearing_deg)
    local pose=D.pose(o,now)
    if pose then
        local r=timed_route(pose,o,now,cam,c.spark_course)
        o.ground_escape=r
        if r then c.spark_course={uid=o.ground_uid,yaw=cam+math.rad(r.sector*45),at=now} end
        return r
    end
    local first,gap
    for _,e in ipairs(o.ground_events) do
        local dt=e.at-now
        local g=math.sqrt((h.x-e.x)^2+(h.z-e.z)^2)-e.radius
        if dt>=-.3 and dt<=.90 and math.abs(e.y-h.y)<=e.radius+(e.uncertain_y and 12 or 1) and g<.65
            and (not first or e.at<first.at) then first,gap=e,g end
    end
    if not first then return end
    local best,score
    for i=0,7 do
        local yaw=cam+math.rad(45*i)
        local worst=100
        for _,e in ipairs(o.ground_events) do
            local dt=e.at-now
            if dt>=-.3 and dt<=1 and math.abs(e.y-h.y)<=e.radius+(e.uncertain_y and 12 or 1) then
                local step=math.max(1.2,math.min(4.5,dt*Stow.walk_speed(o,dt,o.drawn and 2.4 or 6)))
                local x,z=h.x+step*math.cos(yaw),h.z+step*math.sin(yaw)
                local margin=math.sqrt((x-e.x)^2+(z-e.z)^2)-e.radius
                worst=math.min(worst,margin+math.max(0,dt)*.35)
            end
        end
        local prior=c.spark_course
        local value=worst-.25*math.cos(math.rad(i*45-o.bearing_deg))
        if prior and prior.uid==o.ground_uid and now>=prior.at and now-prior.at<.5 then
            value=value+.25*math.cos(yaw-prior.yaw)
        end
        if not score or value>score then best,score=i,value end
    end
    c.spark_course={uid=o.ground_uid,yaw=cam+math.rad(best*45),at=now}
    local result={id=first.id,lead=first.at-now,margin=gap,at=first.at,sector=best,score=score}
    o.ground_escape=result
    return result
end
return D
