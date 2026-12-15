-- Synthetic tests with two enabled hurt capsules. No engine required.
local C=require("orange.clearance")
local S=dofile("tests/fixtures/offset_probe.lua")
local Hunter=require("orange.policy.hunter")
local function setup()
    local c,o=S.sample(true,S.moves[1],8)
    c.hunter_move="cDash"
    o.drawn=false
    o.hurt_pose={at=1,hunter_source="live",velocity={0,0,0},
        hunter={{0,.5,0,0,1,0,.27,1},{0,1,0,0,1.5,0,.27,1}}}
    o.hunter_action_name="app.PlayerCommonAction.cDash"
    o.motion_bank_id,o.motion_id=50,136
    o.targeting_player=true
    o.beam_uid=o.target_unique_index
    o.threat_timeline={phase=1}
    o.beam_risk={family="small",shapes={{8,1,5,-2,1,5,.8}},id=12,event_at=.62,
        count=1,age=.38,source="terrain",stage="warning",lead=.11,gap=3.93}
    local d={move="cRailgunPetitFly",offense={goal="close"}}
    return c,o,d
end

-- Same release, different object. A distinct shot or an incoming body
-- cannot inherit a safe path from a warning.
do
    local c,o,d=setup()
    assert(not C.ray(c,o,1,d))
    o.hurt_pose.at=1.07
    assert(C.ray(c,o,1.07,d)=="advance")
    local i=C.advance(c,o,1.07,"advance")
    assert(i.action=="approach" and i.beam_step)
    o.hurt_pose.at=1.12
    local b=o.beam_risk
    b.stage,b.source,b.id,b.event_at,b.age="fire","transformed",7,1.11,.01
    assert(C.ray(c,o,1.12,d)=="advance")
    o.threat_timeline.phase=2
    assert(not C.ray(c,o,1.15,d))
    o.hurt_pose.at=1.18
    d.body_eta=.05
    assert(not C.ray(c,o,1.18,d))
end
for _,change in ipairs({
    function(c,o) o.beam_risk.gap=1.2 end,
    function(c,o) o.beam_risk.source="aim" end,
    function(c,o) o.beam_risk.family="large" end,
    function(c,o) o.beam_uid=100 end,
    function(c,o) o.target_object_address="other" end,
    function(c,o) o.hurt_pose.at=.6 end,
    function(c,o) o.hurt_pose.hunter[2][8]=0 end,
    function(c,o) o.hurt_pose.velocity={0,0,14} end,
    function(c,o) o.storm={lead=.08} end,
    function(c,o) o.ground_sensor_error=true end,
    function(c,o) o.beam_risk.event_at=.72 end,
    function(c,o) o.threat_timeline.phase=2 end,
    function(c,o) o.body_attack_shapes=1 end,
    function(c,o) o.hurt_pose.hunter[2]={0,1,4,0,1.5,4,.27,1} end,
    function(c,o) o.ground_uid=o.target_unique_index;o.ground_events={{x=1,y=1,z=0,at=1.18,radius=2}} end,
}) do
    local c,o,d=setup()
    assert(not C.ray(c,o,1,d))
    o.hurt_pose.at=1.05
    change(c,o)
    assert(not C.ray(c,o,1.05,d))
end

do
    local c,o,d=setup()
    o.beam_risk=nil
    o.ground_status={spawn=true,last_ready=.46}
    o.ground_uid=o.target_unique_index
    o.ground_events={{x=10,y=1,z=0,at=1.12,radius=3}}
    assert(C.points_outside(o,1))
    o.ground_events[1].x=4.8
    assert(not C.points_outside(o,1))
    o.ground_events=nil
    assert(C.points_outside(o,1))
    o.ground_status.spawn=false
    assert(not C.points_outside(o,1))
    o.hit_forecast={state="preview",source="joints",request=9,danger_set=9,total=24,tracks=24,
        uid=o.target_unique_index,at=1,from=315,destination=301,window_end=.21,horizon=.25,gap=7,pairs=0}
    o.motion_id=315
    d.move,d.timely="cBladeSlam",true
    assert(C.body(c,o,1,d)=="keep")
    o.hit_forecast.tracks=23
    assert(not C.body(c,o,1,d))
    o.hit_forecast.tracks,o.hit_forecast.window_end=24,.51
    assert(not C.body(c,o,1,d))
    o.hit_forecast.window_end,o.hit_forecast.entry=.21,.11
    assert(not C.body(c,o,1,d))
    o.hit_forecast.entry=nil
    o.hit_forecast.pairs=2
    assert(not C.body(c,o,1,d))
    o.hit_forecast=nil
    o.motion_id,o.motion_bank_id,o.action_frame=257,2,125
    d.move="cTailSlam"
    o.body_attack_diag={state="no_current_request"}
    assert(not C.body(c,o,1,d))
    o.ground_status.spawn=true
    assert(C.body(c,o,1,d)=="press")
    o.ground_escape={lead=.07}
    assert(not C.body(c,o,1,d))
end
do
    local c,o=setup()
    o.move_action_enabled=false
    o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=1,55,2
    assert(not Hunter.input_ready(o,"cDodge","dodge"))
    assert(not Hunter.input_ready(o,"cStepUpWallDash","dodge"))
    assert(not Hunter.input_ready(o,"cStepUpCancel","dodge"))
    o.gs_tracks.dodge={source="bits",pre=true}
    assert(Hunter.input_ready(o,"cStepUpCancel","dodge"))
end
print("Verified narrow-shot handoff, actual motion, ground radii, lockout and stale-data fallbacks")
