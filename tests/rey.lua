local Combat=require("orange.combat")
local Rey=require("orange.rey")
local function obs(move,bank,clip,f)
    return {weapon_type=0, target_profile="rey_dau",target_anatomy="rey_dau",target_id=23,
        action_name="app.Em0156_00Action."..move, motion_bank_id=bank,motion_id=clip,action_frame=f,
        target_found=true,target_unique_index=50,quest_id=450,target_hp=30000,health_ratio=.95,stamina_ratio=.9,
        mounted=false,drawn=true,move_action_enabled=true,hunter_action_name="app.Wp00Action.cMove",
        hunter_motion_bank_id=20,hunter_motion_id=1,hunter_action_frame=10,in_combat=true,distance=8,
        aim_kind="head",aim_reachable=true,aim_distance=3,aim_height=1,aim_bearing_deg=0,
        head_axis_offset=1,head_axis_along=2,bearing_deg=0,facing_bearing_deg=0}
end
local function check(o,expected,c,t)
    local i,why=(c or Combat.new()):step(o,t or 0)
    assert((i and i.action)==expected,tostring(expected).." expected, got "..tostring(i and i.action).." ("..why..")")
    return i
end
local c=Combat.new()
local o=obs("cToRailgunAttack",50,163,100)
check(o,"strafe",c)
o.action_frame=107
check(o,"dodge",c,.11)
o.distance,o.action_frame=31,99
check(o,"dodge")
o=obs("cTailSlam",50,280,43)
check(o,"strafe")
o.motion_bank_id,o.motion_id,o.action_frame=2,256,54
check(o,"guard")
o.action_frame=119
check(o,"dodge")
o=obs("cBladeSwingFly",2,98,8)
check(o,"dodge")
o.distance,o.action_frame=12.35,2
check(o,"strafe")
o.distance,o.action_frame=4.23,11.5
check(o,"dodge")
o.target_profile="generic"
assert(not Rey.impact(o,"cBladeSwingFly"))
o=obs("cBladeSwingFly",50,243,42)
o.distance=23.7
o.hunter_action_name="app.Wp00Action.cAttackToWalk"
local cross=check(o,"strafe")
assert(not cross.forward and not cross.sprint,"no sprint chase into an active wing dive")
for _,name in ipairs({"cBladeSwing","cBladeSwingFly","cBladeSwingFromGlide"}) do
    o=obs(name,50,243,58.04)
    o.target_legendary,o.distance,o.health_ratio=2,32.8,.21
    o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.PlayerCommonAction.cDownFaceUpStandUp",168,81.47
    o.damage_action,o.prone,o.cancel_pre_dodge=false,false,true
    local input=check(o,"strafe")
    assert(not input.sprint and not input.side_item,"95fea6 must keep the blade out for the late entry")
    o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cMove",30,20
    o.motion_bank_id,o.motion_id,o.action_frame,o.distance=2,98,6.79,12.89
    check(o,"dodge")
end
o=obs("cBladeSlam",50,316,111)
o.motion_leaf={bank=2,id=297,finish=140,frame=111,weight=.89}
check(o,"strafe")
o.motion_leaf.id,o.motion_leaf.finish=295,115
check(o,"dodge")
o=obs("cRailgunShortRange",50,355,21)
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cStrongCharge",322,26
assert(check(o,"tackle").confirmed_charge)
assert(not Rey.charge_exit(o,"cRailgunShortRange",45))
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cStrongVerticalSlash",237,74
check(o,"dodge")
o.motion_bank_id,o.motion_id,o.action_frame=2,363,38
o.hunter_action_name="app.Wp00Action.cAttackToWalk"
assert(not check(o,"strafe").sprint)
o=obs("cToRailgunShortRangeTakeOff",2,365,7)
o.bearing_deg,o.drawn=23.5,false
assert(check(o,"dodge").direction~="back","do not retreat down the firing line")
o.head_bearing_deg,o.bearing_deg,o.head_age,o.head_axis_along=0,0,.05,6
o.head_axis_signed=2
check(o,"strafe")
o.action_frame=12
o.head_axis_signed=1
assert(check(o,"dodge").direction=="back_left","keep the correct side and clear the ground impact")
o.head_axis_signed=-1
assert(check(o,"dodge").direction=="back_right","mirror diagonal escape on the opposite side")
local lane={}
local yaw=Rey.escape_angle(lane,o,0)
o.head_axis_signed=.2
assert(yaw>0 and Rey.escape_angle(lane,o,.12)>0)
assert(not Rey.escape_angle(lane,o,1))
o=obs("cToRailgunFly",50,169,94.7)
o.distance,o.head_axis_signed,o.head_age,o.head_axis_along,o.head_bearing_deg=35.9,-1.21,.02,29,4
check(o,"strafe")
o.action_frame=104
check(o,"dodge")
o.motion_id,o.action_frame,o.health_ratio,o.drawn=170,77,.47,false
o.hunter_action_name,o.inventory="app.PlayerCommonAction.cDash",{dust_of_life=2}
local late=check(o,"strafe")
assert(late.sprint and not late.side_item,"don't start a powder during the release window")
o.action_frame=4
assert(check(o,"strafe").side_item=="dust_of_life","early lateral escape can carry powder")
-- At 1207.06s the old controller rolled camera-forward from a flank
-- directly toward the cannon, losing 105 HP. Both signs lead away now.
o=obs("cToRailgunAttack",50,164,106)
o.head_bearing_deg,o.bearing_deg,o.head_age,o.head_axis_along=35,90,.05,.25
for _,side in ipairs({-2.71,2.71}) do
    o.head_axis_signed=side
    assert(check(o,"dodge").direction~="forward")
end
o=obs("cBladeGlideFromGlide",2,27,3)
o.mounted,o.drawn,o.body_attack_set,o.body_attack_shapes=true,false,7,2
o.hunter_action_name="app.PlayerCommonAction.cPorterRideRun"
local mounted=check(o,"strafe")
assert(mounted.sprint and mounted.direction=="left" and o.ride_crossing=="glide")
o.hunter_action_name="app.PlayerCommonAction.cPorterRideRescueShort"
assert(not Rey.ride_crossing(o,"cBladeGlideFromGlide","glide"),"never interfere with an ongoing rescue")
o.hunter_action_name="app.PlayerCommonAction.cPorterRideRun"
o.action_name,o.body_attack_shapes="app.Em0156_00Action.cWalk",0
check(o,"dismount")
o=obs("cBladeSwingFly",50,242,55.65)
o.mounted,o.drawn,o.distance,o.hunter_action_name=true,false,26.59,"app.PlayerCommonAction.cPorterRideRun"
assert(check(o,"strafe").sprint and o.ride_crossing=="wing")
o.distance=48
check(o,nil)
o=obs("cToRailgunAttack",2,46,120)
o.distance,o.health_ratio,o.drawn,o.inventory=56,.12,false,{dust_of_life=2,lifepowder=3}
o.hunter_action_name="app.PlayerCommonAction.cDash"
o.item_pending,o.pending_item_name=true,"dust_of_life"
c=Combat.new()
assert(not check(o,"strafe",c).side_item,"don't mount or double use during an unconfirmed heal")
o.item_pending,o.pending_item_name=false,nil
c.retries.dust_of_life={count=2,after=5,tries=1}
assert(check(o,"strafe",c,.5).side_item=="lifepowder","fall back to a different available stack")
for name,count in pairs(o.inventory) do
    for n=1,2 do c:powder_receipt({name=name,count=count},count,false) end
end
o.inventory.mega_potion=10
local drink=check(o,"strafe",c,35)
assert(not drink.sprint and drink.side_item=="mega_potion","no endless unverified powders")
o.inventory.dust_of_life=1
assert(c:heal_item(o,42,true)=="dust_of_life","new stack count unlocks the quick item")
o=obs("cToRailgunBackStepAttack",2,249,221)
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cStrongVerticalSlash",237,61
check(o,nil)
o.action_frame=52
check(o,"charge")
o=obs("cToRailgunAttack",50,166,205)
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cVerticalSlash",213,44
check(o,"charge")
o=obs("cRailgunMiddle",50,247,164)
assert(Rey.recovery(o,"cRailgunMiddle")==11)
o=obs("cToRailgunFly",2,64,150)
o.drawn,o.hunter_action_name=false,"app.PlayerCommonAction.cRun"
o.aim_bearing_deg,o.facing_bearing_deg=90,0
assert(check(o,"attack").draw_direction=="right")
o.action_frame=308
check(o,"turn")
o=obs("cSlashLeftDouble",2,86,130)
o.player_position={x=0,z=0}
c=Combat.new()
assert(not Rey.spark(c,o,0,"cSlashLeftDouble"))
o.action_name="app.Em0156_00Action.cToSlashLeftDoubleSecond"
o.motion_bank_id,o.motion_id,o.action_frame=50,180,32
check(o,"dodge",c,.72)
o.player_position.x=6
assert(not Rey.spark(c,o,.8,"cToSlashLeftDoubleSecond"))
o.inventory={ancient_potion=1,dust_of_life=2,lifepowder=3,mega_potion=10}
o.health_ratio=.3
assert(c:heal_item(o,2,true)=="ancient_potion")
o.health_ratio=.5
assert(c:heal_item(o,2,true)=="dust_of_life")
o.inventory.dust_of_life=0
assert(c:heal_item(o,2,true)=="lifepowder")
o=obs("cSlashLeftDouble",2,86,77)
o.facing_bearing_deg,o.body_attack_facing_deg=-103,-29
o.body_attack_set,o.body_attack_shapes,o.body_attack_distance=2,1,.5
check(o,"dodge")
o=obs("cBladeSlam",50,315,84)
o.drawn=false
check(o,"strafe")
o.action_frame=111
check(o,"dodge")
o=obs("cRailgun",50,152,3)
c=Combat.new()
check(o,"strafe",c,0)
o.action_frame=85
assert(check(o,"strafe",c,1.45).sprint,"d01940: don't buffer a cut before the railgun")
o=obs("cStungun",50,176,34)
check(o,"strafe")
o.motion_bank_id,o.motion_id,o.action_frame,o.drawn=2,78,26,false
check(o,"dodge")
local Wake=require("orange.wakeup")
o=obs("cDamageSleep",4,41,5)
assert(not Wake.loop(o))
o.sleep_active=true
assert(Wake.loop(o))
o.target_anatomy="rathalos"
assert(not Wake.loop(o))
o=obs("cToSlashRightDoubleSecond",2,86,284)
o.health_ratio,o.distance,o.aim_distance,o.inventory=.53,13.7,11.8,{lifepowder=3,potion=10}
o.hunter_action_name,o.drawn="app.PlayerCommonAction.cDash",false
local chase=check(o,"approach")
assert(chase.sprint and chase.side_item=="lifepowder","heal during an existing chase")
o.action_frame=316
assert(not check(o,"approach").side_item,"next windup is too close to start a powder")
o.action_frame,o.inventory=284,{potion=10}
assert(not check(o,"approach").side_item,"never force a slow drink into a chase")
o=obs("cToRailgunShortRangeTakeOff",2,365,5.88)
o.move_action_enabled,o.drawn,o.hunter_action_name=false,false,"app.PlayerCommonAction.cSlidingSign"
c=Combat.new()
assert(not check(o,"strafe",c).sprint)
o.move_action_enabled,o.action_frame,o.hunter_action_name=true,12.94,"app.PlayerCommonAction.cRun"
check(o,"dodge",c,.094)
print("Rey Dau: shot, tail, dive, dismount, recovery, delayed ground hit and quick healing passed")
