-- No game access. Model the live saved pallet, not an item-bar index.
local R=require("orange.radial")
local Items=require("orange.items")
local function cells(ids)
    local list={}
    for n=1,12 do
        local id=ids[n]
        list[n]=type(id)=="table" and id or {kind=id and 0 or -1,value=id or 0}
    end
    return list
end
local function sample()
    local c={config={input_backend="gamepad"}}
    local o={target_unique_index=22,target_object_address="instance",playing=true,target_found=true,
        health_ratio=.33,inventory={max_potion=2,mega_potion=10},weapon_type=0,drawn=false,mounted=false}
    local v={current=1,pages={},decision=0,origin=1,layout=0,swap=0,id=4,health=105}
    v.pages[2]=cells({20,{kind=2,value=106},{kind=2,value=12},{kind=2,value=105}})
    v.pages[5]=cells({2,14,196,11,177,4,20,5})
    return c,o,v
end

do
    local c,o,v=sample()
    local function order(now)
        return R.order(c,o,now,"max_potion",{action="strafe",move_yaw=40,sprint=true},function() return v end)
    end
    assert(R.select(v,"max_potion",false).arrow=="right")
    local i,stage=order(1)
    assert(not i and stage=="fallback" and not c.radial_queue)
    v.current=4
    i=order(1.28)
    assert(i.action=="radial_use" and i.move_yaw==40 and i.sprint and i.slot==5 and i.size==8)
    assert(i.confirm=="release" and not c.radial_queue and not i.auto)
    v.decision=1
    assert(order(1.6).confirm=="click")
    v.decision=2
    assert(not order(2))
    v.decision,v.current,v.origin=0,1,0
    local change=order(3)
    assert(not change and not c.radial_queue)
    v.current=2
    o.mounted=true
    assert(select(2,order(3.41))=="fallback" and not c.radial_queue)
    o.mounted=false
    assert(select(2,order(3.5))=="fallback" and not c.radial_queue)
    c.radial_queue={at=3.5,name="max_potion",uid=22,owner="instance",mounted=false}
    o.target_object_address="replacement"
    assert(select(2,order(3.74))=="cancel" and not c.radial_queue)
end

do
    local c,o,v=sample()
    v.pages[5]=nil
    local function read() return v end
    local i=R.order(c,o,1,"max_potion",nil,read)
    assert(i.auto and i.slot==3 and i.size==4 and o.radial.kind==2 and o.radial.value==105)
    assert(not R.order(c,o,1,"max_potion",{action="strafe",sprint=true},read))
    v.health=106
    assert(not R.order(c,o,1,"max_potion",nil,read))
    v.pages[2]=cells({20,4,nil,12})
    assert(not R.order(c,o,1,"max_potion",nil,read))
    v.pages[2]=cells({20,4})
    v.swap=1
    assert(not R.order(c,o,1,"max_potion",nil,read))
    v.swap=0
    o.hunter_action_name="app.Wp00Action.cWpDodgeOff"
    o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=20,4,29
    assert(not R.order(c,o,1,"max_potion",nil,read))
    o.hunter_action_frame=40
    assert(R.order(c,o,1,"max_potion",nil,read).slot==1)
    o.storm={lead=.29}
    assert(select(2,R.order(c,o,1,"max_potion",nil,read))=="cancel")
end

do
    local c,o,v=sample()
    local function order(now)
        return R.order(c,o,now,"max_potion",nil,function()return v end)
    end
    assert(order(2).auto and not c.radial_queue)
    c.radial_queue={at=2,name="max_potion",uid=22,owner="instance",mounted=false,
        page=4,kind=0,value=4,size=8,slot=5,confirm="release"}
    v.current=4
    v.pages[5]=cells({20,4})
    assert(select(2,order(2.5))=="fallback" and not c.radial_queue)
    v.current,v.layout=1,2
    v.pages[2]=nil
    assert(not order(3))
    v.layout=0
    assert(select(2,order(3.1))=="fallback")
    R.clear(c)
    assert(not c.radial_queue)
end

-- Bind actual field names and read options via the existing OptionUtil API.
do
    local c,o,v=sample()
    local function box(map) return {get_field=function(_,name)return map[name]end} end
    local function arr(values,n)
        return {get_size=function()return n end,get_element=function(_,i)return values[i+1]end}
    end
    local pages={}
    for page,slots in pairs(v.pages) do
        local values={}
        for i,a in ipairs(slots) do values[i]=box({Type=a.kind,Value=a.value}) end
        pages[page]=box({_Items=arr(values,12)})
    end
    local saved={_ShortcutData=arr(pages,8),CurrentIndex=1}
    local data=box({_ShortcutPallet=box(saved)})
    local save={call=function(_,k)assert(k=="get_Item");return data end}
    local opts={CONTROL_CUSTOM_SC_TYPE=0,CONTROL_CUSTOM_SC_DECISION=1,DKEY_AND_BUTTON_OP=0,REPLACEMENT_L1_R1=0}
    sdk={
        get_managed_singleton=function(k)
            assert(k=="app.SaveDataManager")
            return {call=function(_,m)assert(m=="getCurrentUserSaveData");return save end}
        end,
        find_type_definition=function(k)return {
            get_field=function(_,name)return {get_data=function()return name=="MENU_0103" and 105 or name end} end,
            get_method=function(_,m)
                assert(k=="app.OptionUtil" and m=="getOptionValue(app.Option.ID)")
                return {call=function(_,_,id)return opts[id]end}
            end}end}
    Items.id=function(name)assert(name=="whetstone");return 20 end
    o.health_ratio,o.mounted,o.mount_navigating=.91,true,true
    local i=R.order(c,o,1,"whetstone")
    assert(i and i.slot==0 and i.size==4 and i.confirm=="click" and not i.arrow)
    -- An out-of-range aggregate field is never a physical page number.
    saved.CurrentIndex=1024
    assert(select(2,R.order(c,o,1.1,"whetstone"))=="fallback")
    local original=sdk.find_type_definition
    sdk.find_type_definition=function(name)
        if name=="app.ItemDef.PALLET_TYPE" then
            return {get_field=function(_,k)assert(k=="PAD");return {get_data=function()return 1 end}end}
        elseif name=="app.savedata.cShortcutPalletParam" then
            return {get_method=function(_,k)
                if k=="getCurrentIndex(app.ItemDef.PALLET_TYPE)" then
                    return {call=function(_,p,kind)assert(kind==1 and p:get_field("CurrentIndex")==1024);return 1 end}
                end
            end}
        end
        return original(name)
    end
    assert(R.order(c,o,1.2,"whetstone").page==1)
    o.mount_navigating=false
    assert(not R.order(c,o,1.5,"whetstone"))
end
print("Live pallet IDs, page readback, option gates, stale switches and steering passed")
