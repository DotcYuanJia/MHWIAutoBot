local ReyTarget=require("orange.rey_target")
-- Great Sword wake-up. One plan per continuous sleep on the same monster.
-- The tail is often the closest part during sleep. All distances here are
-- horizontal distances from the live Head joint, never from the nearest part.
local Wake = {}
local WakeLine = require("orange.wake_line")
Wake.__index = Wake
local function short(name) return (name or ""):match("([%w_]+)$") end
local function wrap(a) return (a+180)%360-180 end
local function length(x,z) return math.sqrt(x*x+z*z) end
local function point(p) return p and type(p.x)=="number" and type(p.z)=="number" end
local directions = {"forward","forward_right","right","back_right","back","back_left","left","forward_left"}
local idle = {cIdle=true,cRunStop=true,cMoveStop=true,cDashStop=true,cWalkStop=true}
-- Natural nest sleep has get_IsSleep=false, get_IsSleepSelf=true.
-- Enter only after the Seikret delivered us to the actual body. A
-- distant sighting of 4/41 must never consume the approach budget.
local function nest(o)
    return ReyTarget.assigned(o) and o.target_id==23 and o.target_anatomy=="rey_dau" and o.target_legendary==2
        and o.target_found and o.target_unique_index and short(o.action_name)=="cSleep" and o.sleep_self==true
        and o.motion_bank_id==4 and o.motion_id==41 and o.mounted==false and (o.distance or 99)<=21
end
function Wake.loop(o)
    if nest(o) then return true end
    if o.motion_bank_id~=4 or o.sleep_active==false then return false end
    -- c72561: 3/27 -> 4/41 (sleep flag still on) -> 3/30 (awake).
    if o.motion_id==41 then return o.target_anatomy=="rey_dau" and o.sleep_active==true end
    return o.motion_id==40
end
function Wake.sleeping(o)
    local name = short(o.action_name)
    return name=="cDamageSleep" or name=="cToDamageSleepFallDown" or nest(o)
end
function Wake.dismount(o,a)
    -- be0595 L11984. Auto-route had halted 16.7 m from the root. The
    -- sleeping target kept regenerating while waiting for a 13 m stop.
    return a=="cPorterRideIdle" and o.mounted==true and not o.item_pending
        and o.move_action_enabled==true and o.target_found and o.target_unique_index
        and ReyTarget.assigned(o) and o.target_id==23 and o.target_legendary==2 and o.target_anatomy=="rey_dau"
        and o.weapon_type==0 and o.sleep_self==true and short(o.action_name)=="cSleep"
        and o.motion_bank_id==4 and o.motion_id==41 and (o.distance or 99)<=18.5
        and point(o.head_position) and (o.head_age or 1)<=.17 and math.abs(o.head_height or 99)<=5.5
end
function Wake.new(config)
    return setmetatable({items=(config or {}).items or {},pad=config and config.input_backend=="gamepad"},Wake)
end

local function order(r,now,delay,action,fields)
    r.next_at=now+delay
    fields=fields or {}
    fields.action=action
    return fields, "sleep: "..r.stage
end
local function wait(r) return nil, "sleep: "..r.stage end
local function finish(r,why)
    r.done,r.result=true,why
    r.stage="finished"
    if r.holding then
        r.holding=nil
        return {action="release"}, "interrupt wake charge"
    end
end
local function bomb(self,o)
    for _,k in ipairs({"mega_barrel_bomb","large_barrel_bomb"}) do
        if self.items[k]~=false and ((o.inventory or {})[k] or 0)>0 then return k end
    end
end
local function placed(r,o,now)
    local q=r.request
    if not q then return end
    if q.selection_cancelled or (not q.barrel_input_at and now-q.at>7.5) then
        r.request=nil
        r.skip=q.selection_cancelled or "item selection timeout"
        r.stage="space"
        return
    end
    if not q.barrel_input_at then return end
    local elapsed=now-q.barrel_input_at
    if short(o.hunter_action_name)=="cUseItemBarrelBombL" then q.animation=true end
    local n=(o.inventory or {})[q.kind]
    if n and n < q.before and not q.consumed then
        q.consumed=true
        r.consumed=r.consumed+1
    end
    for _,e in ipairs(o.barrel_entities or {}) do
        if e.kind==q.kind and e.uid and not q.known[tostring(e.uid)] and not q.uid then
            q.uid=e.uid
            r.confirmed=r.confirmed+1
        end
    end
    -- Neither item acceptance nor an animation proves an owned barrel.
    if (q.uid or q.consumed) and elapsed>=1.15 and not o.item_pending then
        r.request=nil
        r.stage="place"
    elseif not o.item_pending and elapsed>4.4 then
        r.request=nil
        r.skip="no placement feedback"
        r.stage="space"
    end
end

-- Walk toward a world-space waypoint while preserving the camera bearing.
-- Avoid running through the last metre or rolling a barrel while moving.
local function walk(r,o,now,dx,dz)
    local p,h=o.player_position,o.head_position
    local hx,hz=h.x-p.x,h.z-p.z
    local yaw=o.head_bearing_deg+math.deg(math.atan(hx*dz-hz*dx,hx*dx+hz*dz))
    local d=length(dx,dz)
    local dt=math.min(.36,math.max(.055,(d-.32)/5.5))
    r.stop_at=now+dt+.18
    return order(r,now,dt*.78,"strafe",{direction=directions[math.floor((yaw+22.5)/45)%8+1],
        move_yaw=yaw,stick=d<1.25 and .65 or d<2.2 and .83 or 1,
        sprint=d>9,duration=dt})
end

-- 9530c4: from 7.59 m the light strike still caught the sleeping jaw at
-- 6.45 m. The finisher advanced to 3.83 m relative to that same point.
-- Add ~1.4 m of clearance, leaving the heavy contact near 5.2 m.
-- An estimate only; the first actual hit is captured in hits.lua.
local START=9.0
-- Both Xbox light hits on R_Horn1 were on uphill lines (+2.35 m and
-- +2.45 m at draw). Use horizontal clearance to the near horn as well
-- as Head. Freeze the allowance once settled to avoid oscillation.
function Wake.pad_spacing(r,o)
    if r.retry or r.spacing or o.target_anatomy~="rey_dau" then return end
    local h,p=o.head_position,o.player_position
    if not (point(h) and point(p) and r.ax and r.az and o.head_height and (o.head_age or 1)<.18)
        or length(p.x-h.x,p.z-h.z)<7.5 then return end
    local near,cross=0,99
    for _,q in ipairs(o.horn_points or {}) do
        local v=q.pos
        if point(v) and (q.name=="L_Horn1" or q.name=="R_Horn1") then
            local x,z=v.x-h.x,v.z-h.z
            local a=x*r.ax+z*r.az
            local side=math.abs(x*r.az-z*r.ax)
            if a>near and a<=4.6 and side<2.4 then near,cross=a,side end
        end
    end
    local rise=math.min(.58,math.max(0,(o.head_height-1.4)*.68))
    -- 7d5a01 L1116 s: a low horn projected 1.27 m forward and was
    -- almost on the blade centreline. Do not change the successful
    -- low approach where the near horn was 0.40 m off the line.
    if o.head_height<-.87 and near>1.10 and cross<.26 then rise=math.max(rise,.74) end
    local margin=math.min(.83,rise+math.max(0,near-1.2)*.18)
    if margin>.09 then
        r.spacing,r.horn_projection,r.slope_height,r.horn_lateral=START+margin,near,o.head_height,cross
    end
end
-- Barrel placement is relative to the hunter's facing. In 9530c4 the
-- hunter coasted forward during cRunStop and the first barrel ended up
-- 2.53 m in front of Head. Predict the drop before using the item bar.
local function drop_clear(r,o,hx,hz,d)
    if not o.head_facing_bearing_deg or d<.1 then return true end
    local a=math.rad(-o.head_facing_bearing_deg)
    local x=-hx+1.25*(hx*math.cos(a)-hz*math.sin(a))/d
    local z=-hz+1.25*(hz*math.cos(a)+hx*math.sin(a))/d
    local along=x*r.ax+z*r.az
    r.predicted_drop=along
    local radius=length(x,z)
    return along<=.28 and radius<=2.10,along,radius
end

-- ca85c7 L4276..4377: a passable drop 0.8 m from Head was blocked by
-- oscillating around an exact walk waypoint for ten seconds. Accept a
-- wider stance only if the actual projected drop is on the far side.
local function settled_drop(r,o,now,hx,hz,d,error)
    if not ReyTarget.assigned(o) or o.target_id~=23 or o.target_legendary~=2 or o.motion_id~=41
        or d>2.05 or d<.8 or error>1.14 or (o.head_age or 1)>.16 or o.barrel_can_place~=true
        or not o.head_facing_bearing_deg or o.head_height< -1 or o.head_height>3 then return false end
    local clear,along,radius=drop_clear(r,o,hx,hz,d)
    if not clear then return false end
    if along<=.06 and radius<=1.55 and d<=2.00 then
        r.settle_until=now+.64
        return true
    end
    return r.settle_until and now<r.settle_until and radius<1.86
end

-- A loss of target HP does not by itself imply a wake. At ca85c7 L2132
-- an uncredited 300 was followed by a further 1.4 s of sleeping 4/41.
-- Stop placement and recheck the real loop before committing any input.
local function recheck_sleep(r,o,t)
    if r.started or r.nest or not ReyTarget.assigned(o) or o.target_id~=23 or o.target_legendary~=2
        or o.motion_bank_id~=4 or o.motion_id~=41 or o.sleep_active~=true or not o.target_found
        or not o.hit_tracking or not r.baseline or o.hit_count~=r.baseline
        or not o.target_hp or o.target_hp<=0 or not r.hp then return false end
    local q=r.uncredited
    if not q then
        q={at=t,hp=o.target_hp,loss=r.hp-o.target_hp}
        r.uncredited=q
    end
    if q.resumed or t-q.at>.65 or math.abs(o.target_hp-q.hp)>.1 then return false end
    if t-q.at<.27 then return true end
    q.resumed=t
    r.hp=q.hp
    if r.request and not r.request.barrel_input_at then
        r.request,r.skip,r.stage=nil,"uncredited damage while selecting","space"
    end
    return true
end

-- Choose a line from outside the head. Reject a barrel on the near
-- half of the blade path. Rear barrels can be hit after head contact.
local function fit_line(r,o)
    if r.line or r.confirmed==0 then return end
    local h=o.head_position
    local points={}
    for _,b in ipairs(o.barrel_entities or {}) do
        if point(b.position) then
            points[#points+1]={x=b.position.x-h.x,z=b.position.z-h.z}
        end
    end
    if #points<r.confirmed then return end
    local best
    for angle=-65,65,5 do
        local t=math.rad(angle)
        local ax=r.ax*math.cos(t)-r.az*math.sin(t)
        local az=r.ax*math.sin(t)+r.az*math.cos(t)
        local score=math.abs(angle)*.025
        local blocked=false
        for _,b in ipairs(points) do
            local near=ax*b.x+az*b.z
            local side=math.abs(ax*b.z-az*b.x)
            if near>.3 and side<1.85 then
                score=score+100+near*5+(1.85-side)*6
                blocked=true
            elseif near>0 then
                score=score+math.max(0,2.25-side)*5
            else
                score=score+math.max(0,side-1.1)
            end
        end
        if not best or best.score>score then
            best={score=score,angle=angle,ax=ax,az=az,blocked=blocked}
        end
    end
    r.line=best
    r.ax,r.az=best.ax,best.az
end

-- A straight waypoint from behind the skull can run into the sleeping
-- body for the entire budget. Work around the near side of the neck.
local function skirt(r,o,now,hx,hz)
    if o.target_anatomy~="rey_dau" or r.line or r.retry or r.confirmed>0 then return end
    local along=-(hx*r.ax+hz*r.az)
    local side=(hx*r.az-hz*r.ax)*r.side
    if not r.skirt and along< -2 and math.abs(side)<4.5 then r.skirt="out" end
    if not r.skirt or r.skirt=="clear" then return end
    if along>=1.5 then r.skirt="clear";return end
    if side>=4.35 then r.skirt="around" end
    -- e67c96 L2450: the skull stayed 2.4m to the side but the
    -- outside waypoint was pinned against the wall for 18 seconds.
    -- After real movement stops, follow the head axis along the wall,
    -- then try the opposite route once. No switch around placed barrels.
    local p=o.player_position
    local s=r.detour
    if not s or s.phase~=r.skirt or length(p.x-s.x,p.z-s.z)>.70 then
        r.detour={x=p.x,z=p.z,at=now,phase=r.skirt}
    elseif now-s.at>=1.04 and (o.move_action_enabled~=false or short(o.hunter_action_name)=="cRun") then
        if r.skirt~="along" and side>=1.65 then
            r.skirt,r.wall_side="along",math.min(4.2,side+.28)
        elseif not r.switched and #r.requests==0 then
            r.side,r.skirt,r.switched=-r.side,"out",true
            side=-side
        else
            r.skirt,r.skip="clear","blocked neck detour"
            r.stage="space"
            return
        end
        r.detour={x=p.x,z=p.z,at=now,phase=r.skirt}
    end
    local goal=r.skirt=="out" and math.min(along,-2) or 2.6
    local offset=r.skirt=="along" and r.wall_side or 5.6
    return walk(r,o,now,hx+r.ax*goal-r.az*r.side*offset,hz+r.az*goal+r.ax*r.side*offset)
end

-- On 0c9c62 a barrel was already verified but the hunter stood 1.77 m
-- above the head. Try one neighboring approach without crossing a barrel.
local function alternate_line(r,o)
    local head=o.head_position
    local barrels=o.barrel_entities or {}
    if r.confirmed>0 and #barrels<r.confirmed then return end
    for _,degrees in ipairs({25,-25,40,-40}) do
        local a=math.rad(degrees*r.side)
        local x,z=r.ax*math.cos(a)-r.az*math.sin(a),r.ax*math.sin(a)+r.az*math.cos(a)
        local safe=x*r.base_x+z*r.base_z>=.42
        for _,b in ipairs(barrels) do
            if not point(b.position) then safe=false;break end
            local dx,dz=b.position.x-head.x,b.position.z-head.z
            if dx*x+dz*z>.30 and math.abs(dx*z-dz*x)<1.85 then safe=false;break end
        end
        if safe then
            r.ax,r.az,r.alternate,r.steep_at=x,z,true,nil
            -- The second stance is a new blade line. Do not inherit the
            -- first slope's rejected pivot or its near-horn allowance.
            r.pivot,r.pivot_checked,r.straight_spacing,r.final_check=nil,nil,nil,nil
            r.spacing,r.slope_height,r.horn_projection,r.horn_lateral=nil,nil,nil,nil
            r.line={ax=x,az=z,angle=math.deg(math.atan(r.base_x*z-r.base_z*x,r.base_x*x+r.base_z*z)),
                blocked=false,adjusted=true}
            return true
        end
    end
end
-- Score a diagonal blade line, leaving the camera on the sleeping head.
-- The first three contacts must avoid both horns and the placed barrels.
-- A new camera target is latched only after the small 248 hit has ended.
local PIVOT_RANGE=8.02
function Wake.flank(r,o,ux,uz,actual_range)
    local h=o.head_position
    if r.retry or r.alternate and not (r.line and r.line.adjusted) or not h
        or not o.head_height or o.head_height< -1.46
        or o.head_height>1.72 or not ReyTarget.assigned(o) or o.target_id~=23 or o.target_legendary~=2
        or not o.target_found or o.motion_bank_id~=4 or o.motion_id~=41
        or (o.head_age or 1)>.16 or not point(o.target_position) then return end
    -- be0595 L5957..58. A -30 degree draw from 8.63 m still caught
    -- R_Horn1 with a lateral separation of 4.2 m. Bound the swept blade
    -- and the joint together. This is not the radius of a single horn.
    local points={{x=0,z=0,r=4.93},{x=o.target_position.x-h.x,z=o.target_position.z-h.z,r=4.10}}
    local horns=0
    for _,q in ipairs(o.horn_points or {}) do
        if (q.name=="L_Horn1" or q.name=="R_Horn1") and point(q.pos) then
            points[#points+1]={x=q.pos.x-h.x,z=q.pos.z-h.z,r=4.56}
            horns=horns+1
        end
    end
    if horns<2 then return end
    -- 32add4 L5740: after changing sides on a slope, a wing claw was
    -- the first contact. Keep the nearer wing out of the diagonal arc.
    local outset=actual_range or PIVOT_RANGE-.19
    local function wing(x,z)
        if length(x+ux*outset,z+uz*outset)<=10.15 then
            points[#points+1]={x=x,z=z,r=2.85}
        end
    end
    for _,q in ipairs(o.sleep_wings or {}) do
        if point(q.a) and point(q.b) then
            local n=math.max(1,math.min(16,math.ceil(length(q.b.x-q.a.x,q.b.z-q.a.z)/.7)))
            for k=0,n do
                wing(q.a.x+(q.b.x-q.a.x)*k/n-h.x,q.a.z+(q.b.z-q.a.z)*k/n-h.z)
            end
        end
    end
    if o.aim_candidate_uid==o.target_unique_index and point(o.player_position) and o.head_bearing_deg then
        local hx,hz=h.x-o.player_position.x,h.z-o.player_position.z
        local camera=math.atan(hz,hx)-math.rad(o.head_bearing_deg)
        for _,v in ipairs(o.aim_candidates or {}) do
            if (v.kind=="left_wing" or v.kind=="right_wing") and v.bearing_deg and v.height
                and v.distance and (v.age or 1)<=.18 and math.abs(v.height)<=3.6 then
                local a=camera+math.rad(v.bearing_deg)
                local d=math.sqrt(math.max(0,v.distance^2-v.height^2))
                wing(d*math.cos(a)-hx,d*math.sin(a)-hz)
            end
        end
    end
    local barrels=0
    for _,b in ipairs(o.barrel_entities or {}) do
        if point(b.position) then
            points[#points+1]={x=b.position.x-h.x,z=b.position.z-h.z,r=2.90}
            barrels=barrels+1
        end
    end
    if barrels<(r.confirmed or 0) then return end
    local best
    for _,degrees in ipairs({56,-56,62,-62,68,-68,74,-74}) do
        local a=math.rad(degrees)
        local x,z=ux*math.cos(a)-uz*math.sin(a),ux*math.sin(a)+uz*math.cos(a)
        local gap=99
        for _,q in ipairs(points) do
            local dx,dz=q.x+ux*outset,q.z+uz*outset
            local along=math.min(9.6,math.max(0,dx*x+dz*z))
            gap=math.min(gap,length(dx-along*x,dz-along*z)-q.r)
        end
        -- f44 is about 1.2 m into 248. The remaining translation after
        -- turning is about 2.1 m. Favor a final range near 5.5 m (ca85c7).
        local radius=length(outset-1.2*math.cos(a),1.2*math.sin(a))
        local finish=radius-2.1
        local value=math.min(1.66,gap)-math.abs(degrees)*.018-math.abs(finish-5.46)*.40
        if gap>.80 and (not best or value>best.value) then
            best={angle=degrees,margin=gap,value=value,final_range=finish}
        end
    end
    return best
end

-- In 32add4 the final blade was looking within 2.5 degrees of the
-- centre, but the first contact was part 1 instead of head part 0.
-- Use the nearer horn when the centreline would pass beside it.
local function horn_yaw(r,o)
    local p,h=o.player_position,o.head_position
    if not point(p) or not point(h) or (o.head_age or 1)>.145
        or (r.confirmed or 0)>#(o.barrel_entities or {}) then return 0 end
    local x,z=h.x-p.x,h.z-p.z
    local d=length(x,z)
    if d<3.6 or d>9.8 then return 0 end
    local ux,uz=x/d,z/d
    local best,delta
    for _,q in ipairs(o.horn_points or {}) do
        if point(q.pos) and (q.name=="L_Horn1" or q.name=="R_Horn1") then
            local dx,dz=q.pos.x-h.x,q.pos.z-h.z
            local near,side=-(dx*ux+dz*uz),ux*dz-uz*dx
            if near>=.34 and near<2.75 and math.abs(side)>=.63 and math.abs(side)<=1.86
                and (not r.pivot.horn or q.name==r.pivot.horn)
                and (not best or near>best.near) then
                best={near=near,name=q.name,side=side}
                delta=math.atan(.78*side,d-near*.78)
            end
        end
    end
    if not best then return 0 end
    local a=math.max(-.21,math.min(.21,delta))
    local ax,az=ux*math.cos(a)-uz*math.sin(a),uz*math.cos(a)+ux*math.sin(a)
    for _,v in ipairs(o.barrel_entities or {}) do
        if not point(v.position) then return 0 end
        local xx,zz=v.position.x-p.x,v.position.z-p.z
        if xx*ax+zz*az<d-.78*best.near+.38 and math.abs(xx*az-zz*ax)<1.85 then return 0 end
    end
    r.pivot.horn=best.name
    return math.deg(a)
end

local function return_to_head(r,o,t,a,f)
    local plan=r.pivot
    if not plan or o.hunter_motion_bank_id~=20 or o.hunter_motion_id~=248 or f<0 or f>106
        or not o.drawn or not o.head_bearing_deg or not o.head_facing_bearing_deg
        or (o.head_age or 1)>.18 or o.slinger_aim_active or not o.hit_tracking
        or r.baseline~=o.hit_count or o.target_unique_index~=r.uid then return end
    if f<44 then
        plan.light_angle=o.head_facing_bearing_deg
        plan.light_yaw=o.head_bearing_deg
        return
    end
    plan.heavy_angle=o.head_facing_bearing_deg
    if f>=97 or f<(plan.frame or 0) or t<(plan.next or 0) then return end
    plan.bias=horn_yaw(r,o)
    local yaw=wrap(o.head_bearing_deg+plan.bias)
    if math.abs(yaw)>108 then return end
    plan.frame,plan.next=f,t+.051
    plan.start=plan.start or f
    plan.orders=(plan.orders or 0)+1
    local steer=math.abs(yaw)<1.8 and 0 or math.max(-32,math.min(32,yaw*.78))
    return {action="blade_aim",track_blade=true,blade_yaw=steer,wake_turn=true},"sleep: turn heavy strike to head"
end

local function chain(r,o,now,a)
    local f,clip=o.hunter_action_frame or -1,o.hunter_motion_id
    if now-r.started>10 then return finish(r,"combo timeout") end
    if a=="cSpiritVerticalSlash2" or a=="cSpiritVerticalSlash" then
        r.holding=nil
        r.stage=a=="cSpiritVerticalSlash2" and "heavy" or "light"
        local aim,note=return_to_head(r,o,now,a,f)
        if note then return aim,note end
        if f>=150 then
            -- A clean whiff can leave another full cycle. Retry once from
            -- slightly nearer only with uninterrupted sleep and hit tracking.
            if not r.retry and (o.sleep_active==true or nest(o)) and o.hit_tracking==true
                and r.baseline and o.hit_count==r.baseline and o.target_hp==r.hp
                and now-r.stable<17 and a=="cSpiritVerticalSlash2" then
                r.retry,r.first_draw,r.spacing=true,r.draw_distance,r.pivot and math.max(9.68,r.straight_spacing or 0) or 8.35
                r.started,r.charging,r.level,r.pivot=nil,nil,nil,nil
                r.stage="space"
                return order(r,now,.3,"sheathe",{duration=.22})
            end
            return finish(r,"finisher missed")
        end
        return wait(r)
    end
    if r.holding and a=="cSpiritCharge" then
        r.charging=r.charging or now
        r.stage="charging"
        local rate=math.max(.5,o.charge_time_rate or 1)
        if o.max_charge==true or (o.charge_level or 0)>=3 or now-r.charging>=2.38/rate
            or now-r.holding>=2.78 then
            r.holding=nil
            r.level=o.charge_level
            r.stage="release"
            return order(r,now,.25,"release")
        end
    elseif now>=r.next_at and o.hunter_motion_bank_id==20 and not r.holding then
        if a=="cVerticalSlash" and clip==213 and f>=36.4 and f<=105 and r.stage=="draw" then
            r.stage="strong"
            return order(r,now,.25,"attack")
        elseif a=="cStrongVerticalSlash" and clip==237 and f>=54 and f<=115 and r.stage=="strong" then
            r.stage="spirit"
            r.holding=now
            return order(r,now,.25,"charge",{duration=2.9})
        end
    end
    if (idle[a] and now-r.started>.7) or (r.holding and now-r.holding>3) then
        return finish(r,"combo interrupted")
    end
    return wait(r)
end

function Wake:step(o,now,a)
    local r=self.run
    local sleeping=Wake.sleeping(o)
    local uid=o.target_unique_index
    if r and (r.uid~=uid or not sleeping) then
        self.run=nil
        if not r.done then
            local hit = o.sleep_first_hit
            local contact=hit and r.baseline and hit.index==r.baseline+1 and r.stable and hit.at>=r.stable
            local intent,why=finish(r,r.uid~=uid and "target changed" or contact and "hunter contact" or "woke early")
            if r.uid==uid then o.wakeup=r end
            return intent,why
        end
        return
    end
    if not sleeping or not uid or o.weapon_type~=0 or not o.target_anatomy then return end
    if not r then
        r={uid=uid,at=now,next_at=now,stage="settle",requests={},confirmed=0,consumed=0,nest=nest(o) or nil}
        self.run=r
        o.wakeup=r
        return order(r,now,.09,"release")
    end
    o.wakeup=r
    if r.done then return end
    if not r.stable and Wake.loop(o) then
        r.stable,r.baseline,r.hp=now,o.hit_count,o.target_hp
        r.stage="place"
    end
    if r.stable then
        if r.baseline and o.hit_count and o.hit_count>r.baseline then
            return finish(r,"hunter contact")
        end
        if not Wake.loop(o) then return finish(r,"sleep disturbed") end
        if r.hp and o.target_hp and o.target_hp<r.hp-.1 then
            if self.pad and recheck_sleep(r,o,now) then return wait(r) end
            return finish(r,"sleep disturbed")
        end
        if now-r.stable>29 then return finish(r,"sleep budget") end
    elseif now-r.at>8 then return finish(r,"no sleep loop") end
    if r.started then return chain(r,o,now,a) end
    if r.request then placed(r,o,now) end
    if now<r.next_at or r.request then return wait(r) end
    if o.mounted then return order(r,now,1,"dismount") end
    if o.drawn then
        if o.focus_active or a=="cAimIdle" then return order(r,now,.55,"focus") end
        if a=="cWpOff" or a=="cWpMoveOff" then return wait(r) end
        return order(r,now,.38,"sheathe",{duration=.25})
    end
    if not r.stable or o.drawn~=false then return wait(r) end
    local h,p,t=o.head_position,o.player_position,o.target_position
    if not point(h) or not point(p) or not point(t) or (o.head_age or 1)>.18
        or not o.head_bearing_deg or not o.head_height then
        r.lost_at=r.lost_at or now
        if now-r.lost_at>1.2 then return finish(r,"no reliable head") end
        return wait(r)
    end
    r.lost_at=nil
    local hx,hz=h.x-p.x,h.z-p.z
    local d=length(hx,hz)
    if not r.ax then
        local x,z=h.x-t.x,h.z-t.z
        local n=length(x,z)
        if n<1 then return finish(r,"uncertain head axis") end
        r.ax,r.az=x/n,z/n
        r.base_x,r.base_z=r.ax,r.az
        r.side=(x*hz-z*hx)>0 and -1 or 1
    end
    local ax,az=r.ax,r.az
    if now-r.stable>(r.retry and 22 or 21) then return finish(r,"position timeout") end
    local kind=bomb(self,o)
    if r.stage=="place" and (not kind or #r.requests>=2 or (o.barrel_owned_count or 0)>=2
        or now-r.stable>13) then
        r.stage="space"
        if not kind and #r.requests==0 then r.skip="no barrel in pouch" end
    end
    local detour,desc=skirt(r,o,now,hx,hz)
    if detour then return detour,desc end
    if r.stage=="place" then
        -- Offset to the side of the jaw, clear of the incoming blade.
        local dx,dz=hx-az*r.side*1.15,hz+ax*r.side*1.15
        local gap=length(dx,dz)
        if (gap>.78 or d>2.05) and not (self.pad and settled_drop(r,o,now,hx,hz,d,gap)) then
            return walk(r,o,now,dx,dz)
        end
        if now<(r.stop_at or 0) or not idle[a] or o.item_pending then return wait(r) end
        if r.stop_at and now<r.stop_at+.32 then return wait(r) end
        if not drop_clear(r,o,hx,hz,d) then
            -- A short step toward the neck turns the hunter away from
            -- the intended incoming path without changing the camera.
            if (r.corrections or 0)<3 then
                r.corrections=(r.corrections or 0)+1
                return walk(r,o,now,-ax*.83,-az*.83)
            end
            r.skip="unsafe barrel line"
            r.stage="space"
        elseif o.barrel_can_place~=true then
            r.blocked=r.blocked or now
            if now-r.blocked<1.1 then return wait(r) end
            r.skip="placement unavailable"
            r.stage="space"
        else
            local q={at=now,kind=kind,before=o.inventory[kind],known={}}
            for _,e in ipairs(o.barrel_entities or {}) do if e.uid then q.known[tostring(e.uid)]=true end end
            r.requests[#r.requests+1]=q
            r.request=q
            r.blocked=nil
            r.settle_until=nil
            r.corrections=0
            r.stage="verify"
            return order(r,now,.2,"use_item",{item=kind,item_mode="place"})
        end
    end
    -- Move outward from the head, keeping the body behind it. No other
    -- attack is buffered until movement has stopped and the camera is aligned.
    fit_line(r,o)
    if self.pad then
        local x,z,way=WakeLine.step(r,o,now,hx,hz,d,a)
        if way=="around" then return walk(r,o,now,x,z) end
        if way=="blocked" then return finish(r,"blocked wake line") end
        if way=="replan" then return wait(r) end
    end
    ax,az=r.ax,r.az
    if self.pad then Wake.pad_spacing(r,o) end
    if self.pad and not r.pivot and d>=7.5 and not r.retry and (not r.pivot_checked
        or not r.final_check and idle[a] and d>=8.45 and now>=(r.stop_at or 0)+.1) then
        if r.pivot_checked then r.final_check=true end
        r.pivot_checked=true
        r.pivot=Wake.flank(r,o,-ax,-az)
        if r.pivot then
            r.straight_spacing=r.spacing or START
            r.spacing=PIVOT_RANGE
        end
    end
    if r.pivot and (o.head_height< -1.46 or o.head_height>1.72)
        and idle[a] and now>=(r.stop_at or 0)+.10 then
        r.spacing,r.pivot=r.straight_spacing,nil
    end
    local spacing=r.spacing or START
    local dx,dz=hx+ax*spacing,hz+az*spacing
    local short=r.pivot and .19 or self.pad and r.slope_height and not r.retry and .12 or .36
    local far=self.pad and (r.pivot or r.slope_height) and .245 or .36
    if d<spacing-short or d>spacing+far or length(dx,dz)>1.55 then return walk(r,o,now,dx,dz) end
    if now<(r.stop_at or 0)+.15 or not idle[a] then return wait(r) end
    -- 8c726e crossed a ramp. Head height fell to -1.26 m at 7.81 m
    -- and recovered to -.48 m a quarter second later. Assess height at
    -- the settled stance, then try one less steep line on the same side.
    if o.head_height < -1.45 or o.head_height>3.1 then
        r.steep_at=r.steep_at or now
        if now-r.steep_at<.4 then return wait(r) end
        -- a8f64d: at the first settled stance the jaw was already
        -- 3.6 m above us. The alternate rose to 4.5 m and cost 5 s.
        -- Keep the barrels and let the closer draw use their opening.
        if self.pad and ReyTarget.assigned(o) and o.target_id==23 and o.target_legendary==2
            and o.head_height>3.45 and r.confirmed>0 then
            r.steep_height=o.head_height
            return finish(r,"steep approach")
        end
        if r.alternate or not alternate_line(r,o) then return finish(r,"steep approach") end
        return wait(r)
    end
    r.steep_at=nil
    local yaw=wrap(o.head_bearing_deg)
    if math.abs(yaw)>4 then
        return order(r,now,.15,"turn",{degrees=math.max(-72,math.min(72,yaw))})
    end
    if r.pivot then
        -- Re-evaluate from the actual stance. A sliding hunter or a
        -- newly observed barrel can invalidate the planned diagonal.
        local updated=Wake.flank(r,o,hx/d,hz/d,d)
        if not updated then
            r.spacing,r.pivot=r.straight_spacing,nil
            return wait(r)
        end
        r.pivot=updated
        yaw=wrap(yaw+updated.angle)
    end
    r.started,r.draw_distance,r.draw_yaw=now,d,yaw
    r.stage="draw"
    return order(r,now,.3,"attack",{draw_direction="forward",draw_yaw=yaw,duration=.14})
end

return Wake
