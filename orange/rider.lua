-- Stay near the assigned monster after a rescue. World displacement
-- separates the rider's own retreat from a monster that changed zones.
local Rider={}
local Beam=require("orange.beam_geometry")
local headings={"forward","forward_right","right","back_right","back","back_left","left","forward_left"}
local steering={cPorterRideDash=true,cPorterRideRun=true,cPorterRideTurn90=true,
    cPorterRideTurn180=true,cPorterRideSplint=true,cPorterRideIdle=true,cPorterRideWalk=true}
local travel={cGlide=true,cDyingGlide=true,cSearchFly=true,cSmellSearchMaxFly=true,cSmellSearchMinFly=true,
    cGlideHightFlappingNavi=true,cGlideHightNavi=true,cDyingDash=true}
Rider.travel=travel
local function position(p)return p and type(p.x)=="number" and type(p.z)=="number" end
local function clamp(x,a,b)return math.max(a,math.min(b,x)) end

function Rider.read(c,o,now,h,move,crossing,through,recovery)
    if not o.mounted or not o.target_found or not o.target_unique_index or not o.bearing_deg
        or o.quest_id~=450 or o.target_profile~="rey_dau" or o.target_legendary~=2
        or o.damage_action or not steering[h] or not position(o.player_position)
        or not position(o.target_position) then return end
    local rescue=c.rescue
    local p,t=o.player_position,o.target_position
    local x,z=t.x-p.x,t.z-p.z
    local d=math.sqrt(x*x+z*z)
    if d<.2 then return end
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
    local hurt=rescue and hp<.45 and elapsed<4.2
    local hazard=crossing or through or (o.body_attack_distance or 99)<6
    local radius=hurt and 18 or hazard and 14 or 10
    local info={age=now-s.start,distance=d,away=s.speed,goal=radius,rescue=not not rescue,crossing=crossing}
    o.ride_orbit=info
    if not hazard and now>=(c.next_mount or 0) and math.abs((p.y or 0)-(t.y or 0))<6 then
        local punish=(recovery or 0)>145 and (o.aim_distance or 99)<13 and (o.aim_age or 1)<.18
        if not hurt and (d<=15.5 or (d<=20 and punish)) then
            info.mode="land"
            return "dismount"
        end
        if rescue and elapsed>=4.2 and hp<.45 and d>=16 and d<=29 then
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
    return "strafe",{direction=headings[best+1],sprint=(ray~=nil and ray~=false) or (crossing=="wing" and math.abs(info.inward)<.60)
        or not hurt and d>24 and s.speed<3.5,duration=.24}
end
return Rider
