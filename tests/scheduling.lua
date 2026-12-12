local Combat=require("orange.combat")
local c=Combat.new()
local o={target_found=true,target_unique_index=1,target_anatomy="rey_dau",target_profile="rey_dau",
    action_name="app.Em0156_00Action.cRailgunPetitFly",weapon_type=0,hunter_action_name="app.Wp00Action.cIdle",
    motion_bank_id=50,motion_id=206,action_frame=0,move_action_enabled=true,distance=14,
    health_ratio=1,stamina_ratio=1,mounted=false,drawn=false,bearing_deg=0}
local function step(t,f)
    o.action_frame=f
    local i=c:step(o,t)
    return i and i.action
end
assert(step(0,0)=="strafe" and o.threat_timeline.forecast==106 and o.threat_timeline.remaining==159)
local a=o.threat_timeline.action_id
o.motion_bank_id,o.motion_id=2,137
assert(step(1.40,0)=="strafe" and o.threat_timeline.action_id==a)
assert(step(1.77,22)~="dodge","the first marker is a warning")
assert(step(2.55,69)=="dodge")
assert(step(2.64,74)~="dodge")
o.drawn,o.health_ratio,o.inventory=true,.007,{potion=10}
o.hunter_action_name,o.move_action_enabled="app.Wp00Action.cDodge",true
o.distance,o.head_facing_player_deg,o.head_axis_offset,o.hostile_target_is_player=27,78,8.91,false
o.action_frame=104.34
local between=c:step(o,3.14)
assert(o.threat_timeline.between and o.threat_timeline.next_release==153)
assert(between and between.action=="strafe" and not between.sprint and not between.side_item,
    "ab5b83: no sheathe, heal or slash between air shots")
o.distance,o.health_ratio,o.inventory,o.drawn,o.hostile_target_is_player=14,1,nil,false,true
o.hunter_action_name="app.Wp00Action.cIdle"
assert(step(3.30,114)~="dodge" and o.threat_timeline.phase==2)
assert(step(3.82,145)=="dodge","second independent release")
o.target_unique_index=2
assert(step(4,5)~="dodge")

-- One physical sample read twice does not supply a second velocity.
c=Combat.new()
o={body_attack_shapes=2,body_attack_distance=6,body_attack_set=7,body_attack_resource=32,
    body_attack_shape="sphere",body_attack_index=0,body_attack_activation=1,body_attack_at=0,
    target_unique_index=123,target_profile="rey_dau"}
assert(not c:body_threat(o,0))
o.body_attack_index,o.body_attack_at,o.body_attack_distance=1,.1,3.5
assert(not c:body_threat(o,.1))
o.body_attack_distance=1.9
local _,eta=c:body_threat(o,.12)
assert(not eta)
o.body_attack_activation,o.body_attack_at,o.body_attack_distance=2,.15,6
assert(not c:body_threat(o,.15))
o.body_attack_at,o.body_attack_distance=.20,4.2
local danger,lead=c:body_threat(o,.21)
assert(danger and lead>0)
assert(not c:body_threat(o,.5),"stale shape is not live")
o.body_attack_at,o.body_attack_distance,o.body_attack_ambiguous=.51,1.2,true
danger,lead=c:body_threat(o,.51)
assert(danger and not lead,"absolute contact still matters without a unique direction")
print("Threat scheduling: shot phases, warning gates, continuity and duplicate physics timestamps passed")
