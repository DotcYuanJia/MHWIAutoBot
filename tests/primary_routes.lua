local GS=require("orange.gs_planner")
local Defense=require("orange.gs_defense")
local Exchange=require("orange.exchange")
local Finish=require("orange.finishers")
local C=require("orange.combat")
local function actor()
    local c=C.new({input_backend="gamepad"})
    local o={quest_id=450,target_profile="rey_dau",target_found=true,target_unique_index=11,
        target_id=23,target_legendary=2,weapon_type=0,health_ratio=.78,stamina_ratio=.83,
        target_object_address="boss",drawn=true,mounted=false,in_combat=true,distance=5,player_position={x=0,y=0,z=0},
        hunter_motion_bank_id=20,hunter_motion_id=216,hunter_action_frame=81,gs_flags={},
        gs_tracks={slot=0,slots=3,spirit={index=24,source="bits",open=false,pre=true}},
        motion_bank_id=2,motion_id=46,action_frame=125,rey_tempo={serial=8,rate=60},
        aim_candidate_uid=11,aim_age=.05,aim_distance=2.6,aim_kind="right_wing",
        aim_decision={ready=true,relative=2},exchange={stage="recovery",frames=105}}
    return c,o
end
local function allowed(o)
    return GS.chain_ready(o,"cStrongSideSlash",GS.chain(o,"cStrongSideSlash"),o.exchange.frames,false)
end
do
    local c,o=actor()
    assert(GS.slash_chain.cStrongSideSlash and GS.chain(o,"cStrongSideSlash")=="spirit")
    assert(not allowed(o) and o.gs_chain.block=="short_sweep_exit")
    o.hunter_action_frame=52
    o.gs_tracks.spirit.pre=false
    assert(not allowed(o) and o.gs_chain.block=="before_pre")
    o.hunter_action_frame=80
    o.exchange.frames=350
    assert(not allowed(o) and o.gs_chain.block=="no_spirit_bit")
    o.gs_tracks.spirit.pre=true
    assert(allowed(o))
    o.gs_tracks.spirit.index=20
    assert(not allowed(o))
    o.gs_tracks.spirit.index=24
    o.exchange.stage,o.exchange.frames="topple",98
    assert(allowed(o) and o.gs_chain.gamble=="topple_to_shoulder")
    assert(not Exchange.charge(c,o,"cStrongSideSlash",98))
    assert(Exchange.charge(c,o,"cStrongSideSlash",300))
    o.aim_decision.relative=62
    assert(not allowed(o))
    o.aim_decision.relative=12
    o.exchange.frames=40
    assert(not allowed(o))
    o.exchange.frames=98
    o.ground_events={{at=3}}
    assert(not allowed(o))
    o.ground_events=nil
    o.enemy_intent={change_requested=true}
    assert(not allowed(o))
end
do
    local c,o=actor()
    c.before_hunter="cParrySlashHitM"
    o.hunter_motion_id,o.hunter_action_frame=345,15
    o.gs_tracks.spirit.open=true
    Exchange.observe(c,o,1,"cToBladeGlideFromGroundToGroundAttack","cAttackToWalk",63)
    assert(o.exchange.link=="spirit")
    c.before_hunter="cMove"
    Exchange.observe(c,o,1.05,"cToBladeGlideFromGroundToGroundAttack","cAttackToWalk",63)
    assert(not o.exchange.link)
end
do
    local c,o=actor()
    c.melee_focus=true
    o.hunter_motion_id,o.hunter_action_frame=60,42
    o.gs_tracks.focus_strike={index=54,source="bits",open=true}
    o.exchange.reserve="glide"
    local part={distance=3.8,reachable=true,bearing_deg=9,relative=6,kind="open_wound"}
    assert(not Finish.step(c,o,3,"cDodge","cBladeSlam",part))
    o.exchange.reserve,o.exchange.advice=nil,"short_rail"
    assert(Finish.step(c,o,3,"cDodge","cBladeSlam",part).action=="focus_strike")
    assert(Defense.window("cPenetrateSlashHitWeak",513,"strong")[1]==45)
    assert(Defense.window("cPenetrateSlashHitWeak",513,"spirit")[1]==11)
    assert(Defense.window("cPenetrateSlashHighHitWeakGroundR",538,"guard")[2]==137)
end
print("Primary branch identities, short sweep exits, fresh knockdowns and reserve priority passed")
