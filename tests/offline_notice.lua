local Notice=require("orange.offline_notice")
local function mock(t)
    t.call=function(x,key,index)
        if key=="get_Item" then assert(index==0) end
        return x[key]
    end
    return t
end
local close="a1b5007e-66b6-4c36-b8be-9434dae0386a"
local one="719E285A-2525-46E3-8E7B-6ECD482AE910"
local two="c0f5de35-2957-4812-959b-65359cc18257"
local text=mock({get_MsgID=mock({ToString=one})})
local button=mock({get_MsgID=close})
local choices=mock({get_Count=1,get_Item=button})
local current=mock({get_TextInfo=text,get_ChoisesTextInfo=choices,
    get_DefaultIndex=0,get_SelectedIndex=0,get_NotifyWindowId=461})
local module=mock({isReadyDialog=true,get__CurInfoApp=current})
local gui=mock({getNotifyWindowModule=module})
local obs={playing=true,quest_id=450,player_ready=true,health=46}
local state={}
local function run(t)
    local block,i=Notice.step(state,gui,obs,t)
    return block and (i and i.action or "wait") or "ignore"
end
assert(run(0)=="wait" and run(.31)=="confirm" and run(.6)=="wait" and run(2)=="wait")
text.get_MsgID=two
assert(run(2.05)=="wait" and run(2.33)=="confirm")
for _,test in ipairs({{text,"get_MsgID","unknown"},{button,"get_MsgID","yes"},
    {choices,"get_Count",2},{choices,"get_Count",0},{current,"get_SelectedIndex",1},
    {current,"get_DefaultIndex",1},{module,"isReadyDialog",false},{obs,"health",0},
    {obs,"quest_id",123},{obs,"playing",false},{obs,"loading",true},{obs,"result",true}}) do
    local obj,k,invalid=table.unpack(test)
    local v=obj[k]
    state={}
    assert(run(0)=="wait")
    obj[k]=invalid
    assert(run(.36)=="ignore" and not obs.offline_notice)
    obj[k]=v
end
print("Notifications: exact network text and single Close, stable default, one edge per dialog passed")
