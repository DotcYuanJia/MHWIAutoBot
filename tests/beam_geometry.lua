local B=require("orange.beam_geometry")
local D=require("orange.discharge")
local G=require("orange.hit_geometry")
local function pos(x,y,z)return {x=x,y=y,z=z}end
local function obj(id,t)
    t.call=function(self,k)return self[k]end
    t.get_address=function()return id end
    return t
end
local caster=obj(221,{})
local owner={owner="221",root=pos(10,0,12),expires=11,uid=3}
local trigger=obj(34,{get_NameHash=3774514148,get_ShellOwner=caster,
    get_Setting=obj(35,{get_AttackCollisionID=-1,get_ShootingInfo=obj(38,{get_StartPos=pos(10,4,12)})})})
B.spawn(owner,trigger,nil,10)
assert(#owner.beams==1 and owner.beams[1].family=="fan")
local contact=obj(51,{get_Shell=trigger,get_IsContactTerrain=true,get_ContactTerrainPos=pos(10,0,2),
    get_ContactTerrainNormal=pos(0,1,0)})
B.updated(owner,contact,10.02)
local p=owner.beams[1]
local shapes,src=B.model(p,10.04)
assert(#shapes==5 and src=="terrain")
assert(shapes[1][7]==2 and shapes[2][7]==1.5 and shapes[5][7]==2)
local o={target_position=owner.root,player_position=pos(10,0,-2),bearing_deg=0,drawn=true,weapon_type=0,
    target_profile="rey_dau",target_found=true,quest_id=450,target_legendary=2,target_unique_index=3,
    motion_bank_id=50,motion_id=169,action_frame=96,stamina_ratio=1,health_ratio=.72,stamina=100,
    hurt_pose={at=10.02,hunter_source="live",hunter={{10,1.5,-2,10,.9,-2,.27,1},{10,.25,-2,10,.6,-2,.27,1}}}}
B.sample(owner,o,10.04)
local sector=B.route(o,10.04,"cToRailgunFly",107)
assert(sector and o.beam_risk.gap<0 and o.beam_risk.count==5)
assert(o.beam_risk.direct_gap>0 and o.beam_risk.fan_gap==o.beam_risk.gap)
assert(B.hold(o,10.04,.11)>.5)
o.mounted=true
assert(B.ride(o,10.04,"cToRailgunFly") and o.beam_risk.mounted)
assert(not B.hold(o,10.04,.11))
o.target_unique_index=4
assert(not B.ride(o,10.04,"cToRailgunFly"))
trigger.get_ShellOwner=obj(112,{})
B.spawn(owner,trigger,nil,10.1)
assert(#owner.beams==1)
trigger.get_ShellOwner=caster
trigger.get_Setting.get_AttackCollisionID=7
B.spawn(owner,trigger,nil,10.12)
assert(#owner.beams==1)
local m={[0]=pos(1,0,0),[1]=pos(0,1,0),[2]=pos(0,0,1),[3]=pos(10,0,2)}
local child=obj(91,{get_NameHash=2881382522,get_ParentShell=trigger,
    get_GameObject=obj(96,{get_Transform=obj(97,{get_WorldMatrix=m})}),get_Setting=obj(98,{get_AttackCollisionID=7})})
B.spawn(owner,child,nil,10.22)
assert(#owner.beams==2 and #owner.beams[2].shapes==4)
assert(owner.beams[2].shapes[4][1]==6 and owner.beams[2].shapes[4][4]==14)
-- At 292.7 the ready shape and damage callback agreed in X/Z but
-- differed vertically by 5.05 m. Resolve on the child's real height.
local w={uid=3,root=pos(10,0,12),expires=20,points={}}
D.add(w,D.types[2479762280],pos(10,5.05,-1),10,"spawn")
o.mounted,o.target_unique_index,o.facing_bearing_deg=false,3,0
D.sample(w,o,10.04)
assert(o.ground_events[1].uncertain_y and D.gap(o.hurt_pose,o.ground_events[1],0)<0)
assert(not D.commit(o,10.04,"pierce",.20))
D.add(w,D.types[3854843489],pos(10,0,-1),11,"setup")
assert(#w.points==1 and w.points[1].id==28 and not w.points[1].uncertain_y)
assert(math.abs(w.child_match.dy+5.05)<.0001)
print("Independent beam, four-segment impact, mounted route, wrong caster and delayed terrain snap passed")
