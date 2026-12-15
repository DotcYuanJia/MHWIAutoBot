-- Short-range, relative 3D collision model. Signed distances in metres.
-- The interval tests below apply to a linear endpoint model. They do not
-- assert invulnerability, terrain clearance, hit ID eligibility or damage.
local G=require("orange.hit_geometry")
local Stow=require("orange.stow")
local Motion=require("orange.hit_motion")
local F={}
local min,max,sqrt,abs=math.min,math.max,math.sqrt,math.abs
local HORIZON=.285
local function base(s) return {s[1],s[2],s[3],s[4],s[5],s[6],s[7]} end
local function same(s,p)
    return p and s.kind==p.kind and s.index==p.index and s.activation==p.activation
        and s.request==p.request and s.resource==p.resource and s.address==p.address
end
local function root_velocity(f,p,dt)
    if not (f.origin and p and p.origin and dt and dt>=.002 and dt<=.115) then return end
    local v={(f.origin.x-p.origin.x)/dt,(f.origin.y-p.origin.y)/dt,(f.origin.z-p.origin.z)/dt}
    if v[1]^2+v[2]^2+v[3]^2<15^2 then return v end
end

-- Called for each physics update. Histories end at an identity change, an
-- off/on edge, a missing physics tick, or a discontinuity. Never compare
-- successive 'nearest' records unless the actual collider is identical.
function F.track(f,p)
    f.by_key={}
    f.gap,f.closest,f.part,f.cross,f.possible_cross=nil,nil,nil,nil,nil
    local dt=p and f.at-p.at
    f.dt=dt
    f.root_velocity=root_velocity(f,p,dt)
    if #f.shapes==0 or not f.hunter then return end
    local hv={}
    local prev=p and p.by_key
    local complete=not f.incomplete and not f.unknown_geometry and not f.preview
        and f.active==#f.shapes and f.hunter_source=="live" and f.root_velocity~=nil and f.forward~=nil
    for j,h in ipairs(f.hunter) do
        if h.disabled then complete=false
        elseif p and p.hunter and p.hunter_source==f.hunter_source and not p.hunter[j].disabled then
            hv[j]=G.velocity(h,p.hunter[j],dt)
        end
        if not hv[j] then complete=false end
    end
    local n,continuous=0,0
    for _,s in ipairs(f.shapes) do
        f.by_key[s.key]=s
        s.v,s.speed,s.bend,s.gap,s.part,s.old_rejected=nil,nil,nil,nil,nil,nil
        local prior=prev and prev[s.key]
        if same(s,prior) then
            local source=prior
            if s.old then
                -- Reject stale/default 'previous' endpoints at reactivation.
                local err=0
                for i=1,6 do err=max(err,abs(s.old[i]-prior[i])) end
                if err<=.25 then source=s.old;continuous=continuous+1
                else s.old_rejected=true end
            end
            s.v,s.speed=G.velocity(s,source,dt)
            if s.v and prior.v then
                local diff=0
                for i=1,6 do diff=max(diff,abs(s.v[i]-prior.v[i])) end
                s.bend=diff
                if diff>12 then complete=false end
            end
        end
        if s.v then n=n+1 else complete=false end
        if s.bound or s.box or s.old_rejected then complete=false end
        for j,h in ipairs(f.hunter) do
            if not h.disabled then
                local d,x,y,z=G.gap(h,s,0,0,0,0)
                if not f.gap or d<f.gap then
                    f.gap,f.closest,f.part=d,s,j
                    f.nx,f.nz=x,z
                end
                if not s.gap or d<s.gap then s.gap,s.part=d,j end
                if not f.preview and s.v and hv[j] and d<=dt*(s.speed+G.speed(hv[j]))+.04 then
                    local past=G.sweep(h,s,s.v,hv[j],G.zero,-dt,0)
                    if past.entry and (not f.cross or past.entry<f.cross.t) then
                        f.cross={t=past.entry,index=s.index,part=j,request=s.request,activation=s.activation,
                            gap=past.gap,bound=s.bound or nil}
                    elseif past.possible then f.possible_cross=true end
                end
            end
        end
    end
    f.complete,f.tracks,f.continuous=complete,n,continuous
end

function F.pose(f)
    local hero,active={},{}
    for j,h in ipairs(f.hunter) do
        local a=base(h)
        a[8]=h.disabled and 0 or 1
        hero[j]=a
    end
    return {at=f.at,hunter=hero,velocity=f.root_velocity,hunter_source=f.hunter_source}
end
local function pack(f)
    local hero,active=F.pose(f).hunter,{}
    for i,s in ipairs(f.shapes) do
        local a=base(s)
        a[8],a[9],a[10],a[11],a[12]=s.request,s.index,s.activation,s.resource,s.kind
        if s.v then for k=1,6 do a[k+12]=s.v[k] end end
        if s.box then
            for k=1,3 do
                a[12+k]=s.extent[k]
                for j=1,3 do a[12+k*3+j]=s.box[k][j] end
            end
        end
        active[i]=a
    end
    return {version=1,at=f.at,dt=f.dt,hunter=hero,shapes=active,velocity=f.root_velocity,
        hunter_source=f.hunter_source,pose=f.hunter_diag,preview=f.preview}
end

-- The AABB of the linearly swept attack shape versus all accessible
-- hunter poses within the current horizon. A false positive is harmless.
local function bounds(s,a,b,q)
    local v=s.v or G.zero
    for i=1,3 do
        local x,y=s[i]+a*v[i],s[i+3]+a*v[i+3]
        local u,w=s[i]+b*v[i],s[i+3]+b*v[i+3]
        local r=s[7]
        if s.box then
            for j=1,3 do r=r+abs(s.box[j][i])*s.extent[j] end
        end
        q[i],q[i+3]=min(x,y,u,w)-r,max(x,y,u,w)+r
    end
    return q
end
local function outside(h,q,reach)
    local r=h[7]
    for i=1,3 do
        if min(h[i],h[i+3])-r-q[i+3]>reach or q[i]-r-max(h[i],h[i+3])>reach then
            return true
        end
    end
    return false
end
local function candidates(f,a,b,speed,volumes,count)
    local list,q={},{}
    local src=volumes or f.shapes
    for index=1,count or #src do
        local s=src[index]
        bounds(s,s.a or a,s.b or b,q)
        local reach=speed*(s.b or b)
        for j,h in ipairs(f.hunter) do
            if not h.disabled then
                local skip=outside(h,q,reach+.85)
                if not skip then list[#list+1]={h,s,j} end
            end
        end
    end
    return list
end

local function evaluate(list,path,a,b,first,quick)
    local answer={gap=1000,lower=1000,quick=quick}
    if first then
        for k,v in pairs(first) do answer[k]=v end
    end
    if b<=a then return answer end
    for i=1,#list do
        local row=list[i]
        local h,s=row[1],row[2]
        if quick and answer.entry and answer.entry<=a then break end
        local possible=answer.possible
        local entry=answer.entry
        local lo,hi=s.a and max(a,s.a) or a,s.b and min(b,s.b) or b
        if row[4] then lo=max(lo,row[4]) end
        if hi>lo then G.sweep(h,s,s.v,nil,path,lo,hi,answer) end
        if answer.entry~=entry then
            answer.hit,answer.part=s.original or s,row[3]
            answer.patch,answer.path=s,path
        end
        if answer.possible~=possible then answer.risk,answer.risk_part=s.original or s,row[3] end
    end
    return answer
end

-- After input latency use a different horizontal velocity. The position
-- remains continuous even when a direction reverses.
local function turn(vx,vy,vz,t,x,z)
    return {(vx-x)*t,vy*t,(vz-z)*t,x,0,z}
end
local function field_gap(o,now,path,t0,t1)
    if not o.ground_events or o.ground_uid~=o.target_unique_index or not o.player_position then return 1000 end
    local p=o.player_position
    local gap=1000
    for _,e in ipairs(o.ground_events) do
        local lo,hi=max(t0,e.at-now),min(t1,e.at-now+.3)
        if lo<=hi and abs(e.y-p.y)<e.radius+(e.uncertain_y and 12 or 1.6) then
            local dx,dz=p.x+path[1]-e.x,p.z+path[3]-e.z
            local a,b=path[4],path[6]
            local t=max(lo,min(hi,-(a*dx+b*dz)/max(.0001,a*a+b*b)))
            gap=min(gap,sqrt((dx+t*a)^2+(dz+t*b)^2)-e.radius-.4)
        end
    end
    return gap
end
local function metric(d)
    if d and d<999 then return d end
end
local function steer(list,obs,f,result,a,b,lag,drift,prefix,now,age,speed,label,lean)
    local lock=Stow.lock(obs)
    if lock then
        if label=="roll" then
            local ready=age+lock
            if ready>lag then
                lag=min(ready,b)
                prefix=evaluate(list,drift,a,lag)
            end
            speed=7.25
        else
            speed=Stow.walk_speed(obs,max(.01,b-lag),5.5)
        end
    end
    local p,t=obs.player_position,obs.target_position
    if not (p and t and obs.bearing_deg and t.x and t.z and b>lag) then return end
    local yaw=math.atan(t.z-p.z,t.x-p.x)
    local cam=yaw-math.rad(obs.bearing_deg)
    local best,score,margin,clears
    local routes
    if not lean then routes={} end
    for k=0,7 do
        local angle=cam+k*math.pi/4
        local x,z=speed*math.cos(angle),speed*math.sin(angle)
        local path=turn(drift[4],drift[5],drift[6],lag,x,z)
        local q=evaluate(list,path,max(lag,a),b,prefix,true)
        local hazard=field_gap(obs,now-age,path,lag,b)
        local low=min(q.lower,hazard)
        local walk_clear=low>.18 and not q.possible and result.complete
        -- Prefer paths outside all known volumes before considering range.
        -- When every path starts in contact compare the endpoint as well.
        local score_gap=min(1.75,low)
        if q.possible and q.possible<=lag+.005 then
            local tail=evaluate(list,path,max(lag,a,b-.04),b,nil,true)
            score_gap=score_gap+min(2,tail.gap)*.5+q.possible*1.8
        elseif q.possible then
            score_gap=(min(q.gap,hazard)+score_gap)*.5+q.possible*2.5
        end
        local value=score_gap+.14*math.cos(angle-yaw)+(walk_clear and 2 or 0)
        if routes then routes[k+1]={min(9,q.gap),min(9,low),q.entry or -1,q.possible or -1} end
        if not score or value>score then best,score,margin,clears=k,value,low,walk_clear end
    end
    result[label]={sector=best,clear=clears,margin=metric(margin),speed=speed,routes=routes}
end

-- A game tick has one assigned monster. Keep the current frame only,
-- outside the JSON payload. Primary collision results remain eager.
local job
local segments={left={},right={},pieces={}}
function F.reset() job=nil end
function F.route(q,label)
    if not q then return end
    if q[label] then return q[label] end
    local j=job
    if not j or j.result~=q or not j[label] then return end
    local speed=j[label]
    j[label]=nil
    steer(j.list,j.obs,j.frame,q,j.a,j.b,j.lag,j.drift,j.prefix,j.now,q.age,speed,label,true)
    return q[label]
end

-- A near sweep can miss a stationary hunter but intersect a fallback
-- side roll as invulnerability ends. Score only if A was actually
-- selected. Never convert this short path comparison into a safe flag.
function F.sweep_exit(q,original)
    local j=job
    if not j or not q or j.result~=q or not j.sweep or not original then return end
    local o=j.obs
    if o.ground_events or o.ground_escape or o.beam_risk or o.storm
        or not o.player_position or not o.target_position or not o.bearing_deg then return end
    local p,t=o.player_position,o.target_position
    local cam=math.atan(t.z-p.z,t.x-p.x)-math.rad(o.bearing_deg)
    local best,gap,old=original,-100,nil
    local v=j.drift
    local lag=q.age+.047
    for k=0,7 do
        local a=cam+k*math.pi/4
        local path=turn(v[4],v[5],v[6],lag,7.6*math.cos(a),7.6*math.sin(a))
        local tail=evaluate(j.list,path,max(j.a,q.age+.153),j.b,nil,true)
        local margin=min(3,tail.lower)
        if k==original then old=margin end
        if margin>gap then best,gap=k,margin end
    end
    if old and old<.24 and gap>.36 and gap>old+.32 then
        q.exit_comparison={from=original,to=best,old=old,margin=gap}
        return best
    end
end

function F.predict(f,o,now,hint,lean)
    job=nil
    if not f.hunter or not f.shapes or #f.shapes==0 then return end
    local age=now-f.at
    if age<0 or age>.10 then return end
    local q={at=f.at,age=age,source=f.preview and "joints" or "active",tracks=f.tracks,continuous=f.continuous,
        total=#f.shapes,gap=f.gap,part=f.part,uid=o.target_unique_index,complete=false,
        swept=f.cross,possible_cross=f.possible_cross}
    o.hit_forecast=q
    if lean then
        o.hit_volumes=nil
        o.hurt_pose=o.hurt_pose or F.pose(f)
    else
        o.hit_volumes=pack(f)
    end
    if f.preview then q.from=f.preview.from;q.destination=f.preview.id end
    if not f.gap then q.state="disabled";return q end
    local s=f.closest
    q.closest,q.request,q.activation=s.index,s.request,s.activation
    q.overlap=not f.preview and not s.bound and f.gap<=0 and f.hunter_source=="live" or false
    local a=f.preview and max(0,f.preview.start-f.at) or 0
    local b=HORIZON
    if hint and hint.request==s.request and f.preview then b=min(b,max(a+.025,hint.finish-f.at+.03)) end
    q.start,q.horizon=a-age,b-age
    if b<=a or age>.078 then q.state="stale";return q end
    local v=f.root_velocity or G.zero
    local drift={0,0,0,v[1],v[2],v[3]}
    local speed=sqrt(v[1]^2+v[2]^2+v[3]^2)
    local list=candidates(f,a,b,max(7.8,speed))
    local motion=Motion.solve(f,o,now)
    local direct_risk
    if motion and motion.limit>a+.015 then
        local pieces,num=Motion.segments(f,motion,a,b,lean and segments or nil)
        local baseline=evaluate(list,G.zero,a,b)
        if speed>.05 then
            local moving=evaluate(list,drift,a,b)
            if (moving.possible or 1)<(baseline.possible or 1) then baseline=moving end
        end
        direct_risk=baseline.possible
        local use=candidates(f,a,b,max(7.8,speed),pieces,num)
        q.motion={id=motion.id,phase=motion.phase,error=motion.error,high=motion.high,
            scale=motion.scale,weak=motion.weak,limit=motion.limit,linear_eta=direct_risk and max(0,direct_risk-age)}
        -- On an uncertain registration, and beyond the available native
        -- keys, retain the direct prediction as an independent hazard.
        if motion.weak or motion.limit<b then
            for _,row in ipairs(list) do
                if not motion.weak then row[4]=motion.limit end
                use[#use+1]=row
            end
        end
        list=use
    else motion=nil end
    q.pairs=#list
    local stop=evaluate(list,G.zero,a,b)
    local moving=speed>.05 and evaluate(list,drift,a,b) or stop
    local lag=min(b,.070+age)
    local prefix=evaluate(list,drift,a,min(lag,b))
    local hold=speed>.05 and evaluate(list,turn(v[1],v[2],v[3],lag,0,0),max(lag,a),b,prefix) or stop
    local worst=moving
    if (hold.possible or 1)<(worst.possible or 1) then worst=hold end
    if (stop.possible or 1)<(worst.possible or 1) then worst=stop end
    local danger=worst.hit or worst.risk or s
    q.min_gap=metric(min(stop.gap,moving.gap,hold.gap))
    q.lower=metric(min(stop.lower,moving.lower,hold.lower))
    q.stay=metric(stop.lower)
    q.continue=metric(moving.lower)
    q.entry=worst.entry and max(0,worst.entry-age)
    q.eta=worst.possible and max(0,worst.possible-age)
    q.danger_index,q.danger_set,q.danger_activation=danger.index,danger.request,danger.activation
    q.danger_part=worst.part or worst.risk_part or f.part
    q.danger_gap=danger.gap
    q.closing_speed=danger.speed
    if f.forward then
        local _,x,_,z=G.gap(f.hunter[q.danger_part],danger,0,0,0,0)
        if x*x+z*z>.01 then
            q.angle=math.deg(math.atan(f.forward.x*z-f.forward.z*x,f.forward.x*x+f.forward.z*z))
        end
        -- The wing can move from in front to behind the sword during
        -- guard startup. Use the approach immediately before contact,
        -- not the current angle to that slot several metres away.
        if worst.patch and worst.entry and worst.path then
            local s,p=worst.patch,worst.path
            local t=max(s.a or a,worst.entry-.012)
            local _,ix,_,iz=G.gap(f.hunter[worst.part],s,p[1]+t*p[4],p[2]+t*p[5],p[3]+t*p[6],t,s.v)
            if ix*ix+iz*iz>.012 then
                q.impact_angle=math.deg(math.atan(f.forward.x*iz-f.forward.z*ix,f.forward.x*ix+f.forward.z*iz))
                q.flank=abs(q.impact_angle)>72 and q.danger_set~=12
            end
        end
    end
    local known=hint and hint.request==s.request and hint.at==now and hint.finish>=now-.075
    if known then
        for _,u in ipairs(f.shapes) do if u.request~=hint.request then known=false end end
    end
    q.complete=not not (f.complete and known and age<=.060 and not f.serial_changed and not o.mounted)
    q.window_end=known and hint.finish-now or nil
    local pad=.38+age*2
    local safe=q.complete and not q.eta and f.gap>pad and (q.lower or 1000)>pad
        and not (motion and (motion.weak or direct_risk or (q.lower or 1000)<.56+motion.error))
    q.state=f.preview and (q.eta and "preview_risk" or "preview") or q.overlap and "overlap"
        or q.eta and "intercept" or safe and "separated" or "uncertain"
    if not q.eta and not safe and not f.preview then
        if lean and s.request==2 and q.danger_set==2 and o.body_attack_set==2
            and o.quest_asset_id=="650002" and o.motion_bank_id==2 and (o.motion_id==86 or o.motion_id==87)
            and o.drawn and not q.overlap and q.tracks==q.total and q.total>0 and age<.055
            and motion and not motion.weak and motion.error and motion.error<.45 and motion.limit>=b
            and #list>0 and #list<=72 and q.gap<5 and q.lower and q.lower>0 then
            job={result=q,list=list,obs=o,a=a,b=b,drift=drift,sweep=true}
        end
        return q
    end
    local walk_speed=o.drawn and 1.85 or (o.stamina_ratio or 1)<.22 and 3.45 or 5.5
    -- For pathological piles of shapes retain all primary intersections,
    -- skip only speculative directional scoring. No untested route is safe.
    local slam=s.request==9 and #f.shapes==24 and (q.from==315 or q.from==316
        or o.motion_bank_id==2 and (o.motion_id==301 or o.motion_id==302))
    if #list>(motion and 72 or slam and 48 or 32) then q.route_limited=true;return q end
    if #list>0 or safe then
        local roll_speed=(q.eta or f.preview) and (o.drawn and 5.1 or 7.25)
        if lean then
            job={result=q,list=list,obs=o,frame=f,a=a,b=b,lag=lag,drift=drift,prefix=prefix,
                now=now,walk=walk_speed,roll=roll_speed}
        else
            steer(list,o,f,q,a,b,lag,drift,prefix,now,age,walk_speed,"walk")
            if roll_speed then steer(list,o,f,q,a,b,lag,drift,prefix,now,age,roll_speed,"roll") end
        end
    end
    if safe then
        -- Also check a potential short forward step into the opening.
        local p,t=o.player_position,o.target_position
        if p and t and t.x and t.z then
            local yaw=math.atan(t.z-p.z,t.x-p.x)
            local l=turn(v[1],v[2],v[3],lag,3.5*math.cos(yaw),3.5*math.sin(yaw))
            local cut=evaluate(list,l,lag,b,prefix)
            q.advance_gap=metric(cut.lower)
            q.advance_clear=cut.lower>pad and field_gap(o,f.at,l,lag,b)>pad
        end
    end
    return q
end
return F
