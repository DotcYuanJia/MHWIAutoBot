local B=require("orange.burst_return")
local C=require("orange.combat")
local function sample()
    local c=C.new({input_backend="gamepad"})
    local o={target_profile="rey_dau",quest_id=450,weapon_type=0,target_id=23,target_legendary=2,
        target_found=true,target_unique_index=3,target_object_address="k",beam_uid=3,
        target_hp=32000,in_combat=true,health_ratio=.8,stamina_ratio=.86,move_action_enabled=true,
        mounted=false,drawn=true,bearing_deg=6,facing_bearing_deg=177,motion_bank_id=2,motion_id=366,
        rail_escape={lead=-8,source="beam",ground_gap=14,range=9},
        hurt_pose={at=4.982,hunter_source="live",hunter={
            {-7.9,-1,11.7,-7.6,-1.5,11.6,.27,1},{-7.6,-2,11.6,-7.6,-1.8,11.6,.27,1}}},
        beam_events={{at=4.87,live_at=4.98,family="close",id=18,stage="fire",request=13,
            live={-1.2,5.5,.7,0,0,0,1.2}},
            {at=4.89,live_at=4.89,family="close",id=19,stage="impact",request=14,
            source="live_impact",shapes={{0,0,0,0,0,0,6.5}}}}}
    return c,o
end
local c,o=sample()
local function act()return B.step(c,o,5,"cMove","cToRailgunShortRangeTakeOff") end
local gap,mode,ray,field=B.clearance(o,5)
assert(mode=="live" and gap>7 and gap==field and ray>11)
assert(act().action=="turn" and o.rail_escape.response=="rejoin")
o.facing_bearing_deg=12
assert(act().action=="approach")
o.beam_events[1].at,o.beam_events[2].at=4.60,4.64
assert(B.step(c,o,5,"cDashTurn","cToRailgunShortRangeTakeOff").action=="approach")
for _,edit in ipairs({
    function() o.hurt_pose.at=4.87 end, function() o.hurt_pose.hunter[1][8]=0 end,
    function() o.hurt_pose.hunter[2]={0,0,5,0,0,5,.25,1} end,
    function() o.beam_events[1].live[1]=-8;o.beam_events[1].live[2]=-1;o.beam_events[1].live[3]=11.5 end,
    function() o.beam_events[2]=nil end, function() o.beam_events[1].live_at=4.5 end,
    function() o.beam_events[2].shapes[1][1]=1.5 end,
    function() o.beam_events[1].request=12 end, function() o.beam_events[2].source="estimated" end,
    function() o.beam_events[2].shapes[1][7]=3 end,
    function() o.beam_uid=4 end, function() o.ground_events={{}} end, function() o.storm={} end,
    function() o.damage_action=true end, function() o.target_found=false end,
    function() c.guard_until=5.4 end, function() o.guard_active=true end,
    function() o.hit_forecast={entry=.22} end, function() c.charge_until=6 end,
    function() o.body_attack_shapes=1 end, function() c.config.input_backend="keyboard" end,
})do
    c,o=sample()
    edit()
    assert(not act())
end
c,o=sample()
o.motion_id=363
o.targeting_player,o.enemy_target_age=false,.03
o.head_age,o.head_facing_player_deg,o.head_axis_along=.08,137,-9
o.rail_escape={lead=30,range=12,source="warning"}
o.beam_events={{family="close",stage="warning",id=20,at=4.46,terrain={x=0,y=0,z=0},start={x=0,y=5,z=0}}}
assert(not B.step(c,o,5,"cMove","cRailgunShortRange"),"reserve marker displacement")
o.beam_events[1].terrain.z=-6
assert(B.step(c,o,5,"cMove","cRailgunShortRange").action=="turn")
print("Burst: live ray and impact pairing, two hunter capsules, warning drift and interrupt checks passed")
c,o=sample()
o.motion_bank_id,o.motion_id,o.hunter_motion_bank_id,o.hunter_motion_id=50,355,20,346
o.bearing_deg,o.head_bearing_deg,o.facing_bearing_deg=-72,-92,167
o.beam_events,o.rail_escape,o.gs_flags=nil,{lead=89,range=7.3},{}
o.head_age,o.targeting_player,o.enemy_target_age=.08,true,.08
local function turn(t,h)return B.step(c,o,t,h or "cAttackToWalk","cRailgunShortRange")end
o.targeting_player=false
assert(not turn(5))
o.targeting_player=true
local heading=turn(5)
assert(heading.action=="turn" and heading.track_blade and heading.blade_yaw<0)
o.motion_bank_id,o.motion_id,o.rail_escape.lead=2,363,48
o.facing_bearing_deg,o.bearing_deg=13,-2
assert(turn(5.5,"cAttackToWalkLater").action=="turn")
o.focus_active=true
local again,reason=turn(5.58,"cAttackToWalkLater")
assert(not again and reason=="maintain burst facing")
o.rail_escape.lead,o.rail_escape.ground_gap=23,1.34
assert(not turn(5.8),"reserve actual contact for the shield")
assert(not turn(5.81,"cStepUp2"),"a ledge is not a valid guard exit")
c:invalidate()
assert(not c.burst_turn)

local Beam=require("orange.beam_geometry")
c,o=sample()
o.motion_bank_id,o.motion_id,o.health_ratio,o.stamina=50,164,.29,147
o.drawn,o.bearing_deg,o.facing_bearing_deg=false,-17,-109
o.beam_risk={family="large",stage="warning",source="terrain",count=2,age=.13,lead=.35,
    gap=-5.6,sector=2,scores={-6,-5,-4,-4,-5,-7,-8,-7}}
local function avoid(h)return Beam.deep_escape(c,o,5,h or "cDash","cToRailgunAttack")end
assert(avoid().sprint)
o.beam_risk.lead=.11
assert(not avoid("cSlidingSign"))
o.beam_risk.scores[1]=.3
assert(not avoid())
o.beam_risk.scores[1]=-4
o.drawn=true
assert(not avoid())
o.drawn=false
local panic=avoid()
assert(panic.dive and panic.action=="dodge" and panic.move_yaw==130 and not avoid())
-- A guard issued after lateral movement never entered in 1c9c96.
local Response=require("orange.gs_response")
c,o=sample()
o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=20,168,75
o.hunter_action_name="app.PlayerCommonAction.cDownFaceUpStandUp"
o.motion_bank_id,o.motion_id,o.action_frame=2,364,44
o.health,o.stamina,o.distance=91,150,9.5
o.targeting_player,o.enemy_target_age=true,.07
o.facing_bearing_deg,o.head_age,o.head_axis_along,o.head_axis_offset=-171,.05,7.94,4.57
o.gs_flags,o.gs_tracks={}, {guard={source="bits",index=8,open=true,pre=true},slot=0,slots=3}
o.move_action_enabled=false
local function after_wall()return Response.rise(c,o,5,"cDownFaceUpStandUp","cRailgunShortRange")end
o.targeting_player=false
assert(not after_wall())
o.targeting_player=true
assert(after_wall().action=="guard")
