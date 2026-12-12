-- Tracked Rey ground current. The ready object is a warning, not a hit.
-- Durations are from rey_motion.json; radii from rey_shell_geometry.json.
local D={}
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
    leap={0,.09,.16,.30,1.01,1.60,1.84},
    pierce={0,.14,.51,.74,1.09,1.37,1.85},
    strong={0,0,.06,.55,1.14,1.29,1.71},
    cut={0,.13,.44,.65,.71,.81,.81},
}
function D.commit(o,now,kind,buffer)
    if not o.ground_events or o.ground_uid~=o.target_unique_index or o.ground_sensor_error
        or o.quest_id~=450 or o.target_profile~="rey_dau" or not o.target_found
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
    local pad=kind=="leap" and .62 or .35
    if source then
        o.strike_exposure={action=kind,id=source,margin=low,lead=contact,allow=low>pad}
    end
    return low>pad
end
local function timed_route(v,o,now,cam,prior,check_edge)
    local lag=.070+now-v.at
    local vel=v.velocity or G.zero
    local speed=o.drawn and 1.85 or (o.stamina_ratio or 1)<.22 and 3.5 or 5.6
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
function D.alternative(c,o,now,dir,m)
    local i,b,f=o.motion_id,o.motion_bank_id,o.action_frame
    if not o.exchange or not o.ground_events or o.ground_uid~=o.target_unique_index or o.ground_sensor_error
        or not o.move_action_enabled or o.guard_active or o.storm or o.ground_escape or o.beam_risk
        or (o.body_attack_shapes or 0)>0 or o.damage_action or o.prone or o.mounted or not sectors[dir]
        or not o.player_position or not o.target_position or not o.bearing_deg or not f or b~=2 then return end
    local wing=(i==96 or i==99) and f>=46 and f<=115 and (m=="cBladeSwingFly" or m=="cBladeSwing"
        or m=="cBladeSwingFromGlide")
    local pass=(i==151 or i==152) and f>49 and (m=="cToBladeGlideFromGroundToGroundAttack"
        or m=="cBladeGlideFromGlideToGround" or m=="cBladeGlideToGround")
    local tail=(i==256 or i==257) and f>=90 and m=="cTailSlam"
    local bite=(i==128 or i==129) and f>=40 and m=="cTurningBite"
    if not (wing or pass or tail or bite) then return end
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
        if at<.41 and at+.30>lag then
            low=math.min(low,path_gap(v,e,path,math.max(at,lag),math.min(.52,at+.30)))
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
        or o.target_profile~="rey_dau" or o.quest_id~=450 or o.target_legendary~=2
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
                local step=math.max(1.2,math.min(4.5,dt*(o.drawn and 2.4 or 6)))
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
