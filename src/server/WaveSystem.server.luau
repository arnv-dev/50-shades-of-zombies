-- Wave Manager Script
-- Handles wave progression, zombie spawning, and game state

local Players = game:GetService("Players")
local ServerStorage = game:GetService("ServerStorage")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

-- Get particle effect template
local function getSpawnEffect()
	local effectsFolder = ReplicatedStorage:FindFirstChild("WaveSystemEffects")
	if not effectsFolder then return nil end
	return effectsFolder:FindFirstChild("SpawnEffect")
end

-- Configuration
local CONFIG = {
	WAVE_DELAY = 20,			-- Seconds between waves
	BASE_ZOMBIES = 20,			-- Starting zombie count
	ZOMBIES_PER_WAVE = 5,		-- Additional zombies per wave
	SPAWN_DELAY = 0.5,			-- Delay between each zombie spawn
	MAX_ZOMBIES = 5000,			-- Maximum zombies at once
	BOSS_WAVE_INTERVAL = 10,	-- Boss every 10 waves
	HEALTH_BOOST_INTERVAL = 20,	-- Health increase every 5 waves
	SPEED_BOOST_PER_WAVE = 0.2,	-- Speed increase per wave
}

-- Game State
local currentWave = 0
local zombiesAlive = 0
local totalZombiesToSpawn = 0
local zombiesSpawned = 0
local isWaveActive = false
local isGameActive = false

-- Forward declarations (needed because functions reference each other)
local endWave
local startWave

-- Get zombie template from ReplicatedStorage
local function getZombieTemplate()
	-- First try direct path
	local template = ReplicatedStorage:FindFirstChild("ZombieTemplate")
	if template then return template end
	
	-- Try folder with typo (your existing one)
	local folder = ReplicatedStorage:FindFirstChild("Zombie Tamplete")
	if folder then
		template = folder:FindFirstChild("ZombieTemplate")
		if template then return template end
	end
	
	-- Try finding any model with ZombieAI inside
	for _, child in ipairs(ReplicatedStorage:GetChildren()) do
		if child:IsA("Model") and child:FindFirstChild("ZombieAI") then
			return child
		end
	end
	
	warn("Zombie template not found in ReplicatedStorage!")
	return nil
end

-- Get spawn position (random around map perimeter)
local function getSpawnPosition()
	local angle = math.random() * math.pi * 2
	local radius = 80 + math.random() * 40  -- 80-120 studs from center
	local x = math.cos(angle) * radius
	local z = math.sin(angle) * radius
	
	-- Find valid ground using raycast
	local rayParams = RaycastParams.new()
	rayParams.IgnoreWater = false
	local result = workspace:Raycast(Vector3.new(x, 100, z), Vector3.new(0, -200, 0), rayParams)
	
	if result and result.Position then
		return result.Position + Vector3.new(0, 3, 0)
	end
	
	-- Fallback to baseplate level
	return Vector3.new(x, 3, z)
end

-- Get spawn points (optional - falls back to random)
local function getSpawnPoints()
	local spawnPointsFolder = workspace:FindFirstChild("ZombieSpawnPoints")
	if not spawnPointsFolder then return nil end
	
	local spawnPoints = {}
	for _, child in spawnPointsFolder:GetChildren() do
		if child:IsA("BasePart") then
			table.insert(spawnPoints, child)
		end
	end
	return #spawnPoints > 0 and spawnPoints or nil
end

-- Create RemoteEvents for client communication
local function setupRemotes()
	local remotesFolder = ReplicatedStorage:FindFirstChild("WaveSystemRemotes")
	if not remotesFolder then
		remotesFolder = Instance.new("Folder")
		remotesFolder.Name = "WaveSystemRemotes"
		remotesFolder.Parent = ReplicatedStorage
	end
	
	local events = {
		"WaveStarted",		-- (waveNumber)
		"WaveEnded",			-- (waveNumber)
		"ZombieKilled",		-- (zombiesRemaining, totalZombies)
		"ZombieSpawned",	-- (zombiesAlive, totalZombies)
		"Countdown",		-- (secondsRemaining)
		"GameStarted",		-- ()
		"GameOver",			-- (finalWave)
	}
	
	for _, eventName in events do
		local remote = remotesFolder:FindFirstChild(eventName)
		if not remote then
			remote = Instance.new("RemoteEvent")
			remote.Name = eventName
			remote.Parent = remotesFolder
		end
	end
	
	return remotesFolder
end

local remotes = setupRemotes()

-- Fire event to all clients
local function fireEvent(eventName, ...)
	remotes:FindFirstChild(eventName):FireAllClients(...)
end

-- Spawn a single zombie
local function spawnZombie()
	local zombieTemplate = getZombieTemplate()
	if not zombieTemplate then
		warn("Zombie template not found!")
		return nil
	end
	
	-- Get spawn position (random or from spawn points)
	local spawnPoints = getSpawnPoints()
	local spawnPosition
	
	if spawnPoints then
		-- Use spawn points if available
		local spawnPoint = spawnPoints[math.random(1, #spawnPoints)]
		spawnPosition = spawnPoint.Position + Vector3.new(0, 3, 0)
	else
		-- Use random position
		spawnPosition = getSpawnPosition()
	end
	
	-- Create spawn particle effect
	local spawnEffectTemplate = getSpawnEffect()
	if spawnEffectTemplate then
		local effect = spawnEffectTemplate:Clone()
		effect.Position = spawnPosition
		effect.Parent = workspace
		
		-- Play particle burst
		local particle = effect:FindFirstChild("ParticleAttachment")
		if particle then
			local emitter = particle:FindFirstChild("SpawnParticles")
			if emitter then
				emitter:Emit(30)
			end
		end
		
		-- Clean up effect
		task.delay(2, function()
			if effect and effect.Parent then
				effect:Destroy()
			end
		end)
	end
	
	-- Clone zombie
	local zombie = zombieTemplate:Clone()
	zombie.Name = "Zombie_" .. tostring(zombiesSpawned)
	zombie.Parent = workspace
	
	-- Position zombie
	if zombie.PrimaryPart then
		zombie:PivotTo(CFrame.new(spawnPosition))
	else
		zombie:MoveTo(spawnPosition)
	end
	
	-- Apply Difficulty Scaling
	local humanoid = zombie:FindFirstChild("Humanoid")
	if humanoid then
		-- Increase Health every 5 waves
		local healthMultiplier = math.floor(currentWave / CONFIG.HEALTH_BOOST_INTERVAL)
		local extraHealth = healthMultiplier * 50
		humanoid.MaxHealth = 100 + extraHealth
		humanoid.Health = humanoid.MaxHealth
		
		-- Increase Speed slightly every wave
		humanoid.WalkSpeed = 12 + (currentWave * CONFIG.SPEED_BOOST_PER_WAVE)
		
		-- Boss Scaling
		if currentWave % CONFIG.BOSS_WAVE_INTERVAL == 0 then
			zombie:ScaleTo(2.5) -- Make it giant
			humanoid.MaxHealth = humanoid.MaxHealth * 5
			humanoid.Health = humanoid.MaxHealth
			humanoid.WalkSpeed = humanoid.WalkSpeed * 0.8 -- Bosses are slower
			zombie.Name = "BOSS_ZOMBIE"
		end
	end
	
	-- Track zombie death
	local humanoid = zombie:FindFirstChild("Humanoid")
	if humanoid then
		humanoid.Died:Connect(function()
			zombiesAlive = zombiesAlive - 1
			fireEvent("ZombieKilled", zombiesAlive, totalZombiesToSpawn)
			
			-- Check if wave is complete
			if zombiesAlive <= 0 and zombiesSpawned >= totalZombiesToSpawn then
				endWave()
			end
			
			-- Clean up zombie after delay
			task.delay(3, function()
				if zombie and zombie.Parent then
					zombie:Destroy()
				end
			end)
		end)
	end
	
	zombiesAlive = zombiesAlive + 1
	zombiesSpawned = zombiesSpawned + 1
	fireEvent("ZombieSpawned", zombiesAlive, totalZombiesToSpawn)
	
	return zombie
end

-- Start spawning zombies for current wave
local function spawnWave()
	if currentWave % CONFIG.BOSS_WAVE_INTERVAL == 0 then
		totalZombiesToSpawn = 1 -- Only one boss for boss wave
	else
		totalZombiesToSpawn = CONFIG.BASE_ZOMBIES + (currentWave - 1) * CONFIG.ZOMBIES_PER_WAVE
	end
	zombiesSpawned = 0
	
	-- Spawn zombies with delay
	for i = 1, totalZombiesToSpawn do
		if not isWaveActive then break end
		
		-- Wait if too many zombies alive
		while zombiesAlive >= CONFIG.MAX_ZOMBIES and isWaveActive do
			task.wait(1)
		end
		
		spawnZombie()
		task.wait(CONFIG.SPAWN_DELAY)
	end
end

-- Start a new wave
startWave = function()
	if isWaveActive then return end
	
	currentWave = currentWave + 1
	isWaveActive = true
	
	fireEvent("WaveStarted", currentWave)
	spawnWave()
end

-- End current wave
endWave = function()
	if not isWaveActive then return end
	
	isWaveActive = false
	fireEvent("WaveEnded", currentWave)
	
	-- Start countdown for next wave
	local countdown = CONFIG.WAVE_DELAY
	while countdown > 0 do
		fireEvent("Countdown", countdown)
		task.wait(1)
		countdown = countdown - 1
	end
	
	-- Start next wave
	startWave()
end

-- Start the game
local function startGame()
	if isGameActive then return end
	
	isGameActive = true
	currentWave = 0
	zombiesAlive = 0
	
	fireEvent("GameStarted")
	
	-- Initial countdown
	local countdown = 20
	while countdown > 0 do
		fireEvent("Countdown", countdown)
		task.wait(1)
		countdown = countdown - 1
	end
	
	startWave()
end

-- Stop the game
local function stopGame()
	isGameActive = false
	isWaveActive = false
	
	-- Clean up all zombies
	for _, child in workspace:GetChildren() do
		if child.Name:find("Zombie_") then
			child:Destroy()
		end
	end
	
	fireEvent("GameOver", currentWave)
end

-- Expose functions via remotes
remotes:FindFirstChild("GameStarted").OnServerEvent:Connect(function(player)
	-- Only allow one player to start the game
	if not isGameActive then
		startGame()
	end
end)

-- Auto-start game when first player joins
Players.PlayerAdded:Connect(function(player)
	if not isGameActive and #Players:GetPlayers() == 1 then
		task.wait(2) -- Give player time to load
		startGame()
	end
end)

-- Handle players already in game
for _, player in Players:GetPlayers() do
	task.wait(1)
	if not isGameActive then
		startGame()
	end
end

print("Wave Manager initialized!")