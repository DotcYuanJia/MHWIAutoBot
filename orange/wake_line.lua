local ReyTarget=require("orange.rey_target")
-- Choose a reachable side of a sleeping Rey. The floor grid contains
-- observed travel, not collision geometry. Recheck the actual slope and
-- player displacement even on lines with full floor coverage.
local grid=require("orange.rey_floor")
local W={}
local abs,min,max,sqrt=math.abs,math.min,math.max,math.sqrt
local function len(x,z)return sqrt(x*x+z*z) end
local function ok(p)return p and p.x and p.y and p.z end
local function sample(head,x,z,d)
    return grid[math.floor((head.x+x*d)/4)*2048+math.floor((head.z+z*d)/4)]
end
local function score(r,o,x,z,angle)
    local h,p=o.head_position,o.player_position
    local near=0
    for _,b in ipairs(o.barrel_entities or {}) do
        if not b.position or not b.position.x or not b.position.z then return end
        local dx,dz=b.position.x-h.x,b.position.z-h.z
        local along,side=x*dx+z*dz,abs(x*dz-z*dx)
        if along>.30 and side<1.85 then return end
        if side<1.85 then near=max(near,along) end
    end
    local endcell=sample(h,x,z,8.65)
    if not endcell then return end
    local slope=h.y-endcell[2]
    local cost=abs(angle)*.026+6*near+max(0,abs(slope-.16)-.85)*4.7
    local prev=p.y
    local reads=0
    for _,d in ipairs({2.8,5.5,8.65,9.65}) do
        local v=sample(h,x,z,d)
        if v then
            cost=cost+max(0,abs(v[2]-prev)-1.55)*2+(v[6]==1 and 4 or 0)
            prev=v[2]
            reads=reads+1
        else cost=cost+.85 end
    end
    if reads<3 then return end
    local dx,dz=p.x-h.x,p.z-h.z
    -- Discourage starting through the sleeping body and the two bombs.
    local behind=-(x*dx+z*dz)
    cost=cost+max(0,behind+.36)*1.35+max(0,abs(dx*z-dz*x)-1.6)*.25
    return {ax=x,az=z,angle=angle,estimate=slope,cost=cost}
end
local function choose(r,o,reroute)
    local h,p=o.head_position,o.player_position
    if not ok(h) or not ok(p) or not r.base_x or not r.base_z or not r.ax or not r.az
        or #(o.barrel_entities or {})<(r.confirmed or 0) then return end
    local current=score(r,o,r.ax,r.az,(r.line or {}).angle or 0)
    if not reroute and (not current or current.estimate>=-1.46 and current.estimate<=1.72
        and (p.x-h.x)*r.ax+(p.z-h.z)*r.az>=-.90) then return end
    local best
    for angle=-65,65,5 do
        local a=math.rad(angle)
        local x=r.base_x*math.cos(a)-r.base_z*math.sin(a)
        local z=r.base_x*math.sin(a)+r.base_z*math.cos(a)
        if not reroute or x*r.ax+z*r.az<.88 then
            local q=score(r,o,x,z,angle)
            if q and q.estimate>=-1.42 and q.estimate<=1.65 and (not best or q.cost<best.cost) then best=q end
        end
    end
    if not best or not reroute and current and current.cost-best.cost<1.4 then return end
    best.from=(r.line or {}).angle or 0
    best.reason=reroute and "no_progress" or "slope"
    r.line,r.ax,r.az=best,best.ax,best.az
    r.spacing,r.pivot,r.pivot_checked,r.steep_at,r.slope_height=nil,nil,nil,nil,nil
    r.exit_probe=nil
    return true
end
function W.step(r,o,t,hx,hz,d,action)
    if not ReyTarget.assigned(o) or o.target_id~=23 or o.target_legendary~=2 or o.motion_id~=41
        or r.stage~="space" or r.retry or r.alternate or r.started or not r.ax or not r.az
        or not ok(o.player_position) or not ok(o.head_position) or (o.head_age or 1)>.18
        or (r.confirmed or 0)>#(o.barrel_entities or {}) then return end
    if not r.terrain_checked then
        r.terrain_checked=true
        choose(r,o,false)
    end
    if d>7.45 or d<.1 or o.item_pending or action=="cUseItemBarrelBombL" or o.damage_action then
        r.exit_probe=nil
        return
    end
    local p=o.player_position
    local s=r.exit_probe
    local gap=len(hx+r.ax*8.64,hz+r.az*8.64)
    if not s or gap<s.gap-.62 then
        s={at=t,x=p.x,z=p.z,gap=gap}
        r.exit_probe=s
    end
    local along=-(r.ax*hx+r.az*hz)
    local cross=hx*r.az-hz*r.ax
    if t-s.at>.78 and (len(p.x-s.x,p.z-s.z)<.62 or t-s.at>1.5) then
        r.exit_probe=nil
        r.stalls=(r.stalls or 0)+1
        if r.stalls==1 and choose(r,o,true) then return 0,0,"replan" end
        if r.stalls>=3 then return 0,0,"blocked" end
        r.clear_until=t+.45
    end
    -- Move around the near edge before heading toward the standoff point.
    -- Never reverse directly through a barrel to get to the new line.
    if d<3.1 and along<.65 or t<(r.clear_until or 0) then
        local side=abs(cross)>.15 and (cross>0 and 1 or -1) or (r.side or 1)
        local x,z=r.ax*1.6-r.az*side*3.35,r.az*1.6+r.ax*side*3.35
        r.around=(r.around or 0)+1
        return hx+x,hz+z,"around"
    end
end
return W
