-- Use the game's own pouch and ammo restock operations in an offline camp.
-- The open Transfer Items window also supports its regular Tab/confirm flow.
local Supply = {}
local entries = {
    {name="potion", symbol="ITEM_0000", limit=10},
    {name="mega_demondrug", symbol="ITEM_0196", limit=5},
    {name="demondrug", symbol="ITEM_0194", limit=5},
    {name="mega_potion", symbol="ITEM_0001", limit=10},
    {name="max_potion", symbol="ITEM_0003", limit=2},
    {name="ancient_potion", symbol="ITEM_0004", limit=1},
    {name="dust_of_life", symbol="ITEM_0204", limit=2},
    {name="lifepowder", symbol="ITEM_0010", limit=3},
    {name="might_seed", symbol="ITEM_0152", limit=10},
    {name="demon_powder", symbol="ITEM_0202", limit=3},
    {name="mega_barrel_bomb", symbol="ITEM_0223", limit=2},
    {name="large_barrel_bomb", symbol="ITEM_0013", limit=2},
    {name="flash_pod", symbol="ITEM_0014", limit=3},
}
local get_count, pouch, box, default_box, default_pouch
local fill_items, fill_ammo, max_count
local fill_one, fill_max, capacity, nullable_count
local nullable_name = "System.Nullable`1<System.Int16>"
local missing_names = {"max_potion", "might_seed", "demon_powder"}
local optional_barrels = {"mega_barrel_bomb","large_barrel_bomb"}
-- The last use removes the stack. d01940 had 9,978 mega potions in
-- the box and zero in the pouch after bulk restock. Recreate only
-- through the ordinary free-slot transfer before another 600100 run.
local king_supplies = {"ancient_potion","dust_of_life","flash_pod","mega_potion","lifepowder","potion",
    "mega_barrel_bomb","large_barrel_bomb"}
local job, requested_at, hook_ready

local function enum(t, name)
    return sdk.find_type_definition(t):get_field(name):get_data(nil)
end

local function bind()
    if get_count then return end
    for _, item in ipairs(entries) do item.id = enum("app.ItemDef.ID", item.symbol) end
    pouch = enum("app.ItemUtil.STOCK_TYPE", "POUCH")
    box = enum("app.ItemUtil.STOCK_TYPE", "BOX")
    default_pouch = enum("app.GUI030202.State", "DefaultPouch")
    default_box = enum("app.GUI030202.State", "DefaultBox")
    local util = sdk.find_type_definition("app.ItemUtil")
    fill_items = util:get_method("fillPouchItems()")
    fill_ammo = util:get_method("fillShellPouchItems()")
    -- The generated .NET convenience wrapper accepts Int16, but resolves this
    -- native method with a Nullable<Int16> argument in the running RE engine.
    fill_one = util:get_method("fillPouchItem(app.ItemDef.ID, "..nullable_name..")")
    nullable_count = sdk.find_type_definition(nullable_name)
    fill_max = util:get_method("getFillMaxNum(app.ItemDef.ID)")
    capacity = util:get_method("getItemCapacity(app.ItemDef.ID, app.ItemUtil.STOCK_TYPE)")
    max_count = sdk.find_type_definition("app.ItemDef"):get_method("MaxCount(app.ItemDef.ID)")
    get_count = assert(util:get_method("getItemNum(app.ItemDef.ID, app.ItemUtil.STOCK_TYPE)"))
end

local function stock(id, location)
    local qty = get_count:call(nil, id, location)
    assert(type(qty) == "number" and qty >= 0 and qty % 1 == 0, "Stock unavailable")
    return qty
end

local function counts(item)
    return stock(item.id, pouch), stock(item.id, box)
end

local function catalog()
    bind()
    local tracked, by_id, scope = {}, {}, {}
    for _, item in ipairs(entries) do
        tracked[#tracked+1] = {id=item.id, name=item.name, limit=item.limit, bag="items"}
        by_id[item.id] = tracked[#tracked]
    end
    for bag, method in pairs({items="get_PouchItem", ammo="get_PouchShell"}) do
        local ok, count = pcall(function()
            local save = sdk.get_managed_singleton("app.SaveDataManager"):call("getCurrentUserSaveData")
            local data = save:call("get_Item") or save:get_field("_Item")
            local arr = data:call(method) or data:get_field((method:gsub("^get_", "_")))
            local n = arr:get_size()
            assert(type(n)=="number" and n>=0 and n<=256, "Pouch layout unreadable")
            local slot_totals = {}
            for i=0,n-1 do
                local slot = arr:get_element(i)
                local id = slot and slot:call("get_ItemId")
                if slot then assert(type(id)=="number", "Unreadable item slot identity") end
                if type(id)=="number" and id>0 then
                    local num = slot:call("get_Num")
                    if type(num) ~= "number" then num = slot:get_field("Num") end
                    assert(type(num)=="number" and num>=0, "Unreadable registered item quantity")
                    slot_totals[id] = (slot_totals[id] or 0)+num
                    local item = by_id[id]
                    if not item then
                        local limit = max_count and max_count:call(nil,id)
                        assert(type(limit)=="number" and limit>=0, "Native item limit unavailable")
                        item = {id=id, name="item_"..id, limit=limit, bag=bag}
                        tracked[#tracked+1], by_id[id] = item, item
                    end
                    item.registered = true
                end
            end
            for id,num in pairs(slot_totals) do
                assert(stock(id,pouch)==num, "Native stock count differs from registered bag slots")
            end
            return n
        end)
        scope[bag] = ok and count or "unverified"
    end
    return tracked, scope
end

local function snapshot(tracked)
    bind()
    local out = {}
    for _, item in ipairs(tracked or entries) do
        local p, b = counts(item)
        local limit = max_count and max_count:call(nil,item.id) or item.limit
        assert(type(limit)=="number" and limit>=0, "Invalid item max count")
        out[item.name] = {pouch=p, box=b, limit=limit, needed=math.max(0,limit-p),
            bag=item.bag, registered=item.registered or p>0}
    end
    return out
end

function Supply.inspect()
    local ok, result = pcall(snapshot)
    if ok then return result end
    return nil, tostring(result)
end

local function at_camp()
    local mission = sdk.get_managed_singleton("app.MissionManager")
    local flow = sdk.get_managed_singleton("app.GameFlowManager")
    if not mission or not flow or flow:call("get_Loading") ~= false
        or mission:call("get_IsActiveQuest") ~= false or mission:call("get_IsPlayingQuest") ~= false
        or mission:call("get_IsQuestResult") ~= false or mission:call("get_IsQuestEndShowing") ~= false
        or mission:call("get_AcceptedQuestID") ~= -1 then return false end
    local net = sdk.find_type_definition("app.GUIUtilApp.QuestUtil"):get_method("isEnableNetwork()")
    if not net or net:call(nil) ~= false then return false end
    local pm = sdk.get_managed_singleton("app.PlayerManager")
    local player = pm and pm:call("getMasterPlayer")
    local hunter = player and player:call("get_Character")
    if not hunter then return false end
    if hunter:call("get_IsInBaseCamp")==true or hunter:call("get_IsInAllTent")==true
        or hunter:call("get_IsInTent")==true or hunter:call("get_IsInTempTent")==true then return true end
    local context = hunter:call("get_HunterContext")
    local area = context and context:call("get_TentAreaInfo")
    if not area or area:call("get_IsInTentArea")~=true or area:call("get_IsFieldTent")~=true
        or not area:call("get_CurCamp_Tent") then return false end
    local gui = sdk.get_managed_singleton("app.GUIManager")
    local menu = gui and gui:call("get_CommonMenu")
    return menu and menu:call("isEnable(app.Menu.ID)",enum("app.Menu.ID","MENU_0042"))==true
end

local function watch_menu()
    if hook_ready then return end
    local gui = sdk.find_type_definition("app.GUI030202")
    local pouch_parts = sdk.find_type_definition("app.GUI030202PartsPouch")
    local visible = assert(gui:get_method("guiVisibleUpdate()"))
    local prompt = assert(pouch_parts:get_method("openDialogueReplenish()"))
    local function passthrough(result) return result end
    sdk.hook(visible, function(args)
        if not job or (job.phase ~= "menu" and job.phase ~= "native") then return end
        local ok, state = pcall(function()
            return sdk.to_managed_object(args[2]):call("get_CurrentState")
        end)
        if ok and (state == default_box or state == default_pouch) then
            job.menu_at = os.clock()
            job.side = state == default_box and "box" or "pouch"
        end
    end, passthrough)
    sdk.hook(prompt, function()
        -- This method belongs specifically to the pouch's replenish dialog.
        if job and job.phase == "tab" and os.clock()-requested_at <= 0.5 then
            job.dialog_at = os.clock()
        end
    end, passthrough)
    hook_ready = true
end

local function audit(before, after)
    local moved, result = {}, {}
    local eligible, changed, mismatch, incomplete = false, false, false, false
    for key, old in pairs(before) do
        local new = after[key]
        local gain, cost = new.pouch-old.pouch, old.box-new.box
        local wanted = old.registered and math.min(old.needed, old.box) or 0
        if wanted > 0 then eligible = true end
        if gain ~= cost or gain < 0 or gain > math.min(old.needed,old.box) then
            mismatch = true
            result[key] = "quantity_mismatch"
        elseif gain > 0 then
            changed = true
            moved[key] = gain
            result[key] = new.needed == 0 and "refilled" or (new.box == 0 and "refilled_to_box_limit" or "partially_refilled")
        elseif new.needed == 0 then
            result[key] = "already_full"
        elseif new.box == 0 then
            result[key] = "box_empty"
        elseif not old.registered then
            result[key] = "absent_from_pouch"
        else
            result[key] = "unchanged"
        end
        if gain < wanted then incomplete = true end
    end
    return moved, result, eligible, changed, mismatch, incomplete
end

local function empty_transfer(now)
    local report = job.report
    local pending = job.single
    if pending then
        local p,b = counts(pending.item)
        local line = report.empty_items[pending.item.name]
        line.after = {pouch=p, box=b}
        local gain, cost = p-line.before.pouch, line.before.box-b
        if gain == line.requested and gain == cost then
            pending.matched_since = pending.matched_since or now
            if now-pending.matched_since < 0.15 then return end
            line.result = "verified_transfer"
            report.moved = report.moved or {}
            report.moved[pending.item.name] = gain
            report.after = report.after or {}
            report.after[pending.item.name] = {pouch=p, box=b, limit=line.limit,
                needed=math.max(0,line.limit-p), registered=true, bag="items"}
            report.items = report.items or {}
            report.items[pending.item.name] = p==line.limit and "new_stack_refilled" or "new_stack_limited"
            job.single_success = true
            job.single = nil
        else
            pending.matched_since = nil
            if now-pending.sent_at < 2.0 then return end
            if gain ~= 0 or cost ~= 0 then
                line.result = "unconfirmed_transfer"
                job.phase, report.result, report.detail = "blocked", "unconfirmed",
                    "Empty-slot transfer quantity mismatch: "..pending.item.name
                return
            end
            line.result = "no_transfer"
            job.single = nil
        end
    end
    while job.missing_index <= #missing_names+#job.optional do
        local key = missing_names[job.missing_index] or job.optional[job.missing_index-#missing_names]
        job.missing_index = job.missing_index+1
        local item
        for _, entry in ipairs(entries) do
            if entry.name == key then item=entry; break end
        end
        local p,b = counts(item)
        local line = {before={pouch=p, box=b}}
        report.empty_items[key] = line
        if p > 0 then
            line.result = "already_carried"
        elseif key=="large_barrel_bomb" and report.empty_items.mega_barrel_bomb
            and (report.empty_items.mega_barrel_bomb.before.pouch>0
                 or report.empty_items.mega_barrel_bomb.before.box>0) then
            -- Leave other items and the user's pouch order intact. Create only
            -- the preferred grade when either it or its box supply is present.
            line.result = "mega_preferred"
        elseif b == 0 then
            line.result = "box_empty"
        elseif not at_camp() then
            line.result = "outside_camp"
        elseif not (fill_one and nullable_count and fill_max and capacity and max_count) then
            line.result = "api_unavailable"
            line.bindings = {fill_native=fill_one~=nil, nullable_int16=nullable_count~=nil,
                fill_max=fill_max~=nil, capacity=capacity~=nil, max_count=max_count~=nil}
        else
            local amount
            local ok, possible = pcall(function()
                local save = sdk.get_managed_singleton("app.SaveDataManager"):call("getCurrentUserSaveData")
                local data = save:call("get_Item") or save:get_field("_Item")
                local data_type = data:get_type_definition()
                line.item_param_type = data_type:get_full_name()
                local index_method = data_type:get_method("getEmptyIndex(app.ItemUtil.STOCK_TYPE, app.ItemUtil.POUCH_TYPE)")
                if not index_method then line.result="empty_index_api_unavailable"; return false end
                line.empty_slot = index_method:call(data,pouch,enum("app.ItemUtil.POUCH_TYPE","NORMAL"))
                if type(line.empty_slot) ~= "number" then line.result="slot_unknown"; return false end
                if line.empty_slot < 0 then line.result="no_free_slot"; return false end
                local slots = data:call("get_PouchItem") or data:get_field("_PouchItem")
                if not slots or line.empty_slot % 1 ~= 0 or line.empty_slot >= slots:get_size() then
                    line.result="invalid_slot_index"; return false
                end
                local entry = slots:get_element(line.empty_slot)
                if entry then
                    local slot_id = entry:call("get_ItemId")
                    if type(slot_id) ~= "number" or slot_id > 0 then line.result="slot_not_empty"; return false end
                end
                line.limit = max_count:call(nil,item.id)
                line.capacity = capacity:call(nil,item.id,pouch)
                line.fill_max = fill_max:call(nil,item.id)
                if type(line.fill_max) ~= "number" or type(line.capacity) ~= "number" or type(line.limit) ~= "number" then
                    line.result="native_limit_unknown"; return false
                end
                line.requested=math.max(0,math.floor(math.min(item.limit,line.limit,line.capacity,line.fill_max,b)))
                if line.requested <= 0 then line.result="game_allows_no_fill"; return false end
                amount = ValueType.new(nullable_count)
                amount._Value = line.requested
                amount._HasValue = true
                if amount._Value ~= line.requested or amount._HasValue ~= true then
                    line.result="nullable_count_not_retained"; return false
                end
                return true
            end)
            if not ok then
                line.result, line.detail = "eligibility_unreadable", tostring(possible)
            elseif possible then
                -- A zero-count source stack makes a target-count and an add-count
                -- equivalent. The native method owns both sides of the transaction.
                job.single = {item=item, sent_at=now}
                line.result = "requested"
                fill_one:call(nil,item.id,amount)
                return
            end
        end
    end
    job.phase = job.single_success and "done" or job.bulk_phase
    if job.single_success then
        report.result = "verified_empty_slot_transfers"
        report.detail = "Verified empty-slot box-to-pouch transfer; see per-item results"
    end
    local missing = {}
    for _, key in ipairs(missing_names) do
        local outcome = report.empty_items[key].result
        if outcome ~= "already_carried" and outcome ~= "verified_transfer" then
            missing[#missing+1] = key.." ("..outcome..")"
        end
    end
    report.empty_item_goal = #missing==0 and "all_three_carried" or "missing_items_remain"
    local g=report.empty_items.mega_barrel_bomb
    local l=report.empty_items.large_barrel_bomb
    report.barrel_supply = (g.result=="already_carried" or g.result=="verified_transfer") and "mega_carried"
        or (l.result=="already_carried" or l.result=="verified_transfer") and "large_carried" or "unavailable"
    if #missing>0 then
        report.detail = (report.detail or "Bulk restock finished").."; missing: "..table.concat(missing,", ")
    end
end

local function step(session, asset)
    assert(type(session) == "string" and session ~= "", "Missing controller session")
    local now = os.clock()
    requested_at = now
    if not job or job.session ~= session then
        local tracked, scope = catalog()
        job = {session=session, phase="menu", start=now, tracked=tracked, report={before=snapshot(tracked),
            scope=scope, verification="matched box/pouch changes against each registered stack deficit"}}
        job.optional = asset=="600100" and king_supplies or optional_barrels
        local hooked, reason = pcall(watch_menu)
        if not hooked then job.report.menu_probe_error = tostring(reason) end
    end
    local report = job.report
    if job.phase == "menu" then
        local camp = at_camp()
        if not camp then job.camp_since = nil else job.camp_since = job.camp_since or now end
        if camp and now-job.camp_since >= 0.45 and fill_items and fill_ammo then
            report.before = snapshot(job.tracked)
            report.path = "ItemUtil.fillPouchItems + fillShellPouchItems"
            report.detail = "Awaiting box and pouch readback after native restock"
            job.phase, job.sent_at = "native", now
            fill_items:call(nil)
            fill_ammo:call(nil)
        elseif camp and now-job.start >= 0.45 and job.menu_at and now-job.menu_at < 0.3
            and not (fill_items and fill_ammo) then
            report.before, report.menu_side = snapshot(job.tracked), job.side
            report.path = "Transfer Items / Restock All"
            job.phase, job.sent_at = "tab", now
            report.detail = "Restock All requested in Transfer Items"
            return "waiting", report, {action="restock"}
        elseif now-job.start > 1.0 then
            job.phase, report.detail = "skipped", "No available camp restock or open Transfer Items window"
        end
    elseif job.phase == "native" or job.phase == "tab" or job.phase == "confirm" then
        local after = snapshot(job.tracked)
        local moved, results, eligible, changed, mismatch, incomplete = audit(report.before, after)
        if changed or mismatch then job.saw_quantity_change = true end
        for key, sample in pairs(after) do
            local prev = report.after and report.after[key]
            if not prev or prev.pouch ~= sample.pouch or prev.box ~= sample.box then
                job.stable_since = now
                break
            end
        end
        local stable = job.stable_since and now-job.stable_since >= 0.15
        report.after, report.items = after, results
        if changed then report.moved = moved end
        if changed and stable and not incomplete and not mismatch and now-job.sent_at>=0.35 then
            job.phase, report.result = "done", "verified"
            if report.scope.items=="unverified" or report.scope.ammo=="unverified" then
                report.result = "verified_tracked_only"
                report.detail = "Tracked item transfers verified; full pouch/ammo coverage unavailable"
            else
                report.detail = "Restock All verified by stable matched box and pouch quantities"
            end
        elseif job.phase == "native" and now-job.sent_at >= 1.2 and eligible and not job.saw_quantity_change
            and job.menu_at and now-job.menu_at < 0.3 and at_camp() then
            -- A no-op can be retried through the actual open game's menu once.
            -- Never duplicate a transaction with a positive or one-sided change.
            job.phase, job.sent_at = "tab", now
            report.path, report.menu_side = "native no change; Transfer Items / Restock All", job.side
            report.detail = "Native restock unchanged, requesting the open menu's Restock All"
            return "waiting", report, {action="restock"}
        elseif job.phase == "tab" and job.dialog_at and now-job.dialog_at >= 0.25
            and now-job.dialog_at < 1.5 and at_camp() then
            job.phase, job.sent_at = "confirm", now
            report.confirmed_dialog = true
            report.detail = "Confirming the Restock All dialog"
            return "waiting", report, {action="confirm"}
        elseif now-job.sent_at >= 2.5 and (stable or now-job.sent_at >= 4) then
            if mismatch then
                job.phase, report.result, report.detail = "blocked", "unconfirmed", "Box and pouch quantities disagree after Restock All"
            elseif changed and incomplete then
                job.phase, report.result, report.detail = "partial", "partial", "Some registered items were restocked; remaining deficits recorded"
            elseif not eligible then
                job.phase, report.detail = "skipped", "No tracked existing stack can be topped up; see item status"
            else
                job.phase, report.detail = "blocked", "Restock All unconfirmed: tracked box and pouch counts unchanged"
            end
        end
    end
    if (job.phase=="done" or job.phase=="skipped") and report.path and not job.missing_index then
        job.bulk_phase = job.phase
        report.bulk_result = report.result or job.phase
        report.empty_items = {}
        job.missing_index, job.phase = 1,"empty_items"
    end
    if job.phase=="empty_items" then empty_transfer(now) end
    if job.phase == "menu" or job.phase == "native" or job.phase == "tab" or job.phase == "confirm"
        or job.phase=="empty_items" then
        return "waiting", report
    end
    return job.phase, report
end

function Supply.step(session, asset)
    local ok, phase, report, intent = pcall(step, session, asset)
    if ok then return phase, report, intent end
    if job then
        job.phase = "blocked"
        job.report = job.report or {}
        job.report.detail = tostring(phase)
    end
    return "blocked", {detail=tostring(phase)}
end

function Supply.stop()
    requested_at = -math.huge
    if job and job.phase == "tab" then
        job.phase, job.report.detail = "blocked", "Restock All interrupted before confirmation"
    end
end

return Supply
