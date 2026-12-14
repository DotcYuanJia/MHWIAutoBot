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

do
    -- Only a predicted head thrust actually followed by its first wing
    -- and a live, unlocked perfect guard can use the long 338 opener.
    local m="cSlashLeftDouble"
    local function link()
        local c,o=sample("cGuardReaction_Tech",129,17)
        o.action_frame=7
        o.just_guard_action,o.guard_active=true,true
        o.gs_tracks.offset={index=56,pre=true,open=false,source="bits"}
        o.rey_tempo.previous="cStungun"
        c.jab_sweep={at=9.84,serial=1,move=m,uid=22,owner="monster A"}
        return c,o
    end
    local c,o=link()
    local i=route(c,o,m)
    assert(i and i.action=="offset" and o.wing_plan.route=="guard_338")
    assert(not c.jab_sweep and not route(c,o,m,10.1))
    for _,k in ipairs({"late","locked","different","unread","no_prior","not_targeted","storm"}) do
        c,o=link()
        if k=="late" then o.action_frame=24
        elseif k=="locked" then o.gs_flags.guard_locked=true
        elseif k=="different" then o.rey_tempo.serial=2
        elseif k=="unread" then o.gs_tracks.offset=nil
        elseif k=="no_prior" then c.jab_sweep=nil
        elseif k=="not_targeted" then o.rey_attention.player=false
        elseif k=="storm" then o.storm={} end
        assert(not route(c,o,m),k)
    end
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
-- d1bf55: an inherited RT must survive 0 -> 7. Losing the actor,
-- geometry or frontal angle must not start a new blind guard.
do
    local c,o=sample("cGuardReaction_Middle",128,57.97)
    o.motion_bank_id,o.motion_id,o.action_frame=2,167,23.35
    o.guard_active,o.gs_flags.guard,o.stamina=true,true,92.5
    o.body_attack_set,o.body_attack_shapes,o.body_attack_at=0,23,9.98
    o.hit_forecast={uid=22,source="active",state="uncertain",gap=7.41,at=9.98,angle=22.66,tracks=23,
        total=23,danger_set=0,activation=14,danger_activation=14,closing_speed=61.61}
    local function carry()return W.carry(c,o,10,c.hunter_move,"cToBladeGlideFromGroundToGroundAttack")end
    local hold,source=carry()
    assert(hold>.65 and source=="glide" and o.wing_carry.request==7)
    o.hit_forecast.tracks=18;assert(not carry())
    o.hit_forecast.tracks=23;o.facing_bearing_deg=124;assert(not carry())
    o.facing_bearing_deg=8;o.guard_active=false;assert(not carry())
    o.guard_active=true;o.hit_forecast.activation=15;assert(not carry())
    o.hit_forecast.activation=14;o.hit_forecast.at=9.5;assert(not carry())
end
do
    local D=require("orange.duel")
    local c,o=sample("cAttackToWalk",346,19)
    o.exchange={move="cToSlashLeftDoubleSecond"}
    o.motion_bank_id,o.motion_id,o.action_frame=2,87,63.4
    o.body_attack_set,o.body_attack_shapes,o.body_attack_distance,o.body_attack_at=2,16,3.41,9.98
    o.gs_tracks.guard={source="bits",open=true}
    local q={uid=22,source="active",state="uncertain",gap=2.88,at=9.98,tracks=16,total=16,
        danger_set=2,activation=4,danger_activation=4,closing_speed=9.35,lower=.74,overlap=false}
    local function ask(t)return D.frontal(c,o,t,c.hunter_move,"cToSlashLeftDoubleSecond",q,.05)end
    local first,note=ask(10)
    assert(not first and note and o.duel.choice=="time_return_guard")
    q.at,o.body_attack_at=10.04,10.04
    assert(ask(10.05).action=="guard")
    c.guard_until,c.aimed_guard,c.next_evade=nil,nil,0
    q.entry=.14
    assert(ask(10.05).action=="guard","immediate threat overrides delay")
end
do
    local c,o=sample("cIdle",8,1)
    o.motion_bank_id,o.motion_id,o.action_frame=50,215,25
    o.distance,o.facing_bearing_deg,o.focus_active=35.44,110.8,true
    o.head_axis_offset=9.22
    local m="cBladeGlideFromGroundToGround"
    local function approach() return W.return_line(c,o,10,c.hunter_move,m) end
    o.targeting_player=false;assert(not approach())
    o.targeting_player=true
    local move=approach()
    assert(move and move.action=="approach" and move.exit_focus and not move.sprint)
    local gs=require("orange.gs_planner")
    o.action_name="app.Em0156_00Action."..m
    o.head_axis_offset=nil
    local order={action="strafe",move_yaw=42,sprint=true}
    assert(gs.keep_drawn(o,c.hunter_move,order))
    assert(not order.sprint and order.move_yaw==o.bearing_deg)
    o.targeting_player=false
    local free={action="strafe",sprint=true}
    assert(not gs.keep_drawn(o,c.hunter_move,free) and free.sprint)
end
do
    local c,o=sample("cAimWalk",2,9)
    o.hunter_motion_bank_id,o.aim_type,o.focus_active=21,3,true
    o.motion_id,o.motion_leaf.tree_end,o.action_frame=213,49,20
    assert(route(c,o,"cBladeGlideFromGroundToGround",10,.06).action=="offset")
    M.observe(c,o,10.2,"cIdleToParryCharge")
    o.hunter_motion_bank_id=20
    change(c,o,"cParrySlashHitL",482,12)
    o.action_name="app.Em0156_00Action.cDamageParryFly"
    o.parry_success,o.parry_target_address=true,"monster A"
    assert(not M.observe(c,o,10.6,c.hunter_move))
    assert(o.offset_response.stagger=="air" and not c.offset_probe.follow)
    change(c,o,"cCloseMove",482,89)
    o.aim_distance=6.6
    local a=M.observe(c,o,10.95,c.hunter_move)
    assert(a and a.offset_follow and a.forward)
    change(c,o,"cCloseSlash",483,72)
    o.aim_distance,o.aim_bearing_deg,o.aim_reachable=4,5,true
    assert(not M.observe(c,o,11.2,c.hunter_move) and not c.offset_probe.extension)
end
do
    local c,o=sample("cDash",2,19)
    local m="cToBladeGlideFromGlideEnd"
    o.action_name="app.Em0156_00Action."..m
    o.aim_active,o.slinger_aim_active,o.drawn=false,false,false
    o.gs_flags=nil
    o.distance=27.05;o.health_ratio=.62
    o.target_position={x=23.6,y=13.17,z=0}
    o.motion_id,o.action_frame=160,15
    local k={index=51,row=11,runtime=342003122}
    o.rey_ai={at=9.92,move=o.action_name,state=2,table_id=1,interrupt=-1,
        arg_category=0,arg_index=131,main=k}
    o.enemy_intent={current_index=131,current_category=0,sample_at=9.96}
    o.rey_attention={source="module_and_command",player=true}
    local function prep()return W.ready(c,o,10,m,c.hunter_move)end
    k.row=6;assert(not prep())
    k.index,k.row=82,3;assert(not prep())
    k.index,k.row=51,11;o.rey_ai.at=9;assert(not prep())
    o.rey_ai.at=9.94;o.enemy_intent.change_requested=true;assert(not prep())
    o.enemy_intent.change_requested=false
    local order=prep()
    assert(order and order.wing_draw and order.action=="guard" and not c.offset_cast)
    assert(not prep())
end
do
    local c,o=sample("cDash",240,61)
    local r=require("orange.gs_response")
    o.drawn=false;o.aim_active=false;o.slinger_aim_active=false
    o.motion_id,o.action_frame=163,99.5
    o.stamina,o.health=145,150
    o.head_distance,o.head_axis_along,o.head_axis_offset=3.94,2.77,2.97
    o.beam_events={{stage="warning",family="large",id=2,at=9.66,start={x=1,y=2,z=3}}}
    local function try()return r.running_guard(c,o,10,c.hunter_move,"cToRailgunAttack") end
    assert(not try())
    o.beam_uid=22;o.beam_events[1].terrain={};assert(not try())
    o.beam_events[1].terrain=nil;o.slinger_aim_active=true;assert(not try())
    o.slinger_aim_active=false
    assert(try().action=="guard" and c.beam_guard.until_at>10.7)
end
print("Ground pairs, lateral glide, front alignment, actual draw, one shot and no false chase passed")
