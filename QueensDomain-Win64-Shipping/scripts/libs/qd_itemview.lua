-- Queen's Domain VR: item view distance (step 137). The game's three item displays (pickup, given item, merged item)
-- hang a fresh SceneComponent (LocalRotBase) on the first-person camera at 0.1 * (offset + 100 cm) with the model at
-- 0.1 scale: the same picture on a flat screen, but about 10 cm from the eyes in VR. We re-hang LocalRotBase on a child
-- of the camera scaled by k = wanted cm / 10: the game keeps writing the same relative transforms, and distance and size
-- both grow k times about the eye (same apparent size, comfortable distance). Nothing is hidden.
local M = {}

M.BASE_CM = 10.0     -- the game's own display distance
M.DEFAULT_CM = 50.0
M.MIN_CM, M.MAX_CM = 10.0, 120.0
M.POLL_S = 0.05
M.TAG = "qd_itemview"
M.CLASSES = {
	"BlueprintGeneratedClass /Game/Blueprints/ItemPickupAnimationComp.ItemPickupAnimationComp_C",
	"BlueprintGeneratedClass /Game/NPCs/Shared/ItemGiveAnimationComp.ItemGiveAnimationComp_C",
	"BlueprintGeneratedClass /Game/Player/ItemmergeAnim/ItemMergeActorAnim.ItemMergeActorAnim_C",
}

-- pure: scale factor for a wanted distance (cm)
function M.factor(cm)
	cm = tonumber(cm) or M.DEFAULT_CM
	if cm ~= cm then cm = M.DEFAULT_CM end
	if cm < M.MIN_CM then cm = M.MIN_CM elseif cm > M.MAX_CM then cm = M.MAX_CM end
	return cm / M.BASE_CM
end
-- step 141 (headset 2026-12-04: eaten food still too close): food pickups don't use the displays above. Their own
-- timelines set the ACTOR's world transform every frame to Animation(...): at PutInFront = 1 that is ~7.35 cm in front
-- of the camera at 0.1 scale (bridge, 2026-12-04). A post-hook on each timeline's UpdateFunc (runs after the game set the
-- transform) scales position about the camera and the actor scale by kEff, blended by the PutInFront track.
M.FOOD_CLASS = "BlueprintGeneratedClass /Game/Items/Upgrades/SharedContent/Food_Pickup_Base.Food_Pickup_Base_C"
M.FOOD_TL = { -- UpdateFunc -> its PutInFront track field (the engine name has spaces; the SDK dump shows underscores)
	{ "Pick Up From Cloche__UpdateFunc", "Pick_Up_From_Cloche_PutInFront_41A0F44B47870436131633984CBC00B5" },
	{ "EatAndPutAway__UpdateFunc", "EatAndPutAway_PutInFront_25DC9C21445D815413F789AC48D3D6F7" },
}
M.HOOK_RETRY_S = 3.0
-- step 141b (headset 2026-12-04: teleport-to-shop effect too close): the quick-teleport overlay is pawn.TPSkySphere, a
-- 50 cm radius sphere centred on the face (FaceFollowComp). It is depth-tested: at 10 m the floor hid it. x2.6 = 130 cm
-- radius, under the 160 cm eye height above the feet (fake run, shop floor), so it still covers the view.
-- step 154 (user 2026-12-05: still too close, chose ~150 cm): x3.0 = 150 cm radius.
M.SKY_SCALE = 3.0
-- pure (step 150): push factor for the food mesh the game put d cm from the camera: out to the wanted distance, never in
-- (the game's own path from the table stays as is until it comes closer than that). Same apparent size (scale x k too).
M.FOOD_K_MAX = 30.0
function M.foodKDist(d, cm)
	d = tonumber(d) or 0.0
	if d ~= d or d < 0.5 then d = 0.5 end
	local k = M.factor(cm) * M.BASE_CM / d
	if k < 1.0 then k = 1.0 elseif k > M.FOOD_K_MAX then k = M.FOOD_K_MAX end
	return k
end
-- pure: name of a component added at run time without a name (AddComponentByClass): "SceneComponent_2147452697"
function M.isTempName(n) return type(n) == "string" and n:find("^SceneComponent_%d+$") ~= nil end

local D = nil
local S = { t = 0.0, anchor = nil, cam = nil, k = nil, skip = {}, skipN = nil, moved = 0, err = nil, failT = 0.0 }
M.S = S
local scl = { X = 1.0, Y = 1.0, Z = 1.0 }

-- d: { uevrUtils, api, getValue, log, hook = hook_function (step 141) }
function M.init(d) D = d end
local function log(m) if D ~= nil and D.log ~= nil then D.log("[ITEMVIEW] " .. m) end end

local function ensureAnchor(cam, k)
	if S.anchor ~= nil and (D.uevrUtils.getValid(S.anchor) == nil or S.cam ~= cam:get_address()) then
		S.anchor, S.k = nil, nil
	end
	if S.anchor == nil then
		local now = os.clock()
		if now < S.failT then return nil end
		local c = D.uevrUtils.create_component_of_class("Class /Script/Engine.SceneComponent", true, nil, false, nil, M.TAG)
		if c == nil then S.failT = now + 5.0 log("anchor creation failed") return nil end
		c:K2_AttachToComponent(cam, D.uevrUtils.fname_from_string(""), 2, 2, 2, false) -- 2 = SnapToTarget
		S.anchor, S.cam, S.k = c, cam:get_address(), nil
		log("anchor on the camera")
	end
	if S.k ~= k then
		scl.X, scl.Y, scl.Z = k, k, k
		S.anchor:SetRelativeScale3D(scl)
		S.k = k
	end
	return S.anchor
end

-- is c the LocalRotBase of one of the game's item display components on its owner?
local function isDisplayBase(c, owner)
	local addr = c:get_address()
	for i = 1, #M.CLASSES do
		local cls = D.api:find_uobject(M.CLASSES[i])
		if cls ~= nil then
			local comp = owner:GetComponentByClass(cls)
			if comp ~= nil then
				local b = comp.LocalRotBase
				if b ~= nil and b:get_address() == addr then return true end
			end
		end
	end
	return false
end

local function poll()
	local pawn = D.api:get_local_pawn(0)
	if pawn == nil then return end
	local cam = pawn.FirstPersonCamera
	if cam == nil then return end
	local kids = cam.AttachChildren
	if kids == nil then return end
	local n = #kids
	if n ~= S.skipN then -- the child list changed: forget earlier rejections (addresses get reused)
		S.skipN = n
		for a in pairs(S.skip) do S.skip[a] = nil end
	end
	local k = M.factor(D.getValue ~= nil and D.getValue("item_view_cm") or nil)
	if S.anchor ~= nil and S.k ~= k and D.uevrUtils.getValid(S.anchor) ~= nil then ensureAnchor(cam, k) end
	for i = 1, n do
		local c = kids[i]
		if c ~= nil then
			local a = c:get_address()
			if not S.skip[a] then
				local take = false
				if M.isTempName(c:get_fname():to_string()) then
					local o = c:GetOwner()
					if o ~= nil and o:get_address() ~= pawn:get_address() then take = isDisplayBase(c, o) end
				end
				if take then
					local an = ensureAnchor(cam, k)
					if an ~= nil then
						c:K2_AttachToComponent(an, D.uevrUtils.fname_from_string(""), 0, 0, 0, false) -- 0 = KeepRelative
						S.moved = S.moved + 1
						S.skipN = nil -- the list just changed
						local l, cl = c:K2_GetComponentLocation(), cam:K2_GetComponentLocation()
						log(string.format("display %d moved to x%.1f, %.1f cm from the camera", S.moved, k,
							math.sqrt((l.X - cl.X) ^ 2 + (l.Y - cl.Y) ^ 2 + (l.Z - cl.Z) ^ 2)))
					end
					return -- the list changed under us: the rest next poll
				end
				S.skip[a] = true
			end
		end
	end
end

-- step 141: food timelines (see M.FOOD_CLASS); runs inside the game's UpdateFunc, reuses FV / FS / FHIT
local F = { hooked = false, nextTry = 0.0, ev = 0, err = nil, lastObj = nil, maxW = 0.0 }
M.F = F
local FV, FS, FHIT = { X = 0.0, Y = 0.0, Z = 0.0 }, { X = 1.0, Y = 1.0, Z = 1.0 }, {}
-- step 150 (headset 2026-12-05: auto-eaten food no longer visible). Fake run: the game moves the PickupGraphics mesh
-- every frame (ends ~12 cm from the eyes at 0.2 scale); the ACTOR never moves, so the step 141 actor move compounded
-- x k per frame (food flew off = gone). Guard W kept anyway: a value still equal to our last write is ours -> base reused.
local W = { a = nil, sx = 0.0, lx = 0.0, ly = 0.0, lz = 0.0, bx = 1.0, by = 1.0, bz = 1.0, ox = 0.0, oy = 0.0, oz = 0.0, kept = nil }
local function foodPost(obj, field)
	local w = obj[field]
	if type(w) ~= "number" or w <= 0.0 then W.a = nil return end
	local pawn = D.api:get_local_pawn(0)
	local cam = pawn ~= nil and pawn.FirstPersonCamera or nil
	if cam == nil then return end
	local g = obj.PickupGraphics
	if g == nil then return end
	local c, l, s = cam:K2_GetComponentLocation(), g:K2_GetComponentLocation(), g:K2_GetComponentScale()
	local cx, cy, cz, lx, ly, lz, sx, sy, sz = c.X, c.Y, c.Z, l.X, l.Y, l.Z, s.X, s.Y, s.Z -- copies (live views)
	local a = obj:get_address()
	local keptS = W.a == a and math.abs(sx - W.sx) < 1e-4
	local keptL = W.a == a and math.abs(lx - W.lx) < 0.01 and math.abs(ly - W.ly) < 0.01 and math.abs(lz - W.lz) < 0.01
	if keptS then sx, sy, sz = W.bx, W.by, W.bz else W.bx, W.by, W.bz = sx, sy, sz end
	if keptL then lx, ly, lz = cx + W.ox, cy + W.oy, cz + W.oz else W.ox, W.oy, W.oz = lx - cx, ly - cy, lz - cz end
	if (keptS or keptL) and W.kept ~= a then
		W.kept = a
		log(string.format("food: the game kept our scale=%s location=%s -> its base reused (base scale %.3f)",
			tostring(keptS), tostring(keptL), sx))
	end
	local k = M.foodKDist(math.sqrt((lx - cx) ^ 2 + (ly - cy) ^ 2 + (lz - cz) ^ 2), D.getValue ~= nil and D.getValue("item_view_cm") or nil)
	if k == 1.0 then W.a = nil return end
	FV.X, FV.Y, FV.Z = cx + (lx - cx) * k, cy + (ly - cy) * k, cz + (lz - cz) * k
	FS.X, FS.Y, FS.Z = sx * k, sy * k, sz * k
	g:K2_SetWorldLocation(FV, false, FHIT, true)
	g:SetWorldScale3D(FS)
	W.a, W.sx, W.lx, W.ly, W.lz = a, FS.X, FV.X, FV.Y, FV.Z
	if F.lastObj ~= a or (w >= 1.0 and F.maxW < 1.0) then
		F.lastObj, F.maxW = a, w
		F.ev = F.ev + 1
		log(string.format("food %d moved to x%.2f (track %.2f), %.1f cm from the camera, base scale %.3f", F.ev, k, w,
			math.sqrt((FV.X - cx) ^ 2 + (FV.Y - cy) ^ 2 + (FV.Z - cz) ^ 2), sx))
	end
end
local function foodHook()
	if F.hooked or D.hook == nil then return end
	local now = os.clock()
	if now < F.nextTry then return end
	F.nextTry = now + M.HOOK_RETRY_S
	if D.api:find_uobject(M.FOOD_CLASS) == nil then return end -- not loaded yet
	local n = 0
	for i = 1, #M.FOOD_TL do
		local field = M.FOOD_TL[i][2]
		local ok = D.hook(M.FOOD_CLASS, M.FOOD_TL[i][1], false, nil, function(fn, obj)
			local okP, errP = pcall(foodPost, obj, field)
			if not okP and F.err == nil then F.err = tostring(errP) log("food error: " .. F.err) end
		end)
		if ok then n = n + 1 end
	end
	F.hooked = true
	log(string.format("food timelines hooked: %d of %d", n, #M.FOOD_TL))
end

-- step 141b: teleport sky sphere (M.SKY_SCALE), only while visible
local SKY = { X = 1.0, Y = 1.0, Z = 1.0 }
local function skyTick()
	local pawn = D.api:get_local_pawn(0)
	local s = pawn ~= nil and pawn.TPSkySphere or nil
	if s == nil or not s:IsVisible() then return end
	local r = s.RelativeScale3D
	local was = r ~= nil and r.X or -1 -- r is a live view: read before the write
	if math.abs(was - M.SKY_SCALE) < 0.01 then return end
	SKY.X, SKY.Y, SKY.Z = M.SKY_SCALE, M.SKY_SCALE, M.SKY_SCALE
	s:SetRelativeScale3D(SKY)
	S.skyN = (S.skyN or 0) + 1
	log(string.format("teleport sky %d scaled x%.1f (was x%.2f)", S.skyN, M.SKY_SCALE, was))
end

-- every tick; works at M.POLL_S
function M.tick(dt)
	if D == nil then return end
	S.t = S.t + (dt or 0)
	if S.t < M.POLL_S then return end
	S.t = 0.0
	local ok, err = pcall(poll)
	if not ok and S.err == nil then S.err = tostring(err) log("error: " .. S.err) end
	if not F.hooked then pcall(foodHook) end
	local okS, errS = pcall(skyTick)
	if not okS and S.skyErr == nil then S.skyErr = tostring(errS) log("sky error: " .. S.skyErr) end
end

return M
