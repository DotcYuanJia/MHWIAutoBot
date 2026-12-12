local Preview=require("orange.hit_preview")
local Policy=require("orange.hit_policy")
local Response=require("orange.gs_response")
local C=require("orange.combat")
local function sample(id)
    return {target_id=23,target_profile="rey_dau",target_unique_index=71,target_object_address="A",target_found=true,
        target_legendary=2,weapon_type=0,quest_id=450,mounted=false,in_combat=true,health_ratio=.8,stamina_ratio=1,
        drawn=true,distance=3.7,bearing_deg=32,facing_bearing_deg=110,target_hp=33353,
        player_position={x=0,y=1,z=0},target_position={x=3.7,y=0,z=0},enemy_state={angry=true},
        motion_bank_id=50,motion_id=id or 315,action_frame=124,motion_leaf={bank=2,id=297,tree_end=128.05},
        action_name="app.Em0156_00Action.cBladeSlam",move_action_enabled=false,hunter_motion_bank_id=20,
        hunter_motion_id=341,hunter_action_name="app.Wp00Action.cAttackToWalkLater",hunter_action_frame=104,
        gs_flags={},gs_tracks={slot=0,slots=3,dodge={source="bits",open=true}},
        exchange={},rey_attention={source="module_and_command",player=false},body_attack_shapes=0,
        enemy_target_category=2,targeting_player=false,head_age=.02,
        rey_ai={at=9.99,state=2,interrupt=-1,table_id=1,move="app.Em0156_00Action.cBladeSlam",main={category=2}}}
end
for _,id in ipairs({315,316}) do
    local o=sample(id)
    local q=Preview.hint(o,10)
    assert(q and q.from==id and q.id==id-14 and q.bank==2 and q.request==9 and q.binding==id-297)
    assert(math.abs(q.start-10-7.05/70)<.0001)
    o.action_frame=70;assert(not Preview.hint(o,10))
    o.action_frame=120;o.action_name="app.Em0156_00Action.cDamageMax"
    assert(not Preview.hint(o,10))
end
local c,o=C.new(),sample()
local q={source="joints",at=10,uid=71,from=315,destination=301,danger_set=9,request=9,
    state="preview_risk",total=24,tracks=24,eta=.17,entry=.18,roll={sector=4,margin=.6}}
o.hit_forecast=q
assert(Policy.read(o,10.001)==q)
local name="cAttackToWalkLater"
assert(Response.slam(c,o,10,name,"cBladeSlam",q)=="wait")
o.motion_bank_id,o.motion_id,o.action_frame=2,301,6
o.hit_forecast=nil;o.bearing_deg=78
local mode,index=Response.slam(c,o,10.12,name,"cBladeSlam")
assert(mode=="sector" and index==5,"rotate retained world direction into the new camera")
o.target_object_address="B"
assert(not Response.slam(c,o,10.14,name,"cBladeSlam"))
o=sample();o.hit_forecast=q
q.total=23;q.tracks=23
assert(not Policy.read(o,10.001))
assert(not Response.slam(c,o,10,name,"cBladeSlam"))
q.total,q.tracks,q.entry,q.eta=24,24,.09,.09
assert(Response.slam(c,o,10.01,name,"cBladeSlam",q)=="sector")
o.rey_attention.player=true;o.hit_forecast=nil
assert(not Response.slam(c,o,10.01,name,"cBladeSlam"))
o=sample()
local bot=C.new()
local first,note=bot:step(o,10)
assert(not first and note=="reserve free roll for crossing wing")
-- No old roll is injected into this second observation.
o.motion_id,o.motion_bank_id,o.action_frame=301,2,6
o.motion_leaf=nil;o.body_attack_shapes=24;o.body_attack_distance=3.3
local evade=bot:step(o,10.145)
assert(evade and evade.action=="dodge")
print("Slam: mirrored 24-capsule preview, continuity, immediate overrides, delayed free roll and camera transform")
local X=require("orange.exchange")
local D=require("orange.discharge")
-- 998c5a L463. A remote, fully tracked sweep must not consume
-- the ready roll. A real approach immediately revokes the wait.
c,o=C.new(),sample()
o.motion_bank_id,o.motion_id,o.action_frame=2,86,66.4
o.body_attack_shapes,o.body_attack_distance=16,5.13
local sweep={uid=71,source="active",complete=true,danger_set=2,total=16,tracks=16,lower=2.23,gap=4.89}
assert(X.wait_roll(c,o,10,name,"cSlashLeftDouble",sweep))
sweep.eta,sweep.entry=.09,.11
assert(not X.wait_roll(c,o,10.02,name,"cSlashLeftDouble",sweep))
sweep.eta,sweep.entry=nil,nil
sweep.tracks=15
assert(not X.wait_roll(c,o,10.03,name,"cSlashLeftDouble",sweep))
-- 998c5a L394. The sphere exists now, but the current hunter pose
-- is still outside it. Evaluate the rest of the running path.
c,o=C.new(),sample()
o.drawn=false;o.move_action_enabled=true;o.bearing_deg=0
o.ground_uid=71;o.ground_events={{id=17,x=3.9,y=.5,z=0,radius=2.5,at=10.01}}
o.hurt_pose={at=10,hunter_source="live",velocity={6,0,0},hunter={{0,.2,0,0,.7,0,.3,1},{0,.8,0,0,1.45,0,.3,1}}}
local route=D.route(c,o,10)
assert(route and route.onward<0 and route.clear and route.sector~=0)
o.hurt_pose.velocity={-6,0,0}
assert(not D.route(c,o,10))
