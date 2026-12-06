-- qd_grip: pure math for automatic weapon grips (no UEVR calls; unit tested by tools/test_qd_grip.lua).
-- Copyright (C) 2026 Queen's Domain VR contributors. AGPL-3.0 (see LICENSE).
--
-- A weapon without a saved attachments entry gets a grip computed from its static mesh bounds (mesh-local
-- Origin/BoxExtent, cm): the longest axis is the weapon's length, the blade/head lies on the side of the pivot
-- where the bounds centre is. It is oriented like a reference grip (default: the user's tuned sword, whose mesh
-- is long along -Y, wide along X), so every weapon is held the same way. Rotations are UE FRotator degrees.

local M = {}

local rad, deg = math.rad, math.deg
local AX = {"X", "Y", "Z"}
local UNIT = {X = {1, 0, 0}, Y = {0, 1, 0}, Z = {0, 0, 1}}

-- UE FRotationMatrix rows = images of the local X, Y, Z axes
function M.rotMatrix(p, y, r)
	local sp, cp = math.sin(rad(p)), math.cos(rad(p))
	local sy, cy = math.sin(rad(y)), math.cos(rad(y))
	local sr, cr = math.sin(rad(r)), math.cos(rad(r))
	return {
		{cp * cy, cp * sy, sp},
		{sr * sp * cy - cr * sy, sr * sp * sy + cr * cy, -sr * cp},
		{-(cr * sp * cy + sr * sy), cy * sr - cr * sp * sy, cr * cp},
	}
end

local function dot(a, b) return a[1] * b[1] + a[2] * b[2] + a[3] * b[3] end
local function cross(a, b) return {a[2] * b[3] - a[3] * b[2], a[3] * b[1] - a[1] * b[3], a[1] * b[2] - a[2] * b[1]} end
local function scale(a, k) return {a[1] * k, a[2] * k, a[3] * k} end
local function add3(a, b, c) return {a[1] + b[1] + c[1], a[2] + b[2] + c[2], a[3] + b[3] + c[3]} end
local function norm(a) local l = math.sqrt(dot(a, a)) if l < 1e-9 then return {0, 0, 0} end return scale(a, 1 / l) end

-- UE FMatrix::Rotator()
function M.matToRot(m)
	local x, yv, z = m[1], m[2], m[3]
	local pitch = deg(math.atan(x[3], math.sqrt(x[1] * x[1] + x[2] * x[2])))
	local yaw = deg(math.atan(x[2], x[1]))
	local sy = M.rotMatrix(pitch, yaw, 0)[2]
	local roll = deg(math.atan(dot(z, sy), dot(yv, sy)))
	return {Pitch = pitch, Yaw = yaw, Roll = roll}
end

-- local vector -> parent space for a rotator
function M.rotate(rot, v)
	local m = M.rotMatrix(rot.Pitch, rot.Yaw, rot.Roll)
	return add3(scale(m[1], v[1]), scale(m[2], v[2]), scale(m[3], v[3]))
end

-- Reference grip: the sword the user tuned (mesh long along -Y, wide along X; pivot at the hilt).
M.REF = {rotation = {Pitch = 0.0, Yaw = 87.1, Roll = 12.4}, location = {X = 6.0, Y = 1.855, Z = -1.4}, long = {0, -1, 0}, wide = {1, 0, 0}}

-- Directions (parent = motion controller space) the reference grip gives the weapon's length / width / thickness.
function M.refFrame(ref)
	ref = ref or M.REF
	local r = ref.rotation
	local F = M.rotate(r, ref.long)
	local W = M.rotate(r, ref.wide)
	local T = M.rotate(r, cross(ref.long, ref.wide))
	return F, W, T
end

local function get(v, a) return v[a] or v[string.lower(a)] or 0.0 end

-- origin/extent: mesh-local bounds (tables with X, Y, Z). opts.ranged: barrel straight along the aim, thin side
-- axis to the right, taller side up (towards the bounds centre). opts.ref: reference grip (M.REF layout).
-- Returns rotation {Pitch, Yaw, Roll}, location {X, Y, Z} and an info table.
function M.autoGrip(origin, extent, opts)
	opts = opts or {}
	local o = {get(origin, "X"), get(origin, "Y"), get(origin, "Z")}
	local e = {math.abs(get(extent, "X")), math.abs(get(extent, "Y")), math.abs(get(extent, "Z"))}
	local order = {1, 2, 3}
	table.sort(order, function(i, j) if e[i] == e[j] then return i < j end return e[i] > e[j] end)
	local a, w, t = order[1], order[2], order[3]
	local length = 2 * e[a]
	local tol = math.max(1.0, 0.03 * length)
	local s = (o[a] > tol) and 1 or -1 -- blade/head side of the pivot (pivot centred -> -1, like the sword)
	local u1 = scale(UNIT[AX[a]], s)
	local F, W, T
	local u2
	if opts.ranged then
		F, W, T = {1, 0, 0}, {0, 1, 0}, {0, 0, 1}
		u2 = UNIT[AX[t]] -- thinnest axis -> right
		local up = (o[w] >= 0) and 1 or -1 -- taller side (barrel above the grip) -> up
		if dot(cross(u1, u2), scale(UNIT[AX[w]], up)) < 0 then u2 = scale(u2, -1) end
	else
		F, W, T = M.refFrame(opts.ref)
		u2 = UNIT[AX[w]]
	end
	local u3 = cross(u1, u2)
	-- rows = images of local X, Y, Z: R(v) = F (u1.v) + W (u2.v) + T (u3.v)
	local rows = {}
	for k = 1, 3 do
		local ek = UNIT[AX[k]]
		rows[k] = add3(scale(F, dot(u1, ek)), scale(W, dot(u2, ek)), scale(T, dot(u3, ek)))
	end
	local rot = M.matToRot(rows)
	-- grip point: the pivot when it sits near the handle end (normal for weapon meshes), else 12 % up from the end
	local c = s * o[a] -- bounds centre along the blade direction
	local handleEnd = c - e[a]
	local refLoc = (opts.ref and opts.ref.location) or M.REF.location
	local sc = opts.scale or 1.0
	local loc = {X = refLoc.X, Y = refLoc.Y, Z = refLoc.Z}
	local pivotGrip = (-handleEnd) <= 0.35 * length and handleEnd <= 0.5
	if not pivotGrip then
		local g = handleEnd + math.max(6.0, 0.12 * length)
		local gl = {0, 0, 0}
		gl[a] = s * g
		gl[w], gl[t] = o[w], o[t]
		local gp = M.rotate(rot, scale(gl, sc))
		loc.X, loc.Y, loc.Z = refLoc.X - gp[1], refLoc.Y - gp[2], refLoc.Z - gp[3]
	end
	return rot, loc, {axis = AX[a], sign = s, wide = AX[w], thin = AX[t], length = length, pivotGrip = pivotGrip,
		blade = scale(norm(F), 1)}
end

-- Pickups held in the left hand (parent = the hand mesh's "Hand_L" socket; found in game: +X thumb side, -Y towards the
-- fingers, -Z out of the palm). palm/fist/out come from the original modder's hand-tuned items: median bounds centre
-- (4, -9, -5), and items long along their own up axis (bottles) point that axis along (0.85, -0.5, 0.05).
M.HOLD = {palm = {4.0, -9.0, -5.0}, fist = {0.85, -0.5, 0.05}, out = {0.0, 0.0, -1.0}, maxSize = 35.0}

-- An item without a tuned grip: its longest axis goes through the fist (an item as tall as it is long keeps its own up
-- axis there), its thinnest axis faces out of the palm, its bounds centre sits on the palm, and it is scaled down so its
-- longest side is at most maxSize cm. origin/extent: mesh-local bounds; opts.scale: current relative scale (uniform).
-- Returns rotation, location, scale and an info table.
function M.pickupHold(origin, extent, opts)
	opts = opts or {}
	local h = opts.hold or M.HOLD
	local o = {get(origin, "X"), get(origin, "Y"), get(origin, "Z")}
	local e = {math.abs(get(extent, "X")), math.abs(get(extent, "Y")), math.abs(get(extent, "Z"))}
	local big = math.max(e[1], e[2], e[3])
	local a = 3
	if e[3] < 0.95 * big then a = (e[1] >= e[2]) and 1 or 2 end
	local r1, r2 = a % 3 + 1, (a + 1) % 3 + 1
	local t = (e[r1] <= e[r2]) and r1 or r2
	local s0 = opts.scale or 1.0
	local maxSize = opts.maxSize or h.maxSize
	local size = 2 * big * s0
	local sc = s0
	if size > maxSize and size > 0 then sc = s0 * maxSize / size end
	local U = norm(h.fist)
	local N = h.out
	N = norm(add3(N, scale(U, -dot(N, U)), {0, 0, 0}))
	local Tv = cross(U, N)
	local u1, u2 = UNIT[AX[a]], UNIT[AX[t]]
	local u3 = cross(u1, u2)
	local rows = {}
	for k = 1, 3 do
		local ek = UNIT[AX[k]]
		rows[k] = add3(scale(U, dot(u1, ek)), scale(N, dot(u2, ek)), scale(Tv, dot(u3, ek)))
	end
	local rot = M.matToRot(rows)
	local c = M.rotate(rot, scale(o, sc))
	local lift = e[t] * sc
	local P = h.palm
	local loc = {X = P[1] + N[1] * lift - c[1], Y = P[2] + N[2] * lift - c[2], Z = P[3] + N[3] * lift - c[3]}
	return rot, loc, sc, {axis = AX[a], thin = AX[t], size = size, scaled = sc ~= s0}
end

-- step 142 (user 2026-12-04: clubs / shields held far from where the flat game holds them; shorter reach): the flat game
-- puts every weapon's visuals root on the arms' Weapon_R bone (same bone pose relative to Hand_R for every weapon) and the
-- held mesh at its Blueprint template transform T under that root. The reference weapon's VR grip (the user's tuned sword)
-- gives the bone's place in the controller frame: its rotation R(refO) * inverse R(refT), its origin = the reference mesh
-- point that sits on the bone (refT inverted at the origin) under refO. Any weapon then gets rotation R(refO) R(refT)^-1
-- R(T) and the location that puts its own bone point there at its own scale sW (default T.s): held like in the flat game,
-- the reference itself unchanged. Transforms: {rot = {Pitch, Yaw, Roll}, loc = {x, y, z}, s = uniform scale};
-- p_parent = loc + R(rot) * (s * p). Returns rot, loc ({x, y, z}), sW.
local function invRot(m, v) return {dot(m[1], v), dot(m[2], v), dot(m[3], v)} end
local function bonePoint(m, t) return scale(invRot(m, {-t.loc[1], -t.loc[2], -t.loc[3]}), 1 / t.s) end -- mesh point on the bone
function M.flatSeat(refO, refT, T, sW)
	sW = sW or T.s
	local mS, mT = M.rotMatrix(refT.rot.Pitch, refT.rot.Yaw, refT.rot.Roll), M.rotMatrix(T.rot.Pitch, T.rot.Yaw, T.rot.Roll)
	local rows = {}
	for i = 1, 3 do rows[i] = M.rotate(refO.rot, invRot(mS, mT[i])) end -- local axis i: through T, inverse refT, refO
	local rot = M.matToRot(rows)
	local P = M.gripPoint(refO, refT)
	local b = M.rotate(rot, scale(bonePoint(mT, T), sW))
	return rot, {P[1] - b[1], P[2] - b[2], P[3] - b[3]}, sW
end

-- The bone's place in the controller frame (the point every flat-seated weapon shares).
function M.gripPoint(refO, refT)
	local mS = M.rotMatrix(refT.rot.Pitch, refT.rot.Yaw, refT.rot.Roll)
	local a = M.rotate(refO.rot, scale(bonePoint(mS, refT), refO.s))
	return {refO.loc[1] + a[1], refO.loc[2] + a[2], refO.loc[3] + a[3]}
end

-- step 144 (players: the weapon crosses the palm instead of running through the fist): turn a placement (rot, loc =
-- {x, y, z} in the controller frame) by rotator Q, expressed in the controller frame, about the point P. Q zero = unchanged.
function M.pivot(rot, loc, P, Q)
	if Q.Pitch == 0 and Q.Yaw == 0 and Q.Roll == 0 then return rot, loc end
	local m = M.rotMatrix(rot.Pitch, rot.Yaw, rot.Roll)
	local rows = {M.rotate(Q, m[1]), M.rotate(Q, m[2]), M.rotate(Q, m[3])}
	local d = M.rotate(Q, {loc[1] - P[1], loc[2] - P[2], loc[3] - P[3]})
	return M.matToRot(rows), {P[1] + d[1], P[2] + d[2], P[3] + d[3]}
end

-- step 147 (user: blades face sideways; the edge should face forward): the rotator turning by deg degrees about the
-- unit axis k (right-handed in the parent frame), for M.pivot.
function M.axisRot(k, d)
	local c, sn = math.cos(rad(d)), math.sin(rad(d))
	local function r(v)
		return add3(scale(v, c), scale(cross(k, v), sn), scale(k, dot(k, v) * (1 - c)))
	end
	return M.matToRot({r({1, 0, 0}), r({0, 1, 0}), r({0, 0, 1})})
end

-- step 145 (players: long weapons held too far up the shaft, losing reach): slide a placement along the mesh's longest
-- bounds axis, toward its far end, so at most maxBack cm of it stays behind the fist point F (controller frame). Only
-- for meshes at least minLen cm long whose long axis passes within maxOff cm of F. origin/extent = local bounds
-- ({x, y, z}), s = mesh scale. Returns the new loc and the slide in cm (0 = unchanged).
function M.buttSlide(rot, loc, s, origin, extent, F, maxBack, minLen, maxOff)
	local ax, ex = 1, extent[1]
	if extent[2] > ex then ax, ex = 2, extent[2] end
	if extent[3] > ex then ax, ex = 3, extent[3] end
	local half = ex * s
	if 2 * half < minLen then return loc, 0 end
	local d = M.rotMatrix(rot.Pitch, rot.Yaw, rot.Roll)[ax]
	local c = M.rotate(rot, scale(origin, s))
	local v = {F[1] - loc[1] - c[1], F[2] - loc[2] - c[2], F[3] - loc[3] - c[3]}
	local t = dot(v, d)
	local p = {v[1] - t * d[1], v[2] - t * d[2], v[3] - t * d[3]}
	if dot(p, p) > maxOff * maxOff then return loc, 0 end
	local back = half - math.abs(t)
	if back <= maxBack then return loc, 0 end
	local k = (back - maxBack) * (t > 0 and -1 or 1) -- toward the end away from the fist
	return {loc[1] + d[1] * k, loc[2] + d[2] * k, loc[3] + d[3] * k}, back - maxBack
end

-- step 145: the mesh's longest bounds axis in the parent frame and how elongated it is (longest / second extent).
function M.longAxis(rot, extent)
	local ax, ex = 1, extent[1]
	if extent[2] > ex then ax, ex = 2, extent[2] end
	if extent[3] > ex then ax, ex = 3, extent[3] end
	local second = 0
	for i = 1, 3 do if i ~= ax and extent[i] > second then second = extent[i] end end
	return M.rotMatrix(rot.Pitch, rot.Yaw, rot.Roll)[ax], second > 1e-6 and ex / second or 1e9
end

-- step 148 (user: slide the hand along the shaft and change the weapon angle; idea from bldbrne-vr grip_adjust.h,
-- AGPL-3.0): a per-weapon trim {rot = rotator, loc = {x, y, z}} applied on top of a placement in the controller frame:
-- rot' = Q * rot, loc' = Q * loc + t. trimApply = identity for a zero trim.
function M.trimApply(rot, loc, trim)
	local r, l = M.pivot(rot, loc, {0, 0, 0}, trim.rot)
	return r, {l[1] + trim.loc[1], l[2] + trim.loc[2], l[3] + trim.loc[3]}
end

-- The trim that turns placement (baseRot, baseLoc) into (newRot, newLoc); the translation is capped at maxCm
-- (nil = no cap) so a release mid-walk cannot fling the weapon away. Returns {rot, loc} and whether it was capped.
function M.trimFrom(baseRot, baseLoc, newRot, newLoc, maxCm)
	local B = M.rotMatrix(baseRot.Pitch, baseRot.Yaw, baseRot.Roll)
	local N = M.rotMatrix(newRot.Pitch, newRot.Yaw, newRot.Roll)
	local rows = {}
	for j = 1, 3 do rows[j] = add3(scale(N[1], B[1][j]), scale(N[2], B[2][j]), scale(N[3], B[3][j])) end -- Q e_j
	local q = M.matToRot(rows)
	local b = M.rotate(q, baseLoc)
	local t = {newLoc[1] - b[1], newLoc[2] - b[2], newLoc[3] - b[3]}
	local len = math.sqrt(dot(t, t))
	local capped = maxCm ~= nil and len > maxCm
	if capped then t = scale(t, maxCm / len) end
	return {rot = q, loc = t}, capped
end

-- step 149 (user 2026-12-05: turning the hand while adjusting should turn the weapon, e.g. a hammer head to the side):
-- rot0 / loc0 = the weapon relative to the hand at entry, fRot / fLoc = the weapon frozen in the room, relative to the
-- hand now, g = the fist point (hand frame). The hand's turn since entry D is read from the frozen pose. Result: the
-- weapon turned by D about its point that was in the fist (that point stays in the room, so moving the hand slides it):
-- relative to the hand the weapon turns the way the hand turned.
function M.turnWithHand(rot0, loc0, fRot, fLoc, g)
	local R = M.rotMatrix(rot0.Pitch, rot0.Yaw, rot0.Roll)
	local F = M.rotMatrix(fRot.Pitch, fRot.Yaw, fRot.Roll)
	local rows = {}
	for i = 1, 3 do rows[i] = add3(scale(R[1], dot(R[i], F[1])), scale(R[2], dot(R[i], F[2])), scale(R[3], dot(R[i], F[3]))) end
	local v = {g[1] - loc0[1], g[2] - loc0[2], g[3] - loc0[3]}
	local gc = add3(fLoc, scale(F[1], dot(v, R[1])), add3(scale(F[2], dot(v, R[2])), scale(F[3], dot(v, R[3])), {0, 0, 0}))
	local d = add3(scale(R[1], -dot(v, F[1])), scale(R[2], -dot(v, F[2])), scale(R[3], -dot(v, F[3])))
	return M.matToRot(rows), {gc[1] + d[1], gc[2] + d[2], gc[3] + d[3]}
end

-- step 151 (headset 2026-12-05: twisting could take the hand way off the handle): incremental, run every frame with
-- the weapon frozen at LAST frame's room pose. rot / loc = the weapon relative to the hand last frame, fRot / fLoc = that
-- frozen weapon relative to the hand now, P = the fist point (hand frame). The weapon turns the way the hand turned,
-- about the weapon point held at P, and that point stays at P (the handle never leaves the fist). Moving the hand along
-- local mesh axis ax (the shaft; nil = no slide) slides the grip, by ds clamped to [dsMin, dsMax]; other moves are
-- ignored (the weapon follows the hand). Returns rot, loc, ds.
function M.turnInFist(rot, loc, fRot, fLoc, P, ax, dsMin, dsMax)
	local R = M.rotMatrix(rot.Pitch, rot.Yaw, rot.Roll)
	local F = M.rotMatrix(fRot.Pitch, fRot.Yaw, fRot.Roll)
	local rows = {}
	for i = 1, 3 do rows[i] = add3(scale(R[1], dot(R[i], F[1])), scale(R[2], dot(R[i], F[2])), scale(R[3], dot(R[i], F[3]))) end
	local v, w = {P[1] - loc[1], P[2] - loc[2], P[3] - loc[3]}, {P[1] - fLoc[1], P[2] - fLoc[2], P[3] - fLoc[3]}
	local u = {dot(R[1], v), dot(R[2], v), dot(R[3], v)} -- the held weapon point, weapon axes
	local ds = 0.0
	if ax ~= nil then
		ds = dot(F[ax], w) - u[ax]
		if dsMin ~= nil and ds < dsMin then ds = dsMin end
		if dsMax ~= nil and ds > dsMax then ds = dsMax end
		u[ax] = u[ax] + ds
	end
	local nr = M.matToRot(rows)
	local N = M.rotMatrix(nr.Pitch, nr.Yaw, nr.Roll)
	local h = add3(scale(N[1], u[1]), scale(N[2], u[2]), add3(scale(N[3], u[3]), {0, 0, 0}, {0, 0, 0}))
	return nr, {P[1] - h[1], P[2] - h[2], P[3] - h[3]}, ds
end

return M
