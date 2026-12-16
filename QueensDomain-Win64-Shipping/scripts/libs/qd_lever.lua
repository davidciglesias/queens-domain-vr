-- qd_lever: grab a lever's handle with the grab button and pull it over (step 157). Pure pull model at the top (unit
-- tested by tools/test_qd_lever.lua), UEVR adapter below (init / tick / onXInput / probe).
-- Copyright (C) 2026 Queen's Domain VR contributors. AGPL-3.0 (see LICENSE).
-- The pull model's feel (8 detents, release past 60% completes, slip off, jump check, short settle) is adapted from
-- Bldbrne-VR's physical_lever.h:
-- Copyright (C) 2026 BB-VR contributors. Part of Bldbrne-VR (https://github.com/bldbrne-vr/bldbrne-vr).
-- Licensed under the GNU Affero General Public License v3.0 or later.
-- This game's levers never turn a component: the handle swings in the mesh's material, driven by one timeline float
-- (0 = handle up, 1 = pulled down; measured on fake VR 2026-12-06). So the hand's angle from straight up about the
-- lever's hub drives that float: pull down to switch it, push back up where the game lets a lever go both ways.
local M = {}

M.GRAB_CM = 12.0     -- hand within this of the lever mesh's box: on the lever (wins over belt / lantern grabs)
M.REACH_CM = 40.0    -- step 160: reach grab up to this far off the box (reaching in, the lever's collision pushes the body
                     -- back; user 2026-12-06): the hold drives the box point nearest the hand, moved by the hand
M.SLIP_CM = 100.0    -- a held point this far outside the box slips off (step 162: 30 dropped push-backs at 0-35%; user 2026-12-07: the hold must stick)
M.MAX_SPEED = 600.0  -- cm/s: a held hand faster than this (+1 cm per frame) jumped (tracking glitch)
M.MAX_DT = 0.10
M.COMMIT = 0.60      -- let go past this fraction of the swing: the lever carries on and completes
M.DETENTS = 8
M.SETTLE_S = 0.25
M.MIN_RADIAL = 6.0   -- cm from the hub: no usable angle closer in (the lever holds still)
M.TOP_DEG, M.BOTTOM_DEG = 10.0, 170.0 -- hand angle from straight up at the handle's two ends
M.MIN_ROOM_DEG = 60.0 -- a grab near the far end still needs this much swing to finish
M.ROOM_F = 1.0       -- the swing to finish, as a fraction of the way to the handle's far end (0.75 tried 2026-12-07: user wants a full pull that sticks, not a shorter one)
M.GRAB_MAX_DEG = 180.0 -- grab the handle's half: at most this far from straight up to pull down (step 163: 110 -> 180, any point grabs; user 2026-12-07: too precise)
-- step 163 (user 2026-12-07: floor levers needed crouching and a precise angle; the left hand down there grabbed belt items
-- and the press threw the weapon): a floor lever is in reach with the hand anywhere above its footprint, and the pull is
-- the hand's travel along the lean axis, not an angle about the hub
-- long wall levers took a lot of hand travel: the pull follows the handle tip around the hub, so a handle L cm long needs an arc of
-- L * swing(rad) of hand movement (60 cm handle: ~140 cm). Past ARC_CM of travel the swing is sped up (the hand's angle counts
-- more) so every wall lever needs about the same reach; short handles are unchanged. Raise ARC_CM for the old feel.
M.ARC_CM = 50.0
M.MIN_ROOM_EFF = 25.0 -- deg: the sped-up swing never gets shorter than this
M.FLOOR_XY_CM = 30.0   -- floor lever: hand within this of the box's footprint seen from above...
M.FLOOR_UP_CM = 100.0  -- ...and from 10 cm below the box up to this far above its top
M.FLOOR_SWEEP_CM = 45.0 -- floor lever: hand travel along the lean axis for the whole swing
M.FLOOR_TILT_DEG = 60.0 -- floor levers (flat, wide mesh): the handle leans this far from upright at either end

local function len(x, y, z) return math.sqrt(x * x + y * y + z * z) end
M.len = len

-- ===== pure model. A candidate c = {id, px,py,pz hub, x0,y0,z0 .. x1,y1,z1 world box, alpha = handle now (0..1)}
--   floor levers add ax, ay (unit horizontal: the side the handle leans to at alpha 0) and top, bottom (deg ends) =====
-- distance from a point to c's box (0 inside)
function M.boxDist(c, x, y, z)
	local dx = math.max(c.x0 - x, 0.0, x - c.x1)
	local dy = math.max(c.y0 - y, 0.0, y - c.y1)
	local dz = math.max(c.z0 - z, 0.0, z - c.z1)
	return len(dx, dy, dz)
end
-- the hand's angle from straight up about the hub, degrees 0..180; nil when too close to the hub. A floor lever (c.ax):
-- 90 minus the hand's lean along ax (so its alpha-0 side reads low, upright 90, the far side high), same scale as a wall
-- lever's top-to-bottom swing
function M.handDeg(c, x, y, z)
	local dx, dy, dz = x - c.px, y - c.py, z - c.pz
	if c.ax ~= nil then
		local along = dx * c.ax + dy * c.ay
		if math.sqrt(along * along + dz * dz) < M.MIN_RADIAL then return nil end
		return 90.0 - math.deg(math.atan(along, dz))
	end
	local r = len(dx, dy, dz)
	if r < M.MIN_RADIAL then return nil end
	return math.deg(math.acos(math.max(-1.0, math.min(1.0, dz / r))))
end
-- the handle's angle (handDeg scale) at handle position a (0..1)
function M.handleDeg(c, a) local t, b = c.top or M.TOP_DEG, c.bottom or M.BOTTOM_DEG return t + (b - t) * a end
-- step 163: the handle tip at position a, from the measured length c.L (and c.nx, c.ny: the wall lever's swing direction,
-- horizontal); nil without c.L
function M.tip(c, a)
	if c.L == nil then return nil end
	local d = math.rad(M.handleDeg(c, a))
	if c.ax ~= nil then
		local th = math.rad(90.0) - d -- lean from upright toward +ax
		return c.px + c.L * math.sin(th) * c.ax, c.py + c.L * math.sin(th) * c.ay, c.pz + c.L * math.cos(th)
	end
	return c.px + c.L * math.sin(d) * (c.nx or 0.0), c.py + c.L * math.sin(d) * (c.ny or 0.0), c.pz + c.L * math.cos(d)
end
-- step 163: floor lever reach: horizontal distance to the box footprint (nil when out of reach)
function M.floorDist(c, x, y, z)
	if z < c.z0 - 10.0 or z > c.z1 + M.FLOOR_UP_CM then return nil end
	local dx = math.max(c.x0 - x, 0.0, x - c.x1)
	local dy = math.max(c.y0 - y, 0.0, y - c.y1)
	local d = math.sqrt(dx * dx + dy * dy)
	if d > M.FLOOR_XY_CM then return nil end
	return d
end
-- hold measure: a wall lever's hand angle about the hub; a floor lever's hand travel (cm) against its lean axis
function M.holdPos(c, x, y, z)
	if c.ax ~= nil then return -((x - c.px) * c.ax + (y - c.py) * c.ay) end
	return M.handDeg(c, x, y, z)
end
-- the point of c's box nearest to a point (the point itself inside)
function M.boxNearest(c, x, y, z)
	return math.max(c.x0, math.min(c.x1, x)), math.max(c.y0, math.min(c.y1, y)), math.max(c.z0, math.min(c.z1, z))
end
-- a grab here: hand within REACH_CM of the box, its nearest box point on the handle's half (up while it is up, down
-- while it is down); returns deg, dist
function M.grabDeg(c, x, y, z)
	if c.ax ~= nil then
		local fd = M.floorDist(c, x, y, z)
		if fd == nil then return nil end
		return M.holdPos(c, x, y, z), fd
	end
	local d = M.boxDist(c, x, y, z)
	if d > M.REACH_CM then return nil end
	local deg = M.handDeg(c, M.boxNearest(c, x, y, z))
	if deg == nil then return nil end
	if c.alpha < 0.5 then
		if deg > M.GRAB_MAX_DEG then return nil end
	elseif deg < 180.0 - M.GRAB_MAX_DEG then return nil end
	return deg, d
end
local NUM_KEYS = { "px", "py", "pz", "x0", "y0", "z0", "x1", "y1", "z1", "alpha" }
local function finite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end
function M.valid(c)
	if c == nil then return false end
	for i = 1, #NUM_KEYS do if not finite(c[NUM_KEYS[i]]) then return false end end
	return c.x1 >= c.x0 and c.y1 >= c.y0 and c.z1 >= c.z0 and c.x1 - c.x0 < 500.0 and c.y1 - c.y0 < 500.0
		and c.z1 - c.z0 < 500.0 and c.alpha >= 0.0 and c.alpha <= 1.0
end

-- ===== tracker: one hold at a time. inp = {dt, ok, cand = nil | c, hands = {{tracked, down, edge, x, y, z}, {...}}}
--   (1 = left, 2 = right). A grab with the handle below halfway pulls it down (target 1); above, pushes it up (0).
--   out is reused: grabbed, holding, completed, ratchet, ended (why a hold stopped), hand, id, alpha, progress (0..1 of
--   the way from `from` to `target`), from, target =====
function M.newTracker() return { active = 0, alpha = 0.0, a0 = 0.0, target = 1.0, u = 0.0, furthest = 0 } end
local function fill(T, out)
	out.hand, out.id, out.alpha, out.progress, out.from, out.target = T.active, T.id, T.alpha, T.u, T.a0, T.target
end
function M.step(T, inp, out)
	out.grabbed, out.completed, out.ratchet, out.ended, out.skipped = false, false, false, nil, false
	local ctx = inp.ok == true and type(inp.dt) == "number" and inp.dt > 0 and inp.dt <= M.MAX_DT
	local c = inp.cand
	if T.active > 0 then
		local h = inp.hands[T.active]
		local why = nil
		-- step 162 (user 2026-12-07: the lever must stay on the hand while held): a frame hitch or a tracking jump no
		-- longer ends the hold; that frame is skipped and the hold carries on from the new hand place (no snap)
		local skip = false
		if inp.ok ~= true then why = "context"
		elseif c == nil or c.id ~= T.id then why = "lost"
		elseif not h.tracked then why = "tracking"
		elseif not h.down then why = "released"
		elseif not ctx then skip = true
		elseif len(h.x - T.qx, h.y - T.qy, h.z - T.qz) > M.MAX_SPEED * inp.dt + 1.0 then skip = true
		elseif M.boxDist(c, h.x + T.ox, h.y + T.oy, h.z + T.oz) > M.SLIP_CM then why = "slipped" end
		if skip then
			T.qx, T.qy, T.qz = h.x, h.y, h.z
			local deg = M.holdPos(c, h.x + T.ox, h.y + T.oy, h.z + T.oz)
			if deg ~= nil then T.deg0 = deg - ((T.target > T.a0) and 1.0 or -1.0) * T.u * T.room end
			out.skipped = true
		elseif why == nil then
			T.qx, T.qy, T.qz = h.x, h.y, h.z
			local deg = M.holdPos(c, h.x + T.ox, h.y + T.oy, h.z + T.oz) -- the grabbed point moves with the hand
			if deg ~= nil then
				local dir = (T.target > T.a0) and 1.0 or -1.0
				T.u = math.max(0.0, math.min(1.0, dir * (deg - T.deg0) / T.room))
				T.alpha = T.a0 + (T.target - T.a0) * T.u
				local det = math.floor(T.u * M.DETENTS)
				if det > T.furthest then out.ratchet, T.furthest = true, det end
				if T.u >= 1.0 - 1e-6 then
					T.u, T.alpha = 1.0, T.target
					out.completed, out.ratchet = true, false -- the completion clunk replaces the last click
				end
			end
		end
		fill(T, out)
		out.ended = why
		if why ~= nil or out.completed then T.active = 0 end
	elseif ctx and M.valid(c) then
		local best, bestD, bestDeg = 0, M.REACH_CM, 0.0
		for i = 1, 2 do
			local h = inp.hands[i]
			if h ~= nil and h.edge and h.tracked then
				local deg, d = M.grabDeg(c, h.x, h.y, h.z)
				if deg ~= nil and d <= bestD then best, bestD, bestDeg = i, d, deg end
			end
		end
		if best > 0 then
			local h = inp.hands[best]
			T.active, T.id, T.a0, T.alpha, T.u, T.furthest, T.deg0 = best, c.id, c.alpha, c.alpha, 0.0, 0, bestDeg
			T.target = (c.alpha < 0.5) and 1.0 or 0.0
			T.qx, T.qy, T.qz = h.x, h.y, h.z
			local tx, ty, tz = M.tip(c, c.alpha)
			if c.ax ~= nil then -- step 163: floor lever: the hand's own travel
				T.ox, T.oy, T.oz, T.room = 0.0, 0.0, 0.0, M.FLOOR_SWEEP_CM
			else
				if tx ~= nil then -- step 163: the hold takes the handle tip, wherever the hand is in reach
					T.ox, T.oy, T.oz = tx - h.x, ty - h.y, tz - h.z
					T.deg0 = M.handleDeg(c, c.alpha)
				else
					local nx, ny, nz = M.boxNearest(c, h.x, h.y, h.z)
					T.ox, T.oy, T.oz = nx - h.x, ny - h.y, nz - h.z -- reach grab: hand to its box point (0 on the box)
				end
				T.room = math.max(M.MIN_ROOM_DEG, M.ROOM_F * ((T.target > T.a0) and ((c.bottom or M.BOTTOM_DEG) - T.deg0)
					or (T.deg0 - (c.top or M.TOP_DEG))))
				if type(c.L) == "number" and c.L > 0.0 and M.ARC_CM > 0.0 then -- long handle: less hand angle for the whole pull
					local gain = math.max(1.0, c.L * math.rad(T.room) / M.ARC_CM)
					T.room = math.max(M.MIN_ROOM_EFF, T.room / gain)
				end
			end
			out.grabbed = true
			fill(T, out)
		end
	end
	out.holding = T.active > 0
	return out
end
-- a hold ended by letting go or slipping completes past COMMIT; anything else drops back to where it started
function M.endTarget(ended, progress, from, target)
	if (ended == "released" or ended == "slipped") and progress >= M.COMMIT then return target end
	return from
end
-- smoothstep settle over SETTLE_S: st = {a0, a1, t, alpha}; returns alpha, done
function M.settleStep(st, dt)
	if type(dt) == "number" and dt > 0 then st.t = math.min(M.SETTLE_S, st.t + math.min(dt, 0.05)) end
	local u = st.t / M.SETTLE_S
	st.alpha = st.a0 + (st.a1 - st.a0) * (u * u * (3.0 - 2.0 * u))
	return st.alpha, st.t >= M.SETTLE_S
end

-- ===== UEVR adapter =====
-- Lever families (base classes; get_objects_by_class includes their subclasses). mesh = the component whose material
-- swings the handle (its location is the hub); var / update = the timeline float and the function that applies it to
-- the material; timeline = the pull timeline, jumped to its end after Interact so the game does not replay the pull
-- from the top; locked = a flag under which the game refuses the pull (not offered). A class whose name contains
-- PRESS_MATCH is a button: a grab press on it is the game's interaction, nothing swings.
M.DEFS = {
	{ cls = "Lever_C", mesh = "Mesh", var = "AnimateLever_Anim_C5629A9D400A41257328D092B1B6EDEB",
		update = "AnimateLever__UpdateFunc", timeline = "AnimateLever", locked = "Disabled" },
	{ cls = "ElevatorLever_C", mesh = "gate_switch_00", var = "AnimateLeverPull_Anim_80B4E92C418E7EA672FB7F94F9D00D57",
		update = "AnimateLeverPull__UpdateFunc", timeline = "AnimateLeverPull", locked = "Locked",
		dbg = { "LockAnim_Anim_5888B04F45DF70F20EAE308F9EB0F5DB", "LeverAnimAdjust", "InteractPullAnimRan", "Position", "Locked" } },
}
M.PRESS_MATCH = "Switch"
M.PROBE_CLASSES = { "Lever_C", "ElevatorLever_C" }

local D = nil
local S = {
	T = M.newTracker(), out = {}, inp = { hands = { {}, {} } },
	list = {}, n = 0, scanT = 99.0, cls = {}, clsTry = -99.0,
	cand = nil, held = nil, settle = nil, commit = nil,
	near = { false, false }, nearPrev = { false, false }, reachT = { 0.0, 0.0 },
	mk = { pv = nil, comp = nil, mid = nil, failT = -99.0, col = nil, cm = nil, shown = nil, loc = { X = 0.0, Y = 0.0, Z = 0.0 }, scl = { X = 1.0, Y = 1.0, Z = 1.0 } },
	btn = { false, false }, edge = { false, false }, own = { false, false },
	o1 = {}, o2 = {}, o3 = {},
}
M.S = S
M.SCAN_S, M.SCAN_CM, M.CLS_RETRY_S = 0.33, 400.0, 5.0

local function log(m) if D ~= nil and D.log ~= nil then D.log("[PLEVER] " .. m) end end
function M.init(deps) D = deps log("init") end

local function buzz(h, dur, freq, amp)
	pcall(D.uevrUtils.triggerHapticVibration, h == 1 and Handed.Left or Handed.Right, 0, dur, freq, amp)
end

-- class objects by fname (BlueprintGeneratedClass paths unknown: found once by name, retried every CLS_RETRY_S)
local function resolveClasses(names)
	local now = os.clock()
	local missing = false
	for _, n in ipairs(names) do if S.cls[n] == nil then missing = true end end
	if not missing or now - S.clsTry < M.CLS_RETRY_S then return end
	S.clsTry = now
	local bp = uevr.api:find_uobject("Class /Script/Engine.BlueprintGeneratedClass")
	if bp == nil then return end
	local want = {}
	for _, n in ipairs(names) do if S.cls[n] == nil then want[n] = true end end
	for _, c in ipairs(UEVR_UObjectHook.get_objects_by_class(bp, false) or {}) do
		local ok, fn = pcall(function() return c:get_fname():to_string() end)
		if ok and want[fn] then
			S.cls[fn] = c
			want[fn] = nil
			log("class " .. fn .. " = " .. tostring(c:get_full_name()))
		end
	end
end

local function interactible(a, pawn)
	S.o1.result = nil
	pcall(function() a:GetInteractInfo(pawn, S.o1, S.o2, S.o3) end)
	return S.o1.result ~= false
end

-- step 161: the lever's parts that block the pawn stop doing so (reaching in, they pushed the body back; option
-- lever_no_push). Pawn channel only: traces and the game's own interaction keep working. Logged once per lever.
local ECC_PAWN, ECR_IGNORE, ECR_BLOCK = 2, 0, 2
S.noPushed = {}
local function noPush(e)
	if D.configui.getValue("lever_no_push") == false or S.noPushed[e.id] then return end
	S.noPushed[e.id] = true -- once per lever (entries are rebuilt when the scan order changes)
	local cls = D.uevrUtils.get_class("Class /Script/Engine.PrimitiveComponent")
	if cls == nil then return end
	local arr = e.actor:K2_GetComponentsByClass(cls)
	local names = {}
	for _, c in ipairs(arr or {}) do
		local okR, r = pcall(function() return c:GetCollisionResponseToChannel(ECC_PAWN) end)
		if okR and r == ECR_BLOCK then
			pcall(function() c:SetCollisionResponseToChannel(ECC_PAWN, ECR_IGNORE) end)
			names[#names + 1] = c:get_fname():to_string()
		end
	end
	log(string.format("%s: %d parts no longer block the body (%s)", e.name, #names, table.concat(names, ",")))
end

-- world box of a component from its local bounds (scan time only; new levers)
local function worldBox(e, comp)
	local mn, mx = {}, {}
	comp:GetLocalBounds(mn, mx)
	mn, mx = mn.result, mx.result
	local ct = comp:K2_GetComponentToWorld()
	local kml = kismet_math_library
	local p = comp:K2_GetComponentLocation()
	e.px, e.py, e.pz = p.X, p.Y, p.Z
	e.x0, e.y0, e.z0, e.x1, e.y1, e.z1 = 1e9, 1e9, 1e9, -1e9, -1e9, -1e9
	for i = 0, 7 do
		local w = kml:TransformLocation(ct, { X = (i % 2 == 0) and mn.X or mx.X, Y = (i % 4 < 2) and mn.Y or mx.Y, Z = (i < 4) and mn.Z or mx.Z })
		e.x0, e.y0, e.z0 = math.min(e.x0, w.X), math.min(e.y0, w.Y), math.min(e.z0, w.Z)
		e.x1, e.y1, e.z1 = math.max(e.x1, w.X), math.max(e.y1, w.Y), math.max(e.z1, w.Z)
	end
	-- a flat, wide mesh is a floor lever: its handle leans along the longer local axis, at rest toward the side the
	-- bounds reach further (measured 2026-12-06: local Y -100..62, handle lying toward -Y)
	local ex, ey, ez = mx.X - mn.X, mx.Y - mn.Y, mx.Z - mn.Z
	if ez < math.max(ex, ey) then
		local v, side
		if ey >= ex then v, side = comp:GetRightVector(), (-mn.Y > mx.Y) and -1.0 or 1.0
		else v, side = comp:GetForwardVector(), (-mn.X > mx.X) and -1.0 or 1.0 end
		local n = math.sqrt(v.X * v.X + v.Y * v.Y)
		if n > 0.5 then
			e.ax, e.ay = side * v.X / n, side * v.Y / n
			e.top, e.bottom = 90.0 - M.FLOOR_TILT_DEG, 90.0 + M.FLOOR_TILT_DEG
		end
	end
	-- step 163: handle length for the tip marker. Floor: the box's reach along the lean axis is the resting handle's
	-- lean; wall: the box top over the hub is the upright handle; swing direction = hub to box centre, seen from above
	local up = e.z1 - e.pz
	if e.ax ~= nil then
		local reach = 0.0
		for i = 0, 3 do
			local x = (i % 2 == 0) and e.x0 or e.x1
			local y = (i < 2) and e.y0 or e.y1
			reach = math.max(reach, (x - e.px) * e.ax + (y - e.py) * e.ay)
		end
		e.L = math.max(reach / math.sin(math.rad(M.FLOOR_TILT_DEG)), 1.0)
	else
		e.L = math.max(up, e.pz - e.z0, 1.0)
		local cx, cy = (e.x0 + e.x1) / 2 - e.px, (e.y0 + e.y1) / 2 - e.py
		local n = math.sqrt(cx * cx + cy * cy)
		if n > 2.0 then e.nx, e.ny = cx / n, cy / n else e.nx, e.ny = 0.0, 0.0 end
	end
end

-- candidates: levers of a known family near the pawn that the game would let the player use now
local function scan(pawn)
	resolveClasses(M.PROBE_CLASSES)
	local pl = pawn:K2_GetActorLocation()
	local old, n, R = S.n, 0, M.SCAN_CM
	for _, def in ipairs(M.DEFS) do
		local cls = S.cls[def.cls]
		if cls ~= nil then
			for _, a in ipairs(UEVR_UObjectHook.get_objects_by_class(cls, false) or {}) do
				pcall(function()
					local l = a:K2_GetActorLocation()
					if math.abs(l.X - pl.X) > R or math.abs(l.Y - pl.Y) > R or math.abs(l.Z - pl.Z) > R then return end
					if def.locked ~= nil and a[def.locked] == true then return end
					if not interactible(a, pawn) then return end
					local id = a:get_address()
					local e = S.list[n + 1]
					if e == nil or e.id ~= id then
						local comp = a[def.mesh]
						if comp == nil then return end
						local cn = a:get_class():get_fname():to_string()
						e = { id = id, actor = a, comp = comp, def = def, name = cn, press = cn:find(M.PRESS_MATCH, 1, true) ~= nil, alpha = 0.0 } -- alpha read below; valid() needs a number
						worldBox(e, comp)
						if not M.valid(e) and not e.press then return end
						pcall(noPush, e)
						if e.ax == nil and e.nx == 0.0 and e.ny == 0.0 then -- box centred on the hub: assume it swings toward the player
							local qx, qy = pl.X - e.px, pl.Y - e.py
							local qn = math.sqrt(qx * qx + qy * qy)
							if qn > 1.0 then e.nx, e.ny = qx / qn, qy / qn end
						end
						log(string.format("geom %s floor=%s L %.0f up %.0f box %.0fx%.0fx%.0f", cn, tostring(e.ax ~= nil), e.L or -1,
							e.z1 - e.pz, e.x1 - e.x0, e.y1 - e.y0, e.z1 - e.z0))
						if def.dbg ~= nil then -- step 163 discovery: which fields go with a handle drawn on the wrong side after a load
							local parts = {}
							for _, f in ipairs(def.dbg) do
								local okF, v = pcall(function() return a[f] end)
								parts[#parts + 1] = f:sub(1, 14) .. "=" .. (okF and tostring(v) or "?")
							end
							log(string.format("state %s pull %s | %s", cn, tostring(a[def.var]), table.concat(parts, " ")))
						end
					else -- a lever riding a lift moves with it: re-measure once it has
						local p = e.comp:K2_GetComponentLocation()
						if math.abs(p.X - e.px) + math.abs(p.Y - e.py) + math.abs(p.Z - e.pz) > 2.0 then worldBox(e, e.comp) end
					end
					local v = a[def.var]
					e.alpha = (type(v) == "number" and v >= 0.0 and v <= 1.0) and v or 0.0
					-- step 161: the handle can show a stale side (user 2026-12-07: the lift lever looked pulled the other way
					-- until grabbed on its real side); redraw it from the game's float when that changed, unless we drive it
					if e.drawn == nil or math.abs(e.drawn - e.alpha) > 0.01 then
						if e ~= S.held and (S.settle == nil or S.settle.e ~= e) and e ~= S.pinE and not e.press then
							pcall(function() a[def.update](a) end)
							if e.drawn ~= nil then log(string.format("%s redrawn at %.2f (was %.2f)", e.name, e.alpha, e.drawn)) end
						end
						e.drawn = e.alpha
					end
					n = n + 1
					S.list[n] = e
				end)
			end
		end
	end
	for i = n + 1, old do S.list[i] = nil end
	S.n = n
end

-- the handle: the timeline float, applied to the material by the lever's own update function
local function setAlpha(e, v)
	e.actor[e.def.var] = v
	e.actor[e.def.update](e.actor)
end
local function restAlpha(e) pcall(setAlpha, e, e.alpha) end

-- hand h (1 left) is on a belt item the grab would take, or (left) at the belt lantern
M.lantern = nil -- libs/qd_lantern, set by the main script after its init
local function yields(h)
	local b = D.belt
	if b ~= nil and b.hlHand == h and os.clock() - (b.hlT or -99.0) < 0.2 then return true end
	local l = M.lantern
	return h == 1 and l ~= nil and l.S ~= nil and l.S.near == true
end
local function handPos(i, h)
	local ctrl = D.controllers.getController(i - 1, true) or D.controllers.getController(i - 1)
	if ctrl == nil then h.tracked = false return end
	local p = ctrl:K2_GetComponentLocation()
	h.tracked, h.x, h.y, h.z = true, p.X, p.Y, p.Z
end

function M.reset()
	if S.held ~= nil then restAlpha(S.held) end
	if S.settle ~= nil and S.settle.e ~= nil and not S.settle.commit then restAlpha(S.settle.e) end
	S.T = M.newTracker()
	S.held, S.settle, S.commit, S.cand, S.n = nil, nil, nil, nil, 0
	S.pinE = nil
	S.own[1], S.own[2], S.near[1], S.near[2] = false, false, false, false
	S.scanT = 99.0
end

local function tickBody(dt, on)
	if D == nil then return end
	if not on then
		if S.held ~= nil or S.settle ~= nil or S.n > 0 then M.reset() end
		return
	end
	dt = dt or 0.0
	local pawn = uevr.api:get_local_pawn(0)
	if pawn == nil then return end
	S.scanT = S.scanT + dt
	if S.scanT >= M.SCAN_S and S.held == nil and S.settle == nil then S.scanT = 0.0 pcall(scan, pawn) end
	if S.pinE ~= nil then -- keep the handle where the hand left it once the game's timeline has finished
		S.pinT = S.pinT + dt
		local okP, playing = pcall(function() return S.pinE.actor[S.pinE.def.timeline]:IsPlaying() end)
		if okP and playing == false then
			pcall(setAlpha, S.pinE, S.pinV)
			S.pinN = S.pinN + 1
		end
		if S.pinN >= 5 or S.pinT > 3.0 then S.pinE = nil end
	end
	-- settling after a hold: drive the lever, then commit (from onXInput) or restore the rest pose
	if S.settle ~= nil then
		local st = S.settle
		local v, done = M.settleStep(st.st, dt)
		pcall(setAlpha, st.e, v)
		if done then
			S.settle = nil
			if st.commit then S.commit = st.e end
		end
		return
	end
	if S.commit ~= nil then return end
	if S.n == 0 and S.held == nil then S.near[1], S.near[2] = false, false return end
	local inp = S.inp
	handPos(1, inp.hands[1])
	handPos(2, inp.hands[2])
	-- nearest lever to either hand = the candidate; near[h] = a press there grabs
	local cand, candD = S.held, 1e9
	if cand == nil then
		for i = 1, S.n do
			local e = S.list[i]
			for h = 1, 2 do
				local hh = inp.hands[h]
				if hh.tracked then
					local d = M.boxDist(e, hh.x, hh.y, hh.z)
					if d < candD then cand, candD = e, d end
				end
			end
		end
	end
	local now = os.clock()
	for h = 1, 2 do
		local hh = inp.hands[h]
		local nr = false
		if cand ~= nil and S.held == nil and hh.tracked then
			local d = M.boxDist(cand, hh.x, hh.y, hh.z)
			if cand.press then nr = d <= M.REACH_CM
			else nr = M.grabDeg(cand, hh.x, hh.y, hh.z) ~= nil end
			if nr and d > M.GRAB_CM and cand.ax == nil and yields(h) then nr = false end -- reaching: a belt item / the lantern there wins (step 163: not over a floor lever)
		end
		S.near[h] = nr
		if nr and not S.nearPrev[h] and now - S.reachT[h] > 0.3 then S.reachT[h] = now buzz(h, 0.06, 150, 0.55) end -- within reach (step 163: stronger)
		S.nearPrev[h] = nr
		hh.down, hh.edge = S.btn[h] and S.own[h], S.edge[h]
		S.edge[h] = false
	end
	S.cand = cand
	-- a button: the grab press is the game's interaction (committed from onXInput); nothing to hold
	if cand ~= nil and cand.press and S.held == nil then
		for h = 1, 2 do
			if inp.hands[h].edge and S.near[h] then
				S.commit = cand
				buzz(h, 0.05, 160, 0.5)
				log(string.format("press %s hand %d", cand.name, h))
				return
			end
		end
		return
	end
	inp.dt, inp.ok, inp.cand = dt, true, cand
	local out = M.step(S.T, inp, S.out)
	if out.grabbed then
		S.held = cand
		buzz(out.hand, 0.05, 160, 0.5)
		log(string.format("grab %s hand %d alpha %.2f deg %.0f -> %.0f", cand.name, out.hand, cand.alpha, S.T.deg0 or -1, out.target))
	end
	if S.held ~= nil then
		local e = S.held
		if out.holding or out.completed then pcall(setAlpha, e, out.alpha) end
		if out.ratchet then buzz(out.hand, 0.02, 200, 0.35) end
		if out.completed then
			S.held, S.commit = nil, e
			log(string.format("%s pulled through", e.name))
		elseif out.ended ~= nil then
			local tgt = M.endTarget(out.ended, out.progress, out.from, out.target)
			local go = tgt ~= out.from
			log(string.format("%s hold ended: %s at %.0f%% -> %s", e.name, out.ended, out.progress * 100, go and "completes" or "back"))
			S.held = nil
			S.settle = { e = e, commit = go, st = { a0 = out.alpha, a1 = tgt, t = 0.0, alpha = out.alpha } }
		end
	end
end

-- commit: the game's own interaction, from the input callback (like the X-press lever path, never from tick)
-- step 162 (user 2026-12-07: show that we are grabbing): a small gold ball where the hold has the lever (the hand plus
-- the reach offset), a smaller tan one where a grab press would take it. Engine sphere, lit basic shape material.
M.MARK_MESH = "StaticMesh /Engine/BasicShapes/Sphere.Sphere" -- 100 uu across
M.MARK_MAT = "Material /Engine/BasicShapes/BasicShapeMaterial.BasicShapeMaterial"
M.MARK_HELD_CM, M.MARK_NEAR_CM = 4.0, 2.5
local C_GOLD = { R = 1.0, G = 0.72, B = 0.1, A = 1.0 }
local C_TAN = { R = 0.75, G = 0.6, B = 0.35, A = 1.0 }
local NONE = nil
local function markBuild()
	local K = S.mk
	if K.pv ~= nil and D.uevrUtils.getValid(K.pv) ~= nil and K.comp ~= nil and D.uevrUtils.getValid(K.comp) ~= nil then return true end
	if os.clock() < K.failT then return false end
	K.failT = os.clock() + 5.0
	K.pv, K.comp, K.mid, K.col, K.cm, K.shown = nil, nil, nil, nil, nil, nil
	local pv = nil
	pcall(function() pv = D.uevrUtils.create_component_of_class("Class /Script/Engine.SceneComponent", true, nil, false, nil, "qd_lever") end)
	if pv == nil then log("marker pivot failed") return false end
	local own = nil
	pcall(function() own = pv:GetOwner() end)
	local c = D.uevrUtils.createStaticMeshComponent(M.MARK_MESH, { parent = own, manualAttachment = true, collisionEnabled = false })
	if c == nil then log("marker mesh failed") return false end
	pcall(function() c:SetCastShadow(false) end)
	if NONE == nil then NONE = D.uevrUtils.fname_from_string("") end
	c:K2_AttachToComponent(pv, NONE, 0, 0, 0, false)
	pcall(function()
		local mat = uevr.api:find_uobject(M.MARK_MAT)
		K.mid = mat ~= nil and c:CreateAndSetMaterialInstanceDynamicFromMaterial(0, mat) or nil
	end)
	K.pv, K.comp = pv, c
	log("marker built" .. (K.mid == nil and " (no material)" or ""))
	return true
end
local function markShow(on, x, y, z, cm, col)
	local K = S.mk
	if not on then
		if K.shown ~= false and K.comp ~= nil then pcall(function() K.comp:SetVisibility(false, false) end) K.shown = false end
		return
	end
	if not markBuild() then return end
	K.loc.X, K.loc.Y, K.loc.Z = x, y, z
	K.pv:K2_SetWorldLocation(K.loc, false, D.hr, true)
	if K.cm ~= cm then
		K.cm = cm
		K.scl.X, K.scl.Y, K.scl.Z = cm / 100.0, cm / 100.0, cm / 100.0
		K.comp:SetWorldScale3D(K.scl)
	end
	if K.col ~= col and K.mid ~= nil then K.col = col pcall(function() K.mid:SetVectorParameterValue("Color", col) end) end
	if K.shown ~= true then K.comp:SetVisibility(true, false) K.shown = true end
end
local function markTick()
	local inp, T = S.inp, S.T
	if S.held ~= nil and T.active > 0 then
		local h = inp.hands[T.active]
		local x, y, z = M.tip(S.held, T.alpha) -- step 163: on the handle tip
		if x ~= nil then return markShow(true, x, y, z, M.MARK_HELD_CM, C_GOLD) end
		if h.x ~= nil then return markShow(true, h.x + (T.ox or 0.0), h.y + (T.oy or 0.0), h.z + (T.oz or 0.0), M.MARK_HELD_CM, C_GOLD) end
	end
	local c = S.cand
	if c ~= nil and S.held == nil and S.settle == nil then
		for h = 1, 2 do
			local hh = inp.hands[h]
			if S.near[h] and hh.x ~= nil then
				local x, y, z = M.tip(c, c.alpha)
				if x == nil then x, y, z = M.boxNearest(c, hh.x, hh.y, hh.z) end
				return markShow(true, x, y, z, M.MARK_NEAR_CM, C_TAN)
			end
		end
	end
	markShow(false)
end
function M.tick(dt, on)
	tickBody(dt, on)
	if D == nil then return end
	local ok, err = pcall(markTick)
	if not ok and not S.mkErr then S.mkErr = true log("marker: " .. tostring(err)) end
end
-- hand (1 left, 2 right) holding a lever now, or 0 (main script: that hand shows a fist)
function M.heldHand() return (S.held ~= nil and S.T.active) or 0 end

local function commit(e)
	local pawn = uevr.api:get_local_pawn(0)
	if pawn == nil then if not e.press then restAlpha(e) end return end
	if not interactible(e.actor, pawn) then
		log(e.name .. " refused at commit; back to where it was")
		if not e.press then restAlpha(e) end
		return
	end
	local keep = (not e.press) and e.actor[e.def.var] or nil -- where the hand left the handle
	local okI, errI = pcall(function() e.actor:Interact(pawn) end)
	-- the game replays its pull from the top: jump that to its end (events and update fire, finish fires next tick)
	if okI and not e.press then
		pcall(function()
			local tl = e.actor[e.def.timeline]
			if tl:IsPlaying() then tl:SetPlaybackPosition(tl:IsReversing() and 0.0 or tl:GetTimelineLength(), true, true) end
		end)
		-- a lever the game only ever plays one way (the lift lever) ends pulled even after a push back: keep the hand's side
		-- (its finish sets it once more, so the tick re-applies it for a few frames after the timeline stops)
		if type(keep) == "number" and math.abs((tonumber(e.actor[e.def.var]) or keep) - keep) > 0.01 then
			pcall(setAlpha, e, keep)
			S.pinE, S.pinV, S.pinT, S.pinN = e, keep, 0.0, 0
		end
	end
	if not e.press then buzz(S.T.lastHand or 1, 0.1, 120, 0.9) end
	log(string.format("%s Interact ok=%s %s", e.name, tostring(okI), okI and "" or tostring(errI)))
	S.scanT = 99.0
end

-- xinput (before the belt): grab button edges; a press at a lever's handle is ours until it is released
function M.onXInput(state)
	if D == nil then return end
	if S.commit ~= nil then
		local e = S.commit
		S.commit = nil
		pcall(commit, e)
	end
	local g = state.Gamepad
	local trig = D.configui.getValue("grab_button") ~= 2
	for h = 1, 2 do
		local now
		if trig then
			local v = (h == 1) and g.bLeftTrigger or g.bRightTrigger
			now = S.btn[h] and v > 77 or v >= 128
		else
			now = (g.wButtons & ((h == 1) and XINPUT_GAMEPAD_LEFT_SHOULDER or XINPUT_GAMEPAD_RIGHT_SHOULDER)) ~= 0
		end
		if now and not S.btn[h] and S.near[h] and S.held == nil then
			S.own[h], S.edge[h] = true, true
			S.T.lastHand = h
		end
		if not now then S.own[h] = false end
		S.btn[h] = now
		if S.own[h] then
			if trig then
				if h == 1 then g.bLeftTrigger = 0 else g.bRightTrigger = 0 end
			else
				g.wButtons = g.wButtons & ~((h == 1) and XINPUT_GAMEPAD_LEFT_SHOULDER or XINPUT_GAMEPAD_RIGHT_SHOULDER)
			end
		end
	end
end
function M.busy() return S.held ~= nil or S.settle ~= nil or S.own[1] or S.own[2] end

-- ===== probe (through the qd_exec bridge: QD.lever.probe()): known levers near the pawn and their state =====
function M.probe(radius)
	radius = radius or 600.0
	resolveClasses(M.PROBE_CLASSES)
	local pawn = uevr.api:get_local_pawn(0)
	if pawn == nil then log("probe: no pawn") return end
	local pl = pawn:K2_GetActorLocation()
	local found = 0
	for _, def in ipairs(M.DEFS) do
		local cls = S.cls[def.cls]
		for _, a in ipairs(cls ~= nil and UEVR_UObjectHook.get_objects_by_class(cls, false) or {}) do
			pcall(function()
				local l = a:K2_GetActorLocation()
				local d = len(l.X - pl.X, l.Y - pl.Y, l.Z - pl.Z)
				if d > radius then return end
				found = found + 1
				local e = { def = def }
				local okB = pcall(worldBox, e, a[def.mesh])
				log(string.format("probe %s at %.0f cm: alpha %.2f %s=%s interactible=%s box %s", a:get_class():get_fname():to_string(), d,
					tonumber(a[def.var]) or -1, def.locked, tostring(a[def.locked]), tostring(interactible(a, pawn)),
					okB and string.format("%.0fx%.0fx%.0f", e.x1 - e.x0, e.y1 - e.y0, e.z1 - e.z0) or "?"))
			end)
		end
	end
	log(string.format("probe done: %d levers within %.0f cm", found, radius))
end

return M
