local ReyTarget=require("orange.rey_target")
-- Only these localized, single-choice dismissal notices are in scope.
-- Network/net.msg.23: Net_Common_007 and Net_Common_008_1.
-- Reference/refbutton.msg.23: RefButton_0004 (Close).
local N={}
local messages={
    ["719e285a-2525-46e3-8e7b-6ecd482ae910"]="disconnected",
    ["c0f5de35-2957-4812-959b-65359cc18257"]="offline",
}
local close="a1b5007e-66b6-4c36-b8be-9434dae0386a"
local function read(obj,key,...)
    if type(obj)~="table" and type(obj)~="userdata" then return nil end
    local ok,v=pcall(function(...)return obj:call(key,...) end,...)
    if ok then return v end
    return nil
end
local function guid(message)
    local v=read(message,"get_MsgID")
    if not v then return end
    local text=type(v)=="string" and v or read(v,"ToString()") or read(v,"ToString") or tostring(v)
    if type(text)=="string" then return text:lower():match("^%{?([a-f0-9%-]+)%}?$") end
end
local function current(gui)
    local module=read(gui,"getNotifyWindowModule")
    local w=read(module,"get__CurInfoApp")
    if not w or read(module,"isReadyDialog")~=true then return end
    local text=guid(read(w,"get_TextInfo"))
    if not messages[text] then return end
    local buttons=read(w,"get_ChoisesTextInfo")
    if read(buttons,"get_Count")~=1 or guid(read(buttons,"get_Item",0))~=close
        or read(w,"get_DefaultIndex")~=0 or read(w,"get_SelectedIndex")~=0 then return end
    return messages[text],read(w,"get_NotifyWindowId")
end

function N.step(s,gui,o,now)
    o.offline_notice=nil
    if not ReyTarget.mission(o) or not o.playing or o.loading or o.ending or o.result
        or not o.player_ready or o.health==nil or o.health<=0 then
        s.name,s.after=nil,nil
        return
    end
    if s.after and now<s.after and not s.name then return end
    local ok,name,id=pcall(current,gui)
    if not ok then s.after,s.name=now+.30,nil;return end
    if not name then s.after,s.name=now+.30,nil;return end
    if s.name~=name or s.id~=id or now<s.at then
        s.name,s.id,s.at,s.sent=name,id,now,nil
    end
    o.offline_notice={kind=name,id=id,elapsed=now-s.at,sent=s.sent}
    if not s.sent and now-s.at>=.25 then
        s.sent=now
        o.offline_notice.sent=now
        return true,{action="confirm",duration=.085}
    end
    return true
end
return N
