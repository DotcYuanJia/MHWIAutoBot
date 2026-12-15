local Attention=require("orange.rey_target")
-- Read one selected Rey Dau only. The cursor describes the interpreter,
-- not a guaranteed future action. Do not retain any engine objects.
local M={}
local slot=require("orange.em_slot").read
local cache
local function method(x,k,...)
    if x then
        local ok,v=pcall(x.call,x,k,...)
        if ok then return v end
    end
end
local function member(x,k)
    if x then
        local ok,v=pcall(x.get_field,x,k)
        if ok then return v end
    end
end
local function number(x)
    if type(x)=="number" and x==x and math.abs(x)<2^53 then return x end
end
local function flag(x)
    if type(x)=="boolean" then return x end
end
local function typename(x)
    if x then
        local ok,v=pcall(function()return x:get_type_definition():get_full_name()end)
        if ok and type(v)=="string" then return v end
    end
end
local function id(x)
    local c,i=number(method(x,"get_Category") or member(x,"_Category")),
              number(method(x,"get_Index") or member(x,"_Index"))
    if c and i and c>=0 and i>=0 then return c,i end
end
local function cursor(manager)
    local w=member(manager,"_OperatorWork")
    if not w then return end
    local index=number(method(w,"get_CurrentTableIndex"))
    local row=number(method(w,"get_CurrentRowIndex"))
    local runtime=number(method(w,"get_CurrentRuntimeBTableIndex"))
    if not (index and row and runtime) then return end
    local v={runtime=runtime,index=index,row=row,prev_index=number(method(w,"get_PrevTableIndex")),
        prev_row=number(method(w,"get_PrevRowIndex"))}
    local pos=method(w,"get_PrevCommandPosition")
    v.prev_runtime=number(member(pos,"RuntimeID"))
    v.command=number(member(pos,"CommandNum"))
    v.argument=number(member(pos,"CommmandArgNum")) -- spelling in the TDB
    if typename(w)=="app.btable.cEnemyBTableOperatorWork" then
        local active=method(w,"get_CurrentExecuteActionTbl")
        v.parent=number(member(active,"_BTableIndex"))
        v.action_table=number(member(active,"_TableIndex"))
        v.prev_hash=number(method(w,"get_PrevTableHash"))
    end
    local key=method(member(manager,"_EmCommandWork"),"get_TargetKey")
    if method(key,"get_Valid")==true then v.category=number(member(key,"Category")) end
    return v
end
local function inspect(enemy,em,o,t)
    local ai,ai_source=slot(em,"AIStateManager")
    local b=slot(em,"BTable")
    local a=slot(em,"ActionArgument")
    local combat=slot(em,"Combat")
    local k,n=id(slot(a,"ID"))
    local sk,sn=id(slot(a,"SubID"))
    local q=o.enemy_intent
    local state={at=t,move=o.action_name,tired=flag(method(em,"get_IsTired")),
        state=number(method(ai,"get_CurrentAIStateID")),next_state=number(method(ai,"get_NextAIStateID")),
        interrupt=number(method(ai,"get_CurrentAIInterruptID")),next_interrupt=number(method(ai,"get_NextAIInterruptID")),
        table_id=number(method(b,"get_CurrentBTableID")),masked=flag(method(b,"get_IsBtableRequestActionMask")),
        update=flag(method(b,"get_IsReuqestUpdateBTable")),arg_category=k,arg_index=n,
        sub_category=sk,sub_index=sn,branch=number(slot(a,"BranchedParamIndex")),
        requested=flag(slot(a,"IsRequestActionInAction")),context=typename(em),ai_source=ai_source,
        ai_class=typename(ai),argument_class=typename(a),attack_stay=flag(method(combat,"get_IsAnyAttackStay")),
        stay_timing=number(method(combat,"get_AttackStayTranitionTiming"))}
    if k and q then
        state.argument=(k==q.current_category and n==q.current_index) and "current" or
            (k==q.next_category and n==q.next_index) and "queued" or "unmatched"
    end
    local update=member(ai,"_AIUpdate")
    state.update_type=typename(update)
    if state.update_type=="app.cEmAIUpdateBTable" then
        state.main=cursor(member(update,"_MainBTableManager"))
        state.jump=cursor(member(update,"_JumpBTableManager"))
        state.request_table=number(slot(member(update,"_RequestMainBTable"),"ID"))
        state.request_jump=number(slot(member(update,"_RequestJumpBTable"),"ID"))
    end
    local ext=method(method(enemy,"get_Extend"),"get_Base")
    state.extension=typename(ext)
    if state.extension=="app.cEm0156_00Extend" then
        state.rail=number(method(ext,"getRailgunChargeLevel"))
        state.can_max=flag(method(ext,"get_IsCanTransMaxRailgunCharge"))
        state.left=number(method(ext,"getEnchantLevel",0))
        state.right=number(method(ext,"getEnchantLevel",1))
        state.tail=number(method(ext,"getEnchantLevel",2))
        state.spark=number(member(ext,"_CurrentSparkType"))
        state.inhibit=flag(member(ext,"_IsRailgunChargeInhibition"))
        state.accept=flag(member(ext,"_IsLightningAccept"))
    end
    return state
end
function M.reset() cache=nil end
function M.read(enemy,em,o,t)
    o.rey_ai=nil
    if not enemy or not em or not Attention.assigned(o) or o.target_id~=23 or o.target_legendary~=2
        or o.target_profile~="rey_dau" or not o.target_found or not o.target_object_address
        or (o.target_unique_index or -1)<0 or not o.action_name or (o.distance or 99)>42
        or (o.target_hp or 0)<=0 or o.ending or o.result or o.failed or o.success then M.reset();return end
    local w=cache
    if not w or w.uid~=o.target_unique_index or w.owner~=o.target_object_address or t<w.at or t-w.at>.45 then
        w={uid=o.target_unique_index,owner=o.target_object_address,at=t-1}
        cache=w
    end
    if t-w.at>=(w.action~=o.action_name and .04 or .135) then
        local ok,snapshot=pcall(inspect,enemy,em,o,t)
        w.snapshot,w.at,w.action=ok and snapshot or {at=t,unavailable=true},t,o.action_name
    end
    if o.action_name==w.action then o.rey_ai=w.snapshot end
end
return M
