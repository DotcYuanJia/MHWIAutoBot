local T=require("orange.rey_target")
local S=dofile("tests/fixtures/offset_probe.lua")
local F=require("orange.finishers")
local Read=require("orange.rey_read")
local gs=require("orange.gs_planner")
local X=require("orange.exchange")
local Sky=require("orange.sky_rail")
local function sample()
    local c,o=S.sample(true,S.moves[1],10)
    o.quest_id,o.selected_mission_id=609,609
    o.aim_candidate_uid=o.target_unique_index
    o.aim_candidates={{kind="active_head",distance=4,height=2,bearing_deg=0,age=.05}}
    o.aim_kind,o.aim_reachable,o.focus_active="active_head",true,true
    o.target_proof="director_target"
    return c,o
end
assert(T.event("650002") and T.event("600100") and not T.event("109005"))
do
    local c,o=sample()
    assert(T.mission(o) and T.assigned(o))
    for _,v in ipairs({450,608,-1}) do
        o.quest_id=v
        assert(not T.assigned(o) and not T.mission(o))
    end
    o.quest_id,o.playing,o.success=609,false,true
    assert(T.mission(o) and not T.assigned(o))
    o.selected_mission_id=nil
    assert(not T.mission(o))
    assert(T.mission({quest_id=450}))
end
do
    local c,o=sample()
    Read.observe(c,o,2,"cHook")
    o.action_frame=17
    Read.observe(c,o,2.1,"cHook")
    assert(o.rey_tempo.measured and not o.rey_selection and not o.rey_forecast)
    o.enemy_intent={change_requested=true,sample_at=2.11,next_name="app.Em0156_00Action.cStungun"}
    Read.observe(c,o,2.13,"cHook")
    assert(o.rey_forecast and o.rey_forecast.source=="requested")
    o.enemy_intent=nil
    X.observe(c,o,2.14,"cHook","cMove",160)
    assert(o.exchange and not o.exchange.reserve)
    c.melee_focus=true
    local key=F.step(c,o,2.15,"cMove","cDamageMax",{kind="active_head",reachable=true,
        distance=4,bearing_deg=0,relative=0},160)
    assert(key and key.action=="focus_strike")
end
do
    local c,o=sample()
    o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=20,216,81
    o.exchange={stage="recovery",frames=105}
    o.gs_tracks.spirit={index=24,source="bits",pre=true,open=false}
    assert(not gs.chain_ready(o,"cStrongSideSlash","spirit",105,false))
    assert(o.gs_chain.block=="short_sweep_exit")
    o.motion_bank_id,o.motion_id,o.action_frame=50,170,30
    o.target_airborne=true
    Sky.observe(c,o,3,"cToRailgunFly")
    assert(o.air_rail and o.air_rail.stage=="shot")
    o.quest_asset_id="109005"
    Sky.observe(c,o,3.05,"cToRailgunFly")
    assert(not o.air_rail)
end
print("Live ten-star identity, measured clock, confirmed AI request, focus strike and recovery gates passed")
