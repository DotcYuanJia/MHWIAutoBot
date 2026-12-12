-- Generated .NET properties can be field accessors, including public
-- fields without an underscore. Resolve spelling once per runtime type.
-- Only cache strings. A legitimate null value is never a previous sample.
local S={}
local routes={}
local function get(o,k)
    if not o then return end
    local ok,v=pcall(function()return o:get_field(k)end)
    if ok then return v end
end
local function call(o,k)
    local ok,v=pcall(function()return o:call("get_"..k)end)
    if ok then return v end
end
function S.read(o,name)
    if not o then return nil end
    local ok,typ=pcall(function()return o:get_type_definition()end)
    if not ok or not typ then return call(o,name) end
    local which,t=pcall(function()return typ:get_full_name()end)
    if not which or type(t)~="string" then return call(o,name) end
    local k=t.."."..name
    local slot=routes[k]
    if slot==false then return call(o,name),"getter" end
    if slot then return get(o,slot),slot end
    for _,candidate in ipairs({name,"_"..name,"<"..name..">k__BackingField"}) do
        local known,field=pcall(function()return typ:get_field(candidate)end)
        if known and field then
            routes[k]=candidate
            return get(o,candidate),candidate
        end
        local v=get(o,candidate)
        if v~=nil then routes[k]=candidate;return v,candidate end
    end
    routes[k]=false
    return call(o,name),"getter"
end
return S
