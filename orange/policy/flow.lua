-- Only next advances to the following stage. A bare return ends the
-- current pipeline. In defense it gives offense control. A note without
-- a key is a deliberate hold, so lower priorities must not overwrite it.
local Flow={next={}}
function Flow.run(stages,controller,obs,now,ctx)
    for _,stage in ipairs(stages) do
        local key,note=stage[2](controller,obs,now,ctx)
        if key~=Flow.next then return key,note,stage[1] end
    end
end
return Flow
