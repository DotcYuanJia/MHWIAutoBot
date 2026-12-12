-- EndPhysics and damage callbacks are replayed here without the game.
local now=30
os.clock=function()return now end
local hooks={}
local physics
sdk={find_type_definition=function()return {get_method=function(_,n)return n end}end,
    hook=function(n,p,q)hooks[n]={p,q}; if n:match("^activateAttack")then hooks.activate=p end end,
    to_int64=function(x)return x end,to_managed_object=function(x)if type(x)=="number" then return _G.sw end return x end}
re={on_application_entry=function(n,f)physics=f end}
local function v(x,y,z)return {x=x,y=y,z=z}end
local function obj(t,id,name)
    t.call=function(_,k,...)local f=t[k];if type(f)=="function" then return f(...) end;return f end
    t.get_address=function()return id end
    t.get_type_definition=function()return {get_full_name=function()return name end}end
    return t
end
local function col(id,a,b,r)
    return obj({get_Enabled=true,get_TransformedShape=obj({get_PosA=a,get_PosB=b,get_Radius=r},id+100,
        "via.physics.CapsuleShape")},id)
end
local parts={col(6,v(0,1.5,0),v(0,.9,0),.27),col(7,v(0,.25,0),v(0,.60,0),.27)}
local body=obj({getCollidableFromIndex=function(i,s,k)assert(i==0 and k==0);return parts[s] end},4)
local me=obj({},3)
local hero=obj({get_ColSwitcherComponent=obj({get_RequestSetCollider=body,get_DamageResourceIndex=0},5),get_GameObject=me},2)
local matrix={[0]=v(1,0,0),[1]=v(0,1,0),[2]=v(0,0,1),[3]=v(0,0,0)}
local tr=obj({get_WorldMatrix=matrix},1)
local monster=obj({},10)
local shapes={}
for i=1,65 do shapes[i]=col(100+i,v(i,2,22),v(i+1,3,22),.3) end
shapes[65]=col(165,v(-1,.25,1),v(1,.25,1),.4)
local attack=obj({getNumCollidables=function(_,r)if r==15 then return 390 end;return #shapes end,
    getCollidable=function(_,_,k)return shapes[k+1]end},12)
sw=obj({get_RequestSetCollider=attack,get_HitController=obj({get_Owner=monster},15)},13)
local foe=obj({get_ColSwitcherComponent=sw},11)
local T=require("orange.threats")
local function sample(uid)
    local o={player_position=v(0,0,0),target_position=v(0,0,2),target_object_address="10",target_found=true,
        target_unique_index=uid or 9,quest_id=450,target_profile="rey_dau",target_legendary=2,
        motion_bank_id=4,motion_id=191,action_frame=5,distance=2,bearing_deg=0}
    T.sample(foe,o,now,tr,hero)
    assert(not o.body_attack_diag.error,o.body_attack_diag.error)
    assert(not o.body_attack_diag.forecast_error,o.body_attack_diag.forecast_error)
    return o
end
sample()
hooks.activate({0,13,1,1,14})
now=30.02;physics()
local f=sample()
assert(f.body_attack_shapes==65 and #f.hit_volumes.shapes==65)
assert(f.hit_volumes.hunter_source=="live" and f.hit_forecast.part==2)
assert(f.hit_forecast.gap>.32 and f.hit_forecast.gap<.34 and not f.hit_forecast.complete)
now=30.04;physics();f=sample()
assert(f.hit_forecast.tracks==65 and f.hit_forecast.closest==64)
local event=obj({get_DamageOwner=me,getActualAttackOwner=monster,get_DamageCollidable=parts[2],
    get_AttackCollidable=shapes[65],get_Position=v(0,.2,1),get_HitID=23},19)
local cb=hooks["evHit_Damage(app.HitInfo)"]
cb[1]({0,20,event})
assert(not sample().body_contacts)
cb[1]({0,2,event})
assert(cb[2](981)==981)
local e=sample().body_contacts[1]
assert(e.id==23 and e.part==2 and e.index==64 and e.request==14 and e.hunter[7]==.27)
hooks.activate({0,13,0,1,14});hooks.activate({0,13,1,1,14})
now=30.06;physics()
assert(sample().hit_forecast.tracks==0)
hooks.activate({0,13,1,1,15})
now=30.08;physics()
assert(not sample().hit_forecast.complete and sample().body_attack_diag.incomplete)
assert(not sample(10).hit_volumes)
now=31;physics()
assert(not sample(10).hit_forecast)
print("Observer: 65 active volumes, matching hunter parts, incoming callback, reactivation and identity checks passed")
