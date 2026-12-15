local Attention=require("orange.rey_target")
local Stow=require("orange.stow")
-- Standalone shell hit volumes. A transformed laser, terrain warning,
-- shooting target and the local shape of a spawned impact are different
-- measurements. Never promote the last three to a guaranteed safe lane.
local B={}
local G=require("orange.hit_geometry")
local R=require("orange.hit_reader")
local D=require("orange.discharge")
local min,max,abs,sqrt=math.min,math.max,math.abs,math.sqrt
-- Shell-list ID, family, stage, request ID, authored beam radius.
local spec={
    [235442102]={0,"large","fire",0,2},[86118589]={2,"large","warning",-1,2},
    [1835146629]={4,"large","impact",1,8},
    [2097697648]={1,"fan","fire",11,2},[3774514148]={3,"fan","warning",-1,2},
    [2881382522]={5,"fan","impact",7,1.5},
    [3449362125]={9,"middle","fire",5,1.2},[589992920]={11,"middle","warning",-1,1.2},
    [660163412]={7,"small","fire",3,.8},[3450869621]={12,"small","warning",-1,.8},
    [3882583282]={18,"close","fire",13,1.2},[2872789760]={20,"close","warning",-1,1.2},
    [1892637248]={19,"close","impact",14,6.5},
}
local function read(o,k)
    if not o then return nil end
    local ok,r=pcall(o.call,o,k)
    if ok then return r end
    return nil
end
local function pos(v,p,limit)
    if not G.valid(v) or (v.x-p.x)^2+(v.y-p.y)^2+(v.z-p.z)^2>limit^2
        or v.x^2+v.y^2+v.z^2<.0001 then return nil end
    return {x=v.x,y=v.y,z=v.z}
end
local function owner(o,w)
    local a=read(o,"get_ShellOwner")
    return a and tostring(a:get_address())==w.owner
end
local function remember(w,e)
    local entries=w.beams
    for i=#entries,1,-1 do
        if e.at-entries[i].at>1.3 then table.remove(entries,i) end
    end
    if #entries>=8 then table.remove(entries,1) end
    entries[#entries+1]=e
end
local function capsule(a,b,r)
    return {a.x,a.y,a.z,b.x,b.y,b.z,r}
end
local function to(m,x,z)
    return {x=m[3].x+m[0].x*x+m[2].x*z,y=m[3].y+m[0].y*x+m[2].y*z,z=m[3].z+m[0].z*x+m[2].z*z}
end
function B.fan(origin,right,forward)
    local m={[0]=right,[2]=forward,[3]=origin}
    local left,mid,r=to(m,-4,11.5),to(m,0,11.5),to(m,4,11.5)
    return {capsule(origin,mid,1.5),capsule(origin,left,1.5),capsule(origin,r,1.5),capsule(left,r,2)}
end
local function impact(e,object,spec,w)
    local tr=read(read(object,"get_GameObject"),"get_Transform")
    local m=read(tr,"get_WorldMatrix")
    local a=pos(m and m[3] or read(tr,"get_Position"),w.root,120)
    if not a then return end
    if e.family=="fan" then
        if not m or not G.valid(m[0]) or not G.valid(m[2]) then return end
        for k=0,2,2 do
            local s=m[k]
            if abs(s.x^2+s.y^2+s.z^2-1)>.15 then return end
        end
        e.shapes=B.fan(a,m[0],m[2])
        e.unsettled=abs(m[0].x-1)+abs(m[2].z-1)+abs(m[2].x)+abs(m[2].y)<.00001 or nil
    else e.shapes={capsule(a,a,spec[5])} end
    e.center,e.source=a,"impact_transform"
end

function B.spawn(w,shell,args,now)
    if not w or not w.root or now>w.expires then return end
    local hash=read(shell,"get_NameHash")
    local t=type(hash)=="number" and spec[hash%4294967296]
    if not t or not (owner(shell,w) or t[3]=="impact" and owner(read(shell,"get_ParentShell"),w)) then return end
    local settings=read(shell,"get_Setting")
    local id=read(settings,"get_AttackCollisionID")
    if id==nil and args and read(args,"get_NameHash")==hash then
        id,settings=read(args,"get_AttackCollisionID"),args
    end
    if t[4]~=id then return end
    w.beams=w.beams or {}
    local e={id=t[1],family=t[2],stage=t[3],request=id,at=now,radius=t[5]}
    if e.stage=="impact" then
        w.impact_id,w.impact_until=shell:get_address(),now+.44
        impact(e,shell,t,w)
    else
        local shooting=read(settings,"get_ShootingInfo")
        e.start=pos(read(shooting,"get_StartPos"),w.root,35)
        e.target=pos(read(shooting,"get_TargetPos"),w.root,125)
        if not e.start then
            local origin=read(read(shell,"get_GameObject"),"get_Transform")
            e.start=pos(read(origin,"get_Position"),w.root,35)
        end
        w.beam_until=now+1.05
        w.laser_index=w.laser_index or {}
        w.laser_index[t[1]]=shell:get_address()
    end
    remember(w,e)
end

function B.updated(w,col,now)
    if not w or now>w.expires or not w.beam_until or now>w.beam_until then return end
    local shell=read(col,"get_Shell")
    local hash=read(shell,"get_NameHash")
    local t=type(hash)=="number" and spec[hash%4294967296]
    if not t or w.laser_index[t[1]]~=shell:get_address() or not owner(shell,w) then return end
    local event
    for i=#w.beams,1,-1 do
        if w.beams[i].id==t[1] then event=w.beams[i];break end
    end
    if not event or now-event.at>1.05 then return end
    local e=event
    local p=read(col,"get_IsContactTerrain")==true and pos(read(col,"get_ContactTerrainPos"),w.root,120)
    if p then
        local n=read(col,"get_ContactTerrainNormal")
        if G.valid(n) then e.normal={x=n.x,y=n.y,z=n.z} end
        e.terrain,e.terrain_at=p,now
    end
    if e.stage=="fire" then
        local raw=read(col,"get_FirstCollider")
        if read(raw,"get_Enabled")==true then
            local s=R.shape(read(raw,"get_TransformedShape"))
            if s and (s.kind==3 or s.kind==4) and abs(s[7]-e.radius)<.12
                and (s[1]-s[4])^2+(s[2]-s[5])^2+(s[3]-s[6])^2>.1
                and (s[1]-w.root.x)^2+(s[2]-w.root.y)^2+(s[3]-w.root.z)^2<120^2
                and (s[4]-w.root.x)^2+(s[5]-w.root.y)^2+(s[6]-w.root.z)^2<120^2 then
                e.live={s[1],s[2],s[3],s[4],s[5],s[6],s[7]}
                e.live_at=now
            end
        end
    end
end

function B.impact_tick(w,col,now)
    if not w or not w.impact_id or now>w.expires or now>w.impact_until then return end
    local shell=read(col,"get_Shell")
    if not shell or shell:get_address()~=w.impact_id then return end
    local hash=read(shell,"get_NameHash")
    local t=type(hash)=="number" and spec[hash%4294967296]
    if not t or t[3]~="impact" or not (owner(shell,w) or owner(read(shell,"get_ParentShell"),w)) then return end
    local e
    for k=#w.beams,1,-1 do if w.beams[k].id==t[1] then e=w.beams[k];break end end
    if not e or e.source=="live_impact" or now<e.at or now-e.at>.43 then return end
    local colliders={read(col,"get_FirstCollider")}
    if e.family=="fan" then
        local rest=read(col,"get_SubColliders")
        local n=read(rest,"get_Count")
        if n~=3 then return end
        for j=0,2 do
            local ok,sub=pcall(rest.call,rest,"get_Item",j)
            if not ok or not sub then return end
            colliders[j+2]=sub
        end
    end
    local shapes={}
    for k,c in ipairs(colliders) do
        if read(c,"get_Enabled")~=true then return end
        local s=R.shape(read(c,"get_TransformedShape"))
        if not s or not e.center then return end
        if e.family=="fan" then
            if s.kind~=3 or min(abs(s[7]-1.5),abs(s[7]-2))>.03 then return end
        elseif s.kind~=1 or abs(s[7]-e.radius)>.04 then return end
        for j=1,4,3 do
            if (s[j]-e.center.x)^2+(s[j+1]-e.center.y)^2+(s[j+2]-e.center.z)^2>14^2 then return end
        end
        shapes[k]={s[1],s[2],s[3],s[4],s[5],s[6],s[7]}
    end
    if #shapes~=(e.family=="fan" and 4 or 1) then return end
    e.shapes,e.live_at,e.source,e.unsettled=shapes,now,"live_impact",nil
    w.impact_id=nil
end

function B.sample(w,o,now)
    if not w.beams then return end
    local events={}
    for _,e in ipairs(w.beams) do
        if now>=e.at and now-e.at<=(e.stage=="warning" and 1.1 or .46) then events[#events+1]=e end
    end
    if #events>0 then o.beam_events,o.beam_uid=events,w.uid end
end

local function family(name)
    if name=="cToRailgunAttack" then return "large" end
    if name=="cToRailgunFly" or name=="cToRailgunBackStepAttack" then return "fan" end
    if name=="cRailgunMiddle" then return "middle" end
    if name=="cRailgunPetitFly" or name=="cRailgunPetitDouble" then return "small" end
end
local release_key={cToRailgunAttack=111,cToRailgunFly=107,cToRailgunBackStepAttack=78,cRailgunMiddle=101}

-- A prediction follows the ray onto the local tangent plane. The actual
-- child replaces this direction and footprint as soon as it is available.
local function project_fan(e)
    local p,n=e.terrain,e.normal
    if not p or not n or n.y<.25 or not e.start then return end
    local u,v,w=p.x-e.start.x,p.y-e.start.y,p.z-e.start.z
    -- Preserve the beam's horizontal bearing while solving the tangent
    -- plane height. Orthogonal projection skews yaw on sloped terrain.
    local x,y,z=u,-(u*n.x+w*n.z)/n.y,w
    local d=sqrt(x*x+y*y+z*z)
    if d<.35 then return end
    local f={x=x/d,y=y/d,z=z/d}
    local right={x=n.y*f.z-n.z*f.y,y=n.z*f.x-n.x*f.z,z=n.x*f.y-n.y*f.x}
    return B.fan(p,right,f)
end
function B.model(e,now)
    if e.shapes and not e.unsettled then return e.shapes,e.source end
    local shapes,source={}
    if e.live and now>=e.live_at and now-e.live_at<=.09 then
        shapes[1],source=e.live,"transformed"
    elseif e.start and e.terrain then
        shapes[1],source=capsule(e.start,e.terrain,e.radius),"terrain"
    elseif e.start and e.target then
        shapes[1],source=capsule(e.start,e.target,e.radius),"aim"
    end
    if e.terrain then
        if e.family=="large" then shapes[#shapes+1]=capsule(e.terrain,e.terrain,8)
        elseif e.family=="fan" then
            local patch=project_fan(e)
            if patch then for _,s in ipairs(patch) do shapes[#shapes+1]=s end end
        end
    end
    return shapes,source
end

function B.route(o,now,move,release,through)
    -- The decision window can outlast release+20. Keep measuring
    -- the same live ray for every frame that can still order a roll.
    local last=release and release+20
    if last and through and through>last and through<=release+26 then last=through end
    if not o.beam_events or o.beam_uid~=o.target_unique_index or not o.target_found or o.target_profile~="rey_dau"
        or not Attention.assigned(o) or o.target_legendary~=2 or not o.bearing_deg or not release
        or not o.action_frame or release-o.action_frame>33 or o.action_frame>last then return end
    local want=family(move)
    local pose=D.pose(o,now)
    if o.mounted and o.player_position and o.player_position.y then
        -- Mounted controls never treat this posture estimate as a safe
        -- passage. It ranks directions only, without on-foot guard inputs.
        local p=o.player_position
        pose={at=now,hunter={{p.x,p.y-.8,p.z,p.x,p.y+1.1,p.z,.65}},mounted=true}
    end
    if not pose or not want or not o.player_position or not o.target_position then return end
    local e,shapes,source
    for i=#o.beam_events,1,-1 do
        local cand=o.beam_events[i]
        if cand.family==want and now>=cand.at and now-cand.at<=(cand.stage=="warning" and .95 or .4) then
            local geom,src=B.model(cand,now)
            if #geom>0 and src then e,shapes,source=cand,geom,src;break end
        end
    end
    if not e then return end
    local low,direct,fan=1000,1000,1000
    for _,h in ipairs(pose.hunter) do
        for i,s in ipairs(shapes) do
            local gap=G.gap(h,s,0,0,0,0)
            low=min(low,gap)
            if (want=="fan" or want=="large" and #shapes==2) and e.stage~="impact" then
                if i==1 then direct=min(direct,gap) else fan=min(fan,gap) end
            end
        end
    end
    local lead=max(0,(release-o.action_frame)/63)
    local info={id=e.id,event_at=e.at,stage=e.stage,family=e.family,source=source,age=now-e.at,gap=low,lead=lead,count=#shapes,
        mounted=pose.mounted,shapes=shapes}
    if direct<1000 then info.direct_gap=direct end
    if fan<1000 then
        if want=="large" then info.impact_gap=fan else info.fan_gap=fan end
    end
    o.beam_risk=info
    if low>4.8 or source=="aim" and low>1.4 then return end
    local p,t=o.player_position,o.target_position
    local cam=math.atan(t.z-p.z,t.x-p.x)-math.rad(o.bearing_deg)
    local speed=o.mounted and 8.5 or lead<.19 and (o.drawn and 5.1 or 7.25) or (o.drawn and 1.85 or 5.5)
    local velocity=pose.velocity or G.zero
    local lag=now-pose.at+.07
    local clip,frame,rate=Stow.clip(o)
    if clip then
        local wait=Stow.lock(o)
        -- A roll that unlocks too late cannot contribute any travel.
        if lead<.19 and wait<=lead then
            lag=now-pose.at+max(.07,wait)
            speed=7.25
        else
            speed=Stow.walk_speed(o,max(.05,lead),5.5)
        end
        info.stow={clip=clip,frame=frame,rate=rate,lock=wait,speed=speed}
    end
    local best,value
    local scores={}
    for sector=0,7 do
        local a=cam+math.rad(45*sector)
        local dx,dz=speed*math.cos(a),speed*math.sin(a)
        local worst,tail=1000,1000
        for _,h in ipairs(pose.hunter) do
            for _,s in ipairs(shapes) do
                local enter=lead+now-pose.at+.04
                for k=0,3 do
                    local at=enter+.075*k
                    local x=velocity[1]*min(at,lag)+dx*max(0,at-lag)
                    local z=velocity[3]*min(at,lag)+dz*max(0,at-lag)
                    local g=G.gap(h,s,x,0,z,0)
                    worst=min(worst,g)
                    if k==3 then tail=min(tail,g) end
                end
            end
        end
        local side=math.sin(math.rad(sector*45-o.bearing_deg))
        local score=worst+.45*tail+.12*abs(side)
        scores[sector+1]=score
        if not value or score>value then best,value=sector,score end
    end
    info.sector,info.scores=best,scores
    return best
end
-- 32add4 L6318..30. All eight directions remained deep in the child
-- sphere, and the sideways roll expired before the delayed contact.
-- A deep child explosion can kill from 117 HP. Use the available
-- escape space as well as health to choose the longer sprint dive.
function B.deep_escape(c,o,t,h,m)
    local q=o.beam_risk
    if m~="cToRailgunAttack" or not q or q.family~="large" or not c.config
        or c.config.input_backend~="gamepad" or not Attention.assigned(o) or o.target_id~=23
        or o.target_profile~="rey_dau" or o.target_legendary~=2 or o.weapon_type~=0
        or not o.target_found or not o.target_unique_index or o.beam_uid~=o.target_unique_index
        or not o.in_combat or o.mounted~=false or o.drawn~=false or o.motion_bank_id~=50
        or not o.motion_id or o.motion_id<163 or o.motion_id>166
        or not o.move_action_enabled or not (h=="cDash" or h=="cRunStop" or h=="cRun")
        or o.damage_action or o.prone or o.storm or o.ground_escape or o.slinger_aim_active
        or (o.stamina or 0)<40 or not o.bearing_deg or not o.facing_bearing_deg
        or not q.lead or q.lead<.01 or q.lead>.37 or not q.sector or not q.scores or #q.scores~=8
        or q.stage~="warning" or q.source~="terrain" or (q.age or 1)>.64
        or q.count~=2 or (q.gap or 0)>-2.5 or t<(c.next_evade or 0) or c.evaded then return end
    for _,v in ipairs(q.scores) do if v> -2.35 then return end end
    local deep=(q.impact_gap or 0)<=-4 and o.quest_asset_id=="650002"
    if not deep and ((o.health_ratio or 1)>.57 or q.lead<.037) then return end
    local side=o.facing_bearing_deg<0 and 1 or -1
    local yaw=(o.bearing_deg+side*147+180)%360-180
    if q.lead>.128 or deep and q.lead>.078 and (h~="cDash" or abs(o.facing_bearing_deg)<105) then
        q.response="run_for_dive"
        return c:emit(t,.052,"strafe","run away from an enclosed ground beam",
            {move_yaw=yaw,sprint=true,duration=.187})
    end
    if h~="cDash" or abs(o.facing_bearing_deg)<105 then return end
    q.response="dive"
    c.evaded,c.next_evade=true,t+.78
    return c:emit(t,.27,"dodge","sprint dive through enclosed ground beam",
        {move_yaw=yaw,dive=true,duration=.218})
end
function B.ride(o,now,move)
    if not o.mounted or o.motion_bank_id~=50 then return end
    local k=release_key[move]
    if k then return B.route(o,now,move,k) end
end
function B.hold(o,now,delay)
    local q=o.beam_risk
    if not q or not o.drawn or o.mounted or not delay or o.prone or o.damage_action
        or o.guard_active or q.source=="aim" or not q.sector or q.gap>1.3
        or (o.stamina_ratio or 0)<.50 or (o.health_ratio or 0)<.26
        or o.stamina and o.stamina<45 or q.lead<delay-.015 or q.lead>delay+.21 then return end
    if q.family=="small" or q.family=="middle" then
        if abs(o.facing_bearing_deg or 180)>48 then return end
    elseif q.family~="fan" and q.family~="large" then return end
    return q.lead+(q.family=="fan" and .70 or q.family=="large" and .64 or .40)
end
return B
