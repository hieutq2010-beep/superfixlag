--[[
  SUPER FIX LAG  ·  Roblox Delta executor
  Xoá địa hình (Terrain), ẩn toàn bộ cảnh trí, chỉ giữ quái / NPC, cắt hiệu ứng nặng.

  Cách dùng: paste toàn bộ file vào editor của Delta và Execute (hoặc Loadstring).
  Toàn bộ thay đổi chỉ ở phía client của máy bạn, không gửi lên server,
  không ghi vào game — nên reload trang là quay về nguyên trạng.

  Tinh chỉnh: sửa bảng CONFIG ngay bên dưới.
]]

--==================== CONFIG ====================--
local CONFIG = {
    ClearTerrain     = true,   -- xoá sạch voxel terrain
    HideWater        = true,   -- làm nước phẳng & trong suốt
    NoGravityIfClear = false,  -- true = gravity 0 sau khi xoá đất (chống rơi xuống vực)
    DestroyParts     = false,  -- true = Destroy hẳn (nhẹ RAM nhất, dễ làm script game báo lỗi)
    HideDecals       = true,   -- ẩn texture/decal
    KillEffects      = true,   -- tắt ParticleEmitter/Trail/Beam/Smoke/Fire/Sparkles
    KillLights       = true,   -- tắt PointLight/SpotLight/SurfaceLight
    KillShadows      = true,   -- tắt shadow toàn cục
    KillPostFX       = true,   -- tắt Bloom/DOF/ColorCorrection...
    LowQuality       = true,   -- hạ QualityLevel + MeshPartDetailLevel
    KeepOwnCharacter = true,   -- luôn thấy nhân vật của bạn
    KeepOtherPlayers = false,  -- false = ẩn luôn người chơi khác
    KeepNpcHumanoid  = true,   -- giữ mọi Model có Humanoid mà không phải người chơi
    KeepNames        = {       -- giữ thêm theo tên (không phân biệt hoa thường)
        "quái", "quai", "monster", "npc", "boss", "enemy", "mob", "creep"
    },
    ScanInterval     = 3.0,    -- giây, quét lại danh sách cần giữ
    HudEnabled       = true,   -- bảng trạng thái ở góc màn hình
}
--================================================--

local Players    = game:GetService("Players")
local Lighting   = game:GetService("Lighting")
local RunService = game:GetService("RunService")
local Workspace  = workspace

local lp = Players.LocalPlayer

local stats = { hidden = 0, destroyed = 0, kept = 0, terrain = false, fps = 0 }
local protected = {}      -- [instance] = true  → không đụng vào
local queued = {}        -- instance mới cần xử lý

--==================== helpers ====================--
local function lower(s)
    return string.lower(tostring(s))
end

local function nameMatches(name, list)
    local n = lower(name)
    for _, k in ipairs(list) do
        if string.find(n, lower(k), 1, true) then
            return true
        end
    end
    return false
end

local function isOwnCharacter(model)
    return lp.Character ~= nil and model == lp.Character
end

local function isKeptModel(model)
    if CONFIG.KeepOwnCharacter and isOwnCharacter(model) then
        return true
    end

    if model:FindFirstChildOfClass("Humanoid") then
        local plr = Players:GetPlayerFromCharacter(model)
        if plr then
            -- đây là người chơi: chỉ giữ theo cấu hình
            return (plr == lp and CONFIG.KeepOwnCharacter) or CONFIG.KeepOtherPlayers
        end
        return CONFIG.KeepNpcHumanoid
    end

    return nameMatches(model.Name, CONFIG.KeepNames)
end

local function isProtectedAncestor(obj)
    local p = obj
    while p and p ~= Workspace do
        if protected[p] then
            return true
        end
        p = p.Parent
    end
    return false
end

--==================== terrain ====================--
local function nukeTerrain()
    local t = Workspace:FindFirstChildOfClass("Terrain")
    if not t then
        return
    end

    if CONFIG.ClearTerrain then
        pcall(function()
            t:Clear()
        end)
        stats.terrain = true

        if CONFIG.NoGravityIfClear then
            pcall(function()
                Workspace.Gravity = 0
            end)
        end
    end

    if CONFIG.HideWater then
        pcall(function()
            t.WaterWaveSize = 0
            t.WaterWaveSpeed = 0
            t.WaterReflectance = 0
            t.WaterTransparency = 1
        end)
    end
end

--==================== render tuning ====================--
local function tuneRender()
    if CONFIG.KillShadows then
        pcall(function()
            Lighting.GlobalShadows = false
            Lighting.ShadowSoftness = 0
        end)
    end

    pcall(function()
        Lighting.EnvironmentDiffuseScale = 0
        Lighting.EnvironmentSpecularScale = 0
        Lighting.Ambient = Color3.fromRGB(0, 0, 0)
        Lighting.OutdoorAmbient = Color3.fromRGB(0, 0, 0)
    end)

    if CONFIG.KillPostFX then
        for _, fx in ipairs(Lighting:GetChildren()) do
            if fx:IsA("PostEffect") then
                pcall(function()
                    fx.Enabled = false
                end)
            end
        end
    end

    if CONFIG.LowQuality then
        pcall(function()
            local r = settings().Rendering
            r.QualityLevel = Enum.QualityLevel.Level01
            r.MeshPartDetailLevel = Enum.MeshPartDetailLevel.Level01
        end)
    end
end

--==================== cull ====================--
local function cullOne(obj)
    if protected[obj] or isProtectedAncestor(obj) then
        return
    end

    if obj:IsA("BasePart") then
        if CONFIG.DestroyParts then
            local ok = pcall(function()
                obj:Destroy()
            end)
            if ok then
                stats.destroyed = stats.destroyed + 1
            end
        else
            pcall(function()
                obj.Transparency = 1
                obj.CastShadow = false
                obj.CanQuery = false
                obj.CanTouch = false
            end)
            stats.hidden = stats.hidden + 1
        end
        return
    end

    if CONFIG.HideDecals and (obj:IsA("Decal") or obj:IsA("Texture")) then
        pcall(function()
            obj.Transparency = 1
        end)
        return
    end

    if CONFIG.KillEffects and (obj:IsA("ParticleEmitter") or obj:IsA("Trail") or obj:IsA("Beam")
        or obj:IsA("Smoke") or obj:IsA("Fire") or obj:IsA("Sparkles")) then
        pcall(function()
            obj.Enabled = false
        end)
        return
    end

    if CONFIG.KillLights and (obj:IsA("PointLight") or obj:IsA("SpotLight") or obj:IsA("SurfaceLight")) then
        pcall(function()
            obj.Enabled = false
        end)
    end
end

local function rebuildProtected()
    protected = {}
    local kept = 0

    for _, obj in ipairs(Workspace:GetChildren()) do
        local keep = false
        if obj:IsA("Model") then
            keep = isKeptModel(obj)
        elseif obj:IsA("BasePart") then
            keep = nameMatches(obj.Name, CONFIG.KeepNames)
            if not keep and CONFIG.KeepOwnCharacter and lp.Character then
                keep = obj == lp.Character
            end
        end

        if keep then
            protected[obj] = true
            kept = kept + 1
            for _, d in ipairs(obj:GetDescendants()) do
                protected[d] = true
            end
        end
    end

    stats.kept = kept
end

local function fullCull()
    rebuildProtected()
    for _, obj in ipairs(Workspace:GetDescendants()) do
        cullOne(obj)
    end
end

--==================== HUD ====================--
local hud, hudText, fpsLabel
local frames, elapsed = 0, 0

local function buildHud()
    if not CONFIG.HudEnabled then
        return
    end
    local gui = Instance.new("ScreenGui")
    gui.Name = "SuperFixLag"
    gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true
    gui.DisplayOrder = 9999
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

    local frame = Instance.new("Frame")
    frame.Size = UDim2.fromOffset(196, 96)
    frame.Position = UDim2.new(0, 10, 0, 10)
    frame.BackgroundColor3 = Color3.fromRGB(12, 14, 16)
    frame.BackgroundTransparency = 0.15
    frame.BorderSizePixel = 0
    frame.Parent = gui

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 10)
    corner.Parent = frame

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, -16, 0, 20)
    title.Position = UDim2.new(0, 8, 0, 6)
    title.BackgroundTransparency = 1
    title.Font = Enum.Font.GothamBold
    title.TextSize = 12
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.TextColor3 = Color3.fromRGB(120, 240, 170)
    title.Text = "SUPER FIX LAG"
    title.Parent = frame

    hudText = Instance.new("TextLabel")
    hudText.Size = UDim2.new(1, -16, 0, 44)
    hudText.Position = UDim2.new(0, 8, 0, 24)
    hudText.BackgroundTransparency = 1
    hudText.Font = Enum.Font.Gotham
    hudText.TextSize = 11
    hudText.TextXAlignment = Enum.TextXAlignment.Left
    hudText.TextYAlignment = Enum.TextYAlignment.Top
    hudText.TextColor3 = Color3.fromRGB(225, 230, 235)
    hudText.Text = ""
    hudText.Parent = frame

    fpsLabel = Instance.new("TextLabel")
    fpsLabel.Size = UDim2.new(1, -16, 0, 16)
    fpsLabel.Position = UDim2.new(0, 8, 1, -20)
    fpsLabel.BackgroundTransparency = 1
    fpsLabel.Font = Enum.Font.GothamBold
    fpsLabel.TextSize = 11
    fpsLabel.TextXAlignment = Enum.TextXAlignment.Left
    fpsLabel.TextColor3 = Color3.fromRGB(255, 210, 120)
    fpsLabel.Text = "FPS --"
    fpsLabel.Parent = frame

    local parent = lp:FindFirstChild("PlayerGui") or game:GetService("CoreGui")
    gui.Parent = parent
    hud = gui
end

local function updateHud()
    if not hudText then
        return
    end
    hudText.Text = string.format(
        "an: %d  · xoa: %d\nterrain: %s\nquai/NPC giu: %d",
        stats.hidden,
        stats.destroyed,
        stats.terrain and "da xoa" or "chua",
        stats.kept
    )
    if fpsLabel then
        fpsLabel.Text = string.format("FPS %d", math.floor(stats.fps + 0.5))
    end
end

--==================== luong chinh ====================--
local function flushQueue()
    local n = #queued
    if n == 0 then
        return
    end
    for i = 1, n do
        local obj = queued[i]
        if obj and obj.Parent then
            cullOne(obj)
        end
    end
    queued = {}
end

local function start()
    nukeTerrain()
    tuneRender()
    fullCull()
    buildHud()

    Workspace.DescendantAdded:Connect(function(obj)
        queued[#queued + 1] = obj
        if #queued >= 300 then
            flushQueue()
        end
    end)

    lp.CharacterAdded:Connect(function()
        task.wait(0.5)
        rebuildProtected()
        fullCull()
    end)

    local accScan, accHud, accFps = 0, 0, 0

    RunService.Heartbeat:Connect(function(dt)
        frames = frames + 1
        elapsed = elapsed + dt
        accScan = accScan + dt
        accHud = accHud + dt

        if elapsed >= 0.5 then
            stats.fps = frames / elapsed
            frames, elapsed = 0, 0
        end

        if accScan >= CONFIG.ScanInterval then
            accScan = 0
            rebuildProtected()
            flushQueue()

            -- các part mới lọt vào (streaming) nhưng chưa qua cullOne
            for _, obj in ipairs(Workspace:GetDescendants()) do
                if obj:IsA("BasePart") and not protected[obj] and obj.Transparency < 1 then
                    cullOne(obj)
                end
            end
        end

        if accHud >= 0.5 then
            accHud = 0
            updateHud()
        end
    end)

    flushQueue()
end

local ok, err = pcall(start)
if not ok then
    warn("[SuperFixLag] loi khoi tao: " .. tostring(err))
end
