-- Empirical horizontal displacements. Never substitutes for observed
-- activation, a real body collider, terrain contact or the reach test.
local data=require("orange.rey_paths")
local M={}
local function angle(x)return (x+180)%360-180 end
local function valid(p)return p and type(p.x)=="number" and type(p.z)=="number" end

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
