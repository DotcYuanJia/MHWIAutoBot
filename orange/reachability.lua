-- All positions are current world samples. Camera yaw determines keyboard
-- directions; hunter yaw determines the physical blade envelope.
local R={}
local function valid(n) return type(n)=="number" and n==n and math.abs(n)<math.huge end
local moving={cRun=true,cDash=true}
local draw={cIdle=true,cRun=true,cRunStop=true,cWalk=true,cDash=true}
local chain={cVerticalSlash=true,cStrongVerticalSlash=true,cTackle=true}
function R.original(o)
    if not o.aim_kind then return end
    return {kind=o.aim_kind,index=o.aim_index,distance=o.aim_distance,height=o.aim_height,
        bearing_deg=o.aim_bearing_deg,age=o.aim_age}
end

function R.check(o,c,hunter,recovery,hit)
    if not c or not valid(c.distance) or c.distance<0 or not valid(c.bearing_deg)
        or not valid(c.height) or (c.age~=nil and (not valid(c.age) or c.age<0 or c.age>.20))
        or c.distance+.001<math.abs(c.height) then return end
    local d,b,y=c.distance,c.bearing_deg,c.height
    local a=math.abs(b)
    local facing=valid(o.facing_bearing_deg) and valid(o.bearing_deg)
    local rel=facing and (o.facing_bearing_deg+b-o.bearing_deg+180)%360-180 or b
    local horizontal=math.sqrt(math.max(0,d*d-y*y))
    local forward=horizontal*math.cos(math.rad(rel))
    local lateral=horizontal*math.sin(math.rad(rel))
    local level=y>=-1 and y<=3.7
    local run=o.drawn==false and moving[hunter] and a<=18 and math.abs(rel)<=18 and y<=2.8
    local limit=run and 5.95 or 4.85
    local ok=level and math.abs(lateral)<=2.25 and forward>=0 and forward<=limit
    local route=run and "running_draw" or o.drawn==false and "draw" or "standing"
    local sector
    if not ok and level and recovery and recovery>=60 and o.drawn==false and o.move_action_enabled==true
        and draw[hunter] and y<=2.8 and horizontal<=4.85 and math.abs((b+22.5)%45-22.5)<=14
        and (o.health_ratio or 0)>=.43 then
        ok,route,sector=true,"sector_draw",math.floor((b+22.5)/45)%8
    end
    if not ok and chain[hunter] and hit and level and a<=17 and math.abs(rel)<=29 and horizontal<=5.45 then
        ok,route=true,"follow_hit"
    end
    local tolerance=d<=7 and 24 or 14
    local correction
    if a<=tolerance and not ok and horizontal<5.2 and not level then
        if y>3.7 then correction="flank" end
    elseif a<=tolerance and not ok and horizontal<5.3 and math.abs(rel)>=32 then
        correction="align"
    end
    local combined=ok and (facing or a<=tolerance)
    local fail=not level and "height" or forward<0 and "behind" or math.abs(lateral)>2.25 and "lateral"
        or forward>limit and "forward" or "orientation"
    return {kind=c.kind,index=c.index,distance=d,height=y,bearing_deg=b,angle=a,relative=rel,
        forward=forward,lateral=lateral,limit=limit,level=level,reachable=combined,
        route=route,sector=sector,aligned=ok and facing,correction=correction,reason=not combined and fail or nil}
end
return R
