-- The ground plan is always a strike, a combo continuation, or the
-- shortest approach to one. Only the interaction path can defer it.
-- Durations here are seconds. Exchange.frames uses 60 ticks per second.
local I={}
local Target=require("orange.rey_target")
local GS=require("orange.gs_planner")
local Hunter=require("orange.policy.hunter")
local Cost=require("orange.gs_cost")
local Evidence=require("orange.policy.evidence")
local Flow=require("orange.policy.flow")
local Defense=require("orange.gs_defense")
local Finishers=require("orange.finishers")
local mobile={cIdle=true,cMove=true,cWalk=true,cRun=true,cDash=true,cAimWalk=true,cAimIdle=true,
    cMoveStop=true,cAimWalkStop=true,cRunStop=true,cDashStop=true,cAttackToWalk=true,cAttackToWalkLater=true}
local attack={attack=true,charge=true,offset=true,focus_strike=true,secondary=true,sneak_attack=true}
local utility={guard=true,dodge=true,offset=true,tackle=true}
local movement={guard=true,dodge=true,turn=true,strafe=true,approach=true,tackle=true}
local function actor(c,o)
    return c.config and c.config.input_backend=="gamepad" and Target.assigned(o)
        and o.target_profile=="rey_dau" and o.target_id==23 and o.target_legendary==2
        and o.target_found and o.target_unique_index and o.target_object_address
        and o.playing==true and o.weapon_type==0 and o.mounted==false and o.in_combat
        and (o.target_hp or 0)>0 and (o.health_ratio or 0)>0 and not o.prone and not o.damage_action
end

local function interaction(h)
    if h=="cTackle" then return "tackle" end
    if h=="cGuardReaction_Tech" or h=="cGuardReaction_TechMiddle" then return "guard" end
    if h:match("^cParrySlashHit") or h=="cCloseMove" then return "offset" end
    if h:match("^cDodge") or h:match("^cAimDodge") then return "dodge" end
    if h=="cGuardEnd" or h:match("^cGuardReaction") then return "guard" end
end

local function next_cut(c,o,h)
    if c.charge_until or Hunter.charging[h] then return "charged" end
    if not o.drawn then return "draw" end
    if h=="cGuardReaction_Tech" or h=="cGuardReaction_TechMiddle" then return "guard_cut" end
    if Hunter.slash_chain[h] then return GS.chain(o,h) end
    if h:match("^cPenetrateSlash") then return "pierce_exit" end
    if o.exchange and o.exchange.link then return o.exchange.link end
    return "cut"
end

function I.plan(c,o,now,ctx)
    local h=ctx.hunter_move
    if not h or not ctx.move or not actor(c,o) or o.sleep_active or o.wakeup or ctx.category=="falling_asleep"
        or c.wake and c.wake.run then c.combat_return=nil;return Flow.next end
    local previous=c.combat_return
    local from=interaction(h)
    if from then
        c.combat_return={action=from,at=now,uid=o.target_unique_index}
    elseif previous and (now-previous.at>.65 or now<previous.at or previous.uid~=o.target_unique_index) then
        c.combat_return=nil
    end
    local part=ctx.strike
    local ready=part and part.reachable and o.aim_candidate_uid==o.target_unique_index
        and (o.aim_age or 1)<=.18 and o.aim_age>=0
    local x=o.exchange or {}
    local kind=next_cut(c,o,h)
    local cost=Cost[kind]
    local p={goal=ready and kind or "close",next=kind,ready=ready or nil,
        from=c.combat_return and c.combat_return.action,part=part and part.kind,
        window=x.stage,left=x.frames and x.frames/60 or nil}
    if cost then p.contact,p.cancel=cost.touch_q75,cost.roll_q75 or cost.exit_q75 end
    if c.charge_until or c.offset_cast then p.goal="continue" end
    ctx.offense,o.offense=p,p
    o.hunt_mode="combat"
    return Flow.next
end

-- Read the same time-to-contact and volumes that will be used by the
-- actual guard, shoulder, roll and offset selectors. Do not replace a
-- confirmed contact with a slow "safe" estimate from an animation label.
function I.classify(c,o,t,d)
    local p=d.offense
    if not p then return Flow.next end
    local hit=d.hit
    local reason,eta
    if d.nearby_shape or d.body_eta or hit and (hit.entry or hit.overlap or hit.eta) then
        reason,eta="body",d.body_eta or hit and (hit.entry or hit.eta) or 0
    elseif d.ground or o.storm or d.spark then
        reason,eta="storm",d.ground and d.ground.lead or o.storm and o.storm.lead
    elseif d.close_beam or d.fireball or d.timed_shot or o.beam_risk or o.rail_escape then
        reason,eta="projectile",o.beam_risk and o.beam_risk.lead
    elseif c.offset_cast or c.tackle_setup or c.block_carry or c.armor_hold==c.hunter_since then
        reason="commitment"
    elseif o.body_attack_read_error or o.ground_sensor_error or o.rail_sensor_error
        or o.gs_sensor_error or (o.body_attack_shapes or 0)>0 or o.ground_events and not o.remote_current or o.beam_events then
        reason="unresolved"
    elseif Evidence.changing(o.enemy_intent) or Evidence.hold(o.exchange) then
        reason="transition"
    elseif d.king or d.reach then
        local frames=Defense.contact(o,d.move)
        reason,eta="motion",frames and frames>0 and frames/60 or nil
    end
    if reason then d.interaction={source=reason,eta=eta} end
    if p.window=="topple" or p.window=="stagger" then
        p.open=not reason and p.left and p.left>0 or nil
    end
    return Flow.next
end

-- A new physical attack with an uncertain ETA still owns the response.
-- A known opening, or a wind-up long enough to strike *and* recover a
-- cancel, returns control immediately. An approach alone cannot authorize
-- a later swing. Every step re-evaluates the target and the hazard.
function I.arbitrate(c,o,t,d)
    local p=d.offense
    if not p then return Flow.next end
    local e=d.interaction
    if c.offset_cast or c.tackle_setup or c.block_carry or c.charge_until or d.ground or d.spark
        or d.nearby_shape or d.body_eta or d.timed_shot or d.close_beam or d.fireball
        or e and e.source~="motion" then return Flow.next end
    if not e then p.open=true;return end
    local h=c.hunter_move
    local x=o.exchange
    if e.eta or not x or x.reserve or not mobile[h]
        or not o.move_action_enabled or o.guard_active or (o.health_ratio or 0)<.38 then return Flow.next end
    -- On a failed wing interception the blade can still be looking
    -- behind the camera. Recover the facing during the tell without
    -- spending a roll. Once the contact gets close, re-evaluate as usual.
    local wing=o.wing_plan
    if o.drawn and wing and wing.left and wing.left>1.16 and wing.left<2.65
        and (wing.block=="facing" or wing.block=="outside_lane")
        and wing.rel and math.abs(wing.rel)>45 and wing.yaw and math.abs(wing.yaw)<160
        and Target.player(o)==true and not o.slinger_aim_active and not c.evaded
        and not o.hit_forecast and (c.guard_until or 0)<=t and (c.next_input or 0)<=t
        and not (c.last_input=="attack" and t-(c.last_input_at or 0)<.28) then
        p.goal="face_wing"
        e.eta=wing.left
        return c:emit(t,.078,"blade_aim","turn into the next interaction while the wing is winding up",
            {track_blade=true,wing_step=true,blade_yaw=math.max(-39,math.min(39,wing.yaw*.78))})
    end
    if not p.left or p.left<=0 then return Flow.next end
    if p.window=="stagger" or p.window=="topple" or p.window=="recovery"
        or p.window=="landing" or p.window=="roar" or p.window=="tail_end" then
        p.open=true
        return
    end
    if p.window~="windup" and p.window~="slam" then return Flow.next end
    e.eta=p.left
    if p.window=="slam" and p.left>.65 and o.drawn and math.abs(o.bearing_deg or 180)<90
        and not p.ready and o.aim_bearing_deg and (o.aim_distance or 0)>5.5
        and not c.evaded and t>=c.next_input and not o.slinger_aim_active and not o.hit_forecast then
        -- Keep lateral motion and the next roll. Turning the camera here
        -- must not issue a long Y chain out of 341.
        d.face_after_step=math.max(-18,math.min(18,o.aim_bearing_deg*.56))
    end
    if not p.ready or not p.cancel or not p.contact or p.left<p.cancel+.10
        or (o.stamina_ratio or 0)<.43 or (o.health_ratio or 0)<.52 then return Flow.next end
    if p.next=="draw" and (h=="cRun" or h=="cDash") and o.drawn==false
        and math.abs(o.aim_bearing_deg or 180)<=22 and (o.aim_height or 99)<=2.8 then
        p.open,p.early=true,true
        return
    end
    return Flow.next
end

-- An input throttle for movement is not an animation lock. Use an
-- observed transition to let an available opening cancel that throttle.
function I.resume(c,o,t,ctx,d)
    local p=ctx.offense
    if not p then return end
    local e=d.interaction
    if (e and not p.open) or o.storm or o.ground_escape or o.beam_risk or c.tackle_setup
        or c.block_carry or c.offset_cast or c.charge_until or Evidence.hold(o.exchange)
        or Evidence.changing(o.enemy_intent) then return end
    local opening=p.open or p.window=="stagger" or p.window=="topple"
    if not (p.from or opening) then return end
    local h=c.hunter_move
    if not (mobile[h] and o.move_action_enabled or h=="cGuardReaction_Tech" and o.just_guard_action
        and o.hunter_motion_id==129 and (o.hunter_action_frame or 0)>=10
        or h=="cGuardReaction_TechMiddle" and o.just_guard_action and o.hunter_motion_id==131
        and (o.hunter_action_frame or 0)>=16 or Hunter.slash_chain[h] and Hunter.input_ready(o,h,GS.chain(o,h)))
        then return end
    if opening then
        ctx.prepare=nil
        if ctx.plan then ctx.plan.prepare=nil end
    end
    if not p.ready then return end
    if movement[c.last_input] and c.next_input>t then
        p.resumed=c.last_input
        c.next_input=t
    end
    if p.from=="guard" and (o.just_guard_action or not o.guard_active) then
        c.guard_until=nil
    end
end

-- A failed counter may still coincide with an ordinary stagger.
-- Special follow-up evidence is required by Offset.observe. It must
-- not lock *every* native exit after that follow-up becomes unavailable.
function I.after_counter(c,o,t,ctx)
    local p,x,h=ctx.offense,o.exchange,ctx.hunter_move
    if not p or not p.open or not x or x.reserve or (x.frames or 0)<39
        or not (x.stage=="topple" or x.stage=="stagger" or x.stage=="recovery")
        or o.hunter_motion_bank_id~=20 or not o.drawn or o.guard_active or o.slinger_aim_active
        or o.gs_sensor_error or o.ground_events or o.beam_events or o.storm or o.ground_escape
        or o.beam_risk or o.body_attack_read_error or (o.body_attack_shapes or 0)>0
        or c.offset_cast or c.charge_until or c.block_carry or c.tackle_setup
        or Evidence.changing(o.enemy_intent) or Evidence.hold(x) or (o.health_ratio or 0)<.32 then return end
    local medium=h=="cParrySlashHitM" and o.hunter_motion_id==480
    local chase=h=="cCloseSlash" and o.hunter_motion_id==483
    if not (medium or chase) or medium and (c.offset_probe and c.offset_probe.ok
        or o.offset_response and o.offset_response.proof) then return end
    local f=o.hunter_action_frame
    if not f or o.aim_candidate_uid~=o.target_unique_index or (o.aim_age or 1)>.18 or o.aim_age<0 then return end
    if p.ready and ctx.strike and Finishers.in_range(o) and x.frames>=74 then
        local i,why=Finishers.step(c,o,t,h,ctx.move,ctx.strike,x.frames)
        if why then return i,why end
    end
    if not medium or p.ready or not o.move_action_enabled or (c.next_input or 0)>t
        or not o.aim_distance or o.aim_distance<4.4 or o.aim_distance>13
        or math.abs(o.aim_bearing_deg or 180)>58 or not o.bearing_deg then return end
    local step=Hunter.gs_window(o,h,"step")
    if not step or f<step[2] or f>step[3] then return end
    local yaw=o.aim_bearing_deg
    p.goal="step_out"
    return c:emit(t,.09,"approach","step out of offset reaction into stagger",
        {duration=.145,sprint=false,face_step=true,move_yaw=yaw,
         steer_degrees=math.max(-18,math.min(18,yaw*.56)),offset_exit=true})
end

function I.record(c,o,t,ctx,i)
    local p=ctx.offense
    if not p then return end
    local a=i and i.action
    local e=ctx.interaction
    if utility[a] and not (i.close_route or i.wing_draw) then
        o.interaction=e or {source=o.roar_frames_left and "roar" or "response"}
        o.interaction.action=a
    elseif e and ctx.response and not attack[a] and not p.open then
        o.interaction=e
        e.action=a or "hold"
    end
    if attack[a] then c.combat_return=nil end
end

return I
