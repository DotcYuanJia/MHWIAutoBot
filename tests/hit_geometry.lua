local G=require("orange.hit_geometry")
local R=require("orange.hit_reader")
local function close(a,b,t) assert(math.abs(a-b)<(t or 1e-7), tostring(a).." expected "..tostring(b)) end
local function vec(x,y,z) return {x=x,y=y,z=z} end
local function gap(a,b) return G.gap(a,b,0,0,0,0) end
local h={0,1.48,0,0,.9,0,.27}
local legs={0,.25,0,0,.6,0,.27}
local function ball(x,y,z,r) return {x,y,z,x,y,z,r} end
local low=ball(0,.14,0,.12)
assert(gap(h,low)>0 and gap(legs,low)<0)
assert(gap(h,ball(0,1.76,0,.04))<0)
assert(gap(h,ball(0,2.4,0,.25))>0)
close(gap({-3,1,0,3,1,0,.2},{0,1,-3,0,1,3,.3}),-.5)
close(gap({0,1,0,0,4,0,.2},{1,5,0,1,2,0,.3}),.5)
close(gap({0,1,0,0,4,0,.2},{1,5,0,1,6,0,.3}),math.sqrt(2)-.5)
close(gap(ball(2,1,0,.5),ball(4,1,0,1)),.5)
assert(not G.capsule(vec(0/0,0,0),vec(0,0,0),1))
assert(not G.capsule(vec(0,0,0),vec(0,0,0),-1))
local u=math.sqrt(.5)
local basis={[0]=vec(u,0,u),[1]=vec(0,1,0),[2]=vec(-u,0,u)}
local box=G.box(vec(0,1,0),basis,vec(1,.1,.2))
close(gap({-3,1,0,3,1,0,.2},box),-.2)
close(gap({-3,1.4,0,3,1.4,0,.2},box),.1)
close(gap(ball(2*u,1,2*u,.2),box),.8)
close(gap(ball(1.5*u,1.4,1.5*u,.15),box),math.sqrt(.34)-.15)
basis[1]=basis[0]
assert(not G.box(vec(0,1,0),basis,vec(1,1,1)))
-- In both snapshots the sphere is away from the hunter. It crosses
-- between them. A fixed 60Hz point sample would miss this short interval.
local fast=ball(-2.5,1,0,.03)
local velocity={120,0,0,120,0,0}
local q=G.sweep(h,fast,velocity,nil,G.zero,0,.05)
assert(q.entry and q.gap<0 and q.possible<=q.entry)
close(q.entry,(2.5-.3)/120,.0016)
local past=G.sweep(h,ball(2.5,1,0,.03),velocity,nil,G.zero,-.05,0)
assert(past.entry and past.entry<0)
local clear=G.sweep(h,ball(-2.5,1,.9,.03),velocity,nil,G.zero,0,.05)
assert(clear.lower>0 and not clear.possible)
-- Faster hunter moves away. Differential endpoint velocities rotate the wing.
local match=G.sweep(h,fast,velocity,nil,{0,0,0,120,0,0},0,.05)
assert(match.lower>2 and not match.entry)
local wing={-3,1,2,2,1,2,.10}
local sw=G.sweep(h,wing,{0,0,0,0,0,-28},nil,G.zero,0,.22)
assert(sw.entry and sw.entry<.14)
local hv={0,0,8,0,0,8}
local rel=G.sweep(h,ball(0,1,1,.1),nil,hv,G.zero,0,.2)
close(rel.entry,.63/8,.002)
local s=ball(0,1,2,.2)
assert(not G.velocity(s,ball(0,1,-12,.2),.01))
assert(not G.velocity(s,ball(0,1,1,.2),.14))
local mock=function(t)return {call=function(_,k)return t[k]end} end
local c=mock({get_StartPosition=vec(1,1,0),get_EndPosition=vec(2,1,0),get_Radius=.2})
local prev=mock({get_StartPosition=vec(0,1,0),get_EndPosition=vec(1,1,0),get_Radius=.2})
local raw=mock({get_Capsule=c,get_PreviousCapsule=prev})
raw.get_type_definition=function()return {get_full_name=function()return "via.physics.ContinuousCapsuleShape" end}end
local read=R.shape(raw)
assert(read and read.old and read.old[1]==0 and read[1]==1 and read.kind==4)
-- Randomized independent reference: a dense time grid must never find
-- an overlap when the conservative interval says separation.
math.randomseed(2700156)
for i=1,300 do
    local a,b,v,w={},{},{},{}
    for k=1,6 do
        a[k],b[k],v[k],w[k]=math.random()*6-3,math.random()*6-3,math.random()*44-22,math.random()*12-6
    end
    a[7],b[7]=.27,math.random()
    close(gap(a,b),gap(b,a),1e-6)
    local trace=G.sweep(a,b,v,w,G.zero,0,.28)
    local best=math.huge
    for k=0,160 do best=math.min(best,(G.gap(a,b,0,0,0,.28*k/160,v,w))) end
    assert(trace.lower<=best+1e-6)
    if best<=0 then assert(trace.possible) end
end
print("3D segment, sphere, rotated box, continuous crossing and 300 random sweep bounds passed")
