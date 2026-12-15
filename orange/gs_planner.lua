local Attention=require("orange.rey_target")
-- Great Sword route arbitration. Every duration is relative to an observed
-- clip, not to the last simulated key. Track bits describe opportunities;
-- only tested input routes can produce a tackle, guard or step here.
local Defense=require("orange.gs_defense")
local Stow=require("orange.stow")
local Hit=require("orange.hit_policy")
local P={}
local abs,min,max=math.abs,math.min,math.max
local charging={cCharge=true,cStrongCharge=true,cSpiritCharge=true}
local rolls={[60]="cDodgeFront",[61]="cDodgeLeft",[62]="cDodgeRight",[63]="cDodgeBack"}
local hold_guard={
    [213]={"cVerticalSlash",61,80},[237]={"cStrongVerticalSlash",99,124},
    [217]={"cTackle",43,58},[279]={"cTackle",43,58},[280]={"cTackle",43,58},
}
local steps={cVerticalSlash={213,62,80},cStrongVerticalSlash={237,81,124},
             cSpiritVerticalSlash2={248,184,219}}
local idle={cIdle=true,cIdleTurn=true,cMove=true,cMoveStop=true,cAimIdle=true,cAimWalk=true,
    cAimWalkStop=true,cAttackToWalk=true,cAttackToWalkLater=true}
-- Body resource 1 only. Never reuse those IDs for shells.
local light={[0]=true,[1]=true,[3]=true,[6]=true,[7]=true,[12]=true,[15]=true}
local guardable={[0]=true,[1]=true,[2]=true,[3]=true,[6]=true,[7]=true,[8]=true,[12]=true,[15]=true}
local function pilot(o,stowing)
    return o and o.target_profile=="rey_dau" and Attention.assigned(o) and o.target_legendary==2
        and o.target_found and o.target_unique_index and o.weapon_type==0 and (o.drawn or stowing) and o.mounted==false
        and not o.prone and not o.damage_action and not o.loading and not o.ending and not o.result and not o.wakeup
        and (o.health_ratio or 0)>0
end
local function measured(o,route)
    local t=o.gs_tracks
    if not t or t.slot~=0 or t.slots~=3 then return end
    local bit=t[route.."_bits"] or t[route]
    if bit and bit.source=="bits" then return bit end
end
P.measured=measured
function P.roll(h,id)
    return rolls[id] and (h==rolls[id] or h=="cDodge")
end
-- A primary tap can commit to an entirely different move depending on
-- the current stroke. Share that classification with targeting and exits.
P.slash_chain={cVerticalSlash=true,cStrongVerticalSlash=true,cStrongSideSlash=true,cTackle=true,cStrike=true}
function P.chain(o,h)
    if h=="cStrongVerticalSlash" or h=="cStrongSideSlash" then return "spirit" end
    local marker=o.gs_flags or {}
    if h=="cTackle" and marker.tackle_category==2 and marker.tackle_index==17 then return "spirit" end
    return "strong"
end

-- 216 is the shorter sweep off a strong cut. Its Y branch is a true
-- charge, even when tapped. A reset into a *new* knockdown can make
-- it worthwhile. Allow a short gamble only if still lined up and the
-- next shoulder PRE can be reached before the monster rises. This is
-- not a promise of armour: the live transition must still be checked.
local function sweep_budget(o,thought,w,bit)
    if not bit or bit.index~=24 or not (bit.pre or bit.open) then return "no_spirit_bit" end
    local x=o.exchange or {}
    local left=x.frames or thought.recovery
    if left and thought.recovery then left=min(left,thought.recovery) end
    local wait=max(0,w[2]-o.hunter_action_frame)
    if not left or x.reserve then return "no_sweep_opening" end
    if left-wait>=169 then return end
    local aim,ai=o.aim_decision,o.enemy_intent
    local cancel=Defense.window("cSpiritCharge",326,"strong_tackle")
    if x.stage~="topple" or not cancel or left-wait<cancel[1]
        or not aim or not aim.ready or abs(aim.relative or 180)>=32
        or o.aim_candidate_uid~=o.target_unique_index or (o.aim_age or 1)>.18
        or (o.health_ratio or 0)<.45 or (o.stamina_ratio or 0)<.34
        or (o.body_attack_shapes or 0)>0 or o.ground_events or o.beam_events or o.storm
        or o.gs_sensor_error or ai and (ai.change_requested or ai.next_name or ai.end_requested) then
        return "short_sweep_exit"
    end
    thought.gamble="topple_to_shoulder"
end

function P.chain_ready(o,h,route,recovery,opening)
    local sweep=h=="cStrongSideSlash" and o.target_profile=="rey_dau" and Attention.assigned(o)
    if sweep and (not pilot(o) or not o.gs_tracks or not o.gs_flags or o.hunter_motion_bank_id~=20
        or o.hunter_motion_id~=216 or not o.hunter_action_frame or route~="spirit") then return false end
    if not pilot(o) or not o.gs_tracks or not o.gs_flags or o.hunter_motion_bank_id~=20 then return true end
    local f,id=o.hunter_action_frame,o.hunter_motion_id
    if not f or not id then return true end
    local w=Defense.window(h,id,route)
    if not w then return true end
    local bit=measured(o,route)
    local live=bit and (bit.pre or bit.open) or false
    local thought={from=h,id=id,route=route,pre=w[1],switch=w[2],last=w[3],bit=bit and live or nil,
        recovery=recovery}
    o.gs_chain=thought
    local function deny(why) thought.block=why;return false end
    if f<w[1] and not live then return deny("before_pre") end
    if f>w[3] and not live then return deny("closed") end
    if sweep then
        local reason=sweep_budget(o,thought,w,bit)
        if reason then return deny(reason) end
    end
    if bit and not live and f>w[1]+1.5 then return deny("not_live") end
    if (o.gs_clock or {}).frozen and not live then return deny("hit_stop") end
    if o.storm and o.storm.source=="point" and o.storm.lead>=-.08 and o.storm.lead<=1 then
        return deny("current")
    end
    if o.enemy_intent and (o.enemy_intent.change_requested or o.enemy_intent.change_trigger)
        and not opening and not o.weak_damage_action then return deny("changing_attack") end
    if recovery and recovery>0 and not opening and not thought.gamble then
        -- 096685: tapping into a true charge on the last frame of
        -- recovery left the next two contacts inside uncancellable time.
        local needed=route=="spirit" and 169 or 48
        if recovery<needed then return deny("recovery_too_short") end
    end
    if route=="spirit" and not recovery and not opening and not o.weak_damage_action
        and Attention.player(o) and (o.rey_chain or (o.health_ratio or 0)<.55) then
        return deny("no_finisher_gap")
    end
    thought.allow=true
    return true
end

-- Measure the equipped hunter in animation frames per second. The
-- weapon-on flag may already be false halfway through a sheathe. Only
-- contiguous motion on the same base clip is eligible. Never scale the
-- roll, cut or counter windows with this rate.
local function observe_sheathe(c,o,h,now)
    o.sheathe_rate=nil
    if not Attention.assigned(o) or o.weapon_type~=0 then
        c.sheath_sample,c.sheathe_rate=nil,nil
        return
    end
    o.sheathe_rate=c.sheathe_rate
    local id,f=o.hunter_motion_id,o.hunter_action_frame
    if o.hunter_motion_bank_id~=20 or not f or f<0 or o.damage_action or o.prone or o.mounted
        or not (h=="cWpMoveOff" and id==3 or h=="cWpDodgeOff" and id==4) then
        c.sheath_sample=nil
        return
    end
    local s=c.sheath_sample
    if not s or s.id~=id or now<=s.last or now-s.last>.19 or f<=s.frame then
        c.sheath_sample={id=id,at=now,last=now,start=f,frame=f}
        return
    end
    s.frame,s.last=f,now
    if s.done or now-s.at<.2 then return end
    local rate=(f-s.start)/(now-s.at)
    if rate<56 or rate>92 then s.check=nil;return end
    if s.check and abs(s.check-rate)<=3 and now-s.at>=.32 then
        s.done=true
        c.sheathe_rate=abs(rate-60)<3 and 60 or math.floor(rate+.5)
        o.sheathe_rate=c.sheathe_rate
    else s.check=rate end
end

function P.observe(c,o,h,now)
    observe_sheathe(c,o,h,now)
    o.gs_plan,o.gs_route=nil,nil
    local last=c.blade_observation
    local f,id=o.hunter_action_frame,o.hunter_motion_id
    if not pilot(o,Stow.clip(o,h))
        or not f or not id or not h then c.blade_observation=nil;return end
    local sample={name=h,bank=o.hunter_motion_bank_id,clip=id,uid=o.target_unique_index,at=now,frame=f}
    if last and last.name==h and last.bank==sample.bank and last.clip==id and last.uid==sample.uid
        and now>last.at and now-last.at<.18 and f>=last.frame then
        local dt=now-last.at
        local rate=(f-last.frame)/dt
        if rate<10 then
            sample.frozen=(last.frozen or 0)+dt
        elseif rate<=105 then
            sample.rate=last.rate and last.rate*.4+rate*.6 or rate
        end
    end
    c.blade_observation=sample
    o.gs_clock={rate=sample.rate,frozen=sample.frozen}
end
local function frames(o,n)
    local clock=o.gs_clock or {}
    if n<=0 then return 0 end
    local id,_,r=Stow.clip(o)
    if id then return n*60/r end
    local scale=min(1.5,max(.88,60/max(1,clock.rate or 60)))
    -- A frozen strike may resume only after the incoming contact.
    return n*scale+((clock.frozen or 0)>=.047 and 6 or 0)
end
local function afford(o,units,fraction)
    return (o.stamina_ratio or 0)>=fraction and (not o.stamina or o.stamina>=units)
end
local function observed(o,h)
    return (o.hunter_action_name or ""):match("([%w_]+)$")==h
end

-- The game clock for holding R starts at cGuard/cWpSpOn, even when
-- the key was held during the previous animation for several frames.
function P.guard(o,h)
    if not pilot(o) or not observed(o,h) or charging[h] then return end
    local id,f=o.hunter_motion_id,o.hunter_action_frame
    local state=o.gs_flags or {}
    if o.guard_active and h=="cGuard" then return 0,"holding" end
    -- Focus walking uses bank 21. In 096685 L688 (21/0) and f06b5a
    -- L7183 (21/3) R entered cGuard in 38/37 ms, the latter with both
    -- cancel bits off. Do not extend this to charges in the same bank.
    if h=="cAimWalk" and o.hunter_motion_bank_id==21 and (id==0 or id==3 or
        (id==1 or id==2) and o.target_id==23 and not o.gs_sensor_error)
        and o.move_action_enabled==true and o.focus_active and o.aim_type==3
        and state.guard_locked==false then return 4,"focus_walk" end
    if state.guard_locked==true or not id or not f or o.hunter_motion_bank_id~=20 then return end
    local w=Defense.window(h,id,"guard")
    local bit=measured(o,"guard")
    if bit and bit.open and (w or idle[h]) then return 3,"live" end
    local r=hold_guard[id]
    if r and r[1]==h and f>=r[2] and f<r[3] then
        return max(3,frames(o,r[3]-f+1)),"hold"
    end
    if w and f<=w[3] and (f>=w[1] or bit and bit.pre) then
        return max(3,frames(o,w[2]-f+1)),bit and bit.pre and "pre" or "track"
    end
    if not w and idle[h] and o.move_action_enabled~=false then return 4,"neutral" end
end

function P.shoulder(o,h)
    if not pilot(o) or not observed(o,h) or not afford(o,25,.22) then return end
    local id,f,b=o.hunter_motion_id,o.hunter_action_frame,o.hunter_motion_bank_id
    if not id or not f then return end
    local kind,action,start,tail
    if charging[h] then
        if b==21 then
            if (h=="cCharge" and (id==10 or id==11)) or (h=="cStrongCharge" and (id==12 or id==13))
                or (h=="cSpiritCharge" and (id==14 or id==15)) then
                return 6,"charge",36
            end
            return
        end
        if b~=20 then return end
        -- Focus can pivot 212 into 520/521 during the same charge.
        -- db1b97: clip 521 had native tackle bit 27 through hook f14.
        if h=="cCharge" and (id==520 or id==521) and o.focus_active and o.aim_type==3
            and o.target_id==23 and not o.gs_sensor_error then
            local bit=measured(o,"tackle")
            if bit and bit.index==27 and bit.open then return 6,"charge",36 end
            return
        end
        -- In a8f64d, from 151.21 to 151.81, the camera corrected
        -- an active strong charge into clips 525 and 524. The native
        -- strong-tackle cancel remained open throughout the pivot.
        if h=="cStrongCharge" and (id==524 or id==525) and o.focus_active and o.aim_type==3
            and o.target_id==23 and not o.gs_sensor_error then
            local bit=measured(o,"strong_tackle")
            if bit and bit.open then return 6,"charge",36 end
            return
        end
        if h=="cCharge" and id==212 then
            local bit=measured(o,"tackle")
            if bit and bit.index==27 and bit.open and not o.gs_sensor_error and f>=1 then
                return 6,"charge",36
            end
            if f>=8 then return 6,"charge",36 end
            return
        end
        kind,action,tail="charge",h=="cCharge" and "tackle" or "strong_tackle",36
    elseif b==20 and P.roll(h,id) then
        -- LMB in a drawn roll has a different meaning than RMB in a charge.
        kind,action,tail="roll_tackle","tackle",id==60 and 26 or 20
    elseif b==20 and h=="cSideSlash" and id==214 then
        kind,action,tail="side_tackle","tackle",32
    else
        -- 20/237 has a TACKLE bit. RMB at f56 and f70 both returned
        -- cStrongSideSlash 216. Never count that as an armoured move.
        return
    end
    local w=Defense.window(h,id,action)
    local bit=measured(o,action)
    -- Training samples end on the first actionable frame. A held
    -- charge can remain cancelable well past it (321 f56 in bd8ffa).
    -- Only the matching live open bit can extend a known charge.
    if kind=="charge" and w and f>=w[2] and bit and bit.open and not o.gs_sensor_error
        and ((action=="strong_tackle" and bit.index==29 and (id==321 or id==322 or id==326 or id==327))
            or (action=="tackle" and bit.index==27 and id==335)) then
        return 6,"charge",tail
    end
    if not w or f>w[3] or f<w[1] and not (bit and (bit.pre or bit.open)) then return end
    if bit and not bit.open and not bit.pre and f>w[1]+1.5 then return end
    start=max(kind=="roll_tackle" and 3 or 6,frames(o,w[2]-f+2))
    return start,kind,tail
end

local function step_time(o,h)
    local w=steps[h]
    local f=o.hunter_action_frame
    if not w or not f or o.hunter_motion_bank_id~=20 or o.hunter_motion_id~=w[1] or f<w[2]
        or f>=w[3] or o.move_action_enabled==false or abs(o.bearing_deg or 180)>25 then return end
    -- Require the actual 341/345/346 recovery before sending R.
    return 8
end
local function valid_flags(o)
    return o.gs_flags and not o.gs_sensor_error and o.gs_tracks and o.gs_tracks.slot==0
end

-- A thrust pulls back before each lunge. Its apparent range can increase
-- past 13 m between two real contacts. Check the axis and the command's
-- target again rather than treating that movement as the end of the combo.
function P.thrust_line(o)
    if not pilot(o) or o.target_id~=23 or (o.distance or 99)>15.5
        or (o.action_name or ""):match("([%w_]+)$")~="cStungun" or not o.action_frame
        or not valid_flags(o) or o.body_attack_read_error then return end
    local b,id,f=o.motion_bank_id,o.motion_id,o.action_frame
    local wind=b==50 and (id==175 or id==176)
    if not wind and not (b==2 and (id==78 or id==79) and f>=0 and f<=46) then return end
    if (o.head_age or 1)>.18 or o.head_age<0 or (o.head_axis_along or -1)<0
        or (o.head_axis_offset or 99)>2.65 or (o.head_facing_player_deg or 180)>40 then return end
    -- A different target narrows the lane, it does not remove it.
    -- f77f64 L6036 the companion held aggro but the player was only
    -- 0.20 m off the thrust axis. A sprint spent the entire guard.
    local player=o.rey_attention and o.rey_attention.player
    if player==nil and (o.enemy_target_age or 1)<=.18 and o.enemy_target_age>=0 then
        player=o.targeting_player
    end
    if player~=true and (o.head_axis_offset>1.20 or o.head_facing_player_deg>12) then return end
    return wind and "windup" or "thrust"
end

-- Movement must not spend the last usable guard/roll on a sheathe.
-- This is a constraint on a proposed sprint, never a reason by itself
-- to stop attacking or to issue a blind guard.
local function preserve(o,m)
    if P.thrust_line(o) then return "thrust" end
    if o.distance>12 or not m then return end
    local hit=o.hit_forecast
    if hit and hit.uid==o.target_unique_index and hit.source=="active" and hit.complete
        and hit.at and hit.at==o.body_attack_at and hit.entry and hit.entry>=0 and hit.entry<=.45 then
        return "contact"
    end
    if Attention.player(o)~=true or (o.head_facing_player_deg or 180)>46
        or (o.head_age or 1)>.18 or (o.head_age or -1)<0 then return end
    local left=Defense.contact(o,m)
    if left and left>=0 and left<=26 then return "motion" end
end

function P.keep_drawn(o,h,intent)
    if not intent or not (intent.sprint or intent.exit_focus) or not pilot(o) or not valid_flags(o)
        or not h or h:find("^cDodge") or h:find("^cWp") then return end
    local m=(o.action_name or ""):match("([%w_]+)$")
    local bank,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    if not f or not i or not o.distance then return end
    local due=preserve(o,m)
    if not intent.sprint and not due then return end
    local near=o.distance<32 and (m=="cBladeGlideFromGlide" or m=="cBladeGlideFromGlideToGround"
        or m=="cBladeGlideFromGroundToGround" or m=="cToBladeGlideFromGroundToGroundAttack")
    -- A returning pass can briefly leave the 32 m range while still
    -- committed to the player. Do not allow an incidental heal/chase
    -- order to force a 51f sheathe when the head sample drops out.
    local far_pass=o.distance>=32 and o.distance<=41.5 and o.target_id==23 and o.targeting_player==true
        and (bank==50 and (i==214 or i==215) and m=="cBladeGlideFromGroundToGround"
            or bank==2 and (i==166 or i==167) and f<15 and m=="cToBladeGlideFromGroundToGroundAttack")
    local shot=o.distance<15 and (m=="cRailgunShortRange" or m=="cToRailgunShortRangeTakeOff")
        and (bank==50 and (f>22 or o.target_id==23 and o.distance<=10 and (o.stamina_ratio or 0)>.55)
            or bank==2)
    -- 7d5a01 L368: leaving RT with a sprint request committed the
    -- hunter to cWpMoveOff until after the second wing reached them.
    local returning=o.target_id==23 and o.distance<16 and m and m:match("Slash[LR]%a*Double")
        and ((bank==50 and (i==179 or i==180)) or (bank==2 and (i==86 or i==87) and f<=118))
    local shock=o.storm and o.storm.source=="point" and o.storm.lead>=0 and o.storm.lead<.70
    local flight=o.rey_response=="wing_windup" or o.rey_response=="wing_entry"
    if not (near or shot or shock or flight or returning or far_pass or due) then return end
    intent.sprint,intent.side_item,intent.item_mode=false,nil,nil
    if intent.action=="sprint" then intent.action="strafe" end
    o.gs_route="keep_drawn"
    if due and not far_pass then
        intent.exit_focus=nil
        if o.offense then o.offense.keep_drawn=due end
        if due=="thrust" and o.bearing_deg and not o.slinger_aim_active then
            intent.face_step=true
            intent.steer_degrees=max(-22,min(22,o.bearing_deg*.72))
            intent.duration=min(intent.duration or .13,.13)
        end
    elseif far_pass and o.bearing_deg then
        intent.direction,intent.move_yaw,intent.duration="forward",o.bearing_deg,.128
        intent.steer_degrees=min(17,max(-17,o.bearing_deg*.60))
        intent.forward=nil
    elseif returning and intent.action=="approach" then
        intent.action="strafe"
        intent.direction="forward"
        intent.move_yaw=o.bearing_deg
        intent.duration=.148
    end
    return "keep guard available through pending contact"
end

function P.decide(o,h,left,request,source)
    if not pilot(o,Stow.clip(o,h)) or not valid_flags(o) or not h or not observed(o,h) or not left or left<0 or left>46 then return end
    local id,f=o.hunter_motion_id,o.hunter_action_frame
    if not id or not f or not o.hunter_motion_bank_id then return end
    local roar=source=="roar"
    local field=source=="field"
    local body=source=="body"
    local soft=roar or (body and light[request])
    local can_guard=roar or field or body and guardable[request]
    local flags=o.gs_flags
    local guard,origin=P.guard(o,h)
    local shoulder,kind,remaining=P.shoulder(o,h)
    local step=step_time(o,h)
    local dodge=Defense.window(h,id,"dodge")
    local roll=dodge and f>=dodge[1] and f<=dodge[3] and max(3,frames(o,dodge[2]-f+1)) or nil
    local angle=abs(o.facing_bearing_deg or 180)
    local hit=o.hit_forecast
    local front=field or (body and request==12) or (angle<=(roar and 54 or 55)
        and (not body or not hit or not hit.flank and abs(hit.impact_angle or hit.angle or 0)<72))
    local diagnostic={source=source,left=left,request=request,from=h,id=id,frame=f,guard=guard,guard_input=origin,
        shoulder=shoulder,shoulder_kind=kind,roll=roll,step=step,frontal=not not front}
    o.gs_plan=diagnostic
    local function choose(route,delay)
        diagnostic.choice,diagnostic.delay=route,delay
        return route,delay
    end
    if h=="cTackle" and o.hunter_motion_bank_id==20 and (id==217 or id==319 or id==279 or id==280)
        and flags.hyper==true and flags.base_hyper~=false then
        -- 319 feeds into 217 near f18. The clock never restarts at zero.
        diagnostic.armor_left=max(0,39-f)
        if soft and left<=diagnostic.armor_left then return choose("covered",0) end
    end
    if P.roll(h,id) and (flags.no_hit_timer or 0)>0 and flags.no_hit_timer*60>left+2 and soft then
        return choose("evading",0)
    end
    if guard==0 and can_guard then return choose("holding",0) end
    if left<2 then return end
    -- Wait for the protected interval, not just a pre-key change.
    local shield=can_guard and front and afford(o,field and 35 or 25,.21)
    if shield and guard and guard<=left+1 and left<=guard+12 then
        if step and guard>left-1 and step<guard-3 and left>=step+1 then return choose("step",step) end
        return choose("guard",guard)
    end
    if soft and shoulder and shoulder<=left+1 and left<=shoulder+min(remaining,17)
        and (roar or (o.health_ratio or 0)>=.52) and (roar or angle<=78 or request==12)
        and (not o.storm or o.storm.lead>.72 or o.storm.lead<-.08) then
        return choose(kind,shoulder)
    end
    if shield and step and step<=left-1 and left<=32 and (not guard or guard>step) then
        return choose("step",step)
    end
    if shoulder and soft and left>shoulder+17 and charging[h] and (o.health_ratio or 0)>=.52 then
        return choose("prepare",shoulder)
    end
    if shield and guard and origin~="neutral" and left>guard+12 and left<=guard+18 then
        return choose("reserve",guard)
    end
    if body and roll and roll<=left+1 and left<=roll+8 and afford(o,25,.2) then
        return choose("roll",roll)
    end
    diagnostic.choice="fallback"
end

-- Distinguish a tap in a roll from an ordinary attack in both dispatch
-- and feedback, and do not let a tap before the buffer erase a late R.
function P.roll_input(o,h,intent)
    if not pilot(o) or not valid_flags(o) or not intent or intent.action~="attack"
        or o.hunter_motion_bank_id~=20 or not P.roll(h,o.hunter_motion_id) then return end
    local delay,route=P.shoulder(o,h)
    if route~="roll_tackle" or o.storm or o.ground_escape or o.beam_risk or (o.health_ratio or 0)<.45
        or (o.aim_distance or 99)>6 or (o.aim_age or 1)>.18 then return "wait" end
    return route,delay
end
-- A timed second hit already owns R. Issuing even an ordinary turn,
-- approach or strafe drops it in the keyboard executor. End on the
-- *last* confirmed pulse, not on the monster's next action change.
-- The button deadline and the monster's moving contact are different
-- clocks. In a7c512 L4284 a new 260ms ETA arrived with only 96ms of
-- block remaining. The old "covered" result swallowed the refresh.
-- Re-check the physical guard *before* either early return. Never
-- refresh after GuardEnd or against a new unverified volume.
function P.renew(c,o,h,now)
    if not c.config or c.config.input_backend~="gamepad" or not pilot(o) or o.target_id~=23
        or h~="cGuard" or not observed(o,h) or o.hunter_motion_bank_id~=20 or o.hunter_motion_id~=120
        or not o.guard_active or not valid_flags(o) or o.gs_flags.guard~=true or o.gs_flags.guard_locked
        or not afford(o,20,.20) or (o.stamina_ratio or 0)<.24 or not c.guard_until
        or c.guard_until-now>.165 or c.guard_until-now<-.055 or now<(c.guard_refill or 0)
        or c.charge_until or c.offset_cast or c.tackle_setup or not o.in_combat
        or not o.target_object_address or o.beam_risk or o.rail_escape or o.ground_escape or o.storm
        or abs(o.facing_bearing_deg or 180)>58 then return end
    local q=Hit.read(o,now)
    if not q or q.source~="active" or q.flank or not q.entry or q.entry<0 or q.entry>.29
        or not Hit.guardable(q) or q.danger_set~=o.body_attack_set or (q.tracks or 0)<1
        or abs(q.impact_angle or q.angle or 180)>70 or (q.gap or 99)>7.1
        or (o.body_attack_distance or 99)>7.4 then return end
    if c.block_carry and (c.block_carry.uid~=q.uid or c.block_carry.owner~=o.target_object_address) then return end
    local hold=max(.27,q.entry+.205)
    o.guard_renew={eta=q.entry,remaining=c.guard_until-now,set=q.danger_set,hold=hold}
    c.guard_refill,c.guard_until=now+.135,now+hold
    return hold
end

function P.covering(c,o,h,now)
    local v=c.block_carry
    if not v then return end
    if o.target_unique_index~=v.uid or o.target_object_address~=v.owner or not pilot(o)
        or now<v.at or now>=v.expires or now-v.last>.29 or o.damage_action
        or not o.gs_flags or o.gs_flags.guard_locked or (o.stamina_ratio or 0)<.16
        or not (o.guard_active or h and h:match("^cGuardReaction") or now-v.at<.14)
        or h=="cGuardEnd" then c.block_carry=nil;return end
    local q=o.hit_forecast
    if q and q.uid==v.uid and q.entry and q.entry<=.18 and q.flank and now+q.entry<v.impact-.04 then
        c.block_carry=nil;return
    end
    v.last=now
    o.gs_route="keep_guard_"..v.source
    return true
end
function P.continue_block(o,h,move,now)
    if not pilot(o) or not valid_flags(o) or not h or not h:match("^cGuardReaction")
        or o.guard_active~=true or o.gs_flags.guard~=true or o.gs_flags.guard_locked
        or not afford(o,43,.38) or o.hunter_motion_bank_id~=20 then return end
    local id=o.hunter_motion_id
    if id~=127 and id~=128 and id~=129 and id~=131 then return end
    -- f06b5a, 791.26: a second pulse caused Middle. R expired during
    -- that reaction. The hunter entered GuardEnd four frames before the
    -- new shot, too late to raise the sword again. Extend the held key.
    if move=="cRailgunShortRange" and o.motion_bank_id==2 and (o.motion_id==363 or o.motion_id==364)
        and o.action_frame and o.action_frame>=18 and o.action_frame<=60 and o.distance<=17
        and o.rail_point and o.rail_point_source=="warning" and (o.rail_point_age or 2)<.9 then
        local p=o.player_position
        if p and (p.x-o.rail_point.x)^2+(p.z-o.rail_point.z)^2<=8.25^2 then
            return (71-o.action_frame)/60+.53,"rail"
        end
    end
    local q=o.storm
    local pulse_window=.42
    -- The roll button can be queued well before the blade can move.
    -- Compare an observed overlap against the remaining time *after*
    -- that lock. A later RT press cannot take a buffered A back.
    if q and q.source=="point" and (q.gap or 1)<-.18 and q.last
        and o.quest_asset_id=="650002" and o.ground_uid==o.target_unique_index
        and o.ground_events and not o.ground_sensor_error and o.just_guard_action
        and (id==129 or id==131) and o.hunter_action_frame then
        local w=Defense.window(h,id,"dodge")
        if w and o.hunter_action_frame>=w[1] and o.hunter_action_frame<w[2] then
            pulse_window=pulse_window+min(.31,(w[2]-o.hunter_action_frame)/60)
        end
    end
    if q and q.source=="point" and q.lead>=.02 and q.lead<=pulse_window then
        return max(.34,q.last-now+.22),"pulse"
    end
    -- 8a0d50 L696: a frontal return pass entered the live forecast
    -- while the preceding discharge was still causing a guard reaction.
    -- Waiting for cGuardEnd lost the held block before the body arrived.
    local body=Hit.read(o,now)
    if body and body.source=="active" and Hit.guardable(body) and body.state=="intercept"
        and body.tracks==body.total and (body.total or 0)>0 and not body.flank
        and body.entry and body.entry>0 and body.entry<=.28
        and abs(body.impact_angle or 180)<=44 and abs(o.facing_bearing_deg or 180)<=52
        and body.danger_activation and body.danger_activation==body.activation
        and body.danger_set==o.body_attack_set then
        return body.entry+.18,"body"
    end
end
return P
