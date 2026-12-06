-- Unit tests for libs/qd_lantern.lua (pure helpers). Run: python tools/run_tests.py
local m = require("qd_lantern")
-- rotator -> quaternion and quaternion rotate (test-only; qd_lever no longer carries them)
local LV = {}
function LV.rotToQuat(p, y, r)
	local h = math.pi / 360.0
	local sp, cp = math.sin(p * h), math.cos(p * h)
	local sy, cy = math.sin(y * h), math.cos(y * h)
	local sr, cr = math.sin(r * h), math.cos(r * h)
	return cr * sp * sy - sr * cp * cy, -cr * sp * cy - sr * cp * sy, cr * cp * sy - sr * sp * cy, cr * cp * cy + sr * sp * sy
end
function LV.quatRot(x, y, z, w, vx, vy, vz) -- v' = v + 2w(q x v) + 2 q x (q x v)
	local tx, ty, tz = 2.0 * (y * vz - z * vy), 2.0 * (z * vx - x * vz), 2.0 * (x * vy - y * vx)
	return vx + w * tx + (y * tz - z * ty), vy + w * ty + (z * tx - x * tz), vz + w * tz + (x * ty - y * tx)
end

local failed, passed = 0, 0
local function check(name, cond)
	if cond then passed = passed + 1 else failed = failed + 1; print("FAIL: " .. name) end
end
local function near(x, c, eps) return type(x) == "number" and math.abs(x - c) <= (eps or 1e-6) end

do -- fit: longest side = size, top of the box at the hook
	local s, lx, ly, lz, h = m.fit(2, -1, 30, 10, 8, 30, 18)
	check("scale", near(s, 0.3))
	check("offset", near(lx, -0.6) and near(ly, 0.3) and near(lz, -18) and near(h, 18))
	check("degenerate", m.fit(0, 0, 0, 0, 0, 0, 18) == nil)
end
do -- hook on the left, a little behind
	local x, y, z = m.hookPos(100, 200, 50, 0, 24)
	local a = math.rad(m.ANG_DEG)
	check("hook pos", near(x, 100 + math.cos(a) * (24 + m.OUT_CM)) and near(y, 200 + math.sin(a) * (24 + m.OUT_CM)) and near(z, 50 + m.HOOK_DZ))
	check("left and behind", y < 200 and x < 100)
end
do -- pendulum
	local P = {}
	local dt = 1 / 90
	m.swingStep(P, 0, 0, 0, 0, 12, dt)
	local af, as = 0, 0
	for _ = 1, 90 do af, as = m.swingStep(P, 0, 0, 0, 0, 12, dt) end
	check("still hook: no swing", near(af, 0) and near(as, 0))
	-- accelerate forward (belt yaw 90 = world +Y forward)
	P = {}
	local y, v = 0, 0
	m.swingStep(P, 0, y, 0, 90, 12, dt)
	local minF = 0
	for _ = 1, 20 do v = v + 400 * dt y = y + v * dt af, as = m.swingStep(P, 0, y, 0, 90, 12, dt) minF = math.min(minF, af) end
	check("forward push: bottom swings back", minF < -0.05 and math.abs(as) < 1e-6)
	for _ = 1, 400 do y = y + v * dt af, as = m.swingStep(P, 0, y, 0, 90, 12, dt) end
	check("steady walk: settles", math.abs(af) < 0.01)
	check("clamped", minF >= -m.SWING_MAX - 1e-9)
	P = {}
	m.swingStep(P, 0, 0, 0, 0, 12, dt)
	af = m.swingStep(P, 500, 0, 0, 0, 12, 0.5)
	check("long gap resets", af == 0 and P.px == 500)
end
do -- swing rotator: bottom forward / right
	local function bottom(p, y, r)
		local qx, qy, qz, qw = LV.rotToQuat(p, y, r)
		return LV.quatRot(qx, qy, qz, qw, 0, 0, -1)
	end
	local x, y, z = bottom(m.swingRot(0, 0.3, 0))
	check("af > 0: bottom forward", x > 0.29 and near(y, 0, 1e-9))
	x, y, z = bottom(m.swingRot(0, 0, 0.3))
	check("as > 0: bottom right", y > 0.29 and near(x, 0, 1e-9))
	x, y, z = bottom(m.swingRot(90, 0.3, 0))
	check("yaw 90: forward is +Y", y > 0.29 and near(x, 0, 1e-9))
	local p, yw, r = m.swingRot(37, 0, 0)
	check("no swing = yaw only", near(p, 0, 1e-9) and near(yw, 37, 1e-9) and near(r, 0, 1e-9))
end

do -- reach: the lantern's middle, half its height below the hook
	check("in reach at the middle", m.inReach(0, 0, -9, 0, 0, 0, 18))
	check("edge of reach", m.inReach(m.GRAB_CM - 0.1, 0, -9, 0, 0, 0, 18) and not m.inReach(m.GRAB_CM + 0.1, 0, -9, 0, 0, 0, 18))
	check("above the hook is further", not m.inReach(0, 0, m.GRAB_CM + 0.1, 0, 0, 0, 18))
	check("along the cord in reach", m.inReach(m.GRAB_CM - 0.1, 0, -2, 0, 0, 0, 18) and m.inReach(0, m.GRAB_CM - 0.1, -17, 0, 0, 0, 18))
	check("below the bottom is further", not m.inReach(0, 0, -18 - m.GRAB_CM - 0.1, 0, 0, 0, 18))
end

print(string.format("test_qd_lantern: %d passed, %d failed", passed, failed))
return failed
