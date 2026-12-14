local Rear=require("orange.rear_attack")
local Combat=require("orange.combat")
local function sample()
    return Combat.new({input_backend="gamepad"}),{
        target_found=true,target_unique_index=10,target_object_address=1024,in_combat=true,
        mounted=false,health_ratio=.83,stamina_ratio=.84,distance=4.2,weapon_type=0,target_hp=5000,
        quest_id=450,target_profile="rey_dau",target_id=23,target_legendary=2,drawn=true,
        bearing_deg=4,facing_bearing_deg=-9,head_axis_along=-8,head_age=.01,head_facing_player_deg=155,
        player_position={x=-4.1,y=1,z=.75},target_position={x=0,y=1,z=0},head_position={x=5,y=3,z=0},
        motion_bank_id=50,motion_id=315,action_frame=10,motion_leaf={tree_end=124},move_action_enabled=true,
        aim_candidate_uid=10,aim_candidates={{kind="right_foot",bearing_deg=18,distance=4.94,height=1.4,age=.04}},
        enemy_target_age=.03,targeting_player=false}
end
local c,o=sample()
local function press(m,n,h)
    local t=n or 1.1
    m=m or "cBladeSlam"
    Rear.observe(c,o,t,m)
    return Rear.press(c,o,t,h or "cMove",m)
end
assert(not press("cBladeSlam",1))
o.head_age=.11
assert(not press(),"same joint read must not be counted twice")
o.head_age=.01
local i=press(nil,1.13)
assert(i.action=="attack" and i.rear_strike and i.track_blade and o.rear_attack.point=="right_foot")
assert(not press(nil,1.22))
c:invalidate()
assert(not c.rear_line and not c.rear_after)
for _,change in ipairs({
    function() o.head_age=.28 end,
    function() o.head_axis_along=2 end,
    function() o.player_position.x=-1.6 end,
    function() o.head_position.x=-5 end,
    function() o.target_object_address=1025 end,
    function() o.aim_candidate_uid=11 end,
    function() o.aim_candidates[1].age=.3 end,
    function() o.ground_events={{}} end,
    function() o.storm={lead=.24} end,
    function() o.guard_active=true end,
    function() o.health_ratio=.23 end,
    function() o.beam_events={{}} end,
    function() o.enemy_intent={next_name="cTailSwing"} end,
    function() o.hit_forecast={entry=.2} end,
    function() o.body_attack_shapes=2 end,
    function() c.charge_until=1.8 end,
    function() c.config.input_backend="keyboard" end,
    function() c.last_input,c.next_input="guard",1.27 end,
}) do
    c,o=sample()
    press(nil,1)
    change()
    assert(not press())
end
c,o=sample()
o.motion_id=263
press("cHookLeftWing",1)
assert(press("cHookLeftWing").action=="attack")
c,o=sample()
press("cTailSwing",1)
assert(not press("cTailSwing"))
c,o=sample()
o.motion_bank_id,o.motion_id,o.action_frame=2,225,39
o.body_attack_at,o.body_attack_shapes=1.08,2
o.hit_forecast={source="active",uid=10,at=1.08,total=2,tracks=2,pairs=0,
    state="separated",complete=true,gap=7.2,advance_clear=true,window_end=.11}
o.player_position.x=3
o.head_facing_player_deg,o.head_axis_along=24,2
o.hit_forecast.tracks=1
assert(not press("cHookLeftWing"))
o.hit_forecast.tracks=2
assert(press("cHookLeftWing").action=="attack" and o.rear_attack.opening=="live")
c,o=sample()
o.action_frame=115
o.hit_forecast={source="joints",uid=10,at=1.08,total=24,tracks=24,from=315,destination=301,
    state="preview",request=9,danger_set=9,stay=3.1,lower=2.83,continue=3.02}
o.hit_forecast.eta=.05
assert(not press())
o.hit_forecast.eta=nil
assert(press().action=="attack" and o.rear_attack.opening=="preview")
o.hit_forecast.at,o.hit_forecast.pairs,o.hit_forecast.gap=1.16,0,5.35
o.hit_forecast.lower=nil
local function keep()return select(2,Rear.track(c,o,1.17,"cAimWalkStop","cBladeSlam")) end
assert(keep())
o.hit_forecast.entry=.105
assert(not keep())
print("Rear: joint freshness, approach, forecast coverage, live clearance, no sweep or field overrides passed")
-- be0595 L7382. This should consume the nominal jab dodge, with the
-- immediate return sweep still interrupting the approach.
c,o=sample()
o.motion_bank_id,o.motion_id,o.action_frame=2,79,23
o.distance,o.drawn,o.player_position.x=10.17,false,-6
o.aim_candidates[1].distance=8.45
o.hit_forecast={source="joints",uid=10,at=1.08,total=4,tracks=4,destination=79,
    state="preview",request=1,danger_set=1,pairs=0,gap=12.5}
press("cStungun",1,"cDash")
local run=press("cStungun",1.1,"cDash")
assert(run and run.action=="approach" and run.sprint and o.rear_attack.opening=="distant_preview")
o.motion_id,o.action_frame=86,35
o.hit_forecast={source="joints",uid=10,at=1.19,total=16,tracks=16,destination=86,
    state="preview_risk",request=2,danger_set=2,pairs=42,gap=1.3,eta=.2}
assert(not press("cSlashLeftDouble",1.21,"cDash"))
c,o=sample()
o.motion_id=151
o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=20,341,7.5
o.aim_candidates[1].distance=2.68
o.gs_tracks={strong={index=20,source="bits",open=true}}
o.exchange={link="strong",frames=156,from="cVerticalSlash"}
press("cRailgun",1,"cAttackToWalk")
o.gs_tracks.strong.open=false
assert(not press("cRailgun",1.1,"cAttackToWalk"))
o.gs_tracks.strong.open=true
assert(press("cRailgun",1.13,"cAttackToWalk").rear_link=="strong")
c,o=sample()
o.motion_id=265
press("cHookRightWing",1)
assert(press("cHookRightWing").action=="attack")
o.motion_bank_id,o.motion_id,o.action_frame=2,226,19
o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=20,302,17
o.hit_forecast={uid=10,at=1.47,pairs=0,total=2,tracks=2,gap=8.1,request=6,danger_set=6,
    source="joints",state="preview",destination=226}
local function track()return Rear.track(c,o,1.5,"cVerticalSlash","cHookRightWing") end
assert(track().action=="blade_aim")
o.hit_forecast.eta=.12
assert(not track())
o.hit_forecast.eta=nil
o.hit_forecast.tracks=1
assert(not track())
assert(not Rear.track(c,o,1.52,"cVerticalSlash","cTailSlam") and not c.rear_cut)
