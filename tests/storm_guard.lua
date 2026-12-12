local G=require("orange.storm_guard")
local C=require("orange.combat")
local GS=require("orange.gs_defense")
local function sample()
    return {quest_id=450,target_profile="rey_dau",target_anatomy="rey_dau",target_legendary=2,
        target_unique_index=21,target_found=true,target_hp=25000,weapon_type=0,
        hunter_action_name="app.Wp00Action.cMove",hunter_action_frame=10,hunter_motion_bank_id=20,hunter_motion_id=31,
        action_name="app.Em0156_00Action.cSlashLeftDouble",action_frame=109,motion_bank_id=2,motion_id=86,
        player_position={x=0,y=0,z=0},target_position={x=8,y=0,z=0},distance=8,drawn=true,
        health_ratio=.9,stamina_ratio=.9,mounted=false,move_action_enabled=true,damage_action=false,
        bearing_deg=0,facing_bearing_deg=12,in_combat=true,hit_count=2}
end
local o,c=sample(),C.new()
c.offset_probe={uid=21,at=-1,seen=0,hold=.9,origin="cSlashLeftDouble",started=true}
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cParrySlashHitM",480,20
o.parry_state=2
c:step(o,0)
o.action_frame,o.hunter_action_frame=119,30
c:step(o,.17)
o.action_frame,o.hunter_action_frame=132,43
c:step(o,.39)
o.action_name="app.Em0156_00Action.cToSlashLeftDoubleSecond"
o.motion_bank_id,o.motion_id,o.action_frame=50,180,6
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cAttackToWalk",345,2
c:step(o,.65)
o.action_frame=19
local input=c:step(o,.86)
assert(input and input.storm_guard and input.action=="guard" and o.storm.after_offset)
assert(input.duration>.55,"cover both clusters")
o.hunter_action_name,o.guard_active,o.just_guard_action="app.Wp00Action.cGuardReaction_Tech",true,true
c:step(o,1.01)
assert(o.storm_result.result=="perfect" and o.storm_result.after_offset)
assert(not o.offset_response or not o.offset_response.proof,"no invented parry success")
for _,v in ipairs({{"cTurningBite",128,27},{"cTailSlam",256,68},{"cBladeSlam",301,17},
        {"cBladeGlideFromGlide",27,15},{"cBladeSwingFly",99,16}}) do
    o,c=sample(),C.new()
    o.motion_id,o.action_frame=v[2],v[3]
    for _,t in ipairs({0,.32,.62,.87}) do G.observe(c,o,t,v[1],"cMove") end
    assert(o.storm and o.storm.origin==v[1])
    assert(not G.guard(c,o,.87,"cMove",.11,true),"live physical contact wins")
    local i=G.guard(c,o,.87,"cMove",.11,false)
    assert(i and i.action=="guard")
    o.hunter_action_name="app.Wp00Action.cGuard"
    o.guard_active=true
    G.observe(c,o,.93,v[1],"cGuard")
    assert(not o.storm_result)
    G.observe(c,o,1.23,v[1],"cGuard")
    assert(o.storm_result.result=="stance_only")
end
o,c=sample(),C.new()
G.observe(c,o,0,"cSlashLeftDouble","cMove")
o.player_position.x=6
o.action_frame=165
G.observe(c,o,.36,"cSlashLeftDouble","cMove")
assert(not o.storm,"already clear")
o.player_position.x=0
o.target_unique_index=22
G.observe(c,o,.44,"cSlashLeftDouble","cMove")
assert(not o.storm,"target change")
o,c=sample(),C.new()
o.motion_id,o.action_frame=129,82
o.ground_uid=21
o.ground_events={{at=1.12,id=16,x=1,y=0,z=1,radius=3}}
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cSpiritVerticalSlash2",248,165
input=c:step(o,1)
assert(not input or input.action~="guard","locked finisher cannot guard")
assert(GS.window("cParrySlashHitM",480,"guard")[2]==86)
assert(GS.window("cAttackToWalk",345,"guard")[1]==0)
print("Ground guards: post-offset, direct marks, five move families, lockouts and real perfect flags passed")
