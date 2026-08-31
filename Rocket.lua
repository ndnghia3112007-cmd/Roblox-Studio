local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Debris = game:GetService("Debris")
local Workspace = game:GetService("Workspace")

local tool = script.Parent
local fireRocket = tool:WaitForChild("FireRocket")

assert(tool:IsA("Tool"), "ServerController must be inside a Tool")
assert(fireRocket:IsA("RemoteEvent"), "FireRocket must be a RemoteEvent")

-- Weapon settings
local COOLDOWN = 0.1

local MAX_DISTANCE = 500
local ROCKET_SPEED = 120
local ROCKET_LIFETIME = 8
local SPAWN_CLEARANCE = 1.5

local EXPLOSION_RADIUS = 15
local MAX_DAMAGE = 100

local DAMAGE_SHOOTER = false

-- Stores the last accepted shot time for every player.
local lastShotTimes: {[Player]: number} = {}

-- Prevents NaN and infinite Vector3 values from being accepted.
local function isFiniteVector3(value: Vector3): boolean
	return value.X == value.X
		and value.Y == value.Y
		and value.Z == value.Z
		and math.abs(value.X) < math.huge
		and math.abs(value.Y) < math.huge
		and math.abs(value.Z) < math.huge
end

local function getMuzzlePosition(handle: BasePart): Vector3
	local muzzle = handle:FindFirstChild("Muzzle")

	if muzzle and muzzle:IsA("Attachment") then
		return muzzle.WorldPosition
	end

	-- Fallback if no Muzzle attachment exists.
	return handle.Position
		+ handle.CFrame.LookVector * ((handle.Size.Z / 2) + 0.5)
end

local function createRocket(
	position: Vector3,
	direction: Vector3
): BasePart
	local rocket = Instance.new("Part")

	rocket.Name = "Rocket"
	rocket.Size = Vector3.new(0.5, 0.5, 2.5)

	rocket.Material = Enum.Material.Metal
	rocket.Color = Color3.fromRGB(70, 70, 70)

	-- The script controls movement and collision with raycasts.
	rocket.Anchored = true
	rocket.CanCollide = false
	rocket.CanTouch = false
	rocket.CanQuery = false

	rocket.CastShadow = false

	-- CFrame.lookAt points the part's front direction toward the target.
	rocket.CFrame = CFrame.lookAt(
		position,
		position + direction
	)

	-- Simple exhaust visual.
	local exhaust = Instance.new("Fire")
	exhaust.Name = "Exhaust"
	exhaust.Size = 2
	exhaust.Heat = 0
	exhaust.Color = Color3.fromRGB(255, 170, 0)
	exhaust.SecondaryColor = Color3.fromRGB(255, 60, 0)
	exhaust.Parent = rocket

	rocket.Parent = Workspace

	return rocket
end

local function createExplosion(
	position: Vector3,
	shooter: Player,
	shooterCharacter: Model
)
	local explosion = Instance.new("Explosion")

	explosion.Position = position
	explosion.BlastRadius = EXPLOSION_RADIUS

	-- We handle damage ourselves.
	explosion.BlastPressure = 200000
	explosion.DestroyJointRadiusPercent = 0
	explosion.ExplosionType = Enum.ExplosionType.NoCraters

	-- An explosion can hit multiple body parts belonging to the same
	-- Humanoid, so remember which Humanoids were already damaged.
	local damagedHumanoids: {[Humanoid]: boolean} = {}

	explosion.Hit:Connect(function(
		hitPart: BasePart,
		distanceFromExplosion: number
	)
		local character = hitPart:FindFirstAncestorOfClass("Model")

		if not character then
			return
		end

		local humanoid = character:FindFirstChildOfClass("Humanoid")

		if not humanoid or humanoid.Health <= 0 then
			return
		end

		if damagedHumanoids[humanoid] then
			return
		end

		if character == shooterCharacter and not DAMAGE_SHOOTER then
			return
		end

		damagedHumanoids[humanoid] = true

		-- Damage decreases linearly with distance.
		--
		-- At the center:
		-- distanceFactor = 1
		--
		-- At the edge:
		-- distanceFactor = 0
		local distanceFactor = 1
		- math.clamp(
			distanceFromExplosion / EXPLOSION_RADIUS,
			0,
			1
		)

		local damage = MAX_DAMAGE * distanceFactor

		if damage > 0 then
			humanoid:TakeDamage(damage)
		end
	end)

	explosion.Parent = Workspace

	-- Clean up the Explosion object and its connections.
	Debris:AddItem(explosion, 3)
end

local function launchRocket(
	shooter: Player,
	shooterCharacter: Model,
	origin: Vector3,
	direction: Vector3
)
	local spawnPosition = origin + direction * SPAWN_CLEARANCE

	local rocket = createRocket(spawnPosition, direction)

	local raycastParameters = RaycastParams.new()

	raycastParameters.FilterType = Enum.RaycastFilterType.Exclude
	raycastParameters.FilterDescendantsInstances = {
		shooterCharacter,
		rocket,
	}

	raycastParameters.IgnoreWater = false

	local previousPosition = spawnPosition
	local distanceTravelled = 0
	local lifetime = 0
	local hasExploded = false

	local heartbeatConnection: RBXScriptConnection?

	local function detonate(position: Vector3)
		if hasExploded then
			return
		end

		hasExploded = true

		if heartbeatConnection then
			heartbeatConnection:Disconnect()
			heartbeatConnection = nil
		end

		if rocket.Parent then
			rocket:Destroy()
		end

		createExplosion(
			position,
			shooter,
			shooterCharacter
		)
	end

	-- Check the small distance between the muzzle and spawn point.
	-- This prevents firing through a wall directly in front of the barrel.
	local initialHit = Workspace:Raycast(
		origin,
		direction * SPAWN_CLEARANCE,
		raycastParameters
	)

	if initialHit then
		detonate(initialHit.Position)
		return
	end

	heartbeatConnection = RunService.Heartbeat:Connect(function(
		deltaTime: number
	)
		if hasExploded then
			return
		end

		if not rocket.Parent then
			if heartbeatConnection then
				heartbeatConnection:Disconnect()
				heartbeatConnection = nil
			end

			return
		end

		lifetime += deltaTime

		local remainingDistance = MAX_DISTANCE - distanceTravelled

		if remainingDistance <= 0 or lifetime >= ROCKET_LIFETIME then
			detonate(previousPosition)
			return
		end

		-- The distance the rocket should move during this frame.
		local stepDistance = math.min(
			ROCKET_SPEED * deltaTime,
			remainingDistance
		)

		local displacement = direction * stepDistance

		-- Check everything between the old and new positions.
		local raycastResult = Workspace:Raycast(
			previousPosition,
			displacement,
			raycastParameters
		)

		if raycastResult then
			detonate(raycastResult.Position)
			return
		end

		local nextPosition = previousPosition + displacement

		rocket.CFrame = CFrame.lookAt(
			nextPosition,
			nextPosition + direction
		)

		previousPosition = nextPosition
		distanceTravelled += stepDistance
	end)

	-- Backup cleanup in case something unexpected prevents detonation.
	Debris:AddItem(rocket, ROCKET_LIFETIME + 2)
end

fireRocket.OnServerEvent:Connect(function(
	player: Player,
	targetPosition: Vector3
)
	-- Never trust the type sent by the client.
	if typeof(targetPosition) ~= "Vector3" then
		return
	end

	if not isFiniteVector3(targetPosition) then
		return
	end

	local character = player.Character

	-- The launcher must actually be equipped by this player.
	if not character or tool.Parent ~= character then
		return
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local handle = tool:FindFirstChild("Handle")

	if not humanoid or humanoid.Health <= 0 then
		return
	end

	if not handle or not handle:IsA("BasePart") then
		return
	end

	local origin = getMuzzlePosition(handle)
	local offset = targetPosition - origin
	local offsetMagnitude = offset.Magnitude

	-- Prevent an invalid direction.
	if offsetMagnitude < 0.001 then
		return
	end

	if offsetMagnitude ~= offsetMagnitude
		or offsetMagnitude == math.huge
	then
		return
	end

	local direction = offset.Unit

	if not isFiniteVector3(direction) then
		return
	end

	-- Authoritative server cooldown.
	local currentTime = os.clock()
	local previousShotTime = lastShotTimes[player] or 0

	if currentTime - previousShotTime < COOLDOWN then
		return
	end

	lastShotTimes[player] = currentTime

	launchRocket(
		player,
		character,
		origin,
		direction
	)
end)

Players.PlayerRemoving:Connect(function(player: Player)
	lastShotTimes[player] = nil
end)
