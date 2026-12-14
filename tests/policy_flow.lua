local Flow=require("orange.policy.flow")
local Evidence=require("orange.policy.evidence")
local Combat=require("orange.combat")
local Pressure=require("orange.pressure")
local Exchange=require("orange.exchange")

local function finish() error("lower priorities must not run") end
local function next_stage(_,_,_,ctx) ctx.fresh=true;return Flow.next end
local function hold(_,_,_,ctx) assert(ctx.fresh);return nil,"hold" end
local stages={{"observe",next_stage},{"guard",hold},{"unused",finish}}
local key,reason,stage=Flow.run(stages,{}, {},1,{})
assert(not key and reason=="hold" and stage=="guard")
stages[2][2]=function()return end
key,reason,stage=Flow.run(stages,{}, {},1,{})
assert(not key and not reason and stage=="guard")
stages[2][2]=function()return {action="attack"},"opening" end
key,reason,stage=Flow.run(stages,{}, {},1,{})
assert(key.action=="attack" and reason=="opening" and stage=="guard")

local function prior(family,first,wins,n,sources)
    return {family=family,first=first,votes=wins,count=n,sources=sources,source="prior"}
end
assert(not Evidence.supported(12,12,2))
assert(not Evidence.supported(11,11,7))
assert(not Evidence.supported(12,10,4))
assert(Evidence.supported(14,20,3))
for _,p in ipairs({prior("middle","burst",7,12,6),prior("slam","burst",10,15,6)}) do
    local reserve,advice=Evidence.reserve(p)
    assert(not reserve and advice=="short_rail")
end
assert(Evidence.reserve(prior("bite","burst",34,39,7))=="short_rail")
local p=prior("sweep_end","slam",36,67,7)
assert(not Evidence.reserve(p))
p.second,p.votes2="burst",20
assert(Evidence.reserve(p)=="slam_or_rail")
assert(not Evidence.reserve({source="requested",first="burst"}))
assert(not Evidence.request({next_name="app.Em0156_00Action.cBladeSlam",change_requested=true,sample_at=.8},1))

local c=Combat.new({input_backend="gamepad"})
local o={quest_id=450,target_id=23,target_unique_index=11,target_object_address="boss",
    target_found=true,target_hp=30000,target_profile="rey_dau",target_legendary=2,weapon_type=0,
    mounted=false,drawn=true,health_ratio=1,distance=8,in_combat=true,action_frame=145,
    player_position={x=0,y=1,z=0},rey_tempo={rate=63,serial=1},
    motion_bank_id=50,motion_id=246,rey_forecast=prior("middle","burst",7,12,6)}
Exchange.observe(c,o,1,"cRailgunMiddle","cMove")
assert(o.exchange and o.exchange.advice=="short_rail" and not o.exchange.reserve)
assert(not Exchange.before_attack(c,o,1,"cMove"))
o.rey_forecast=prior("middle","middle",15,16,5)
Exchange.observe(c,o,1.1,"cRailgunMiddle","cMove")
assert(o.exchange.reserve=="second_rail")
o.rey_forecast=nil
o.rey_selection={next="middle"}
Exchange.observe(c,o,1.2,"cRailgunMiddle","cMove")
assert(o.exchange.row_hint=="middle" and not o.exchange.reserve)
Pressure.observe(c,o,2,"cSlashLeftDouble")
assert(o.rey_chain and not o.chain_hint)
o.enemy_intent={change_requested=true,next_name="app.Em0156_00Action.cDamageMax",sample_at=2.05}
Pressure.observe(c,o,2.08,"cSlashLeftDouble")
assert(o.rey_chain.next=="cDamageMax" and o.rey_chain.source=="queued")
Pressure.observe(c,o,2.25,"cSlashLeftDouble")
assert(not o.rey_chain and not o.chain_hint)
o.enemy_intent=nil
c.last_uid,c.last_owner=11,"different"
c.retries.test={tries=2}
c.wake.run={uid=11,stage="draw"}
c.charge_until=8
o.distance=nil
local _,note=c:step(o,3)
assert(note=="waiting for hunter and target" and o.decision_stage=="observe")
assert(not c.wake.run and not c.charge_until and c.retries.test.tries==2)
print("Stage priority, evidence, reservation, live request and identity isolation passed")
