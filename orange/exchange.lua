local ItemBusy=require("orange.policy.items").busy
local Attention=require("orange.rey_target")
-- Great Sword exchanges for the solo 450/EM0156 King run. Separates
-- anticipation, real facing, input windows, and confirmed recovery.
local Windows=require("orange.gs_windows")
local Reach=require("orange.reachability")
local Ground=require("orange.discharge")
local Plan=require("orange.gs_planner")
local X={}
local Evidence=require("orange.policy.evidence")
local dirs={"forward","forward_right","right","back_right","back","back_left","left","forward_left"}
local function sector(yaw)return math.floor((yaw+22.5)/45)%8 end
local function direction(yaw)return dirs[sector(yaw)+1] end
local function clamp(n,lo,hi)return math.min(hi,math.max(lo,n)) end
local function angle(n)return (n+180)%360-180 end
local function pilot(o)
    return Attention.assigned(o) and o.target_profile=="rey_dau" and o.target_id==23 and o.target_legendary==2
        and o.target_found and o.target_object_address and o.target_unique_index and o.weapon_type==0
        and o.rey_tempo and o.mounted==false and o.in_combat~=false and o.player_position
        and not (o.prone or o.damage_action or o.wakeup or o.loading or o.ending or o.result)
end
local function switch(o)
    local q=o.enemy_intent
    return q and (q.change_requested or q.next_name or q.end_requested or q.end_trigger)
end
local function clean(o)
    local q=o.hit_forecast
    return not (o.ground_escape or o.storm or o.ground_sensor_error or o.body_attack_read_error or o.rail_escape
        or o.beam_risk and (o.beam_risk.gap or 0)<3 or o.rey_spark_frame or ItemBusy(o)
        or (o.body_attack_shapes or 0)>0 or (o.body_attack_distance or 99)<5 or switch(o)
        or q and q.uid==o.target_unique_index and (q.entry or q.eta or q.state=="intersecting"))
end
local precise={cGuardReaction_Tech=129,cGuardReaction_TechMiddle=131}
local walking={cMove=true,cMoveStop=true,cIdle=true,cRun=true,cDash=true,cRunStop=true,cDashStop=true,
    cWalk=true,cWalkStop=true,cAimIdle=true,cAimWalk=true,cAimWalkStop=true,cAttackToWalk=true,
    cAttackToWalkLater=true,cCloseMove=true,cGuardEnd=true,cDodgeToRun=true,cDodgeToDash=true}
local drawing={cRun=true,cDash=true,cMove=true,cMoveStop=true,cIdle=true,cWalk=true,cRunStop=true,cDashStop=true}
-- Clip 3/79 has an authored slow middle. Attack tempo (including
-- enrage) does not describe this reaction. Estimate the remaining time
-- from the current frame, not from the moment that we first noticed it.
-- Conservative rates for 0..110, 110..210 and 210..330 respectively.
function X.critical_left(f)
    if type(f)~="number" or f<0 then return end
    return 60*(math.max(0,110-f)/46+math.max(0,210-math.max(110,f))/33
        +math.max(0,330-math.max(210,f))/52)
end
local function budget(o,m,recovery)
    local i,b,f=o.motion_id,o.motion_bank_id,o.action_frame
    local frames,stage=recovery,"recovery"
    -- For the grounded swing, 2/96 may end as early as 170, unlike
    -- its airborne counterpart. Never borrow the airborne tail.
    if m=="cBladeSwing" and b==2 and (i==96 or i==99) and f>=125 then
        frames=math.min(168-f,frames or 0)
    elseif m=="cRoar" and b==4 and i==1 and f>=129 then frames,stage=282-f,"roar"
    elseif m=="cRoarShort" and b==4 and (i==63 or i==64) and f>=47 then frames,stage=178-f,"roar"
    elseif m=="cRoarFly" and b==4 and i==101 and f>=98 then frames,stage=270-f,"roar"
    elseif m=="cDamageCriticalHit" and b==3 and i==79 then
        return X.critical_left(f),"stagger"
    elseif m=="cDamageMax" and b==3 and i>=6 and i<=11 then frames,stage=200-f,"stagger"
    elseif m=="cDamageMin" and b==3 and (i==1 or i==2) then frames,stage=144-f,"stagger"
    elseif m=="cTailSlam" and b==2 and (i==256 or i==257) and f>=128 then
        -- A cleared pulse can free the blade before the older f154
        -- recovery marker. The remaining tail animation is short even
        -- if no further current is near the player.
        frames,stage=math.min(269-f,frames or 269-f),"tail_end"
    elseif m=="cTailSwing" and b==2 and (i==187 or i==188) and f>=235 then
        -- The second physical arc ends at 225 and the clip at 361.
        frames,stage=350-f,"tail_end"
    elseif (m=="cToBladeGlideFromGroundToGroundAttack" or m=="cBladeGlideToGround"
        or m=="cBladeGlideFromGlideToGround") and b==2 then
        -- RCOL 0 and 7 run through f48 on 151/152. Check every live
        -- volume before taking the inside line on the landing.
        if (i==151 or i==152) and f>=56 then frames,stage=60-f+78,"landing"
        elseif i==153 or i==154 then frames,stage=78-f,"landing" end
    elseif m=="cRailgun" and b==50 and (i==151 or i==152) and f<=53 then
        local tree=(o.motion_leaf or {}).tree_end
        if tree and tree>=68 and tree<=100 then frames,stage=math.min(77,tree)-f+105,"windup" end
    elseif m=="cBladeSwingFly" and b==50 and (i==183 or i==184) and f<=32 then
        frames,stage=46-f+72+8,"windup"
    elseif m=="cBladeSlam" and b==50 and (i==315 or i==316) then
        local last=(o.motion_leaf or {}).tree_end
        if last and last>=114 and last<=141 then frames,stage=last-f,"slam" end
    elseif (m=="cHookLeftWing" or m=="cHookRightWing") and b==2 and (i==225 or i==226) and f>=45 then
        local p=o.rey_forecast
        if p and p.family=="hook" and p.prev=="hook" then frames,stage=76-f,"return_hook" end
    end
    return frames and math.max(0,frames*60/o.rey_tempo.rate),stage
end

-- Only time a full topple if we saw the *entry*, not one of the
-- identical 15/18 loops. A fresh transition or missing target ends it.
function X.topple(c,o,t,m)
    local b,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    if c.config and c.config.input_backend=="gamepad" and pilot(o) and m=="cToDamageFallDown"
        and b==3 and f and not switch(o) then
        -- 7d5a01 L3780: 3/100 -> repeated 3/15 -> 3/16 took 9.57s.
        -- Timestamp the fall, not a loop. Flight alone is never a knockdown.
        local q=c.topple
        if not q or not q.fall or q.uid~=o.target_unique_index or q.owner~=o.target_object_address
            or q.serial~=o.rey_tempo.serial or t<q.at or t-q.at>.42 then
            c.topple=nil
            if i~=100 or f>30 or not (o.enemy_state and o.enemy_state.flash_active) then return end
            q={fall=true,uid=o.target_unique_index,owner=o.target_object_address,serial=o.rey_tempo.serial,
                finish=t+9.32-f/63,at=t}
            c.topple=q
        end
        if (i~=100 and i~=15 and i~=16) or t>=q.finish then c.topple=nil;return end
        q.at=t
        local left=(q.finish-t)*60
        if i==16 then left=math.min(left,60-f) end
        return math.max(1,left)
    end
    if c.config and c.config.input_backend=="gamepad" and pilot(o) and m=="cDamageTrapIvy"
        and b==3 and f and (i==49 or i==50) and not switch(o) then
        -- 96af2f: three full holds outlasted the ivy trap, and only
        -- the small opening hit of the true slash connected. Time from
        -- entry, never extend on repetition of the trap's loop.
        local q=c.topple
        if not q or not q.ivy or q.uid~=o.target_unique_index or q.owner~=o.target_object_address
            or t<q.at or t-q.at>.42 then
            c.topple=nil
            if i~=49 or f>32 then return end
            q={ivy=true,uid=o.target_unique_index,owner=o.target_object_address,finish=t+9.15-f/63}
            c.topple=q
        end
        q.at=t
        return math.max(1,(q.finish-t)*60)
    end
    if not pilot(o) or m~="cDamageDown" or b~=3 or not f or switch(o) or not i or i<14 or i>19 then
        c.topple=nil;return
    end
    local s=c.topple
    if not s or s.ivy or s.fall or s.uid~=o.target_unique_index or s.owner~=o.target_object_address or t<s.at or t-s.at>.42
        or s.serial~=o.rey_tempo.serial then
        c.topple=nil
        if (i~=14 and i~=17) or f>20 then return end
        s={uid=o.target_unique_index,owner=o.target_object_address,serial=o.rey_tempo.serial,
            finish=t+9.72-f/63,id=i}
        c.topple=s
    end
    if i<s.id or i>s.id+2 then c.topple=nil;return end
    s.at=t
    local left=(s.finish-t)*60
    if i==16 or i==19 then left=math.min(left,60-f) end
    return math.max(1,left)
end

-- d1bf55 L4438. A head turn passed through 341 while the true
-- charge route stayed open. A tap still produced 326, but at level 2
-- with over eight seconds of knockdown left at the input. Require
-- both the actual preceding 237 action and the live spirit bit.
function X.charge_link(c,o,h,left)
    local x=o.exchange
    if not (c.config and c.config.input_backend=="gamepad") or not pilot(o) or not x
        or not left or left<275 or x.stage~="topple" or x.link~="spirit"
        or x.from~="cStrongVerticalSlash" or h~="cAttackToWalk" or c.before_hunter~="cStrongVerticalSlash"
        or o.hunter_motion_bank_id~=20 or o.hunter_motion_id~=341 or not o.hunter_action_frame
        or o.hunter_action_frame<0 or o.hunter_action_frame>49 or not o.drawn or o.gs_sensor_error
        or not o.gs_flags or not clean(o) or o.ground_events or o.beam_events or c.offset_cast
        or not (o.aim_decision and o.aim_decision.ready and o.aim_decision.selected=="head")
        or (o.head_age or 1)>.15 or (o.head_distance or 99)>5.85 or math.abs(o.head_bearing_deg or 180)>40
        or math.abs(o.head_facing_bearing_deg or 180)>32 or (o.health_ratio or 0)<.37 then return end
    local bit=Plan.measured(o,"spirit")
    if bit and bit.open then return "cSpiritCharge" end
end

function X.charge(c,o,h,left)
    -- Running cut ~0.7s, plain strong ~2.0s, true *last* hit ~3.64s.
    -- With room for the full path, spend the extra hold on the final hit.
    -- With room for two cuts only, put the hold on the second one.
    if c.charge_until then return left>=55 end
    if X.charge_link(c,o,h,left) then return true end
    local route=Plan.chain(o,h)
    -- 7d5a01/a8f64d: a quick 326 still reached LV2 and needed
    -- 3.63..3.67s for the last hit. Spend the extra ~0.4s at the head
    -- with enough guaranteed time, never on a distant flapping wing.
    if c.config and c.config.input_backend=="gamepad" and o.exchange and o.exchange.stage=="topple"
        and route=="spirit" and left>=250
        and (o.head_age or 1)<.15 and (o.head_distance or 99)<=5.5
        and math.abs(o.head_bearing_deg or 180)<32 and not o.ground_events and clean(o) then return true end
    if route=="spirit" then return left>=265 end
    if Plan.slash_chain[h] then return left>=194 and left<334 end
    return left>=172 and left<244
end

function X.draw_budget(o,recovery)
    local x=o.exchange
    if x and x.frames and (x.stage=="roar" or x.stage=="stagger" or x.stage=="landing"
        or x.stage=="windup" and x.frames>=108) and clean(o) and not o.ground_events
        and not o.beam_events and not x.reserve and (o.health_ratio or 0)>=.5 then
        return x.frames
    end
    return recovery
end

function X.observe(c,o,t,m,h,recovery)
    o.exchange=nil
    if not pilot(o) or not m or not h or m:find("Sleep",1,true)
        or (o.distance or 99)>32 or c.wake.run or h:find("^cBattleRide") then c.pivot=nil;return end
    local f,stage=budget(o,m,recovery)
    if stage=="stagger" and Evidence.changing(o.enemy_intent) then f=0 end
    if c.topple and (m=="cDamageDown" or m=="cDamageTrapIvy" or m=="cToDamageFallDown") and recovery then
        f,stage=recovery,"topple"
    end
    local p=o.rey_forecast
    local x={move=m,stage=f and stage or nil,frames=f,from=c.before_hunter}
    if o.rey_selection then x.row_hint=o.rey_selection.next end
    if precise[h] and precise[h]==o.hunter_motion_id and o.hunter_motion_bank_id==20 then
        local w=Windows[h][o.hunter_motion_id].charge
        local hf=o.hunter_action_frame
        if hf and w then
            x.riposte=hf>=w[1] and hf<=w[3]
            x.pre,x.start=w[1],w[2]
        end
    end
    x.reserve,x.advice=Evidence.reserve(p)
    if m=="cTailSwing" and o.motion_bank_id==2 and (o.motion_id==187 or o.motion_id==188)
        and o.action_frame<=222 then x.reserve="second_tail" end
    if h=="cAttackToWalk" or h=="cAttackToWalkLater" then
        if o.hunter_motion_id==341 and (o.hunter_action_frame or 99)<=55 then
            x.link=c.before_hunter=="cStrongVerticalSlash" and "spirit" or c.before_hunter=="cVerticalSlash" and "strong" or nil
        elseif o.hunter_motion_id==345 and o.hunter_motion_bank_id==20 and c.before_hunter=="cParrySlashHitM"
            and (o.hunter_action_frame or 99)<=82 then
            local spirit=Plan.measured(o,"spirit")
            if spirit and spirit.index==24 and spirit.open then x.link="spirit" end
        elseif o.hunter_motion_id==346 and precise[c.before_hunter] then x.link="guard_cut" end
    end
    o.exchange=x
end

-- Use the distant part of the windup to gain distance obliquely. Never
-- spend the last reaction beat on turning or starting a sheathe. The
-- destination is resampled every input and never counts as a clear hit.
function X.close_early(c,o,t,m)
    local x=o.exchange
    if not x or not walking[c.hunter_move] or not o.move_action_enabled or o.drawn~=false
        or not clean(o) or o.guard_active or not o.bearing_deg or (o.stamina_ratio or 0)<.27
        or o.distance>33 or o.distance<9.8 or (o.health_ratio or 0)<.50 or o.ground_events
        or c.charge_until or c.tackle_setup or c.offset_cast or (c.guard_until or 0)>t then return end
    local b,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    local reason
    if b==50 then
        if m=="cRailgun" and (i==151 or i==152) then reason="ground_beam"
        elseif m=="cToRailgunAttack" and i>=163 and i<=166 and f<50 then reason="ground_beam"
        elseif m=="cToRailgunFly" and i>=169 and i<=172 and f<39 then reason="flight"
        elseif m=="cRailgunMiddle" and (i==246 or i==247) and f<33 then reason="middle"
        elseif m=="cBladeSlam" and (i==315 or i==316) and f<52 then reason="slam"
        elseif m=="cBladeSwingFly" and (i==183 or i==184) and f<49 then reason="windup" end
    elseif x.reserve=="wing" and m=="cRailgunPetitFly" and b==2 and (i==138 or i==139) and f>=14 then
        reason="wing_follow"
    end
    if not reason then return end
    -- Move on the hunter's own side of the muzzle, away from its axis.
    local hand=c.escape_side or c.side
    local d=o.distance>=19 and 39 or o.distance>=13 and 48 or 60
    local side=(o.head_axis_signed or 0)
    if (o.head_age or 9)<.14 and math.abs(side)>1 and (o.head_axis_along or 0)>0 then
        local a=angle(o.head_bearing_deg or o.bearing_deg)
        local delta=angle(o.bearing_deg-a)
        if math.abs(delta)>4 and math.abs(delta)<85 then hand=delta<0 and "left" or "right" end
    end
    local toward=(hand=="left" and -1 or 1)*d
    local yaw=o.bearing_deg+toward
    x.position=reason
    return c:emit(t,.11,"approach","run in on a long tell",{direction=direction(yaw),move_yaw=yaw,
        duration=.201,steer_degrees=clamp(o.bearing_deg*.35,-16,16),sprint=true})
end

function X.shoulder(c,o,t,h,part)
    local x=o.exchange
    if not x or not x.frames or x.frames<90 or not part or not part.reachable or not clean(o)
        or not o.drawn or not o.gs_flags or x.reserve or o.ground_events or o.beam_events
        or not (x.stage=="recovery" or x.stage=="stagger" or x.stage=="topple" or x.stage=="roar")
        or o.hunter_motion_bank_id~=20 or not Plan.roll(h,o.hunter_motion_id)
        or o.hunter_motion_id==63 or (o.hunter_action_frame or 0)<15
        or c.charge_until or c.offset_cast or c.tackle_setup or (c.guard_until or 0)>t
        or c.roll_entry==c.hunter_since or (o.health_ratio or 0)<.45 or (o.stamina_ratio or 0)<.31
        or (o.aim_age or 1)>.18 or part.height>2.65 or part.distance>5.25
        or part.forward<.8 or math.abs(part.lateral)>1.95 then return end
    local delay,route=Plan.shoulder(o,h)
    if route~="roll_tackle" or not delay or not Ground.commit(o,t,"cut",delay/60) then return end
    c.roll_entry=c.hunter_since
    x.press,o.gs_route,o.tackle_lead_frames="roll_in",route,delay
    return c:emit(t,.176,"tackle","carry roll into opening",{tackle_source=route,duration=.11})
end

-- Called only after body, shell and guard routes have had their turn.
-- A shot against the Palico is not by itself authorisation to swing.
function X.press(c,o,t,m,shot,close,near,eta,ground,spark)
    local x=o.exchange
    if not x or not x.frames or close or shot or near or ground or spark or eta and eta<=.45
        or not clean(o) or c.charge_until or c.offset_cast or c.tackle_setup or c.armor_hold and c.armor_hold==c.hunter_since
        or (o.aim_age or 1)>.18 or (o.health_ratio or 0)<.5 then return end
    local ready=o.aim_decision and o.aim_decision.ready
    local h=c.hunter_move
    local draw=o.drawn==false and drawing[h] and o.move_action_enabled==true
    local f=x.frames
    if x.stage=="landing" and f>=12 and (not ready or draw or f>=58) then
        x.press="follow_landing"
    elseif x.stage=="windup" and draw and f>=104 and ready and (o.stamina_ratio or 0)>=.35
        and (o.aim_decision.distance or 99)<=5.1 and math.abs(o.aim_decision.relative or 180)<=28
        and Ground.commit(o,t,"cut",0) then
        x.press="draw_before_contact"
    elseif x.stage=="return_hook" and draw and ready and f>=18 and (o.aim_decision.distance or 99)<=4.1
        and (o.health_ratio or 0)>=.65 and not o.ground_events then
        x.press="draw_after_pair"
    end
    if x.press then
        o.pressure={mode="press",reason=x.press,ready=ready or false}
        return true
    end
end

-- Common end-of-retarget keys, matched by class AND tree. A warning,
-- an aim point or a stale ray alone can never release an evasion.
local locks={cToRailgunAttack={163,166,101,111},cToRailgunFly={169,172,90,107},
    cToRailgunBackStepAttack={274,277,47,78},cRailgunMiddle={246,247,75,101}}
function X.rail(c,o,t,m,near,ground,spark)
    local x,l,e=o.exchange,locks[m],o.beam_risk
    if not x or not l or o.motion_bank_id~=50 or o.motion_id<l[1] or o.motion_id>l[2] then return end
    x.tracking=o.action_frame<l[3]
    x.fire_in=(l[4]-o.action_frame)/o.rey_tempo.rate
    if x.tracking or x.fire_in<-.18 or x.fire_in>.35 or near or ground or spark or not e
        or e.stage=="impact" or (e.source~="transformed" and e.source~="terrain")
        or e.gap<5.5 or e.age>.45 or e.mounted or e.sector or not o.bearing_deg or not clean(o)
        or o.ground_events or not o.head_axis_offset or o.head_axis_offset<5 or (o.head_age or 1)>.15
        or (o.health_ratio or 0)<.55 or o.distance>22 or c.charge_until or c.offset_cast
        or c.tackle_setup or (c.guard_until or 0)>t or not o.move_action_enabled
        or not walking[c.hunter_move] then c.clear_ray=nil;return end
    local prev=c.clear_ray
    c.clear_ray={uid=o.target_unique_index,serial=o.rey_tempo.serial,id=e.id,at=t,gap=e.gap}
    if not prev or prev.uid~=o.target_unique_index or prev.serial~=o.rey_tempo.serial
        or prev.id~=e.id or t<=prev.at or t-prev.at>.16 or e.gap<prev.gap-.55 then return end
    x.position="locked_flank"
    if t<c.next_input then return nil,"follow clear side of committed beam" end
    local yaw=o.bearing_deg
    return c:emit(t,.089,"approach","close on measured beam flank",{direction=direction(yaw),move_yaw=yaw,
        duration=.145,steer_degrees=clamp(yaw*.48,-18,18),sprint=o.drawn==false and (o.stamina_ratio or 0)>.28})
end

-- First wing hook / turning bite: orient toward the next contact rather
-- than tapping a slow charge. Keep the blade out for the counter.
function X.face(c,o,t,m)
    local x=o.exchange
    if not x or not o.drawn or o.distance>10 or not o.bearing_deg or not o.facing_bearing_deg
        or not clean(o) or o.guard_active or c.charge_until or c.offset_cast or c.tackle_setup
        or (c.guard_until or 0)>t or (o.stamina_ratio or 0)<.26 or o.ground_events
        or (o.health_ratio or 0)<.35 then return end
    local h=c.hunter_move
    if not (walking[h] or h=="cVerticalSlash" and (o.hunter_action_frame or 0)>=61)
        or not (m=="cHookLeftWing" or m=="cHookRightWing" or m=="cHook") then return end
    local b,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    if not (b==50 and i>=261 and i<=266 or b==2 and (i==225 or i==226) and f<=13) then return end
    -- dc59b0 912.12..913.12 shifted from +4 to +88 degrees during a
    -- full second of strafing left. Preserve the actual blade direction.
    if math.abs(o.facing_bearing_deg)>108 or (Attention.player(o)==false and o.distance>6) then return end
    x.position="hook_front"
    if math.abs(o.facing_bearing_deg)<=20 and o.distance<=6.6 then
        if c.last_input=="strafe" and c.last_input_at and t-c.last_input_at<.41 then
            return c:emit(t,.05,"release","stop turning away from wing hook")
        end
        return nil,"keep blade facing wing hook"
    end
    local yaw=o.bearing_deg
    return c:emit(t,.075,"approach","face incoming hook with drawn blade",
        {duration=.125,direction=direction(yaw),move_yaw=yaw,steer_degrees=clamp(yaw*.45,-18,18)})
end

function X.reserve(c,o,t)
    local x=o.exchange
    local p=x and x.reserve
    if x and x.row_hint=="jab" and x.move=="cDash" and o.drawn and o.distance>=5 and o.distance<=17
        and math.abs(o.facing_bearing_deg or 0)>23 and o.bearing_deg and o.move_action_enabled
        and walking[c.hunter_move] and not o.guard_active and not o.ground_events and clean(o)
        and (o.health_ratio or 0)>.45 and t>=c.next_input and not c.charge_until then
        x.position="face_thrust"
        return c:emit(t,.074,"approach","face prospective thrust after dash",
            {duration=.125,direction=direction(o.bearing_deg),move_yaw=o.bearing_deg,steer_degrees=clamp(o.bearing_deg*.4,-15,15)})
    end
    if x and x.stage=="landing" and (x.row_hint=="pass" or x.row_hint=="beam" or x.row_hint=="middle")
        and o.distance>=10 and o.distance<=29 and o.drawn==false and not o.guard_active
        and walking[c.hunter_move] and o.move_action_enabled and clean(o) and not o.ground_events
        and not o.beam_events and not c.offset_cast and not c.charge_until and not c.tackle_setup
        and t>=c.next_input and (o.stamina_ratio or 0)>.26 and (o.health_ratio or 0)>.48
        and o.bearing_deg and not (o.aim_decision and o.aim_decision.ready) then
        local side=(c.escape_side or c.side)=="left" and -1 or 1
        local yaw=o.bearing_deg+side*(x.row_hint=="pass" and 49 or 31)
        x.position="prepare_"..x.row_hint
        return c:emit(t,.106,"approach","intercept from the observed table flank",
            {direction=direction(yaw),move_yaw=yaw,sprint=true,duration=.18,steer_degrees=clamp(o.bearing_deg*.4,-17,17)})
    end
    if not p or p=="slam_or_rail" or not clean(o) or (o.health_ratio or 0)<.40 or c.charge_until or c.offset_cast or c.tackle_setup
        or not walking[c.hunter_move] or not o.move_action_enabled or t<c.next_input or not o.bearing_deg
        or (c.guard_until and t<c.guard_until) or (o.stamina_ratio or 0)<.22 then return end
    local i,b,f=o.motion_id,o.motion_bank_id,o.action_frame
    local allowed=b==2 and ((p=="opposite_hook" and (i==225 or i==226) and f>=49 and f<=78)
        or (p=="short_rail" and (i==128 or i==129) and f>=41 and f<=94)
        or ((p=="glide" or p=="short_rail") and (i==301 or i==302) and f>=22 and f<=56))
        or b==50 and (i==246 or i==247) and f>=135 and f<=170 and (p=="second_rail" or p=="short_rail")
    if not allowed or o.ground_events or o.beam_events then return end
    local yaw=o.bearing_deg
    local tangent=c.escape_side or c.side
    local turn=tangent=="left" and -1 or 1
    if p=="opposite_hook" then
        if o.distance<=4.3 and math.abs(o.facing_bearing_deg or 180)<=42 then return nil,"hold line for opposite wing hook" end
    elseif p=="short_rail" then yaw=yaw+turn*(o.distance<10 and 108 or 78)
    else yaw=yaw+turn*(o.distance>14 and 36 or 65) end
    x.position=p
    return c:emit(t,.098,"approach","position for "..p,{duration=.174,direction=direction(yaw),move_yaw=yaw,
        steer_degrees=clamp(o.bearing_deg*.45,-17,17),sprint=p=="second_rail" and o.drawn==false and o.distance>=14})
end

-- Attack/charge here would supersede an R hold. Check after all existing
-- block / dodge / shoulder / focus-strike decisions, immediately before LMB.
function X.before_attack(c,o,t,h)
    local x=o.exchange
    if not x then return end
    -- The weak-point flag lingers past f330. The next ordinary cut
    -- needs more than a second to recover. Face the next action first.
    if o.quest_asset_id=="650002" and x.stage=="stagger" and x.move=="cDamageCriticalHit"
        and o.motion_bank_id==3 and o.motion_id==79 and (x.frames or 999)<=13
        and o.drawn and walking[h] and o.move_action_enabled and not x.link then
        x.block="critical_exit"
        return "read the next move at the end of the wound stagger"
    end
    -- 7ae5c2: even Y at f1 of the short roar left 248 at f154
    -- when the returning wing connected. Its roll unlock is f167.
    if o.quest_asset_id=="650002" and x.move=="cRoarShort" and o.motion_bank_id==4
        and (o.motion_id==63 or o.motion_id==64) and not o.weak_damage_action
        and (h=="cStrongVerticalSlash" or x.link=="spirit"
             or h=="cTackle" and Plan.chain(o,h)=="spirit") then
        x.block="short_roar_spirit"
        return "leave true charge cancel free after short roar"
    end
    -- A primary tap from a precision guard is a slow 335 charge. If the
    -- physical move is already ending, retain the next live defense
    -- instead of spending the whole next wind-up on that transition.
    if o.quest_asset_id=="650002" and precise[h] and precise[h]==o.hunter_motion_id
        and o.hunter_motion_bank_id==20 and not o.weak_damage_action and not x.frames then
        local e=o.enemy_intent
        if e and (e.end_trigger or e.end_requested or e.change_requested or e.next_name) then
            x.block="counter_at_transition"
            return "keep guard exit free at a confirmed action change"
        end
        if x.move=="cTurningBite" and o.motion_bank_id==2 and (o.motion_id==128 or o.motion_id==129)
            and o.action_frame and (o.distance or 99)<11 and o.rey_tempo then
            -- 335 ends near f62. The next roll actually starts at 213
            -- f54, not its f39 pre-input. Leave six frames for delivery.
            -- Compare with the short burst's nominal wind-up at the
            -- current enemy rate. This does not issue a predictive guard.
            local rate=math.max(55,math.min(90,o.rey_tempo.rate or 63))
            local available=(math.max(0,100-o.action_frame)+119)*60/rate
            local needed=Windows.cCharge[335].tackle[2]+Windows.cVerticalSlash[213].dodge[2]+6
            if available<needed then
                x.block,x.cancel_room="late_bite_counter",available-needed
                return "keep the next cancel after a late bite guard"
            end
        end
    end
    -- The initial sunbathing-exit tree ended at f280..286 when not
    -- interrupted. In a8f64d, f173 Y led to f151 of 248 with only 13.7
    -- roar frames left: the f167 roll never activated.
    if c.config and c.config.input_backend=="gamepad" and Attention.assigned(o)
        and o.target_id==23 and o.target_legendary==2 and o.in_combat and o.drawn
        and (o.hit_count or 99)<6 and not o.weak_damage_action
        and (h=="cStrongVerticalSlash" or x.link=="spirit" or h=="cTackle" and Plan.chain(o,h)=="spirit")
        and ((x.move=="cToSunbathingEnd" and o.motion_bank_id==4 and o.motion_id==7
             and (o.action_frame or 0)>110) or (x.move=="cTurnQuick" and o.motion_bank_id==50
                and (o.motion_id==39 or o.motion_id==40))) then
        x.block="opening_roar"
        return "save charge cancel for the opening roar"
    end
    if c.config and c.config.input_backend=="gamepad" and not o.weak_damage_action and
        ((h=="cStrongVerticalSlash" or x.link=="spirit") and o.target_airborne
            and x.move=="cDamageMinFly" and o.motion_bank_id==3 and o.motion_id==92
         or h=="cPenetrateSlashHighHitWeakGround" and o.hunter_motion_id==537
            and (o.hunter_action_frame or 999)<=168 and x.move=="cRoarShort") then
        x.block="short_reaction"
        return "save true slash through brief reaction"
    end
    if c.config and c.config.input_backend=="gamepad"
        and (h=="cPenetrateSlashHighHitWeakGround" or h=="cPenetrateSlashHighHitFinish")
        and o.hunter_motion_bank_id==20 and o.hunter_motion_id==537
        and (o.hunter_action_frame or 999)<=168 and x.move=="cDamageCriticalHit"
        and o.motion_bank_id==3 and o.motion_id==79 and x.frames and x.frames<178 then
        x.block="stagger_ending"
        return "leave guard after late weak-point finish"
    end
    if c.config and c.config.input_backend=="gamepad" and (h=="cVerticalSlash" or x.link=="strong"
        or h=="cStrongVerticalSlash" or x.link=="spirit") and o.motion_bank_id==3
        and x.move=="cDamageLostTail" and o.motion_id==38 and (o.action_frame or 0)>=297 then
        -- L1147.57s, f330: Y chose a two-second strong cut; both
        -- observed clips ended by f354, before the middle shot.
        x.block="tail_recovery"
        return "save guard at end of tail sever"
    end
    local q=o.rey_forecast
    if q and q.source=="requested" and q.first=="jab" and (h=="cStrongVerticalSlash" or x.link=="spirit") then
        x.block="dash_link"
        return "reserve cancel before likely thrust"
    end
    if (h=="cSlidingSign" or h=="cSlidingFromSign") and (x.frames or 0)<232
        or h=="cSlidingSlash" and (x.frames or 0)<158 or h=="cSlidingSlash2"
        or h=="cSlidingSlash2Land" and (o.hunter_action_frame or 0)<51 then
        x.block="slide"
        return "preserve landing guard after slide"
    end
    if x.riposte==false and o.hunter_action_frame<x.pre then
        x.block="guard_pre"
        return "buffer counter at native guard window"
    end
    if Evidence.hold(x) then
        x.block="follow_up"
        return "reserve counter for predicted follow-up"
    end
    if (x.link=="strong" or h=="cVerticalSlash") and x.frames and x.frames<45
        and not o.weak_damage_action and (h~="cVerticalSlash" or o.hunter_motion_id==213) then
        -- 0f370c L497, 1356, 4421. Just before the next attack the
        -- same LMB routed via 20/341 into 321 and a locked strong cut.
        x.block="late_strong"
        return "keep guard after late vertical"
    end
    if x.link=="spirit" and (x.frames and x.frames<178 or not x.frames and x.reserve)
        and not o.weak_damage_action then
        x.block="spirit"
        return "leave true charge open for defense"
    end
    if x.press=="draw_before_contact" or x.stage=="slam" or x.stage=="windup" then
        -- A second, much longer charge is not a quick cut.
        if h=="cVerticalSlash" or h=="cStrongVerticalSlash" or h=="cTackle" or x.link then
            x.block="single"
            return "save guard after intercept"
        end
    end
end

-- L1979, L2089 and L2541 in a7c512. 26 / 27 may continue into
-- 151 / 152 without a new attack. Reread the moving volumes while
-- more than one full input interval and roll startup remain. Unlike a
-- sleeping timer, any invalid sample, new attack or overlap wins.
local function moving_pass(c,o,t,h,move,q,roll)
    -- The closest part can be a different slot than the approaching
    -- wing. A confirmed, unlocked focus-strike exit can wait for it.
    local pierce=h=="cPenetrateSlashHighHit" and o.hunter_motion_id==534
        and o.hunter_motion_bank_id==20 and (o.hunter_action_frame or 0)>=52
        and roll and roll.open and q and q.complete and q.flank
        and (q.entry or 0)>.2 and (q.eta or 0)>.19 and (q.danger_gap or 0)>6.5
        and (q.gap or 0)>4 and (o.body_attack_distance or 0)>4
    if not c.config or c.config.input_backend~="gamepad" or not pilot(o)
        or not o.rey_tempo.serial or o.motion_bank_id~=2 or not o.action_frame
        or not (move=="cToBladeGlideFromGroundToGroundAttack" or move=="cBladeGlideFromGlide"
            or move=="cBladeGlideFromGlideToGround")
        or not q or q.uid~=o.target_unique_index or q.source~="active" or q.state~="intercept"
        or not (q.danger_set==0 and q.total==23 and (o.motion_id==166 or o.motion_id==26)
            or q.danger_set==7 and q.total==24 and (o.motion_id==167 or o.motion_id==27))
        or q.tracks~=q.total or o.body_attack_set~=q.danger_set or q.overlap~=false
        or not q.age or q.age<0 or q.age>.046 or (q.entry or 0)<.17 or (q.eta or 0)<.16
        or not pierce and ((q.gap or 0)<4.9 or (q.danger_gap or 0)<5.1 or (o.body_attack_distance or 0)<5.25)
        or (q.closing_speed or 0)<15 or (o.stamina_ratio or 0)<.32
        or (o.guard_active or o.ground_escape or o.ground_events or o.rail_escape or o.storm
            or o.beam_risk or o.damage_action or o.rey_spark_frame or ItemBusy(o) or o.gs_sensor_error
            or o.body_attack_read_error or o.ground_sensor_error or switch(o)) then return end
    local running=o.drawn==false and o.move_action_enabled and
        (h=="cDash" or h=="cDashTurn" or h=="cRun" or h=="cRunTurn")
    local exit=o.drawn==true and roll and roll.open and o.hunter_motion_bank_id==20
        and (h=="cAttackToWalk" or h=="cAttackToWalkLater") and (o.hunter_action_frame or 0)>18
    if not (running or exit or pierce) then return end
    local last=c.glide_wait
    if last and last.uid==q.uid and last.serial==o.rey_tempo.serial and last.owner==o.target_object_address then
        if t<last.at or t-last.at>=.115 or not last.live or last.set~=q.danger_set then return end
    else
        c.glide_wait={uid=q.uid,serial=o.rey_tempo.serial,owner=o.target_object_address,
            at=t,set=q.danger_set,live=true}
    end
    c.deferred_roll={at=t,serial=o.rey_tempo.serial,set=q.danger_set}
    o.exchange.delay="passing_volume"
    return true
end

-- Delay at most one decision interval on other attacks. An early warning must not use
-- the entire ~.20 s invulnerable period before a moving volume arrives.
-- Locked swings and rolls have different startup costs and never wait.
function X.wait_roll(c,o,t,h,move,q)
    local x=o.exchange
    local roll=Plan.measured(o,"dodge")
    local mobile=o.move_action_enabled or roll and roll.open and o.cancel_pre_dodge
    if x and moving_pass(c,o,t,h,move,q,roll) then return true end
    local roll_exit=o.hunter_motion_bank_id==20 and Plan.roll(h,o.hunter_motion_id)
        and (o.hunter_action_frame or 0)>=42 and roll and roll.index==3 and (roll.open or roll.pre)
    -- A second roll at the end of a pass can carry a safe hunter back
    -- across the discharge trail. Keep the first exit for one sample
    -- while the complete set of tracked volumes is moving behind us.
    if x and roll_exit and mobile and q and q.source=="active" and pilot(o)
        and q.uid==o.target_unique_index and q.at==o.body_attack_at and q.at and t>=q.at and t-q.at<.06
        and o.motion_bank_id==2 and ((o.motion_id==151 and q.request==0) or (o.motion_id==152 and q.request==7))
        and (move=="cToBladeGlideFromGroundToGroundAttack" or move=="cBladeGlideFromGlideToGround"
            or move=="cBladeGlideToGround") and (o.action_frame or 0)>14
        and q.request==q.danger_set and q.request==o.body_attack_set and q.pairs==0
        and q.total==o.body_attack_shapes and q.tracks==q.total and (q.total or 0)>0
        and q.motion and not q.motion.weak and (q.motion.error or 1)<.5 and (q.horizon or 0)>.20
        and (q.gap or 0)>3.8 and (o.body_attack_distance or 0)>3.8
        and math.abs(o.facing_bearing_deg or 0)>115 and math.abs(q.angle or 0)>95
        and not (q.entry or q.eta or q.overlap or o.storm or o.ground_escape or o.rey_spark_frame
             or o.beam_risk or o.body_attack_read_error or o.ground_sensor_error or switch(o)) then
        x.delay="past_wing"
        return true
    end
    -- A joint preview starts when a collider can turn on, often well
    -- before it reaches the hunter. In db1b97 both invulnerability
    -- timers expired before the horn discharge and incoming wing.
    -- Defer one sample only, and never defer an active collision.
    if x and q and q.source=="joints" and q.uid==o.target_unique_index
        and c.config and c.config.input_backend=="gamepad" and pilot(o) and mobile
        and o.motion_bank_id==2 and o.rey_tempo.serial and o.drawn and o.gs_flags
        and not (o.storm or o.ground_escape or o.rey_spark_frame or o.beam_risk or o.guard_active
            or o.body_attack_read_error or o.ground_sensor_error or o.rail_escape or q.overlap)
        and (o.body_attack_shapes or 0)==0 and (q.age or 1)<.05 and (q.start or 0)>=.124
        and q.tracks==q.total and (q.total or 0)>0 and q.danger_set==q.request then
        local thrust=move=="cStungun" and (o.motion_id==78 or o.motion_id==79)
            and q.request==1 and (q.gap or 0)>3 and (q.stay or 0)>.36
            and not q.entry and not q.eta and (walking[h] or h=="cStrongVerticalSlash"
                and o.hunter_motion_id==237 and (o.hunter_action_frame or 0)>=70)
        local wing=(move=="cBladeSwing" or move=="cBladeSwingFly" or move=="cBladeSwingFromGlide")
            and (o.motion_id==95 or o.motion_id==98) and (o.action_frame or 99)<6 and walking[h]
            and q.request==5 and (q.gap or 0)>9 and (q.entry or 0)>=.14 and (q.eta or 0)>=.14
            and q.roll and q.roll.clear==false
        local old=c.deferred_roll
        if (thrust or wing) and not (old and old.serial==o.rey_tempo.serial and old.set==q.request
            and t>=old.at and t-old.at<.55) then
            c.deferred_roll={at=t,serial=o.rey_tempo.serial,set=q.request}
            x.delay=thrust and "thrust_release" or "wing_activation"
            return true
        end
    end
    -- a8f64d L1632 / L1744. The very first set-0 projection of the
    -- glide was still 6.9 / 11.6 m away. Pressing A immediately used
    -- the whole evade before motion 26 / 27 reached the player. Re-read
    -- once, keyed by the move rather than the changing 0 -> 7 request.
    if x and q and c.config and c.config.input_backend=="gamepad" and pilot(o)
        and o.drawn==false and o.move_action_enabled and (o.stamina_ratio or 0)>.35
        and not (o.ground_events or o.storm or o.ground_escape or o.rey_spark_frame or o.rail_escape
            or o.beam_risk or o.guard_active or ItemBusy(o) or o.body_attack_read_error
            or o.ground_sensor_error or switch(o))
        and o.motion_bank_id==2 and o.action_frame and o.rey_tempo.serial
        and q.uid==o.target_unique_index and q.danger_set==0 and q.total==23 and q.flank
        and q.overlap==false and q.age and q.age>=0 and q.age<.065
        and (q.entry or 0)>=.176 and (q.eta or 0)>=.175 and (q.closing_speed or 0)>=35
        and (q.gap or 0)>5.8 and (q.danger_gap or 0)>6.5 and (o.body_attack_distance or 99)>5.5
        and (walking[h] or h=="cDashTurn" or h=="cRunTurn"
            or h=="cWpMoveOff" and (o.hunter_action_frame or 0)>=55)
        and (o.motion_id==166 and move=="cBladeGlideFromGlideToGround"
             and o.action_frame>=6 and o.action_frame<16 and q.source=="joints"
             and q.state=="preview_risk" and q.tracks==23
          or o.motion_id==167 and move=="cBladeGlideFromGlide"
             and o.action_frame>=16 and o.action_frame<25 and q.source=="active"
             and q.state=="intercept" and (q.tracks or 0)>=15
             and o.body_attack_set==0 and (o.body_attack_distance or 0)>9 and q.gap>9) then
        local prev=c.glide_wait
        if prev and prev.serial==o.rey_tempo.serial and prev.uid==q.uid and prev.owner==o.target_object_address
            and t>=prev.at and t-prev.at<1 then return end
        c.glide_wait={at=t,serial=o.rey_tempo.serial,uid=q.uid,owner=o.target_object_address}
        c.deferred_roll={at=t,serial=o.rey_tempo.serial,set=q.danger_set}
        x.delay="glide_transition"
        return true
    end
    -- During both halves of 2/86,87 the clip is a loose prior.
    -- In 998c5a L463 the f66 dodge expired well before the f98 hit.
    -- Wait only with a live, complete, separated sample and an open
    -- dodge. A missed reading, a near pass, or a new field ends it.
    if x and q and q.uid==o.target_unique_index and q.source=="active" and q.complete and q.danger_set==2
        and q.tracks==q.total and (q.total or 0)>0 and not q.eta and not q.entry and not q.overlap
        and (q.lower or 0)>.53 and ((q.gap or 0)>2.75 and (o.body_attack_distance or 0)>2.75
            or q.motion and not q.motion.weak and (q.motion.error or 1)<.4
                and (q.lower or 0)>.75 and (q.stay or 0)>.75 and (q.continue or 0)>.75
                and (q.gap or 0)>.95 and (o.body_attack_distance or 0)>1.1)
        and o.motion_bank_id==2 and (o.motion_id==86 or o.motion_id==87)
        and move and move:match("Slash[LR]%a*Double") and o.action_frame and o.action_frame<83
        and (walking[h] or roll_exit and q.motion and not q.motion.weak and (q.motion.error or 1)<.5)
        and (o.move_action_enabled or roll and roll.open)
        and not (o.ground_events or o.storm or o.rey_spark_frame or switch(o) or o.damage_action or o.guard_active) then
        x.delay="outside_sweep"
        return true
    end
    if not x or not walking[h] or not mobile or o.guard_active or o.ground_escape
        or o.storm or o.rey_spark_frame or o.damage_action or o.beam_risk or not q
        or not q.entry or not q.eta or q.overlap or switch(o) or not o.gs_flags and o.drawn~=false
        or q.tracks~=q.total or (q.gap or 0)<2.1 or (q.danger_gap or 0)<2.35
        or (o.body_attack_distance or 9)<2.15 or o.motion_bank_id~=2 then return end
    local serial=o.rey_tempo.serial
    if c.deferred_roll and c.deferred_roll.serial==serial and c.deferred_roll.set==q.danger_set
        and t-c.deferred_roll.at>=0 and t-c.deferred_roll.at<.48 then return end
    local pass=q.source=="active" and q.state=="intercept" and q.entry>=.205 and q.eta>=.19
        and (q.danger_set==7 or q.danger_set==0 or q.danger_set==2)
    local tail=move=="cTailSlam" and q.source=="joints" and q.danger_set==8 and q.entry>=.13
        and (o.motion_id==256 or o.motion_id==257) and o.action_frame<=55 and (q.start or 0)>.095
    if not tail and not pass then return end
    c.deferred_roll={at=t,serial=serial,set=q.danger_set}
    x.delay=tail and "tail_joint" or "swept_body"
    return true
end

-- Dense passes may exceed the eight-way solver budget. Do not carry
-- the side-step from the windup into a roll that follows the blade.
-- Use only the near head-on corridor, never override a solved route.
function X.cross_pass(o,t,m,q)
    if not q or not q.route_limited or q.roll or q.source~="active" or q.state~="intercept"
        or q.uid~=o.target_unique_index or not o.exchange or not pilot(o) or not o.move_action_enabled
        or q.request~=q.danger_set or q.request~=o.body_attack_set or (q.request~=0 and q.request~=7)
        or o.motion_bank_id~=2 or (o.motion_id~=26 and o.motion_id~=27)
        or not (m=="cToBladeGlideFromGroundAttack" or m=="cToBladeGlideFromGroundToGroundAttack"
            or m=="cBladeGlideFromGlide" or m=="cBladeGlideFromGlideToGround")
        or q.overlap or not q.eta or q.eta<.045 or q.eta>.19 or (q.entry or 1)>.20
        or not q.at or t<q.at or t-q.at>.065 or q.flank or (q.closing_speed or 0)<25
        or not q.angle or not q.impact_angle or not o.bearing_deg or not o.facing_bearing_deg
        or math.abs(o.head_axis_signed or 99)>2.2 or (o.head_age or 1)>.16
        or o.ground_escape or o.storm or o.rail_escape or o.beam_risk or not o.target_position
        or o.body_attack_read_error or o.ground_sensor_error then return end
    local correction=angle(q.impact_angle-o.facing_bearing_deg)
    if math.abs(correction)>42 or math.abs(angle(q.angle-o.facing_bearing_deg))>38 then return end
    local yaw=o.bearing_deg+correction*.5
    if not Ground.pass_exit(o,t,sector(yaw)) then return end
    o.exchange.pass_roll={yaw=yaw,eta=q.eta,request=q.request}
    return direction(yaw)
end

function X.distant(o,move)
    -- a7c512 L8141. This single beam segment passed through the
    -- hunter at f120..123, beyond the multi-ray footprint. The
    -- normal close-range exchange does not exist at 41 m.
    local line=o.beam_risk
    if move=="cToRailgunFly" and o.motion_bank_id==50 and o.motion_id and o.motion_id>=169
        and o.motion_id<=172 and o.distance and o.distance>36 and o.distance<=45 and pilot(o)
        and o.drawn and o.move_action_enabled and not (o.guard_active or o.storm or o.ground_escape or switch(o))
        and walking[(o.hunter_action_name or ""):match("([%w_]+)$")]
        and line and line.source=="terrain" and line.stage=="warning" and line.family=="fan"
        and line.count==1 and line.sector and (line.gap or 99)<-.75 and (line.age or 99)<=.55
        and line.age>=0 and o.beam_uid==o.target_unique_index and (o.head_age or 1)<.18
        and (o.head_axis_along or 0)>29 and (o.head_axis_offset or 99)<3.4 then
        return 111,"distant_center"
    end
    if not o.exchange or move~="cToRailgunFly" or o.motion_bank_id~=50 or o.motion_id<169 or o.motion_id>172
        or o.distance<17 or o.distance>36 or not o.move_action_enabled or o.guard_active or o.storm
        or not walking[(o.hunter_action_name or ""):match("([%w_]+)$")] or switch(o) then return end
    -- 8a0d50 L1974..1977: at 30.67 m the projected fan was already
    -- intersecting the hunter at f103.72. Contact came at f113, one
    -- sample after the delayed input. Remove the distance-only delay
    -- for a fresh, owner-matched footprint outside the 25..29 m group.
    local e=o.beam_risk
    -- a7c512 L10112, 26 m: f109 was an actual radius-2 laser,
    -- 0.03 s after firing. The projected secondary fan still missed by
    -- .87 m. Do not reserve the roll for the later 1.5 m ground rays.
    if o.drawn==false and o.mounted==false and o.target_unique_index and o.beam_uid==o.target_unique_index
        and e and e.family=="fan" and e.source=="terrain" and e.stage=="warning"
        and e.count==5 and e.sector and (e.age or 99)<=.55 and e.age>=0
        and (e.direct_gap or 99)<=-.38 and (e.fan_gap or -99)>.27 then return 103,"direct_ray" end
    if o.distance<23 then
        -- a8f64d L7417: 19 m along the fan, standing >2 m inside
        -- the warning. The dodge at f104.6 expired by f124.4. Move
        -- that one free roll closer to impact. A running sheath or a
        -- shallow graze still needs the original lead.
        if o.drawn==false and o.mounted==false and o.target_unique_index and o.beam_uid==o.target_unique_index
            and e and e.family=="fan" and e.source=="terrain" and e.stage=="warning"
            and (e.count or 0)>=5 and (e.gap or 99)<=-1.1 and e.sector
            and (e.age or 99)<=.55 and e.age>=0 and not (o.rail_escape or o.ground_escape or o.ground_events)
            and (o.body_attack_shapes or 0)==0 then return 110,"deep_fan" end
        return
    end
    if o.distance>=30 and o.drawn==false and o.mounted==false and o.target_unique_index
        and o.beam_uid==o.target_unique_index and e and e.family=="fan" and not e.mounted
        and (e.source=="terrain" and e.stage=="warning" or e.source=="transformed" and e.stage=="fire")
        and (e.count or 0)>=5 and e.sector and e.age and e.age>=0 and e.age<=.55
        and e.gap and e.gap<=.20 then
        return 103,"fan_overlap"
    end
    -- 95fea6, 096685, f06b5a and 0f370c. At 25..29m an input at
    -- f104..106 preceded actual contact by .26..29s, outliving the roll.
    return o.distance>=27 and 110 or 109
end

local function charge_lead(o,m)
    local b,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    local end_at=(o.motion_leaf or {}).tree_end
    local rate=o.rey_tempo.rate
    if m=="cStungun" then
        if b==50 and (i==175 or i==176) then
            return ((end_at and clamp(end_at,64,76) or 70)-f+32)*60/rate,1
        end
        if b==2 and (i==78 or i==79) then return (32-f)*60/rate,1 end
    elseif m=="cTailAttackBackStep" or m=="cTailAttackBackStepToFly" then
        if b==50 and (i==187 or i==188) and end_at and end_at>=62 and end_at<=89 then
            return (end_at-f+26)*60/rate,3
        end
        if b==2 and (i==106 or i==107 or i==108 or i==110) then return (26-f)*60/rate,3 end
    elseif m=="cBladeGlideFromGroundToGround" or m=="cBladeGlideFromGround" then
        if b==50 and (i==212 or i==213) then return (46-f+32+23+9)*60/rate,i==212 and 0 or 7 end
        if b==50 and (i==214 or i==215) then return (32-f+23+9)*60/rate,i==214 and 0 or 7 end
    elseif m=="cToBladeGlideFromGroundToGroundAttack" or m=="cToBladeGlideFromGroundAttack" then
        if b==2 and (i==166 or i==167) then return (23-f+9)*60/rate,i==166 and 0 or 7 end
        if b==2 and (i==26 or i==27) then return (9-f)*60/rate,i==26 and 0 or 7 end
    end
end
X.charge_lead=charge_lead
local function returning(o,m)
    return m=="cBladeGlideFromGroundToGround" or m=="cBladeGlideFromGround"
        or m=="cToBladeGlideFromGroundToGroundAttack" or m=="cToBladeGlideFromGroundAttack"
end
function X.save_cancel(o,m,h)
    if not o.exchange or not returning(o,m) or o.distance>37 or o.storm or o.ground_escape
        or o.rey_spark_frame or (o.body_attack_distance or 99)<5 or switch(o) then return end
    local w=Windows[h] and Windows[h][o.hunter_motion_id]
    local lead=charge_lead(o,m)
    if lead and w and w.dodge and lead>math.max(0,w.dodge[2]-o.hunter_action_frame)+12 then
        o.exchange.reserve="return_pass"
        return true
    end
end

-- A tap into 321 would release into a strong slash before the body
-- arrives. Re-grip only during the actual tackle track. Re-evaluate
-- every sample and let physical contact, lightning and guard win.
function X.bridge(c,o,t,m)
    local h=c.hunter_move
    local s=c.charge_bridge
    local x=o.exchange
    local left,set
    if x then left,set=charge_lead(o,m) end
    local posture=h=="cStrongCharge" or h=="cCharge"
    local eligible=posture and left and left>=2 and left<=81 and x
        and o.gs_flags and o.gs_tracks and o.drawn and not switch(o) and not o.storm
        and not o.ground_events and not o.beam_events and not o.rey_spark_frame
        and not c.offset_cast and not c.tackle_setup and (o.health_ratio or 0)>=.55
        and (o.stamina_ratio or 0)>=.32 and not o.max_charge and (o.charge_level or 0)<3
    if s and (not eligible or s.uid~=o.target_unique_index or s.set~=set or t>s.deadline
        or s.start~=c.hunter_since or c.charge_until~=s.deadline or t<s.at or t-s.at>.27) then
        c.charge_bridge=nil
        if c.charge_until==s.deadline then
            c.charge_until,c.charge_action=nil,nil
            if posture then return c:emit(t,.055,"release","end interrupted shoulder preparation") end
        end
        return
    end
    if not eligible then return end
    local start,kind=Plan.shoulder(o,h)
    if not s then
        if h~="cStrongCharge" or o.hunter_motion_bank_id~=20 or not start or kind~="charge"
            or c.charge_until or c.armor_hold==c.hunter_since or left<start+7
            or math.abs(o.facing_bearing_deg or 180)>65 or o.distance>12
            or (Attention.player(o)~=true and o.distance>6.5) then return end
        local bits=Plan.measured(o,"strong_tackle")
        if not bits or not (bits.open or bits.pre) then return end
        s={uid=o.target_unique_index,set=set,start=c.hunter_since,at=t,deadline=t+left/60+.14}
        c.charge_bridge,c.armor_hold,c.charge_until,c.charge_action=s,c.hunter_since,s.deadline,h
        x.bridge,x.left="sustain",left
        return c:emit(t,.06,"charge","keep shoulder available for committed contact",
            {duration=left/60+.16,sustain=true})
    end
    s.at=t
    x.bridge,x.left="hold",left
    if left<=42 and o.distance<=(returning(o,m) and 31 or 14) then
        local input,note=c:protect_combo(o,t,left,set,"body",m)
        if note then
            if input then x.bridge="convert";c.charge_bridge=nil end
            return input,note
        end
    end
    if left<=7 then
        c.charge_bridge,c.charge_until,c.charge_action=nil,nil,nil
        return c:emit(t,.055,"release","release at expired counter window")
    end
    return nil,"reserve shoulder against selected action"
end

-- Pivot physically when camera yaw alone cannot align the blade. Choose
-- among real, fresh points on the same monster, never enlarge reach. Once
-- a reachable point is observed the normal attack code owns the input.
local function find_point(c,o,h,t)
    if not o.aim_candidates or o.aim_candidate_uid~=o.target_unique_index
        or not o.facing_bearing_deg or not o.bearing_deg or (o.aim_age or 1)>.18 then return end
    local best,score
    for _,q in ipairs(o.aim_candidates) do
        local part=Reach.check(o,q,h)
        if part and part.level and part.distance<=12 and part.height<=3.55 then
            local gap=math.sqrt(part.forward^2+part.lateral^2)
            local twist=math.abs(part.relative)
            local value=math.max(0,gap-3.4)+.009*twist+.003*part.angle+math.max(0,1.2-gap)*1.3
            if part.kind=="open_wound" or part.kind=="active_head" or part.kind=="active_weak_point" then
                value=value-.93
            elseif part.kind=="head" then value=value-.58 end
            local old=c.pivot
            if old and t>=old.at and t-old.at<.29 and part.kind==old.kind and part.index==old.index then value=value-.75 end
            if not score or value<score then best,score=part,value end
        end
    end
    return best
end

function X.redirect(c,o,t,h,m,strike)
    if o.horn_window and o.horn_window.claim then c.pivot=nil;return end
    local x=o.exchange
    if not x or not strike or strike.reachable or not walking[h] or o.move_action_enabled~=true or not clean(o)
        or c.charge_until or c.offset_cast or c.tackle_setup or (o.distance or 99)>19 or o.ground_events
        or o.beam_events or (o.stamina_ratio or 0)<.18 or (o.health_ratio or 0)<.43
        or (o.combat_plan and o.combat_plan.prepare) or m:find("Dying",1,true) then c.pivot=nil;return end
    local part=find_point(c,o,h,t)
    if not part then c.pivot=nil;return end
    local gap=math.sqrt(part.lateral^2+part.forward^2)
    local yaw=part.bearing_deg
    local error=math.abs(part.relative)
    local closing=gap>5.4
    if (closing and part.angle<39 and strike.distance-part.distance<1.35)
        or (not closing and error<24 and part.angle<24 and strike.distance-part.distance<.8)
        or (gap<1.2 and error<35) then c.pivot=nil;return end
    local pivot=c.pivot
    local same=pivot and pivot.kind==part.kind and pivot.index==part.index and t-pivot.at<.36 and t>=pivot.at
    local stalls=same and pivot.error-error<6 and pivot.gap-gap<.18 and pivot.stalls+1 or 0
    local focus=c.melee_focus
    local leave=focus and (part.angle>=42 or stalls>0 or error>=58)
        and t>=(c.next_focus_exit or 0)
    local sprint=not focus and closing and (o.stamina_ratio or 0)>=.28
        and (o.drawn==false or gap>=8.6 and (x.frames or 0)>=105)
    local input=direction(yaw)
    if stalls>=3 then
        -- A stationary target up against a wall cannot be reached by
        -- repeating a held direction. Change one sector for a single step.
        input=direction(yaw+(c.side=="left" and -45 or 45));stalls=0
    end
    local turn=clamp(yaw*.47,-18,18)
    if leave then c.next_focus_exit=t+.55 end
    c.pivot={uid=o.target_unique_index,at=t,index=part.index,kind=part.kind,error=error,gap=gap,stalls=stalls}
    x.turn={kind=part.kind,index=part.index,angle=yaw,relative=part.relative,distance=gap,stalls=stalls,
        original=strike.kind,direction=input,leave_focus=leave or nil}
    return c:emit(t,closing and .125 or .083,"approach",closing and "turn into the approach" or "step into blade alignment",
        {direction=input,move_yaw=input==direction(yaw) and yaw or nil,duration=closing and .221 or .134,steer_degrees=turn,exit_focus=leave or nil,sprint=sprint})
end

function X.interrupt_settle(c,o,t,h,part)
    local x=o.exchange
    if not x or not part or not part.reachable or not clean(o) or (o.health_ratio or 0)<.40
        or not c.last_input_at or t-c.last_input_at<.018 then return end
    local last=c.last_input
    -- An approach has no attack edge to release. Allow a new, distinct
    -- actor sample to replace it before the navigation repeat deadline.
    if last=="approach" and o.strike_plan and o.move_action_enabled and walking[h]
        and (o.aim_age or 1)<=.16 and not x.reserve and not (c.guard_until and c.guard_until>t)
        and not o.ground_events and not o.beam_events and not c.offset_cast and not c.tackle_setup then
        x.early="intercept";return true
    end
    if t-c.last_input_at<.052 then return end
    if x.riposte and last=="guard" and x.frames and x.frames>=95 then
        x.early="counter";return true
    end
    if o.move_action_enabled and walking[h] and (last=="approach" or last=="turn" or last=="strafe")
        and (x.frames or 0)>=32 and not x.reserve and not (c.guard_until and c.guard_until>t) then
        x.early="aligned";return true
    end
end
return X
