-- Offline deterministic tests of the restock state machine. No game APIs are loaded.
package.path = "./?.lua;" .. package.path
local now = 0
os.clock = function() return now end
local enums = {POUCH=0, BOX=1, DefaultBox=0, DefaultPouch=1, ITEM_0000=1,
    ITEM_0196=169, ITEM_0194=167, ITEM_0001=2, ITEM_0003=4, ITEM_0152=125, ITEM_0202=175,
    ITEM_0223=196, ITEM_0013=14, ITEM_0014=15, ITEM_0004=5, ITEM_0204=177, ITEM_0010=11}
local needs = {[1]=10,[169]=5,[167]=5,[2]=10,[4]=2,[125]=10,[175]=3,[196]=2,[14]=2,[15]=3,[5]=1,[177]=2,[11]=3}
local stocks, hooks, camp, mode, native_calls, ammo_calls, accepted
local function reset(native)
    now, camp, mode, hooks, native_calls, ammo_calls, accepted = 0, true, native, {}, 0, 0, -1
    stocks={}
    for id,max in pairs(needs) do stocks[id] = {max,0} end
    stocks[2],stocks[125],stocks[4] = {3,145},{0,33},{0,0}
    package.loaded["orange.supply"]=nil
    return require("orange.supply")
end
local function fill()
    stocks[2][1],stocks[2][2]=10,138
end
local function object(fn) return {call=function(_,...) return fn(...) end} end
local no = object(function(n) if n=="get_AcceptedQuestID" then return accepted end return false end)
local hunter=object(function() return camp end)
local player=object(function() return hunter end)
local manager=object(function() return player end)
sdk = {
    to_managed_object=function(x) return x end,
    get_managed_singleton=function(n) return n=="app.PlayerManager" and manager or no end,
    hook=function(method,pre) hooks[method]=pre end,
    find_type_definition=function(t) return {
        get_field=function(_,n) return {get_data=function() return enums[n] end} end,
        get_method=function(_,n)
            if n:find("getItemNum",1,true) then return object(function(_,id,loc) return stocks[id][loc+1] end) end
            if n=="MaxCount(app.ItemDef.ID)" then return object(function(_,id) return needs[id] end) end
            if n=="isEnableNetwork()" then return no end
            if n=="fillPouchItems()" then return object(function()
                native_calls=native_calls+1
                if mode=="normal" then fill() elseif mode=="one_side" then stocks[2][1]=10 end
            end) end
            if n=="fillShellPouchItems()" then return object(function() ammo_calls=ammo_calls+1 end) end
            return n
        end
    } end
}
local gui=object(function() return 0 end)
local function step(s,t,menu)
    now=t
    if menu and hooks["guiVisibleUpdate()"] then hooks["guiVisibleUpdate()"]({nil,gui}) end
    return s.step("session")
end

local s=reset("normal")
assert(step(s,0)=="waiting")
assert(step(s,0.5)=="waiting" and native_calls==1 and ammo_calls==1)
assert(step(s,0.6)=="waiting")
local phase,report=step(s,0.9)
assert(phase=="done" and report.moved.mega_potion==7)
assert(report.before.mega_potion.box==145 and report.after.mega_potion.box==138)
assert(report.items.might_seed=="absent_from_pouch" and report.items.max_potion=="box_empty")
assert(step(s,1)=="done" and native_calls==1)

s=reset("no_op")
step(s,0,true);step(s,0.5,true)
local _,_,tab=step(s,1.8,true)
assert(tab.action=="restock")
local _,_,premature=step(s,1.85,true)
assert(premature==nil)
hooks["openDialogueReplenish()"]()
local _,_,confirm=step(s,2.2,true)
assert(confirm.action=="confirm")
fill()
assert(step(s,2.4,true)=="waiting")
assert(step(s,2.65,true)=="done")

s=reset("normal")
stocks[169]={4,10}
step(s,0);step(s,0.5,true)
step(s,0.8,true)
local partial,options,intent=step(s,3.2,true)
assert(partial=="partial" and options.result=="partial" and options.moved.mega_potion==7)
assert(options.items.mega_demondrug=="unchanged" and intent==nil and native_calls==1)

s=reset("normal")
stocks[5],stocks[177],stocks[11]={0,995},{1,1927},{1,1727}
step(s,0);step(s,0.5)
stocks[177],stocks[11]={2,1926},{3,1725}
step(s,.65)
local support_phase,support=step(s,.95)
assert(support_phase=="done" and support.moved.dust_of_life==1 and support.moved.lifepowder==2)
assert(support.items.ancient_potion=="absent_from_pouch" and support.empty_items.ancient_potion==nil)

s=reset("one_side")
step(s,0);step(s,0.5)
step(s,0.8)
local mismatch,what,key=step(s,3.1,true)
assert(mismatch=="blocked" and what.items.mega_potion=="quantity_mismatch" and key==nil)

s=reset("no_op")
stocks[2]={10,145}
step(s,0);step(s,0.5)
step(s,0.8)
assert(step(s,3.1)=="skipped")

s=reset("normal")
accepted=450
step(s,0);assert(step(s,1.1)=="skipped" and native_calls==0)

-- A registered ammo stack is included in the same conservation check.
s=reset("normal")
needs[201], stocks[201] = 60,{50,5}
local function bag(id)
    return {get_size=function() return 1 end, get_element=function()
        return object(function(method)
            if method=="get_ItemId" then return id end
            if method=="get_Num" then return stocks[id][1] end
        end)
    end}
end
local get_singleton=sdk.get_managed_singleton
sdk.get_managed_singleton=function(n)
    if n=="app.SaveDataManager" then
        local data=object(function(m) return bag(m=="get_PouchShell" and 201 or 2) end)
        return object(function() return object(function() return data end) end)
    end
    return get_singleton(n)
end
step(s,0);step(s,0.5)
stocks[201]={55,0}
step(s,0.65)
local finished,verified=step(s,0.95)
assert(finished=="done" and verified.result=="verified" and verified.scope.ammo==1)
assert(verified.moved.item_201==5 and verified.items.item_201=="refilled_to_box_limit")
sdk.get_managed_singleton=get_singleton

-- Recreating missing stacks uses a normal empty slot and a separate, bounded
-- native transaction per item. No other absent item (including drugs) is added.
local get_type=sdk.find_type_definition
local room,expect_noop
local single_calls={}
ValueType={new=function(type_definition) return {type_definition=type_definition} end}
enums.NORMAL=0
sdk.find_type_definition=function(t)
    local base=get_type(t)
    if t~="app.ItemUtil" then return base end
    local getter=base.get_method
    base.get_method=function(self,n)
        if n=="getFillMaxNum(app.ItemDef.ID)" or n=="getItemCapacity(app.ItemDef.ID, app.ItemUtil.STOCK_TYPE)" then
            return object(function(_,id) return needs[id] end)
        elseif n=="fillPouchItem(app.ItemDef.ID, System.Nullable`1<System.Int16>)" then
            return object(function(_,id,amount)
                assert(amount.type_definition and amount._HasValue==true)
                local qty=amount._Value
                assert(id==4 or id==125 or id==175 or id==196 or id==14 or id==5 or id==177 or id==11 or id==1 or id==2)
                assert(stocks[id][1]==0 and qty<=needs[id] and qty<=stocks[id][2])
                single_calls[#single_calls+1]=id
                if not expect_noop then stocks[id][1],stocks[id][2]=qty,stocks[id][2]-qty end
            end)
        end
        return getter(self,n)
    end
    return base
end
sdk.get_managed_singleton=function(n)
    if n~="app.SaveDataManager" then return get_singleton(n) end
    local slots={get_size=function() return 1 end,
                 get_element=function() return object(function(m) return 0 end) end}
    local data=object(function(method)
        if method:find("getEmptyIndex",1,true) then return room and 0 or -1 end
        return slots
    end)
    data.get_type_definition=function()
        return {get_full_name=function() return "app.savedata.cItemParam" end,
            get_method=function(_,n)
                if n=="getEmptyIndex(app.ItemUtil.STOCK_TYPE, app.ItemUtil.POUCH_TYPE)" then
                    return object(function(_,where,kind) assert(where==0 and kind==0); return room and 0 or -1 end)
                end
            end}
    end
    return object(function() return object(function() return data end) end)
end
s=reset("normal")
room,expect_noop=true,false
stocks[4],stocks[125],stocks[175],stocks[169]={0,1},{0,33},{0,2},{0,500}
local tp,tr
for i=0,45 do tp,tr=step(s,i*.12) end
assert(tp=="done" and #single_calls==3 and tr.empty_items.max_potion.requested==1)
assert(tr.empty_items.might_seed.after.pouch==10 and tr.empty_items.might_seed.after.box==23)
assert(tr.empty_items.demon_powder.result=="verified_transfer" and tr.moved.demon_powder==2)
assert(stocks[169][1]==0 and native_calls==1)
room=false;single_calls={};s=reset("normal")
for i=0,12 do tp,tr=step(s,i*.12) end
assert(tp=="done" and tr.empty_items.might_seed.result=="no_free_slot" and #single_calls==0)
room=true;expect_noop=true;s=reset("normal")
for i=0,40 do tp,tr=step(s,i*.12) end
assert(tp=="done" and tr.empty_items.might_seed.result=="no_transfer" and #single_calls==1)
assert(tr.moved.might_seed==nil and tr.moved.mega_potion==7)
room=true;expect_noop=false;single_calls={};s=reset("normal")
stocks[196],stocks[14],stocks[125]={0,1},{0,10},{10,30}
for i=0,40 do tp,tr=step(s,i*.12) end
assert(tr.barrel_supply=="mega_carried" and tr.moved.mega_barrel_bomb==1 and not tr.moved.large_barrel_bomb)
assert(tr.empty_items.large_barrel_bomb.result=="mega_preferred" and #single_calls==1)
single_calls={};s=reset("normal");stocks[196],stocks[14],stocks[125]={0,0},{0,4},{10,30}
for i=0,40 do tp,tr=step(s,i*.12) end
assert(tr.barrel_supply=="large_carried" and tr.moved.large_barrel_bomb==2 and #single_calls==1)
single_calls={};s=reset("normal")
stocks[5],stocks[177],stocks[11],stocks[125]={0,3},{0,3},{0,2},{10,30}
for i=0,40 do now=i*.12;tp,tr=s.step("king","600100") end
assert(tp=="done" and #single_calls==3 and tr.moved.ancient_potion==1)
assert(tr.moved.dust_of_life==2 and tr.moved.lifepowder==2 and stocks[11][2]==0)
single_calls={};s=reset("no_op")
stocks[2],stocks[125]={0,9978},{10,30}
for i=0,40 do now=i*.12;tp,tr=s.step("king","600100") end
assert(tp=="done" and #single_calls==1 and tr.moved.mega_potion==10)
assert(stocks[2][1]==10 and stocks[2][2]==9968)
sdk.get_managed_singleton=get_singleton
sdk.find_type_definition=get_type
local observation={player_ready=true, playing=false, accepted_quest_id=-1, result=false, ending=false}
local supply_steps,last_selector=0,nil
package.loaded["orange.supply"]={step=function(_,selector)
    last_selector=selector
    supply_steps=supply_steps+1
    return "done",{detail="verified",moved={mega_potion=7}}
end}
package.loaded["orange.quest"]={offline=function() return true end,
    prepare=function() error("restock-only entered quest preparation") end}
package.loaded["orange.items"]={}
package.loaded["orange.sensors"]={sample=function(combat)
    assert(combat==false); return observation
end}
package.loaded["orange.combat"]={new=function() return {} end}
package.loaded["orange.hits"]={}
package.loaded["orange.loot"]={new=function() return {} end}
local runtime=require("orange.runtime")
assert(runtime.supports_restock==true)
assert(runtime.tick(0,true,{session="a",operation="restock"}).phase=="complete")
observation.accepted_quest_id=450
assert(runtime.tick(1,true,{session="b",operation="restock"}).phase=="blocked")
observation.accepted_quest_id=-1
observation.result=true
assert(runtime.tick(2,true,{session="c",operation="restock"}).phase=="blocked")
assert(supply_steps==1)
observation.result=false
assert(runtime.tick(3,true,{session="d",operation="restock",quest="600100"}).phase=="complete")
assert(supply_steps==2 and last_selector=="600100")
print("Restock: native conservation, zero slots, shortages, exact menu confirmation and unsafe-state guards passed")
