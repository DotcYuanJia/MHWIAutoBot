local AI=require("orange.rey_sensor")
local Read=require("orange.rey_read")
local function object(name,fields)
    local x=fields or {}
    function x:get_field(k) return self[k] end
    function x:call(k,n)
        if k=="getEnchantLevel" then return ({[0]=0,[1]=1,[2]=2})[n] end
        return self[k]
    end
    function x:get_type_definition()return {get_full_name=function()return name end} end
    return x
end
local o={quest_id=450,target_profile="rey_dau",target_found=true,target_unique_index=17,target_object_address="ptr",
    target_id=23,target_legendary=2,weapon_type=0,target_hp=1000,health_ratio=1,mounted=false,
    distance=19,player_position={x=0,z=0},target_position={x=12,z=0,y=15},enemy_state={angry=false},
    action_name="app.Em0156_00Action.cRoar",enemy_intent={current_index=10,current_category=0}}
local ext=object("app.cEm0156_00Extend",{getRailgunChargeLevel=2,_CurrentSparkType=3})
local enemy=object("app.EnemyCharacter",{get_Extend=object("",{get_Base=ext})})
local w=object("",{get_CurrentTableIndex=1,get_CurrentRowIndex=3,get_CurrentRuntimeBTableIndex=0})
local update=object("app.cEmAIUpdateBTable",{_MainBTableManager=object("",{_OperatorWork=w})})
local em=object("app.cEnemyContext",{get_IsTired=false,get_AIStateManager=object("",{_AIUpdate=update}),
    get_ActionArgument=object("",{get_ID=object("",{get_Category=0,get_Index=10}),get_BranchedParamIndex=6})})
AI.read(enemy,em,o,0)
assert(o.rey_ai.rail==2 and o.rey_ai.left==0 and o.rey_ai.right==1 and o.rey_ai.tail==2)
assert(o.rey_ai.argument=="current" and o.rey_ai.branch==6 and o.rey_ai.main.row==3 and o.rey_ai.tired==false)
ext.getRailgunChargeLevel=0
AI.read(enemy,em,o,.03)
assert(o.rey_ai.rail==2)
o.target_object_address="ptr2"
AI.read(enemy,em,o,.04)
assert(o.rey_ai.rail==0)
o.target_id=22
AI.read(enemy,em,o,.05)
assert(not o.rey_ai)
o.target_id=23
local c={}
local function sample(t,move,bank,id,f)
    o.action_name="app.Em0156_00Action."..move
    o.motion_id,o.motion_bank_id,o.action_frame=id,bank,f
    Read.observe(c,o,t,move)
    return o.rey_forecast
end
sample(1,"cRoar",4,1,273)
local p=sample(1.25,"cHookRightWing",2,226,33)
assert(p.reliable and p.first=="hook" and p.prev=="roar")
local alternate=sample(1.6,"cHookLeftWing",2,225,37)
assert(o.rey_readback.correct and alternate.prev=="hook" and not alternate.reliable)
local q=sample(2,"cRailgunMiddle",50,247,113)
assert(q.first=="burst" and q.horizontal==12) -- vertical distance is irrelevant
o.target_position.x=19
assert(sample(2.2,"cRailgunMiddle",50,247,151).first=="burst") -- don't resample or leak future features
assert(not sample(2.4,"cRailgunMiddle",50,246,3) and o.rey_tempo.repeat_shot)
assert(sample(2.7,"cRailgunMiddle",50,246,110).prev=="middle")
o.enemy_intent={change_requested=true,next_name="app.Em0156_00Action.cDamageMax",sample_at=2.73}
assert(sample(2.75,"cRailgunMiddle",50,246,115).first=="cDamageMax")
assert(not sample(2.9,"cRailgunMiddle",50,246,124)) -- stale request
o.enemy_intent=nil
o.target_object_address="other"
assert(not sample(2.95,"cDamageMax",3,6,6) and not o.rey_readback)
sample(3,"cBladeSlam",2,301,2)
o.enemy_state.angry=true
sample(3.1,"cBladeSlam",2,301,9)
assert(math.abs(o.rey_tempo.rate-70)<.001)
o.mounted=true
sample(3.2,"cBladeSlam",2,301,16)
assert(not c.reading and not o.rey_forecast and not o.rey_tempo)
o.mounted=false
o.enemy_intent={current_index=138,current_category=0,sample_at=4}
o.rey_ai={at=4,state=2,interrupt=-1,table_id=1,main={runtime=342003122,index=39,row=3},
    arg_category=0,arg_index=138,branch=4,move="app.Em0156_00Action.cToBladeGlideFromGroundToGroundAttack"}
local function cursor()
    sample(4.05,"cToBladeGlideFromGroundToGroundAttack",2,154,20)
    return o.rey_selection
end
assert(cursor().next=="pass")
o.rey_ai.branch=5
assert(not cursor())
o.rey_ai.main.row=6
assert(cursor().next=="beam")
o.rey_ai.next_interrupt=2
assert(not cursor())
o.rey_ai.next_interrupt=-1
o.enemy_intent.next_name="app.Em0156_00Action.cDamageMax"
assert(not cursor())
o.enemy_intent.next_name=nil
o.rey_ai.main.runtime=938255127
assert(not cursor())
-- A field-backed property may be false, or its object may disappear.
local slot=require("orange.em_slot").read
local ctx=object("test.RealContext",{Alive=false,Target=enemy})
assert(slot(ctx,"Alive")==false and slot(ctx,"Target")==enemy)
ctx.Target=nil
assert(slot(ctx,"Target")==nil)
print("AI: owner-scoped read-only sample, landmarks, repeat entry, rage timing, request precedence")
