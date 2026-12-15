-- Guard and item edges advance with the measured sheathing gear only.
local Stow=require("orange.stow")
local Planner=require("orange.gs_planner")
local Defense=require("orange.gs_defense")
local Field=require("orange.discharge")
local Samples=dofile("tests/fixtures/offset_probe.lua")
local c,o=Samples.sample(true,Samples.moves[1],40,{"cWpMoveOff",3,14})
local function near(a,b)assert(math.abs(a-b)<.001,tostring(a).." versus "..tostring(b))end

for _,r in ipairs({60,84}) do
    c:invalidate()
    o.drawn=true
    o.hunter_motion_id=3
    o.hunter_action_name="app.Wp00Action.cWpMoveOff"
    for j=0,6 do
        o.hunter_action_frame=1+j*r*.07
        Planner.observe(c,o,"cWpMoveOff",1+j*.07)
    end
    assert(o.sheathe_rate==r)
    near(Stow.delay(o,false),51/r)
    near(Stow.delay(o,true),40/r)
    o.hunter_action_frame=26
    near(Stow.lock(o),25/r)
    assert(Stow.walk_speed(o,.1,1.85)<3.3)
    o.drawn,o.hunter_action_frame=false,56
    assert(Stow.lock(o)==0)
    assert(Stow.walk_speed(o,.14,5.5)<5.3)
    o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cWpDodgeOff",4,29
    near(Stow.lock(o),11/r)
    assert(not c:can_use(o,"max_potion",1.8))
    o.inventory={max_potion=2}
    assert(not c:can_use(o,"max_potion",1.8))
    Planner.decide(o,"cWpDodgeOff",11,1,"body")
    near(o.gs_plan.roll,12*60/r)
    o.hunter_action_frame=40
    assert(c:can_use(o,"max_potion",1.8))
    o.hunter_action_name="app.Wp00Action.cDodgeLeft"
    assert(not Stow.lock(o))
    o.hunter_motion_id=61
    o.drawn=true
    assert(Stow.walk_speed(o,.4,1.85)==1.85)
    assert(Defense.window("cDodgeLeft",61,"dodge")[2]==68)
    assert(Stow.sprint_reach(o,"cDodgeLeft",2)>5)
end
near(Stow.travel(3,0,60,114/60,7.25),Stow.travel(3,0,84,114/84,7.25))
assert(Stow.travel(3,0,84,1.4,7.25)>Stow.travel(3,0,60,1.4,7.25)+1)

-- A late field stays dangerous at the destination after the roll ends.
-- A contact with a known entry or an unverified cancel never changes.
do
    c,o=Samples.sample(true,Samples.moves[1],36,{"cGuardEnd",122,10})
    o.motion_bank_id,o.motion_id=2,226
    o.player_position,o.target_position={x=0,y=0,z=0},{x=8,y=0,z=0}
    o.bearing_deg,o.facing_bearing_deg=0,0
    o.hurt_pose={hunter_source="live",at=10,hunter={{0,.5,0,0,1,0,.28,1},{0,1,0,0,1.55,0,.29,1}}}
    o.ground_uid=o.target_unique_index
    o.ground_events={{id=29,x=4.22,y=1,z=0,radius=2,at=11.03}}
    o.exchange={}
    o.gs_tracks.dodge={index=3,pre=true,open=false,source="bits"}
    o.hit_forecast={source="active",at=10,state="uncertain",uid=o.target_unique_index,
        request=6,danger_set=6,gap=4,angle=0}
    o.body_attack_set,o.body_attack_at,o.body_attack_shapes=6,10,2
    local function choice()return Field.delayed_roll(o,10,"cGuardEnd","forward")end
    local k=choice()
    assert(k and k~=0 and o.exchange.pulse_roll.original<0 and o.exchange.pulse_roll.lower>.38)
    o.hit_forecast.entry=.13
    assert(not choice())
    o.hit_forecast.entry=nil
    o.gs_tracks.dodge.pre=false
    assert(not choice())
    o.gs_tracks.dodge.pre=true
    o.ground_uid=o.target_unique_index+1
    assert(not choice())
    o.ground_uid=o.target_unique_index
    o.beam_risk={lead=.2}
    assert(not choice())
    o.beam_risk=nil
    o.hurt_pose.at=9.84
    assert(not choice())
end
do
    local busy=require("orange.policy.items").busy
    local sample={item_pending=true,pending_item_name="max_potion",move_action_enabled=true,
        drawn=false,weapon_type=0,hunter_action_name="app.PlayerCommonAction.cDash"}
    assert(not busy(sample))
    sample.hunter_action_name="app.PlayerCommonAction.cUseItemDrink"
    assert(busy(sample))
    sample.hunter_action_name="app.Wp00Action.cStrongVerticalSlash"
    sample.drawn=true
    assert(not busy(sample))
    sample.pending_item_name="mega_barrel_bomb"
    assert(busy(sample))
end
print("Gear timings, sheathed flag before unlock, roll recovery and delayed fields passed")
