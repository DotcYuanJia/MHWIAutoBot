local Plan=require("orange.gs_planner")
local Defense=require("orange.gs_defense")
local Combat=require("orange.combat")
local function sample(h,id,frame)
    return {hunter_action_name="app.Wp00Action."..h,hunter_motion_bank_id=20,hunter_motion_id=id,hunter_action_frame=frame,
        target_profile="rey_dau",target_anatomy="rey_dau",target_legendary=2,quest_id=450,target_found=true,
        target_unique_index=42,weapon_type=0,mounted=false,drawn=true,health_ratio=.92,stamina_ratio=.88,stamina=94,
        bearing_deg=2,facing_bearing_deg=3,distance=7,move_action_enabled=true,aim_distance=3,aim_age=.04,
        aim_kind="head",aim_height=1.1,aim_bearing_deg=0,in_combat=true,action_name="app.Em0156_00Action.cHook",
        action_frame=17,motion_bank_id=2,motion_id=225,gs_flags={},gs_tracks={slot=0,slots=3},
        body_attack_shapes=2,body_attack_set=6,body_attack_at=2,body_attack_distance=3,body_attack_index=1,
        hit_forecast={source="active",at=2,uid=42,entry=.21,eta=.20,tracks=2,total=2,state="intercept",
            complete=true,danger_activation=2,danger_index=1,danger_set=6,angle=9,gap=2.61}}
end
local function bit(open,pre)return {open=open,pre=pre,source="bits"} end
local o=sample("cStrongVerticalSlash",237,56)
o.gs_tracks.tackle=bit(false,true)
assert(not Plan.shoulder(o,"cStrongVerticalSlash"),"RMB actually produced strong side slash")
assert(Defense.window("cStrongVerticalSlash",237,"tackle")[3]==133)
o=sample("cSideSlash",214,57)
o.gs_tracks.tackle=bit(false,true)
assert(Plan.decide(o,"cSideSlash",19,6,"body")=="side_tackle")
o.hunter_action_frame=105
assert(not Plan.shoulder(o,"cSideSlash"))
assert(Defense.window("cSideSlash",214,"tackle")[3]==104)
o=sample("cCharge",212,8)
assert(Plan.decide(o,"cCharge",12,6,"body")=="charge")
assert(not Plan.decide(o,"cCharge",12,9,"body"))
assert(not Plan.decide(o,"cCharge",12,6,"field"))
o.stamina=24
assert(not Plan.shoulder(o,"cCharge"))
o=sample("cStrongCharge",321,24)
o.gs_tracks.strong_tackle=bit(false,true)
assert(Plan.decide(o,"cStrongCharge",24,6,"body")=="charge")
o.gs_tracks.strong_tackle=bit(false,false)
assert(not Plan.shoulder(o,"cStrongCharge"))
o=sample("cSpiritCharge",326,74)
assert(Plan.decide(o,"cSpiritCharge",32,4,"roar")=="charge")
o=sample("cDodgeFront",60,17)
o.gs_tracks.tackle=bit(false,true)
assert(Plan.roll_input(o,"cDodgeFront",{action="attack"})=="roll_tackle")
o.hunter_action_frame=9
o.gs_tracks.tackle=bit(false,false)
assert(Plan.roll_input(o,"cDodgeFront",{action="attack"})=="wait")
o.gs_flags.no_hit_timer=.12
assert(Plan.decide(o,"cDodgeFront",4,6,"body")=="evading")
o.gs_flags.no_hit_timer=0
assert(Plan.decide(o,"cDodgeFront",4,6,"body")~="evading")
o=sample("cTackle",217,12)
o.gs_flags.hyper=true
o.gs_flags.base_hyper=true
assert(Plan.decide(o,"cTackle",15,6,"body")=="covered")
o.hunter_action_frame=38
assert(Plan.decide(o,"cTackle",7,6,"body")~="covered")
o.gs_flags.hyper=false
o.gs_flags.base_hyper=false
o.gs_flags.super=true
o.hunter_action_frame=46
assert(Plan.decide(o,"cTackle",8,6,"body")~="covered")
assert(Plan.decide(o,"cTackle",18,6,"body")=="guard")
o=sample("cVerticalSlash",213,61)
o.cancel_pre_guard=false
assert(Plan.decide(o,"cVerticalSlash",26,6,"body")=="guard")
o=sample("cStrongVerticalSlash",237,82)
local c=Combat.new()
local i,reason=c:step(o,2)
assert(i and i.action=="approach" and o.gs_plan.choice=="step",reason)
o=sample("cAttackToWalk",341,2)
o.hit_forecast.entry=.12
o.hit_forecast.eta=.11
o.body_attack_at,o.hit_forecast.at=2.09,2.09
o.gs_tracks.guard=bit(true,false)
i,reason=c:step(o,2.09)
assert(i and i.action=="guard" and o.gs_plan.guard_input=="live",reason)
o=sample("cTackle",217,12)
o.gs_flags.hyper=true
i,reason=Combat.new():step(o,2)
assert(not i and o.gs_plan.choice=="covered",reason)
o=sample("cStrongCharge",321,38)
o.gs_tracks.strong_tackle=bit(false,true)
i,reason=Combat.new():step(o,2)
assert(i and i.action=="tackle" and i.confirmed_charge,reason)
o=sample("cIdle",0,10)
o.gs_tracks.tackle=bit(true,true)
assert(not Plan.shoulder(o,"cIdle"))
o=sample("cVerticalSlash",213,65)
local p={}
Plan.observe(p,o,"cVerticalSlash",1)
Plan.observe(p,o,"cVerticalSlash",1.08)
assert(o.gs_clock.frozen>.07 and Plan.guard(o,"cVerticalSlash")>20)
o.target_unique_index=24
Plan.observe(p,o,"cVerticalSlash",1.16)
assert(not o.gs_clock.frozen)
o=sample("cTackle",217,35)
o.gs_flags.tackle_category,o.gs_flags.tackle_index=2,15
assert(Plan.chain(o,"cTackle")=="strong")
o.gs_flags.tackle_index=17
assert(Plan.chain(o,"cTackle")=="spirit")
o.gs_tracks.spirit=bit(false,true)
assert(Plan.chain_ready(o,"cTackle","spirit",205,false))
assert(not Plan.chain_ready(o,"cTackle","spirit",84,false))
o.hunter_action_frame=93
o.gs_tracks.spirit=bit(false,false)
assert(not Plan.chain_ready(o,"cTackle","spirit",205,false))
o=sample("cMove",31,20)
o.rey_response="wing_windup"
local order={action="strafe",sprint=true,side_item="max_potion"}
assert(Plan.keep_drawn(o,"cMove",order) and not order.sprint and not order.side_item)
o=sample("cGuardReaction_Middle",128,41)
o.action_name="app.Em0156_00Action.cRailgunShortRange"
o.motion_id,o.action_frame=363,46
o.rail_point,o.rail_point_age,o.rail_point_source={x=5,y=0,z=1},.42,"warning"
o.player_position={x=1,y=0,z=0}
o.guard_active,o.gs_flags.guard=true,true
o.body_attack_shapes,o.hit_forecast=0,nil
local sustained=Combat.new():step(o,1)
assert(sustained and sustained.action=="guard" and sustained.continue_guard and sustained.duration>.85)
o.gs_flags.guard=false
assert(not Plan.continue_block(o,"cGuardReaction_Middle","cRailgunShortRange",1))
do
    local g=sample("cGuardReaction_Middle",128,56.69)
    g.guard_active,g.gs_flags.guard=true,true
    g.action_name="app.Em0156_00Action.cToBladeGlideFromGroundToGroundAttack"
    g.motion_id,g.action_frame,g.facing_bearing_deg=26,13.12,-28.61
    g.body_attack_set,g.target_object_address=0,"glide"
    local q=g.hit_forecast
    q.danger_set,q.activation,q.impact_angle,q.entry=0,2,-20.11,.25
    local bot=Combat.new({input_backend="gamepad"})
    local input=bot:step(g,2)
    assert(input and input.action=="guard" and input.continue_guard and input.duration>.45)
    assert(g.gs_route=="continue_guard_body" and bot.block_carry.source=="body")
    assert(not bot:step(g,2.05))
    assert(not Plan.continue_block(g,"cGuardReaction_Middle","cToBladeGlideFromGroundToGroundAttack",2.13))
    for k,v in pairs({flank=true,impact_angle=-72,tracks=1,uid=7,danger_set=9,entry=.42,activation=8}) do
        local old=q[k];q[k]=v
        assert(not Plan.continue_block(g,"cGuardReaction_Middle","cToBladeGlideFromGroundToGroundAttack",2),k)
        q[k]=old
    end
end
o=sample("cDodgeRight",62,42.61)
o.hit_forecast.flank=true
o.hit_forecast.impact_angle=111
o.hit_forecast.danger_set=0
o.gs_tracks.tackle=bit(true,true)
assert(Plan.decide(o,"cDodgeRight",9,0,"body")=="roll_tackle")
o=sample("cSpiritVerticalSlash2",248,150.32)
o.hit_forecast,o.body_attack_shapes=nil,0
o.action_name,o.motion_bank_id,o.motion_id,o.action_frame="app.Em0156_00Action.cRoar",4,1,100.54
local roll=Combat.new():step(o,1)
assert(roll and roll.action=="dodge")
o=sample("cGuardReaction_Tech",129,18.5)
o.action_name,o.motion_bank_id,o.motion_id,o.action_frame="app.Em0156_00Action.cSlashLeftDouble",50,179,19.04
o.hit_forecast,o.body_attack_shapes=nil,0
local c2=Combat.new()
c2.hunter_move,c2.move_started="cGuardReaction_Tech",0
assert(not c2:plan_offset(o,.12,"cSlashLeftDouble",false) and o.offset_declined)
o=sample("cDash",4,29)
o.action_name,o.motion_bank_id,o.motion_id,o.action_frame="app.Em0156_00Action.cBladeSwingFly",2,96,138
o.hunter_motion_bank_id,o.drawn,o.health_ratio=0,false,1/150
o.inventory,o.hit_forecast,o.body_attack_shapes={mega_potion=8},nil,0
o.body_attack_at,o.body_attack_distance,o.body_attack_set,o.body_attack_index=nil,nil,nil,nil
o.distance,o.aim_distance,o.aim_reachable=15.5,13,false
local escape,why=Combat.new():step(o,1)
assert(escape and escape.action=="strafe" and not escape.sprint and escape.side_item=="mega_potion",why)
print("Live GS routes: input identity, held guard, recovery step, shoulder, live armor, endurance, iframe and hit-stop passed")
