-- Controller-only decisions, with no calls to an installed game.
local C=require("orange.combat")
local W=require("orange.wing_intercept")
local M=require("orange.offset")
local function sample(h,id,f)
    local c=C.new({input_backend="gamepad"})
    c.move_started,c.hunter_move,c.hunter_since=9.65,h,9.8
    local o={quest_id=450,target_unique_index=22,target_object_address="monster A",target_found=true,
        target_id=23,target_profile="rey_dau",target_legendary=2,target_hp=9000,playing=true,
        in_combat=true,health_ratio=.90,stamina_ratio=.95,weapon_type=0,mounted=false,drawn=true,
        move_action_enabled=true,action_name="app.Em0156_00Action.cSlashLeftDouble",
        player_position={x=0,y=0,z=0},target_position={x=8.4,y=0,z=0},distance=8.4,
        head_position={x=4,y=2,z=0},head_age=.04,bearing_deg=0,facing_bearing_deg=0,
        hunter_action_name="app.Wp00Action."..h,hunter_motion_bank_id=20,hunter_motion_id=id,hunter_action_frame=f,
        motion_bank_id=50,motion_id=179,action_frame=28,motion_leaf={bank=2,tree_end=39},
        gs_flags={guard=false,guard_locked=false},gs_tracks={slot=0,slots=3,offset={open=true,source="bits"}},
        rey_tempo={measured=true,rate=64,serial=1},rey_attention={player=true},targeting_player=true,
        hostile_target_is_player=true,target_parry_activated_count=0,parry_success=false}
    return c,o
end
local function route(c,o,m,t,delay)
    o.action_name="app.Em0156_00Action."..m
    return W.route(c,o,t or 10,m,c.hunter_move,delay or 0)
end
local function change(c,o,h,id,f)
    c.hunter_move=h
    o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action."..h,id,f
end

for _,row in ipairs({
    {"cSlashLeftDouble",179,86,1},{"cSlashRightDouble",180,87,-1},
    {"cToSlashLeftDoubleSecond",180,87,-1},{"cToSlashRightDoubleSecond",179,86,1}
}) do
    local m,id,clip,sign=table.unpack(row)
    local c,o=sample("cMove",31,41)
    o.motion_id=id
    local a=route(c,o,m)
    assert(a and a.action=="offset" and a.wing_offset and a.track_blade,m)
    assert(c.offset_cast.side==sign and o.wing_plan.set==2 and sign*a.blade_yaw>0)
    assert(not route(c,o,m,10.1),"do not press twice")
    o.motion_bank_id,o.motion_id,o.action_frame=2,clip,4.5
    assert(M.same_cast(o,m,c.offset_cast))
    o.motion_id=clip==86 and 87 or 86
    assert(not M.same_cast(o,m,c.offset_cast))
    o.motion_id=clip;o.target_object_address="different"
    assert(not M.same_cast(o,m,c.offset_cast))
end
do
    local c,o=sample("cMove",31,55)
    o.motion_id,o.action_frame=179,4
    local a=route(c,o,"cSlashLeftDouble")
    assert(a and a.action=="approach" and a.wing_step and a.face_step and not a.sprint)
    assert(a.move_yaw>0 and not c.offset_cast)
    o.motion_id=180
    assert(not route(c,o,"cSlashLeftDouble",10.06))
    o.motion_id,o.action_frame=179,27
    a=route(c,o,"cSlashLeftDouble",10.34)
    assert(a.action=="offset")
    change(c,o,"cParryCharge",474,7)
    local handled,look=W.guide(c,o,10.54,nil,"holding")
    assert(handled and look.action=="blade_aim" and not look.duration)
    assert(not W.guide(c,o,10.61,{action="guard"},"pulse"))
    o.storm={lead=.11}
    assert(select(2,W.guide(c,o,10.74,nil,"hold"))==nil)
end

for _,row in ipairs({
    {"cBladeGlideFromGroundToGround",212,214,166,26,151,0},
    {"cBladeGlideFromGroundToGround",213,215,167,27,152,7},
    {"cBladeGlideFromGround",212,214,166,26,28,0},
}) do
    local m,id,other,entry,clip,land,set=table.unpack(row)
    local c,o=sample("cAimWalk",2,61)
    o.motion_id,o.motion_leaf.tree_end,o.action_frame=id,48.68,27
    o.hunter_motion_bank_id,o.aim_type,o.focus_active=21,3,true
    local a=route(c,o,m,10,.06)
    assert(a and a.action=="offset" and c.offset_cast.set==set and c.offset_cast.wing=="jump")
    local v=c.offset_cast
    o.motion_id=other;assert(M.same_cast(o,m,v))
    o.motion_bank_id,o.motion_id=2,entry
    assert(M.same_cast(o,v.follow,v))
    o.motion_id=clip;assert(M.same_cast(o,v.follow,v))
    o.motion_id=land;assert(M.same_cast(o,v.follow,v))
    o.motion_id=clip==26 and 27 or 26;assert(not M.same_cast(o,v.follow,v))
    o.motion_id=clip;assert(not M.same_cast(o,"cBladeSwingFly",v))
end
for _,m in ipairs({"cBladeGlideFromGlide","cBladeGlideFromGlideToGround","cBladeGlideToGround"}) do
    for _,sign in ipairs({1,-1}) do
        local c,o=sample("cMove",31,48)
        local landing=m=="cBladeGlideToGround"
        o.motion_id=(landing and 157 or 217)+(sign==-1 and 1 or 0)
        o.motion_leaf.tree_end=landing and 57 or 36.5
        o.action_frame=landing and 26 or 3
        o.target_position.y=5
        o.head_position.z=-sign*1.2
        local a=route(c,o,m)
        assert(a and a.action=="offset",m.." "..tostring(o.wing_plan.block))
        assert(c.offset_cast.set==(sign==1 and 0 or 7))
        assert(a.blade_yaw*sign<0)
    end
end
-- An early draw is conditional on free movement, no aim trigger and
-- an observed threat. Never infer success, or draw twice, from RT.
do
    local c,o=sample("cDash",110,23)
    o.drawn=false;o.gs_flags=nil;o.motion_id=179;o.action_frame=3
    local a=route(c,o,"cSlashLeftDouble")
    assert(a and a.wing_draw and a.action=="guard" and not c.offset_cast)
    assert(not route(c,o,"cSlashLeftDouble",10.1))
    assert(not route(c,o,"cSlashLeftDouble",10.28))
    o.drawn=true;o.gs_flags={guard_locked=false}
    change(c,o,"cMove",31,5)
    o.action_frame=34
    assert(route(c,o,"cSlashLeftDouble",10.48).action=="offset")
end
do
    local c,o=sample("cDash",110,19)
    o.drawn=false;o.gs_flags=nil;o.motion_bank_id=1;o.motion_id=28;o.action_frame=5
    assert(not W.ready(c,o,10,"cTakeOffDashTurn","cDash"))
    o.slinger_aim_active=true;assert(not W.ready(c,o,10,"cTakeOffDash","cDash"))
    o.slinger_aim_active=false
    assert(W.ready(c,o,10,"cTakeOffDash","cDash").action=="guard")
    assert(not W.ready(c,o,10.1,"cTakeOffDash","cDash"))
    assert(not c.offset_cast)
end
-- A nonmatching wing, a frontal slam, unknown identity, an unsafe
-- surface and a closed buffer all preserve the normal defense route.
for _,edit in ipairs({
    function(c,o)c.config.input_backend="keyboard" end,
    function(c,o)o.target_object_address=nil end,
    function(c,o)o.mounted=true end,
    function(c,o)o.in_combat=false end,
    function(c,o)o.target_id=7 end,
    function(c,o)o.motion_id=180 end,
    function(c,o)o.body_attack_read_error=true end,
    function(c,o)o.storm={lead=.18} end,
    function(c,o)o.ground_sensor_error=true end,
    function(c,o)o.ground_events={{at=10.1}} end,
    function(c,o)o.beam_risk={gap=-.43} end,
    function(c,o)o.gs_tracks.offset={source="bits",open=false,pre=false} end,
    function(c,o)o.head_age=.41 end,
    function(c,o)o.rey_attention=nil;o.hostile_target_is_player=nil;o.targeting_player=nil end,
    function(c,o)o.stamina_ratio=.11 end,
    function(c,o)o.enemy_intent={change_requested=true} end,
    function(c,o)o.action_frame=64 end,
    function(c,o)o.guard_active=true end,
    function(c,o)o.item_pending=true end,
    function(c,o)c.charge_until=10.54 end,
    function(c,o)o.hit_forecast={entry=.19} end,
})do
    local c,o=sample("cVerticalSlash",213,78)
    edit(c,o)
    local a=route(c,o,"cSlashLeftDouble")
    assert(not (a and a.action=="offset"))
end
do
    local c,o=sample("cMove",31,1)
    for _,id in ipairs({95,96,98,99,301,302,303,304}) do
        o.motion_bank_id,o.motion_id=2,id
        assert(not route(c,o,"cBladeSwingFly"))
        assert(not route(c,o,"cBladeSlam"))
    end
    o.motion_bank_id,o.motion_id=50,180
    change(c,o,"cAttackToWalk",345,13)
    assert(not route(c,o,"cSlashRightDouble"))
    change(c,o,"cGuardReaction_Tech",129,11)
    assert(not route(c,o,"cSlashRightDouble"))
end
-- An offset reaction without knockdown is not a cross-slash unlock.
-- Even a real success still has to respect electrical follow-ups.
do
    local c,o=sample("cMove",31,1)
    assert(route(c,o,"cSlashLeftDouble").action=="offset")
    M.observe(c,o,10.1,"cParryCharge")
    change(c,o,"cParrySlashHitM",480,64)
    assert(not M.observe(c,o,10.3,c.hunter_move))
    assert(o.offset_response.reaction=="cParrySlashHitM" and not c.offset_probe.follow)
    o.parry_success=true;o.parry_target_address="monster A"
    assert(not M.observe(c,o,10.38,c.hunter_move) and c.offset_probe.ok)
    o.action_name="app.Em0156_00Action.cDamageParry";o.aim_distance=4
    o.storm={lead=.12}
    assert(not M.observe(c,o,10.49,c.hunter_move))
    o.storm=nil
    local a=M.observe(c,o,10.63,c.hunter_move)
    assert(a and a.offset_follow)
    assert(not M.observe(c,o,10.72,c.hunter_move))
end
-- The real second wing must not be confused with an expired first field.
do
    local c,o=sample("cAttackToWalk",346,6)
    o.motion_bank_id,o.motion_id,o.action_frame=2,87,44
    o.facing_bearing_deg,o.focus_active=-69,true
    o.body_attack_set,o.body_attack_shapes,o.body_attack_distance=2,16,4.08
    local function turn() return W.return_stance(c,o,10,"cToSlashLeftDoubleSecond",c.hunter_move) end
    o.hit_forecast={entry=.14};assert(not turn())
    o.hit_forecast=nil;o.ground_uid=22;o.ground_events={{at=10.03}}
    assert(not turn())
    o.ground_events=nil
    local a=turn()
    assert(a and a.wing_step and a.exit_focus and a.move_yaw==-8)
    assert(not turn())
end
do
    local c,o=sample("cAimWalk",2,51)
    o.hunter_motion_bank_id,o.aim_type,o.focus_active=21,3,true
    o.motion_id,o.motion_leaf.tree_end,o.action_frame=180,38,21
    c.spark={uid=22,second=false}
    local m="cToSlashLeftDoubleSecond"
    o.ground_uid=22
    o.hurt_pose={at=9.99,hunter_source="live",hunter={{0,.5,0,0,1.5,0,.33,1},{0,.3,0,0,.6,0,.33,1}}}
    o.ground_events={{at=10.43,x=8,y=.2,z=3,radius=2},{at=10.51,x=7,y=.1,z=-6,radius=2}}
    assert(W.clear_trail(c,o,10,m))
    o.ground_events[1].x=1;o.ground_events[1].z=0
    assert(not W.clear_trail(c,o,10,m))
    assert(not route(c,o,m))
    o.ground_events=nil
    o.motion_id,o.motion_leaf.tree_end=212,15
    assert(not W.read(o,"cBladeGlideFromGroundToGround"))
end
print("Ground pairs, lateral glide, front alignment, actual draw, one shot and no false chase passed")
