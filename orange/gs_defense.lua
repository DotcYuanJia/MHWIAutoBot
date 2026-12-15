-- Great Sword recovery routes observed in the local wp00 tracks. A
-- transition may be requested earlier than the action can start. Recheck
-- action, clip, facing and estimated arrival before spending an input.
local GS={}
local native=require("orange.gs_windows")
-- Bank 20, Wp00Cancel and HunterCommonCancel. Pre-input opens
-- before the action route. See calibration/native/motion.json.
local rolls={
    [60]={name="cDodgeFront",guard={10,38,71}, tackle={15,37,64},dodge={45,65,71},sheathe={18,42,71}},
    [61]={name="cDodgeLeft", guard={18,38,68}, tackle={15,30,68},dodge={48,68,68},sheathe={0,55,68}},
    [62]={name="cDodgeRight",guard={10,38,68}, tackle={15,35,68},dodge={48,68,68},sheathe={0,55,68}},
    [63]={name="cDodgeBack", guard={10,50,81}, tackle={25,49,77},dodge={57,78,81},sheathe={0,62,81}},
}
local Stow=require("orange.stow")
local exit_roll=Stow.windows
rolls[60].offset={15,39,71}
rolls[61].offset={15,30,68}
rolls[62].offset={15,30,68}
rolls[63].offset={25,57,81}
local walk_offset={[341]={0,0,144},[342]={0,0,107},[346]={0,0,128}}
local walk_guard={[341]={0,0,144},[342]={0,0,107},[345]={0,0,166},[346]={0,10,128}}
local walk_dodge={[341]={0,0,144},[342]={0,0,107},[345]={0,0,166},[346]={0,0,128}}
local post_guard={
    [129]={"cGuardReaction_Tech",{40,40,90}},
    [131]={"cGuardReaction_TechMiddle",{55,55,109}},
    [218]={"cSpiritSideSlash",{130,130,171}},[281]={"cSpiritSideSlash",{130,130,171}},
    [282]={"cSpiritSideSlash",{130,130,171}},[477]={"cParrySlashHit",{189,189,216}},
    [479]={"cParrySlashHit",{86,86,216}},[480]={"cParrySlashHit",{86,86,216}},
    [483]={"cCloseSlash",{124,124,248}},[484]={"cCloseMove",{39,39,139}},
    [533]={"cPenetrateSlash",{140,140,213}},[536]={"cPenetrateSlash",{137,137,192}},
    [537]={"cPenetrateSlash",{137,137,192}},[538]={"cPenetrateSlash",{137,137,192}},
}
local step_exit={
    cVerticalSlash={213,62,80}, cStrongVerticalSlash={237,81,124},
    cSpiritVerticalSlash2={248,184,219},
}
function GS.window(a,id,route)
    local known=native[a] and native[a][id] and native[a][id][route]
    if known then return known end
    local roll=rolls[id]
    if roll and (a==roll.name or a=="cDodge") then return roll[route] end
    if route=="dodge" and (id==4 and a=="cWpDodgeOff" or id==3 and a=="cWpMoveOff") then
        return exit_roll[a]
    end
    if route=="guard" and (a=="cAttackToWalk" or a=="cAttackToWalkLater") then
        return walk_guard[id]
    end
    -- eeec02 683.92: control flags low on 341 but an immediate
    -- dodge was legal. A fixed ten-frame buffer fired far too soon.
    if route=="dodge" and (a=="cAttackToWalk" or a=="cAttackToWalkLater") then
        return walk_dodge[id]
    end
    if route=="dodge" and a=="cGuardReaction_Tech" and id==129 then return {20,40,90} end
    if route=="dodge" and a=="cGuardReaction_TechMiddle" and id==131 then return {36,55,109} end
    local g=post_guard[id]
    if route=="guard" and g and a and a:sub(1,#g[1])==g[1] then return g[2] end
    if route=="offset" and (a=="cAttackToWalk" or a=="cAttackToWalkLater") then
        return walk_offset[id]
    end
    if route=="offset" and a=="cGuardReaction_Tech" and id==129 then return {10,32,90} end
end

-- Reconcile every path that can press Shift, including retreat, with
-- the next defensive cancel. A turn alone must not send another Shift.
function GS.roll_exit(o,h,move,intent)
    if not intent or o.target_profile~="rey_dau" or not o.target_found or o.weapon_type~=0
        or o.mounted or o.drawn~=true or o.hunter_motion_bank_id~=20
        or not (intent.sprint or intent.action=="sheathe" or intent.action=="sprint") then return end
    local w=GS.window(h,o.hunter_motion_id,"sheathe")
    local f=o.hunter_action_frame
    if not w or type(f)~="number" then return end
    local delay=math.max(0,w[2]-f)+Stow.delay(o,true)*60+6
    local chain=o.threat_timeline or {}
    local plan=o.combat_plan or {}
    local danger=chain.phase or chain.takeoff or o.rey_spark_frame or o.rail_escape
        or (o.enemy_intent and o.enemy_intent.change_requested)
        or (o.body_attack_shapes or 0)>0 or (plan.event_frames and plan.event_frames<delay)
    local gap=o.rey_recovery_frames or 0
    local can_chase=gap>=delay+12 or o.in_combat==false or move=="cGlide"
        or move=="cSearchFly" or move=="cSmellSearchMaxFly" or move=="cSmellSearchMinFly"
        or intent.close_route=="roll_stow" and o.approach_cost and o.approach_cost.choice=="roll_stow"
            and (o.approach_cost.window or 0)*60>=delay+11 and not (o.storm or o.ground_escape or o.beam_events)
        or (o.distance or 0)>=42
    local safe=not danger and can_chase and f>=w[1] and f<=w[3]
    o.roll_sheathe={from=h,frame=f,pre=w[1],start=w[2],dodge_in=delay,
        allowed=safe,reason=danger and "threat" or not can_chase and "unproven_gap"
            or safe and "chase" or "window"}
    if safe then return end
    intent.sprint=false
    if intent.action=="sprint" then intent.action="strafe" end
    if intent.action=="sheathe" then intent.action="release" end
    return "keep roll cancel available"
end

-- Earliest expected contact, in animation frames. Melee only, never a
-- beam or the delayed electric burst. Do not use another species' IDs.
local hooks={cHook=true,cHookLeftWing=true,cHookRightWing=true}
local sweeps={cSlashLeftDouble=86,cSlashRightDouble=87,
    cToSlashLeftDoubleSecond=87,cToSlashRightDoubleSecond=86}
function GS.contact(o,move,eta)
    local i,f=o.motion_id,o.action_frame
    if o.motion_bank_id~=2 or not f or not i then return end
    local aim,set,light
    if hooks[move] and (i==225 or i==226) and f<=40 then
        aim,set,light=30,6,true
    elseif move=="cTurningBite" and (i==128 or i==129) and f<=26 then
        aim,set,light=21,12,true
    elseif sweeps[move]==i and f<=115 then
        aim,set,light=85,2,true
    elseif move=="cTailSlam" and (i==256 or i==257) and f<=70 then
        aim,set=63,8
    elseif o.exchange and move=="cTailSwing" and (i==187 or i==188) and f<=225 then
        if f<=124 then aim,set,light=101,3,true else aim,set,light=174,15,true end
    elseif o.exchange and (move=="cTailAttackBackStep" or move=="cTailAttackBackStepToFly")
        and (i==106 or i==107 or i==108 or i==110) and f<=65 then
        aim,set,light=28,3,true
    elseif move=="cStungun" and (i==78 or i==79) and f<=43 then
        aim,set=34,1
    else return end
    local left=aim-f
    if (o.body_attack_shapes or 0)>0 then
        if set~=o.body_attack_set then return end
        local q=o.hit_forecast
        if eta and eta<.65 and q and q.source=="active" and q.complete and q.entry
            and q.danger_set==set and q.uid==o.target_unique_index and q.at==o.body_attack_at then
            -- The threatening slot may not be the closest slot. Replace
            -- the nominal frame even when the sweep is later than usual.
            left=q.entry*60
        elseif eta and eta<.65 then left=math.min(left,eta*60) end
    end
    return left,light,set
end

-- The caller supplies the guard delay for this precise action, in seconds.
function GS.choose(o,hunter,left,light,delay)
    if o.target_profile~="rey_dau" or not o.target_found or o.weapon_type~=0
        or o.drawn~=true or o.mounted~=false or o.hunter_motion_bank_id~=20
        or not left or left<4 or left>42 or o.distance>12 or o.damage_action or o.prone
        or o.guard_active or (o.stamina_ratio or 0)<.23 or (o.health_ratio or 0)<=0
        or not o.facing_bearing_deg or math.abs(o.facing_bearing_deg)>63 then return end
    local f,id=o.hunter_action_frame,o.hunter_motion_id
    if not f or not id then return end
    local roll=rolls[id]
    local valid_roll=roll and (hunter==roll.name or hunter=="cDodge")
    local frontal=math.abs(o.facing_bearing_deg)<=46 and math.abs(o.body_attack_facing_deg or 0)<=55
    local geometry=o.hit_forecast
    if geometry and geometry.uid==o.target_unique_index and geometry.at==o.body_attack_at
        and geometry.flank and geometry.eta then frontal=false end
    local allowed=valid_roll or step_exit[hunter] or hunter=="cTackle"
        or hunter=="cAttackToWalk" or hunter=="cAttackToWalkLater" or hunter=="cSideSlash"
    if not allowed then return end
    local guard=delay and delay*60
    if frontal and guard and guard<=left+1 and left<=guard+12 then
        return "guard",guard
    end
    -- A single LMB edge during a drawn roll is tackle. The same edge
    -- outside that route could buffer a new slash, so never infer from
    -- the dodge name or a sheathed bank alone.
    local w=(valid_roll or hunter=="cSideSlash" and id==214) and GS.window(hunter,id,"tackle")
    if light and w and f>=w[1] and f<=w[3] and o.health_ratio>=.60 and o.distance<=10
        and o.stamina_ratio>=.30 and math.abs(o.body_attack_facing_deg or 0)<=65 then
        local start=math.max(5,w[2]-f+1)
        if start<=left+1 and left<=start+14 then
            return valid_roll and "roll_tackle" or "side_tackle",start
        end
    end
    -- Strong slash f81 and the second true slash f184 can step into a
    -- guardable recovery well before their direct guard tracks. Move
    -- without Shift; R must wait for an actual compatible action.
    local step=step_exit[hunter]
    if frontal and step and id==step[1] and f>=step[2] and f+left<step[3]
        and left>=16 and left<=36 and math.abs(o.bearing_deg or 180)<=22
        and o.move_action_enabled~=false then return "step",16 end
end

-- Request and observed action are separate. Only a fresh animation (or
-- guard flag) acknowledges a request. The HP change is logged separately.
local function observed(o,a,h)
    if a=="guard" then return o.guard_active==true or h=="cGuard" or h:match("^cGuardReaction")~=nil end
    if a=="tackle" then return h=="cTackle" end
    return h=="cEscapeDodge" or h:match("^cAimDodge")~=nil
        or (h:match("^cDodge")~=nil and h~="cDodgeToRun" and h~="cDodgeToDash")
end

function GS.expect(c,o,now,input)
    if not input or not (input.action=="guard" or input.action=="dodge" or input.action=="tackle")
        or o.target_profile~="rey_dau" or not o.target_unique_index or not o.hunter_action_name then return end
    local a=input.action
    local h=c.hunter_move or ""
    local clip=o.hunter_motion_id
    local w=o.hunter_motion_bank_id==20 and GS.window(h,clip,a)
    if w and (not o.hunter_action_frame or o.hunter_action_frame<w[1] or o.hunter_action_frame>w[3]) then
        w=nil
    end
    local lead=(o.combo_defense or {}).start or o.tackle_lead_frames
        or (w and math.max(0,w[2]-(o.hunter_action_frame or 0))) or 0
    local lock=a=="dodge" and Stow.lock(o,h)
    if lock then lead=lock*60 end
    if a=="guard" and c.guard_until then lead=math.max(lead,60*(c.guard_until-now-.25)) end
    c.expected_defense={action=a,uid=o.target_unique_index,at=now,move=o.action_name,
        clip=o.motion_id,from=h,frame=o.hunter_action_frame,was_active=observed(o,a,h),
        expires=now+math.min(.80,.21+lead/60)}
end

function GS.observe(c,o,now,h)
    local p=c.expected_defense
    if not p then return end
    if not h or p.uid~=o.target_unique_index or now<p.at or now>p.expires+.32
        or o.target_profile~="rey_dau" then c.expected_defense=nil;return end
    local fresh=not p.was_active or p.from~=h or (p.frame and o.hunter_action_frame and o.hunter_action_frame+3<p.frame)
    local state
    if fresh and observed(o,p.action,h) then
        state="observed"
    elseif o.damage_action or o.prone or h:match("^cDie") then
        state="interrupted"
    elseif now>=p.expires then
        state="unconfirmed"
        -- Only re-open the current physical threat. The regular solver
        -- must still confirm range, timing, stamina and orientation.
        if p.move==o.action_name and p.clip==o.motion_id and c.rearmed_at~=c.move_started
            and (o.body_attack_shapes or 0)>0 and (o.body_attack_distance or 99)<=5
            and o.move_action_enabled==true and not o.mounted and (o.stamina_ratio or 0)>.22 then
            c.rearmed_at,c.next_evade,c.evaded,c.guard_until=c.move_started,now,false,nil
        end
    end
    if state then
        o.gs_response={id=p.id,action=p.action,source=p.from,request_at=p.at,elapsed=now-p.at,
            result=state,observed=h,loss_possible=o.damage_action==true}
        c.expected_defense=nil
    end
end
return GS
