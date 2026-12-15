-- One request flows through the same response priorities in every hunt.
local Flow=require("orange.policy.flow")
local Guard=require("orange.policy.guard")
local Evade=require("orange.policy.evade")
local Initiative=require("orange.policy.initiative")
local stages={
    {"danger",require("orange.policy.danger").read},
    {"interact",Initiative.classify},
    {"contact",require("orange.policy.priority").step},
    {"discharge",require("orange.policy.field").step},
    {"commitment",require("orange.policy.cast").step},
    {"arbitrate",Initiative.arbitrate},
    {"projectile",Guard.projectile},
    {"guard",Guard.contact},
    {"counter",require("orange.policy.counter").step},
    {"timing",Evade.timing},
    {"evade",Evade.step},
    {"footwork",require("orange.policy.footwork").step},
}
return function(self,obs,now,move,category,ctx)
    local d={move=move,category=category,offense=ctx and ctx.offense,strike=ctx and ctx.strike}
    local key,note,stage=Flow.run(stages,self,obs,now,d)
    if ctx and d.offense then
        ctx.interaction=d.interaction
        if not note then Initiative.resume(self,obs,now,ctx,d) end
    end
    return key,note,stage
end
