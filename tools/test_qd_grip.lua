-- Unit tests for libs/qd_grip.lua. Run: python tools/run_tests.py
local g = require("qd_grip")

local failed, passed = 0, 0
local function check(name, cond)
	if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. name) end
end
local function near(a, b, eps) return math.abs(a - b) <= (eps or 1e-3) end
local function nearAng(a, b, eps) local d = (a - b + 180) % 360 - 180 return math.abs(d) <= (eps or 1e-3) end
local function nearV(a, b, eps) return near(a[1], b[1], eps) and near(a[2], b[2], eps) and near(a[3], b[3], eps) end

do -- matrix <-> rotator round trip
	for _, r in ipairs({{0, 0, 0}, {10, 20, 30}, {-45, 170, -60}, {0, 87.1, 12.4}, {80, -30, 5}}) do
		local back = g.matToRot(g.rotMatrix(r[1], r[2], r[3]))
		check("roundtrip " .. table.concat(r, ","), nearAng(back.Pitch, r[1]) and nearAng(back.Yaw, r[2]) and nearAng(back.Roll, r[3]))
	end
end

do -- the reference sword reproduces its own tuned grip
	local rot, loc, info = g.autoGrip({X = 0.001, Y = -25.84, Z = 0.048}, {X = 6.588, Y = 36.523, Z = 1.423})
	check("sword axis", info.axis == "Y" and info.sign == -1 and info.pivotGrip)
	check("sword rot", nearAng(rot.Pitch, 0, 0.01) and nearAng(rot.Yaw, 87.1, 0.01) and nearAng(rot.Roll, 12.4, 0.01))
	check("sword loc", near(loc.X, 6.0) and near(loc.Y, 1.855) and near(loc.Z, -1.4))
end

local F = g.refFrame()
do -- an X-long weapon with the pivot at the handle end points its blade like the sword
	local rot, loc, info = g.autoGrip({X = 30, Y = 0, Z = 0}, {X = 40, Y = 3, Z = 1})
	check("x-long axis", info.axis == "X" and info.sign == 1 and info.pivotGrip)
	check("x-long blade dir", nearV(g.rotate(rot, {1, 0, 0}), F, 1e-6))
	check("x-long right-handed", nearV(g.rotate(rot, {0, 0, 1}), (function() local _, _, T = g.refFrame() return T end)(), 1e-6))
end

do -- head on the -Z side, pivot in the middle -> grip moved to near the handle end (+Z)
	local rot, loc, info = g.autoGrip({X = 0, Y = 0, Z = -2}, {X = 4, Y = 10, Z = 50})
	check("centred axis", info.axis == "Z" and info.sign == -1 and not info.pivotGrip)
	check("centred blade dir", nearV(g.rotate(rot, {0, 0, -1}), F, 1e-6))
	-- grip point (12 % of 100 cm from the +Z end: bounds -52..48 -> z = 48 - 12 = 36) lands on the reference location
	local gp = g.rotate(rot, {0, 0, 36})
	check("centred grip lands on ref", near(gp[1] + loc.X, 6.0) and near(gp[2] + loc.Y, 1.855) and near(gp[3] + loc.Z, -1.4))
end

do -- ranged: barrel +X straight along the aim, taller side up, thin side right
	local rot, loc, info = g.autoGrip({X = 10, Y = 0, Z = 4}, {X = 25, Y = 2, Z = 8}, {ranged = true})
	check("gun barrel fwd", nearV(g.rotate(rot, {1, 0, 0}), {1, 0, 0}, 1e-6))
	check("gun up", nearV(g.rotate(rot, {0, 0, 1}), {0, 0, 1}, 1e-6))
	local rot2 = g.autoGrip({X = 10, Y = 0, Z = -4}, {X = 25, Y = 2, Z = 8}, {ranged = true})
	check("gun flipped up", nearV(g.rotate(rot2, {0, 0, -1}), {0, 0, 1}, 1e-6) and nearV(g.rotate(rot2, {1, 0, 0}), {1, 0, 0}, 1e-6))
end

do -- pickups: long axis through the fist, thin axis out of the palm, bounds centre on the palm (+ lift), size cap
	local H = g.HOLD
	local function n3(v) local l = math.sqrt(v[1] ^ 2 + v[2] ^ 2 + v[3] ^ 2) return {v[1] / l, v[2] / l, v[3] / l} end
	local U = n3(H.fist)
	local rot, loc, sc, info = g.pickupHold({X = -1, Y = -15, Z = 1}, {X = 6, Y = 32, Z = 5}, {scale = 1.0})
	check("hold long Y", info.axis == "Y" and info.thin == "Z" and info.scaled)
	check("hold long -> fist", nearV(g.rotate(rot, {0, 1, 0}), U, 1e-6))
	local N = g.rotate(rot, {0, 0, 1})
	check("hold thin -> out of palm", near(N[1] * U[1] + N[2] * U[2] + N[3] * U[3], 0, 1e-6) and N[3] < -0.99)
	check("hold scale cap", near(sc, H.maxSize / 64, 1e-6))
	local c = g.rotate(rot, {-1 * sc, -15 * sc, 1 * sc})
	local lift = 5 * sc
	check("hold centre on palm", near(loc.X + c[1], H.palm[1] + N[1] * lift, 1e-6) and near(loc.Y + c[2], H.palm[2] + N[2] * lift, 1e-6)
		and near(loc.Z + c[3], H.palm[3] + N[3] * lift, 1e-6))
	local rot2, _, sc2, info2 = g.pickupHold({X = 0, Y = 0, Z = 10}, {X = 5, Y = 5, Z = 5}, {scale = 0.8})
	check("hold cube keeps up axis in the fist", info2.axis == "Z" and nearV(g.rotate(rot2, {0, 0, 1}), U, 1e-6))
	check("hold small not scaled", near(sc2, 0.8) and not info2.scaled)
	local rot3, _, _, info3 = g.pickupHold({X = 0, Y = 0, Z = 0}, {X = 5, Y = 5, Z = 1})
	check("hold coin flat face out", info3.thin == "Z" and info3.axis == "X" and g.rotate(rot3, {0, 0, 1})[3] < -0.99)
end

-- step 142: flat seat
do
	local refO = {rot = {Pitch = 0, Yaw = 87.1, Roll = 12.4}, loc = {6.0, 1.855, -1.4}, s = 1.0}
	local refT = {rot = {Pitch = 180, Yaw = 0, Roll = 0}, loc = {0, 2.7, 0}, s = 1.0}
	local r, l, s = g.flatSeat(refO, refT, refT, refO.s)
	local function sameRot(a, b)
		for i = 1, 3 do if not nearV(g.rotate(a, ({{1, 0, 0}, {0, 1, 0}, {0, 0, 1}})[i]), g.rotate(b, ({{1, 0, 0}, {0, 1, 0}, {0, 0, 1}})[i]), 1e-6) then return false end end
		return true
	end
	check("flat seat: reference unchanged", sameRot(r, refO.rot) and nearV(l, refO.loc, 1e-6) and near(s, 1.0))
	-- same template rotation, origin 2.7 cm further along the template: moves along the held weapon's axis only
	local r2, l2 = g.flatSeat(refO, refT, {rot = refT.rot, loc = {0, 0, 0}, s = 1.0})
	local d = g.rotate(refO.rot, {0, -2.7, 0})
	check("flat seat: offset follows the mesh axis", sameRot(r2, refO.rot) and nearV(l2, {6.0 + d[1], 1.855 + d[2], -1.4 + d[3]}, 1e-6))
	-- any mesh point: C * T == refO * inverse(refT) * T, checked on a point
	local T = {rot = {Pitch = -30, Yaw = 10, Roll = 5}, loc = {1, -2, 3}, s = 0.8}
	local r3, l3, s3 = g.flatSeat(refO, refT, T)
	local p = {4, -7, 2}
	local inBone = g.rotate(T.rot, {p[1] * T.s, p[2] * T.s, p[3] * T.s})
	inBone = {inBone[1] + T.loc[1] - refT.loc[1], inBone[2] + T.loc[2] - refT.loc[2], inBone[3] + T.loc[3] - refT.loc[3]}
	local m = g.rotMatrix(refT.rot.Pitch, refT.rot.Yaw, refT.rot.Roll)
	local inRef = {m[1][1] * inBone[1] + m[1][2] * inBone[2] + m[1][3] * inBone[3], m[2][1] * inBone[1] + m[2][2] * inBone[2] + m[2][3] * inBone[3],
		m[3][1] * inBone[1] + m[3][2] * inBone[2] + m[3][3] * inBone[3]}
	local want = g.rotate(refO.rot, inRef)
	want = {want[1] + refO.loc[1], want[2] + refO.loc[2], want[3] + refO.loc[3]}
	local got = g.rotate(r3, {p[1] * s3, p[2] * s3, p[3] * s3})
	got = {got[1] + l3[1], got[2] + l3[2], got[3] + l3[3]}
	check("flat seat: composed transform maps points", nearV(got, want, 1e-6) and near(s3, 0.8))
	-- a scaled reference (sword shown 1.2x): its handle stays put, other weapons keep their own scale
	local refO2 = {rot = refO.rot, loc = refO.loc, s = 1.2}
	local r4, l4, s4 = g.flatSeat(refO2, refT, refT, 1.2)
	check("flat seat: scaled reference unchanged", sameRot(r4, refO.rot) and nearV(l4, refO.loc, 1e-6) and near(s4, 1.2))
	local _, l5, s5 = g.flatSeat(refO2, refT, {rot = refT.rot, loc = refT.loc, s = 1.0})
	local h4 = g.rotate(refO.rot, {0, -2.7 * 1.2, 0}) -- the sword's bone point under its 1.2x grip
	local h5 = g.rotate(refO.rot, {0, -2.7, 0})
	check("flat seat: same bone point at the weapon's own scale", near(s5, 1.0)
		and nearV({l5[1] + h5[1], l5[2] + h5[2], l5[3] + h5[3]}, {refO.loc[1] + h4[1], refO.loc[2] + h4[2], refO.loc[3] + h4[3]}, 1e-6))

	-- step 144: pivot about the grip point
	local P = g.gripPoint(refO, refT)
	local hb = g.rotate(refO.rot, {0, -2.7, 0})
	check("grip point = reference bone point", nearV(P, {refO.loc[1] + hb[1], refO.loc[2] + hb[2], refO.loc[3] + hb[3]}, 1e-6))
	local Z0 = {Pitch = 0, Yaw = 0, Roll = 0}
	local r6, l6 = g.pivot(refO.rot, refO.loc, P, Z0)
	check("pivot: zero is identity", sameRot(r6, refO.rot) and nearV(l6, refO.loc, 1e-9))
	local Q = {Pitch = 0, Yaw = 0, Roll = 90}
	local r7, l7 = g.pivot(r3, l3, P, Q)
	local function place(r, l, s, q) local v = g.rotate(r, {q[1] * s, q[2] * s, q[3] * s}) return {v[1] + l[1], v[2] + l[2], v[3] + l[3]} end
	local before, after = place(r3, l3, s3, p), place(r7, l7, s3, p)
	local want7 = g.rotate(Q, {before[1] - P[1], before[2] - P[2], before[3] - P[3]})
	check("pivot: points turn about P", nearV(after, {P[1] + want7[1], P[2] + want7[2], P[3] + want7[3]}, 1e-6))
	-- UE convention: roll +90 maps controller +Y to -Z
	check("pivot: roll 90 maps +Y to -Z", nearV(g.rotate(Q, {0, 1, 0}), {0, 0, -1}, 1e-9))
	-- the bone point of a flat-seated weapon stays on P after the pivot
	local bp = place(r7, l7, s3, (function()
		local mT = g.rotMatrix(T.rot.Pitch, T.rot.Yaw, T.rot.Roll)
		local q = {-T.loc[1], -T.loc[2], -T.loc[3]}
		return {(mT[1][1] * q[1] + mT[1][2] * q[2] + mT[1][3] * q[3]) / T.s, (mT[2][1] * q[1] + mT[2][2] * q[2] + mT[2][3] * q[3]) / T.s,
			(mT[3][1] * q[1] + mT[3][2] * q[2] + mT[3][3] * q[3]) / T.s}
	end)())
	check("pivot: bone point stays in the fist", nearV(bp, P, 1e-6))

	-- step 145: long weapons slide forward so at most maxBack stays behind the fist
	local R0 = {Pitch = 0, Yaw = 0, Roll = 0}
	local F = {10, 0, 0}
	-- 150 cm shaft along X centred on the fist: 75 behind -> slide 55 toward +X... the far end from the fist is either; t = 0 -> +1 side
	local l8, k8 = g.buttSlide(R0, {10, 0, 0}, 1.0, {0, 0, 0}, {75, 3, 3}, F, 20, 90, 6)
	check("butt slide: 75 behind -> 20 behind", near(k8, 55) and nearV(l8, {65, 0, 0}, 1e-9))
	-- head toward -X: fist near the +X end with 50 behind -> moves toward -X by 30
	local l9, k9 = g.buttSlide(R0, {-15, 0, 0}, 1.0, {0, 0, 0}, {75, 3, 3}, F, 20, 90, 6)
	check("butt slide: toward the far end", near(k9, 30) and nearV(l9, {-45, 0, 0}, 1e-9))
	local _, k10 = g.buttSlide(R0, {10, 0, 0}, 1.0, {0, 0, 0}, {40, 3, 3}, F, 20, 90, 6)
	check("butt slide: short weapons untouched", k10 == 0)
	local _, k11 = g.buttSlide(R0, {10, 10, 0}, 1.0, {0, 0, 0}, {75, 3, 3}, F, 20, 90, 6)
	check("butt slide: fist off the shaft untouched", k11 == 0)
	local _, k12 = g.buttSlide(R0, {-45, 0, 0}, 1.0, {0, 0, 0}, {75, 3, 3}, F, 20, 90, 6)
	check("butt slide: already near the end untouched", k12 == 0)
	-- rotated + scaled + bounds origin: the fist ends 20 cm from the butt along the turned axis
	local Rr = {Pitch = 62, Yaw = -6, Roll = 30}
	local l13, k13 = g.buttSlide(Rr, {3, 1, 2}, 1.2, {0, 5, 0}, {4, 60, 4}, {3, 1, 2}, 20, 90, 6)
	local dY = g.rotMatrix(62, -6, 30)[2]
	local c13 = g.rotate(Rr, {0, 6, 0})
	local v13 = {3 - l13[1] - c13[1], 1 - l13[2] - c13[2], 2 - l13[3] - c13[3]}
	local t13 = v13[1] * dY[1] + v13[2] * dY[2] + v13[3] * dY[3]
	check("butt slide: turned and scaled", k13 > 0 and near(72 - math.abs(t13), 20))
	local d14, q14 = g.longAxis({Pitch = 0, Yaw = 90, Roll = 0}, {14, 35, 4})
	check("long axis: local Y turned by yaw 90 -> -X, ratio 2.5", nearV(d14, {-1, 0, 0}, 1e-9) and near(q14, 2.5))
	local _, q15 = g.longAxis(R0, {21, 21, 16})
	check("long axis: round shapes ratio 1", near(q15, 1.0))
	-- step 147: turn about an axis
	local q16 = g.axisRot({0, 0, 1}, 90)
	check("axis turn: 90 about Z maps X -> Y", nearV(g.rotate(q16, {1, 0, 0}), {0, 1, 0}, 1e-6))
	local k17 = {0.6, 0, 0.8}
	local q17 = g.axisRot(k17, 73)
	check("axis turn: the axis stays put", nearV(g.rotate(q17, k17), k17, 1e-6))
	local v17 = g.rotate(q17, {0, 1, 0})
	check("axis turn: perpendicular vector turns by the angle", near(v17[2], math.cos(math.rad(73))) and near(v17[1] * 0.8 - v17[3] * 0.6, -math.sin(math.rad(73))))
	-- step 148: grip trim
	local b18r, b18l = {Pitch = 12, Yaw = 87, Roll = -30}, {6, 2, -1.4}
	local z18r, z18l = g.trimApply(b18r, b18l, {rot = {Pitch = 0, Yaw = 0, Roll = 0}, loc = {0, 0, 0}})
	check("trim: zero trim is identity", nearV(z18l, b18l, 1e-9) and near(z18r.Yaw, 87))
	local n18r, n18l = {Pitch = -40, Yaw = 10, Roll = 65}, {-3, 11, 4}
	local tr18, cap18 = g.trimFrom(b18r, b18l, n18r, n18l)
	local a18r, a18l = g.trimApply(b18r, b18l, tr18)
	local p18 = {3, -7, 20}
	check("trim: trimFrom then trimApply lands on the target", not cap18 and nearV(a18l, n18l, 1e-6)
		and nearV(g.rotate(a18r, p18), g.rotate(n18r, p18), 1e-6))
	local tr19, cap19 = g.trimFrom(b18r, b18l, b18r, {b18l[1] + 90, b18l[2], b18l[3]}, 40)
	check("trim: slide capped at maxCm", cap19 and nearV(tr19.loc, {40, 0, 0}, 1e-6))
end

-- step 149: turnWithHand (hand turned by D and moved by t since entry; the weapon frozen in the room)
do
	local function tr(D, v) local m = g.rotMatrix(D.Pitch, D.Yaw, D.Roll) return {m[1][1] * v[1] + m[1][2] * v[2] + m[1][3] * v[3], m[2][1] * v[1] + m[2][2] * v[2] + m[2][3] * v[3], m[3][1] * v[1] + m[3][2] * v[2] + m[3][3] * v[3]} end
	local function sub(a, b) return {a[1] - b[1], a[2] - b[2], a[3] - b[3]} end
	local r0, l0, gp = {Pitch = 20, Yaw = 87, Roll = -75}, {6, 2, -1.4}, {4, 0.5, -3}
	local R0 = g.rotMatrix(r0.Pitch, r0.Yaw, r0.Roll)
	local function frozen(D, t)
		return g.matToRot({tr(D, R0[1]), tr(D, R0[2]), tr(D, R0[3])}), tr(D, sub(l0, t))
	end
	local fr, fl = frozen({Pitch = 0, Yaw = 0, Roll = 0}, {0, 0, 0})
	local nr, nl2 = g.turnWithHand(r0, l0, fr, fl, gp)
	check("turnWithHand: hand still = unchanged", nearAng(nr.Pitch, r0.Pitch) and nearAng(nr.Yaw, r0.Yaw) and nearAng(nr.Roll, r0.Roll) and nearV(nl2, l0, 1e-6))
	local t = {-9, 1, 2}
	fr, fl = frozen({Pitch = 0, Yaw = 0, Roll = 0}, t)
	nr, nl2 = g.turnWithHand(r0, l0, fr, fl, gp)
	check("turnWithHand: pure move = same slide as the freeze", nearV(nl2, fl, 1e-6) and nearAng(nr.Roll, r0.Roll))
	for _, D in ipairs({{Pitch = 0, Yaw = 0, Roll = 70}, {Pitch = 25, Yaw = -40, Roll = 15}}) do
		fr, fl = frozen(D, t)
		nr, nl2 = g.turnWithHand(r0, l0, fr, fl, gp)
		local N = g.rotMatrix(nr.Pitch, nr.Yaw, nr.Roll)
		local axesOk = nearV(N[1], g.rotate(D, R0[1]), 1e-6) and nearV(N[2], g.rotate(D, R0[2]), 1e-6) and nearV(N[3], g.rotate(D, R0[3]), 1e-6)
		local d = g.rotate(D, sub(l0, gp))
		local gc = tr(D, sub(gp, t))
		check("turnWithHand: weapon turned like the hand " .. D.Roll, axesOk)
		check("turnWithHand: fist point stays in the room " .. D.Roll, nearV(nl2, {gc[1] + d[1], gc[2] + d[2], gc[3] + d[3]}, 1e-6))
	end
end
-- step 151: turnInFist (incremental: weapon frozen at last frame's room pose; hand turned by D and moved by t since)
do
	local function tr(D, v) local m = g.rotMatrix(D.Pitch, D.Yaw, D.Roll) return {m[1][1] * v[1] + m[1][2] * v[2] + m[1][3] * v[3], m[2][1] * v[1] + m[2][2] * v[2] + m[2][3] * v[3], m[3][1] * v[1] + m[3][2] * v[2] + m[3][3] * v[3]} end
	local function sub(a, b) return {a[1] - b[1], a[2] - b[2], a[3] - b[3]} end
	local function lin(a, x, b, y) return {a[1] * x + b[1] * y, a[2] * x + b[2] * y, a[3] * x + b[3] * y} end
	local r0, l0, P = {Pitch = 20, Yaw = 87, Roll = -75}, {6, 2, -1.4}, {10, -0.3, 3.7}
	local R0 = g.rotMatrix(r0.Pitch, r0.Yaw, r0.Roll)
	local function frozen(D, t) return g.matToRot({tr(D, R0[1]), tr(D, R0[2]), tr(D, R0[3])}), tr(D, sub(l0, t)) end
	local function held(r, l, u) local N = g.rotMatrix(r.Pitch, r.Yaw, r.Roll) return {l[1] + N[1][1] * u[1] + N[2][1] * u[2] + N[3][1] * u[3], l[2] + N[1][2] * u[1] + N[2][2] * u[2] + N[3][2] * u[3], l[3] + N[1][3] * u[1] + N[2][3] * u[2] + N[3][3] * u[3]} end
	local v = sub(P, l0)
	local u0 = {R0[1][1] * v[1] + R0[1][2] * v[2] + R0[1][3] * v[3], R0[2][1] * v[1] + R0[2][2] * v[2] + R0[2][3] * v[3], R0[3][1] * v[1] + R0[3][2] * v[2] + R0[3][3] * v[3]}
	local I = {Pitch = 0, Yaw = 0, Roll = 0}
	local fr, fl = frozen(I, {0, 0, 0})
	local nr, nl, ds = g.turnInFist(r0, l0, fr, fl, P, 1, -60, 60)
	check("turnInFist: hand still = unchanged", nearAng(nr.Pitch, r0.Pitch) and nearAng(nr.Yaw, r0.Yaw) and nearAng(nr.Roll, r0.Roll) and nearV(nl, l0, 1e-6) and near(ds, 0, 1e-9))
	fr, fl = frozen(I, lin(R0[2], 5, R0[3], -3))
	nr, nl, ds = g.turnInFist(r0, l0, fr, fl, P, 1, -60, 60)
	check("turnInFist: sideways move = weapon follows the hand", nearV(nl, l0, 1e-6) and near(ds, 0, 1e-6) and nearAng(nr.Yaw, r0.Yaw))
	fr, fl = frozen(I, lin(R0[1], 4, R0[2], 2))
	nr, nl, ds = g.turnInFist(r0, l0, fr, fl, P, 1, -60, 60)
	check("turnInFist: move along the shaft slides the grip", near(ds, 4, 1e-6) and nearV(nl, sub(l0, lin(R0[1], 4, R0[2], 0)), 1e-6))
	nr, nl, ds = g.turnInFist(r0, l0, fr, fl, P, 1, -60, 2.5)
	check("turnInFist: slide clamped", near(ds, 2.5, 1e-9) and nearV(nl, sub(l0, lin(R0[1], 2.5, R0[2], 0)), 1e-6))
	nr, nl, ds = g.turnInFist(r0, l0, fr, fl, P, nil)
	check("turnInFist: no axis = no slide", near(ds, 0, 1e-9) and nearV(nl, l0, 1e-6))
	for _, D in ipairs({{Pitch = 0, Yaw = 0, Roll = 70}, {Pitch = 25, Yaw = -40, Roll = 15}}) do
		fr, fl = frozen(D, {0, 0, 0})
		nr, nl, ds = g.turnInFist(r0, l0, fr, fl, P, nil)
		local N = g.rotMatrix(nr.Pitch, nr.Yaw, nr.Roll)
		check("turnInFist: weapon turned like the hand " .. D.Roll, nearV(N[1], g.rotate(D, R0[1]), 1e-6) and nearV(N[2], g.rotate(D, R0[2]), 1e-6) and nearV(N[3], g.rotate(D, R0[3]), 1e-6))
		check("turnInFist: handle stays in the fist " .. D.Roll, nearV(held(nr, nl, u0), P, 1e-6))
		fr, fl = frozen(D, {-9, 1, 2})
		nr, nl, ds = g.turnInFist(r0, l0, fr, fl, P, 2, -60, 60)
		check("turnInFist: turn + move keeps the slid point in the fist " .. D.Roll, nearV(held(nr, nl, {u0[1], u0[2] + ds, u0[3]}), P, 1e-6) and math.abs(ds) > 1e-3)
	end
end
print(string.format("qd_grip: %d passed, %d failed", passed, failed))
return failed
