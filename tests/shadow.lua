local sample={player_ready=true,playing=false,weapon_type=0,target_found=true,target_unique_index=7,
    quest_id=450,health_ratio=1,mounted=false,distance=10}
local function forbidden() error("shadow crossed a side-effect boundary") end
local goal={mission_id=450,asset_id="600100"}
package.loaded["orange.quest"]={resolve=function()return goal end,offline=function()return true end,
    prepare=forbidden,depart=forbidden}
package.loaded["orange.sensors"]={sample=function()return sample end}
package.loaded["orange.items"]={quick_use=forbidden,cursor=forbidden}
package.loaded["orange.loot"]={new=function()return {step=forbidden,observe=forbidden} end}
package.loaded["orange.hits"]={reset=function()end,observe=function()end}
package.loaded["orange.supply"]={step=forbidden}
local order={action="use_item",item="might_seed"}
package.loaded["orange.combat"]={new=function()return {step=function()return order,"test" end} end}
local m=require("orange.runtime")
local cmd={session="abc",operation="shadow",quest="600100"}
assert(m.tick(0,true,cmd).phase=="waiting")
sample.playing=true
for i,a in ipairs({"attack","use_item","mount","dodge"}) do
    order.action=a
    local result=m.tick(i,true,cmd)
    assert(result.phase=="shadow" and not result.intent and not result.item_request)
    assert(result.proposed_intent.action==a)
end
sample.playing=false
assert(m.tick(6,true,cmd).phase=="complete")
print("Shadow: no autonomous departure, native item, claim or worker input")
