-- GiftFarm.lua — Can You Pass A Driving Test? (Christmas 2026)
-- Collectibles: Workspace.GoldenPresent (+10 EventCount) and Workspace.Present (+1).
-- Scans the whole map (no distance limit), including gifts nested in folders.
-- Shows a "Gift Farmer" panel: ImGui on desktop executors (Sober) and a
-- touch-friendly ScreenGui panel on Delta / phones. Rerun this script to
-- replace the old copy. On Sober, copy this file to
-- RoRvzzzWare/autoexec/91652462379782/GiftFarm.lua so it auto-starts after
-- the rejoin. On Delta, queue_on_teleport restarts the loadstring after rejoin.

-- Only operate in Can You Pass A Driving Test? (place 91652462379782).
local GAME_PLACE_ID = 91652462379782
-- Used by queue_on_teleport on mobile executors (Delta) where there is no
-- per-place autoexec folder to restart the script after a rejoin.
local SCRIPT_URL = "https://raw.githubusercontent.com/v4vytsc-bit/rs/main/Can%20You%20Pass%20A%20Driving%20Test%3F%20(91652462379782)/GiftFarm.lua"
if game.PlaceId ~= GAME_PLACE_ID then
	print(("[GiftFarm] Not starting: current place is %s, expected %d."):format(
		tostring(game.PlaceId), GAME_PLACE_ID))
	return
end

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local GuiService = game:GetService("GuiService")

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

-- Use the executor's ImGui panel on desktop (RoRvzzzWare-Sober). On phones /
-- Delta there is no ImGui, so a touch-friendly Roblox ScreenGui panel is used.
local hasImGuiApi = false
if ImGui ~= nil then
	local okImGui = pcall(function()
		return type(ImGui.OnRender) == "function"
			and type(ImGui.Begin) == "function"
			and type(ImGui.Button) == "function"
			and type(ImGui.PushStyleColor) == "function"
	end)
	hasImGuiApi = okImGui and true
end
local isTouchDevice = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
local useImGui = hasImGuiApi and not isTouchDevice

local cfg = env.GiftFarmConfig
if type(cfg) ~= "table" then
	cfg = {}
	env.GiftFarmConfig = cfg
end
if cfg.golden == nil then cfg.golden = true end
if cfg.red == nil then cfg.red = true end
if cfg.scanInterval == nil then cfg.scanInterval = 0.05 end
-- Fast teleport-to-gift timing: touch immediately after the direct pivot, give
-- failed attempts quick retries, and only wait longer when a gift survives.
if cfg.attemptWait == nil then cfg.attemptWait = 0.35 end
if cfg.teleportSettle == nil then cfg.teleportSettle = 0.06 end
if cfg.touchHold == nil then cfg.touchHold = 0.08 end
if cfg.collectPause == nil then cfg.collectPause = 0.08 end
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
-- Leave and rejoin the same private server after this many patrol moves
-- with no gift.
if cfg.patrolRejoinAfter == nil then cfg.patrolRejoinAfter = 8 end
if cfg.rejoinCooldown == nil then cfg.rejoinCooldown = 15 end
-- Wait a few seconds after joining/autoexec before starting to farm.
if cfg.autoStartDelay == nil then cfg.autoStartDelay = 3.0 end
-- Stop the farm after this many EventCount points overall (red +1, golden +10)
-- across rejoins. Stored in GiftFarm_eventcount.txt when file APIs exist.
-- maxOverallGifts is the old name from before the limit was changed from gift
-- count to EventCount points; honor it once as a migration fallback.
if cfg.maxOverallEventCount == nil then
	cfg.maxOverallEventCount = tonumber(cfg.maxOverallGifts) or 3123
end
if cfg.maxOverallGifts ~= nil then
	cfg.maxOverallGifts = nil
end
-- How long to wait for the game's EventCount attribute to increase after a
-- gift disappears before treating it as a despawn/stream-out instead of a pickup.
-- The game can batch attribute updates, so allow a few seconds.
if cfg.collectConfirmTimeout == nil then cfg.collectConfirmTimeout = 5.0 end
if cfg.touchPasses == nil then cfg.touchPasses = 2 end
if cfg.onFootAfterAttempts == nil then cfg.onFootAfterAttempts = 3 end

-- Bump this when changing defaults so configs saved by an older version of
-- the script pick up the new patrol and gift-timing values.
local CONFIG_VERSION = 6
if cfg.version ~= CONFIG_VERSION then
	cfg.scanInterval = 0.05
	cfg.patrolWait = 2.0
	cfg.patrolJitter = 0.8
	cfg.attemptWait = 0.35
	cfg.teleportSettle = 0.06
	cfg.touchHold = 0.08
	cfg.collectPause = 0.08
	cfg.goldenAttempts = 6
	cfg.redAttempts = 5
	cfg.patrolRejoinAfter = 8
	cfg.rejoinCooldown = 15
	cfg.collectConfirmTimeout = 5.0
	cfg.touchPasses = 2
	cfg.onFootAfterAttempts = 3
	cfg.version = CONFIG_VERSION
end

local maxOverallEventCount = tonumber(cfg.maxOverallEventCount) or 3123
if maxOverallEventCount < 0 then
	maxOverallEventCount = 0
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
-- Per-run counters, reset every script start so "Collected" and
-- "EventCount (+N this run)" always share the same baseline.
stats.red = 0
stats.golden = 0
stats.missed = 0
stats.eventCount = 0
stats.foundRed = 0
stats.foundGolden = 0
stats.patrols = 0
stats.target = "Scanning..."

-- Overall EventCount points collected, persisted across same-server rejoins.
-- Some executors lack file APIs; fall back to the shared environment table.
-- A separate file/env name avoids mixing this with the old gift-count value.
local OVERALL_FILE = "GiftFarm_eventcount.txt"
local function readOverallFile()
	local value = nil
	pcall(function()
		if type(readfile) ~= "function" then
			return
		end
		if type(isfile) == "function" and not isfile(OVERALL_FILE) then
			return
		end
		local raw = readfile(OVERALL_FILE)
		value = tonumber(tostring(raw or ""):match("%d+"))
	end)
	if value and value >= 0 then
		return math.floor(value)
	end
	return nil
end

local function writeOverallFile(value)
	pcall(function()
		if type(writefile) == "function" then
			writefile(OVERALL_FILE, tostring(value))
		end
	end)
end

local envOverall = tonumber(env.GiftFarmOverallEventCount)
local fileOverall = readOverallFile()
stats.overall = math.max(
	envOverall and math.max(0, math.floor(envOverall)) or 0,
	fileOverall or 0
)

local function updateOverall(add)
	stats.overall = math.max(0, math.floor((stats.overall or 0) + (add or 0)))
	env.GiftFarmOverallEventCount = stats.overall
	writeOverallFile(stats.overall)
end
env.GiftFarmOverallEventCount = stats.overall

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
local lastEventCount = startEventCount
stats.eventCount = startEventCount or 0

-- EventCount is the source of truth for progress toward the overall target.
-- Server attribute updates can arrive slightly after a gift disappears (or,
-- rarely, just before the client sees it removed), so hold small "pending"
-- pickup records until the matching EventCount delta arrives. Unmatched
-- records expire after collectConfirmTimeout and count as missed/despawned.
local pendingPickups = {}
local unassignedEventGain = 0
local unassignedGainAt = 0

local function markPickupCredited(entry)
	if entry.kind == "golden" then
		stats.golden += 1
	else
		stats.red += 1
	end
	print(("[GiftFarm] %s collected (+%d EventCount) | overall %d/%d"):format(
		tostring(entry.kind), entry.worth, stats.overall or 0, maxOverallEventCount))
end

local function matchPendingPickups()
	if #pendingPickups == 0 or unassignedEventGain <= 0 then
		return
	end
	local matchedFlags = {}
	local matched = {}
	-- Attribute +10 gains to golden gifts first so a golden pickup is not
	-- mistaken for ten red pickups when both are waiting for confirmation.
	for pass = 1, 2 do
		for i, entry in ipairs(pendingPickups) do
			if not matchedFlags[i] then
				local wantGolden = (pass == 1)
				local isGolden = (entry.kind == "golden")
				if wantGolden == isGolden and unassignedEventGain >= entry.worth then
					unassignedEventGain -= entry.worth
					matchedFlags[i] = true
					table.insert(matched, entry)
				end
			end
		end
	end
	if #matched == 0 then
		return
	end
	local remaining = {}
	for i, entry in ipairs(pendingPickups) do
		if not matchedFlags[i] then
			table.insert(remaining, entry)
		end
	end
	pendingPickups = remaining
	table.sort(matched, function(a, b)
		return (a.vanishedAt or 0) < (b.vanishedAt or 0)
	end)
	for _, entry in ipairs(matched) do
		markPickupCredited(entry)
	end
end

local function applyEventCountDelta(delta)
	if not delta or delta <= 0 then
		return
	end
	updateOverall(delta)
	unassignedEventGain += delta
	unassignedGainAt = os.clock()
	print(("[GiftFarm] EventCount +%d | overall %d/%d"):format(
		delta, stats.overall, maxOverallEventCount))
	matchPendingPickups()
end

local function recordVanishedGift(kind, pos)
	local worth = (kind == "golden") and 10 or 1
	if not startEventCountKnown then
		-- EventCount attribute unavailable: keep the old "vanished = picked up"
		-- behavior and still count its worth toward the overall target.
		updateOverall(worth)
		markPickupCredited({ kind = kind, worth = worth })
		return
	end
	local entry = {
		kind = kind,
		worth = worth,
		vanishedAt = os.clock(),
		pos = pos,
	}
	table.insert(pendingPickups, entry)
	matchPendingPickups()
end

local function expirePendingPickups(now)
	local timeout = cfg.collectConfirmTimeout or 5.0
	for i = #pendingPickups, 1, -1 do
		local entry = pendingPickups[i]
		if now - entry.vanishedAt >= timeout then
			table.remove(pendingPickups, i)
			stats.missed = (stats.missed or 0) + 1
			print(("[GiftFarm] %s vanished without EventCount gain (not counted)"):format(
				tostring(entry.kind)))
		end
	end
	-- Expire unassigned gains even when no pickup is pending, so a stale
	-- background EventCount increase cannot falsely credit a later gift.
	if unassignedEventGain > 0 and now - unassignedGainAt >= timeout then
		unassignedEventGain = 0
	end
end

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
local limitReached = false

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
local cleanupMobile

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
	local isCurrent = env.GiftFarmToken == token
	if isCurrent then
		env.GiftFarmToken = token + 1
		stats.target = "Stopped (" .. tostring(reason or "left game") .. ")"
	end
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
	-- Remove the panel on STOP / leave so nothing frozen stays on screen.
	if cleanupMobile then
		pcall(function()
			cleanupMobile()
		end)
	end
	if useImGui then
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
	local ok, cf = pcall(function()
		return hrp.CFrame
	end)
	if ok and cf then
		return cf.Position
	end
	return hrp.Position
end

-- Resolve firetouchinterest once; Delta supports it, and this also falls back
-- to the executor environment if the global is only exposed there.
local fireTouch = nil
if type(firetouchinterest) == "function" then
	fireTouch = firetouchinterest
else
	pcall(function()
		local renv = getrenv and getrenv()
		if renv and type(renv.firetouchinterest) == "function" then
			fireTouch = renv.firetouchinterest
		elseif syn and type(syn.firetouchinterest) == "function" then
			fireTouch = syn.firetouchinterest
		end
	end)
end
if not fireTouch then
	print("[GiftFarm] firetouchinterest unavailable; relying on physical touch after teleport.")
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
		if not fireTouch then
			return
		end
		-- firetouchinterest fires Touched on both parts, so one direction is
		-- enough and avoids duplicate pickup calls on the same gift.
		for _, target in ipairs(giftParts) do
			pcall(fireTouch, hrp, target, toggle)
		end
		for _, source in ipairs(extraSources) do
			pcall(fireTouch, source, primaryGift, toggle)
		end
	end

	-- Several short touch pulses over consecutive physics frames make sure the
	-- game sees the contact even if the first attempt lands before replication.
	local passes = math.max(1, math.floor(tonumber(cfg.touchPasses) or 2))
	for pass = 1, passes do
		if not gift:IsDescendantOf(Workspace) then
			break
		end
		fireAll(0)
		task.wait(cfg.touchHold or 0.08)
		fireAll(1)
		if not gift:IsDescendantOf(Workspace) then
			break
		end
		if pass < passes then
			task.wait(0.05)
		end
	end
end

-- Slight position changes on retries help if the car/gift overlaps terrain or
-- if the character is pushed off the gift by collision.
local TELEPORT_OFFSETS = {
	Vector3.new(0, 1.2, 0),
	Vector3.new(0, 0.4, 0),
	Vector3.new(1.6, 1.0, 0),
	Vector3.new(-1.6, 1.0, 0),
	Vector3.new(0, 1.0, 1.6),
	Vector3.new(0, 1.0, -1.6),
	Vector3.new(0, 2.4, 0),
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
		-- Retry on foot for every gift type: the car may not be able to overlap
		-- a gift in a narrow/raised spot, while the character can touch it.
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
		-- On foot: move the whole character onto the gift and stop its limbs.
		local ok = pcall(function()
			char:PivotTo(CFrame.new(destination) * char:GetPivot().Rotation)
		end)
		if not ok then
			hrp.CFrame = CFrame.new(destination) * hrp.CFrame.Rotation
		end
		for _, item in ipairs(char:GetDescendants()) do
			if item:IsA("BasePart") then
				pcall(function()
					item.AssemblyLinearVelocity = Vector3.zero
					item.AssemblyAngularVelocity = Vector3.zero
				end)
			end
		end
	end

	-- Let the new position settle before firing touches.
	task.wait(cfg.teleportSettle or 0.06)
	if not gift:IsDescendantOf(Workspace) then
		return true
	end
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

-- On Delta (mobile/PC) there is no per-place autoexec, so queue this script to
-- run again right after the teleport. Desktop Sober restarts via autoexec.
local function queuePostTeleportRestart()
	if useImGui then
		return true
	end
	local queueFn = nil
	pcall(function()
		if type(queue_on_teleport) == "function" then
			queueFn = queue_on_teleport
		elseif type(queueonteleport) == "function" then
			queueFn = queueonteleport
		elseif syn and type(syn.queue_on_teleport) == "function" then
			queueFn = syn.queue_on_teleport
		end
	end)
	if not queueFn then
		print("[GiftFarm] queue_on_teleport unavailable; run the loadstring again after rejoin.")
		return false
	end
	local code = ('loadstring(game:HttpGet("%s"))()'):format(SCRIPT_URL)
	local ok = pcall(queueFn, code)
	if not ok then
		print("[GiftFarm] Failed to queue script for rejoin; run the loadstring again after teleport.")
	end
	return ok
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
			queuePostTeleportRestart()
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
local targetLastPos = nil
local attempts = 0
local nextAttemptAt = 0
local blacklist = {}

local function clearTarget()
	currentGift, currentKind = nil, nil
	targetLastPos = nil
	attempts = 0
	nextAttemptAt = 0
end

local function maxAttempts(kind)
	if kind == "golden" then
		return cfg.goldenAttempts or 6
	end
	return cfg.redAttempts or 5
end

local function pollEventCount()
	local eventCount = getEventCount()
	if not eventCount then
		return nil
	end
	if not startEventCountKnown then
		startEventCount = eventCount
		startEventCountKnown = true
		lastEventCount = eventCount
	elseif lastEventCount == nil then
		lastEventCount = eventCount
	elseif eventCount > lastEventCount then
		local delta = eventCount - lastEventCount
		lastEventCount = eventCount
		applyEventCountDelta(delta)
	elseif eventCount < lastEventCount then
		-- Attribute reset/resync (e.g. server correction).
		lastEventCount = eventCount
	end
	stats.eventCount = eventCount
	return eventCount
end

local function drainPendingPickups()
	if #pendingPickups == 0 then
		return
	end
	local deadline = os.clock() + (cfg.collectConfirmTimeout or 5.0)
	while #pendingPickups > 0 and os.clock() < deadline
		and not stopped and env.GiftFarmToken == token do
		task.wait(0.1)
		pollEventCount()
		expirePendingPickups(os.clock())
	end
	if stopped or env.GiftFarmToken ~= token then
		return
	end
	-- Any pickup still unresolved when the farm stops is a miss.
	while #pendingPickups > 0 do
		local entry = table.remove(pendingPickups, 1)
		stats.missed = (stats.missed or 0) + 1
		print(("[GiftFarm] %s vanished without EventCount gain (not counted)"):format(
			tostring(entry.kind)))
	end
	unassignedEventGain = 0
end

local function stopAtLimit()
	print(("[GiftFarm] Overall EventCount limit reached (%d/%d) - stopping farm loop"):format(
		stats.overall or 0, maxOverallEventCount))
	stats.target = "Confirming final pickups..."
	clearTarget()
	drainPendingPickups()
	stats.target = ("Overall EventCount limit reached (%d/%d)"):format(
		stats.overall or 0, maxOverallEventCount)
	limitReached = true
end

local function findReplacementGift(kind, pos, exclude, now)
	local bestGift, bestDist = nil, 8
	for gift in pairs(giftSet) do
		if gift ~= exclude and kindOf(gift) == kind then
			local blockedUntil = blacklist[gift]
			if not (blockedUntil and blockedUntil > now) then
				local part = getGiftPart(gift)
				if part then
					local dist = (part.Position - pos).Magnitude
					if dist < bestDist then
						bestGift, bestDist = gift, dist
					end
				end
			end
		end
	end
	return bestGift
end

task.spawn(function()
	if maxOverallEventCount > 0 and (stats.overall or 0) >= maxOverallEventCount then
		limitReached = true
		stats.target = ("Overall EventCount limit reached (%d/%d)"):format(
			stats.overall, maxOverallEventCount)
		print("[GiftFarm] " .. stats.target)
		return
	end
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
		pollEventCount()
		local now = os.clock()
		expirePendingPickups(now)
		if not currentGift and maxOverallEventCount > 0
			and (stats.overall or 0) >= maxOverallEventCount then
			stopAtLimit()
			break
		end

		local char, hrp, humanoid = getCharacter()
		if not char then
			clearTarget()
			stats.target = "Waiting for character..."
			task.wait(0.3)
			continue
		end

		if currentGift then
			local part = getGiftPart(currentGift)
			if part then
				targetLastPos = part.Position
			end
			if currentGift.Parent == nil or not currentGift:IsDescendantOf(Workspace) then
				local vanishedGift = currentGift
				local kind = currentKind
				local lastPos = targetLastPos
				local attempted = attempts > 0
				clearTarget()
				-- Only gifts we actually reached/teleported to are pickup attempts.
				-- A far-away model vanishing is just Roblox streaming it out.
				if kind and attempted and lastPos then
					local originOK, origin = pcall(getOrigin, hrp, humanoid)
					if originOK and origin and (origin - lastPos).Magnitude <= 45 then
						-- If Roblox streamed the gift out and recreated it at the same
						-- spot, keep farming the fresh instance instead of counting a miss.
						local replacement = findReplacementGift(kind, lastPos, vanishedGift, now)
						if replacement then
							currentGift, currentKind = replacement, kind
							local part = getGiftPart(replacement)
							targetLastPos = part and part.Position or lastPos
							attempts = 0
							nextAttemptAt = 0
						else
							recordVanishedGift(kind, lastPos)
							-- Small pause so the game registers the pickup before the next teleport.
							task.wait(cfg.collectPause or 0.08)
						end
					end
				end
			elseif not enabled(currentKind) then
				clearTarget()
			elseif attempts >= maxAttempts(currentKind) and now >= nextAttemptAt then
				-- It survived all tries; skip it briefly and try another gift.
				blacklist[currentGift] = now + (currentKind == "golden" and 6 or 4)
				clearTarget()
			end
		end

		if maxOverallEventCount > 0 and (stats.overall or 0) >= maxOverallEventCount then
			stopAtLimit()
			break
		end

		-- Golden gifts always take priority: if we were heading for a red gift
		-- and a golden one is available (or just streamed in), switch right away.
		if currentGift and currentKind ~= "golden" and cfg.golden then
			local bestGift, kind, dist = pickGift(getOrigin(hrp, humanoid), blacklist, now)
			if bestGift and kind == "golden" then
				currentGift, currentKind = bestGift, kind
				local part = getGiftPart(bestGift)
				targetLastPos = part and part.Position or nil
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
						local limit = cfg.patrolRejoinAfter or 8
						if patrolsSinceGift >= limit then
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
			local part = getGiftPart(bestGift)
			targetLastPos = part and part.Position or nil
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
			local onFootFallback = attempts >= (cfg.onFootAfterAttempts or 3)
			teleportToGift(currentGift, attempts, onFootFallback)
			nextAttemptAt = os.clock() + (cfg.attemptWait or 0.35)
		end

		task.wait(cfg.scanInterval)
	end
	if not stopped and not limitReached then
		shutdown(env.GiftFarmToken == token and "ended" or "replaced")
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

-- Touch-friendly Roblox ScreenGui panel used on Delta / phones (no ImGui).
local function createMobileUi()
	-- Remove a leftover panel from a previous run of this script.
	local oldGui = env.GiftFarmMobileGui
	if typeof(oldGui) == "Instance" then
		pcall(function()
			oldGui:Destroy()
		end)
	end
	env.GiftFarmMobileGui = nil

	local guiParent = nil
	local okHui, hui = pcall(function()
		if type(gethui) == "function" then
			return gethui()
		end
		return nil
	end)
	if okHui and hui ~= nil then
		guiParent = hui
	end
	if typeof(guiParent) ~= "Instance" then
		local okPg, pg = pcall(function()
			return LP:WaitForChild("PlayerGui", 5)
		end)
		if okPg and pg ~= nil then
			guiParent = pg
		end
	end
	if typeof(guiParent) ~= "Instance" then
		print("[GiftFarm] No UI parent available; running without a panel.")
		return
	end

	local gui
	local renderConn
	cleanupMobile = function()
		if renderConn then
			local conn = renderConn
			renderConn = nil
			pcall(function()
				conn:Disconnect()
			end)
		end
		if gui then
			if env.GiftFarmMobileGui == gui then
				env.GiftFarmMobileGui = nil
			end
			local target = gui
			gui = nil
			pcall(function()
				target:Destroy()
			end)
		end
		cleanupMobile = nil
	end

	gui = Instance.new("ScreenGui")
	gui.Name = "GiftFarmerUI"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.DisplayOrder = 999999
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Enabled = true

	pcall(function()
		if protect_gui then
			protect_gui(gui)
		elseif syn and syn.protect_gui then
			syn.protect_gui(gui)
		end
	end)

	local parented = pcall(function()
		gui.Parent = guiParent
	end)
	if not parented or gui.Parent == nil then
		local okPg, pg = pcall(function()
			return LP:FindFirstChild("PlayerGui") or LP:WaitForChild("PlayerGui", 5)
		end)
		if okPg and pg ~= nil then
			parented = pcall(function()
				gui.Parent = pg
			end)
		else
			parented = false
		end
	end
	if not parented or gui.Parent == nil then
		print("[GiftFarm] Could not attach the on-screen panel; running without it.")
		cleanupMobile()
		return
	end
	env.GiftFarmMobileGui = gui

	local BASE_W, BASE_H, HEADER_H = 300, 344, 34
	local PANEL_BG = Color3.fromRGB(19, 24, 33)
	local HEADER_BG = Color3.fromRGB(31, 39, 53)
	local TEXT_COLOR = Color3.fromRGB(198, 208, 224)
	local ACCENT = Color3.fromRGB(255, 213, 92)
	local BUTTON_TEXT = Color3.fromRGB(245, 248, 255)
	local BUTTON_OFF = Color3.fromRGB(45, 54, 71)
	local GOLDEN_ON = Color3.fromRGB(126, 92, 22)
	local RED_ON = Color3.fromRGB(128, 34, 45)
	local STOP_COLOR = Color3.fromRGB(132, 33, 43)

	local panel = Instance.new("Frame")
	panel.Name = "GiftFarmerPanel"
	panel.AnchorPoint = Vector2.new(0, 0)
	panel.Position = UDim2.fromOffset(12, 8)
	panel.Size = UDim2.fromOffset(BASE_W, BASE_H)
	panel.BackgroundColor3 = PANEL_BG
	panel.BackgroundTransparency = 0.04
	panel.BorderSizePixel = 0
	panel.ClipsDescendants = true
	panel.Active = true
	panel.Parent = gui

	local panelCorner = Instance.new("UICorner")
	panelCorner.CornerRadius = UDim.new(0, 10)
	panelCorner.Parent = panel

	local panelStroke = Instance.new("UIStroke")
	panelStroke.Color = Color3.fromRGB(72, 86, 108)
	panelStroke.Thickness = 1
	panelStroke.Parent = panel

	local scale = Instance.new("UIScale")
	scale.Scale = 1
	scale.Parent = panel

	local header = Instance.new("Frame")
	header.Name = "Header"
	header.Size = UDim2.new(1, 0, 0, HEADER_H)
	header.BackgroundColor3 = HEADER_BG
	header.BackgroundTransparency = 0.05
	header.BorderSizePixel = 0
	header.Active = true
	header.Parent = panel

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.BackgroundTransparency = 1
	title.Position = UDim2.fromOffset(12, 0)
	title.Size = UDim2.new(1, -60, 1, 0)
	title.Font = Enum.Font.GothamBold
	title.Text = "GIFT FARMER"
	title.TextColor3 = ACCENT
	title.TextSize = 17
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Parent = header

	local collapseBtn = Instance.new("TextButton")
	collapseBtn.Name = "Collapse"
	collapseBtn.AnchorPoint = Vector2.new(1, 0)
	collapseBtn.Position = UDim2.new(1, -6, 0, 4)
	collapseBtn.Size = UDim2.fromOffset(36, 26)
	collapseBtn.BackgroundColor3 = Color3.fromRGB(48, 59, 79)
	collapseBtn.BorderSizePixel = 0
	collapseBtn.Text = "-"
	collapseBtn.TextColor3 = BUTTON_TEXT
	collapseBtn.TextSize = 18
	collapseBtn.Font = Enum.Font.GothamBold
	collapseBtn.Parent = header

	local collapseCorner = Instance.new("UICorner")
	collapseCorner.CornerRadius = UDim.new(0, 6)
	collapseCorner.Parent = collapseBtn

	local body = Instance.new("Frame")
	body.Name = "Body"
	body.Position = UDim2.fromOffset(0, HEADER_H)
	body.Size = UDim2.new(1, 0, 1, -HEADER_H)
	body.BackgroundTransparency = 1
	body.Parent = panel

	local function makeButton(name, y, height, text, bg)
		local btn = Instance.new("TextButton")
		btn.Name = name
		btn.Position = UDim2.fromOffset(10, y)
		btn.Size = UDim2.new(1, -20, 0, height)
		btn.BackgroundColor3 = bg
		btn.BorderSizePixel = 0
		btn.AutoButtonColor = true
		btn.Active = true
		btn.Text = text
		btn.TextColor3 = BUTTON_TEXT
		btn.TextSize = 16
		btn.Font = Enum.Font.GothamBold
		btn.Parent = body
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 8)
		c.Parent = btn
		return btn
	end

	local function makeLabel(name, y, height, text, color, wrapped)
		local lab = Instance.new("TextLabel")
		lab.Name = name
		lab.Position = UDim2.fromOffset(12, y)
		lab.Size = UDim2.new(1, -24, 0, height)
		lab.BackgroundTransparency = 1
		lab.Text = text
		lab.TextColor3 = color
		lab.TextSize = 13
		lab.Font = Enum.Font.Gotham
		lab.TextXAlignment = Enum.TextXAlignment.Left
		lab.TextYAlignment = Enum.TextYAlignment.Top
		lab.TextWrapped = wrapped == true
		lab.Parent = body
		return lab
	end

	local subtitle = makeLabel("Subtitle", 2, 16, "Can You Pass A Driving Test?", Color3.fromRGB(160, 172, 192), false)
	subtitle.TextSize = 13

	local goldenBtn = makeButton("GoldenToggle", 20, 40, "Golden Gift: ON  (+10)", GOLDEN_ON)
	local redBtn = makeButton("RedToggle", 62, 40, "Red Gift: ON  (+1)", RED_ON)
	local stopBtn = makeButton("Stop", 104, 36, "STOP SCRIPT", STOP_COLOR)

	local scanLabel = makeLabel("Scan", 145, 16, "", TEXT_COLOR, false)
	local patrolSearchLabel = makeLabel("PatrolSearch", 161, 16, "", TEXT_COLOR, false)
	local patrolLabel = makeLabel("Patrols", 177, 16, "", TEXT_COLOR, false)
	local detectedLabel = makeLabel("Detected", 193, 16, "", TEXT_COLOR, false)
	local collectedLabel = makeLabel("Collected", 209, 16, "", TEXT_COLOR, false)
	local overallLabel = makeLabel("Overall", 225, 16, "", TEXT_COLOR, false)
	local eventLabel = makeLabel("EventCount", 241, 16, "", TEXT_COLOR, false)
	local targetLabel = makeLabel("Target", 257, 38, "", TEXT_COLOR, true)

	local function refreshScale()
		local vw, vh = 800, 600
		local cam = Workspace.CurrentCamera
		if cam then
			local vs = cam.ViewportSize
			vw, vh = vs.X, vs.Y
		end
		local insetTop = 0
		pcall(function()
			local inset = GuiService:GetGuiInset()
			insetTop = inset.Y or 0
		end)
		local availH = math.max(120, vh - insetTop)
		local s = math.min((vw - 16) / BASE_W, (availH - 12) / BASE_H)
		s = math.clamp(s, 0.6, 1.0)
		scale.Scale = s
	end

	local function clampPanel()
		local cam = Workspace.CurrentCamera
		if not cam then
			return
		end
		local vs = cam.ViewportSize
		local abs = panel.AbsolutePosition
		local sz = panel.AbsoluteSize
		local insetTop = 0
		pcall(function()
			local inset = GuiService:GetGuiInset()
			insetTop = inset.Y or 0
		end)
		local offX, offY = 0, 0
		if abs.X < 0 then
			offX = -abs.X
		elseif abs.X + sz.X > vs.X then
			offX = vs.X - (abs.X + sz.X)
		end
		if abs.Y < insetTop then
			offY = insetTop - abs.Y
		elseif abs.Y + sz.Y > vs.Y then
			offY = vs.Y - (abs.Y + sz.Y)
		end
		if offX ~= 0 or offY ~= 0 then
			local pos = panel.Position
			panel.Position = UDim2.new(
				pos.X.Scale, pos.X.Offset + offX,
				pos.Y.Scale, pos.Y.Offset + offY
			)
		end
	end

	local function refreshLabels()
		goldenBtn.Text = ("Golden Gift: %s  (+10)"):format(cfg.golden and "ON" or "OFF")
		goldenBtn.BackgroundColor3 = cfg.golden and GOLDEN_ON or BUTTON_OFF
		redBtn.Text = ("Red Gift: %s  (+1)"):format(cfg.red and "ON" or "OFF")
		redBtn.BackgroundColor3 = cfg.red and RED_ON or BUTTON_OFF

		local scanText = (cfg.scanRadius or math.huge) == math.huge
			and "whole map (no distance limit)"
			or ("%d studs"):format(cfg.scanRadius)
		scanLabel.Text = "Scan area: " .. scanText
		local patrolText = "OFF"
		if cfg.patrol then
			patrolText = ("ON (%.1fs-%.1fs per spot)"):format(
				cfg.patrolWait, cfg.patrolWait + (cfg.patrolJitter or 0))
		end
		patrolSearchLabel.Text = "Patrol search: " .. patrolText
		patrolLabel.Text = ("Patrols: %d/%d (auto-rejoin)"):format(
			stats.patrols or 0, cfg.patrolRejoinAfter or 8)
		detectedLabel.Text = ("Detected: %d golden, %d red"):format(
			stats.foundGolden or 0, stats.foundRed or 0)
		collectedLabel.Text = ("Collected: %d red, %d golden"):format(
			stats.red or 0, stats.golden or 0)
		overallLabel.Text = ("Overall EventCount: %d/%d"):format(
			stats.overall or 0, maxOverallEventCount)

		local eventCount = tonumber(stats.eventCount) or 0
		local baseEventCount = startEventCount or eventCount
		eventLabel.Text = ("EventCount: %d  (%+d this run)"):format(eventCount, eventCount - baseEventCount)
		targetLabel.Text = "Target: " .. tostring(stats.target or "...")
	end

	local collapsed = false
	collapseBtn.Activated:Connect(function()
		if stopped or env.GiftFarmToken ~= token then
			return
		end
		collapsed = not collapsed
		body.Visible = not collapsed
		panel.Size = UDim2.fromOffset(BASE_W, collapsed and HEADER_H or BASE_H)
		collapseBtn.Text = collapsed and "+" or "-"
		if not collapsed then
			refreshScale()
			clampPanel()
		end
	end)

	local dragging = false
	local dragStart = nil
	local startOffset = nil
	header.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			startOffset = panel.Position
			input.Changed:Connect(function()
				if input.UserInputState == Enum.UserInputState.End then
					dragging = false
					dragStart = nil
					startOffset = nil
				end
			end)
		end
	end)
	header.InputChanged:Connect(function(input)
		if not dragging or not dragStart or not startOffset then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement
			or input.UserInputType == Enum.UserInputType.Touch then
			local delta = input.Position - dragStart
			panel.Position = UDim2.new(
				startOffset.X.Scale, startOffset.X.Offset + delta.X,
				startOffset.Y.Scale, startOffset.Y.Offset + delta.Y
			)
			clampPanel()
		end
	end)

	goldenBtn.Activated:Connect(function()
		if stopped or env.GiftFarmToken ~= token then
			return
		end
		toggleGolden()
		refreshLabels()
	end)
	redBtn.Activated:Connect(function()
		if stopped or env.GiftFarmToken ~= token then
			return
		end
		toggleRed()
		refreshLabels()
	end)
	stopBtn.Activated:Connect(function()
		if stopped then
			return
		end
		stopScript()
	end)

	refreshScale()
	refreshLabels()
	clampPanel()

	local acc = 0
	local lastVw, lastVh = -1, -1
	renderConn = RunService.Heartbeat:Connect(function(dt)
		if stopped or env.GiftFarmToken ~= token or gui == nil or gui.Parent == nil then
			if cleanupMobile then
				cleanupMobile()
			end
			return
		end
		acc += dt
		if acc < 0.15 then
			return
		end
		acc = 0
		refreshScale()
		local cam = Workspace.CurrentCamera
		local vw, vh = 0, 0
		if cam then
			local vs = cam.ViewportSize
			vw, vh = vs.X, vs.Y
		end
		if vw ~= lastVw or vh ~= lastVh then
			lastVw, lastVh = vw, vh
			clampPanel()
		end
		refreshLabels()
	end)

	print("[GiftFarm] On-screen touch panel created (Delta/mobile UI).")
end

if useImGui then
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
			stats.patrols or 0, cfg.patrolRejoinAfter or 8))
		ImGui.Text(("Detected: %d golden, %d red"):format(stats.foundGolden, stats.foundRed))
		ImGui.Text(("Collected: %d red, %d golden"):format(stats.red, stats.golden))
		ImGui.Text(("Overall EventCount: %d/%d"):format(stats.overall or 0, maxOverallEventCount))

		local eventCount = tonumber(stats.eventCount) or 0
		local baseEventCount = startEventCount or eventCount
		ImGui.Text(("EventCount: %d  (%+d this run)"):format(eventCount, eventCount - baseEventCount))
		ImGui.Text("Target: " .. tostring(stats.target))
		ImGui.TextColored(0.65, 0.72, 0.82, 1.0, "Press Insert to click the buttons")
		ImGui.End()
	end)
else
	if not hasImGuiApi then
		print("[GiftFarm] ImGui unavailable; using on-screen touch panel instead.")
	end
	createMobileUi()
end

print(("[GiftFarm] Started | whole-map scan | Patrol=%s | Golden=%s Red=%s | EventCount=%d"):format(
	tostring(cfg.patrol),
	tostring(cfg.golden),
	tostring(cfg.red),
	startEventCount or 0
))
