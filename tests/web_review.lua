-- Exercise actual Sensors.sample and Combat:step in a deterministic fixture.
local run=dofile("calibration/review_probes.lua")
local shadow=run({parts="shadow"})
local live=run({parts="live"})
assert(shadow.B_far_weak[2]=="approach" and shadow.B_far_weak[3]=="left_foot")
assert(shadow.E_off_axis[2]=="turn" and shadow.E_off_axis[3]=="left_foot")
for _,key in ipairs({"A_dim","B_far_weak","E_off_axis","F_high","H_rear"}) do
    assert(live[key][2]=="attack" and live[key][3]=="left_foot",key)
end
for _,key in ipairs({"C_close_weak","D_draw"}) do
    assert(live[key][2]=="attack" and live[key][3]=="active_head",key)
end
assert(live.G_empty[2]=="approach")
assert(live.I_no_weak[2]=="attack" and live.I_no_weak[3]=="head")
assert(live.J_turn[2]=="turn" and live.K_wrong_facing[2]~="attack")
assert(live.static_lit[1]==live.static_dim[1] and live.static_lit[2]==0)
assert(live.fixed_root[1]==live.swinging_joint[1] and live.fixed_root[1]>0)
assert(live.near_blocked[3]>0 and live.near_blocked[1]==0)
for _,a in ipairs(live.S1_petit) do assert(a~="attack" and a~="dodge") end
for _,a in ipairs({"cDodge","cDodgeFront","cDodgeLeft","cDodgeRight","cDodgeBack"}) do
    assert(live["S2_"..a][1]=="-")
end
assert(live.S3_switch[1]=="false" and live.S3_switch[2]=="-")
assert(live.S4_no_charge[1]==0 and live.S4_no_charge[2]<=.55)
assert(live.S5_enter_190[3]>live.S5_enter_419[3])
assert(live.S6_late[1]=="-" and live.S7_confirmed[1]=="release")
print("Published counterexamples: eleven part scenarios, progress, timeline, charge and roll gates passed")
