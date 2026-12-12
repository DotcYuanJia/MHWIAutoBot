local R=require("orange.gs_response")
local T=require("orange.rey_target")
local GS=require("orange.gs_planner")
local C=require("orange.combat")
local X=require("orange.exchange")
local function scenario()
    local c=C.new()
    local o={target_unique_index=4,target_id=23,target_object_address="p",target_found=true,quest_id=450,
        weapon_type=0,target_profile="rey_dau",target_legendary=2,drawn=true,mounted=false,
        stamina_ratio=.8,health_ratio=.26,damage_action=false,prone=false,move_action_enabled=false,
        action_name="app.Em0156_00Action.cRailgunShortRange",motion_id=364,motion_bank_id=2,action_frame=51,
        hunter_action_name="app.Wp00Action.cDownFaceUpToMove",hunter_motion_id=169,hunter_motion_bank_id=20,hunter_action_frame=72,
        gs_flags={guard_locked=false},gs_tracks={slot=0,slots=3,guard={pre=true,open=true,source="bits"}},
        distance=14,facing_bearing_deg=-160,player_position={x=0,z=0},rail_point={x=1,z=6.4},rail_point_source="warning",
        rail_point_age=.3,rey_tempo={rate=63,serial=2},exchange={}}
    return c,o
end
local c,o=scenario()
o.action_frame=48
assert(not R.rise(c,o,6.95,"cDownFaceUpToMove","cRailgunShortRange"))
o.action_frame=51
local i=R.rise(c,o,7,"cDownFaceUpToMove","cRailgunShortRange")
assert(i.action=="guard" and i.duration>.79 and c.burst_guard>7.78)
c,o=scenario()
o.gs_flags.guard_locked=true
assert(not R.rise(c,o,7,"cDownFaceUpToMove","cRailgunShortRange"))
o.gs_flags.guard_locked=false
o.hunter_action_name="app.Wp00Action.cSlidingSlash2Land"
o.hunter_motion_id=408;o.hunter_action_frame=92
assert(R.rise(c,o,7,"cSlidingSlash2Land","cRailgunShortRange").action=="guard")
c,o=scenario()
o.drawn=false;o.move_action_enabled=true;o.facing_bearing_deg=-12
local q={source="active",entry=.22,tracks=8,total=8,danger_set=7,impact_angle=12,gap=3.1}
local hold,note=R.running_guard(c,o,8,"cDash","cToBladeGlideFromGroundToGroundAttack",q)
assert(not hold and note and not c.evaded)
q.entry=.145
assert(R.running_guard(c,o,8.08,"cDash","cToBladeGlideFromGroundToGroundAttack",q).action=="guard")
c,o=scenario()
o.drawn=false;o.move_action_enabled=true;o.facing_bearing_deg=-112
assert(not R.running_guard(c,o,8,"cDash","cToBladeGlideFromGroundToGroundAttack",q))
o.move_action_enabled=false;c.hunter_since=8
assert(R.slope(c,o,8.1,"cSlidingSign","glide").action=="release")
local retry,why=R.slope(c,o,8.16,"cSlidingSign","glide")
assert(not retry and why and not c.evaded)
o.move_action_enabled=true
assert(not R.slope(c,o,8.26,"cRun","glide"))
o.exchange.frames=190
assert(X.before_attack(c,o,8.26,"cSlidingFromSign"))
o.exchange.frames=246
assert(not X.before_attack(c,o,8.26,"cSlidingFromSign"))
c,o=scenario()
o.guard_active=true
c.block_carry={at=2,last=2,impact=2.35,expires=2.51,source="pulse",owner="p",uid=4}
assert(GS.covering(c,o,"cGuard",2.17))
assert(GS.covering(c,o,"cGuard",2.38))
assert(not GS.covering(c,o,"cGuard",2.52))
o.rey_ai={state=2,interrupt=-1,table_id=1,at=5,move=o.action_name,main={category=0}}
o.enemy_target_age=.13;o.enemy_target_category=0;o.targeting_player=true;o.hostile_target_is_player=false
T.observe(o,5.08)
assert(T.player(o) and o.rey_attention.different)
o.rey_ai.main.category=2
T.observe(o,5.09)
assert(T.player(o)==nil and o.rey_attention.source=="retargeting")
o.targeting_player=false;o.enemy_target_category=2
T.observe(o,5.12)
assert(T.player(o)==false)
T.observe(o,5.6)
assert(not o.rey_attention)
print("Response: rising defense, slide, paired target, body timing and pulse coverage")
-- A natural sleep on the way back to the nest uses a different flag.
local Wake=require("orange.wakeup")
local Hit=require("orange.discharge")
c,o=scenario()
o.target_anatomy="rey_dau"
o.action_name="app.Em0156_00Action.cSleep"
o.sleep_active,o.sleep_self,o.motion_bank_id,o.motion_id=false,true,4,41
assert(Wake.loop(o) and Wake.sleeping(o))
o.mounted=true
assert(not Wake.loop(o) and not Wake.sleeping(o))
o.mounted=false;o.sleep_self=false
assert(not Wake.sleeping(o))
o.sleep_self=true;o.motion_id=40
assert(not Wake.sleeping(o))
c,o=scenario()
o.hunter_action_name="app.PlayerCommonAction.cDash"
o.move_action_enabled,o.drawn=true,false
o.player_position={x=0,y=0,z=0}
o.target_position={x=8,y=0,z=0}
o.bearing_deg,o.motion_id,o.motion_bank_id,o.action_frame=0,99,2,91
o.ground_uid=4
o.ground_events={{at=1.08,x=0,y=.5,z=-3.25,radius=2,id=28}}
o.hurt_pose={at=1,hunter_source="live",hunter={{0,0,0,0,1,0,.4,1},{0,1,0,0,1.75,0,.4,1}}}
local sector=Hit.alternative(c,o,1,"left","cBladeSwingFly")
assert(sector and sector~=6 and o.exchange.flank.step>.22 and o.exchange.flank.roll<0)
o.body_attack_shapes=1
assert(not Hit.alternative(c,o,1,"left","cBladeSwingFly"))
o.body_attack_shapes=0;o.ground_uid=999
assert(not Hit.alternative(c,o,1,"left","cBladeSwingFly"))
