-- Navigation progress is measured in hunter/world and monster-root space.
-- A joint moving or a new preferred part never starts a new pursuit.
local P={}
local function point(p)return p and type(p.x)=="number" and type(p.z)=="number" end
local function reset(s,o,t)
    local p=o.player_position
    s.x,s.z,s.origin,s.best,s.started,s.last_gain=p.x,p.z,o.distance,o.distance,t,t
    s.count,s.uid,s.hits=0,o.target_unique_index,o.hit_count
    s.asked,s.attempts,s.push=nil,0,nil
end

function P.read(c,o,now,can_hit)
    if not point(o.player_position) or not o.target_found or not o.target_unique_index or o.mounted then
        c.pursuit=nil
        return
    end
    local s=c.pursuit or {}
    if s.uid~=o.target_unique_index or not s.last or now<s.last or now-s.last>.55
        or s.hits~=o.hit_count or can_hit then
        reset(s,o,now)
    end
    local p=o.player_position
    local shift=math.sqrt((p.x-s.x)^2+(p.z-s.z)^2)
    s.best=math.min(s.best,o.distance)
    local gain=s.origin-o.distance
    if shift>=.55 and gain>=.65 then
        reset(s,o,now)
        shift,gain=0,0
    end
    s.last=now
    c.pursuit=s
    local dt=now-s.started
    local info={root=o.distance, best=s.best, hunter_delta=shift,root_gain=gain,
        without_gain=now-s.last_gain,reachable=can_hit==true,hits=o.hit_count,tries=s.count}
    o.pursuit=info
    if s.push and s.asked and now-s.asked<=.55 then
        local dx,dz=p.x-s.push.x,p.z-s.push.z
        local dy=(p.y or 0)-s.push.y
        info.approach_time=now-s.push.at
        info.approach_shift=math.sqrt(dx*dx+dy*dy+dz*dz)
        if info.approach_shift>=.55 then s.push=nil end
    else s.push=nil end
    if can_hit or dt<1.25 then return end
    -- Only a real approach request accumulates a stall. Do not count
    -- defense, an ongoing animation, or time on another target.
    if (s.attempts or 0)<3 or not s.asked or now-s.asked>.55 then return end
    if shift<.55 then info.block="stationary"
    elseif gain<.3 and dt>2.5 then info.block=gain<-.9 and "losing_ground" or "circling" end
    return info.block
end

function P.approach(c,o,now)
    local s=c.pursuit
    if not s then return end
    if not s.asked or now-s.asked>.55 or s.asked<s.started then s.attempts=0 end
    s.asked,s.attempts=now,(s.attempts or 0)+1
    local p=o.player_position
    if not s.push and p then s.push={at=now,x=p.x,y=p.y or 0,z=p.z} end
end

-- ab5b83 at 563.61/843.52/872.89: deliberate retreats and moving
-- targets increased range. None of the three was a blocked hunter.
function P.obstacle(c,o,now)
    local s=c.pursuit
    if not s or not s.push or not s.asked or now-s.asked>.55
        or now-s.push.at<4 or s.attempts<3 or o.move_action_enabled==false
        or o.mounted or o.damage_action or o.prone then return false end
    if o.pursuit then o.pursuit.confirmed_obstacle=true end
    return true
end

function P.interrupt(c)
    if c.pursuit then
        c.pursuit.push,c.pursuit.asked,c.pursuit.attempts=nil,nil,0
    end
end

function P.recover(c,o,t,block)
    local s=c.pursuit
    if not block or not s or o.move_action_enabled==false or o.damage_action or o.prone
        or (o.body_attack_distance and o.body_attack_distance<5)
        or o.distance>16 or o.distance<1 or block=="losing_ground" then return end
    s.count=s.count+1
    s.started,s.x,s.z,s.origin,s.attempts=t,o.player_position.x,o.player_position.z,o.distance,0
    local dir=(s.count%2==1) and "forward_left" or "forward_right"
    o.pursuit.response=dir
    return dir
end
return P
