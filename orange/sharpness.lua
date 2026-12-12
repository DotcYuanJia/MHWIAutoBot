-- Compare color before remaining units. On ab5b83 25 white became
-- 695 blue: a larger raw value alone need not mean an improvement.
local Edge={}
local migrating=require("orange.rider").travel

function Edge.travel(o,selecting)
    if o.mounted~=true or o.mount_navigating~=true or o.drawn~=false or (o.distance or 0)<(selecting and 68 or 90) then return false end
    if o.in_combat==false then return true end
    -- In 0c9c62, get_IsCombat stayed high throughout a 130 m zone
    -- change. Only recognize the assigned Rey's known migration clips.
    local move=(o.action_name or ""):match("^app%.Em0156_00Action[%.%+](c[%w_]+)$")
    return o.in_combat==true and o.target_found and o.target_profile=="rey_dau"
        and o.quest_id==450 and migrating[move]
        and not (o.enemy_intent and o.enemy_intent.change_requested)
end

function Edge.observe(c,o,now)
    local color,top,value=o.sharpness_color,o.sharpness_max_color,o.sharpness
    if o.mounted==false then c.sharpen_attempts=0 end
    if top~=nil and color==top and value and o.sharpness_full then
        c.full_edge=value
    end
    local job=c.sharpening
    if not job then return end
    local lost=not o.playing or o.loading or o.target_unique_index~=job.uid
        or (o.health_ratio or 0)<=0 or now<job.at
    local changed=not lost and color and (color>job.color or
        color==job.color and value and value>job.value and o.sharpness_full==true)
    local name=(o.hunter_action_name or ""):match("([%w_]+)$")
    if name=="cUseItemToishi" then job.started=true end
    local done=changed or lost or now-job.at>8 or not o.mounted
    o.sharpening={before=job.color,units_before=job.value,elapsed=now-job.at,
        started=job.started,after=color,units_after=value,
        state=changed and "confirmed" or done and "unconfirmed" or "pending"}
    if done then
        c.sharpening=nil
        c.sharpen_after=now+(changed and 30 or 18)
    end
end

function Edge.request(c,o,now,h)
    if not o.playing or not o.target_found or not o.target_unique_index or o.weapon_type~=0
        or not Edge.travel(o) or (o.health_ratio or 0)<.50 or o.item_pending or c.rescue
        or o.damage_action or o.loading or (o.body_attack_shapes or 0)>0
        or (h~="cPorterRideRun" and h~="cPorterRideDash")
        or c.sharpening or (c.sharpen_attempts or 0)>=2 or now<(c.sharpen_after or 0) or now<(c.next_item or 0)
        or (c.config.items and c.config.items.whetstone==false) then return end
    local color,top,value=o.sharpness_color,o.sharpness_max_color,o.sharpness
    if not color or not top or not value or color<0 or top<0 or value<0 or o.sharpness_full then return end
    if not (color<top or color==top and c.full_edge and c.full_edge>0 and value<=.45*c.full_edge) then return end
    c.sharpen_after=now+12
    c.reserve_edge=now+5.4
    c.sharpen_attempts=(c.sharpen_attempts or 0)+1
    return {action="use_item",item="whetstone",item_mode="mounted",riding_maintenance=true}
end

function Edge.sent(c,o,now)
    c.sharpening={at=now,uid=o.target_unique_index,color=o.sharpness_color,value=o.sharpness}
end

-- 0c9c62 at 973.11 s: the GUI request was accepted while riding,
-- but blue 476 was unchanged eight seconds later. Use the same
-- select/read/recheck path as the item bar. No speculative E presses.
function Edge.selection(c,o,now,cursor,intent,detail)
    local job=c.sharpen_select
    if not job and intent and intent.riding_maintenance then
        job={uid=o.target_unique_index,next=now,expires=now+5.4,steps=0}
        c.sharpen_select=job
    end
    if not job then return end
    -- 96af2f at 584.47: the autopilot flag cleared briefly while the
    -- mount landed 171 m from the monster. Retain selection, never use
    -- the whetstone or move the cursor until navigation is confirmed again.
    if o.mount_navigating~=true and o.mounted and o.playing and o.target_found
        and o.target_unique_index==job.uid and o.in_combat==false and (o.distance or 0)>95
        and not (o.damage_action or o.prone or o.item_pending or o.loading or c.rescue)
        and not intent and detail=="riding to target" and now<=job.expires then
        job.pause=job.pause or now
        if now-job.pause<=1.15 then
            job.matched=nil
            return true,nil,"wait_navigation"
        end
    else job.pause=nil end
    if (intent and not intent.riding_maintenance) or (not intent and detail~="riding to target")
        or not Edge.travel(o,true) or not o.playing or not o.target_found or o.target_unique_index~=job.uid
        or o.damage_action or o.prone or o.item_pending or o.sharpness_full or c.rescue
        or not o.sharpness or not o.sharpness_color or o.weapon_type~=0
        or (o.health_ratio or 0)<.50 or now>job.expires or job.steps>=32 then
        c.sharpen_select=nil
        o.sharpen_cancel={reason=detail,steps=job.steps,range=o.distance}
        return
    end
    if now<job.next then return true end
    local ok,selected,wanted,usable=pcall(cursor,"whetstone")
    if not ok or type(selected)~="number" or type(wanted)~="number" then
        job.matched=nil
        job.missing=(job.missing or 0)+1
        if job.missing<=3 then job.next=now+.12;return true,nil,"retry_read" end
        c.sharpen_select=nil
        return true,nil,"unreadable"
    end
    job.missing=0
    o.sharpen_selection={steps=job.steps,selected=selected,wanted=wanted,usable=usable}
    if selected~=wanted then
        job.matched=nil
        if job.steps>0 and job.first==selected and job.changed then
            c.sharpen_select=nil
            return true,nil,"not_found"
        end
        job.first=job.first or selected
        if selected~=job.first then job.changed=true end
        job.steps,job.next=job.steps+1,now+.16
        return true,{action="next_item"},"select"
    end
    if not job.matched or usable~=true or job.matched~=wanted then
        job.matched,job.next=usable==true and wanted or nil,now+.12
        return true,nil,"verify"
    end
    c.sharpen_select=nil
    Edge.sent(c,o,now)
    return true,{action="use_selected",item="whetstone",duration=.13},"use"
end
return Edge
