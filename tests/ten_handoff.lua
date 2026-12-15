-- First live ten-star run on the fast-gear controller.
local S=dofile("tests/fixtures/offset_probe.lua")
local GS=require("orange.gs_defense")
local Life=require("orange.action_lifecycle")
local Evade=require("orange.policy.evade")
local function sample()
    local c,o=S.sample(true,S.moves[4],10,{"cVerticalSlash",213,63})
    c.hunter_move,c.hunter_since="cVerticalSlash",1
    o.quest_id,o.selected_mission_id=609,609
    o.motion_bank_id,o.motion_id=2,78
    o.gs_tracks.guard={source="bits",index=8,open=false,pre=false}
    return c,o
end
do
    local c,o=sample()
    local i=c:protect_combo(o,2,24,1,"body","cStungun")
    assert(i and i.action=="guard")
    GS.expect(c,o,2,i)
    o.hunter_action_frame=74
    local action,why=c:protect_combo(o,2.19,12,1,"body","cStungun")
    assert(not action and why and why:find("await buffered guard",1,true))
    assert(not select(2,c:protect_combo(o,2.21,9,7,"body","cHook")))
    assert(not c.route_pending)
end
do
    local c,o=sample()
    c.order_pending={action="attack",at=9.95}
    assert(not c:plan_offset(o,10,"cTurningBite",false,true))
    c.order_pending=nil
    Life.record(c,o,10,{action="offset"})
    o.hunter_action_name="app.Wp00Action.cIdleToCharge"
    Life.observe(c,o,10.04)
    assert(o.order_result.state=="other_branch")
    Life.record(c,o,10.2,{action="offset"})
    o.hunter_action_name="app.Wp00Action.cParryCharge"
    Life.observe(c,o,10.3)
    assert(o.order_result.state=="observed")
end
do
    local c,o=sample()
    c.hunter_move="cDash"
    o.hunter_action_name="app.PlayerCommonAction.cDash"
    o.drawn,o.motion_bank_id,o.motion_id,o.action_frame=false,50,165,107.37
    o.hunter_motion_bank_id,o.hunter_motion_id=0,2
    o.beam_uid=o.target_unique_index
    o.beam_risk={family="large",count=2,stage="warning",source="terrain",sector=0,age=.32,
        direct_gap=-.03,impact_gap=-.91,scores={.02,-1,-1,-1,-1,-1,-1,-1}}
    local function timing()
        local ctx={hunter="cDash",move="cToRailgunAttack",category="beam",shot={release=111,window={98,132}},timed_shot=true}
        Evade.timing(c,o,5,ctx)
        return o.rail_timing.roll_at
    end
    assert(timing()==107)
    o.beam_risk.direct_gap=1.3
    assert(timing()==111)
    o.beam_risk.direct_gap=-1.3
    assert(timing()==107)
    o.beam_risk.direct_gap=1
    o.storm={lead=.1}
    assert(timing()==107)
    o.storm=nil;o.beam_uid=99
    assert(timing()==107)
end
print("Queued guard, true offset startup and delayed impact timing passed")
