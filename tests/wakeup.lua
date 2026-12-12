local Wake=require("orange.wakeup")
local Combat=require("orange.combat")
local function sample()
    return {player_position={x=0,y=0,z=1.35},target_position={x=-5,y=0,z=0},
        head_position={x=0,y=1,z=0},head_age=.1,head_height=1,head_bearing_deg=0,
        aim_kind="tail",aim_distance=1,distance=5,weapon_type=0,drawn=false,hit_count=3,
        hunter_action_name="app.PlayerCommonAction.cIdle",target_hp=1000,health_ratio=1,
        action_name="app.Em0002_00Action.cDamageSleep",target_found=true,playing=true,
        motion_bank_id=3,motion_id=28,target_unique_index=18,target_anatomy="rathalos",
        target_profile="generic",mounted=false,barrel_can_place=true,barrel_owned_count=0,
        inventory={mega_barrel_bomb=2,large_barrel_bomb=2}}
end
local function loop(o) o.motion_bank_id,o.motion_id=4,40 end
local o,bot=sample(),Combat.new()
assert(bot:step(o,0).action=="release")
assert(not bot:step(o,.6),"no early attacks during sleep transition")
loop(o)
local v=bot:step(o,4)
assert(v.action=="use_item" and v.item=="mega_barrel_bomb")
o.wakeup.request.barrel_input_at=4.1
o.item_pending=true
assert(not bot:step(o,5.3) and o.wakeup.confirmed==0,"request is not placement")
o.item_pending=false
o.inventory.mega_barrel_bomb=1
o.barrel_entities={{uid=42,kind="mega_barrel_bomb"}}
assert(bot:step(o,5.6).action=="use_item")
o.wakeup.request.barrel_input_at=5.7
assert(o.wakeup.confirmed==1 and o.wakeup.consumed==1)
o.inventory.mega_barrel_bomb=0
local back=bot:step(o,7.1)
assert(o.wakeup.confirmed==1 and o.wakeup.consumed==2,"do not reuse a UID")
assert(back.action=="strafe" and #o.wakeup.requests==2)
o.player_position={x=9,y=0,z=0}
o.head_bearing_deg=65
assert(bot:step(o,8).action=="turn")
o.head_bearing_deg=2
assert(bot:step(o,8.3).draw_direction=="forward")
local function motion(name,id,f,level)
    o.drawn=true
    o.hunter_action_name="app.Wp00Action."..name
    o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=20,id,f
    o.charge_level=level
end
motion("cVerticalSlash",213,33)
assert(not bot:step(o,9))
motion("cVerticalSlash",213,39)
assert(bot:step(o,9.2).action=="attack")
motion("cStrongVerticalSlash",237,52)
assert(not bot:step(o,10))
motion("cStrongVerticalSlash",237,58,3)
assert(bot:step(o,10.1).action=="charge")
assert(not bot:step(o,10.2),"ignore previous level before true charge")
motion("cSpiritCharge",326,78,2)
assert(not bot:step(o,11.3))
motion("cSpiritCharge",326,113,3)
assert(bot:step(o,12.2).action=="release")
motion("cSpiritVerticalSlash",248,37)
assert(not bot:step(o,12.9) and o.wakeup.stage=="light")
motion("cSpiritVerticalSlash2",248,101)
assert(not bot:step(o,14) and o.wakeup.stage=="heavy")
o.hit_count=4
bot:step(o,14.1)
assert(o.wakeup.result=="hunter contact")

local function start()
    local w,s=Wake.new(),sample()
    loop(s)
    w:step(s,0,"cIdle")
    return w,s
end
local w,s=start()
s.barrel_can_place=false
assert(not w:step(s,.2,"cIdle"))
assert(w:step(s,1.5,"cIdle").action=="strafe" and #s.wakeup.requests==0)
w,s=start()
assert(w:step(s,.2,"cIdle").action=="use_item")
assert(not w:step(s,4.7,"cIdle") and s.wakeup.stage=="verify","selection is not use")
s.wakeup.request.selection_cancelled="target moved"
assert(w:step(s,4.8,"cIdle").action=="strafe" and s.wakeup.confirmed==0)
w,s=start()
assert(w:step(s,.2,"cIdle").action=="use_item")
s.wakeup.request.barrel_input_at=.21
assert(w:step(s,4.7,"cIdle").action=="strafe" and s.wakeup.confirmed==0)
w,s=start()
s.inventory={}
s.head_age=.8
assert(not w:step(s,.2,"cIdle"))
assert(not w:step(s,2,"cIdle") and s.wakeup.done)
w,s=start()
s.inventory={}
s.player_position={x=9,y=0,z=0}
assert(w:step(s,.2,"cIdle").action=="attack")
w.run.holding=.6
s.action_name="app.Em0002_00Action.cToDamageSleepCancel"
assert(w:step(s,1,"cStrongVerticalSlash").action=="release")
assert(not w.run and not w:step(s,2,"cIdle"))
w,s=start()
s.inventory={}
s.player_position={x=6.72,y=0,z=0}
s.head_height=-1.12
assert(w:step(s,1,"cRun").action=="strafe","allow a temporary slope during the retreat")
s.player_position.x=7.59
s.head_height=.05
assert(w:step(s,1.5,"cRunStop").action=="strafe","9530c4 light strike still hit the jaw from here")
s.player_position.x=9.02
s.head_height=-1.26
assert(w:step(s,2.5,"cRunStop").action=="attack")
w,s=start()
s.target_unique_index=23
assert(not w:step(s,.5,"cIdle") and not w.run)
-- Replay 9530c4 in head-relative coordinates. A near-side barrel on
-- the direct path detonated during the first vertical slash.
w,s=start()
s.player_position={x=1.39,y=0,z=.91}
s.head_facing_bearing_deg=-129.67
s.head_bearing_deg=-31.73
assert(w:step(s,.2,"cIdle").action=="strafe","do not place while facing out of the head")
s.barrel_owned_count=2
w.run.confirmed=2
s.barrel_entities={{uid=10715137,position={x=2.53,z=.55}},{uid=10715138,position={x=-1.2,z=1.23}}}
s.player_position={x=7.46,y=0,z=-.23}
s.head_bearing_deg=-2.19
assert(w:step(s,1,"cRunStop").action=="strafe")
local line=w.run.line
assert(not line.blocked and line.angle<=-35,"aim around the near barrel")
for _,b in ipairs(s.barrel_entities) do
    local p=b.position
    assert(p.x*line.ax+p.z*line.az<=.3 or math.abs(p.x*line.az-p.z*line.ax)>=1.85)
end
w,s=start()
s.inventory={}
s.player_position={x=9,y=0,z=0}
assert(w:step(s,.2,"cIdle").action=="attack")
s.hunter_action_frame,s.sleep_active,s.hit_tracking=151,true,true
assert(w:step(s,8,"cSpiritVerticalSlash2").action=="sheathe")
assert(w.run.retry and w.run.spacing<9)
s.player_position.x=w.run.spacing
assert(w:step(s,11,"cIdle").action=="attack")
assert(not w:step(s,18,"cSpiritVerticalSlash2") and w.run.done,"only one retry while still asleep")
print("Sleep: loop, independent head, owned barrel identity, spacing, chain, early wake, timeout passed")
-- 0c9c62: the 9 m waypoint was across the neck and the straight
-- approach ran in place until timeout.
w,s=start()
s.inventory={}
s.target_anatomy="rey_dau"
s.player_position={x=-5,y=0,z=.2}
s.head_bearing_deg=-2.29
local around=w:step(s,.21,"cIdle")
assert(w.run.skirt=="out" and around.action=="strafe" and around.direction~="forward")
s.player_position={x=-5,y=0,z=5.5}
w:step(s,.67,"cRun")
assert(w.run.skirt=="around")
s.player_position={x=2.2,y=0,z=5}
w:step(s,1.2,"cRun")
assert(w.run.skirt=="clear")
-- Change only the wake line on a steep approach, without asking
-- for another barrel or swinging through a known near-side barrel.
w,s=start()
s.inventory={}
s.player_position={x=9,y=0,z=0}
s.head_height=-1.77
s.barrel_entities={{uid=42,position={x=-1,z=.1}}}
w.run.confirmed=1
assert(not w:step(s,.2,"cIdle"))
assert(not w:step(s,.7,"cIdle"))
assert(w.run.alternate and w.run.line.adjusted and not w.run.done)
assert(w:step(s,.9,"cIdle").action=="strafe")
print("Sleep: around the neck and one barrel-safe slope adjustment passed")
do
    local pad,r=start()
    pad.pad=true
    r.quest_id,r.target_id,r.target_legendary=450,23,2
    r.inventory={}
    r.player_position={x=9,y=0,z=0}
    r.head_height=3.65
    r.barrel_entities={{uid=42,position={x=-1,z=.1}}}
    pad.run.confirmed=1
    assert(not pad:step(r,.2,"cIdle"))
    assert(not pad:step(r,.7,"cIdle"))
    assert(pad.run.done and pad.run.steep_height==3.65 and not pad.run.alternate)
end
-- e67c96. A solid obstacle on the outside of the neck kept the player
-- in a moving animation while their actual position did not advance.
w,s=start()
s.target_anatomy="rey_dau"
s.player_position={x=-2.4,y=0,z=2.4}
s.head_bearing_deg=160
s.hunter_action_name="app.PlayerCommonAction.cRun"
local a=w:step(s,.22,"cRun")
assert(a and w.run.skirt=="out")
local b=w:step(s,1.46,"cRun")
assert(w.run.skirt=="along" and a.direction~=b.direction)
w:step(s,2.65,"cRun")
assert(w.run.switched and w.run.skirt=="out")
w:step(s,4.0,"cRun")
assert(w.run.skirt=="clear" and w.run.stage=="space")
