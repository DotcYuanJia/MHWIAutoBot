local ReyTarget=require("orange.rey_target")
-- The game reports the Great Sword Focus Strike as PENETRATE_SLASH.
-- Only the actual hunter animation and damage callbacks acknowledge a request.
local F={}
local Discharge=require("orange.discharge")
local GS=require("orange.gs_planner")
local Defense=require("orange.gs_defense")
local Evidence=require("orange.policy.evidence")
local finish={[533]=16,[534]=4,[536]=16,[537]=16,[538]=16}
local ready={cIdle=true,cAimIdle=true,cMove=true,cMoveStop=true,cAimWalk=true,cAimWalkStop=true,
    cIdleTurn=true,cRunStop=true}
local tackle={30,42,90}
local function window(h,id)
    if h=="cTackle" and (id==279 or id==280) then return tackle end
    return Defense.window(h,id,"focus_strike")
end
local weak={open_wound=true,active_head=true,active_weak_point=true}
local function short(v)return (v or ""):match("([%w_]+)$") or "" end
local function fresh(o)
    return o.target_found and o.target_unique_index and (not o.aim_candidate_uid
        or o.aim_candidate_uid==o.target_unique_index) and o.aim_age and o.aim_age>=0 and o.aim_age<=.18
end

-- Used to yield a movement/charge plan. Only step() may spend the input.
function F.in_range(o)
    if not (o.drawn and fresh(o)) then return false end
    local p=o.aim_decision
    if p then return weak[p.selected] and p.ready end
    return weak[o.aim_kind] and o.aim_reachable
end

-- A free melee stance has no cancel bit. For a transition match the
-- current action, clip, and the 54 column of the base cancel layer.
-- Seven logged 213 starts at f32..33 succeeded while the bit was still
-- low. Keep that one measured leading edge; do not extrapolate it.
local function entry(o,h)
    if ready[h] and o.move_action_enabled~=false then return 0 end
    local id,f=o.hunter_motion_id,o.hunter_action_frame
    if not id or not f or o.hunter_motion_bank_id~=20 then return end
    local w=window(h,id)
    if not w or f<w[1] or f>w[3] then return end
    local bit=GS.measured(o,"focus_strike")
    if not bit or bit.index~=54 then return end
    if bit.open or bit.pre or (h=="cVerticalSlash" and id==213 and f<34) then return w[2] end
end
local function opening(o)
    if o.aim_candidate_uid~=o.target_unique_index or not o.bearing_deg or not o.facing_bearing_deg then return end
    local best
    for _,p in ipairs(o.aim_candidates or {}) do
        if weak[p.kind] and p.bearing_deg and p.distance and p.distance>0 and p.distance<=6
            and p.age and p.age>=0 and p.age<=.18 and p.height and p.height>=-1 and p.height<=3.7 then
            local rel=(o.facing_bearing_deg+p.bearing_deg-o.bearing_deg+180)%360-180
            if math.abs(rel)<42 and math.abs(p.bearing_deg)<58 and (not best or p.distance<best.distance) then
                best=p
            end
        end
    end
    return best
end
local function belongs(name)
    return name:match("^cPenetrateSlash")~=nil
end
function F.observe(c,o,now)
    o.finisher_result,o.focus_buffer=nil,nil
    local job=c.finisher
    if not job then return end
    local h=short(o.hunter_action_name)
    local m=short(o.action_name)
    local t=now-job.at
    local state=job.state or "requested"
    local lost=o.target_unique_index~=job.uid or not o.target_found or t<0 or now-job.last>.55 or o.loading
    if lost then c.finisher=nil;return end
    job.last=now
    if belongs(h) then
        job.started=job.started or now
        if h:find("HitWeak",1,true) or h:find("FinishWeak",1,true) then job.weak_hit=true end
    end
    if job.started then state="animation" end
    if job.started and job.hits and o.hit_count and o.hit_count>job.hits and o.hit_tracking
        and belongs(short(o.last_hit_action)) and o.last_hit_time and o.last_hit_time>=job.at then
        job.hit=job.hit or now
        job.confirmed=o.hit_count
    end
    if job.hit then state="contact" end
    if job.hit and now-job.hit<1.05 and m~=job.enemy and
        (o.weak_damage_action or m:match("^cDamageScar") or m=="cDamageMax" or m=="cDamageDown"
            or m=="cDamageStun" or m:match("^cToDamageFall")) then
        state="reaction"
        job.reaction=m
        c.counter_until=now+1.5
    elseif not job.started and t>1.15 then state="unconfirmed"
    elseif not job.hit and (o.damage_action or o.prone) then state="interrupted" end
    if state~=job.state then
        o.finisher_result={kind=job.kind,state=state,age=t,at=job.at,part=job.part,
            hunter=h,weak_hit=job.weak_hit,enemy=job.enemy,reaction=job.reaction,index=job.confirmed}
        job.state=state
    end
    if t>5 or state=="unconfirmed" or state=="interrupted" or state=="reaction"
        or (job.hit and now-job.hit>=1.05) then c.finisher=nil end
end
function F.request(c,o,now,part,at)
    local entry=at and at>0 and at or nil
    local delay=entry and math.max(0,entry-o.hunter_action_frame)/60 or 0
    local hold=math.min(.53,delay+.13)
    c.finisher={kind="pierce",at=now,last=now,hits=o.hit_count,enemy=short(o.action_name),
        uid=o.target_unique_index,part=part,from=short(o.hunter_action_name),clip=o.hunter_motion_id,
        entry=entry,hold=hold,expires=now+math.min(.82,delay+.41)}
    return {focus_active=true,duration=hold}
end

-- The general weak-point selector and cannon-specific head alignment
-- use the same trigger. A prediction can steer the view, never press RB.
function F.trigger(c,o,now,h,part,reason,paired)
    local pair=paired and part=="active_head" and o.horn_window and o.horn_window.live
        and o.horn_window.claim and c.config.input_backend=="gamepad" and o.drawn==true
        and o.focus_active==false and not o.aim_active and o.aim_candidate_uid==o.target_unique_index
    if not weak[part] or not (c.melee_focus or pair) or not o.drawn or o.slinger_aim_active
        or o.gs_sensor_error or o.guard_active or c.charge_until or (c.next_focus_strike or 0)>now
        or (o.enemy_intent and o.enemy_intent.change_requested) or o.ground_escape
        or o.aim_candidate_uid and o.aim_candidate_uid~=o.target_unique_index then return end
    local at=entry(o,h)
    if not at then return end
    local delay=at>0 and math.max(0,at-o.hunter_action_frame)/60 or 0
    if not Discharge.commit(o,now,"pierce",delay) then
        return nil,"keep focus strike clear of live current"
    end
    c.next_focus_strike=now+1.55
    c.await_focus=nil
    return c:emit(now,.18,"focus_strike",reason or "pierce exposed target",F.request(c,o,now,part,at))
end

-- Keep primary attacks out of locked recovery. Input and transition
-- limits belong to the next move, never to an unrelated secondary move.
local function follow(c,o,now,h,f,id,d,rel,recovery)
    if c.pierce_follow==c.hunter_since then return nil,"one follow-up per focus strike" end
    local low=id==513 and h=="cPenetrateSlashHitWeak"
    local route=(id==537 or id==538 or low or id==511) and "spirit" or "strong"
    local w=Defense.window(h,id,route)
    local bit=GS.measured(o,route)
    -- On 513 the spirit and strong pre-inputs differ by 34 frames.
    -- Require an open bit until there is a verified early Y transition.
    if not w or f<w[1] or f>w[3] or not bit or bit.index~=(route=="spirit" and 24 or 20)
        or not (bit.pre or bit.open) or low and not bit.open then
        return nil,"no primary transition out of focus strike"
    end
    -- A 537 exit can commit to a full true charge. The earlier
    -- Duel.critical branch owns an actual long critical stagger.
    local left=o.exchange and o.exchange.frames or recovery
    local open=c.counter_until and now<c.counter_until or o.weak_damage_action
    if route=="spirit" and (not left or left<155)
        or not open and (not left or left<54)
        or not d or d>5.3 or not rel or math.abs(rel)>=32 or not fresh(o)
        or o.storm or o.exchange and o.exchange.reserve then
        return nil,"leave focus recovery free for next attack"
    end
    if not Discharge.commit(o,now,"strong",math.max(0,w[2]-f)/60) then
        return nil,"reserve defense after focus strike"
    end
    c.pierce_follow=c.hunter_since
    return c:emit(now,.3,"attack","chain out of focus strike",{duration=.12})
end

function F.buffered(c,o,now,h)
    local job=c.finisher
    local f=o.hunter_action_frame
    if job and job.kind=="pierce" and not job.started and job.expires and now<job.expires
        and job.uid==o.target_unique_index and job.from==h and job.clip==o.hunter_motion_id
        and (not job.entry or f and f<=job.entry+6) then
        o.focus_buffer={entry=job.entry,from=h,at=job.at,frame=f}
        return true
    end
end
function F.step(c,o,now,h,move,part,recovery)
    if not h or not o.target_found or not o.target_unique_index or o.target_profile~="rey_dau"
        or not ReyTarget.assigned(o) or o.weapon_type~=0 or o.mounted~=false or not o.drawn
        or c.charge_until or o.damage_action or o.prone or o.wakeup or o.ground_escape
        or (o.health_ratio or 0)<=.25 or (o.body_attack_distance or 99)<4.5
        or (o.enemy_intent and o.enemy_intent.change_requested) then return end
    local id,f=o.hunter_motion_id,o.hunter_action_frame
    if (o.hunter_motion_bank_id~=20 and not ready[h]) or not f or not id then return end
    local d=part and part.distance or o.aim_distance
    local yaw=part and part.bearing_deg or o.aim_bearing_deg
    local rel=part and part.relative or o.facing_bearing_deg
    local label=part and part.kind or o.aim_kind
    local pierce=h:match("^cPenetrateSlash")
    if F.buffered(c,o,now,h) then return nil,"reserve buffered focus strike" end
    if pierce and finish[id] and f>=finish[id] and f<finish[id]+48
        and (h:find("HitWeak",1,true) or h:find("Hit",1,true) and c.finisher and c.finisher.weak_hit)
        and c.melee_focus and now>=(c.finish_after or 0) then
        c.finish_after=now+1.4
        return c:emit(now,.12,"focus_strike","finish confirmed weak point",
            {focus_active=true,wound_finish=true,duration=.09})
    end
    if (h=="cStealthAttack" or h=="cStealthJumpAttack") and (id==281 or id==282) then
        if f<101 then return nil,"wait for sneak recovery window" end
        if f<=150 and d and d<=4.8 and rel and math.abs(rel)<30 and not o.storm
            and c.sneak_follow~=c.hunter_since and (move=="cDamageMax" or move=="cDamageDown") then
            c.sneak_follow=c.hunter_since
            return c:emit(now,.28,"attack","follow confirmed sneak stagger",{duration=.16})
        end
    end
    if pierce then return follow(c,o,now,h,f,id,d,rel,recovery) end
    if Evidence.hold(o.exchange) and not o.weak_damage_action then return end
    if not d or not yaw or not rel or not fresh(o) or o.slinger_aim_active or o.gs_sensor_error then return end
    -- Reach already tests forward, lateral and vertical displacement.
    -- A second spherical distance cap loses high heads that are in reach.
    local exposed=weak[label] and part and part.reachable and d>0 and math.abs(rel)<42 and math.abs(yaw)<=26
    if exposed and c.melee_focus then
        local input,why=F.trigger(c,o,now,h,label)
        if why then return input,why end
    end
    local opp=opening(o)
    -- 727f67: a confirmed head was 5.78 m away at draw f7.77. By
    -- vertical f37 its bearing had grown from 16 to 45 degrees. Prepare
    -- the camera while the blade is already drawn, then re-check reach
    -- at the actual focus-strike pre-input frame. Never aim the slinger.
    local buffer=opp and ((h=="cWpMoveOn" and id==221 and f>=5)
        or h=="cVerticalSlash" and (id==302 or id==213 and f<49)
        or h=="cStrongVerticalSlash" and id==237 and f<60
        or h=="cTackle" and (id==217 or id==279 or id==280) and f>=8 and f<42)
    if ((ready[h] and o.move_action_enabled~=false) or buffer or exposed and entry(o,h)) and not c.melee_focus and now>=(c.next_focus or 0)
        and now>=(c.next_focus_strike or 0) and o.focus_active==false and o.aim_active==false
        and (exposed or buffer or (move=="cToRailgunAttack" and recovery and recovery>72 and o.head_distance
            and o.head_distance<6 and math.abs(o.head_bearing_deg or 180)<18
            and c.checked_rail_head~=c.move_started)) then
        -- Check a possible horn exposure only once. Never send Shift
        -- on the basis of the cannon animation alone.
        c.checked_rail_head,c.next_focus=c.move_started,now+.85
        c.await_focus=now+.20
        return c:emit(now,.07,"focus",(exposed or buffer) and "focus exposed point" or "inspect horn after railgun")
    end
    if opp and (buffer or ready[h]) and (c.melee_focus or (c.await_focus or 0)>now)
        and math.abs(opp.bearing_deg)>10 and now>=(c.weak_adjust or 0)
        and now>=(c.next_focus_strike or 0) then
        c.weak_adjust=now+.16
        return c:emit(now,.06,"turn","align exposed point during startup",
            {degrees=math.max(-30,math.min(30,opp.bearing_deg*.82)),maintain_focus=true})
    end
    if (exposed or buffer) and c.await_focus and now<c.await_focus and not c.melee_focus then
        return nil,"await focus readback"
    end
end
return F
