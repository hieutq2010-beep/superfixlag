--[[
  SUPER FIX LAG v3.1 (debug + robust)
  - In ra [SFL] ở từng bước để biết dừng ở đâu
  - Không dùng _G cleanup (tránh lỗi sandbox)
  - Không dùng math.clamp (tránh executor thiếu hàm)
  - AnchorPoint căn giữa dialog (không lệch trên mobile)
  - Fix đơn vị GPU/CPU (giây → ms)
  - Preset 100%: ẩn map + giữ NPC + tắt effects/lights (không destroy part, gravity bình thường)
]]

print("[SFL] loaded")

-- ==================== SERVICES (pcall) ====================
local function svc(name)
    local ok, s = pcall(function() return game:GetService(name) end)
    if ok then return s end
    return nil
end

local Players      = svc("Players")
local Lighting     = svc("Lighting")
local RunService   = svc("RunService")
local StatsService = svc("Stats")
local Workspace    = workspace
local lp           = Players and Players.LocalPlayer

if not (Players and Lighting and RunService and lp) then
    warn("[SFL] thieu service co ban, khong chay duoc")
    return
end

print("[SFL] services ok")

-- ==================== CONFIG ====================
local BASE_CONFIG = {
    NoGravityIfClear = false,
    ProtectNpc       = true,
    KeepOwnCharacter = true,
    KeepOtherPlayers = false,
    KeepNpcHumanoid  = true,
    KeepNames        = { "quái", "quai", "monster", "npc", "boss", "enemy", "mob", "creep" },
    ScanInterval     = 3.0,
}

local PRESETS = {
    [50] = {
        Label = "50%  -  Nhe tay",
        Desc  = "Cat hieu ung nang, giam chat luong.\nMap + NPC + chieu thuc van con.",
        ClearTerrain=false, HideWater=false,
        HideParts=false, DestroyParts=false,
        HideDecals=true, KillEffects=true, KillLights=true,
        KillShadows=true, KillPostFX=true, LowQuality=true,
        AmbientLevel=128, ProtectNpc=false, NoGravityIfClear=false,
    },
    [70] = {
        Label = "70%  -  Trung binh",
        Desc  = "An map, giu NPC va nhan vat.\nChieu thuc van hien thi.",
        ClearTerrain=true, HideWater=true,
        HideParts=true, DestroyParts=false,
        HideDecals=true, KillEffects=false, KillLights=false,
        KillShadows=true, KillPostFX=true, LowQuality=true,
        AmbientLevel=80, ProtectNpc=true, NoGravityIfClear=false,
    },
    [100] = {
        Label = "100%  -  Toi da",
        Desc  = "An ban do, giu NPC / quai / nhan vat.\nCat luon hieu ung, den, decal.",
        ClearTerrain=true, HideWater=true,
        HideParts=true, DestroyParts=false,
        HideDecals=true, KillEffects=true, KillLights=true,
        KillShadows=true, KillPostFX=true, LowQuality=true,
        AmbientLevel=40, ProtectNpc=true, NoGravityIfClear=false,
    },
}

local CONFIG = {}
for k, v in pairs(BASE_CONFIG) do CONFIG[k] = v end

-- ==================== STATE ====================
local stats = { hidden=0, destroyed=0, kept=0, terrain=false, fps=0, frameMs=0, ram=0, cpu=0, gpu=0 }
local protected = {}
local queued = {}
local protectedDirty = false
local activePreset = nil
local fixStarted = false
local fixConnections = {}
local chooserGui, dialogGui, bubbleGui, panelGui

-- ==================== HELPERS ====================
local function lower(s) return string.lower(tostring(s)) end

local function clamp01(v)
    if v < 0 then return 0 end
    if v > 1 then return 1 end
    return v
end

local function c255(v)
    return math.floor(clamp01(v) * 255 + 0.5)
end

local function colorToHex(c)
    return string.format("%02x%02x%02x", c255(c.R), c255(c.G), c255(c.B))
end

local function nameMatches(name, list)
    local n = lower(name)
    for _, k in ipairs(list) do
        if string.find(n, lower(k), 1, true) then return true end
    end
    return false
end

local function isOwnCharPart(obj)
    if not lp.Character then return false end
    if obj == lp.Character then return true end
    return obj:IsDescendantOf(lp.Character)
end

local function isKeptModel(model)
    if CONFIG.KeepOwnCharacter and lp.Character and model == lp.Character then return true end
    if model:FindFirstChildOfClass("Humanoid") then
        local plr = Players:GetPlayerFromCharacter(model)
        if plr then
            return (plr == lp and CONFIG.KeepOwnCharacter) or CONFIG.KeepOtherPlayers
        end
        return CONFIG.KeepNpcHumanoid
    end
    return nameMatches(model.Name, CONFIG.KeepNames)
end

local function isProtectedAncestor(obj)
    local p = obj
    while p and p ~= Workspace do
        if protected[p] then return true end
        p = p.Parent
    end
    return false
end

local function isPartOfKeptModel(obj)
    local p = obj
    while p and p ~= Workspace do
        if p:IsA("Model") and isKeptModel(p) then return true end
        p = p.Parent
    end
    return false
end

-- ==================== TERRAIN ====================
local function nukeTerrain()
    local t = Workspace:FindFirstChildOfClass("Terrain")
    if not t then return end
    if CONFIG.ClearTerrain then
        pcall(function() t:Clear() end)
        stats.terrain = true
        if CONFIG.NoGravityIfClear then
            pcall(function() Workspace.Gravity = 0 end)
        end
    end
    if CONFIG.HideWater then
        pcall(function()
            t.WaterWaveSize = 0; t.WaterWaveSpeed = 0
            t.WaterReflectance = 0; t.WaterTransparency = 1
        end)
    end
end

-- ==================== RENDER ====================
local function tuneRender()
    if CONFIG.KillShadows then
        pcall(function()
            Lighting.GlobalShadows = false
            Lighting.ShadowSoftness = 0
        end)
    end
    local a = CONFIG.AmbientLevel or 40
    pcall(function()
        Lighting.EnvironmentDiffuseScale  = 0
        Lighting.EnvironmentSpecularScale = 0
        Lighting.Ambient        = Color3.fromRGB(a, a, a)
        Lighting.OutdoorAmbient = Color3.fromRGB(a, a, a)
    end)
    if CONFIG.KillPostFX then
        for _, fx in ipairs(Lighting:GetChildren()) do
            if fx:IsA("PostEffect") then pcall(function() fx.Enabled = false end) end
        end
    end
    if CONFIG.LowQuality then
        pcall(function()
            local r = settings().Rendering
            r.QualityLevel        = Enum.QualityLevel.Level01
            r.MeshPartDetailLevel = Enum.MeshPartDetailLevel.Level01
        end)
    end
end

-- ==================== CULL ====================
local function cullOne(obj)
    if isOwnCharPart(obj) then return end
    if CONFIG.ProtectNpc then
        if protected[obj] or isProtectedAncestor(obj) then return end
        if isPartOfKeptModel(obj) then return end
    end

    if obj:IsA("BasePart") then
        if CONFIG.DestroyParts then
            local ok = pcall(function() obj:Destroy() end)
            if ok then stats.destroyed = stats.destroyed + 1 end
        elseif CONFIG.HideParts then
            pcall(function()
                obj.Transparency = 1
                obj.CastShadow   = false
                obj.CanQuery     = false
                obj.CanTouch     = false
            end)
            stats.hidden = stats.hidden + 1
        end
        return
    end

    if CONFIG.HideDecals and (obj:IsA("Decal") or obj:IsA("Texture")) then
        pcall(function() obj.Transparency = 1 end)
        return
    end

    if CONFIG.KillEffects and (obj:IsA("ParticleEmitter") or obj:IsA("Trail") or obj:IsA("Beam")
        or obj:IsA("Smoke") or obj:IsA("Fire") or obj:IsA("Sparkles")) then
        pcall(function() obj.Enabled = false end)
        return
    end

    if CONFIG.KillLights and (obj:IsA("PointLight") or obj:IsA("SpotLight") or obj:IsA("SurfaceLight")) then
        pcall(function() obj.Enabled = false end)
    end
end

local function rebuildProtected()
    protected = {}
    local kept = 0
    for _, obj in ipairs(Workspace:GetDescendants()) do
        if not isProtectedAncestor(obj) then
            local keep = false
            if obj:IsA("Model") then keep = isKeptModel(obj)
            elseif obj:IsA("BasePart") then keep = nameMatches(obj.Name, CONFIG.KeepNames) end
            if keep then
                protected[obj] = true
                kept = kept + 1
                for _, d in ipairs(obj:GetDescendants()) do protected[d] = true end
            end
        end
    end
    stats.kept = kept
end

local function fullCull()
    if CONFIG.ProtectNpc then rebuildProtected() end
    for _, obj in ipairs(Workspace:GetDescendants()) do cullOne(obj) end
    protectedDirty = false
end

-- ==================== STATS READING ====================
local function readSystemStats()
    local ram = nil
    if StatsService then
        pcall(function()
            local v = StatsService:GetTotalMemoryUsageMb()
            if type(v) == "number" and v > 0 then ram = v end
        end)
    end
    stats.ram = ram or 0
    stats.frameMs = stats.fps > 0 and (1000 / stats.fps) or 0

    local gpu, cpu = nil, nil
    if StatsService then
        pcall(function()
            local v = StatsService:GetAverageRenderTime()
            -- Roblox trả về giây → đổi sang ms
            if type(v) == "number" and v > 0 then
                gpu = v > 1 and v or (v * 1000)
            end
        end)
        pcall(function()
            local v = StatsService:GetAveragePhysicsTime()
            if type(v) == "number" and v > 0 then
                cpu = v > 1 and v or (v * 1000)
            end
        end)
    end
    if not gpu and stats.frameMs > 0 then gpu = stats.frameMs * 0.6 end
    if not cpu and stats.frameMs > 0 then cpu = stats.frameMs * 0.4 end
    stats.gpu = gpu or 0
    stats.cpu = cpu or 0
end

local function getLoadRating(fps)
    if fps >= 55 then return "Muot",      Color3.fromRGB(120, 240, 170) end
    if fps >= 30 then return "On",        Color3.fromRGB(255, 220, 100) end
    if fps >= 15 then return "Yeu",       Color3.fromRGB(255, 150, 80)  end
    return                  "Nguy hiem",  Color3.fromRGB(255, 80,  80)
end

-- ==================== UI HELPERS ====================
local function getViewportSize()
    local cam = Workspace.CurrentCamera
    if cam and cam.ViewportSize then return cam.ViewportSize end
    return Vector2.new(1920, 1080)
end

local function getGuiParent()
    return lp:FindFirstChild("PlayerGui") or game:GetService("CoreGui")
end

local function addCorner(parent, r)
    local c = Instance.new("UICorner"); c.CornerRadius = UDim.new(0, r or 10); c.Parent = parent
end

local function addStroke(parent, color, thick)
    local s = Instance.new("UIStroke")
    s.Color = color or Color3.fromRGB(60, 200, 130)
    s.Thickness = thick or 1.5
    s.Transparency = 0.3
    s.Parent = parent
    return s
end

local function makeDraggable(dragHandle, target, onClick)
    local dragging, dragStart, startPos, wasMoved = false, nil, nil, false
    dragHandle.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1
            or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true; wasMoved = false
            dragStart = input.Position; startPos = target.Position
            local changedConn
            changedConn = input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    dragging = false
                    if changedConn then changedConn:Disconnect() end
                    if not wasMoved and onClick then onClick() end
                end
            end)
        end
    end)
    dragHandle.InputChanged:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseMovement
            or input.UserInputType == Enum.UserInputType.Touch then
            if dragging and dragStart then
                local delta = input.Position - dragStart
                if delta.Magnitude > 5 then wasMoved = true end
                target.Position = UDim2.new(
                    startPos.X.Scale, startPos.X.Offset + delta.X,
                    startPos.Y.Scale, startPos.Y.Offset + delta.Y)
            end
        end
    end)
end

-- ==================== CHOOSER UI ====================
local function buildChooser(onChoose, onCancel)
    if chooserGui then chooserGui:Destroy() end
    local gui = Instance.new("ScreenGui")
    gui.Name = "SFLChooser"; gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true; gui.DisplayOrder = 10001

    local vp = getViewportSize()
    local w  = math.min(340, vp.X - 40)
    local natH = 380
    local scale = math.min(1, (vp.Y - 60) / natH)

    local bg = Instance.new("Frame")
    bg.AnchorPoint = Vector2.new(0.5, 0.5)
    bg.Position = UDim2.new(0.5, 0, 0.5, 0)
    bg.Size = UDim2.fromOffset(w, natH)
    bg.BackgroundColor3 = Color3.fromRGB(20, 22, 26)
    bg.BorderSizePixel = 0; bg.Parent = gui
    if scale < 1 then
        local us = Instance.new("UIScale"); us.Scale = scale; us.Parent = bg
    end
    addCorner(bg, 14); addStroke(bg)

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, -32, 0, 26); title.Position = UDim2.new(0, 16, 0, 12)
    title.BackgroundTransparency = 1; title.Font = Enum.Font.GothamBold
    title.TextSize = 15; title.TextColor3 = Color3.fromRGB(120, 240, 170)
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Text = "SUPER FIX LAG"; title.Parent = bg

    local sub = Instance.new("TextLabel")
    sub.Size = UDim2.new(1, -32, 0, 16); sub.Position = UDim2.new(0, 16, 0, 40)
    sub.BackgroundTransparency = 1; sub.Font = Enum.Font.Gotham
    sub.TextSize = 10; sub.TextColor3 = Color3.fromRGB(180, 190, 200)
    sub.TextXAlignment = Enum.TextXAlignment.Left
    sub.Text = "Chon muc do fix lag"; sub.Parent = bg

    local yPos = 64
    for _, lv in ipairs({50, 70, 100}) do
        local p = PRESETS[lv]
        local btn = Instance.new("TextButton")
        btn.Size = UDim2.new(1, -32, 0, 78)
        btn.Position = UDim2.new(0, 16, 0, yPos)
        btn.BackgroundColor3 = Color3.fromRGB(32, 36, 44)
        btn.BorderSizePixel = 0; btn.AutoButtonColor = false
        btn.Text = ""; btn.Parent = bg
        addCorner(btn, 10)

        local lbl = Instance.new("TextLabel")
        lbl.Size = UDim2.new(1, -20, 0, 22); lbl.Position = UDim2.new(0, 10, 0, 6)
        lbl.BackgroundTransparency = 1; lbl.Font = Enum.Font.GothamBold
        lbl.TextSize = 13; lbl.TextXAlignment = Enum.TextXAlignment.Left
        lbl.TextColor3 = Color3.fromRGB(120, 240, 170)
        lbl.Text = p.Label; lbl.Parent = btn

        local desc = Instance.new("TextLabel")
        desc.Size = UDim2.new(1, -20, 0, 42); desc.Position = UDim2.new(0, 10, 0, 30)
        desc.BackgroundTransparency = 1; desc.Font = Enum.Font.Gotham
        desc.TextSize = 10; desc.TextXAlignment = Enum.TextXAlignment.Left
        desc.TextYAlignment = Enum.TextYAlignment.Top
        desc.TextColor3 = Color3.fromRGB(200, 210, 220)
        desc.TextWrapped = true; desc.Text = p.Desc; desc.Parent = btn

        btn.MouseEnter:Connect(function() btn.BackgroundColor3 = Color3.fromRGB(42, 48, 58) end)
        btn.MouseLeave:Connect(function() btn.BackgroundColor3 = Color3.fromRGB(32, 36, 44) end)
        btn.MouseButton1Click:Connect(function()
            local chosen = lv
            pcall(function() gui:Destroy() end)
            chooserGui = nil
            onChoose(chosen)
        end)
        yPos = yPos + 84
    end

    local cancel = Instance.new("TextButton")
    cancel.Size = UDim2.new(1, -32, 0, 30); cancel.Position = UDim2.new(0, 16, 1, -42)
    cancel.BackgroundColor3 = Color3.fromRGB(60, 30, 30)
    cancel.BorderSizePixel = 0; cancel.AutoButtonColor = false
    cancel.Text = "Huy"; cancel.Font = Enum.Font.GothamBold
    cancel.TextSize = 12; cancel.TextColor3 = Color3.fromRGB(240, 180, 180)
    cancel.Parent = bg; addCorner(cancel, 8)
    cancel.MouseButton1Click:Connect(function()
        pcall(function() gui:Destroy() end)
        chooserGui = nil
        if onCancel then onCancel() end
    end)

    gui.Parent = getGuiParent(); chooserGui = gui
    print("[SFL] chooser shown")
end

-- ==================== DIALOG ====================
local function buildDialog(presetLabel, onClose, onBubble)
    if dialogGui then dialogGui:Destroy() end
    local gui = Instance.new("ScreenGui")
    gui.Name = "SFLDialog"; gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true; gui.DisplayOrder = 10001

    local vp = getViewportSize()
    local w = math.min(300, vp.X - 40)
    local h = 150
    local scale = math.min(1, (vp.Y - 60) / h)

    local bg = Instance.new("Frame")
    bg.AnchorPoint = Vector2.new(0.5, 0.5)
    bg.Position = UDim2.new(0.5, 0, 0.5, 0)
    bg.Size = UDim2.fromOffset(w, h)
    bg.BackgroundColor3 = Color3.fromRGB(20, 22, 26)
    bg.BorderSizePixel = 0; bg.Parent = gui
    if scale < 1 then
        local us = Instance.new("UIScale"); us.Scale = scale; us.Parent = bg
    end
    addCorner(bg, 12); addStroke(bg)

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, -24, 0, 22); title.Position = UDim2.new(0, 12, 0, 12)
    title.BackgroundTransparency = 1; title.Font = Enum.Font.GothamBold
    title.TextSize = 13; title.TextColor3 = Color3.fromRGB(120, 240, 170)
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Text = "Da ap dung " .. presetLabel
    title.Parent = bg

    local msg = Instance.new("TextLabel")
    msg.Size = UDim2.new(1, -24, 0, 34); msg.Position = UDim2.new(0, 12, 0, 38)
    msg.BackgroundTransparency = 1; msg.Font = Enum.Font.Gotham
    msg.TextSize = 11; msg.TextColor3 = Color3.fromRGB(200, 210, 220)
    msg.TextXAlignment = Enum.TextXAlignment.Left
    msg.TextYAlignment = Enum.TextYAlignment.Top
    msg.TextWrapped = true
    msg.Text = "Dong hoan toan hay thu nho bong bong?\nCo the mo lai bang dieu khien bat cu luc nao."
    msg.Parent = bg

    local bClose = Instance.new("TextButton")
    bClose.Size = UDim2.new(0.5, -18, 0, 38); bClose.Position = UDim2.new(0, 12, 1, -50)
    bClose.BackgroundColor3 = Color3.fromRGB(60, 30, 30)
    bClose.BorderSizePixel = 0; bClose.AutoButtonColor = false
    bClose.Text = "Dong hoan toan"; bClose.Font = Enum.Font.GothamBold
    bClose.TextSize = 11; bClose.TextColor3 = Color3.fromRGB(240, 180, 180)
    bClose.Parent = bg; addCorner(bClose, 8)

    local bBubble = Instance.new("TextButton")
    bBubble.Size = UDim2.new(0.5, -18, 0, 38); bBubble.Position = UDim2.new(0.5, 6, 1, -50)
    bBubble.BackgroundColor3 = Color3.fromRGB(30, 60, 45)
    bBubble.BorderSizePixel = 0; bBubble.AutoButtonColor = false
    bBubble.Text = "Thu nho bong bong"; bBubble.Font = Enum.Font.GothamBold
    bBubble.TextSize = 11; bBubble.TextColor3 = Color3.fromRGB(120, 240, 170)
    bBubble.Parent = bg; addCorner(bBubble, 8)

    bClose.MouseButton1Click:Connect(function()
        pcall(function() gui:Destroy() end)
        dialogGui = nil
        if onClose then onClose() end
    end)
    bBubble.MouseButton1Click:Connect(function()
        pcall(function() gui:Destroy() end)
        dialogGui = nil
        if onBubble then onBubble() end
    end)

    gui.Parent = getGuiParent(); dialogGui = gui
    print("[SFL] dialog shown")
end

-- ==================== BUBBLE ====================
local function buildBubble(onExpand, presetText)
    if bubbleGui then bubbleGui:Destroy() end
    local gui = Instance.new("ScreenGui")
    gui.Name = "SFLBubble"; gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true; gui.DisplayOrder = 9999

    local bubble = Instance.new("TextButton")
    bubble.Size = UDim2.fromOffset(54, 54)
    bubble.Position = UDim2.new(1, -74, 1, -74)
    bubble.BackgroundColor3 = Color3.fromRGB(20, 90, 60)
    bubble.BorderSizePixel = 0; bubble.AutoButtonColor = false
    bubble.Text = ""; bubble.Parent = gui
    addCorner(bubble, 27)
    addStroke(bubble, Color3.fromRGB(120, 240, 170), 1.5)

    local pct = Instance.new("TextLabel")
    pct.Size = UDim2.new(1, 0, 0.6, 0); pct.Position = UDim2.new(0, 0, 0.05, 0)
    pct.BackgroundTransparency = 1; pct.Font = Enum.Font.GothamBold
    pct.TextSize = 15; pct.TextColor3 = Color3.fromRGB(120, 240, 170)
    pct.Text = presetText or "FIX"; pct.Parent = bubble

    local sub = Instance.new("TextLabel")
    sub.Size = UDim2.new(1, 0, 0.35, 0); sub.Position = UDim2.new(0, 0, 0.6, 0)
    sub.BackgroundTransparency = 1; sub.Font = Enum.Font.Gotham
    sub.TextSize = 8; sub.TextColor3 = Color3.fromRGB(200, 210, 220)
    sub.Text = "FIX"; sub.Parent = bubble

    makeDraggable(bubble, bubble, onExpand)
    gui.Parent = getGuiParent(); bubbleGui = gui
end

-- ==================== PANEL ====================
local function buildPanel(onMinimize, onClose)
    if panelGui then panelGui:Destroy() end
    local gui = Instance.new("ScreenGui")
    gui.Name = "SFLPanel"; gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true; gui.DisplayOrder = 9999

    local bg = Instance.new("Frame")
    bg.Size = UDim2.fromOffset(232, 172)
    bg.Position = UDim2.new(1, -252, 1, -192)
    bg.BackgroundColor3 = Color3.fromRGB(16, 18, 22)
    bg.BorderSizePixel = 0; bg.Parent = gui
    addCorner(bg, 12); addStroke(bg, Color3.fromRGB(120, 240, 170), 1.2)

    local titleBar = Instance.new("Frame")
    titleBar.Size = UDim2.new(1, 0, 0, 24); titleBar.Position = UDim2.new(0, 0, 0, 0)
    titleBar.BackgroundTransparency = 1; titleBar.Parent = bg

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, -60, 1, 0); title.Position = UDim2.new(0, 10, 0, 0)
    title.BackgroundTransparency = 1; title.Font = Enum.Font.GothamBold
    title.TextSize = 11; title.TextColor3 = Color3.fromRGB(120, 240, 170)
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Text = "FIX LAG " .. (activePreset or ""); title.Parent = titleBar

    local btnMin = Instance.new("TextButton")
    btnMin.Size = UDim2.fromOffset(24, 24); btnMin.Position = UDim2.new(1, -50, 0, 0)
    btnMin.BackgroundColor3 = Color3.fromRGB(40, 60, 50)
    btnMin.BorderSizePixel = 0; btnMin.AutoButtonColor = false
    btnMin.Text = "-"; btnMin.Font = Enum.Font.GothamBold
    btnMin.TextSize = 14; btnMin.TextColor3 = Color3.fromRGB(200, 230, 210)
    btnMin.Parent = titleBar; addCorner(btnMin, 6)

    local btnClose = Instance.new("TextButton")
    btnClose.Size = UDim2.fromOffset(24, 24); btnClose.Position = UDim2.new(1, -26, 0, 0)
    btnClose.BackgroundColor3 = Color3.fromRGB(60, 30, 30)
    btnClose.BorderSizePixel = 0; btnClose.AutoButtonColor = false
    btnClose.Text = "x"; btnClose.Font = Enum.Font.GothamBold
    btnClose.TextSize = 14; btnClose.TextColor3 = Color3.fromRGB(240, 180, 180)
    btnClose.Parent = titleBar; addCorner(btnClose, 6)

    local statsLabel = Instance.new("TextLabel")
    statsLabel.Size = UDim2.new(1, -20, 0, 138)
    statsLabel.Position = UDim2.new(0, 10, 0, 28)
    statsLabel.BackgroundTransparency = 1
    statsLabel.Font = Enum.Font.Code
    statsLabel.TextSize = 11
    statsLabel.TextColor3 = Color3.fromRGB(220, 230, 235)
    statsLabel.TextXAlignment = Enum.TextXAlignment.Left
    statsLabel.TextYAlignment = Enum.TextYAlignment.Top
    statsLabel.RichText = true
    statsLabel.Text = "Dang tai..."
    statsLabel.Parent = bg

    makeDraggable(titleBar, bg)

    local conn
    conn = RunService.Heartbeat:Connect(function()
        if not statsLabel.Parent then
            if conn then pcall(function() conn:Disconnect() end) end
            return
        end
        local rating, ratingColor = getLoadRating(stats.fps)
        local cpuStr = stats.cpu > 0 and string.format("%.1f ms", stats.cpu) or "N/A"
        local gpuStr = stats.gpu > 0 and string.format("%.1f ms", stats.gpu) or "N/A"
        local ok, err = pcall(function()
            statsLabel.Text = string.format(
                "FPS  : <font color='#%s'>%d  %s</font>\nFrame: %.1f ms\nRAM  : %.0f MB\nCPU  : %s\nGPU  : %s\nAn   : %d  |  Giu: %d",
                colorToHex(ratingColor), math.floor(stats.fps + 0.5), rating,
                stats.frameMs, stats.ram, cpuStr, gpuStr, stats.hidden, stats.kept)
        end)
        if not ok then
            -- RichText có thể bị chặn → fallback plain
            statsLabel.RichText = false
            statsLabel.Text = string.format(
                "FPS: %d  %s\nFrame: %.1f ms\nRAM: %.0f MB\nCPU: %s\nGPU: %s\nAn: %d | Giu: %d",
                math.floor(stats.fps + 0.5), rating,
                stats.frameMs, stats.ram, cpuStr, gpuStr, stats.hidden, stats.kept)
        end
    end)

    btnMin.MouseButton1Click:Connect(function()
        pcall(function() gui:Destroy() end)
        panelGui = nil
        if onMinimize then onMinimize() end
    end)
    btnClose.MouseButton1Click:Connect(function()
        pcall(function() gui:Destroy() end)
        panelGui = nil
        if onClose then onClose() end
    end)

    gui.Parent = getGuiParent(); panelGui = gui
end

-- ==================== UI SWITCH ====================
local function showUI(mode)
    if bubbleGui then pcall(function() bubbleGui:Destroy() end); bubbleGui = nil end
    if panelGui then pcall(function() panelGui:Destroy() end); panelGui = nil end
    if mode == "bubble" then
        buildBubble(function() showUI("panel") end, activePreset or "FIX")
    elseif mode == "panel" then
        buildPanel(function() showUI("bubble") end, function() end)
    end
end

-- ==================== FIX RUNNER ====================
local function flushQueue()
    local n = #queued
    if n == 0 then return end
    for i = 1, n do
        local obj = queued[i]
        if obj and obj.Parent then cullOne(obj) end
    end
    queued = {}
end

local function applyPreset(level)
    local p = PRESETS[level]
    if not p then return end
    for k, v in pairs(p) do
        if k ~= "Label" and k ~= "Desc" then CONFIG[k] = v end
    end
    activePreset = tostring(level) .. "%"
end

local function startFixLag()
    if fixStarted then return end
    fixStarted = true

    pcall(nukeTerrain)
    pcall(tuneRender)
    pcall(fullCull)

    fixConnections[#fixConnections+1] = Workspace.DescendantAdded:Connect(function(obj)
        protectedDirty = true
        if CONFIG.ProtectNpc and isPartOfKeptModel(obj) then return end
        queued[#queued+1] = obj
        if #queued >= 300 then flushQueue() end
    end)

    fixConnections[#fixConnections+1] = lp.CharacterAdded:Connect(function()
        task.wait(0.5)
        protectedDirty = true
        if CONFIG.ProtectNpc then pcall(fullCull) end
    end)

    local frames, elapsed = 0, 0
    local accScan, accStats = 0, 0
    fixConnections[#fixConnections+1] = RunService.Heartbeat:Connect(function(dt)
        frames = frames + 1; elapsed = elapsed + dt
        accScan = accScan + dt; accStats = accStats + dt
        if elapsed >= 0.5 then
            stats.fps = frames / elapsed
            frames, elapsed = 0, 0
        end
        if accStats >= 0.5 then
            accStats = 0; pcall(readSystemStats)
        end
        if accScan >= CONFIG.ScanInterval then
            accScan = 0
            if CONFIG.ProtectNpc and protectedDirty then
                pcall(rebuildProtected); protectedDirty = false
            end
            flushQueue()
            if CONFIG.HideParts or CONFIG.DestroyParts then
                for _, obj in ipairs(Workspace:GetChildren()) do
                    if obj:IsA("BasePart") and not protected[obj] and obj.Transparency < 1 then
                        cullOne(obj)
                    end
                end
            end
        end
    end)

    flushQueue()
    print("[SFL] fix running")
end

-- ==================== MAIN FLOW ====================
local function onPresetChosen(level)
    applyPreset(level)
    local label = PRESETS[level] and PRESETS[level].Label or (tostring(level).."%")
    print("[SFL] preset chosen: " .. tostring(level))
    local ok, err = pcall(startFixLag)
    if not ok then
        warn("[SFL] startFixLag err: " .. tostring(err))
    end
    buildDialog(label,
        function() end,
        function() showUI("bubble") end
    )
end

-- ==================== ENTRY ====================
local ok, err = pcall(buildChooser, onPresetChosen, function() end)
if not ok then
    warn("[SFL] buildChooser err: " .. tostring(err))
end
