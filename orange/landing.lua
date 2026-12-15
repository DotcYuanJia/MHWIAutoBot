-- Empirical horizontal displacements. Never substitutes for observed
-- activation, a real body collider, terrain contact or the reach test.
local data=require("orange.rey_paths")
local Target=require("orange.rey_target")
local Field=require("orange.field_route")
local Ground=require("orange.discharge")
local M={}
local function angle(x)return (x+180)%360-180 end
local function valid(p)return p and type(p.x)=="number" and type(p.z)=="number" end

-- For 650002 derive the crossing line from the current pass. The 450
-- path table below deliberately does not describe these trajectories.
local passes={cBladeGlideFromGlide=true,cToBladeGlideFromGroundAttack=true,
    cBladeGlideFromGlideToGround=true,cToBladeGlideFromGroundToGroundAttack=true,
    cBladeGlideToGround=true}
function M.observe_pass(c,o,t,m)
    o.roll_line=nil
    if not passes[m] or o.quest_asset_id~="650002" or not Target.assigned(o)
        or o.mounted or not o.target_object_address or not o.bearing_deg
        or not valid(o.target_position) or not valid(o.player_position) then
        c.pass_sample=nil
        return
    end
    local r,p,s=o.target_position,o.player_position,c.pass_sample
    local dt=s and t-s.at
    if not s or s.uid~=o.target_unique_index or s.owner~=o.target_object_address
        or s.move~=m or dt<=0 or dt>.16 then
        c.pass_sample={at=t,x=r.x,z=r.z,move=m,uid=o.target_unique_index,owner=o.target_object_address}
        return
    end
    if dt<.022 then return end
    local dx,dz=r.x-s.x,r.z-s.z
    s.x,s.z,s.at=r.x,r.z,t
    local step=math.sqrt(dx*dx+dz*dz)
    local speed=step/dt
    if speed<9 or speed>75 then s.dx,s.dz=nil,nil;return end
    dx,dz=dx/step,dz/step
    local stable=s.dx and dx*s.dx+dz*s.dz>.91
    s.dx,s.dz=dx,dz
    if not stable or o.motion_bank_id~=2 then return end
    local rx,rz=r.x-p.x,r.z-p.z
    local along=-(rx*dx+rz*dz)
    local across=rx*dz-rz*dx
    if along<2 or along>26 or math.abs(across)>10 then return end
    local cam=math.atan(rz,rx)-math.rad(o.bearing_deg)
    local right=math.deg(math.atan(dz,dx)-cam)+90
    -- Keep the selected side through a near-centre pass. The sampled
    -- root crossed the centreline by 0.42 m within a single frame.
    if not s.sign or not s.adjusted and math.abs(across)>1.45 then
        s.sign=math.abs(across)>.42 and (across>0 and 1 or -1)
            or (math.abs(angle(right))<90 and 1 or -1)
    end
    local sign=s.sign
    o.roll_line={yaw=angle(right+(sign<0 and 180 or 0)),eta=along/speed,
        speed=speed,along=along,across=across}
end

-- A "best" eight-way score can still describe a collision in every
-- direction. Keep proven escapes; for a failed pass prefer the outward
-- normal and recheck persistent discharge points after the roll.
function M.pass_roll(c,o,t,h,q)
    local s,i=o.roll_line,o.motion_id
    if not s or not q or q.uid~=o.target_unique_index or q.source~="active"
        or q.state~="intercept" or q.overlap or q.request~=o.body_attack_set
        or q.request~=q.danger_set or q.tracks~=q.total or not q.at or t<q.at or t-q.at>.065
        or q.roll and q.roll.clear or not (q.request==0 and (i==166 or i==26)
            or q.request==7 and (i==167 or i==27)) or o.beam_risk or o.storm
        or o.rail_escape or o.ground_escape or o.ground_sensor_error or o.body_attack_read_error
        or c.offset_cast or c.charge_until or o.guard_active then return end
    if s.eta>.68 or not q.entry or (q.gap or 0)<1 then return end
    local yaw=s.yaw
    if o.ground_events then
        if not o.drawn then return end
        yaw=Ground.chase_exit(o,t,yaw,0)
        if not yaw then return end
    end
    if not Field.opening_roll(o,yaw) then return end
    -- First activation can give a one-frame velocity spike. The body
    -- in 8fa389 was still 14 m away and 166 had not yet become 26.
    local old=c.pass_sample
    if (i==166 or i==167) and (q.gap or 0)>9 and (o.body_attack_distance or 0)>9
        and s.eta>.29 and (q.closing_speed or 0)>s.speed*1.75 and q.entry>.07
        and not o.ground_events and old and not old.adjusted
        and (o.move_action_enabled or h=="cAttackToWalk" or h=="cAttackToWalkLater") then
        old.adjusted=true
        s.choice="step"
        return "step",yaw
    end
    if not q.roll or not q.roll.sector or q.roll.clear~=false or not q.roll.margin
        or q.roll.margin>-.12 or math.abs(angle(q.roll.sector*45-yaw))<62 then return end
    s.choice,s.prior="cross",q.roll.sector
    return "cross",yaw
end

function M.read(o,lead)
    if not lead or o.target_profile~="rey_dau" or o.quest_id~=450 or not o.target_found
        or not o.target_unique_index or not o.motion_id or not o.motion_bank_id
        or not o.action_frame or o.action_frame<0 or o.action_frame>450
        or o.loading or not o.bearing_deg or (o.head_age or 1)>=.19
        or (o.enemy_intent and o.enemy_intent.change_requested) then return end
    local a=(o.action_name or ""):match("^app%.Em0156_00Action[%.%+](c[%w_]+)$")
    if not a then return end
    local key=string.format("%s/%d/%d/%d/%d",a,o.motion_bank_id,o.motion_id,math.floor(o.action_frame/data.width),lead)
    local path=data[key]
    if not path then return end
    local h,t,p=o.head_position,o.target_position,o.player_position
    if not valid(h) or not valid(t) or not valid(p) then return end
    local x,z=h.x-t.x,h.z-t.z
    local len=math.sqrt(x*x+z*z)
    if len<1.2 or len>30 then return end
    local rx,rz=t.x-p.x,t.z-p.z
    if rx*rx+rz*rz<.01 or rx*rx+rz*rz>45*45 then return end
    return {path=path,lead=lead,x=x/len,z=z/len,rx=rx,rz=rz,
        cam=math.atan(rz,rx)-math.rad(o.bearing_deg)}
end

local function delta(s,key)
    local v=s and s.path[key]
    if not v or v[3]<3 then return end
    return v[1]*s.x-v[2]*s.z,v[1]*s.z+v[2]*s.x,v[3]
end

function M.horizon(o,h)
    if o.drawn==false then return 62 end
    if h=="cVerticalSlash" or h=="cTackle" then return 196 end
    if h~="cStrongVerticalSlash" and o.drawn then return 125 end
end

function M.point(s,part)
    local dx,dz,n=delta(s,part.kind)
    if not dx then return end
    local dir=s.cam+math.rad(part.bearing_deg)
    local x=part.forward*part.forward+part.lateral*part.lateral
    local length=math.sqrt(x)
    local fx,fz=length*math.cos(dir)+dx,length*math.sin(dir)+dz
    local heading=angle(math.deg(math.atan(fz,fx)-s.cam))
    local change=angle(heading-part.bearing_deg)
    local rel=math.rad(part.relative+change)
    local gap=math.sqrt(fx*fx+fz*fz)
    local side,forward=gap*math.sin(rel),gap*math.cos(rel)
    return {seconds=s.lead/100,n=n,bearing=heading,change=change,gap=gap,
        lateral=side,forward=forward,travel=math.sqrt(dx*dx+dz*dz),
        aligned=math.abs(side)<=2.25 and forward>=0 and forward<=part.limit,
        leaving=math.abs(side)>2.85 or forward<-.6 or forward>part.limit+.75}
end

function M.draw_angle(s)
    local p=s and s.prediction
    if not p or p.seconds~=.62 or not s.reachable or p.travel>3 or p.gap>5.95
        or math.abs(p.change)>26 or p.gap<1.2 then return end
    local old=math.floor((s.bearing_deg+22.5)/45)*45
    local new=math.floor((p.bearing+22.5)/45)*45
    if math.abs(angle(new-old))~=45 or math.abs(angle(s.bearing_deg-new))>32
        or math.abs(angle(p.bearing-new))+8>=math.abs(angle(p.bearing-old)) then return end
    return p.bearing
end

-- Apply some lead to the *approach*, where there is still time to
-- re-sample the target. Actual attack reach always uses the live joint.
function M.approach(o,part)
    if o.drawn~=false or o.mounted~=false or not part or part.reachable
        or o.move_action_enabled==false or o.prone or o.damage_action or o.wakeup
        or o.rail_escape or o.ground_escape or (o.body_attack_shapes or 0)>0
        or (o.aim_age or 1)>.18 or (o.aim_candidate_uid and o.aim_candidate_uid~=o.target_unique_index) then return end
    local len=math.sqrt(part.forward^2+part.lateral^2)
    if len<5.3 or len>15.5 then return end
    local path=M.read(o,62)
    local p=M.point(path,part)
    if not p or p.travel>=4.5 or p.gap<3 or math.abs(p.change)<3 or math.abs(p.change)>42 then return end
    local shift=math.max(-16,math.min(16,.68*p.change))
    local yaw=angle(part.bearing_deg+shift)
    o.approach_prediction={part=part.kind,now=part.bearing_deg,lead=p.bearing,chosen=yaw,seconds=p.seconds,n=p.n}
    return yaw
end

-- Choose the escape normal on the hunter's own side of an approaching
-- pass. Ignore tangential/outgoing motion and nearly symmetric choices.
function M.cross(o)
    local s=M.read(o,26)
    local dx,dz,n=delta(s,"root")
    if not dx or dx*dx+dz*dz<1.2^2 then
        s=M.read(o,62)
        dx,dz,n=delta(s,"root")
    end
    if not dx then return end
    local travel=math.sqrt(dx*dx+dz*dz)
    if travel<1.2 then return end
    local along=-(s.rx*dx+s.rz*dz)/travel
    local across=(-s.rz*dx+s.rx*dz)/travel
    local yaw=angle(math.deg(math.atan(dz,dx)-s.cam)+(across>0 and 90 or -90))
    if along<=0 or along>travel+7 or math.abs(across)<.45 or math.abs(across)>10
        or math.abs(angle(yaw-o.bearing_deg))<60 then return end
    o.glide_path={yaw=yaw,seconds=s.lead/100,n=n,along=along,across=across,
        relative_x=s.rx+dx,relative_z=s.rz+dz}
    return yaw
end
return M
