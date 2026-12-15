local Attention=require("orange.rey_target")
-- Mirror calibration/rey_branches.py. A *forecast* is a prior for the
-- next attack. The time to a change is NOT time left until a collision.
local model=require("orange.rey_branches")
local Evidence=require("orange.policy.evidence")
local R={}
local function family(m) return model.family[m] or m end
local function valid(o)
    return Attention.assigned(o) and o.target_profile=="rey_dau" and o.target_legendary==2
        and o.weapon_type==0 and o.target_found and (o.target_unique_index or -1)>=0
        and (o.distance or 99)<=42 and (o.health_ratio or 0)>0 and (o.target_hp or 0)>0
        and not (o.ending or o.result or o.failed or o.loading or o.mounted)
end
local function horizontal(o)
    local p,q=o.player_position,o.target_position
    if p and q and p.x and q.x and p.z and q.z then
        return math.sqrt((p.x-q.x)^2+(p.z-q.z)^2)
    end
end
-- a3ac1e. A row and an action ID are separate identities. These first
-- traces only select a posture. They never certify a hit or a safe cut.
local cursor_hints={
    [39]={[3]={138,4,"pass"},[6]={138,5,"beam"}},
    -- 43/7 had three different continuations. Do not copy the
    -- 44/5 posture or the target currently selected by a previous shot.
    [44]={[5]={117,-1,"shot"}},
    [60]={[8]={123,1,"middle"}},
    [61]={[3]={110,-1,"hook"},[6]={109,-1,"hook"}},
    [3]={[0]={36,-1,"jab"}},
    [52]={[8]={36,0,"jab"}},
}
local function cursor(o,t,m)
    local a,q=o.rey_ai,o.enemy_intent
    local p=a and a.main
    if not p or not q or not a.at or t<a.at or t-a.at>.17 or not q.sample_at or t<q.sample_at
        or t-q.sample_at>.11 or p.runtime~=342003122 or a.table_id~=1 or a.state~=2 or a.interrupt~=-1
        or (a.next_interrupt or -1)~=-1 or a.move~=o.action_name or a.update or a.attack_stay
        or a.arg_category~=0 or q.current_category~=0 or q.current_index~=a.arg_index
        or q.change_requested or q.end_requested or q.next_name then return end
    local row=cursor_hints[p.index]
    local hint=row and row[p.row]
    if not hint or hint[1]~=a.arg_index or hint[2]~=a.branch then return end
    if a.arg_index==138 and m~="cToBladeGlideFromGroundToGroundAttack"
        or a.arg_index==117 and m~="cToRailgunShortRangeTakeOff"
        or a.arg_index==123 and m~="cRailgunMiddle"
        or a.arg_index==36 and m~="cDash"
        or a.arg_index==109 and m~="cHookLeftWing" or a.arg_index==110 and m~="cHookRightWing" then return end
    return {index=p.index,row=p.row,branch=a.branch,next=hint[3],basis="row_observation"}
end
local function sample(o,s,k,rule,t)
    local f=o.action_frame
    if not rule or not f or rule.bank~=o.motion_bank_id or f<rule.first or f>rule.first+18 then return end
    local match=false
    for _,id in ipairs(rule.ids) do if id==o.motion_id then match=true end end
    if not match then return end
    local features={prev=family(s.prev),distance=horizontal(o),player=o.hostile_target_is_player,
        rage=(o.enemy_state or {}).angry,angle=o.head_facing_player_deg}
    local node=rule.tree
    while node.key do
        local x=features[node.key]
        if x==nil then break end
        local match
        if node.key=="distance" or node.key=="angle" then match=x<=node.value
        else match=x==node.value end
        node=match and node.yes or node.no
    end
    return {at=t,frame=f,family=k,prev=features.prev,horizontal=features.distance,rage=features.rage,
        first=node.next,second=node.second,votes=node.votes,votes2=node.votes2,count=node.count,sources=node.sources,
        lead=node.lead,source="prior",reliable=Evidence.supported(node.votes,node.count,node.sources)}
end
local function observed_rate(s,o,dt)
    local old=s.frame
    local f=o.action_frame
    if s.bank~=o.motion_bank_id or s.id~=o.motion_id or not old or not f or f<old or dt>.21 then
        s.speed=nil
    elseif dt>=.017 then
        local r=(f-old)/dt
        if r>=38 and r<=92 then s.speed=s.speed and s.speed*.62+r*.38 or r end
    end
    -- Live frame deltas already include rage. Never multiply them by 1.12.
    local nominal=(o.enemy_state or {}).angry and 70.1 or 63
    if o.rey_ai and o.rey_ai.tired and not (o.enemy_state or {}).angry then nominal=57 end
    return math.max(nominal-4,math.min(nominal+12,s.speed or nominal))
end
function R.observe(c,o,t,move)
    o.rey_forecast,o.rey_readback,o.rey_tempo,o.rey_selection=nil,nil,nil,nil
    if not valid(o) or not move or not o.motion_id or not o.action_frame then c.reading=nil;return end
    local s=c.reading
    if not s or s.uid~=o.target_unique_index or s.owner~=o.target_object_address or t<s.time or t-s.time>.42 then
        s={uid=o.target_unique_index,owner=o.target_object_address,time=t}
        c.reading=s
    end
    local k=family(move)
    if o.quest_id==450 then o.rey_selection=cursor(o,t,move) end
    if k=="air_down" then k="pass_end" end
    local again=move==s.move and k=="middle" and s.frame and s.frame>=140 and o.action_frame<40
    if s.move~=move or again then
        if s.prediction then
            local p,next_=s.prediction,family(move)
            s.readback={from=p.family,at=t,chosen=next_,predicted=p.first,second=p.second,elapsed=t-p.at,
                correct=p.first==next_,covered=p.first==next_ or p.second==next_,reliable=p.reliable,source=p.source}
        end
        s.prev,s.move,s.prediction,s.serial=s.move,move,nil,(s.serial or 0)+1
        s.speed,s.frame=nil,nil
    end
    if s.readback and t-s.readback.at<.20 then o.rey_readback=s.readback end
    local rate=observed_rate(s,o,t-s.time)
    o.rey_tempo={rate=rate,measured=s.speed~=nil,repeat_shot=k=="middle" and s.prev==move or nil,
        previous=s.prev,serial=s.serial}
    s.time,s.frame,s.bank,s.id=t,o.action_frame,o.motion_bank_id,o.motion_id
    -- A fresh engine request belongs to this hunt. Branch frequencies
    -- and cursor hints were fitted on the original quest only.
    local q=o.enemy_intent
    if Evidence.changing(q) then
        local m=Evidence.request(q,t)
        if m then
            o.rey_forecast={at=t,family=k,first=family(m),source="requested",reliable=true,lead=0}
        end
        return
    end
    if o.quest_id~=450 then return end
    if not s.prediction then s.prediction=sample(o,s,k,model.rules[k],t) end
    if s.prediction then o.rey_forecast=s.prediction end
end
return R
