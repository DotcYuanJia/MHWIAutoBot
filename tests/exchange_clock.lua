local Combat=require("orange.combat")
local X=require("orange.exchange")
local GS=require("orange.gs_planner")
local function frame()
    return {quest_id=450,weapon_type=0,target_id=23,target_profile="rey_dau",target_anatomy="rey_dau",
        target_legendary=2,target_found=true,target_unique_index=1,target_object_address="ptr",target_hp=5873.99,
        health_ratio=.68,stamina_ratio=.9,drawn=true,mounted=false,in_combat=true,damage_action=false,
        player_position={x=0,z=0},target_position={x=11,z=0},distance=11,bearing_deg=0,facing_bearing_deg=0,
        hunter_action_name="app.Wp00Action.cWpMoveOff",hunter_motion_bank_id=20,hunter_motion_id=3,
        hunter_action_frame=31,move_action_enabled=true,exchange={},rey_tempo={rate=63,serial=1},
        action_name="app.Em0156_00Action.cBladeSwing",motion_bank_id=2,motion_id=99,action_frame=126}
end
-- 0f370c L1160.66s. The ground wing had finished, reach survived,
-- and the missing category used to terminate the entire quest.
for _,id in ipairs({96,99})do
    local c,o=Combat.new(),frame()
    o.motion_id=id
    for i,f in ipairs({123,125,126,140,165,186})do
        o.action_frame=f
        local action,note=c:step(o,i/10)
        assert(type(note)=="string")
        if f>=125 then assert(o.rey_recovery_frames and o.rey_recovery_frames>0) end
    end
end
local c,o=Combat.new(),frame()
o.gs_flags={guard_locked=false}
o.gs_tracks={slot=0,slots=3,guard={source="bits",open=false,pre=false},dodge={source="bits",open=true}}
o.hunter_action_name="app.Wp00Action.cAimWalk";o.hunter_motion_bank_id=21;o.focus_active=true;o.aim_type=3
assert(GS.guard(o,"cAimWalk")==4)
o.gs_flags.guard_locked=true
assert(not GS.guard(o,"cAimWalk"))
o.gs_flags.guard_locked=false;o.hunter_motion_id=5
assert(not GS.guard(o,"cAimWalk"))
o.hunter_motion_bank_id=20;o.hunter_motion_id=346;o.move_action_enabled=false;o.cancel_pre_dodge=true
o.motion_id,o.action_frame,o.health_ratio=257,54,.25
X.observe(c,o,2,"cTailSlam","cAttackToWalkLater")
local q={tracks=2,total=2,entry=.147,eta=.14,start=.129,source="joints",danger_set=8,gap=6,danger_gap=5}
assert(X.wait_roll(c,o,2,"cAttackToWalkLater","cTailSlam",q))
assert(not X.wait_roll(c,o,2.06,"cAttackToWalkLater","cTailSlam",q))
assert(not X.wait_roll(c,o,2.7,"cStrongVerticalSlash","cTailSlam",q))
o.action_frame=59
assert(not X.wait_roll(c,o,2.9,"cAttackToWalkLater","cTailSlam",q))
o.motion_bank_id,o.motion_id,o.action_frame=50,169,105
o.hunter_action_name="app.PlayerCommonAction.cDash";o.distance=25;o.move_action_enabled=true
assert(X.distant(o,"cToRailgunFly")==109)
do
    local a=frame()
    a.motion_bank_id,a.motion_id,a.action_frame=50,170,103.72
    a.hunter_action_name="app.PlayerCommonAction.cDash"
    a.distance,a.drawn,a.beam_uid=30.67,false,1
    local beam={family="fan",age=.41,source="terrain",stage="warning",count=5,sector=6,gap=-.25}
    a.beam_risk=beam
    local trigger,why=X.distant(a,"cToRailgunFly")
    assert(trigger==103 and why=="fan_overlap","8a0d50 L1974 must not wait for f110")
    a.distance=27.44
    assert(X.distant(a,"cToRailgunFly")==110,"8a0d50 L488 kept its successful roll")
    a.distance=30.67
    for k,v in pairs({family="large",gap=.6,source="aim",stage="impact",age=.7,count=1,mounted=true}) do
        local prev=beam[k];beam[k]=v
        assert(X.distant(a,"cToRailgunFly")==110,k)
        beam[k]=prev
    end
    a.beam_uid=7
    assert(X.distant(a,"cToRailgunFly")==110)
    a.beam_uid,a.move_action_enabled=1,false
    assert(not X.distant(a,"cToRailgunFly"))
end
o.distance=15
assert(not X.distant(o,"cToRailgunFly"))
o.motion_id,o.action_frame=214,29
o.hunter_motion_id,o.hunter_action_frame=248,151
assert(X.save_cancel(o,"cBladeGlideFromGround","cSpiritVerticalSlash2"))
o.storm={lead=.09}
assert(not X.save_cancel(o,"cBladeGlideFromGround","cSpiritVerticalSlash2"))
c,o=Combat.new(),frame()
c.hunter_move,c.hunter_since="cStrongCharge",1
o.hunter_action_name="app.Wp00Action.cStrongCharge"
o.hunter_motion_id,o.hunter_action_frame=321,27
o.motion_bank_id,o.motion_id,o.action_frame=50,188,39
o.motion_leaf={tree_end=77.18}
o.gs_flags={guard_locked=false}
o.gs_tracks={slot=0,slots=3,strong_tackle={source="bits",open=false,pre=true}}
o.distance=6
local i=X.bridge(c,o,1.4,"cTailAttackBackStep")
assert(i.action=="charge" and i.sustain and c.charge_bridge)
o.enemy_intent={change_requested=true}
i=X.bridge(c,o,1.5,"cTailAttackBackStep")
assert(i.action=="release" and not c.charge_bridge and not c.charge_until)
print("Exchange timing: ground wing regression, focus guard, queued roll, recovery and interrupted shoulder")
