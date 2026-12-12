-- Great Sword wake-up. One plan per continuous sleep on the same monster.
-- The tail is often the closest part during sleep. All distances here are
-- horizontal distances from the live Head joint, never from the nearest part.
local Wake = {}
Wake.__index = Wake
local function short(name) return (name or ""):match("([%w_]+)$") end
local function wrap(a) return (a+180)%360-180 end
local function length(x,z) return math.sqrt(x*x+z*z) end
local function point(p) return p and type(p.x)=="number" and type(p.z)=="number" end
local directions = {"forward","forward_right","right","back_right","back","back_left","left","forward_left"}
local idle = {cIdle=true,cRunStop=true,cMoveStop=true,cDashStop=true,cWalkStop=true}
function Wake.loop(o)
    if o.motion_bank_id~=4 or o.sleep_active==false then return false end
    -- c72561: 3/27 -> 4/41 (sleep flag still on) -> 3/30 (awake).
    if o.motion_id==41 then return o.target_anatomy=="rey_dau" and o.sleep_active==true end
    return o.motion_id==40
end
function Wake.sleeping(o)
    local name = short(o.action_name)
    return name=="cDamageSleep" or name=="cToDamageSleepFallDown"
end
function Wake.new(config) return setmetatable({items=(config or {}).items or {}}, Wake) end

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
        sprint=d>9,duration=dt})
end

-- 9530c4: from 7.59 m the light strike still caught the sleeping jaw at
-- 6.45 m. The finisher advanced to 3.83 m relative to that same point.
-- Add ~1.4 m of clearance, leaving the heavy contact near 5.2 m.
-- An estimate only; the first actual hit is captured in hits.lua.
local START=9.0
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
    return along<=.28 and length(x,z)<=2.10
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
    local goal=r.skirt=="out" and math.min(along,-2) or 2.6
    return walk(r,o,now,hx+r.ax*goal-r.az*r.side*5.6,hz+r.az*goal+r.ax*r.side*5.6)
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
            r.line={ax=x,az=z,angle=math.deg(math.atan(r.base_x*z-r.base_z*x,r.base_x*x+r.base_z*z)),
                blocked=false,adjusted=true}
            return true
        end
    end
end
local function chain(r,o,now,a)
    local f,clip=o.hunter_action_frame or -1,o.hunter_motion_id
    if now-r.started>10 then return finish(r,"combo timeout") end
    if a=="cSpiritVerticalSlash2" or a=="cSpiritVerticalSlash" then
        r.holding=nil
        r.stage=a=="cSpiritVerticalSlash2" and "heavy" or "light"
        if f>=150 then
            -- A clean whiff can leave another full cycle. Retry once from
            -- slightly nearer only with uninterrupted sleep and hit tracking.
            if not r.retry and o.sleep_active==true and o.hit_tracking==true
                and r.baseline and o.hit_count==r.baseline and o.target_hp==r.hp
                and now-r.stable<17 and a=="cSpiritVerticalSlash2" then
                r.retry,r.first_draw,r.spacing=true,r.draw_distance,8.35
                r.started,r.charging,r.level=nil,nil,nil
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
        r={uid=uid,at=now,next_at=now,stage="settle",requests={},confirmed=0,consumed=0}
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
        if not Wake.loop(o) or (r.hp and o.target_hp and o.target_hp<r.hp-.1) then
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
        if length(dx,dz)>.78 or d>2.05 then return walk(r,o,now,dx,dz) end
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
            r.corrections=0
            r.stage="verify"
            return order(r,now,.2,"use_item",{item=kind,item_mode="place"})
        end
    end
    -- Move outward from the head, keeping the body behind it. No other
    -- attack is buffered until movement has stopped and the camera is aligned.
    fit_line(r,o)
    ax,az=r.ax,r.az
    local spacing=r.spacing or START
    local dx,dz=hx+ax*spacing,hz+az*spacing
    if math.abs(d-spacing)>.36 or length(dx,dz)>1.55 then return walk(r,o,now,dx,dz) end
    if now<(r.stop_at or 0)+.15 or not idle[a] then return wait(r) end
    -- 8c726e crossed a ramp. Head height fell to -1.26 m at 7.81 m
    -- and recovered to -.48 m a quarter second later. Assess height at
    -- the settled stance, then try one less steep line on the same side.
    if o.head_height < -1.45 or o.head_height>3.1 then
        r.steep_at=r.steep_at or now
        if now-r.steep_at<.4 then return wait(r) end
        if r.alternate or not alternate_line(r,o) then return finish(r,"steep approach") end
        return wait(r)
    end
    local yaw=wrap(o.head_bearing_deg)
    if math.abs(yaw)>4 then
        return order(r,now,.15,"turn",{degrees=math.max(-72,math.min(72,yaw))})
    end
    r.started,r.draw_distance,r.draw_yaw=now,d,yaw
    r.stage="draw"
    return order(r,now,.3,"attack",{draw_direction="forward",duration=.14})
end

return Wake
