-- Unit tests for libs/qd_belt3d.lua (pure helpers). Run: python tools/run_tests.py
local m = require("qd_belt3d")
local b = require("qd_belt")

local failed, passed = 0, 0
local function check(name, cond)
	if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. name) end
end
local function near(x, c, eps) return type(x) == "number" and math.abs(x - c) <= (eps or 1e-6) end

do -- normalise to the size
	check("longest side = 9", near(m.fit(10, 5, 4, 9) * 20, 9))
	check("degenerate", m.fit(0, 0, 0, 9) == nil and m.fit(nil, 1, 1, 9) == nil and m.fit(1, 1, 1, 0) == nil)
	local sc = m.fit(20, 3, 10, 9) -- flat: min extent 6 * 0.225 = 1.35 cm -> widened to 1.5 cm, longest 10 cm
	check("flat widened", near(2 * 3 * sc, 1.5, 1e-6) and near(2 * 20 * sc, 10))
	check("flat widened but capped at 14", near(2 * 100 * m.fit(100, 1, 5, 9), 14.0, 1e-6))
	check("normal model untouched", near(m.fit(20, 15, 12, 9), 9 / 40))
end
do -- hull
	check("k small model floor", near(m.hullK(4), 1.15) and near(m.hullK(9), 1.10))
	check("k big model 10 percent", near(m.hullK(20), 1.10))
	check("k factor", near(m.hullKFor(1.1, 0.6), 1.06))
	local mx, my, mz, hx, hy, hz, hs = m.hullXform(0.2, 1.1, 10, -5, 3)
	check("mesh centre on pivot", near(mx + 10 * 0.2, 0) and near(my - 5 * 0.2, 0) and near(mz + 3 * 0.2, 0))
	check("hull centre on pivot", near(hx + 10 * hs, 0) and near(hy - 5 * hs, 0) and near(hz + 3 * hs, 0) and near(hs, 0.22))
end
do -- layout agrees with the belt's slot positions
	local x, y = m.slotLocal(33, 24, -8)
	local bx, by = b.slotPos(0, 0, 0, 33, 24)
	check("slotLocal = slotPos", near(x, bx) and near(y, by))
	check("height", select(3, m.slotLocal(10, 24, -8)) == -8)
	local p, yw, r = m.modelRot(-33, 35)
	check("model rotation", p == 35 and yw == -33 and r == 0)
end
do -- outline states mirror the card frames
	local k, f, mf = m.hullState(true, false, false, false)
	check("hover gold + grows", k == "gold" and f == 1.0 and mf == m.HOVER_F)
	k, f, mf = m.hullState(false, true, false, false)
	check("selected cyan thin", k == "cyan" and f == m.CYAN_F and mf == 1.0)
	k = m.hullState(true, true, false, false)
	check("both = gold", k == "gold")
	check("peek grey, no growth", select(1, m.hullState(true, true, true, false)) == "grey" and select(3, m.hullState(true, true, true, false)) == 1.0)
	-- step 120: can't-use shell: below hover and peek, above selection; held = none
	check("off beats selection", select(1, m.hullState(false, true, false, false, true)) == "off")
	check("hover beats off", select(1, m.hullState(true, false, false, false, true)) == "gold")
	check("held: no off shell", select(1, m.hullState(false, false, false, true, true)) == nil)
	check("off shell no growth", select(3, m.hullState(false, false, false, false, true)) == 1.0)
	check("held none", m.hullState(true, true, false, true) == nil)
	check("idle none", m.hullState(false, false, false, false) == nil)
end
do -- label faces the head
	local p, y = m.labelRot(24, 0, -68, 0, 0, 0)
	check("label looks inward and up", near(y, 180) and p > 60 and p < 80)
	p, y = m.labelRot(0, 10, 0, 0, 0, 0)
	check("label yaw left", near(y, -90) and near(p, 0))
end
do -- chain tie
	local s, lx, ly, lz = m.tieXform(41, 1, 2, 3, 8)
	check("tie length", near(2 * 41 * s, 8))
	check("tie hangs below the strap", near(lz + 3 * s, -4) and near(lx + 1 * s, 0) and near(ly + 2 * s, 0))
	check("tie degenerate", m.tieXform(0, 0, 0, 0, 8) == nil)
	local s2, _, _, lz2 = m.tieXform(41, 1, 2, 3, 8, true) -- step 88: standing up
	check("tie rises above the strap", near(lz2 + 3 * s2, 4))
	check("step 121: shoulder item hangs below its point", near(m.shoulderDz(10), -(m.SH_HANG_CM + 5)))
	check("hangDz up stands in the loop", near(m.hangDz(10, true), m.RING_H_CM / 2 + m.UP_GAP_CM + 5) and m.hangDz(10, true) - 5 <= -m.RING_H_CM / 2 + 1e-9)
	local loops0 = m.LOOPS
	m.LOOPS = true -- steps 161-167 loop mode
	check("hangDz down = -HANG_CM", near(m.hangDz(10, false), -m.HANG_CM))
	check("loopAng snaps front items", near(m.loopAng(-33), 63 + m.RING_YAW) and near(m.loopAng(0), 90 + m.RING_YAW) and near(m.loopAng(33), 118 + m.RING_YAW))
	do -- step 167: loop items tilt about where they cross the strap middle, which stays on the loop middle
		local r, dz = m.loopCentre(24, 4, 30)
		local t = math.rad(30)
		local u = 4 * (1 - 2 * m.LOOP_SINK_F)
		check("loopCentre crossing on the loop", near(r + u * math.sin(t), 24 * m.LOOP_R_F) and near(dz - u * math.cos(t), 0))
		check("loopTilt caps the lean", near(m.loopTilt(29.5), m.LOOP_TILT_DEG) and near(m.loopTilt(5), 5) and near(m.loopTilt(nil), 0))
		local r0, dz0 = m.loopCentre(24, 4, 0)
		check("loopCentre upright", near(r0, 24 * m.LOOP_R_F) and near(dz0, u))
		check("loop items hang partly below the strap", m.LOOP_SINK_F > 0 and m.LOOP_SINK_F <= 0.5 and dz0 < 4)
	end
	do -- step 167: loop items narrowed to the loop opening
		local sc, L = m.loopFit(1.0, 6, 2, 3)
		check("loopFit narrows wide items", near(2 * 6 * sc, m.LOOP_W_CM) and near(L, 2 * 6 * sc))
		local sc2, L2 = m.loopFit(1.0, 1, 1.5, 5)
		check("loopFit keeps narrow items", near(sc2, 1.0) and near(L2, 10))
		check("loop crossing inside the strap radius", m.LOOP_R_F < 0.96 and m.LOOP_LAB_CM > 0)
	end
	check("loopAng leaves others", m.loopAng(60) == nil and m.loopAng(98) == nil and m.loopAng(-120) == nil and m.loopAng(nil) == nil)
	m.LOOPS = loops0
	do -- step 168: no loops: front items stand on the strap where they are
		local l0 = m.LOOPS
		m.LOOPS = false
		check("no loops: front items keep their angle", near(m.loopAng(-33), -33) and near(m.loopAng(0), 0) and near(m.loopAng(33), 33))
		check("no loops: back/side items untouched", m.loopAng(60) == nil and m.loopAng(-120) == nil and m.loopAng(nil) == nil)
		local r0, dz0 = m.loopCentre(24, 4, 0)
		check("no loops: front item crosses the strap", near(r0, 24 * m.FRONT_R_F) and near(dz0, 4 * (1 - 2 * m.LOOP_SINK_F)))
		local sc = m.loopFit(1.0, 8, 2, 3)
		check("no loops: width cap", near(2 * 8 * sc, m.FRONT_W_CM))
		m.LOOPS = l0
	end
	check("loops off by default (step 168)", m.LOOPS == false)
	local ap, ay = m.arrowRot(60, 1)
	check("s92 next arrow points along increasing angle", near(ap, -90) and near(ay, 150))
	ap, ay = m.arrowRot(-60, -1)
	check("s92 prev arrow points along decreasing angle", near(ay, -150))
end
do -- ring: the loop centre lands on the belt centre; extents reach the radius
	local sx, sy, sz, lx, ly, lz = m.ringXform(6, 15, 28, 0, 3.5, -11.5, 24, 3)
	check("ring height", near(6 * sx, 3))
	check("ring round", near(15 * sy, 48) and near(28 * sz, 48))
	-- bounds centre (0, 3.5, -11.5) scaled, rotated pitch 90 (x' = -z, y' = y, z' = x), plus the loc = 0
	local px, py, pz = 0 * sx, 3.5 * sy, -11.5 * sz
	check("ring centred", near(lx + (-pz), 0) and near(ly + py, 0) and near(lz + px, 0))
	check("ring degenerate", m.ringXform(0, 1, 1, 0, 0, 0, 24, 3) == nil)
end
do -- cube band fallback
	local out = {x = {}, y = {}, yaw = {}, len = {}}
	local n = m.arcSegs(-110, 110, 12, 24, out)
	check("band count", n == 19)
	check("band symmetric", near(out.y[1], -out.y[n], 1e-9) and near(out.x[1], out.x[n], 1e-9))
	check("band tangent yaw", near(out.yaw[(n + 1) // 2], 90.0, 1e-6))
	check("band chord length", near(out.len[1], 2 * 24 * math.sin(math.rad(220 / 19) / 2) * 1.04))
	check("band single", m.arcSegs(0, 5, 12, 24, out) == 1)
	local n2 = m.arcSegs(-90, 90, 90, 24, out) -- step 169: yaw points along the tangent (cube X = length)
	local a1 = math.rad(out.yaw[1])
	check("band piece runs along the ring", near(math.cos(a1) * out.x[1] + math.sin(a1) * out.y[1], 0, 1e-9) and n2 == 2)
	check("band full ring", m.BAND_DEG1 - m.BAND_DEG0 >= 360 and m.BAND_T_CM > 0.4)
end

do -- step 153: shoulder slot move dead zone
	check("shMoved still", not m.shMoved(1, 2, 3, 10, 1.05, 2, 3, 10.1))
	check("shMoved pos", m.shMoved(1, 2, 3, 10, 1, 2.2, 3, 10))
	check("shMoved yaw", m.shMoved(1, 2, 3, 10, 1, 2, 3, 10.5))
	check("shMoved nil->num", m.shMoved(nil, nil, nil, nil, 1, 2, 3, 0))
	check("shMoved yaw nil", m.shMoved(1, 2, 3, nil, 1, 2, 3, 5) and not m.shMoved(1, 2, 3, nil, 1, 2, 3, nil))
end

print(string.format("test_qd_belt3d: %d passed, %d failed", passed, failed))
return failed
