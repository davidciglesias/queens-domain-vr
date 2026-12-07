-- Unit tests for libs/qd_lever.lua (pure pull model). Run: python tools/run_tests.py
local m = require("qd_lever")

local failed, passed = 0, 0
local function check(name, cond)
	if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. name) end
end
local function near(x, c, eps) return type(x) == "number" and math.abs(x - c) <= (eps or 1e-6) end

-- a lever: hub at the origin, box 80 x 10 x 80 cm around it
local function lever(alpha) return { id = 7, px = 0, py = 0, pz = 0, x0 = -40, y0 = -5, z0 = -40, x1 = 40, y1 = 5, z1 = 40, alpha = alpha } end
-- hand at deg from straight up, r cm from the hub, in the swing plane (through +X)
local function at(h, deg, r) h.x, h.y, h.z = (r or 30) * math.sin(math.rad(deg)), 0, (r or 30) * math.cos(math.rad(deg)) end
local function hands()
	return { { tracked = true, down = false, edge = false, x = 500, y = 0, z = 0 }, { tracked = true, down = false, edge = false, x = 500, y = 0, z = 0 } }
end
-- swing hand h of inp from deg a to b in 2-degree steps (slow enough for the jump check); returns the last out
local function swing(T, inp, out, h, a, b)
	local s = (b > a) and 2 or -2
	for d = a + s, b, s do
		at(inp.hands[h], d)
		m.step(T, inp, out)
		if not out.holding then return out end
	end
	return out
end

do -- geometry
	local c = lever(0.0)
	check("boxDist inside 0", near(m.boxDist(c, 10, 0, -10), 0))
	check("boxDist outside", near(m.boxDist(c, 43, 9, 0), 5))
	check("handDeg up 0", near(m.handDeg(c, 0, 0, 20), 0, 1e-9))
	check("handDeg side 90", near(m.handDeg(c, 20, 0, 0), 90, 1e-9))
	check("handDeg down 180", near(m.handDeg(c, 0, 0, -20), 180, 1e-9))
	check("handDeg at hub nil", m.handDeg(c, 1, 1, 1) == nil)
	check("valid", m.valid(c))
	check("invalid alpha", not m.valid(lever(1.5)))
	local bad = lever(0.0) bad.px = 0 / 0
	check("invalid nan", not m.valid(bad))
	check("invalid huge box", not m.valid({ id = 1, px = 0, py = 0, pz = 0, x0 = -400, y0 = 0, z0 = 0, x1 = 400, y1 = 1, z1 = 1, alpha = 0 }))
	check("grabDeg up half ok", m.grabDeg(c, 10, 0, 25) ~= nil)
	check("grabDeg below hub ok while up (step 163: any point)", m.grabDeg(c, 10, 0, -25) ~= nil)
	check("grabDeg below hub ok while down", m.grabDeg(lever(1.0), 10, 0, -25) ~= nil)
	check("grabDeg far refused", m.grabDeg(c, 0, 0, 40 + m.REACH_CM + 1) == nil)
	check("grabDeg reach ok", m.grabDeg(c, 0, 0, 40 + m.REACH_CM - 1) ~= nil)
	local nx, ny, nz = m.boxNearest(c, 100, 2, 10)
	check("boxNearest clamps", near(nx, 40) and near(ny, 2) and near(nz, 10))
end

do -- pull down: follows the hand, ratchets, completes at the bottom
	local T, out = m.newTracker(), {}
	local inp = { dt = 0.016, ok = true, cand = lever(0.0), hands = hands() }
	at(inp.hands[2], 10)
	inp.hands[2].edge, inp.hands[2].down = true, true
	m.step(T, inp, out)
	check("grab", out.grabbed and out.holding and out.hand == 2 and out.target == 1.0 and out.from == 0.0)
	inp.hands[2].edge = false
	local room = 160 * m.ROOM_F
	local half = 10 + room / 2
	local clicks = 0
	for d = 12, half - 1, 2 do
		at(inp.hands[2], d)
		m.step(T, inp, out)
		if out.ratchet then clicks = clicks + 1 end
	end
	at(inp.hands[2], half)
	m.step(T, inp, out)
	if out.ratchet then clicks = clicks + 1 end
	check("halfway alpha 0.5", near(out.alpha, 0.5, 1e-9) and near(out.progress, 0.5, 1e-9))
	at(inp.hands[2], half + 2) -- just past half: the 4th detent (exactly half can round to a hair under)
	m.step(T, inp, out)
	if out.ratchet then clicks = clicks + 1 end
	check("4 clicks by half", clicks == 4)
	swing(T, inp, out, 2, half + 2, half - 28)
	check("back up follows", near(out.alpha, (half - 38) / room, 1e-9) and out.holding)
	swing(T, inp, out, 2, math.floor(half - 28), 170)
	check("completes at the bottom", out.completed and not out.holding and near(out.alpha, 1.0) and not out.ratchet)
end

do -- release: past COMMIT completes, short drops back
	local T, out = m.newTracker(), {}
	local inp = { dt = 0.016, ok = true, cand = lever(0.0), hands = hands() }
	at(inp.hands[1], 10)
	inp.hands[1].edge, inp.hands[1].down = true, true
	m.step(T, inp, out)
	inp.hands[1].edge = false
	swing(T, inp, out, 1, 10, 120)
	inp.hands[1].down = false
	m.step(T, inp, out)
	check("released", out.ended == "released" and not out.holding)
	check("past commit completes", m.endTarget(out.ended, out.progress, out.from, out.target) == 1.0)
	check("short drops back", m.endTarget("released", 0.3, 0.0, 1.0) == 0.0)
	check("jump never completes", m.endTarget("jump", 0.9, 0.0, 1.0) == 0.0)
	check("slip past commit completes", m.endTarget("slipped", 0.7, 1.0, 0.0) == 0.0)
end

do -- two-state: a lever that is down pushes back up
	local T, out = m.newTracker(), {}
	local inp = { dt = 0.016, ok = true, cand = lever(1.0), hands = hands() }
	at(inp.hands[1], 170)
	inp.hands[1].edge, inp.hands[1].down = true, true
	m.step(T, inp, out)
	check("grab down lever", out.grabbed and out.target == 0.0 and out.from == 1.0)
	inp.hands[1].edge = false
	swing(T, inp, out, 1, 170, 170 - 80 * m.ROOM_F)
	check("push up halfway", near(out.alpha, 0.5, 1e-9))
	swing(T, inp, out, 1, math.floor(170 - 80 * m.ROOM_F), 10)
	check("push up completes", out.completed and near(out.alpha, 0.0))
end

do -- low grab on an up lever: still finishable
	local T, out = m.newTracker(), {}
	local inp = { dt = 0.016, ok = true, cand = lever(0.0), hands = hands() }
	at(inp.hands[1], 108)
	inp.hands[1].edge, inp.hands[1].down = true, true
	m.step(T, inp, out)
	check("grab at 108", out.grabbed)
	inp.hands[1].edge = false
	swing(T, inp, out, 1, 108, 180)
	check("low grab completes by 170", out.completed)
end

do -- hold endings
	local function grabbed()
		local T, out = m.newTracker(), {}
		local inp = { dt = 0.016, ok = true, cand = lever(0.0), hands = hands() }
		at(inp.hands[1], 20)
		inp.hands[1].edge, inp.hands[1].down = true, true
		m.step(T, inp, out)
		inp.hands[1].edge = false
		return T, out, inp
	end
	local T, out, inp = grabbed()
	swing(T, inp, out, 1, 20, 50)
	local a1 = out.alpha
	at(inp.hands[1], 50, 45) -- tracking glitch: 15 cm in one frame
	m.step(T, inp, out)
	check("jump skips, holds on", out.holding and out.skipped and near(out.alpha, a1, 1e-9))
	at(inp.hands[1], 52, 45) m.step(T, inp, out)
	check("after a jump it follows on without a snap", out.holding and out.alpha > a1 and out.alpha < a1 + 0.05)
	T, out, inp = grabbed()
	for _ = 1, 60 do inp.hands[1].x = inp.hands[1].x + 4 m.step(T, inp, out) if out.ended then break end end
	check("slips off the box", out.ended == "slipped")
	T, out, inp = grabbed()
	inp.cand = nil
	m.step(T, inp, out)
	check("lost", out.ended == "lost")
	T, out, inp = grabbed()
	inp.hands[1].tracked = false
	m.step(T, inp, out)
	check("tracking", out.ended == "tracking")
	T, out, inp = grabbed()
	inp.dt = 0.5
	m.step(T, inp, out)
	check("frame hitch holds on", out.holding and out.skipped)
	inp.dt, inp.ok = 0.016, false
	m.step(T, inp, out)
	check("context", out.ended == "context")
	T, out, inp = grabbed()
	inp.dt = 0.09
	at(inp.hands[1], 20, 3)
	m.step(T, inp, out)
	check("at the hub holds still", out.holding and near(out.alpha, 0.0))
end

do -- no grab without an edge, off the box, or on a bad candidate
	local T, out = m.newTracker(), {}
	local inp = { dt = 0.016, ok = true, cand = lever(0.0), hands = hands() }
	at(inp.hands[1], 10)
	inp.hands[1].down = true
	m.step(T, inp, out)
	check("no edge no grab", not out.grabbed)
	inp.hands[1].edge = true
	inp.hands[1].x = 40 + m.REACH_CM + 5
	m.step(T, inp, out)
	check("far no grab", not out.grabbed)
	at(inp.hands[1], 10)
	inp.cand = lever(2.0)
	m.step(T, inp, out)
	check("bad cand no grab", not out.grabbed)
end

do -- floor lever: leans along ax (+X here) at rest, pulled over to the other side
	local function floor(alpha) local c = lever(alpha) c.z0, c.ax, c.ay, c.top, c.bottom = 0, 1.0, 0.0, 30.0, 150.0 return c end
	local c = floor(0.0)
	check("floor upright 90", near(m.handDeg(c, 0, 7, 20), 90, 1e-9))
	check("floor rest side low", near(m.handDeg(c, 20, 0, 20), 45, 1e-9))
	check("floor far side high", near(m.handDeg(c, -20, 0, 20), 135, 1e-9))
	local T, out = m.newTracker(), {}
	local inp = { dt = 0.016, ok = true, cand = c, hands = hands() }
	at(inp.hands[1], 60) -- lean 60 deg toward +X = handDeg 30
	inp.hands[1].edge, inp.hands[1].down = true, true
	m.step(T, inp, out)
	check("floor grab", out.grabbed and out.target == 1.0)
	inp.hands[1].edge = false
	swing(T, inp, out, 1, 60, -60)
	check("floor completes on the far side", out.completed and near(out.alpha, 1.0))
	T, out = m.newTracker(), {}
	inp.cand = floor(1.0)
	at(inp.hands[1], -60)
	inp.hands[1].edge = true
	m.step(T, inp, out)
	check("floor grab back", out.grabbed and out.target == 0.0)
	inp.hands[1].edge = false
	swing(T, inp, out, 1, -60, 60)
	check("floor pushes back", out.completed and near(out.alpha, 0.0))
end

do -- step 163: floor levers: in reach from above the footprint, pulled by the hand's travel, tip from the handle length
	local function floor(alpha) local c = lever(alpha) c.z0, c.ax, c.ay, c.top, c.bottom = 0, 1.0, 0.0, 30.0, 150.0 return c end
	local c = floor(0.0)
	check("floor reach high above", m.grabDeg(c, 0, 0, 40 + m.FLOOR_UP_CM - 1) ~= nil)
	check("floor too high", m.grabDeg(c, 0, 0, 40 + m.FLOOR_UP_CM + 1) == nil)
	check("floor beside the footprint", m.grabDeg(c, 40 + m.FLOOR_XY_CM - 1, 0, 60) ~= nil and m.grabDeg(c, 40 + m.FLOOR_XY_CM + 1, 0, 60) == nil)
	c.L = 50
	local x, y, z = m.tip(c, 0.0)
	check("floor tip at rest leans +ax", near(x, 50 * math.sin(math.rad(60))) and near(y, 0) and near(z, 25))
	x, y, z = m.tip(c, 1.0)
	check("floor tip pulled leans -ax", near(x, -50 * math.sin(math.rad(60))) and near(z, 25))
	local T, out = m.newTracker(), {}
	local inp = { dt = 0.016, ok = true, cand = c, hands = hands() }
	local h = inp.hands[1]
	h.x, h.y, h.z, h.edge, h.down = 20, 0, 110, true, true -- standing, hand 70 cm over the box
	m.step(T, inp, out)
	check("floor grab from standing", out.grabbed)
	h.edge = false
	for _ = 1, 30 do h.x = h.x - 1 m.step(T, inp, out) end
	check("floor follows the hand's travel", out.holding and near(out.alpha, 30 / m.FLOOR_SWEEP_CM, 1e-9))
	for _ = 1, 30 do h.x = h.x - 1 m.step(T, inp, out) if not out.holding then break end end
	check("floor sweep completes", out.completed and near(out.alpha, 1.0))
end

do -- step 163: wall lever with a measured handle: the hold takes the tip, wherever the hand is
	local c = lever(0.0)
	c.L, c.nx, c.ny = 40, 1.0, 0.0
	local tx, ty, tz = m.tip(c, 0.0)
	check("wall tip up", near(tx, 40 * math.sin(math.rad(10))) and near(tz, 40 * math.cos(math.rad(10))))
	local T, out = m.newTracker(), {}
	local inp = { dt = 0.016, ok = true, cand = c, hands = hands() }
	local h = inp.hands[2]
	h.x, h.y, h.z, h.edge, h.down = 30, 0, 60, true, true
	m.step(T, inp, out)
	check("wall grab off the tip", out.grabbed and near(T.deg0, 10) and near(T.ox, tx - 30) and near(T.oz, tz - 60))
	h.edge = false
	local hx, hz = h.x, h.z
	for d = 12, 90, 2 do
		local px, pz = 40 * math.sin(math.rad(d)), 40 * math.cos(math.rad(d))
		h.x, h.z = hx + px - tx, hz + pz - tz
		m.step(T, inp, out)
	end
	check("wall tip swing follows", out.holding and near(out.alpha, 0.5, 1e-6))
end

do -- reach grab: from 30 cm outside the box, the box point nearest the hand moves with the hand
	local T, out = m.newTracker(), {}
	local inp = { dt = 0.016, ok = true, cand = lever(0.0), hands = hands() }
	local h = inp.hands[2]
	h.x, h.y, h.z = 70, 0, 10 -- 30 cm off the box side, box point (40, 0, 10): ~76 deg
	h.edge, h.down = true, true
	m.step(T, inp, out)
	check("reach grab", out.grabbed and out.holding)
	h.edge = false
	for d = 78, 176, 2 do at(h, d, 40) h.x = h.x + 30 m.step(T, inp, out) if not out.holding then break end end -- the arc, 30 cm out
	check("reach pull completes", out.completed and near(out.alpha, 1.0))
	T, out = m.newTracker(), {}
	h.x, h.y, h.z, h.edge = 70, 0, 10, true
	m.step(T, inp, out)
	h.edge = false
	for _ = 1, 40 do h.x = h.x + 4 m.step(T, inp, out) if out.ended then break end end
	check("reach hold slips once the point leaves the box", out.ended == "slipped" or not out.holding)
end

do -- settle
	local st = { a0 = 0.7, a1 = 1.0, t = 0.0, alpha = 0.7 }
	m.settleStep(st, 0.05) m.settleStep(st, 0.05)
	local a, done = m.settleStep(st, m.SETTLE_S / 2 - 0.1) -- steps clamp to 0.05 s
	check("settle mid", near(a, 0.85, 1e-9) and not done)
	for _ = 1, 20 do a, done = m.settleStep(st, 0.05) end
	check("settle done", done and near(a, 1.0))
end

print(string.format("test_qd_lever: %d passed, %d failed", passed, failed))
return failed
