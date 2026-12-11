-- Replay an activation and an EndPhysics pass; no game hooks are installed.
local clock=os.clock
local now=10
os.clock=function()return now end
local pre,physics
local function obj(t,name,address)
    return {call=function(_,k,...)local v=t[k];if type(v)=="function" then return v(...)end;return v end,
        get_address=function()return address end,get_type_definition=function()return {get_full_name=function()return name end}end}
end
local function v(x,y,z)return {x=x,y=y,z=z}end
local owner=obj({},nil,111)
local shapes={}
local function enable(t,name)return obj({get_Enabled=true,get_TransformedShape=obj(t,name)})end
local function sphere(x,y,z,r)return enable({get_Center=v(x,y,z),get_Radius=r},"via.physics.SphereShape")end
local rsc=obj({getNumCollidables=function(res,req)assert(res==2 and req==8);return #shapes end,
               getCollidable=function(_,_,i)return shapes[i+1]end})
local switch=obj({get_RequestSetCollider=rsc,get_HitController=obj({get_Owner=owner})},nil,222)
local enemy=obj({get_ColSwitcherComponent=switch})
local matrix={[0]=v(1,0,0),[1]=v(0,1,0),[2]=v(0,0,1),[3]=v(0,0,0)}
local transform=obj({get_WorldMatrix=function()return matrix end})
sdk={find_type_definition=function()return {get_method=function()return {}end}end,
    hook=function(_,p)pre=p end,to_int64=function(x)return x end,to_managed_object=function()return switch end}
re={on_application_entry=function(n,cb)assert(n=="EndPhysics");physics=cb end}
local T=require("orange.threats")
local function sample()
    local o={target_object_address="111",player_position=v(0,0,0)}
    T.sample(enemy,o,now,transform)
    return o
end
sample();pre({0,222,1,2,8})
local function frame(...)shapes={...};now=now+.02;physics();return sample()end
local front=frame(sphere(0,1,3,1))
assert(front.body_attack_facing_deg==0 and front.body_attack_distance==2 and front.body_attack_facing_age==0)
local right=frame(enable({get_PosA=v(-3,1,-2),get_PosB=v(-3,1,2),get_Radius=1},"via.physics.CapsuleShape"))
assert(right.body_attack_facing_deg==90 and right.body_attack_distance==2)
local back=frame(sphere(0,1,-3,1))
assert(math.abs(back.body_attack_facing_deg)==180)
local box_axes={[0]=v(1,0,0),[1]=v(0,1,0),[2]=v(0,0,1),[3]=v(4,1,0)}
local box=frame(enable({get_Extent=v(1,1,1),get_Coord=box_axes},"via.physics.BoxShape"))
assert(box.body_attack_facing_deg==-90 and box.body_attack_distance==3)
local overlap=frame(sphere(1,1,0,2))
assert(overlap.body_attack_distance==0 and overlap.body_attack_facing_deg==nil)
local equal=frame(sphere(3,1,0,1),sphere(-3,1,0,1))
assert(equal.body_attack_shapes==2 and equal.body_attack_facing_deg==nil)
local missing=frame(sphere(0,1,4,1),enable({},"via.physics.UnknownShape"))
assert(missing.body_attack_distance==3 and missing.body_attack_facing_deg==nil)
local vertical=frame(sphere(0,6,0,1))
assert(vertical.body_attack_distance==4 and vertical.body_attack_facing_deg==nil)
local endcap=frame(enable({get_PosA=v(0,1,2),get_PosB=v(0,1,5),get_Radius=1},"via.physics.CylinderShape"))
assert(endcap.body_attack_distance==1 and endcap.body_attack_facing_deg==nil)
-- Radius measured against the fresh hunter position, not its old update sample.
matrix[3]=v(4,0,0)
local moved=frame(sphere(4,1,3,1))
assert(moved.body_attack_facing_deg==0 and moved.body_attack_distance==2)
now=now+0.1
local stale=sample()
assert(stale.body_attack_distance==2 and stale.body_attack_facing_deg==nil)
os.clock=clock
print("Body hitbox facing: facing/closest geometry in EndPhysics, ties, overlap, vertical, cylinder cap, stale and unknown passed")
