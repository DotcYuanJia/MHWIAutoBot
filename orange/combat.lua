-- Stable controller entry point. Each stage owns one part of the
-- decision. Only the resolved order is handed to the input bridge.
local Combat={}
Combat.__index=Combat
local Flow=require("orange.policy.flow")
local Resolve=require("orange.policy.resolve")
local Interrupt=require("orange.policy.interrupt")
local Offense=require("orange.policy.offense")
local Initiative=require("orange.policy.initiative")
local Travel=require("orange.policy.travel")
local Items=require("orange.policy.items")
local Contact=require("orange.policy.contact")
local Mount=require("orange.policy.mount")
local Roar=require("orange.policy.roar")
local Sequence=require("orange.policy.sequence")
local Sneak=require("orange.sneak")
local Wake=require("orange.wakeup")
local Lifecycle=require("orange.action_lifecycle")
local Edge=require("orange.sharpness")
local Finishers=require("orange.finishers")
local Rules=require("orange.policy.rules")
local number=Rules.number

Combat.can_use=Items.can_use
Combat.powder_receipt=Items.powder_receipt
Combat.reserve_item=Items.reserve_item
Combat.use=Items.use
Combat.item_dispatched=Items.item_dispatched
Combat.item_rejected=Items.item_rejected
Combat.heal_item=Items.heal_item
Combat.add_side_item=Items.add_side_item
Combat.body_threat=Contact.body_threat
Combat.plan_offset=Contact.plan_offset
Combat.protect_combo=Contact.protect_combo
Combat.combo_defense=Contact.combo_defense
Combat.cross_mounted=Mount.cross_mounted
Combat.steer_mount=Mount.steer_mount
Combat.rescue_knockdown=Mount.rescue_knockdown
Combat.answer_roar=Roar.answer_roar
Combat.cancel_swing=Sequence.cancel_swing
Combat.prepare_move=Sequence.prepare_move
Combat.defend=require("orange.policy.defense")

local stages={
    {"observe",require("orange.policy.observe").read},
    {"monster_ride",require("orange.policy.monster_ride").step},
    {"transit",Travel.route},
    {"recovery",Interrupt.recovery},
    {"opening",require("orange.policy.opening").read},
    {"initiative",Initiative.plan},
    {"threat",Interrupt.threat},
    {"opener",Interrupt.openers},
    {"follow",Offense.follow},
    {"sequence",Sequence.step},
    {"travel",Travel.ground},
    {"approach",require("orange.policy.approach").step},
    {"strike",Offense.strike},
}

function Combat.new(config)
    return setmetatable({
        opener = Sneak.new(config), wake = Wake.new(config),
        config = config or {}, next_input = 0, next_evade = 0, next_mount = 0,
        retries = {}, last_move = nil, evaded = false, side = "left",
    }, Combat)
end

function Combat:emit(now, interval, action, reason, extras)
    self.next_input = now + interval
    self.last_input,self.last_input_at=action,now
    local out = extras or {}
    -- Shift becomes Focus Strike in melee focus. The hunter remained in
    -- cAimIdle and repeatedly entered cPenetrateSlashHigh during the final
    -- retreat of 1d496e. Keep moving until the focus exit is acknowledged.
    if out.sprint and self.melee_focus then
        out.sprint = false
        out.side_item, out.item_mode = nil, nil
        if now >= (self.next_focus_exit or 0) then
            out.exit_focus = true
            self.next_focus_exit = now + .5
        end
        self.next_input = now + .12
        reason = "leave melee focus while moving"
    end
    out.action = action
    return out, reason
end


function Combat:invalidate()
    self.rise_probe,self.ride_arrival=nil,nil
    self.horn_next,self.roll_probe,self.roll_heading,self.pass_sample=nil,nil,nil,nil
    self.intent_votes,self.intent_last,self.instinct_run,self.instinct_route=nil,nil,nil,nil
    self.instinct_seen,self.instinct_roll,self.instinct_wait=nil,nil,nil
    self.cut_check=nil
    self.rear_line,self.rear_after,self.rear_cut=nil,nil,nil
    self.burst_turn=nil
    self.sky=nil
    self.combat_return,self.escape_ride_after,self.retreat_at=nil,nil,nil
    self.narrow_sample=nil
    self.sheath_sample,self.sheathe_rate=nil,nil
    self.on_monster=nil
    self.foothold=nil
    self.reach_sample,self.closing_path,self.next_close_roll=nil,nil,nil
    self.front,self.read_again,self.jab_sweep,self.incoming_jab=nil,nil,nil,nil
    self.free_lane=nil
    self.hover=nil
    self.strong_end=nil
    self.edge_until,self.block_aim_until=nil,nil
    self.aim_again,self.aim_renew=nil,nil
    Lifecycle.reset(self)
    self.next_input,self.next_evade,self.next_chain=0,0,0
    self.guard_until,self.tackle_setup,self.offset_cast=nil,nil,nil
    self.down_roll,self.glide_wait,self.guard_refill=nil,nil,nil
    self.horn_step,self.horn_turn,self.clear_edge=nil,nil,nil
    self.wing_plan,self.wing_ready,self.return_step,self.aimed_guard=nil,nil,nil,nil
    self.return_pivot=nil
    self.offset_probe,self.sharpening,self.radial_queue=nil,nil,nil
    self.burst_sent,self.burst_guard,self.beam_guard=nil,nil,nil
    self.spark_course,self.ground_guard,self.ground_input=nil,nil,nil
    self.hunter_move,self.last_move,self.enemy_motion,self.frame=nil,nil,nil,nil
    self.lane,self.ride_lane,self.escape_step,self.early_roll=nil,nil,nil,nil
    self.orbit,self.last_input,self.last_input_at=nil,nil,nil
    self.chain_state,self.body_key,self.body_sample,self.body_reacted=nil,nil,nil,nil
    self.reading,self.pivot,self.before_hunter,self.intercept=nil,nil,nil,nil
    self.topple,self.roll_entry,self.clear_ray,self.deferred_roll=nil,nil,nil,nil
    self.charge_bridge,self.block_carry=nil,nil
    self.rise_hold,self.rise_sent,self.stopped_slide=nil,nil,nil
    self.last_counter,self.counter_edge,self.slam_wait=nil,nil,nil
    self.drift_step=nil
    self.return_arc,self.post_tech=nil,nil
    self.route_pending,self.armor_hold,self.blade_observation,self.cover_retry=nil,nil,nil,nil
    self.storm=nil
    self.armed_phase,self.armed_action=nil,nil
    self.finisher,self.pierce_follow,self.counter_until=nil,nil,nil
    self.next_focus,self.next_focus_strike,self.weak_adjust,self.focus_attempts=nil,nil,nil,nil
    self.checked_rail_head,self.await_focus,self.finish_after=nil,nil,nil
    self.spark,self.spark_start,self.strong_recovery=nil,nil,nil
end

function Combat:step(obs,now)
    if type(obs)~="table" or not number(now) then return nil,"invalid sample" end
    obs.duel,obs.blade_track,obs.face_step,obs.offset_timing,obs.guard_renew=nil,nil,nil,nil,nil
    obs.horn_line,obs.queued_guard,obs.air_rail,obs.front_read,obs.horn_window=nil,nil,nil,nil,nil
    obs.wing_plan,obs.wing_trail,obs.wing_prep,obs.wing_carry=nil,nil,nil,nil
    obs.approach_cost,obs.jab_recovery=nil,nil
    obs.rear_attack,obs.offset_plan=nil,nil
    obs.hunt_mode,obs.offense,obs.interaction=nil,nil,nil
    obs.clearance,obs.remote_current=nil,nil
    -- Handles can change even when a quest reuses a numeric enemy ID.
    -- Preserve the pouch and item receipts across an encounter boundary.
    local replaced=self.last_uid and (self.last_uid~=obs.target_unique_index or
        self.last_owner and obs.target_object_address and self.last_owner~=obs.target_object_address)
    if replaced or self.sample_time and now<self.sample_time then
        self:invalidate()
        self.wake,self.opener=Wake.new(self.config),Sneak.new(self.config)
        self.rescue,self.rescue_attempted,self.ride_point,self.ride_recovery=nil,nil,nil,nil
    end
    self.sample_time=now
    if obs.mounted==false then self.orbit,self.hover,self.ride_arrival=nil,nil,nil end
    self.last_uid,self.last_owner=obs.target_unique_index,obs.target_object_address
    Lifecycle.observe(self,obs,now)
    Finishers.observe(self,obs,now)
    Edge.observe(self,obs,now)
    local ctx={}
    local intent,detail,stage=Flow.run(stages,self,obs,now,ctx)
    local proposed=intent and intent.action
    if stage~="monster_ride" then intent,detail=Resolve.step(self,obs,now,intent,detail) end
    obs.decision_stage=ctx.response or stage
    Initiative.record(self,obs,now,ctx,intent)
    if proposed~=(intent and intent.action) then
        obs.decision_change={from=proposed or "hold",to=intent and intent.action or "hold"}
    else
        obs.decision_change=nil
    end
    return intent,detail
end
return Combat
