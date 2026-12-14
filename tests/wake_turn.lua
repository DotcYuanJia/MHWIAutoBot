local Wake=require("orange.wakeup")
local function sample()
    local w=Wake.new({input_backend="gamepad"})
    local o={player_position={x=8.02,y=0,z=0},target_position={x=-6,y=0,z=0},
        head_position={x=0,y=.7,z=0},head_height=.7,head_age=.04,head_bearing_deg=1,
        head_facing_bearing_deg=-20,weapon_type=0,drawn=false,hit_count=13,hit_tracking=true,
        target_hp=5000,health_ratio=1,action_name="app.Em0156_00Action.cDamageSleep",target_found=true,
        motion_bank_id=4,motion_id=41,target_unique_index=108,target_anatomy="rey_dau",playing=true,
        mounted=false,quest_id=450,target_legendary=2,target_id=23,sleep_active=true,
        horn_points={{name="L_Horn1",pos={x=1.23,z=.41}},{name="R_Horn1",pos={x=1.11,z=-.4}}},
        barrel_entities={{uid=1,position={x=-.15,z=.36}},{uid=2,position={x=-.55,z=.75}}}}
    w.run={uid=108,at=0,stable=1,baseline=13,hp=5000,stage="space",next_at=0,requests={{},{}},
        confirmed=2,consumed=2,ax=1,az=0,base_x=1,base_z=0,side=1,line={ax=1,az=0}}
    return w,o
end
local w,o=sample()
local i=w:step(o,3,"cIdle")
assert(i and i.action=="attack" and math.abs(i.draw_yaw-1)>=56 and math.abs(i.draw_yaw-1)<=74)
assert(w.run.pivot.final_range>=4.9 and w.run.pivot.final_range<6)
assert(w.run.pivot and w.run.pivot.margin>.80)
o.hunter_motion_bank_id,o.hunter_motion_id,o.drawn=20,248,true
local function hit(f,t)
    o.hunter_action_frame=f
    return w:step(o,t,"cSpiritVerticalSlash2")
end
assert(not hit(38,7.0) and not hit(43,7.1))
o.head_bearing_deg=-31
i=hit(44,7.2)
assert(i and i.action=="blade_aim" and i.track_blade and i.blade_yaw<0 and i.wake_turn)
assert(not hit(46,7.23),"no double edge")
o.head_age=.4
assert(not hit(51,7.34),"no stale steering")
o.head_age=.01
o.head_bearing_deg=1
assert(hit(88,7.96).blade_yaw==0)
assert(not hit(99,8.16),"never steer beyond the final contact")
o.hit_count=14
hit(104,8.25)
assert(o.wakeup.result=="hunter contact")
for _,change in ipairs({
    function(r,s) s.target_legendary=1 end,
    function(r,s) s.head_age=.24 end,
    function(r,s) s.head_height=2.2 end,
    function(r,s) s.horn_points[2]=nil end,
    function(r,s) s.barrel_entities[2].position=nil end,
    function(r,s) r.retry=true end,
    function(r,s) r.alternate=true end,
}) do
    w,o=sample()
    change(w.run,o)
    assert(not Wake.flank(w.run,o,-1,0))
end
w,o=sample()
w:step(o,3,"cIdle")
o.hit_count=14
o.hunter_motion_bank_id,o.hunter_motion_id,o.drawn=20,248,true
local abort=hit(52,7.34)
assert((not abort or not abort.wake_turn) and o.wakeup.result=="hunter contact")
print("Wake turn: two horns, placed barrels, light stroke, heavy correction and stale/early contacts passed")

-- ca85c7 L4296. Relative to the head, the standing point was on the
-- other side of the 0.78 m movement threshold while the drop was safe.
w,o=sample()
w.run.stage,w.run.requests,w.run.confirmed="place",{},0
o.barrel_can_place,o.inventory,o.barrel_entities=true,{mega_barrel_bomb=2},{}
o.head_facing_bearing_deg=-15
w.run.side=-1
o.player_position={x=.38,y=0,z=-1.86}
assert(w:step(o,2,"cWalkStop").action=="use_item")
o.target_hp=4700
assert(not w:step(o,2.2,"cWalkStop") and not w.run.done)
assert(not w:step(o,2.52,"cWalkStop") and w.run.stage=="space" and w.run.uncredited.resumed)
o.sleep_active=false
assert(not w:step(o,2.6,"cWalkStop") and w.run.done)
w,o=sample()
o.target_hp=4700
o.hit_count=14
assert(not w:step(o,2,"cIdle") and w.run.result=="hunter contact")

local lines=require("orange.wake_line")
-- be0595 L1333. The -55 degree line led straight up a ridge, across the
-- two verified barrels. The right-hand side was previously traversed.
local path={ax=.21482648,az=-.97665223,base_x=.92324,base_z=-.38422,
    line={angle=-55},confirmed=2,stage="space",side=1}
o.head_position={x=-389.36090,y=-11.13973,z=1577.53088}
o.player_position={x=-388.79898,y=-11.70029,z=1578.93237}
o.barrel_entities={{position={x=-389.0556,z=1577.6178}},{position={x=-389.07184,z=1577.52832}}}
lines.step(path,o,1,-.562,-1.401,1.51,"cIdle")
assert(path.line.reason=="slope" and path.line.angle>=55 and path.line.estimate> -1.46)
for _,q in ipairs(o.barrel_entities) do
    assert((q.position.x-o.head_position.x)*path.ax+(q.position.z-o.head_position.z)*path.az<=.3)
end
-- On a floor without samples there is no inferred clearance. Retreat
-- around the near edge and stop wasting the rest of the sleep if pinned.
w,o=sample()
o.player_position={x=-1,y=0,z=1}
local function check(t)return select(3,lines.step(w.run,o,t,1,-1,1.414,"cRun")) end
assert(check(1)=="around")
check(1.9);check(2.1);check(3.1);check(3.4)
assert(check(4.5)=="blocked")
print("Sleep: safe placement, uncredited damage, recorded slope and blocked exits passed")
w,o=sample()
o.action_name,o.sleep_self,o.sleep_active="app.Em0156_00Action.cSleep",true,false
o.move_action_enabled,o.mounted,o.distance=true,true,16.7
assert(Wake.dismount(o,"cPorterRideIdle"))
assert(not Wake.dismount(o,"cPorterRideDash"))
o.motion_id=40
assert(not Wake.dismount(o,"cPorterRideIdle"))
o.motion_id,o.head_age=41,.23
assert(not Wake.dismount(o,"cPorterRideIdle"))
w,o=sample()
w.run.alternate,w.run.line.adjusted=true,true
o.sleep_wings={{a={x=4,z=-6},b={x=6,z=-5}}}
local away=Wake.flank(w.run,o,-1,0)
assert(away and away.angle<0,"pick the other side after a slope correction")
w,o=sample()
o.horn_points[2].pos={x=.75,y=.85,z=-1.1}
local arc=w:step(o,3,"cIdle")
assert(arc.action=="attack" and w.run.pivot)
o.hunter_motion_bank_id,o.hunter_motion_id,o.drawn=20,248,true
o.player_position={x=5.6,y=0,z=0}
o.head_bearing_deg=-1
assert(hit(83,7.7).wake_turn)
assert(w.run.pivot.horn=="R_Horn1" and w.run.pivot.bias>7 and w.run.pivot.bias<12.1)
o.barrel_entities[1].position={x=1,z=-.8}
assert(hit(89,7.82).wake_turn and w.run.pivot.bias==0)
