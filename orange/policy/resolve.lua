-- Roll transitions, steering and lifecycle accounting for the final controller order.
local GSDefense=require("orange.gs_defense")
local GSPlan=require("orange.gs_planner")
local Progress=require("orange.progress_tracker")
local Lifecycle=require("orange.action_lifecycle")
local Edge=require("orange.sharpness")
local Duel=require("orange.duel")
local Wing=require("orange.wing_intercept")
local FieldRoute=require("orange.field_route")
local Approach=require("orange.approach")
local Instinct=require("orange.instinct")
local M={}

function M.step(self,obs,now,intent,detail)
    if intent and intent.instinct and (intent.action=="dodge" or intent.action=="guard") then
        self.block_aim_until=now+(intent.duration or .16)+.035
    end
    if obs.hunt_mode=="seikret" or obs.hunt_mode=="rescue" or obs.hunt_mode=="travel" then
        Progress.interrupt(self)
        Lifecycle.record(self,obs,now,intent,detail)
        return intent,detail
    end
    local route,start=GSPlan.roll_input(obs,self.hunter_move,intent)
    if route=="wait" then
        self.next_input=now+.065
        intent,detail=nil,"wait for roll exit before attacking"
    elseif route=="roll_tackle" then
        if self.roll_entry and self.roll_entry==self.hunter_since then
            self.next_input=now+.07
            intent,detail=nil,"await confirmed shoulder transition"
        else
            self.next_input,self.charge_until,self.roll_entry=now+.17,nil,self.hunter_since
            obs.gs_route,obs.tackle_lead_frames=route,start
            intent,detail={action="tackle",tackle_source=route,duration=.11},"shoulder from confirmed roll"
            GSDefense.expect(self,obs,now,intent)
        end
    end
    if not intent and detail=="riding to target" then
        intent=Edge.request(self,obs,now,self.hunter_move)
        if intent then detail="sharpen during automatic ride" end
    end
    local hold=GSDefense.roll_exit(obs,self.hunter_move,self.last_move,intent)
        or GSPlan.keep_drawn(obs,self.hunter_move,intent)
    if hold then
        detail=hold
        self.next_input=math.min(self.next_input,now+.08)
    end
    if (intent and intent.action~="approach") or obs.damage_action or obs.mounted or obs.slinger_aim_active then
        Progress.interrupt(self)
    end
    if not (obs.air_rail and obs.air_rail.control
        or intent and (intent.rear_step or intent.rear_strike or intent.instinct or intent.horn_route)) then
        local guided,order,note=Wing.guide(self,obs,now,intent,detail)
        if guided then intent,detail=order,note
        else intent,detail=Duel.guide(self,obs,now,intent,detail) end
    end
    if not (intent and (intent.instinct or intent.horn_route)) then
        intent,detail=FieldRoute.guide(self,obs,now,self.hunter_move,intent,detail)
        intent,detail=Approach.choose(self,obs,now,self.hunter_move,self.last_move,intent,detail)
    end
    -- A route chosen after the first gate is still a real sprint.
    if intent and intent.sprint then
        local reserved=GSPlan.keep_drawn(obs,self.hunter_move,intent)
        if reserved then
            detail=reserved
            self.next_input=math.min(self.next_input,now+.08)
        end
    end
    FieldRoute.roll_lane(self,obs,now,self.hunter_move,intent)
    intent,detail=FieldRoute.roll_input(self,obs,now,self.hunter_move,intent,detail)
    Instinct.record(self,obs,now,intent)
    Lifecycle.record(self,obs,now,intent,detail)
    return intent,detail
end

return M
