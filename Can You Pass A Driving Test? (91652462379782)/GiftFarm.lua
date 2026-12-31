-- GiftFarm.lua — Can You Pass A Driving Test? (Christmas 2026)
-- Collectibles: Workspace.GoldenPresent (+10 EventCount) and Workspace.Present (+1).
-- Scans the whole map (no distance limit), including gifts nested in folders.
-- Shows a small "Gift Farmer" panel. Press Insert to open the executor overlay
-- and click the ON/OFF buttons. Rerun this script to replace the old copy.
-- Copy this file to RoRvzzzWare/autoexec/91652462379782/GiftFarm.lua so it
-- auto-starts after the rejoin.

-- Only operate in Can You Pass A Driving Test? (place 91652462379782).
local GAME_PLACE_ID = 91652462379782
if game.PlaceId ~= GAME_PLACE_ID then
	print(("[GiftFarm] Not starting: current place is %s, expected %d."):format(
		tostring(game.PlaceId), GAME_PLACE_ID))
	return
end

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local LP = Players.LocalPlayer
-- Autoexec can run as soon as the game initializes, before LocalPlayer is ready.
do
	local waited = 0
	while not LP and waited < 15 do
		task.wait(0.1)
		waited += 0.1
		LP = Players.LocalPlayer
	end
	if not LP then
		print("[GiftFarm] LocalPlayer not ready; auto-start cancelled.")
		return
	end
end

local env = getgenv and getgenv() or _G

local cfg = env.GiftFarmConfig
if type(cfg) ~= "table" then
	cfg = {}
	env.GiftFarmConfig = cfg
end
if cfg.golden == nil then cfg.golden = true end
if cfg.red == nil then cfg.red = true end
if cfg.scanInterval == nil then cfg.scanInterval = 0.1 end
-- Extra time around teleports so pickups are not skipped before the game registers them.
if cfg.attemptWait == nil then cfg.attemptWait = 1.0 end
if cfg.teleportSettle == nil then cfg.teleportSettle = 0.12 end
if cfg.touchHold == nil then cfg.touchHold = 0.15 end
if cfg.collectPause == nil then cfg.collectPause = 0.25 end
if cfg.goldenAttempts == nil then cfg.goldenAttempts = 6 end
if cfg.redAttempts == nil then cfg.redAttempts = 5 end
-- math.huge = whole map. Lower it (in studs) if you ever want a smaller search area.
if cfg.scanRadius == nil then cfg.scanRadius = math.huge end
-- When no gift is loaded, patrol-teleport around the map to load new areas
-- instead of sitting still waiting for presents to spawn.
if cfg.patrol == nil then cfg.patrol = true end
if cfg.patrolSpacing == nil then cfg.patrolSpacing = 320 end
if cfg.patrolRings == nil then cfg.patrolRings = 3 end
if cfg.patrolWait == nil then cfg.patrolWait = 2.0 end
if cfg.patrolJitter == nil then cfg.patrolJitter = 0.8 end
-- Leave and rejoin the same private server if this many patrol moves happen
-- with no gift.
if cfg.patrolRejoinAfter == nil then cfg.patrolRejoinAfter = 20 end
if cfg.rejoinCooldown == nil then cfg.rejoinCooldown = 15 end
-- Wait a few seconds after joining/autoexec before starting to farm.
if cfg.autoStartDelay == nil then cfg.autoStartDelay = 3.0 end

-- Bump this when changing defaults so configs saved by an older version of
-- the script pick up the new patrol and gift-timing values.
local CONFIG_VERSION = 4
if cfg.version ~= CONFIG_VERSION then
	cfg.patrolWait = 2.0
	cfg.patrolJitter = 0.8
	cfg.attemptWait = 1.0
	cfg.teleportSettle = 0.12
	cfg.touchHold = 0.15
	cfg.collectPause = 0.25
	cfg.goldenAttempts = 6
	cfg.redAttempts = 5
	cfg.patrolRejoinAfter = 20
	cfg.rejoinCooldown = 15
	cfg.version = CONFIG_VERSION
end

local startDelay = tonumber(cfg.autoStartDelay) or 0
if startDelay > 0 then
	print(("[GiftFarm] Waiting %.1fs before starting..."):format(startDelay))
	task.wait(startDelay)
end

local stats = env.GiftFarmStats
if type(stats) ~= "table" then
	stats = {}
	env.GiftFarmStats = stats
end
stats.red = stats.red or 0
stats.golden = stats.golden or 0
stats.eventCount = stats.eventCount or 0
stats.foundRed = 0
stats.foundGolden = 0
stats.patrols = 0
stats.target = "Scanning..."

-- Invalidates any earlier copy of this script.
local token = (env.GiftFarmToken or 0) + 1
env.GiftFarmToken = token

local function getEventCount()
	local value = LP:GetAttribute("EventCount")
	return type(value) == "number" and value or nil
end

-- Rejoin the same private server (Roblox routes the plain Teleport back to
-- the VIP server the player recently joined). This is stored per run.
local startEventCount = getEventCount()
local startEventCountKnown = startEventCount ~= nil
stats.eventCount = startEventCount or 0

local xmasEvent = Workspace:FindFirstChild("XmasEvent")

local function isDecoration(gift)
	if not xmasEvent or xmasEvent.Parent ~= Workspace then
		xmasEvent = Workspace:FindFirstChild("XmasEvent")
	end
	if not xmasEvent then
		return false
	end
	local ok, result = pcall(function()
		return gift:IsDescendantOf(xmasEvent)
	end)
	return ok and result
end

-- Only direct Workspace children used to be scanned. Now anything under Workspace
-- counts, except the static decorations under Workspace.XmasEvent.
local function kindOf(gift)
	if typeof(gift) ~= "Instance" or not gift:IsA("Model") then
		return nil
	end
	local name = gift.Name
	if name ~= "GoldenPresent" and name ~= "Present" then
		return nil
	end
	if not gift:IsDescendantOf(Workspace) then
		return nil
	end
	if isDecoration(gift) then
		return nil
	end
	-- Real pickups have a Box part; this rejects unrelated models that happen
	-- to be called "Present".
	local box = gift:FindFirstChild("Box")
	if not (box and box:IsA("BasePart")) then
		return nil
	end
	if name == "GoldenPresent" then
		return "golden"
	end
	return "red"
end

local function enabled(kind)
	return (kind == "golden" and cfg.golden) or (kind == "red" and cfg.red)
end

-- Registry of every gift currently somewhere under Workspace, kept up to date
-- as the game streams objects in and out.
local giftSet = {}

local function track(gift)
	if typeof(gift) ~= "Instance" or not gift:IsA("Model") then
		return
	end
	local name = gift.Name
	if name ~= "GoldenPresent" and name ~= "Present" then
		return
	end
	if not gift:IsDescendantOf(Workspace) or isDecoration(gift) then
		return
	end
	giftSet[gift] = true
end

-- Initial full-map scan (includes gifts nested inside other folders).
for _, item in ipairs(Workspace:GetDescendants()) do
	if (item.Name == "GoldenPresent" or item.Name == "Present") and item:IsA("Model") then
		track(item)
	end
end

-- Lifecycle state: the script ends itself when the player leaves / rejoins.
local initialPlaceId = game.PlaceId
local initialJobId = game.JobId
local stopped = false

local addedConn
addedConn = Workspace.DescendantAdded:Connect(function(item)
	if stopped or env.GiftFarmToken ~= token then
		addedConn:Disconnect()
		return
	end
	if item.Name == "GoldenPresent" or item.Name == "Present" then
		track(item)
	end
	-- If the model streams in before its children, catch it when Box appears.
	local parent = item.Parent
	if item.Name == "Box" and parent
		and (parent.Name == "GoldenPresent" or parent.Name == "Present") then
		track(parent)
	end
end)

local removingConn
removingConn = Workspace.DescendantRemoving:Connect(function(item)
	if stopped or env.GiftFarmToken ~= token then
		removingConn:Disconnect()
		return
	end
	giftSet[item] = nil
end)

local lpRemovedConn, playerRemovingConn, destroyingConn
local cleanupWindow

local function stillInGame()
	if stopped then
		return false
	end
	local ok, alive = pcall(function()
		return LP ~= nil
			and LP.Parent ~= nil
			and LP:IsDescendantOf(game)
			and game.PlaceId == initialPlaceId
			and game.JobId == initialJobId
	end)
	return ok and alive
end

local function shutdown(reason)
	if stopped then
		return
	end
	stopped = true
	if env.GiftFarmToken == token then
		env.GiftFarmToken = token + 1
	end
	stats.target = "Stopped (" .. tostring(reason or "left game") .. ")"
	for _, conn in ipairs({
		addedConn,
		removingConn,
		lpRemovedConn,
		playerRemovingConn,
		destroyingConn,
	}) do
		if conn then
			pcall(function()
				conn:Disconnect()
			end)
		end
	end
	-- Remove the queued panel and unregister the render callback so STOP (or
	-- leaving the game) does not leave a frozen window behind.
	pcall(function()
		if cleanupWindow then
			cleanupWindow:destroy()
		end
	end)
	pcall(function()
		if ImGui and ImGui.OnRender then
			ImGui.OnRender(nil)
		end
	end)
end

lpRemovedConn = LP.AncestryChanged:Connect(function(_, parent)
	if parent == nil then
		shutdown("left game")
	end
end)

pcall(function()
	playerRemovingConn = Players.PlayerRemoving:Connect(function(player)
		if player == LP then
			shutdown("left game")
		end
	end)
end)

pcall(function()
	destroyingConn = game.Destroying:Connect(function()
		shutdown("left game")
	end)
end)

local function getGiftPart(gift)
	if not gift or not gift:IsDescendantOf(Workspace) then
		return nil
	end
	-- Logged pickup children: Foot, Box, Ribbon, Bow, Knot, FloatText.
	local box = gift:FindFirstChild("Box")
	if box and box:IsA("BasePart") then
		return box
	end
	local foot = gift:FindFirstChild("Foot")
	if foot and foot:IsA("BasePart") then
		return foot
	end
	if gift.PrimaryPart and gift.PrimaryPart:IsA("BasePart") then
		return gift.PrimaryPart
	end
	for _, item in ipairs(gift:GetDescendants()) do
		if item:IsA("BasePart") then
			return item
		end
	end
	return nil
end

-- Golden gets priority 0, red priority 1. Within a kind, pick the nearest gift.
-- No distance cap unless cfg.scanRadius is changed from math.huge.
local function pickGift(origin, blacklist, now)
	-- Refresh direct children too, in case something was renamed or missed.
	for _, child in ipairs(Workspace:GetChildren()) do
		if child.Name == "GoldenPresent" or child.Name == "Present" then
			track(child)
		end
	end

	local bestGift, bestKind, bestDist, bestPriority = nil, nil, math.huge, 2
	local foundGolden, foundRed = 0, 0
	local radius = cfg.scanRadius or math.huge
	local stale = {}

	for gift in pairs(giftSet) do
		local kind = kindOf(gift)
		if not kind then
			table.insert(stale, gift)
		else
			if kind == "golden" then
				foundGolden += 1
			else
				foundRed += 1
			end

			local blockedUntil = blacklist[gift]
			if enabled(kind) and not (blockedUntil and blockedUntil > now) then
				local part = getGiftPart(gift)
				if part then
					local priority = (kind == "golden") and 0 or 1
					local dist = (origin - part.Position).Magnitude
					if dist <= radius
						and (priority < bestPriority or (priority == bestPriority and dist < bestDist)) then
						bestGift, bestKind, bestDist, bestPriority = gift, kind, dist, priority
					end
				end
			end
		end
	end

	for _, gift in ipairs(stale) do
		giftSet[gift] = nil
	end

	stats.foundGolden = foundGolden
	stats.foundRed = foundRed
	return bestGift, bestKind, bestDist
end

local function getCharacter()
	local char = LP.Character
	if not char then
		return nil
	end
	local humanoid = char:FindFirstChildOfClass("Humanoid")
	local hrp = char:FindFirstChild("HumanoidRootPart")
	if humanoid and hrp and hrp:IsA("BasePart") and humanoid.Health > 0 then
		return char, hrp, humanoid
	end
	return nil
end

local function getVehicle(humanoid)
	local seat = humanoid and humanoid.SeatPart
	if not seat then
		return nil
	end
	local vehicle = seat:FindFirstAncestorOfClass("Model")
	if vehicle and vehicle ~= LP.Character then
		return vehicle
	end
	return nil
end

local function getOrigin(hrp, humanoid)
	local vehicle = getVehicle(humanoid)
	if vehicle then
		local ok, pivot = pcall(function()
			return vehicle:GetPivot()
		end)
		if ok and pivot then
			return pivot.Position
		end
	end
	return hrp.Position
end

-- Touch the gift with the character and (if seated) every car part.
local function fireGiftTouches(gift, char, vehicle)
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if not (hrp and hrp:IsA("BasePart")) then
		return
	end

	local giftParts = {}
	for _, item in ipairs(gift:GetDescendants()) do
		if item:IsA("BasePart") then
			table.insert(giftParts, item)
		end
	end
	if #giftParts == 0 then
		return
	end

	local primaryGift = getGiftPart(gift) or giftParts[1]

	-- Extra sources: character limbs and all vehicle parts, against the main Box.
	local extraSources = {}
	for _, item in ipairs(char:GetDescendants()) do
		if item:IsA("BasePart") and item ~= hrp then
			table.insert(extraSources, item)
		end
	end
	if vehicle then
		for _, item in ipairs(vehicle:GetDescendants()) do
			if item:IsA("BasePart") then
				table.insert(extraSources, item)
			end
		end
	end

	local function fireAll(toggle)
		for _, target in ipairs(giftParts) do
			pcall(firetouchinterest, hrp, target, toggle)
		end
		for _, source in ipairs(extraSources) do
			pcall(firetouchinterest, source, primaryGift, toggle)
		end
	end

	fireAll(0)
	task.wait(cfg.touchHold or 0.15)
	fireAll(1)
end

-- Slight position changes on retries help if the car/gift overlaps terrain.
local TELEPORT_OFFSETS = {
	Vector3.new(0, 1.5, 0),
	Vector3.new(0, 0, 0),
	Vector3.new(0, 3, 0),
}

local function teleportToGift(gift, attempt, onFootFallback)
	local char, hrp, humanoid = getCharacter()
	if not char then
		return false
	end
	local giftPart = getGiftPart(gift)
	if not giftPart then
		return false
	end

	local vehicle = getVehicle(humanoid)
	if vehicle and onFootFallback then
		-- Golden retry: get out and touch it on foot in case the car cannot
		-- reach/overlap it (rooftops, narrow spots, or vehicle position limits).
		pcall(function()
			humanoid.Sit = false
		end)
		task.wait(0.08)
		vehicle = getVehicle(humanoid)
	end

	local offset = TELEPORT_OFFSETS[((attempt or 1) - 1) % #TELEPORT_OFFSETS + 1]
	local destination = giftPart.Position + offset

	if vehicle then
		-- Seated: move the whole car, then kill leftover velocity.
		local parts = {}
		for _, item in ipairs(vehicle:GetDescendants()) do
			if item:IsA("BasePart") then
				table.insert(parts, item)
			end
		end
		local function stopAll()
			for _, part in ipairs(parts) do
				pcall(function()
					part.AssemblyLinearVelocity = Vector3.zero
					part.AssemblyAngularVelocity = Vector3.zero
				end)
			end
		end
		stopAll()
		local ok = pcall(function()
			vehicle:PivotTo(CFrame.new(destination) * vehicle:GetPivot().Rotation)
		end)
		if not ok then
			hrp.CFrame = CFrame.new(destination) * hrp.CFrame.Rotation
		end
		stopAll()
	else
		-- On foot: move the character onto the gift.
		local footDestination = giftPart.Position + Vector3.new(0, 1.5, 0)
		hrp.CFrame = CFrame.new(footDestination) * hrp.CFrame.Rotation
		pcall(function()
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero
		end)
	end

	-- Let the new position settle before firing touches.
	task.wait(cfg.teleportSettle or 0.12)
	fireGiftTouches(gift, char, vehicle)
	return true
end

-- Patrol search: when no gift is currently loaded, teleport across the map in a
-- grid so the game streams in other areas and spawns/respawns presents.
local function buildPatrolOffsets(rings)
	local offsets = {}
	for ring = 1, rings do
		for dx = -ring, ring do
			for dz = -ring, ring do
				if math.max(math.abs(dx), math.abs(dz)) == ring then
					table.insert(offsets, { dx = dx, dz = dz })
				end
			end
		end
	end
	-- Center last so the starting spot is checked again near the end of a sweep.
	table.insert(offsets, { dx = 0, dz = 0 })
	return offsets
end

local patrolOffsets = buildPatrolOffsets(cfg.patrolRings or 3)
local patrolCenter = nil
local patrolIndex = 0

-- Anchor the search grid at the place where the script starts (usually spawn),
-- so collecting a few gifts first does not shift the grid off the rest of the city.
do
	local _, startHrp = getCharacter()
	if startHrp then
		patrolCenter = startHrp.Position
	end
end

local function teleportPlayerTo(position)
	local char, hrp, humanoid = getCharacter()
	if not char then
		return false
	end

	local vehicle = getVehicle(humanoid)
	if vehicle then
		local parts = {}
		for _, item in ipairs(vehicle:GetDescendants()) do
			if item:IsA("BasePart") then
				table.insert(parts, item)
			end
		end
		local function stopAll()
			for _, part in ipairs(parts) do
				pcall(function()
					part.AssemblyLinearVelocity = Vector3.zero
					part.AssemblyAngularVelocity = Vector3.zero
				end)
			end
		end
		stopAll()
		local ok = pcall(function()
			vehicle:PivotTo(CFrame.new(position) * vehicle:GetPivot().Rotation)
		end)
		if not ok then
			hrp.CFrame = CFrame.new(position) * hrp.CFrame.Rotation
		end
		stopAll()
	else
		hrp.CFrame = CFrame.new(position) * hrp.CFrame.Rotation
		pcall(function()
			hrp.AssemblyLinearVelocity = Vector3.zero
			hrp.AssemblyAngularVelocity = Vector3.zero
		end)
	end
	return true
end

-- Find the ground height at x/z so patrol points do not land inside the void
-- or under the map. Returns covered=false if the raycast finds no ground.
local function groundAt(x, z, char, vehicle, fallbackY)
	local ok, hitY = pcall(function()
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		local filter = {}
		if char then
			table.insert(filter, char)
		end
		if vehicle then
			table.insert(filter, vehicle)
		end
		params.FilterDescendantsInstances = filter
		params.IgnoreWater = true
		pcall(function()
			params.RespectCanCollide = true
		end)
		local origin = Vector3.new(x, fallbackY + 400, z)
		local hit = Workspace:Raycast(origin, Vector3.new(0, -1200, 0), params)
		if hit then
			return hit.Position.Y
		end
		return nil
	end)
	if not ok then
		-- Raycast unavailable: still patrol at the anchor height.
		return fallbackY, true
	end
	if hitY then
		return hitY, true
	end
	return nil, false
end

local function patrolStep(char, hrp, humanoid)
	if not cfg.patrol or #patrolOffsets == 0 then
		return false, "No gift loaded - waiting"
	end
	if not patrolCenter then
		patrolCenter = hrp.Position
	end

	local vehicle = getVehicle(humanoid)
	local tried = 0
	while tried < #patrolOffsets do
		tried += 1
		patrolIndex = (patrolIndex % #patrolOffsets) + 1
		local offset = patrolOffsets[patrolIndex]
		local x = patrolCenter.X + offset.dx * cfg.patrolSpacing
		local z = patrolCenter.Z + offset.dz * cfg.patrolSpacing
		local groundY, covered = groundAt(x, z, char, vehicle, patrolCenter.Y)
		if covered then
			local destination = Vector3.new(x, groundY + 4, z)
			if teleportPlayerTo(destination) then
				local where = (offset.dx == 0 and offset.dz == 0) and "center"
					or ("%d,%d"):format(offset.dx, offset.dz)
				return true, ("Searching map - patrol %d/%d (%s)"):format(
					patrolIndex, #patrolOffsets, where)
			end
			return false, "Searching map - waiting for character"
		end
	end

	-- Raycasts found no ground on any point; still teleport to one point at the
	-- anchor height so the script never just sits still.
	local offset = patrolOffsets[patrolIndex]
	local destination = Vector3.new(
		patrolCenter.X + offset.dx * cfg.patrolSpacing,
		patrolCenter.Y + 4,
		patrolCenter.Z + offset.dz * cfg.patrolSpacing
	)
	if teleportPlayerTo(destination) then
		return true, ("Searching map - patrol %d/%d (no ground hit)"):format(
			patrolIndex, #patrolOffsets)
	end
	return false, "Searching map - waiting for character"
end

-- After too many patrol moves with no gift found, leave and rejoin the same
-- private server instead of patrolling an empty map forever. Do NOT use
-- TeleportToPlaceInstance(game.PlaceId, game.JobId): Roblox rejects specific
-- JobId joins on private servers with error 773. A plain client Teleport has
-- no server routing option, so Roblox sends the player back to the VIP/private
-- server they recently joined.
local patrolsSinceGift = 0
local rejoinPending = false
local lastRejoinAttempt = 0
local rejoinFailures = 0
local TeleportService = nil
pcall(function()
	TeleportService = game:GetService("TeleportService")
end)

if TeleportService then
	pcall(function()
		TeleportService.TeleportInitFailed:Connect(function(player, result, message)
			if player ~= LP then
				return
			end
			rejoinPending = false
			rejoinFailures += 1
			stats.target = "Rejoin failed - patrolling..."
			print(("[GiftFarm] Rejoin failed (%s): %s"):format(
				tostring(result), tostring(message)))
		end)
	end)
end

local function rejoinServer(reason)
	if rejoinPending then
		return false
	end
	local now = os.clock()
	local cooldown = cfg.rejoinCooldown or 15
	if rejoinFailures > 0 then
		-- Back off after a failed attempt so an error dialog is not spammed.
		cooldown = math.min(cooldown * rejoinFailures, 60)
	end
	if now - lastRejoinAttempt < cooldown then
		return false
	end
	rejoinPending = true
	lastRejoinAttempt = now
	stats.target = reason or "Rejoining private server..."
	print("[GiftFarm] " .. (reason or "Rejoining private server..."))
	task.spawn(function()
		local service = TeleportService
		if not service then
			local ok, result = pcall(function()
				return game:GetService("TeleportService")
			end)
			if ok then
				service = result
			end
		end
		local ok, err
		if service then
			ok, err = pcall(function()
				service:Teleport(game.PlaceId, LP)
			end)
		else
			ok, err = false, "TeleportService unavailable"
		end
		if not ok then
			rejoinPending = false
			rejoinFailures += 1
			stats.target = "Rejoin failed - patrolling..."
			print("[GiftFarm] Rejoin failed: " .. tostring(err))
		else
			-- The script is meant to be replaced by the rejoined server; if the
			-- teleport fails asynchronously, TeleportInitFailed raises the
			-- failure count and applies the backoff above.
			print(("[GiftFarm] Rejoin request sent for place %s (same private server)"):format(
				tostring(game.PlaceId)))
		end
	end)
	return true
end

local currentGift, currentKind = nil, nil
local attempts = 0
local nextAttemptAt = 0
local blacklist = {}

local function clearTarget()
	currentGift, currentKind = nil, nil
	attempts = 0
	nextAttemptAt = 0
end

local function maxAttempts(kind)
	if kind == "golden" then
		return cfg.goldenAttempts or 6
	end
	return cfg.redAttempts or 5
end

task.spawn(function()
	while env.GiftFarmToken == token and not stopped do
		if not stillInGame() then
			shutdown("left game")
			break
		end
		if rejoinPending then
			stats.target = "Rejoining private server..."
			task.wait(1)
			if os.clock() - lastRejoinAttempt >= (cfg.rejoinCooldown or 15) then
				-- Teleport request did not leave the game; allow a retry.
				rejoinPending = false
			end
			continue
		end
		local now = os.clock()
		local eventCount = getEventCount()
		if eventCount then
			if not startEventCountKnown then
				startEventCount = eventCount
				startEventCountKnown = true
			end
			stats.eventCount = eventCount
		end

		local char, hrp, humanoid = getCharacter()
		if not char then
			clearTarget()
			stats.target = "Waiting for character..."
			task.wait(0.3)
			continue
		end

		if currentGift then
			if currentGift.Parent == nil or not currentGift:IsDescendantOf(Workspace) then
				local worth = 1
				if currentKind == "golden" then
					stats.golden += 1
					worth = 10
				else
					stats.red += 1
				end
				print(("[GiftFarm] %s collected (+%d EventCount)"):format(currentKind, worth))
				clearTarget()
				-- Small pause so the game registers the pickup before the next teleport.
				task.wait(cfg.collectPause or 0.25)
			elseif not enabled(currentKind) then
				clearTarget()
			elseif attempts >= maxAttempts(currentKind) and now >= nextAttemptAt then
				-- It survived all tries; skip it briefly and try another gift.
				blacklist[currentGift] = now + (currentKind == "golden" and 6 or 4)
				clearTarget()
			end
		end

		-- Golden gifts always take priority: if we were heading for a red gift
		-- and a golden one is available (or just streamed in), switch right away.
		if currentGift and currentKind ~= "golden" and cfg.golden then
			local bestGift, kind, dist = pickGift(getOrigin(hrp, humanoid), blacklist, now)
			if bestGift and kind == "golden" then
				currentGift, currentKind = bestGift, kind
				attempts = 0
				nextAttemptAt = 0
				stats.target = ("GoldenPresent (%d studs)"):format(math.floor(dist + 0.5))
				print("[GiftFarm] Golden present available - switching priority")
			end
		end

		if not currentGift then
			if not cfg.golden and not cfg.red then
				stats.target = "Paused (both OFF)"
				task.wait(0.15)
				continue
			end

			local bestGift, kind, dist = pickGift(getOrigin(hrp, humanoid), blacklist, now)
			if not bestGift then
				if cfg.patrol then
					local moved, patrolStatus = patrolStep(char, hrp, humanoid)
					if moved then
						patrolsSinceGift += 1
						stats.patrols = patrolsSinceGift
						local limit = cfg.patrolRejoinAfter or 20
						if patrolsSinceGift > limit then
							local reason = ("Patrol count exceeded %d - rejoining private server..."):format(limit)
							if rejoinServer(reason) then
								stats.target = "Rejoining private server..."
							else
								stats.target = patrolStatus
							end
						else
							stats.target = patrolStatus
						end
					else
						stats.target = patrolStatus
					end
					local patrolDelay = cfg.patrolWait + math.random() * (cfg.patrolJitter or 0)
					task.wait(rejoinPending and 0.5 or (moved and patrolDelay or 0.25))
				else
					stats.target = "No gift loaded - waiting"
					task.wait(0.25)
				end
				continue
			end

			patrolsSinceGift = 0
			stats.patrols = 0
			currentGift, currentKind = bestGift, kind
			attempts = 0
			nextAttemptAt = 0
			stats.target = ("%s (%d studs)"):format(
				kind == "golden" and "GoldenPresent" or "Present",
				math.floor(dist + 0.5)
			)
		end

		if currentGift:IsDescendantOf(Workspace) and enabled(currentKind)
			and attempts < maxAttempts(currentKind) and now >= nextAttemptAt then
			attempts += 1
			local onFootFallback = currentKind == "golden" and attempts >= 3
			teleportToGift(currentGift, attempts, onFootFallback)
			nextAttemptAt = os.clock() + (cfg.attemptWait or 1.0)
		end

		task.wait(cfg.scanInterval)
	end
	if not stopped and env.GiftFarmToken == token then
		stats.target = "Stopped"
	end
end)

-- Panel: drawn by the executor's ImGui. Buttons are clickable while Insert menu is open.
local function toggleGolden()
	cfg.golden = not cfg.golden
end

local function toggleRed()
	cfg.red = not cfg.red
end

local function stopScript()
	-- Invalidates this copy, disconnects listeners, and hides the panel.
	shutdown("stopped by button")
end

local function drawToggle(label, state, kind, callback)
	local r, g, b, hr, hg, hb, ar, ag, ab
	if not state then
		r, g, b, hr, hg, hb, ar, ag, ab = 0.13, 0.16, 0.21, 0.19, 0.23, 0.29, 0.10, 0.12, 0.16
	elseif kind == "golden" then
		r, g, b, hr, hg, hb, ar, ag, ab = 0.34, 0.25, 0.06, 0.47, 0.36, 0.10, 0.27, 0.19, 0.04
	else
		r, g, b, hr, hg, hb, ar, ag, ab = 0.38, 0.10, 0.13, 0.51, 0.16, 0.19, 0.29, 0.07, 0.10
	end
	-- ImGuiCol_Button, ImGuiCol_ButtonHovered, ImGuiCol_ButtonActive
	ImGui.PushStyleColor(21, r, g, b, 1.0)
	ImGui.PushStyleColor(22, hr, hg, hb, 1.0)
	ImGui.PushStyleColor(23, ar, ag, ab, 1.0)
	ImGui.Button(label, callback)
	ImGui.PopStyleColor(3)
end

if ImGui and ImGui.OnRender and ImGui.Begin and ImGui.Button and ImGui.PushStyleColor then
	-- Older runs queued SetNextWindowSize/Pos before Begin, which this executor
	-- files under a phantom window named "ImGui". Clear any leftover entries so
	-- that extra empty window disappears.
	if ImGui.create then
		cleanupWindow = ImGui.create("Gift Farmer##xmas")
		pcall(function()
			ImGui.create("ImGui"):clear()
		end)
	end

	local windowReady = false
	ImGui.OnRender(function()
		if stopped or env.GiftFarmToken ~= token then
			return
		end
		if not stillInGame() then
			shutdown("left game")
			return
		end

		ImGui.Begin("Gift Farmer##xmas")
		-- These must come after Begin so they are attached to this window
		-- instead of the executor's fallback "ImGui" window.
		ImGui.SetNextWindowSize(320, 0, 4) -- first use only; height auto-fits
		ImGui.SetNextWindowPos(24, 96, 0, 0, 4)
		if not windowReady then
			windowReady = true
			-- Un-collapse the window once when the script loads.
			if ImGui.SetNextWindowCollapsed then
				ImGui.SetNextWindowCollapsed(false)
			end
		end

		ImGui.TextColored(1.0, 0.84, 0.38, 1.0, "GIFT FARMER")
		ImGui.Text("Can You Pass A Driving Test?")
		ImGui.Separator()

		drawToggle(("Golden Gift: %s  (+10)"):format(cfg.golden and "ON" or "OFF"), cfg.golden, "golden", toggleGolden)
		drawToggle(("Red Gift: %s  (+1)"):format(cfg.red and "ON" or "OFF"), cfg.red, "red", toggleRed)

		-- Stop button: ends the farm loop and removes this panel.
		ImGui.PushStyleColor(21, 0.45, 0.09, 0.11, 1.0)
		ImGui.PushStyleColor(22, 0.60, 0.14, 0.16, 1.0)
		ImGui.PushStyleColor(23, 0.34, 0.06, 0.08, 1.0)
		ImGui.Button("STOP SCRIPT", stopScript)
		ImGui.PopStyleColor(3)

		ImGui.Separator()
		local scanText = (cfg.scanRadius or math.huge) == math.huge
			and "whole map (no distance limit)"
			or ("%d studs"):format(cfg.scanRadius)
		ImGui.Text("Scan area: " .. scanText)
		local patrolText = "OFF"
		if cfg.patrol then
			patrolText = ("ON (%.1fs-%.1fs per spot)"):format(
				cfg.patrolWait, cfg.patrolWait + (cfg.patrolJitter or 0))
		end
		ImGui.Text("Search patrol: " .. patrolText)
		ImGui.Text(("Patrols since gift: %d/%d (rejoin private server)"):format(
			stats.patrols or 0, cfg.patrolRejoinAfter or 20))
		ImGui.Text(("Detected: %d golden, %d red"):format(stats.foundGolden, stats.foundRed))
		ImGui.Text(("Collected: %d red, %d golden"):format(stats.red, stats.golden))

		local eventCount = tonumber(stats.eventCount) or 0
		local baseEventCount = startEventCount or eventCount
		ImGui.Text(("EventCount: %d  (%+d this run)"):format(eventCount, eventCount - baseEventCount))
		ImGui.Text("Target: " .. tostring(stats.target))
		ImGui.TextColored(0.65, 0.72, 0.82, 1.0, "Press Insert to click the buttons")
		ImGui.End()
	end)
else
	print("[GiftFarm] ImGui missing; teleport loop is running without a panel.")
end

print(("[GiftFarm] Started | whole-map scan | Patrol=%s | Golden=%s Red=%s | EventCount=%d"):format(
	tostring(cfg.patrol),
	tostring(cfg.golden),
	tostring(cfg.red),
	startEventCount or 0
))
