-- qd_lantern: the lantern accessory hangs on the belt's left hip while it is equipped, swinging as you move, and the
-- game's own lantern light is carried by it (step 158; idea from Bldbrne-VR's hip lantern). Pure helpers at the top
-- (tests tools/test_qd_lantern.lua), UEVR adapter below. Option belt_lantern. Log tag [LANTERN].
-- Copyright (C) 2026 Queen's Domain VR contributors. AGPL-3.0 (see LICENSE).
-- quaternion helpers (own copy: they used to come from qd_lever, which no longer has them after its step 157 rewrite)
local LV = {}
local function normAxis(a) a = a % 360.0 if a > 180.0 then a = a - 360.0 end return a end
function LV.quatToRot(x, y, z, w)
	local sing = z * x - w * y
	local yaw = math.deg(math.atan(2.0 * (w * z + x * y), 1.0 - 2.0 * (y * y + z * z)))
	if sing < -0.4999995 then
		return -90.0, yaw, normAxis(-yaw - 2.0 * math.deg(math.atan(x, w)))
	elseif sing > 0.4999995 then
		return 90.0, yaw, normAxis(yaw - 2.0 * math.deg(math.atan(x, w)))
	end
	return math.deg(math.asin(2.0 * sing)), yaw, math.deg(math.atan(-2.0 * (w * x + y * z), 1.0 - 2.0 * (x * x + y * y)))
end
-- a * b (Hamilton): b first, then a
function LV.quatMul(ax, ay, az, aw, bx, by, bz, bw)
	return aw * bx + ax * bw + ay * bz - az * by, aw * by - ax * bz + ay * bw + az * bx,
		aw * bz + ax * by - ay * bx + az * bw, aw * bw - ax * bx - ay * by - az * bz
end
function LV.axisQuat(ax, ay, az, ang)
	local s = math.sin(ang * 0.5)
	return ax * s, ay * s, az * s, math.cos(ang * 0.5)
end
local M = {}

M.MESH = "StaticMesh /Game/Items/Accessories/LightAmulet/Lantern_00_SM.Lantern_00_SM" -- the accessory's own model (probe 2026-12-06)
M.SIZE_CM = 30.0      -- longest side after scaling, cord included (the lantern body is about a third of it)
M.ANG_DEG = -120.0    -- on the belt ring: 0 = forward, -90 = left; a little behind the left hip, clear of the cards
M.OUT_CM = 3.0        -- outside the belt radius
M.HOOK_DZ = 2.0       -- hook this far above the belt row
M.LIGHT_UP_F = 0.45   -- light this fraction of the model height above its bottom (inside the glass)
M.MOVE_LIGHT = false  -- user 2026-12-06: the game's own light placement works well; true = carry it on the lantern
M.G = 980.0           -- cm/s^2
M.DAMP = 3.0          -- 1/s
M.SWING_MAX = math.rad(35.0)
M.ACC_MAX = 3000.0    -- cm/s^2: tracking jumps clamp here
M.SUB_S = 1.0 / 120.0
M.EQUIP_S = 1.0
M.GRAB_CM = 14.0      -- step 159: left hand this close to the hanging lantern (cord or body) takes it
M.FREEZE_CM = 35.0    -- left hand this close: the belt stops turning toward the hands, so the lantern stays put (user 2026-12-06)
M.STALE_S = 0.5       -- no belt tick for this long: hide
M.UTILS_CLASS = "Class /Script/QueensDomain.FS_SaveGameUtils"

-- ===== pure =====
-- scale and relative location that make the model SIZE_CM long with its top at the hook (bounds: origin o, extent e)
function M.fit(ox, oy, oz, ex, ey, ez, sizeCm)
	local m = math.max(ex, ey, ez)
	if type(m) ~= "number" or m <= 0.01 or not (sizeCm > 0) then return nil end
	local s = sizeCm / (2.0 * m)
	return s, -ox * s, -oy * s, -(oz + ez) * s, 2.0 * ez * s
end
-- hook point (world) from the belt centre and yaw
function M.hookPos(cx, cy, cz, yawDeg, radius)
	local a = math.rad(yawDeg + M.ANG_DEG)
	local r = radius + M.OUT_CM
	return cx + math.cos(a) * r, cy + math.sin(a) * r, cz + M.HOOK_DZ
end
-- pendulum: P = {pf, ps (positions), vf, vs (velocities), af, as (swing angles rad), wf, ws (angular velocities),
-- init}; hook world position x,y,z, belt yaw (deg), length L (cm). Angles: af > 0 = bottom forward, as > 0 = bottom right.
function M.swingStep(P, x, y, z, yawDeg, L, dt)
	if not (type(dt) == "number" and dt > 0) then return P.af, P.as end
	if not P.init or dt > 0.25 then
		P.init, P.px, P.py, P.vx, P.vy, P.af, P.as, P.wf, P.ws = true, x, y, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0
		return 0.0, 0.0
	end
	local vx, vy = (x - P.px) / dt, (y - P.py) / dt
	local ax, ay = (vx - P.vx) / dt, (vy - P.vy) / dt
	P.px, P.py, P.vx, P.vy = x, y, vx, vy
	local r = math.rad(yawDeg)
	local c, s = math.cos(r), math.sin(r)
	local af = math.max(-M.ACC_MAX, math.min(M.ACC_MAX, ax * c + ay * s))  -- belt forward
	local as = math.max(-M.ACC_MAX, math.min(M.ACC_MAX, -ax * s + ay * c)) -- belt right
	local gL = M.G / L
	local left = math.min(dt, 0.1)
	while left > 1e-9 do
		local h = math.min(M.SUB_S, left)
		left = left - h
		P.wf = P.wf + h * (-gL * math.sin(P.af) - M.DAMP * P.wf - af / L * math.cos(P.af))
		P.ws = P.ws + h * (-gL * math.sin(P.as) - M.DAMP * P.ws - as / L * math.cos(P.as))
		P.af = math.max(-M.SWING_MAX, math.min(M.SWING_MAX, P.af + h * P.wf))
		P.as = math.max(-M.SWING_MAX, math.min(M.SWING_MAX, P.as + h * P.ws))
	end
	return P.af, P.as
end
-- world rotator of the hook: belt yaw, then the swing (bottom forward = turn about -Y, bottom right = about +X)
function M.swingRot(yawDeg, af, as)
	local rx, ry = as, -af
	local ang = math.sqrt(rx * rx + ry * ry)
	local lx, ly, lz, lw = 0.0, 0.0, 0.0, 1.0
	if ang > 1e-7 then lx, ly, lz, lw = LV.axisQuat(rx / ang, ry / ang, 0.0, ang) end
	local yx, yy, yz, yw = LV.axisQuat(0.0, 0.0, 1.0, math.rad(yawDeg))
	return LV.quatToRot(LV.quatMul(yx, yy, yz, yw, lx, ly, lz, lw))
end

-- squared distance from the hand to the hanging lantern: the vertical segment from the hook down its length
function M.segDist2(hx, hy, hz, x, y, z, len)
	local t = math.max(0.0, math.min(len, z - hz))
	local dx, dy, dz = hx - x, hy - y, hz - (z - t)
	return dx * dx + dy * dy + dz * dz
end
-- the hand is within GRAB_CM of the lantern (anywhere from the hook to the bottom: the body is the lower third)
function M.inReach(hx, hy, hz, x, y, z, len)
	return M.segDist2(hx, hy, hz, x, y, z, len) <= M.GRAB_CM * M.GRAB_CM
end

-- ===== UEVR adapter =====
local D = nil
local S = {
	pivot = nil, mesh = nil, failT = -99.0, fitted = false, len = 18.0, lightZ = -8.0,
	equipped = false, eqT = -99.0, util = nil, shown = nil,
	light = nil, lightOurs = false, lPar = nil, lSock = nil, lLoc = { X = 0.0, Y = 0.0, Z = 0.0 }, lRot = { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 },
	chkT = -99.0, attT = -99.0, attAddr = nil,
	P = {}, loc = { X = 0.0, Y = 0.0, Z = 0.0 }, rot = { Pitch = 0.0, Yaw = 0.0, Roll = 0.0 }, scl = { X = 1.0, Y = 1.0, Z = 1.0 },
	none = nil, logged = {},
}
M.S = S
local function log(m) if D ~= nil and D.log ~= nil then D.log("[LANTERN] " .. m) end end
local function once(k, m) if not S.logged[k] then S.logged[k] = true log(m) end end
function M.init(deps) D = deps log("init") end
local function noneName()
	if S.none == nil then S.none = D.uevrUtils.fname_from_string("") end
	return S.none
end
local function valid(o) return o ~= nil and D.uevrUtils.getValid(o) ~= nil end

local function build()
	if valid(S.pivot) and valid(S.mesh) then return true end
	if os.clock() < S.failT then return false end
	S.pivot, S.mesh, S.fitted, S.attAddr = nil, nil, false, nil
	S.failT = os.clock() + 5.0
	if M.MESH == nil then once("nomesh", "no lantern model chosen yet (M.MESH): run QD.lantern.probe()") return false end
	local mesh = nil
	pcall(function() mesh = D.uevrUtils.getLoadedAsset(M.MESH) end)
	if mesh == nil then pcall(function() mesh = uevr.api:find_uobject(M.MESH) end) end
	if mesh == nil then once("load", "model did not load: " .. M.MESH) return false end
	local pv = nil
	pcall(function() pv = D.uevrUtils.create_component_of_class("Class /Script/Engine.SceneComponent", true, nil, false, nil, "qd_lantern") end)
	if pv == nil then log("pivot creation failed") return false end
	local own = nil
	pcall(function() own = pv:GetOwner() end)
	local c = D.uevrUtils.createStaticMeshComponent(mesh, { parent = own, manualAttachment = true, collisionEnabled = false })
	if c == nil then log("mesh component failed") return false end
	pcall(function() c:SetCastShadow(false) end)
	c:K2_AttachToComponent(pv, noneName(), 0, 0, 0, false)
	local b = mesh:GetBounds()
	local o, e = b.Origin, b.BoxExtent
	local s, lx, ly, lz, h = M.fit(o.X, o.Y, o.Z, e.X, e.Y, e.Z, M.SIZE_CM)
	if s == nil then log("model has no bounds") return false end
	S.loc.X, S.loc.Y, S.loc.Z = lx, ly, lz
	S.rot.Pitch, S.rot.Yaw, S.rot.Roll = 0.0, 0.0, 0.0
	c:K2_SetRelativeLocationAndRotation(S.loc, S.rot, false, D.hr, true)
	S.scl.X, S.scl.Y, S.scl.Z = s, s, s
	c:SetRelativeScale3D(S.scl)
	S.pivot, S.mesh, S.len = pv, c, h
	S.lightZ = -h * (1.0 - M.LIGHT_UP_F)
	S.shown = nil
	log(string.format("built: scale %.3f, %.1f cm tall", s, h))
	return true
end

local function show(v)
	if S.shown == v then return end
	S.shown = v
	pcall(function() S.mesh:SetVisibility(v, false) end)
end

-- the game's lantern light: borrowed onto the pivot while shown, put back on its own parent otherwise
local function lightTake(pawn)
	local l = pawn.LanternLight
	if l == nil then return end
	local par = l:GetAttachParent()
	if par ~= nil and par:get_address() == S.pivot:get_address() then S.light, S.lightOurs = l, true return end
	S.lPar = par
	pcall(function() S.lSock = l:GetAttachSocketName() end)
	local rl, rr = l.RelativeLocation, l.RelativeRotation
	S.lLoc.X, S.lLoc.Y, S.lLoc.Z = rl.X, rl.Y, rl.Z
	S.lRot.Pitch, S.lRot.Yaw, S.lRot.Roll = rr.Pitch, rr.Yaw, rr.Roll
	l:K2_AttachToComponent(S.pivot, noneName(), 0, 0, 0, false)
	S.loc.X, S.loc.Y, S.loc.Z = 0.0, 0.0, S.lightZ
	S.rot.Pitch, S.rot.Yaw, S.rot.Roll = 0.0, 0.0, 0.0
	l:K2_SetRelativeLocationAndRotation(S.loc, S.rot, false, D.hr, true)
	S.light, S.lightOurs = l, true
	log("light on the lantern")
end
local function lightGive()
	if not S.lightOurs then return end
	S.lightOurs = false
	local l = S.light
	if not valid(l) or S.lPar == nil or not valid(S.lPar) then log("light: original parent gone") return end
	pcall(function()
		l:K2_AttachToComponent(S.lPar, S.lSock or noneName(), 0, 0, 0, false)
		l:K2_SetRelativeLocationAndRotation(S.lLoc, S.lRot, false, D.hr, true)
	end)
	log("light back on the player")
end

local function equipCheck(pawn)
	local now = os.clock()
	if now - S.eqT < M.EQUIP_S then return end
	S.eqT = now
	if S.util == nil then S.util = D.uevrUtils.find_default_instance(M.UTILS_CLASS) end
	local eq = false
	pcall(function()
		local it = pawn.LanternLight.RequiredEquip
		if it ~= nil and S.util ~= nil then eq = S.util:IsItemEquipped(pawn, it) == true end
	end)
	if eq ~= S.equipped then S.equipped = eq log("equipped = " .. tostring(eq)) end
end

-- the pivot rides the pawn root (no frame of lag when walking; world placement below still applies), 2 Hz check
local function followPawn(pawn)
	local now = os.clock()
	if now - S.attT < 0.5 then return end
	S.attT = now
	local rc = pawn.RootComponent
	if rc == nil then return end
	local ra = rc:get_address()
	local par = S.pivot:GetAttachParent()
	if par ~= nil and S.attAddr == ra and par:get_address() == ra then return end
	S.pivot:K2_AttachToComponent(rc, noneName(), 1, 1, 1, false)
	S.attAddr = ra
end

-- step 159: the left hand takes the lantern off the hip with the grab button and carries it (its light with it) until
-- the button is released; then it goes back on the hip and the light back where the game puts it
M.HOLD_X, M.HOLD_Y, M.HOLD_Z = 2.0, 0.0, -4.0 -- hook point in the left controller's space (just below the fist)
M.HELD_LIGHT = true  -- the game's lantern light rides on the lantern while it is in the hand
S.near, S.nearPrev, S.reachT, S.held, S.btn, S.edge = false, false, -99.0, false, false, false
S.hloc = { X = M.HOLD_X, Y = M.HOLD_Y, Z = M.HOLD_Z }
local function buzz(dur, freq, amp) pcall(D.uevrUtils.triggerHapticVibration, Handed.Left, 0, dur, freq, amp) end
local function leftCtrl() return D.controllers.getController(0, true) or D.controllers.getController(0) end

local function drop(why)
	if not S.held then return end
	S.held, S.attAddr, S.attT, S.P.init = false, nil, -99.0, false -- followPawn re-attaches the pivot to the pawn
	if not M.MOVE_LIGHT then pcall(lightGive) end
	log("back on the hip (" .. why .. ")")
end

function M.reset()
	if S.held then drop("reset") end
	pcall(lightGive)
	if S.mesh ~= nil then show(false) end
	S.P.init, S.near, S.nearPrev = false, false, false
end

local function lightKeep(pawn, want)
	if not want then if S.lightOurs then pcall(lightGive) end return end
	local now = os.clock()
	if not S.lightOurs or now - S.chkT > 1.0 then -- the game may re-attach it (equipment change)
		S.chkT = now
		local okT, errT = pcall(lightTake, pawn)
		if not okT then once("light", "light move failed: " .. tostring(errT)) end
	end
end

-- in the left hand: the pivot rides the controller (no lag), its world rotation hangs it with the sway
local function holdTick(pawn, dt, yaw)
	local c = leftCtrl()
	if c == nil then drop("no controller") return end
	local par = S.pivot:GetAttachParent()
	if par == nil or par:get_address() ~= c:get_address() then
		S.pivot:K2_AttachToComponent(c, noneName(), 2, 1, 1, false)
		S.rot.Pitch, S.rot.Yaw, S.rot.Roll = 0.0, 0.0, 0.0
		S.pivot:K2_SetRelativeLocationAndRotation(S.hloc, S.rot, false, D.hr, true)
		S.P.init = false
	end
	local w = S.pivot:K2_GetComponentLocation()
	local af, as = M.swingStep(S.P, w.X, w.Y, w.Z, yaw, math.max(S.len * 0.6, 5.0), dt)
	local p, yw, r = M.swingRot(yaw, af, as)
	S.rot.Pitch, S.rot.Yaw, S.rot.Roll = p, yw, r
	S.pivot:K2_SetWorldRotation(S.rot, false, D.hr, true)
	show(true)
	lightKeep(pawn, M.HELD_LIGHT or M.MOVE_LIGHT)
end

-- every pre-engine tick after the belt tick; on = regular play and the option
function M.tick(dt, on)
	if D == nil then return end
	if not on then if S.shown or S.lightOurs or S.held then M.reset() end return end
	local pawn = uevr.api:get_local_pawn(0)
	if pawn == nil then return end
	equipCheck(pawn)
	local ctr = D.belt ~= nil and D.belt.ctr or nil
	local fresh = ctr ~= nil and os.clock() - ctr.t < M.STALE_S
	if not S.equipped then if S.shown or S.lightOurs or S.held then M.reset() end return end
	if S.held then
		if not build() then drop("model gone") return end
		local yaw = ctr ~= nil and ctr.yaw or 0.0
		if S.btn then pcall(holdTick, pawn, dt, yaw) return end
		drop("released")
	end
	if not fresh then if S.shown or S.lightOurs then M.reset() end return end
	if not build() then return end
	followPawn(pawn)
	local x, y, z = M.hookPos(ctr.x, ctr.y, ctr.z, ctr.yaw, D.belt.RADIUS or 24.0)
	local af, as = M.swingStep(S.P, x, y, z, ctr.yaw, math.max(S.len * 0.6, 5.0), dt)
	local p, yw, r = M.swingRot(ctr.yaw, af, as)
	S.loc.X, S.loc.Y, S.loc.Z = x, y, z
	S.rot.Pitch, S.rot.Yaw, S.rot.Roll = p, yw, r
	S.pivot:K2_SetWorldLocationAndRotation(S.loc, S.rot, false, D.hr, true)
	show(true)
	lightKeep(pawn, M.MOVE_LIGHT)
	-- the left hand at the lantern's middle: a press takes it (onXInput); a light tick when it comes within reach
	local nr = false
	local c = D.controllers ~= nil and leftCtrl() or nil
	if c ~= nil then
		local h = c:K2_GetComponentLocation()
		nr = M.inReach(h.X, h.Y, h.Z, x, y, z, S.len)
		-- reaching for it: hold the belt's turn (it follows the hands' midpoint, which the left hand drags along)
		if D.belt ~= nil and M.segDist2(h.X, h.Y, h.Z, x, y, z, S.len) <= M.FREEZE_CM * M.FREEZE_CM then D.belt.yawHoldT = os.clock() + 0.3 end
	end
	if nr and not S.nearPrev and os.clock() - S.reachT > 0.3 then S.reachT = os.clock() buzz(0.03, 120, 0.3) end
	S.near, S.nearPrev = nr, nr
	if S.edge then
		S.edge = false
		S.held, S.near = true, false
		buzz(0.05, 160, 0.5)
		log("taken in the left hand")
	end
end

-- xinput, after the lever and before the shoulder/belt: a fresh left grab press at the lantern is ours until released
function M.onXInput(state)
	if D == nil then return end
	local g = state.Gamepad
	local trig = D.configui.getValue("grab_button") ~= 2
	local now
	if trig then now = S.btn and g.bLeftTrigger > 77 or g.bLeftTrigger >= 128
	else now = (g.wButtons & XINPUT_GAMEPAD_LEFT_SHOULDER) ~= 0 end
	if now and not S.btn and S.near and not S.held then S.edge, S.own = true, true end
	if not now then S.own, S.edge = false, false end
	S.btn = now
	if S.own then
		if trig then g.bLeftTrigger = 0 else g.wButtons = g.wButtons & ~XINPUT_GAMEPAD_LEFT_SHOULDER end
	end
end
function M.busy() return S.held or S.own == true end

-- ===== step 158 probe (bridge: QD.lantern.probe()) =====
-- Lists loaded StaticMesh assets whose name contains "lantern" (bounds), and the player's lantern light (parent,
-- socket, relative location, required item, equipped).
function M.probe(word)
	word = string.lower(word or "lantern")
	local cls = uevr.api:find_uobject("Class /Script/Engine.StaticMesh")
	local n = 0
	for _, m in ipairs(cls ~= nil and UEVR_UObjectHook.get_objects_by_class(cls, false) or {}) do
		pcall(function()
			local fn = m:get_full_name()
			if not string.find(string.lower(fn), word, 1, true) then return end
			n = n + 1
			local b = m:GetBounds()
			log(string.format("mesh %s extent %.1f %.1f %.1f origin %.1f %.1f %.1f", fn, b.BoxExtent.X, b.BoxExtent.Y, b.BoxExtent.Z, b.Origin.X, b.Origin.Y, b.Origin.Z))
		end)
	end
	log(string.format("probe: %d loaded meshes match '%s'", n, word))
	local pawn = uevr.api:get_local_pawn(0)
	if pawn == nil then return end
	pcall(function()
		local l = pawn.LanternLight
		local par = l:GetAttachParent()
		local rl = l.RelativeLocation
		S.eqT = -99.0
		equipCheck(pawn)
		log(string.format("light parent=%s socket=%s rel %.1f %.1f %.1f visible=%s intensity=%.1f radius=%.0f equipped=%s",
			par ~= nil and par:get_fname():to_string() or "-", tostring(l:GetAttachSocketName():to_string()), rl.X, rl.Y, rl.Z,
			tostring(l:IsVisible()), l.Intensity or -1, l.AttenuationRadius or -1, tostring(S.equipped)))
	end)
end

return M
