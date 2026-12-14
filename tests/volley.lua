local C=require("orange.combat")
local D=require("orange.duel")
local P=require("orange.gs_planner")
local O=require("orange.offset")
local X=require("orange.exchange")

local function sample(h,id,f)
    local c=C.new({input_backend="gamepad"})
    c.hunter_move,c.hunter_since=h,3.84
    local o={quest_id=450,target_id=23,target_profile="rey_dau",target_legendary=2,playing=true,
        target_unique_index=4,target_object_address="p",target_found=true,target_hp=24100,in_combat=true,
        player_position={x=0,y=0,z=0},target_position={x=7,y=0,z=0},weapon_type=0,
        drawn=true,mounted=false,health_ratio=.90,health=138,stamina_ratio=.80,stamina=100,distance=7.2,
        aim_candidate_uid=4,bearing_deg=5,facing_bearing_deg=10,move_action_enabled=true,
        head_distance=4,head_bearing_deg=4,head_facing_bearing_deg=9,head_height=1.1,
        head_age=.055,aim_age=.055,aim_distance=4,aim_candidates={{kind="head",distance=4,height=1.1,age=.055,bearing_deg=4}},
        hunter_action_name="app.Wp00Action."..h,hunter_motion_bank_id=20,hunter_motion_id=id,hunter_action_frame=f,
        gs_flags={guard_locked=false},gs_tracks={slot=0,slots=3},exchange={},
        motion_bank_id=50,motion_id=201,action_frame=57.69,motion_speed=1,
        rey_tempo={serial=1,measured=true,rate=70.76},enemy_state={angry=true}}
    return c,o
end

-- Compare the same normalized time in a 79-frame leaf and a 67.27-frame tree.
do
    local c,o=sample("cParryCharge",474,42.91)
    local m="cTurningBite"
    o.motion_leaf={frame=67.69,finish=79,bank=2,tree_end=67.27,weight=.57}
    O.begin(c,o,3.2,m,.945,12,81.68)
    local v={set=12,release=4.145}
    O.observe(c,o,3.6,c.hunter_move)
    O.observe(c,o,4,c.hunter_move)
    local function try()return O.release_bite(c,o,4,c.hunter_move,m,v) end
    o.enemy_state.angry=false;assert(not try())
    o.enemy_state.angry=true;o.rey_tempo.measured=false;assert(not try())
    o.rey_tempo.measured=true;o.motion_leaf.frame=37;assert(not try())
    o.motion_leaf.frame=67.69;o.hunter_motion_id=338;assert(not try())
    o.hunter_motion_id=474;o.target_object_address="q";assert(not try())
    o.target_object_address="p"
    assert(try().action=="release" and v.release==4 and o.offset_timing.earlier>.14)
    assert(not try(),"release cannot repeat")
end

do
    local c,o=sample("cGuard",120,9)
    local q={source="active",state="intercept",at=3.985,age=.015,uid=4,flank=false,
        entry=.26,eta=.25,tracks=23,total=23,gap=5.84,danger_gap=5.94,impact_angle=26.95,
        danger_set=0,overlap=false,closing_speed=37}
    o.body_attack_at,o.body_attack_shapes,o.body_attack_set,o.body_attack_distance=q.at,23,0,5.84
    o.hit_forecast=q
    o.guard_active,o.gs_flags.guard=true,true
    c.guard_until=4.096
    q.uid=2;assert(not P.renew(c,o,c.hunter_move,4))
    q.uid=4;q.flank=true;assert(not P.renew(c,o,c.hunter_move,4))
    q.flank=false;o.body_attack_set=7;assert(not P.renew(c,o,c.hunter_move,4))
    o.body_attack_set=0;assert(not P.renew(c,o,"cGuardEnd",4))
    assert(P.renew(c,o,c.hunter_move,4)>.46)
    assert(not P.renew(c,o,c.hunter_move,4.04))
    local x={source="bits",open=true,pre=false}
    o.guard_active,o.gs_flags.guard=false,false
    o.gs_tracks.dodge=x
    o.motion_bank_id,o.motion_id,o.action_frame=2,26,27
    o.move_action_enabled=false
    local m="cToBladeGlideFromGroundToGroundAttack"
    local function wait(t)return X.wait_roll(c,o,t,"cAttackToWalkLater",m,q) end
    o.hunter_action_frame=89
    q.gap=1.9;assert(not wait(4))
    q.gap=6.1;assert(wait(4))
    assert(wait(4.05))
    assert(not wait(4.14),"do not keep waiting indefinitely")
    q.entry=.098;assert(not wait(4.15))
end

do
    local c,o=sample("cStrongVerticalSlash",237,69)
    o.motion_bank_id,o.motion_id,o.action_frame=3,15,10
    o.exchange={stage="topple",frames=197,move="cToDamageFallDown"}
    c.topple={serial=1,uid=4,owner="p",fall=true,finish=7.29}
    o.aim_decision={selected="right_wing",ready=false}
    o.head_distance=8.54
    o.gs_tracks.dodge={source="bits",pre=true}
    o.cancel_pre_dodge=true
    c.stroke_hit=true
    o.aim_decision.ready=true;assert(not D.down_step(c,o,4,c.hunter_move))
    o.aim_decision.ready=false;o.cancel_pre_dodge=false;assert(not D.down_step(c,o,4,c.hunter_move))
    o.cancel_pre_dodge=true
    assert(D.down_step(c,o,4,c.hunter_move).action=="dodge")
    assert(not D.down_step(c,o,4.1,c.hunter_move))
    o.hunter_action_name="app.Wp00Action.cDodgeFront"
    o.hunter_motion_id,o.hunter_action_frame=60,20
    o.gs_tracks.tackle={source="bits",pre=true}
    o.head_distance=4.8;o.exchange.frames=145
    c.hunter_move,c.hunter_since="cDodgeFront",4.2
    local a=D.down_shoulder(c,o,4.54,c.hunter_move)
    assert(a and a.tackle_source=="roll_tackle")
    assert(not D.down_shoulder(c,o,4.66,c.hunter_move))
end

do
    local c,o=sample("cVerticalSlash",213,38)
    local m="cToRailgunAttack"
    o.motion_id,o.action_frame=163,228
    o.exchange={move=m,stage="recovery",frames=402}
    local function horn()return D.horn(c,o,4,c.hunter_move,m) end
    o.ground_events={{at=4.04}};assert(not horn())
    o.ground_events=nil
    assert(horn().action=="turn" and o.duel.choice=="horn_inspect")
    o.action_frame=286
    assert(not horn(),"clip time alone is no weak point")
    o.aim_candidates[2]={kind="active_head",distance=3.1,bearing_deg=5,height=1.4,age=.1}
    o.gs_tracks.focus_strike={source="bits",index=54,pre=true,open=false}
    c.melee_focus,o.focus_active=true,true
    o.aim_candidate_uid=7;assert(not horn())
    o.aim_candidate_uid=4
    o.gs_tracks.focus_strike.pre=false;assert(not horn())
    o.gs_tracks.focus_strike.pre=true
    assert(horn().action=="focus_strike" and o.duel.choice=="horn_pierce")
    assert(not horn())
end
do
    local c,o=sample("cAttackToWalk",346,28)
    o.motion_bank_id,o.motion_id,o.action_frame=2,363,53
    o.rail_escape={source="geometry",range=11.47,lead=17.69}
    o.distance,o.head_axis_along,o.head_axis_offset=11.89,11.66,5.99
    local function block()return D.burst(c,o,4,c.hunter_move,"cRailgunShortRange",.06) end
    assert(block()=="hold")
    o.stamina=24;assert(not block())
    o.stamina=110;o.rail_escape.range=15;assert(not block())
    o.rail_escape=nil
    o.exchange=nil;o.motion_bank_id,o.motion_id,o.action_frame=50,170,104
    o.hunter_action_name="app.Wp00Action.cMove"
    o.distance,o.head_axis_along,o.head_axis_offset=41.3,33.6,1.68
    o.beam_uid,o.beam_risk=4,{source="terrain",stage="warning",family="fan",count=1,age=.43,sector=5,gap=-1.68}
    assert(X.distant(o,"cToRailgunFly")==111)
    o.beam_risk.count=5;assert(not X.distant(o,"cToRailgunFly"))
end
do
    local c,o=sample("cAimIdle",446,20)
    local m="cToSlashLeftDoubleSecond"
    c.spark={second=false,at=1}
    c.clear_edge={uid=4,actor="p",move=m,start=1,at=3.9,last=3.77,x=0,z=0}
    o.motion_bank_id,o.motion_id,o.action_frame=2,87,21
    o.ground_uid=4
    o.ground_events={{at=4.05,x=0,y=0,z=0,radius=2}}
    assert(not select(2,D.sweep_edge(c,o,4,m,193)) and c.spark)
    o.ground_events[1].at=3.77
    o.player_position.z=1
    assert(not select(2,D.sweep_edge(c,o,4,m,193)) and c.spark)
    o.player_position.z=0
    assert(select(2,D.sweep_edge(c,o,4,m,193)) and not c.spark and o.duel.choice=="past_sweep")
end
do
    local c,o=sample("cDash",114,31)
    o.drawn,o.distance=false,26
    o.motion_bank_id,o.motion_id,o.action_frame=50,169,102.9
    o.beam_uid=4
    local b={family="fan",source="terrain",stage="warning",count=5,lead=.16,
        direct_gap=-1.50,fan_gap=.87,sector=2,age=.42,gap=-1.50}
    o.beam_risk=b
    assert(select(2,X.distant(o,"cToRailgunFly"))=="direct_ray")
    local function brace()return D.rail_guard(c,o,4,"cDash","cToRailgunFly",nil) end
    assert(not brace())
    b.fan_gap=-1.27
    assert(brace()>.85)
    o.slinger_aim_active=true;assert(not brace())
    o.slinger_aim_active=false;o.stamina=40;assert(not brace())
end
do
    local c,o=sample("cAttackToWalk",341,27.42)
    c.before_hunter="cStrongVerticalSlash"
    o.aim_decision={selected="head",ready=true}
    o.exchange={from=c.before_hunter,link="spirit",stage="topple",move="cDamageDown",frames=502}
    o.gs_tracks.spirit={source="bits",open=true,pre=false}
    o.head_distance,o.head_bearing_deg,o.head_facing_bearing_deg=5.57,-36.68,-24.17
    local function check()return X.charge_link(c,o,c.hunter_move,o.exchange.frames)end
    assert(check()=="cSpiritCharge" and X.charge(c,o,c.hunter_move,502))
    o.gs_tracks.spirit.open=false;assert(not check())
    o.gs_tracks.spirit.open=true;o.exchange.frames=210;assert(not check())
    o.exchange.frames=502;o.hunter_action_frame=57;assert(not check())
    o.hunter_action_frame=27;o.aim_decision.selected="left_wing";assert(not check())
    o.aim_decision.selected="head";c.before_hunter="cVerticalSlash";assert(not check())
end
do
    local c,o=sample("cSpiritCharge",326,70)
    o.motion_bank_id,o.motion_id,o.action_frame=3,14,94
    o.head_distance,o.distance,o.aim_distance=7.31,11.63,12.83
    o.exchange={stage="topple",frames=493}
    o.charge_request={state="confirmed"}
    c.charge_until=5.11
    c.topple={uid=4,owner="p",id=14,serial=1}
    c.ordinary_charge={uid=4,critical=true,expected="cSpiritCharge",entered=2.73,until_at=5.11}
    local function hold()return D.keep_on_fall(c,o,4,c.hunter_move,"cDamageDown") end
    assert(hold() and c.charge_until==5.11)
    o.max_charge=true;assert(not hold())
    o.max_charge=false;o.motion_id=16;assert(not hold())
    o.motion_id=14;o.storm={lead=.2};assert(not hold())
    o.storm=nil;c.topple.serial=2;assert(not hold())
end
do
    local c,o=sample("cStrongVerticalSlash",237,68)
    local function depart()return D.depart(c,o,4,c.hunter_move,"cTakeOffDashTurn")end
    o.motion_bank_id,o.motion_id=1,124
    assert(not select(2,depart()),"never assume a retreat during active combat")
    o.in_combat=false
    assert(select(2,depart())=="skip true slash on confirmed zone departure")
    o.hunter_action_frame=84
    local a=depart()
    assert(a and a.sprint and a.action=="approach")
    o.storm={lead=.18};assert(not select(2,depart()))
end
print("Measured bite release, continuous guard, glide rollover, grounded shoulder and actual horn gates passed")
