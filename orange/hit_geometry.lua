-- World units. Each capsule is {Ax,Ay,Az,Bx,By,Bz,r}. Degenerate
-- segments are spheres. Moving endpoints may have different velocities.
-- No engine objects leave the reader. G.gap returns signed surface gap
-- and the vector from the hunter's closest axis point to the attack axis.
local G={}
local min,max,sqrt,abs=math.min,math.max,math.sqrt,math.abs
local function clamp(x) return min(1,max(0,x)) end
local function finite(n) return type(n)=="number" and abs(n)<1e6 end
function G.valid(p) return p and finite(p.x) and finite(p.y) and finite(p.z) end
function G.capsule(a,b,r)
    if not (G.valid(a) and G.valid(b) and finite(r) and r>=0 and r<128) then return end
    return {a.x,a.y,a.z,b.x,b.y,b.z,r}
end
function G.speed(q)
    return sqrt(max(q[1]^2+q[2]^2+q[3]^2,q[4]^2+q[5]^2+q[6]^2))
end
function G.velocity(s,prev,dt)
    if not prev or not dt or dt<.002 or dt>.115 or s.box or prev.box or abs(s[7]-prev[7])>.025 then return end
    local v={}
    for i=1,6 do v[i]=(s[i]-prev[i])/dt end
    local speed=G.speed(v)
    if speed<=140 then return v,speed end
end

-- Exact closest points on two finite segments, including parallel edges.
-- A = hunter at a + u * t, B = attack at b + v * s.
local function axes(wx,wy,wz,ux,uy,uz,vx,vy,vz,r)
    local a=ux*ux+uy*uy+uz*uz
    local b=ux*vx+uy*vy+uz*vz
    local c=vx*vx+vy*vy+vz*vz
    local d=ux*wx+uy*wy+uz*wz
    local e=vx*wx+vy*wy+vz*wz
    local t,s=0,0
    if a<=1e-12 then
        if c>1e-12 then s=clamp(e/c) end
    elseif c<=1e-12 then t=clamp(-d/a)
    else
        local det=a*c-b*b
        if det>1e-12*a*c then t=clamp((b*e-c*d)/det) end
        s=(b*t+e)/c
        if s<0 then s,t=0,clamp(-d/a)
        elseif s>1 then s,t=1,clamp((b-d)/a) end
    end
    local x,y,z=s*vx-t*ux-wx,s*vy-t*uy-wy,s*vz-t*uz-wz
    return sqrt(x*x+y*y+z*z)-r,x,y,z
end

function G.box(center,m,e)
    if not (G.valid(center) and G.valid(e)) or min(e.x,e.y,e.z)<0 or max(e.x,e.y,e.z)>256 then return end
    local s=G.capsule(center,center,0)
    local axes={}
    for i=0,2 do
        local a=m[i]
        if not G.valid(a) or abs(a.x^2+a.y^2+a.z^2-1)>.002 then return end
        for j=1,i do
            local b=axes[j]
            if abs(a.x*b[1]+a.y*b[2]+a.z*b[3])>.002 then return end
        end
        axes[i+1]={a.x,a.y,a.z}
    end
    s.box,s.extent=axes,{e.x,e.y,e.z}
    return s
end

-- Transform into an orthonormal box basis. Between crossings of its six
-- planes squared distance to the closed box is quadratic. Check each
-- constrained minimum, including the segment interior and corner cases.
local function box_gap(s,x,y,z,u,v,w,r)
    local p,d,cuts={},{},{0,1}
    local basis,e=s.box,s.extent
    for i=1,3 do
        local a=basis[i]
        p[i]=a[1]*x+a[2]*y+a[3]*z
        d[i]=a[1]*u+a[2]*v+a[3]*w
        if abs(d[i])>1e-10 then
            local lo,hi=(-e[i]-p[i])/d[i],(e[i]-p[i])/d[i]
            if lo>0 and lo<1 then cuts[#cuts+1]=lo end
            if hi>0 and hi<1 then cuts[#cuts+1]=hi end
        end
    end
    table.sort(cuts)
    local best,bx,by,bz=math.huge,0,0,0
    for j=1,#cuts-1 do
        local lo,hi=cuts[j],cuts[j+1]
        local mid,a,b=(lo+hi)*.5,0,0
        for i=1,3 do
            local q=p[i]+d[i]*mid
            if abs(q)>e[i] then
                a=a+d[i]^2
                b=b+d[i]*(p[i]-(q>0 and e[i] or -e[i]))
            end
        end
        local t=a>0 and min(hi,max(lo,-b/a)) or mid
        local dx,dy,dz=0,0,0
        for i=1,3 do
            local q=p[i]+d[i]*t
            local k=max(-e[i],min(q,e[i]))-q
            local l=basis[i]
            dx,dy,dz=dx+k*l[1],dy+k*l[2],dz+k*l[3]
        end
        local sq=dx*dx+dy*dy+dz*dz
        if sq<best then best,bx,by,bz=sq,dx,dy,dz end
    end
    return sqrt(best)-r,bx,by,bz
end

-- x,y,z are a rigid displacement of the hunter volume. sv and hv are
-- optional endpoint velocities, t can also be negative for a past sweep.
function G.gap(h,s,x,y,z,t,sv,hv)
    local ax,ay,az=h[1]+x,h[2]+y,h[3]+z
    local ux,uy,uz=h[4]-h[1],h[5]-h[2],h[6]-h[3]
    if hv then
        ax,ay,az=ax+t*hv[1],ay+t*hv[2],az+t*hv[3]
        ux,uy,uz=ux+t*(hv[4]-hv[1]),uy+t*(hv[5]-hv[2]),uz+t*(hv[6]-hv[3])
    end
    local wx,wy,wz=ax-s[1],ay-s[2],az-s[3]
    if s.box then return box_gap(s,wx,wy,wz,ux,uy,uz,h[7]) end
    local vx,vy,vz=s[4]-s[1],s[5]-s[2],s[6]-s[3]
    if sv then
        wx,wy,wz=wx-t*sv[1],wy-t*sv[2],wz-t*sv[3]
        vx,vy,vz=vx+t*(sv[4]-sv[1]),vy+t*(sv[5]-sv[2]),vz+t*(sv[6]-sv[3])
    end
    return axes(wx,wy,wz,ux,uy,uz,vx,vy,vz,h[7]+s[7])
end

-- A tighter lower bound than swept AABBs alone. Each endpoint moves
-- linearly on [a,b], therefore distance is Lipschitz with constant L.
-- A positive lower bound proves separation *in that model*. Ambiguous
-- sub-frame crossings count as possible, never as observed overlaps.
local function split(h,s,sv,hv,path,L,a,b,da,db,result,depth)
    local span=b-a
    local bound=max(-h[7]-s[7],min(da,db,(da+db-L*span)*.5))
    local quick=result.quick
    if result.entry and a>=result.entry then
        result.lower=min(result.lower,bound)
        return
    end
    if bound>(quick and .26 or .50) or depth>=9 or span<(quick and .013 or .00125)
        or (bound>0 and (min(da,db)<.18 or L*span<(quick and .15 or .05)))
        or L<1e-6 or da<=0 then
        result.lower=min(result.lower,bound)
        if bound<=0 and (not result.possible or a<result.possible) then result.possible=a end
        if da<=0 and (not result.entry or a<result.entry) then result.entry=a end
        if db<=0 and (not result.entry or b<result.entry) then result.entry=b end
        return
    end
    local t=(a+b)*.5
    local d=G.gap(h,s,path[1]+path[4]*t,path[2]+path[5]*t,path[3]+path[6]*t,t,sv,hv)
    if d<result.gap then result.gap,result.closest=d,t end
    split(h,s,sv,hv,path,L,a,t,da,d,result,depth+1)
    split(h,s,sv,hv,path,L,t,b,d,db,result,depth+1)
end
local zero={0,0,0,0,0,0}
G.zero=zero
function G.sweep(h,s,sv,hv,path,a,b,result)
    local v,w=sv or zero,hv or zero
    local L=0
    for j=1,4,3 do
        local x,y,z=v[j]-path[4],v[j+1]-path[5],v[j+2]-path[6]
        if hv then
            for i=1,4,3 do
                L=max(L,(x-w[i])^2+(y-w[i+1])^2+(z-w[i+2])^2)
            end
        else L=max(L,x*x+y*y+z*z) end
    end
    L=sqrt(L)
    local da=G.gap(h,s,path[1]+path[4]*a,path[2]+path[5]*a,path[3]+path[6]*a,a,sv,hv)
    local db=G.gap(h,s,path[1]+path[4]*b,path[2]+path[5]*b,path[3]+path[6]*b,b,sv,hv)
    result=result or {gap=math.huge,lower=math.huge}
    if da<result.gap then result.gap,result.closest=da,a end
    if db<result.gap then result.gap,result.closest=db,b end
    split(h,s,sv,hv,path,L,a,b,da,db,result,0)
    return result
end
return G
