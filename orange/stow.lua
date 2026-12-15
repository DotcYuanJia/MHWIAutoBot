-- Timing for the two sheathing clips only. Holding the weapon and
-- having a free roll or item transition are independent observations.
local M={}
local min,max=math.min,math.max
M.windows={cWpMoveOff={18,51,114},cWpDodgeOff={20,40,85}}
local actions={[3]="cWpMoveOff",[4]="cWpDodgeOff"}
local function rate(o)
    local r=o.sheathe_rate
    return type(r)=="number" and r>=56 and r<=92 and r or 60
end
function M.clip(o,h)
    local id=o.hunter_motion_id
    if not actions[id] or o.hunter_motion_bank_id~=20 or o.weapon_type~=0 or o.mounted
        or o.damage_action or o.prone or type(o.hunter_action_frame)~="number" or o.hunter_action_frame<0 then return end
    h=h or (o.hunter_action_name or ""):match("([%w_]+)$")
    if h==actions[id] then return id,o.hunter_action_frame,rate(o) end
end
function M.lock(o,h)
    local id,f,r=M.clip(o,h)
    if id then return max(0,M.windows[actions[id]][2]-f)/r end
end
function M.delay(o,rolling)
    return (rolling and M.windows.cWpDodgeOff[2] or M.windows.cWpMoveOff[2])/rate(o)
end

-- Horizontal speed in successive 20-frame intervals. Base speeds at
-- 84 frames/s from d4b155. f77f64 and the 60 frames/s set check the
-- transfer. Distances are integrated in clip time, never extrapolated
-- by scaling the speed of a *subsequent* roll, attack or run.
local speed={
    [3]={2.74,2.85,3.62,4.90,5.42,6.54},
    [4]={2.74,3.50,4.85},
}
local run={[3]=114,[4]=57}
function M.travel(id,f,r,seconds,after)
    local stop=run[id]
    local left=max(0,seconds)
    local d=0
    while left>0 and f<stop do
        local n=math.floor(f/20)+1
        local edge=min(n*20,stop)
        local dt=min(left,(edge-f)/r)
        d=d+speed[id][n]*(r/84)*dt
        f,left=edge,left-dt
    end
    return d+left*after
end
function M.walk_speed(o,seconds,base)
    local id,f,r=M.clip(o)
    if not id or seconds<=0 then return base end
    return M.travel(id,f,r,seconds,base)/seconds
end
function M.sprint_reach(o,h,secs)
    local id,f,r=M.clip(o,h)
    if id then return M.travel(id,f,r,secs,7.25) end
    if o.drawn then return M.travel(3,0,rate(o),secs,7.25) end
    return 7.25*secs
end
return M
