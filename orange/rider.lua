local ReyTarget=require("orange.rey_target")
-- Stay near the assigned monster after a rescue. World displacement
-- separates the rider's own retreat from a monster that changed zones.
local Rider={}
local Beam=require("orange.beam_geometry")
local Sky=require("orange.sky_rail")
local headings={"forward","forward_right","right","back_right","back","back_left","left","forward_left"}
local steering={cPorterRideDash=true,cPorterRideRun=true,cPorterRideTurn90=true,
    cPorterRideTurn180=true,cPorterRideSplint=true,cPorterRideIdle=true,cPorterRideWalk=true}
local travel={cGlide=true,cDyingGlide=true,cSearchFly=true,cSmellSearchMaxFly=true,cSmellSearchMinFly=true,
    cGlideHightFlappingNavi=true,cGlideHightNavi=true,cDyingDash=true}
local hovering={cSearchFly=true,cSmellSearchMaxFly=true,cSmellSearchMinFly=true}
Rider.travel=travel
local function position(p)return p and type(p.x)=="number" and type(p.z)=="number" end
local function clamp(x,a,b)return math.max(a,math.min(b,x)) end

function Rider.read(c,o,now,h,move,crossing,through,recovery)
    if not o.mounted or not o.target_found or not o.target_unique_index or not o.bearing_deg
        or not ReyTarget.assigned(o) or o.target_profile~="rey_dau" or o.target_legendary~=2
        or o.damage_action or not steering[h] or not position(o.player_position)
        or not position(o.target_position) then return end
    local rescue=c.rescue
    local p,t=o.player_position,o.target_position
    local x,z=t.x-p.x,t.z-p.z
    local d=math.sqrt(x*x+z*z)
    if d<.2 then return end
    -- 96af2f L4830: hovering inside the arrival zone counted as
    -- migration until the first dive started, trapping the rider
    -- in a 16 s orbit. Require slow displacement and a fresh head.
    local ten=o.quest_asset_id=="650002" and c.config and c.config.input_backend=="gamepad"
    if c.config and c.config.input_backend=="gamepad" and (move=="cSearchFly" or ten and hovering[move])
        and o.target_airborne and (o.mount_navigating or ten) and not rescue and not crossing and not through
        and not o.in_combat and (o.health_ratio or 0)>.50 and (o.head_age or 1)<.17
        and (math.abs(o.head_bearing_deg or 180)<28 or ten and d<=16)
        and not (o.beam_risk or o.storm or o.ground_escape or o.body_attack_read_error or o.ground_sensor_error)
        and (o.body_attack_shapes or 0)==0
        and p.y and t.y and math.abs(p.y-t.y)<=5.8 and not o.item_pending and now>=(c.next_mount or 0) then
        local prev=c.hover
        if not prev or prev.uid~=o.target_unique_index or prev.owner~=o.target_object_address
            or now<=prev.at or now-prev.at>.48 then
            c.hover={at=now,x=t.x,z=t.z,uid=o.target_unique_index,owner=o.target_object_address}
        elseif now-prev.at>=(ten and .18 or .225) then
            local speed=math.sqrt((t.x-prev.x)^2+(t.z-prev.z)^2)/(now-prev.at)
            c.hover={at=now,x=t.x,z=t.z,uid=o.target_unique_index,owner=o.target_object_address}
            if (ten or d>=13) and d<=(ten and 20 or 23) and speed<=3.35 then
                o.ride_orbit={mode="land_hover",distance=d,target_speed=speed}
                return "dismount"
            end
        end
    else c.hover=nil end
    local s=c.orbit
    if s and (s.uid~=o.target_unique_index or now<s.at or now-s.at>1.25) then
        c.orbit,s=nil,nil
    end
    if travel[move] or (o.in_combat~=true and not rescue and not crossing) or d>66 then
        -- Manual steering may have disabled automatic navigation.
        -- Restore it once after a confirmed zone change, without
        -- adjusting direction on a distant ride through the map.
        c.orbit=nil
        if s and d>25 and o.mount_navigating==false then
            o.ride_orbit={mode="resume",distance=d}
            return "mount"
        end
        return
    end
    if not s then
        if not rescue and not crossing and d>33 then return end
        s={uid=o.target_unique_index,at=now,start=now,x=p.x,z=p.z,
            sign=c.side=="left" and -1 or 1,speed=0,best=d,gain=now}
        c.orbit=s
    end
    local dt=now-s.at
    if dt>.025 then
        local away=-((p.x-s.x)*x+(p.z-s.z)*z)/(d*dt)
        s.speed=.4*s.speed+.6*clamp(away,-14,14)
        s.at,s.x,s.z=now,p.x,p.z
    end
    if s.best-d>2 then s.best,s.gain=d,now end
    local hp=o.health_ratio or 0
    local elapsed=rescue and now-(rescue.riding_since or now) or 0
    -- Reserve one more pass only when the rescue has something left
    -- to verify or use. Unconfirmed GUI requests do not restore HP.
    local critical=rescue and hp<.27 and c.config and c.config.input_backend=="gamepad"
        and (o.item_pending or rescue.drink_at and now-rescue.drink_at<3.2
            or not rescue.drink_at and c.can_use and c:can_use(o,"mega_potion",now))
    local limit=critical and 8.4 or 4.2
    local hurt=rescue and hp<.45 and elapsed<limit
    local hazard=crossing or through or (o.body_attack_distance or 99)<6
    local radius=hurt and 18 or hazard and 14 or 10
    local info={age=now-s.start,distance=d,away=s.speed,goal=radius,rescue=not not rescue,crossing=crossing}
    o.ride_orbit=info
    if o.air_rail and not hurt and (not crossing or crossing=="shot") then
        local action,keys=Sky.ride(c,o,now,s.sign)
        if action then info.mode=o.air_rail.choice;return action,keys end
    end
    if not hazard and now>=(c.next_mount or 0) and math.abs((p.y or 0)-(t.y or 0))<6 then
        local punish=(recovery or 0)>145 and (o.aim_distance or 99)<13 and (o.aim_age or 1)<.18
        local brake=c.config and c.config.input_backend=="gamepad" and o.motion_bank_id==2
            and (o.motion_id==153 or o.motion_id==154) and move and move:find("Glide",1,true)
            and (o.action_frame or 0)>18 and d<=21 and (o.head_distance or 99)<17
            and (o.head_age or 1)<.175 and math.abs(o.bearing_deg)<49 and not o.ground_events
        local arriving=ten and d<=19 and s.speed< -3 and (o.aim_age or 1)<=.18
            and (o.aim_distance or 99)<15 and not o.storm and not o.ground_escape
            and not o.item_pending and not o.beam_risk and (o.body_attack_shapes or 0)==0
        if not hurt and (d<=15.5 or (d<=20 and punish) or brake or arriving) then
            info.mode="land"
            return "dismount"
        end
        if rescue and not hurt and hp<.45 and d>=16 and d<=29 then
            info.mode="recover_on_foot"
            return "dismount"
        end
    end
    if now-s.gain>3.2 and d>36 and not hazard and o.mount_navigating==false then
        c.orbit=nil
        info.mode="resume"
        return "mount"
    end
    -- Positive speed means the rider itself is going away. Lead the
    -- turn before overshooting. A far target gets a fast, inward arc.
    local predicted=d+.45*s.speed
    local angle=clamp(90-(predicted-radius)*4.4,0,122)
    if crossing then
        angle=clamp(angle,d>=26 and 57 or 82,116)
        if crossing=="wing" and d<=35 then angle=math.max(97,angle) end
    elseif not hazard and not hurt then
        angle=clamp(angle,0,42)
    end
    if s.speed>4 and d>radius+2 and not crossing then angle=math.min(36,angle) end
    -- Use an actual keyboard sector. Avoid a rounded direction that
    -- would send an already distant hunter straight away again.
    local best,score
    local ray=crossing=="shot" and Beam.ride(o,now,move)
    for i=0,7 do
        local relative=math.rad(i*45-o.bearing_deg)
        local inward=math.cos(relative)
        local value=math.cos(relative-math.rad(s.sign*angle))
        if d>=radius+3 and inward<-.05 and not (crossing=="wing" and d<=35 and inward>-.47) then value=value-2 end
        if d>radius+9 and not crossing and inward<.4 then value=value-1 end
        if crossing and math.abs(math.sin(relative))<.53 then value=value-1.2 end
        if ray then
            local arc=o.beam_risk.scores
            value=value+1.4*clamp(arc[i+1]-arc[ray+1],-4,0)
        end
        if not score or value>score then best,score=i,value end
    end
    info.mode=crossing and "cross" or hurt and "orbit" or "intercept"
    info.sector,info.side,info.inward=best,s.sign,math.cos(math.rad(best*45-o.bearing_deg))
    local yaw=o.bearing_deg+s.sign*angle
    -- Preserve the winning sector for measured beam or wing evasions.
    local smooth=not crossing and not ray and math.abs((yaw-best*45+180)%360-180)<=22.5
        and (d<radius+3 or math.cos(math.rad(angle))>=0)
    return "strafe",{direction=headings[best+1],move_yaw=smooth and yaw or nil,
        sprint=(ray~=nil and ray~=false) or (crossing=="wing" and math.abs(info.inward)<.60)
        or not hurt and d>24 and s.speed<3.5
        or ten and not hurt and not crossing and not o.item_pending and d>17.5
            and info.inward>.6 and s.speed<2.5,duration=.24}
end
return Rider
