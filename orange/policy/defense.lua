-- One request flows through the same response priorities in every hunt.
local Flow=require("orange.policy.flow")
local Guard=require("orange.policy.guard")
local Evade=require("orange.policy.evade")
local stages={
    {"danger",require("orange.policy.danger").read},
    {"contact",require("orange.policy.priority").step},
    {"discharge",require("orange.policy.field").step},
    {"commitment",require("orange.policy.cast").step},
    {"projectile",Guard.projectile},
    {"guard",Guard.contact},
    {"counter",require("orange.policy.counter").step},
    {"timing",Evade.timing},
    {"evade",Evade.step},
    {"footwork",require("orange.policy.footwork").step},
}
return function(self,obs,now,move,category)
    return Flow.run(stages,self,obs,now,{move=move,category=category})
end
