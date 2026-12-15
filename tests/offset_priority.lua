-- End-to-end policy samples. No SDK, input bridge, damage or simulated success rate.
local S=dofile("tests/fixtures/offset_probe.lua")
local Offset=require("orange.offset")
local Read=require("orange.rey_read")
local T=require("orange.rey_target")
local function is_offset(i) return i and i.action=="offset" end
local function pose(o,m,id,f)
    o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action."..m,id,f
end
local function decline(c,o,reason)
    local i=c:step(o,10)
    assert(not is_offset(i) and not c.offset_cast,reason)
end
local function request(c,o,t)
    local i,n=c:step(o,t or 10)
    assert(is_offset(i),tostring(n))
    assert(c.offset_cast and i.duration<=1.60 and i.duration>=34/60)
    assert(math.abs(c.offset_cast.release-(t or 10)-i.duration)<1e-6)
    return i
end
for _,ten in ipairs({false,true}) do
    for k,r in ipairs(S.moves) do
        local c,o=S.sample(ten,r,k==1 and 10 or 6)
        assert(T.assigned(o))
        request(c,o)
        if k<=6 then
            assert(o.offset_plan and o.offset_plan.blade_frame>=24.99 and o.offset_plan.blade_frame<=40.01)
        else
            assert(o.wing_plan.on_line)
        end
    end
    -- 2/187 is the first arc, never the return or the 50/187 wind-up.
    local c,o=S.sample(ten,{"cTailSwing",187},11)
    o.motion_bank_id=2
    request(c,o)
    assert(c.offset_cast.set==3 and math.abs(c.offset_probe.lead-90*60/63)<1e-5)
    for _,f in ipairs({41,98,137,169}) do
        c,o=S.sample(ten,{"cTailSwing",187},f)
        o.motion_bank_id=2
        decline(c,o,"late first arc or return")
    end
    c,o=S.sample(ten,S.moves[6],4)
    o.motion_leaf={bank=2,tree_end=66}
    request(c,o)
    assert(math.abs(c.offset_probe.lead-88*60/63)<1e-5)
    c,o=S.sample(ten,S.moves[6],4)
    o.motion_leaf={bank=2,tree_end=50}
    decline(c,o,"unrecognised tail branch")
    if ten then
        for k=1,6 do
            c,o=S.sample(ten,S.moves[k],2)
            o.motion_leaf=nil
            decline(c,o,"missing ten-star clock")
        end
    end
    c,o=S.sample(ten,S.moves[2],1)
    o.enemy_state={angry=true}
    o.motion_leaf={bank=2,id=222,frame=3,finish=45,weight=.90}
    request(c,o)
    assert(math.abs(c.offset_probe.lead-71*60/70.1)<1e-5)
    -- The repeated poses below are independent failure injections.
    for _,k in ipairs({1,3,4,5,6,7}) do
        for field,value in pairs({item_pending=true,body_attack_read_error=true,guard_active=true,
            ground_sensor_error=true,rail_sensor_error=true,beam_risk={gap=.4},gs_sensor_error=true,
            health_ratio=.22,stamina_ratio=.12,body_attack_shapes=1,mounted=true,
            enemy_intent={change_requested=true},hit_forecast={entry=.08},in_combat=false}) do
            c,o=S.sample(ten,S.moves[k],2)
            o[field]=value
            decline(c,o,S.moves[k][1].." "..field)
        end
        for _,id in ipairs({338,345,346}) do
            c,o=S.sample(ten,S.moves[k],2,{"cAttackToWalk",id,12})
            decline(c,o,"guard or parry recovery "..id)
        end
        c,o=S.sample(ten,S.moves[k],2,S.hunters[2])
        o.gs_tracks.offset.open,o.gs_tracks.offset.pre=false,false
        decline(c,o,"cancel bit closed")
    end
    -- A pulse takes precedence even when the hook by itself is on time.
    c,o=S.sample(ten,S.moves[1],3)
    o.ground_uid=o.target_unique_index
    o.ground_events={{at=10.12,x=0,y=0,z=0,radius=2}}
    decline(c,o,"nearby discharge")
    c,o=S.sample(ten,S.moves[4],1,S.hunters[2])
    o.gs_flags.guard_locked=true -- the guard lock is not a PARRY_CHARGE lock
    request(c,o)
    c,o=S.sample(ten,S.moves[1],24)
    decline(c,o,"too late for 474")
    c,o=S.sample(ten,{"cBladeSlam",315,120},2)
    decline(c,o,"overhead slam")
    c,o=S.sample(ten,{"cRailgun",151},2)
    decline(c,o,"railgun")
    -- A new input cannot follow a failed acknowledgement in the same tell.
    c,o=S.sample(ten,S.moves[6],1)
    request(c,o)
    o.action_frame=27
    local dropped=c:step(o,10.42)
    assert(dropped and dropped.action=="release")
    o.action_frame=30
    assert(not is_offset(c:step(o,10.47)))
    -- Later samples can change the estimated wind-up speed. Rage is
    -- already included in the measured 72 fps, never multiply it twice.
    c,o=S.sample(ten,S.moves[3],1)
    o.enemy_state={angry=true}
    Read.observe(c,o,9.9,"cTurningBite")
    o.action_frame=8.2
    request(c,o)
    assert(o.offset_plan.measured and math.abs(c.offset_probe.lead-(64-8.2+21)*60/72)<1e-4)
    -- Preserve the Y+B release edge while tracking the target. A normal
    -- hit never grants the follow-up. An explicit parry can grant it once.
    c,o=S.sample(ten,S.moves[3],4)
    o.aim_candidate_uid=22
    o.aim_candidates={{kind="head",distance=4,height=1,age=.04,bearing_deg=14}}
    local i=request(c,o)
    assert(i.track_blade)
    local up=c.offset_cast.release
    for j=1,14 do
        local dt=j*.10
        if dt<i.duration then pose(o,"cParryCharge",474,dt*60)
        else pose(o,"cParrySlash",476,(dt-i.duration)*60) end
        o.action_frame=4+dt*63
        if o.action_frame>=64 then o.motion_bank_id,o.motion_id,o.action_frame=2,129,o.action_frame-64 end
        local y=c:step(o,10+dt)
        assert(not y or y.action=="blade_aim" and not y.duration,"duplicate or interrupted hold")
        assert(c.offset_cast and c.offset_cast.release==up)
    end
    o.hit_count=1
    pose(o,"cParrySlash",476,33)
    local y=c:step(o,11.45)
    assert(not (y and y.offset_follow) and not c.offset_probe.ok)
    o.parry_success,o.parry_target_address=true,"monster A"
    pose(o,"cCloseMove",481,22)
    y=c:step(o,11.55)
    assert(y and y.offset_follow and c.offset_probe.ok)
    y=c:step(o,11.60)
    assert(not (y and y.offset_follow))
end
for _,k in ipairs({1,4,6,7}) do
    for field,value in pairs({quest_asset_id="109005",target_legendary=1,target_id=9,
        selected_mission_id=222,playing=false,target_object_address=false}) do
        local c,o=S.sample(true,S.moves[k],4)
        o[field]=value
        if field=="quest_asset_id" and k==7 then
            -- The old generic sweep fallback is outside this assignment.
            assert(not T.assigned(o))
        else decline(c,o,field) end
    end
end
assert(not Offset.charge_window(.97,0,.55))
assert(not Offset.charge_window(2.6,0,.55))
print("Rey priority: both assignments, distinct banks, tempo, locks, threats and one-shot follow passed")
