-- The worker sends a short lease. Loading or reloading scripts never starts a hunt.
local folder = "OrangeAutoBot/"
local loaded, implementation = pcall(require, "orange.runtime")
local training = require("orange.training_sensor")
local items = require("orange.items")
local sensors = require("orange.sensors")
local quest = require("orange.quest")
local capture, capture_session, capture_seq
local supply_at, supply_sample = 0, nil
local last_quick_token, quick_receipt
local training_items = {demon_powder=true, max_potion=true, mega_potion=true}
local function read_training_pouch()
    local sample = sensors.sample(false)
    return {inventory=items.available(), buffs=sample.buffs, hp=sample.health, max_hp=sample.max_health}
end

local function request_training_item(frame, cmd, now)
    local name, nonce = cmd.measure_item, cmd.quick_request
    if not training_items[name] or type(nonce)~="string" or not nonce:match("^%x+$") then return end
    local token = cmd.session.."/"..nonce
    if token ~= last_quick_token then
        last_quick_token = token
        local bag = read_training_pouch()
        quick_receipt = {request=nonce, name=name, at=now, tick=capture_seq+1, requested=false,
            before=bag, action=frame.base_action, position=frame.player_position}
        local h, max = bag.hp, bag.max_hp
        if frame.weapon_type~=0 or frame.drawn~=false or not (frame.base_action or ""):match("%.cDash$") then
            quick_receipt.detail="No confirmed sheathed sprint"
        elseif not quest.offline() then quick_receipt.detail="Offline training required"
        elseif (bag.inventory[name] or 0)<=0 then quick_receipt.detail="Item unavailable"
        elseif name=="demon_powder" and (not bag.buffs or bag.buffs.powder~=0) then
            quick_receipt.detail="Powder active or timer unreadable"
        elseif name~="demon_powder" and not (h and max and h>0 and h<max) then
            quick_receipt.detail="No confirmed missing HP"
        elseif not items.quick_use then quick_receipt.detail="Quick-use API unavailable"
        else
            local ok,sent,detail,evidence = pcall(items.quick_use,name)
            quick_receipt.requested = ok and sent==true
            quick_receipt.detail = tostring(ok and detail or sent)
            quick_receipt.evidence = ok and evidence or nil
        end
    end
    frame.quick_use = quick_receipt
end
local function close_capture()
    if capture then capture:close(); capture = nil end
    capture_session = nil
end
re.on_script_reset(close_capture)
local runtime = loaded and implementation or nil
local next_poll, next_tick, next_status = 0, 0, 0
local command = {}
local status = {phase = loaded and "idle" or "load_error", detail = loaded and "Ready" or tostring(implementation)}
local boot = tostring(os.time()) .. "-" .. tostring(math.floor(os.clock() * 1000))
local sequence = 0

re.on_application_entry("UpdateBehavior", function()
    local now = os.clock()
    if now >= next_poll then
        next_poll = now + 0.15
        local ok, input = pcall(json.load_file, folder .. "command.json")
        command = ok and type(input) == "table" and input or {}
    end
    local enabled = command.boot == boot and command.enabled == true
        and type(command.until_time) == "number" and command.until_time >= os.time()
        and not reframework:is_drawing_ui()
    if command.mode == "training" then
        if enabled and type(command.session) == "string" and command.session:match("^%x+$") then
            if capture_session ~= command.session then
                close_capture()
                capture = assert(io.open(folder .. "training-" .. command.session .. ".jsonl", "a"))
                capture_session, capture_seq = command.session, 0
            end
            local ok, frame = pcall(training.sample, command.cancel_target)
            if not ok then frame = {error=tostring(frame)} end
            if frame.in_training and training_items[command.measure_item] then
                if command.measure_style~="quick" then
                    local readable, selected, wanted, usable = pcall(items.cursor, command.measure_item)
                    frame.selected, frame.wanted, frame.usable = readable and selected, wanted, usable
                    if not readable then frame.cursor_error = tostring(selected) end
                end
                if now >= supply_at then
                    supply_at = now + 0.2
                    supply_sample = read_training_pouch()
                end
                frame.pouch = supply_sample
                if command.measure_style=="quick" then
                    local tested, err = pcall(request_training_item,frame,command,now)
                    if not tested then frame.quick_error = tostring(err) end
                end
            end
            capture_seq = capture_seq + 1
            frame.tick, frame.t = capture_seq, now
            capture:write(json.dump_string(frame, -1), "\n")
            capture:flush()
        else
            close_capture()
        end
        enabled = false
    elseif capture then
        close_capture()
    end
    if now < next_tick then return end
    next_tick = now + 0.035
    if runtime then
        local ok, result = pcall(runtime.tick, now, enabled, command)
        if ok then
            status = result
        else
            status = {phase = "error", detail = tostring(result)}
            if enabled then runtime = nil end
        end
    end
    if now >= next_status or status.intent or status.item_request then
        next_status = now + (enabled and 0.1 or 0.6)
        sequence = sequence + 1
        status.boot, status.sequence, status.session = boot, sequence, command.session
        status.supports_restock = runtime ~= nil and runtime.supports_restock == true
        status.quest_protocol = runtime and runtime.quest_protocol
        json.dump_file(folder .. "status.json", status, -1)
    end
end)

re.on_draw_ui(function()
    if imgui.tree_node("MHWIAutoBot") then
        imgui.text("MHWIAutoBot  |  " .. tostring(status.phase))
        if status.quest then imgui.text(tostring(status.quest.asset_id) .. "  " .. status.quest.title) end
        imgui.text(tostring(status.detail or ""))
        imgui.tree_pop()
    end
end)
