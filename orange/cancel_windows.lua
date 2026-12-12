-- These named WP tracks were observed opening and closing in the training
-- arena. Pre-cancel is an input-buffer flag, not a promise of execution.
local C = {}
local named = {dodge="CancelIndex_Dodge", guard="CancelIndex_Guard",sheathe="CancelIndex_WpOff"}
local cache = {}

function C.record(name)
    if cache[name] ~= nil then return cache[name] or nil end
    local member = named[name]
    if not member then return end
    local ok, value = pcall(function()
        local t = sdk.find_type_definition("app.motion_track.WpCancelBase")
        local f = t:get_field(member)
        local record = f and f:get_data(nil)
        if not record then
            local m = t:get_method("get_" .. member)
            record = m and m:call(nil)
        end
        if record and record:call("get_Valid") then return record end
    end)
    cache[name] = ok and value or false
    return cache[name] or nil
end

function C.pre(hunter, name)
    local record = C.record(name)
    if not record then return end
    local ok, v = pcall(hunter.call, hunter, "checkPreCancelMotion(app.ACTION_CANCEL_INDEX)", record)
    if ok and type(v) == "boolean" then return v end
end

return C
