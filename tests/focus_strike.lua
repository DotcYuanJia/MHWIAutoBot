local Combat=require("orange.combat")
local Finish=require("orange.finishers")
local GS=require("orange.gs_defense")

local function sample(frame,d,y,a,rel)
    local c=Combat.new({input_backend="gamepad"})
    c.melee_focus,c.hunter_since=true,2
    local o={quest_id=450,target_id=23,target_profile="rey_dau",target_legendary=2,target_found=true,
        target_unique_index=7,target_object_address="current",target_hp=17500,aim_candidate_uid=7,
        weapon_type=0,mounted=false,drawn=true,playing=true,in_combat=true,focus_active=true,
        health_ratio=.83,stamina_ratio=.78,move_action_enabled=true,distance=6,action_frame=75,
        action_name="app.Em0156_00Action.cToRailgunFly",motion_bank_id=2,motion_id=64,
        aim_kind="active_head",aim_height=y,aim_age=.04,aim_distance=d,aim_bearing_deg=a,
        bearing_deg=0,facing_bearing_deg=rel-a,hunter_action_name="app.Wp00Action.cTackle",
        hunter_motion_id=217,hunter_motion_bank_id=20,hunter_action_frame=frame,
        gs_flags={},gs_tracks={slots=3,slot=0,focus_strike={index=54,pre=true,open=false,source="bits"},
                              leap={index=30,pre=true,open=true,source="bits"}}}
    o.aim_candidates={{kind="active_head",distance=d,bearing_deg=a,height=y,age=.04}}
    return c,o
end

-- 25 L3930/L11077, 26 L4634, 28 L841. Both cancel columns active.
for _,p in ipairs({{33.32,4.99,2.66,10.16,10.39},{31.88,4.69,1.78,10.93,8.22},
        {32.66,4.98,2.59,-9.30,-8.57},{32.40,3.68,1.96,-12.74,-5.81}}) do
    local c,o=sample(table.unpack(p))
    local i,why=c:step(o,2)
    assert(i and i.action=="focus_strike" and i.duration>.25 and not i.leap,why)
    assert(c.finisher.entry==42 and c.finisher.kind=="pierce")
    o.hunter_action_frame=36
    local again=c:step(o,2.08)
    assert((not again or again.action=="blade_aim") and o.focus_buffer)
end

for _,fault in ipairs({"wrong_actor","stale","negative","no_bit","other_bit","closed","aux_layer",
      "no_weak","blocked","before","after","slinger","sensor","requested","prone","behind"}) do
    local c,o=sample(32.4,3.68,1.96,-12.74,-5.81)
    if fault=="wrong_actor" then o.aim_candidate_uid=9
    elseif fault=="stale" then o.aim_age=.42
    elseif fault=="negative" then o.aim_age=-.05
    elseif fault=="no_bit" then o.gs_tracks.focus_strike=nil
    elseif fault=="other_bit" then o.gs_tracks.focus_strike.index=30
    elseif fault=="closed" then o.gs_tracks.focus_strike.pre=false
    elseif fault=="aux_layer" then o.gs_tracks.slot=1
    elseif fault=="no_weak" then o.aim_kind,o.aim_candidates[1].kind="head","head"
    elseif fault=="blocked" then o.ground_escape={lead=.06}
    elseif fault=="before" then o.hunter_action_frame=29
    elseif fault=="after" then o.hunter_action_frame=94
    elseif fault=="slinger" then o.slinger_aim_active=true
    elseif fault=="sensor" then o.gs_sensor_error="stale"
    elseif fault=="requested" then o.enemy_intent={change_requested=true}
    elseif fault=="prone" then o.prone=true
    elseif fault=="behind" then o.facing_bearing_deg=145 end
    local i=c:step(o,2) or {}
    assert(i.action~="focus_strike" and i.action~="secondary" and not c.finisher,fault)
end

-- The high head is in reach through the previous hit, although the
-- 3D distance exceeds six metres. Keep the 213 leading-edge input.
do
    local c,o=sample(32.5,6.2,3.45,5.09,-1.97)
    c.hunter_move,c.stroke_hit="cVerticalSlash",true
    o.hunter_motion_id,o.hunter_action_name=213,"app.Wp00Action.cVerticalSlash"
    o.gs_tracks.focus_strike.pre=false
    assert((c:step(o,2) or {}).action=="focus_strike")
    assert(c.finisher.entry==48)
end
do
    local c,o=sample(35,3.2,1,5,4)
    o.hunter_motion_id=513
    o.gs_tracks.spirit={index=24,source="bits",pre=true,open=false}
    local function follow()
        return Finish.step(c,o,2.2,"cPenetrateSlashHitWeak","cDamageMax",nil,181)
    end
    assert(not follow(),"do not borrow an unrelated cancel bit for a low exit")
    o.gs_tracks.spirit.open=true
    assert(follow().action=="attack" and not follow())
    assert(GS.window("cSpiritSideSlash",218,"guard")[2]==130,"keep real guard lockout")
end
print("Live focus-strike transitions, target freshness, delayed flags and distinct primary exits passed")
