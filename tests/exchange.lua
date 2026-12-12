local X=require("orange.exchange")
local Combat=require("orange.combat")
local function fresh()
    local c=Combat.new()
    c.hunter_move,c.hunter_since="cIdle",0
    return c,{quest_id=450,target_profile="rey_dau",target_id=23,weapon_type=0,target_legendary=2,
        target_found=true,target_unique_index=6,target_object_address="a",health_ratio=.81,stamina_ratio=.75,
        distance=8,mounted=false,drawn=true,player_position={x=0,z=0},target_position={x=8,z=0},bearing_deg=0,
        facing_bearing_deg=5,rey_tempo={rate=63,serial=1},move_action_enabled=true,hunter_motion_bank_id=20,
        motion_bank_id=4,motion_id=1,action_frame=130,aim_age=.035}
end
local c,o=fresh()
o.hunter_motion_id,o.hunter_action_frame=129,8.7
X.observe(c,o,1,"cRoar","cGuardReaction_Tech")
assert(o.exchange.pre==10 and o.exchange.start==24 and X.before_attack(c,o,1,"cGuardReaction_Tech"))
o.hunter_action_frame=11
X.observe(c,o,1.05,"cRoar","cGuardReaction_Tech")
assert(o.exchange.riposte and not X.before_attack(c,o,1.05,"cGuardReaction_Tech"))
o.hunter_motion_id=131
X.observe(c,o,1.07,"cRoar","cGuardReaction_TechMiddle")
assert(o.exchange.pre==16 and o.exchange.start==48 and not o.exchange.riposte)
o.hunter_motion_id=341;c.before_hunter="cStrongVerticalSlash"
X.observe(c,o,1.1,"cRoar","cAttackToWalk")
assert(o.exchange.link=="spirit" and X.before_attack(c,o,1.1,"cAttackToWalk"))
c.before_hunter="cVerticalSlash"
X.observe(c,o,1.1,"cRoar","cAttackToWalk")
assert(o.exchange.link=="strong" and not X.before_attack(c,o,1.1,"cAttackToWalk"))

c,o=fresh()
o.motion_bank_id,o.motion_id,o.action_frame=3,15,4
assert(not X.topple(c,o,0,"cDamageDown"))
o.motion_id=14
local left=X.topple(c,o,.1,"cDamageDown")
assert(left>570 and not X.charge(c,o,"cRun",left))
o.motion_id=15
for i=2,53 do left=X.topple(c,o,i/10,"cDamageDown") end
assert(left>260 and left<285 and X.charge(c,o,"cVerticalSlash",left))
o.motion_id=16
assert(X.topple(c,o,5.42,"cDamageDown")<=60)
o.motion_id=15
assert(not X.topple(c,o,6.3,"cDamageDown"))
assert(not c.topple)

c,o=fresh()
o.aim_candidate_uid=6
o.aim_candidates={{kind="head",distance=3.7,height=1,bearing_deg=95,age=.03},
    {kind="open_wound",distance=7,height=1,bearing_deg=-65,age=.03}}
local original={kind="open_wound",distance=7,bearing_deg=-65,reachable=false}
X.observe(c,o,2,"cDamageDown","cIdle")
local a=X.redirect(c,o,2,"cIdle","cDamageDown",original)
assert(a.action=="approach" and a.direction=="right" and o.exchange.turn.kind=="head")
o.aim_candidate_uid=7
assert(not X.redirect(c,o,2.2,"cIdle","cDamageDown",original))
o.aim_candidate_uid=6
o.storm={lead=.2}
assert(not X.redirect(c,o,2.3,"cIdle","cDamageDown",original))
o.storm=nil;o.enemy_intent={change_requested=true}
assert(not X.redirect(c,o,2.4,"cIdle","cDamageDown",original))

c,o=fresh()
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cDodge",60,17
o.gs_flags={};o.gs_tracks={slot=0,slots=3,tackle={source="bits",pre=true,open=false}}
o.motion_id,o.motion_bank_id,o.action_frame=99,2,155
X.observe(c,o,.2,"cBladeSwingFly","cDodge",214)
local part={height=1.24,forward=1.9,lateral=1.8,relative=43,distance=2.86,reachable=true}
o.storm={lead=.6}
assert(not X.shoulder(c,o,.21,"cDodge",part))
o.storm=nil
local action=X.shoulder(c,o,.23,"cDodge",part)
assert(action and action.tackle_source=="roll_tackle")
assert(not X.shoulder(c,o,.4,"cDodge",part))
c,o=fresh()
o.motion_bank_id,o.motion_id,o.action_frame=50,163,99
o.head_axis_offset,o.head_age=6,.02
o.beam_risk={id=7,stage="warning",source="transformed",gap=6.5,age=.1}
X.observe(c,o,.05,"cToRailgunAttack","cIdle")
local function rail(t,f)
    o.action_frame=f
    return X.rail(c,o,t,"cToRailgunAttack")
end
assert(not rail(.05,99) and o.exchange.tracking)
assert(not rail(.09,102))
assert(rail(.14,105).action=="approach")
o.beam_risk.source="aim"
assert(not rail(.25,112))
o.beam_risk.source="terrain"
assert(not rail(.29,114))
o.ground_events={{at=.57}}
assert(not rail(.34,117))
print("Exchange: native guard timing, path-sensitive charge, timed topple, physical pivot, shoulder and locked beam")
