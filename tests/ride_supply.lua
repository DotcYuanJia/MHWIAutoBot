local Ride=require("orange.ride_supply")
local Combat=require("orange.combat")
local function sample()
    return Combat.new({input_backend="gamepad"}),{
        playing=true,mounted=true,target_found=true,target_unique_index=12,target_object_address=75,
        mount_navigating=true,in_combat=false,drawn=false,health_ratio=.86,distance=192,
        hunter_action_name="app.PlayerCommonAction.cPorterRideDash",quest_id=450,
        target_profile="rey_dau",target_id=23,target_legendary=2,inventory={might_seed=7},buffs={seed=0}}
end
local c,o=sample()
local function take(id,wanted,ok,t,action,reason)
    local function cursor(name) assert(name=="might_seed");return id,wanted,ok end
    return Ride.step(c,o,t,cursor,action,reason or "riding to target")
end
local try={action="use_item",item="might_seed",riding_seed=true}
assert(Ride.can_start(c,o,5))
local claimed,i,s=take(3,7,true,5,try)
assert(claimed and i.action=="next_item" and s=="select")
assert(not Ride.can_start(c,o,5.05))
assert(select(3,take(7,7,true,5.07))=="read")
assert(select(3,take(7,7,true,5.21))=="verify")
assert(select(3,take(7,7,false,5.36))=="verify")
assert(select(3,take(7,7,true,5.51))=="verify")
claimed,i,s=take(7,7,true,5.68)
assert(claimed and i.action=="use_selected" and i.item=="might_seed" and s=="use")
assert(not c.seed_cursor and not Ride.can_start(c,o,6))
o.mounted=false
assert(not c:buff_item(o,65),"a seed cannot stop the run-in")
for _,change in ipairs({
    function() o.health_ratio=.33 end,
    function() o.mount_navigating=false end,
    function() o.distance=87 end,
    function() o.target_unique_index=2 end,
    function() o.target_object_address=123 end,
    function() o.mounted=false end,
    function() o.damage_action=true end,
    function() o.buffs.seed=4 end,
    function() c.sharpen_select={} end,
    function() c.rescue={} end,
    function() o.item_pending=true end,
    function() o.in_combat=true end,
    function() c.config.input_backend="keyboard" end
}) do
    c,o=sample()
    assert(take(7,7,true,1,try))
    change()
    assert(not take(7,7,true,1.3) and not c.seed_cursor)
end
c,o=sample()
assert(take(7,7,true,1,try))
assert(not take(7,7,true,1.3,{action="dismount"},"time to engage"))
c,o=sample()
assert(take(3,7,true,1,try))
assert(take(4,7,true,1.2))
assert(select(3,take(3,7,true,1.4))=="absent" and not c.seed_cursor)
c,o=sample()
o.distance=130
assert(not Ride.can_start(c,o,5))
o.action_name,o.in_combat="app.Em0156_00Action.cDyingGlide",true
assert(Ride.can_start(c,o,5))
o.enemy_intent={change_requested=true}
assert(not Ride.can_start(c,o,5))
o.enemy_intent,o.distance=nil,88
assert(not Ride.can_start(c,o,5))
c,o=sample()
assert(take(7,7,true,2,try))
o.mount_navigating=false
assert(not take(7,7,true,2.2) and not c.seed_cursor)
o.mount_navigating=true
assert(not Ride.can_start(c,o,2.3) and Ride.can_start(c,o,2.5))
assert(select(3,take(7,7,true,2.5,try))=="verify" and o.ride_seed.resumed)
assert(select(3,take(7,7,true,2.7))=="use")
c,o=sample()
assert(take(4,7,true,1,try))
o.mount_navigating=false
assert(not take(5,7,true,1.2))
o.mount_navigating=true
assert(take(6,7,true,1.6,try))
o.mount_navigating=false
assert(not take(6,7,true,1.7))
o.mount_navigating=true
assert(not Ride.can_start(c,o,2.2))
print("Ride supply: automatic route, double read, one lap, low health, interrupts and immediate dismount passed")
