local Attention=require("orange.rey_target")
-- Fit a bank-2 body motion to the visible endpoint cloud. Use the clip
-- only for relative changes. World-space anchors always come from physics
-- or the active pre-key on that same enemy, never a previous attack.
local curves=require("orange.rey_body_paths")
local Preview=require("orange.hit_preview")
local M={}
local abs,min,max,sqrt=math.abs,math.min,math.max,math.sqrt
local function interpolate(path,phase)
    local t=(phase-path.start)/path.step
    local n=max(1,min(#path.frames-1,math.floor(t)+1))
    return path.frames[n],path.frames[n+1],max(0,min(1,t+1-n))
end
local function mix(a,b,f,i) return a[i]+f*(b[i]-a[i]) end
local function fit(shapes,binding,phase,scale,indices)
    local a,b,u=interpolate(binding.path,phase)
    local sign=binding.sign
    local x0,y0,z0,x1,y1,z1,co,si,energy=0,0,0,0,0,0,0,0,0
    local pts={}
    local ox,oy,oz=shapes[1][1],shapes[1][2],shapes[1][3]
    for i,s in ipairs(shapes) do
        local k=indices[i]*6
        local pt={}
        pts[i]=pt
        for j=1,4,3 do
            local x=sign*mix(a,b,u,k+j)
            local y=mix(a,b,u,k+j+1)
            local z=mix(a,b,u,k+j+2)
            local X,Y,Z=s[j]-ox,s[j+1]-oy,s[j+2]-oz
            pt[j],pt[j+1],pt[j+2]=x,y,z
            x0,y0,z0=x0+x,y0+y,z0+z
            x1,y1,z1=x1+X,y1+Y,z1+Z
            co,si,energy=co+x*X+z*Z,si+x*Z-z*X,energy+x*x+z*z
        end
    end
    local n=2*#shapes
    co,si=co-(x0*x1+z0*z1)/n,si-(x0*z1-z0*x1)/n
    energy=energy-(x0*x0+z0*z0)/n
    local norm=sqrt(co*co+si*si)
    if norm<.01 or energy<.01 then return end
    local c,d=scale*co/norm,scale*si/norm
    local dx,dy,dz=(x1-c*x0+d*z0)/n+ox,(y1-scale*y0)/n+oy,(z1-d*x0-c*z0)/n+oz
    local sum,high=0,0
    for i,s in ipairs(shapes) do
        local p=pts[i]
        for j=1,4,3 do
            local x,y,z=p[j],p[j+1],p[j+2]
            local miss=sqrt((c*x-d*z+dx-s[j])^2+(scale*y+dy-s[j+1])^2+(d*x+c*z+dz-s[j+2])^2)
            sum,high=sum+miss,max(high,miss)
        end
    end
    return {phase=phase,c=c,d=d,scale=scale,pts=pts,error=sum/n,high=high}
end

function M.solve(f,o,now)
    if o.motion_bank_id~=2 or not o.action_frame or not o.motion_id or not f.shapes or #f.shapes<2
        or o.target_profile~="rey_dau" or not Attention.assigned(o) or o.target_legendary~=2 or o.mounted then return end
    local id=f.preview and f.preview.id or o.motion_id
    local request=f.shapes[1].request
    if not id or not request or request>=100 then return end
    local binding=curves[id*100+request]
    if not binding then return end
    local path=binding.path
    local rate=Preview.rate(o)
    local phase=o.action_frame-rate*(now-f.at)-(f.preview and f.preview.from and 13 or 0)
    if phase<path.start-.25 or phase>=path.last-.5 then return end
    local indices,ratios={},{}
    for i,s in ipairs(f.shapes) do
        if s.request~=request or s.activation~=f.shapes[1].activation or s.kind~=3 and s.kind~=4 then return end
        local idx=s.index-binding.offset
        if binding.map then idx=binding.map[idx+1] end
        if not idx or not path.radii[idx+1] or path.radii[idx+1]<.001 then return end
        indices[i],ratios[i]=idx,s[7]/path.radii[idx+1]
    end
    table.sort(ratios)
    local scale=f.radius_scale or ratios[math.floor(#ratios/2)+1]
    if scale<.5 or scale>2 then return end
    local registration=fit(f.shapes,binding,phase,scale,indices)
    if not registration then return end
    -- Aerial terrain correction, clip blending and tracking alter the
    -- motion. Do not use a badly registered curve to pronounce clearance.
    local weak=registration.error>.68 or registration.high>2 or id==96 or id==99
    if registration.error>1.5 or registration.high>4.6 then return end
    registration.binding,registration.indices=binding,indices
    registration.id,registration.weak,registration.limit,registration.rate=id,weak,(path.last-phase)/rate,rate
    return registration
end

-- Return coordinates in the same slot order, including the additional
-- right wing segment. All predictions are offsets from the measured pose.
function M.project(f,m,t,store)
    local b=m.binding
    local a,z,u=interpolate(b.path,m.phase+t*m.rate)
    local out=store or {}
    for i,s in ipairs(f.shapes) do
        local k=m.indices[i]*6
        local p,d=m.pts[i],out[i] or {}
        for j=1,4,3 do
            local dx=b.sign*mix(a,z,u,k+j)-p[j]
            local dy=mix(a,z,u,k+j+1)-p[j+1]
            local dz=mix(a,z,u,k+j+2)-p[j+2]
            d[j]=s[j]+m.c*dx-m.d*dz
            d[j+1]=s[j+1]+m.scale*dy
            d[j+2]=s[j+2]+m.d*dx+m.c*dz
        end
        out[i]=d
    end
    return out
end

function M.segments(f,m,a,b,scratch)
    b=min(b,m.limit)
    if a>=b then return end
    -- Only the current segment's endpoints and the next ones are needed.
    -- Replay callers without a scratch buffer still own their return value.
    local pieces=scratch and scratch.pieces or {}
    local used=0
    local n=math.ceil((b-a)/.053)
    local first=a
    local points=a>0 and M.project(f,m,a,scratch and scratch.left) or f.shapes
    for k=1,n do
        local last=a+k*(b-a)/n
        local buffer=scratch and (points==scratch.left and scratch.right or scratch.left)
        local next_points=M.project(f,m,last,buffer)
        for i=1,#f.shapes do
            used=used+1
            local p=points[i]
            local s=pieces[used]
            if not s then s={v={}};pieces[used]=s end
            local v=s.v
            for j=1,6 do
                v[j]=(next_points[i][j]-p[j])/(last-first)
                s[j]=p[j]-first*v[j]
            end
            local original=f.shapes[i]
            s[7],s.original,s.a,s.b=original[7],original,first,last
        end
        points,first=next_points,last
    end
    return pieces,used
end
return M
