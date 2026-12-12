local Combat=require("orange.combat")
local Edge=require("orange.sharpness")
local GS=require("orange.gs_defense")
local function obs()
    return {target_profile="rey_dau",target_found=true,weapon_type=0,quest_id=450,target_unique_index=17,
        target_object_address="1234",playing=true,target_hp=16000,action_name="app.Em0156_00Action.cSearchFly",
        distance=180,health_ratio=.95,stamina_ratio=.8,sharpness=680,sharpness_color=4,sharpness_max_color=5,
        motion_bank_id=2,motion_id=100,action_frame=9,sharpness_full=false,bearing_deg=0,facing_bearing_deg=-15,
        mounted=true,mount_navigating=true,in_combat=false,drawn=false,move_action_enabled=true,
        hunter_action_name="app.PlayerCommonAction.cPorterRideDash"}
end
local o,c=obs(),Combat.new()
local i=c:step(o,0)
assert(i and i.riding_maintenance and i.item=="whetstone")
Edge.sent(c,o,0)
assert(not c:step(o,.25) and o.sharpening.state=="pending")
o.sharpness,o.sharpness_color=600,5
assert(not c:step(o,2.3) and o.sharpening.state=="confirmed")
for k,v in pairs({mounted=false,mount_navigating=false,sharpness_full=true,sharpness_color=5,
    distance=70,damage_action=true,health_ratio=.3,item_pending=true,drawn=true}) do
    o=obs()
    o[k]=v
    assert(not Edge.request(Combat.new(),o,10,"cPorterRideDash"),k)
end
o=obs()
o.in_combat=true
assert(Edge.request(Combat.new(),o,10,"cPorterRideDash"))
o.action_name="app.Em0156_00Action.cRailgun"
assert(not Edge.request(Combat.new(),o,10,"cPorterRideDash"))
o,c=obs(),Combat.new()
o.sharpness_color,o.sharpness,o.sharpness_full=5,600,true
Edge.observe(c,o,0)
o.sharpness,o.sharpness_full=250,false
assert(Edge.request(c,o,1,"cPorterRideDash"))
Edge.sent(c,o,1)
o.sharpness,o.sharpness_color=695,4
Edge.observe(c,o,2)
assert(o.sharpening.state=="pending","lower tier is not restored sharpness")
Edge.observe(c,o,10)
assert(o.sharpening.state=="unconfirmed")

local function melee()
    local v=obs()
    v.in_combat,v.mounted,v.drawn,v.hostile_target_is_player=true,false,true,true
    v.action_name,v.motion_bank_id,v.motion_id,v.action_frame="app.Em0156_00Action.cTurningBite",50,202,1
    v.aim_kind,v.aim_distance,v.aim_height,v.aim_bearing_deg,v.aim_age="head",5,1,4,.04
    v.hunter_action_name,v.hunter_motion_id="app.Wp00Action.cMove",30
    v.hunter_motion_bank_id,v.hunter_action_frame=20,11
    v.distance,v.target_parry_activated_count=8.5,0
    return v
end
o,c=melee(),Combat.new()
i=c:step(o,0)
assert(i.action=="offset" and i.duration>1 and i.duration<1.3)
o.hunter_action_name="app.Wp00Action.cParryCharge"
c:step(o,.28)
o.target_parry_activated_count=1
o.hunter_action_name="app.Wp00Action.cParrySlash"
o.hit_count=5
assert(not c:step(o,.65) and o.offset_response.state=="startup","do not chase generic hit")
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cCloseMove",481,12
assert(not c:step(o,1.12) and o.offset_response.state=="confirmed")
o.hunter_action_frame=22
i=c:step(o,1.27)
assert(i.action=="attack" and i.offset_follow and i.forward)
assert(not c:step(o,1.35),"no repeat")
o.hunter_action_name="app.Wp00Action.cCloseSlash"
c:step(o,1.48)
assert(o.offset_response.state=="follow_observed")
for k,v in pairs({hostile_target_is_player=false,health_ratio=.5,aim_age=.4,action_frame=45,
    motion_id=262,facing_bearing_deg=60}) do
    o=melee()
    o[k]=v
    i=Combat.new():step(o,0)
    assert(not i or i.action~="offset",k)
end
o,c=melee(),Combat.new()
o.action_name,o.motion_id="app.Em0156_00Action.cHookRightWing",266
assert(c:step(o,0).action=="offset")
local Offset=require("orange.offset")
local h=melee()
h.action_name,h.motion_id="app.Em0156_00Action.cHookRightWing",266
h.motion_leaf={bank=2,id=222,frame=1,finish=45,weight=.90}
local quick=Offset.short_tell(h,"cHookRightWing",0)
h.motion_leaf.id,h.motion_leaf.finish=224,65
local longer=Offset.short_tell(h,"cHookRightWing",0)
assert(quick and longer and longer-quick>.29)
h.motion_leaf.weight=.37
assert(not Offset.short_tell(h,"cHookRightWing",0))
o.hunter_action_name="app.Wp00Action.cParrySlash"
c:step(o,.31)
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cParrySlashHitM",479,53
o.parry_target_address,o.parry_success="different",true
i=c:step(o,.73)
assert(not (i and i.offset_follow) and not c.offset_probe)

o,c=melee(),Combat.new()
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cDodge",60,34
o.threat_timeline={phase=2}
i={action="strafe",sprint=true,direction="left"}
assert(GS.roll_exit(o,"cDodge","cRailgunPetitFly",i) and not i.sprint and i.direction=="left")
o.threat_timeline,o.rey_recovery_frames=nil,145
i={action="approach",sprint=true}
assert(not GS.roll_exit(o,"cDodge","cToRailgunAttack",i) and i.sprint and o.roll_sheathe.allowed)
o.hunter_action_frame=25
assert(GS.window("cWpDodgeOff",4,"dodge")[2]==40 and GS.window("cWpMoveOff",3,"dodge")[2]==51)
c.hunter_move,o.hunter_motion_id="cWpMoveOff",3
GS.expect(c,o,1,{action="dodge"})
GS.observe(c,o,1.30,"cWpMoveOff")
assert(c.expected_defense and not o.gs_response)
GS.observe(c,o,1.53,"cDodge")
assert(o.gs_response.result=="observed")
print("Riding maintenance, guarded offset follow-ups, roll-to-sheathe and buffered dodge confirmed")
o,c=obs(),Combat.new()
local function initial()return 4,20,true end
local function correct()return 20,20,true end
local function begin()return {action="use_item",item="whetstone",riding_maintenance=true} end
local handled,key=Edge.selection(c,o,0,initial,begin())
assert(handled and key.action=="next_item")
handled,key=Edge.selection(c,o,.2,correct,nil,"riding to target")
assert(handled and not key)
handled,key=Edge.selection(c,o,.35,correct,nil,"riding to target")
assert(handled and key.action=="use_selected" and c.sharpening)
c=Combat.new()
Edge.selection(c,o,0,correct,begin())
assert(not Edge.selection(c,o,.2,correct,{action="dodge"}))
assert(not c.sharpen_select and not c.sharpening)
o,c=melee(),Combat.new()
o.action_name,o.motion_id,o.action_frame="app.Em0156_00Action.cHookRightWing",266,5.38
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cStrongCharge",321,22
o.move_action_enabled=false
i=c:step(o,0)
assert(i and i.action=="charge" and i.sustain)
o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=21,13,12
o.action_frame=30
assert(not c:step(o,.38) and o.order_result.state=="continuing")
o.motion_bank_id,o.motion_id,o.action_frame=2,226,14
i=c:step(o,.84)
assert(i and i.action=="tackle")
print("Whetstone: confirmed selection and combat interruption; hook: hold, confirm, tackle passed")
