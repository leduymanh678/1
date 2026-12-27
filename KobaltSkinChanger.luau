--[[
    KOBALT SKIN CHANGER — standalone menu + local skin applier, universe 10769850944

    Skin Changer : tap the Weapon field or the Skin field to open the picker: the left
                   column lists every catalog weapon, the right column lists that weapon's
                   skins (plus Default). Tap a weapon to load its skins, tap a skin to apply
                   it and return. Applies to the local player's CombatGear item (SkinId
                   attribute, rebuilt by the game's TppGuns watcher through a marker BasePart)
                   and to the first-person viewmodel (Skin_<weapon> attribute + onEquip
                   refresh). Per-weapon pick is saved in config and follows the weapon on
                   respawn.
    Ground Loot  : overlays skinned WeaponRig builds on weapon models in workspace.Loot.
                   Overlay is built with WeaponRig.build, scaled 0.8, stripped of FX,
                   anchored, aligned to the loot pivot; original visible parts hidden.
                   Sync mode (default) mirrors the Skin Changer pick so ground loot and
                   the weapon in hand wear the same skin; weapons without a pick (or
                   Auto mode) take a Legendary/Mythic skin, with highest-rarity fallback
                   for melee/pistols. Chosen fallback and Auto are hashed per LootUid +
                   salt. Throwables are skipped. Skin assets are fetched through the
                   game's own AssetRequest stream and retried until isSkinReady.
    Menu         : RightShift toggles. Cursor unlock registers "KobaltSkinChangerMenu"
                   with CameraClientService.setCursorUnlocked. Tabs: Skin Changer /
                   Ground Loot / Config. Dark green theme, drag by title bar.
    Config       : KobaltSkinChanger_config.json in the executor workspace.
    Teardown     : restores item SkinId attributes and rebuilds original gear visuals,
                   restores Skin_<weapon> attributes, restores loot transparency, removes
                   overlays/templates/GUI, disconnects signals, unbinds render step.

    Client-side visuals only. No remotes, no server writes. Independent of KobaltHub.luau.
]]

-- ─────────────────────────────────────────────────────────────── previous run ──
do
    local env = getgenv()
    local prev = rawget(env, "__KobaltSkinChangerCleanup")
    if type(prev) == "function" then pcall(prev) end
    env.__KobaltSkinChangerCleanup = nil
    env.KobaltSkinChanger = nil
end

-- ───────────────────────────────────────────────── teleport resurrection ──
local SELF_FILE = "KobaltSkinChanger.luau"
local SELF_URL = "https://raw.githubusercontent.com/leduymanh678/1/refs/heads/main/KobaltSkinChanger.luau"
do
    local ok = pcall(function()
        if type(queue_on_teleport) ~= "function" then return end
        -- Prefer the local copy when it exists; otherwise re-queue the GitHub loader
        -- so a script started with loadstring(game:HttpGet(SELF_URL))() survives teleport.
        local src = nil
        if type(readfile) == "function" then
            local okR, data = pcall(readfile, SELF_FILE)
            if okR and type(data) == "string" and #data > 0 then src = data end
        end
        if not src then
            src = string.format('loadstring(game:HttpGet("%s", true))()', SELF_URL)
        end
        if type(clear_teleport_queue) == "function" then pcall(clear_teleport_queue) end
        queue_on_teleport(src)
    end)
    if not ok then end
end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")

local LP = Players.LocalPlayer
local Camera = workspace.CurrentCamera

local METERS_PER_STUD = 0.36
local CONFIG_FILE = "KobaltSkinChanger_config.json"
local TRIGGER_NAME = "__SkinChangerTrigger"
local OVERLAY_NAME = "KobaltSkinOverlay"
local TEMPLATE_NAME = "KobaltSkinTemplate"
local RENDER_NAME = "KobaltSkinChanger_Render"
local MENU_CURSOR_KEY = "KobaltSkinChangerMenu"
local FILL_COMMENT = "FILL"

local conns = {}
local function bind(signal, fn)
    local c = signal:Connect(fn)
    conns[#conns + 1] = c
    return c
end

-- ──────────────────────────────────────────────────────────────── config ──
local DEFAULTS = {
    enabled = true,
    lootEnabled = true,
    lootMode = "Sync",
    lootMaxDist = 80,
    lootMaxActive = 16,
    lootSalt = 1,
}

local cfg = { weaponSkins = {} }
local configStatus = "not saved yet"
local cfgDirty = false
local cfgDirtyAt = 0

local function applyConfig(data)
    local skins = {}
    if type(data) == "table" and type(data.weaponSkins) == "table" then
        for w, s in pairs(data.weaponSkins) do
            if type(w) == "string" and w ~= "" and type(s) == "string" and s ~= "" then
                skins[w] = s
            end
        end
    end
    local d = type(data) == "table" and tonumber(data.lootMaxDist) or nil
    local a = type(data) == "table" and tonumber(data.lootMaxActive) or nil
    local salt = type(data) == "table" and tonumber(data.lootSalt) or nil
    local mode = type(data) == "table" and data.lootMode or nil
    cfg.weaponSkins = skins
    cfg.enabled = not (type(data) == "table" and data.enabled == false)
    cfg.lootEnabled = not (type(data) == "table" and data.lootEnabled == false)
    -- "Sync" (default): ground loot for a weapon mirrors the Skin Changer pick in hand.
    -- "Auto": ignore the hand pick and hash a top-tier skin per loot model.
    -- Legacy configs ("Random" / "Chosen") load as Sync so ground and hand match.
    cfg.lootMode = (mode == "Auto") and "Auto" or "Sync"
    cfg.lootMaxDist = math.clamp(math.floor(((d or DEFAULTS.lootMaxDist) / 5) + 0.5) * 5, 10, 300)
    cfg.lootMaxActive = math.clamp(math.floor((a or DEFAULTS.lootMaxActive) + 0.5), 1, 48)
    cfg.lootSalt = math.max(0, math.floor((salt or DEFAULTS.lootSalt) + 0.5))
end

local function saveConfig()
    local ok, err = pcall(writefile, CONFIG_FILE, HttpService:JSONEncode(cfg))
    if ok then
        configStatus = "saved " .. os.date("%H:%M:%S")
        cfgDirty = false
    else
        configStatus = "save failed: " .. tostring(err)
    end
    return ok, err
end

local function loadConfig()
    local ok, raw = pcall(readfile, CONFIG_FILE)
    if not ok or type(raw) ~= "string" then return false end
    local ok2, data = pcall(HttpService.JSONDecode, HttpService, raw)
    if not ok2 or type(data) ~= "table" then return false end
    applyConfig(data)
    return true
end

applyConfig(nil)
local loadedAtStart = loadConfig()
configStatus = loadedAtStart and "loaded" or "defaults (no config yet)"

local function markCfgDirty()
    cfgDirty = true
    cfgDirtyAt = os.clock()
end

-- ────────────────────────────────────────────── game modules (lazy) ──
local rel = nil
pcall(function()
    rel = game:GetService("ReplicatedStorage"):FindFirstChild("RELOCATED_MODULES")
end)

local WeaponRig, ViewmodelSvc, CosmeticConfig, AssetLookup, CameraSvc
local modulesReady = false

local function reqModule(name)
    if not rel then return nil end
    local m = rel:FindFirstChild(name, true)
    if not m then return nil end
    local ok, r = pcall(require, m)
    if ok and type(r) == "table" then return r end
    return nil
end

local function ensureModules()
    if not rel then
        pcall(function()
            rel = game:GetService("ReplicatedStorage"):FindFirstChild("RELOCATED_MODULES")
        end)
    end
    if not rel then return false end
    local wasReady = modulesReady
    local changed = false
    if not WeaponRig then WeaponRig = reqModule("WeaponRig"); changed = changed or WeaponRig ~= nil end
    if not ViewmodelSvc then ViewmodelSvc = reqModule("ViewmodelClientService"); changed = changed or ViewmodelSvc ~= nil end
    if not CosmeticConfig then CosmeticConfig = reqModule("CosmeticConfig"); changed = changed or CosmeticConfig ~= nil end
    if not AssetLookup then AssetLookup = reqModule("AssetLookup"); changed = changed or AssetLookup ~= nil end
    if not CameraSvc then CameraSvc = reqModule("CameraClientService"); changed = changed or CameraSvc ~= nil end
    modulesReady = WeaponRig ~= nil and ViewmodelSvc ~= nil and CosmeticConfig ~= nil and AssetLookup ~= nil
    return modulesReady, changed or (modulesReady ~= wasReady)
end

local hasNativeCursor = false
local function refreshCursorCapability()
    hasNativeCursor = CameraSvc ~= nil and type(CameraSvc.setCursorUnlocked) == "function"
end
ensureModules()
refreshCursorCapability()

-- ────────────────────────────────────────────────────── color + catalog ──
local function parseHex(s)
    if type(s) ~= "string" then return nil end
    local r, g, b = s:match("^#(%x%x)(%x%x)(%x%x)$")
    if not r then return nil end
    return Color3.fromRGB(tonumber(r, 16), tonumber(g, 16), tonumber(b, 16))
end

local function rgbToHex(r, g, b)
    return string.format("#%02X%02X%02X",
        math.clamp(math.floor(r + 0.5), 0, 255),
        math.clamp(math.floor(g + 0.5), 0, 255),
        math.clamp(math.floor(b + 0.5), 0, 255))
end

local function colorToHex(c)
    if typeof(c) == "Color3" then
        return rgbToHex(c.R * 255, c.G * 255, c.B * 255)
    elseif type(c) == "table" then
        local r = tonumber(c.R or c.r or c[1])
        local g = tonumber(c.G or c.g or c[2])
        local b = tonumber(c.B or c.b or c[3])
        if r and g and b then
            local scale = (r > 1 or g > 1 or b > 1) and 1 or 255
            return rgbToHex(r * scale, g * scale, b * scale)
        end
    end
    return "#ECF1EE"
end

local catalogWeapons = {}
local skinsByWeapon = {}
local skinLookup = {}
local topSkinsByWeapon = {} -- [weaponId] = Legendary/Mythic skins, or the highest tier the weapon has
local topTierLabel = {}      -- [weaponId] = "14 Legendary" / "2 Epic (no Legendary/Mythic — top fallback)"
local RARITY_RANK = { Mythic = 5, Legendary = 4, Epic = 3, Rare = 2, Uncommon = 1, Common = 0 }
local catalogTotalSkins = 0
local catalogReady = false

local function buildCatalog()
    if not CosmeticConfig then return false end
    local ok, raw = pcall(function() return CosmeticConfig.SkinsByWeapon end)
    if not ok or type(raw) ~= "table" then return false end
    local wlist, byW, lookup, topByW, topLabels = {}, {}, {}, {}, {}
    local total = 0
    for weaponId, arr in pairs(raw) do
        if type(weaponId) == "string" and type(arr) == "table" then
            local list, map = {}, {}
            for _, rec in ipairs(arr) do
                if type(rec) == "table" then
                    local id = rec.Id or rec.id
                    if type(id) == "string" and rec.Enabled ~= false then
                        local rarity = type(rec.Rarity) == "string" and rec.Rarity or "Common"
                        local col = nil
                        pcall(function() col = CosmeticConfig.RarityColor[rarity] end)
                        local entry = {
                            id = id,
                            name = type(rec.Name) == "string" and rec.Name or id,
                            rarity = rarity,
                            rarityHex = colorToHex(col),
                            order = tonumber(rec.Order) or 9999,
                        }
                        list[#list + 1] = entry
                        map[id] = entry
                    end
                end
            end
            table.sort(list, function(a, b)
                if a.order ~= b.order then return a.order < b.order end
                return a.id < b.id
            end)
            if #list > 0 then
                byW[weaponId] = list
                lookup[weaponId] = map
                wlist[#wlist + 1] = weaponId
                total += #list

                -- Auto-pick tier: Legendary/Mythic only; if a weapon has neither
                -- (melee, pistols) take its highest available rarity instead.
                local top = {}
                for _, e in ipairs(list) do
                    if e.rarity == "Legendary" or e.rarity == "Mythic" then
                        top[#top + 1] = e
                    end
                end
                if #top == 0 then
                    local bestRank = -1
                    for _, e in ipairs(list) do
                        local rank = RARITY_RANK[e.rarity] or 0
                        if rank > bestRank then bestRank = rank end
                    end
                    for _, e in ipairs(list) do
                        if (RARITY_RANK[e.rarity] or 0) == bestRank then top[#top + 1] = e end
                    end
                end
                topByW[weaponId] = top
                local counts, order = {}, {}
                for _, e in ipairs(top) do
                    if not counts[e.rarity] then order[#order + 1] = e.rarity end
                    counts[e.rarity] = (counts[e.rarity] or 0) + 1
                end
                table.sort(order, function(a, b) return (RARITY_RANK[a] or 0) > (RARITY_RANK[b] or 0) end)
                local bits = {}
                for _, r in ipairs(order) do bits[#bits + 1] = counts[r] .. " " .. r end
                local label = table.concat(bits, " + ")
                if (RARITY_RANK[order[1]] or 0) < RARITY_RANK.Legendary then
                    label = label .. " (no Legendary/Mythic — top fallback)"
                end
                topLabels[weaponId] = label
            end
        end
    end
    table.sort(wlist)
    catalogWeapons = wlist
    skinsByWeapon = byW
    skinLookup = lookup
    topSkinsByWeapon = topByW
    topTierLabel = topLabels
    catalogTotalSkins = total
    catalogReady = true
    return true
end

local function getSkinEntry(weaponId, skinId)
    local map = skinLookup[weaponId]
    if not map or type(skinId) ~= "string" then return nil end
    return map[skinId]
end

local function isValidSkin(weaponId, skinId)
    return getSkinEntry(weaponId, skinId) ~= nil
end

local function chosenSkinFor(weaponId)
    local s = cfg.weaponSkins[weaponId]
    if type(s) == "string" and s ~= "" and isValidSkin(weaponId, s) then return s end
    return nil
end

local function catalogFingerprint()
    -- lightweight snapshot so the pump can detect a stale catalog after a game update
    return catalogReady and (#catalogWeapons .. ":" .. catalogTotalSkins) or "0:0"
end

buildCatalog()

-- ─────────────────────────────────────────────────── asset requests ──
-- Skins stream in through the game's cosmetic asset pipeline (CosmeticsNetwork.
-- RequestRemote = "AssetRequest": FireServer(kind, names), 48 names per call).
-- AssetLookup.whenLoaded() runs its callback the moment the lookup flags a skin
-- as loaded, which can happen before the model is actually cloned, so readiness
-- is polled through WeaponRig.isSkinReady and requests are retried every few
-- seconds until the skin is really usable. Nothing is ever blacklisted.
local assetReq = {}       -- [skinId] = { weaponId, firstAt, nextAskAt, asks, readyAt, lastNeededAt }
local assetAskQueue = {}  -- [skinId] = true; names waiting for the next AssetRequest batch
local assetBatchAt = 0
local assetRemote = nil
local assetRemoteSearchedAt = -1
local statusMsg = "idle"
local vmNudgeAt = 0
local nudgeCount = 0
local ASSET_RETRY_AFTER = 5
local ASSET_BATCH_CAP = 96
local ASSET_CHUNK = 48 -- CosmeticsNetwork.MaxNamesPerMessage

local function findAssetRemote(now)
    if assetRemote and assetRemote.Parent then return assetRemote end
    assetRemote = nil
    if now - assetRemoteSearchedAt < 5 then return nil end
    assetRemoteSearchedAt = now
    local rs = game:GetService("ReplicatedStorage")
    for _, d in ipairs(rs:GetDescendants()) do
        if d.Name == "AssetRequest" and d:IsA("RemoteEvent") then
            assetRemote = d
            break
        end
    end
    return assetRemote
end

local function flushAssetAsks(now)
    local pending = 0
    for _ in pairs(assetAskQueue) do pending += 1 end
    if pending == 0 or now < assetBatchAt then return end
    local remote = findAssetRemote(now)
    if not remote then return end
    local names = {}
    for skin in pairs(assetAskQueue) do
        names[#names + 1] = skin
        if #names >= ASSET_BATCH_CAP then break end
    end
    table.sort(names)
    assetBatchAt = now + 0.5
    for i = 1, #names, ASSET_CHUNK do
        local chunk = table.move(names, i, math.min(i + ASSET_CHUNK - 1, #names), 1, {})
        local ok = pcall(function() remote:FireServer("WeaponSkins", chunk) end)
        if not ok then
            assetRemote = nil
            return
        end
    end
    for _, skin in ipairs(names) do assetAskQueue[skin] = nil end
end

local function resetAssetState()
    local now = os.clock()
    table.clear(assetAskQueue)
    assetBatchAt = 0
    for _, st in pairs(assetReq) do
        st.firstAt = now
        st.nextAskAt = 0
        st.asks = 0
        st.readyAt = nil
    end
end

-- Returns true once WeaponRig can build the skin. While not ready the skin is
-- queued for the asset stream at most once per ASSET_RETRY_AFTER seconds.
local function ensureSkinAsset(weaponId, skinId, now)
    if not WeaponRig or type(skinId) ~= "string" or skinId == "" then return false end
    local ok, ready = pcall(WeaponRig.isSkinReady, weaponId, skinId)
    if ok and ready == true then
        local st = assetReq[skinId]
        if st then
            st.readyAt = st.readyAt or now
            st.asks = 0
            st.nextAskAt = 0
            st.lastNeededAt = now
        end
        assetAskQueue[skinId] = nil
        return true
    end
    local st = assetReq[skinId]
    if not st then
        st = { weaponId = weaponId, firstAt = now, nextAskAt = 0, asks = 0 }
        assetReq[skinId] = st
    end
    st.weaponId = weaponId
    st.lastNeededAt = now
    if now >= (st.nextAskAt or 0) then
        st.asks = math.min((st.asks or 0) + 1, 9999)
        st.nextAskAt = now + ASSET_RETRY_AFTER
        assetAskQueue[skinId] = true
        statusMsg = string.format("requested %s (#%d)", skinId, st.asks)
    end
    return false
end

local function pendingAssetCount()
    local n, now = 0, os.clock()
    for _, st in pairs(assetReq) do
        if not st.readyAt and st.lastNeededAt and now - st.lastNeededAt < 10 then n += 1 end
    end
    return n
end

local function scheduleVmNudge(now)
    vmNudgeAt = now + 0.1
end

local function nudgeViewmodel(now)
    if vmNudgeAt <= 0 or now < vmNudgeAt then return end
    vmNudgeAt = 0
    if not ViewmodelSvc or type(ViewmodelSvc.onEquip) ~= "function" then return end
    pcall(ViewmodelSvc.onEquip, nil, nil, nil)
    nudgeCount += 1
end

-- ─────────────────────────────────────────── skin applier: LP + CombatGear ──
local gearInfo = {} -- [item] = { weapon, origHad, origVal, applied, trigger, phase, nextAt, target }
local lpInfo = {}   -- [weaponId] = { had, val }

local function findTrigger(item)
    local ok, kids = pcall(function() return item:GetChildren() end)
    if not ok then return nil end
    for _, c in ipairs(kids) do
        if c.Name == TRIGGER_NAME and c:IsA("BasePart") then return c end
    end
    return nil
end

local function newTrigger()
    local trig = Instance.new("Part")
    trig.Name = TRIGGER_NAME
    trig.Anchored = true
    trig.CanCollide = false
    trig.CanQuery = false
    trig.CanTouch = false
    trig.Massless = true
    trig.CastShadow = false
    trig.Transparency = 1
    trig.Size = Vector3.new(0.05, 0.05, 0.05)
    return trig
end

local function getGear()
    local char = LP.Character
    if not char then return nil end
    local g = char:FindFirstChild("CombatGear")
    if not g then
        local ok, r = pcall(function() return char:FindFirstChild("CombatGear", true) end)
        if ok then g = r end
    end
    return g
end

local function weaponIdOf(item)
    local w = nil
    pcall(function() w = item:GetAttribute("WeaponId") end)
    if type(w) == "string" and w ~= "" then return w end
    local n = item.Name
    if type(n) ~= "string" then return nil end
    if skinsByWeapon[n] then return n end
    local base = n:match("^([^:]+)")
    if base and skinsByWeapon[base] then return base end
    return n
end

-- Restore one CombatGear item to the attribute value it had before this script touched it.
-- With rebuild=true the TppGuns watcher is forced to rebuild the original visual by
-- unparenting the item, destroying the marker and parenting it back (verified live).
local function restoreGearItem(item, st, rebuild)
    local orig = nil
    if st.origHad then orig = st.origVal end
    pcall(function() item:SetAttribute("SkinId", orig) end)
    local trig = st.trigger
    if trig == nil or trig.Parent ~= item then trig = findTrigger(item) end
    if trig ~= nil and trig.Parent == item then
        local parent = nil
        pcall(function() parent = item.Parent end)
        if rebuild and parent ~= nil then
            pcall(function() item.Parent = nil end)
            pcall(function() trig:Destroy() end)
            pcall(function() item.Parent = parent end)
        else
            pcall(function() trig:Destroy() end)
        end
    end
end

local function restoreAllGear(allowRebuild)
    local list = {}
    for item, st in pairs(gearInfo) do
        list[#list + 1] = { item, st }
    end
    table.clear(gearInfo)
    local gear = getGear()
    for _, e in ipairs(list) do
        local can = false
        if allowRebuild and gear then
            pcall(function() can = e[1].Parent == gear end)
        end
        restoreGearItem(e[1], e[2], can)
    end
end

local function processLP(ready, now)
    local vmChanged = false
    for weapon, skin in pairs(ready) do
        local attr = "Skin_" .. weapon
        local info = lpInfo[weapon]
        local cur = LP:GetAttribute(attr)
        if not info then
            info = { had = cur ~= nil, val = cur }
            lpInfo[weapon] = info
        end
        if cur ~= skin then
            pcall(function() LP:SetAttribute(attr, skin) end)
            vmChanged = true
        end
    end
    local removeList = {}
    for weapon, info in pairs(lpInfo) do
        if not ready[weapon] then
            local chosen = cfg.enabled and cfg.weaponSkins[weapon] or nil
            local validChosen = type(chosen) == "string" and isValidSkin(weapon, chosen)
            -- a valid pick that is still streaming stays pending; only a cleared pick restores
            if not validChosen then
                local attr = "Skin_" .. weapon
                local orig = nil
                if info.had then orig = info.val end
                if LP:GetAttribute(attr) ~= orig then
                    pcall(function() LP:SetAttribute(attr, orig) end)
                    vmChanged = true
                end
                removeList[#removeList + 1] = weapon
            end
        end
    end
    for _, weapon in ipairs(removeList) do
        lpInfo[weapon] = nil
    end
    if vmChanged then scheduleVmNudge(now) end
end

local function processGearItem(item, weaponId, ready, now)
    local chosen = ready[weaponId]
    if chosen then
        local state = gearInfo[item]
        if not state then
            local raw = nil
            pcall(function() raw = item:GetAttribute("SkinId") end)
            state = {
                weapon = weaponId,
                origHad = raw ~= nil,
                origVal = raw,
                applied = nil,
                trigger = nil,
                phase = "idle",
                nextAt = 0,
            }
            gearInfo[item] = state
        end
        state.target = chosen
        if state.phase == "readd" then
            if now >= state.nextAt then pcall(function() item:SetAttribute("SkinId", chosen) end)
                local old = findTrigger(item)
                if old then pcall(function() old:Destroy() end) end
                local trig = newTrigger()
                local ok = pcall(function() trig.Parent = item end)
                if ok and trig.Parent == item then
                    state.trigger = trig
                    state.applied = chosen
                    state.phase = "idle"
                    state.nextAt = now + 0.15
                    statusMsg = "applied " .. weaponId .. " -> " .. chosen
                    scheduleVmNudge(now)
                else
                    pcall(function() trig:Destroy() end)
                    state.trigger = nil
                    state.phase = "idle"
                    state.nextAt = now + 0.1
                end
            end
            return
        end
        if now < state.nextAt then return end
        local trig = state.trigger
        if trig and trig.Parent ~= item then
            trig = nil
            state.trigger = nil
        end
        local attrNow = nil
        pcall(function() attrNow = item:GetAttribute("SkinId") end)
        local need = state.applied ~= chosen or attrNow ~= chosen or trig == nil
        if not need then return end
        if trig ~= nil then
            pcall(function() trig:Destroy() end)
            state.trigger = nil
            pcall(function() item:SetAttribute("SkinId", chosen) end)
            state.applied = nil
            state.phase = "readd"
            state.nextAt = now + 0.08
        else
            pcall(function() item:SetAttribute("SkinId", chosen) end)
            local newT = newTrigger()
            local ok = pcall(function() newT.Parent = item end)
            if ok and newT.Parent == item then
                state.trigger = newT
                state.applied = chosen
                state.nextAt = now + 0.15
                statusMsg = "applied " .. weaponId .. " -> " .. chosen
                scheduleVmNudge(now)
            else
                pcall(function() newT:Destroy() end)
                state.nextAt = now + 0.1
            end
        end
    else
        local state = gearInfo[item]
        if state then
            local chosenCfg = cfg.enabled and cfg.weaponSkins[weaponId] or nil
            local validChosen = type(chosenCfg) == "string" and isValidSkin(weaponId, chosenCfg)
            -- a still-streaming replacement keeps whatever is currently shown; only a cleared pick restores
            if not validChosen then
                gearInfo[item] = nil
                restoreGearItem(item, state, true)
                statusMsg = "restored " .. weaponId
            end
        end
    end
end

local function processGear(ready, now)
    local gear = getGear()
    local present = {}
    if gear then
        local ok, kids = pcall(function() return gear:GetChildren() end)
        if ok then
            for _, item in ipairs(kids) do
                local weaponId = weaponIdOf(item)
                if weaponId and skinsByWeapon[weaponId] then
                    local hasHolster = false
                    pcall(function() hasHolster = item:FindFirstChild("HolsterRoot") ~= nil end)
                    local hasAttr = false
                    pcall(function() hasAttr = item:GetAttribute("WeaponId") ~= nil end)
                    if hasHolster or hasAttr then
                        present[item] = true
                        processGearItem(item, weaponId, ready, now)
                    end
                end
            end
        end
    end
    local stale = {}
    for item in pairs(gearInfo) do
        if not present[item] then stale[#stale + 1] = item end
    end
    for _, item in ipairs(stale) do
        local st = gearInfo[item]
        gearInfo[item] = nil
        local canRebuild = false
        pcall(function() canRebuild = gear ~= nil and item.Parent == gear end)
        restoreGearItem(item, st, canRebuild)
    end
end

local function processSkinChanger(now)
    local ready = {}
    if cfg.enabled then
        for weapon, skin in pairs(cfg.weaponSkins) do
            if type(weapon) == "string" and type(skin) == "string" and skin ~= "" and skinsByWeapon[weapon] then
                local isReady = ensureSkinAsset(weapon, skin, now)
                if isReady then ready[weapon] = skin end
            end
        end
    end
    processLP(ready, now)
    processGear(ready, now)
end

-- ─────────────────────────────────────────────── loot overlay manager ──
local activeLoot = {}      -- [loot model] = { weaponId, skin, overlay, hidden, createdAt }
local templates = {}       -- [weaponId .. "|" .. skinId] = { model, tick }
local failedTemplates = {} -- [key] = { at, err }
local lootTick = 0
local lootScanned = 0
local lootPoolCount = 0
local lastLootErr = nil
local lootDirty = true
local nextLootAt = 0
local TEMPLATE_CAP = 40

local STRIP_CLASSES = {
    Beam = true, Trail = true, ParticleEmitter = true, Fire = true, Smoke = true,
    Sparkles = true, Light = true, Attachment = true, Highlight = true,
    PointLight = true, SpotLight = true, SurfaceLight = true,
}

local function hashString(s)
    local h = 5381
    for i = 1, #s do
        h = (h * 33 + string.byte(s, i)) % 2147483647
    end
    return h
end

local function pickLootSkin(m, weaponId)
    -- Sync: the ground skin for a weapon is the same skin the hand wears.
    -- Only when the hand has no pick (or Skin Changer is off) does Auto choose one.
    if cfg.lootMode ~= "Auto" then
        local synced = cfg.enabled and chosenSkinFor(weaponId) or nil
        if synced then return synced end
    end
    -- Auto: Legendary/Mythic only; weapons with neither use their highest available tier.
    local list = topSkinsByWeapon[weaponId]
    if not list or #list == 0 then list = skinsByWeapon[weaponId] end
    if not list or #list == 0 then return nil end
    local uid = nil
    pcall(function() uid = m:GetAttribute("LootUid") end)
    if uid == nil then uid = m.Name end
    local h = hashString(tostring(weaponId) .. ":" .. tostring(uid) .. ":" .. tostring(cfg.lootSalt or 1))
    return list[(h % #list) + 1].id
end

local function destroyTemplate(key)
    local t = templates[key]
    if t then
        if t.model then pcall(function() t.model:Destroy() end) end
        templates[key] = nil
    end
end

local function evictTemplatesIfNeeded()
    local n = 0
    for _ in pairs(templates) do n += 1 end
    while n > TEMPLATE_CAP do
        local oldestKey, oldestTick = nil, math.huge
        for k, t in pairs(templates) do
            if t.tick < oldestTick then
                oldestKey, oldestTick = k, t.tick
            end
        end
        if not oldestKey then break end
        destroyTemplate(oldestKey)
        n -= 1
    end
end

local function getTemplate(weaponId, skin, now)
    local key = weaponId .. "|" .. skin
    local rec = templates[key]
    if rec and rec.model then
        rec.tick = lootTick
        return rec.model
    end
    local failed = failedTemplates[key]
    if failed and now - failed.at < 10 then return nil end
    if not WeaponRig or type(WeaponRig.build) ~= "function" then return nil end

    local ok, built = pcall(function()
        return WeaponRig.build(weaponId, nil, { castShadow = false, skin = skin })
    end)
    if not ok or not built or typeof(built) ~= "Instance" or not built:IsA("Model") then
        failedTemplates[key] = { at = now, err = tostring(built) }
        lastLootErr = "build failed " .. key .. ": " .. tostring(built)
        return nil
    end
    pcall(function() built.Parent = nil end)

    -- Scale before FX stripping so the bounding box matches the verified loot alignment.
    local scaleOk, scaleErr = pcall(function() built:ScaleTo(0.8) end)
    if not scaleOk then
        lastLootErr = "ScaleTo failed " .. key .. ": " .. tostring(scaleErr)
    end

    for _, d in ipairs(built:GetDescendants()) do
        if STRIP_CLASSES[d.ClassName] then
            pcall(function() d:Destroy() end)
        end
    end
    for _, d in ipairs(built:GetDescendants()) do
        if d:IsA("BasePart") then
            pcall(function()
                d.Anchored = true
                d.CanCollide = false
                d.CanQuery = false
                d.CanTouch = false
                d.Massless = true
                d.CastShadow = false
            end)
        end
    end
    built.Name = TEMPLATE_NAME
    pcall(function() built.Parent = nil end)

    templates[key] = { model = built, tick = lootTick }
    failedTemplates[key] = nil
    -- prune expired failure records
    local fkeys = {}
    for k in pairs(failedTemplates) do fkeys[#fkeys + 1] = k end
    if #fkeys > 64 then
        for _, k in ipairs(fkeys) do
            if now - failedTemplates[k].at > 30 then failedTemplates[k] = nil end
        end
    end
    evictTemplatesIfNeeded()
    return built
end

local function releaseLoot(m)
    local st = activeLoot[m]
    if not st then return end
    activeLoot[m] = nil
    for part, tr in pairs(st.hidden) do
        pcall(function()
            if part.Parent ~= nil then part.Transparency = tr end
        end)
    end
    if st.overlay then
        pcall(function() st.overlay:Destroy() end)
    end
end

local function clearLoot(destroyAll)
    local models = {}
    for m in pairs(activeLoot) do models[#models + 1] = m end
    for _, m in ipairs(models) do releaseLoot(m) end
    table.clear(activeLoot)
    if destroyAll then
        local keys = {}
        for k in pairs(templates) do keys[#keys + 1] = k end
        for _, k in ipairs(keys) do destroyTemplate(k) end
        table.clear(templates)
        table.clear(failedTemplates)
    end
end

local function isOverlayAlive(st, m)
    local ov = st.overlay
    if not ov then return false end
    local ok, parent = pcall(function() return ov.Parent end)
    return ok and parent == m
end

local function refreshLootOverlay(m, st)
    pcall(function() st.overlay:PivotTo(m:GetPivot()) end)
    for part in pairs(st.hidden) do
        pcall(function()
            if part.Parent ~= nil and part.Transparency < 1 then part.Transparency = 1 end
        end)
    end
end

local function createLootOverlay(m, c, now)
    local tmpl = getTemplate(c.weaponId, c.skin, now)
    if not tmpl then return nil end
    local ok, ov = pcall(function() return tmpl:Clone() end)
    if not ok or not ov then
        lastLootErr = "clone failed: " .. tostring(ov)
        return nil
    end
    ov.Name = OVERLAY_NAME
    pcall(function() ov.Parent = m end)
    local hidden = {}
    local okLoop, errLoop = pcall(function()
        for _, part in ipairs(m:GetDescendants()) do
            if part:IsA("BasePart") and not part:IsDescendantOf(ov) then
                local tr = part.Transparency
                if tr < 1 then
                    hidden[part] = tr
                    part.Transparency = 1
                end
            end
        end
        ov:PivotTo(m:GetPivot())
    end)
    if not okLoop then
        lastLootErr = "overlay apply failed: " .. tostring(errLoop)
        for part, tr in pairs(hidden) do
            pcall(function() part.Transparency = tr end)
        end
        pcall(function() ov:Destroy() end)
        return nil
    end
    return { weaponId = c.weaponId, skin = c.skin, overlay = ov, hidden = hidden, createdAt = now }
end

local function scanLoot(now)
    lootTick += 1
    if not (cfg.lootEnabled and WeaponRig and catalogReady) then
        if next(activeLoot) ~= nil then clearLoot(false) end
        lootScanned = 0
        return
    end
    local lootFolder = workspace:FindFirstChild("Loot")
    if not lootFolder then
        if next(activeLoot) ~= nil then clearLoot(false) end
        lootPoolCount = 0
        lootScanned = 0
        return
    end
    local cam = workspace.CurrentCamera
    if not cam then return end
    local camPos = cam.CFrame.Position
    local children = lootFolder:GetChildren()
    lootPoolCount = #children

    -- Ground guns are inconsistent: some carry WeaponId, some only ItemId, and fresh
    -- drops carry nothing but LootUid with the weapon id as the model name.
    local function resolveLootWeapon(m)
        local wid = nil
        pcall(function() wid = m:GetAttribute("WeaponId") end)
        if type(wid) == "string" and skinsByWeapon[wid] then return wid end
        local iid = nil
        pcall(function() iid = m:GetAttribute("ItemId") end)
        if type(iid) == "string" then
            if skinsByWeapon[iid] then return iid end
            local base = iid:match("^([^:%s]+)")
            if base and skinsByWeapon[base] then return base end
        end
        local n = m.Name
        if type(n) == "string" then
            if skinsByWeapon[n] then return n end
            local base = n:match("^([^:%s]+)")
            if base and skinsByWeapon[base] then return base end
        end
        return nil
    end

    local candidates = {}
    for _, m in ipairs(children) do
        local weaponId = nil
        if m:IsA("Model") then
            local okId, res = pcall(resolveLootWeapon, m)
            if okId then weaponId = res end
        end
        if type(weaponId) == "string" and skinsByWeapon[weaponId] then
            local pivot = nil
            local okp = pcall(function() pivot = m:GetPivot() end)
            if okp and pivot then
                local distM = (pivot.Position - camPos).Magnitude * METERS_PER_STUD
                if distM <= cfg.lootMaxDist then
                    local skin = pickLootSkin(m, weaponId)
                    if skin then
                        candidates[#candidates + 1] = { model = m, weaponId = weaponId, dist = distM, skin = skin }
                    end
                end
            end
        end
    end
    table.sort(candidates, function(a, b) return a.dist < b.dist end)
    lootScanned = #candidates

    local cap = math.clamp(math.floor(tonumber(cfg.lootMaxActive) or 16), 1, 48)
    local selected = {}
    local selectedCount = 0
    -- Streaming candidates are skipped this tick and fill in on a later scan once their
    -- AssetRequest lands, so never stop the sweep at the first unready skin.
    for i = 1, #candidates do
        local c = candidates[i]
        if ensureSkinAsset(c.weaponId, c.skin, now) then
            selected[c.model] = c
            selectedCount += 1
            if selectedCount >= cap then break end
        end
    end

    local toRelease = {}
    for m, st in pairs(activeLoot) do
        local c = selected[m]
        if not c or st.skin ~= c.skin or st.weaponId ~= c.weaponId
            or not isOverlayAlive(st, m) or m.Parent ~= lootFolder then
            toRelease[#toRelease + 1] = m
        end
    end
    for _, m in ipairs(toRelease) do releaseLoot(m) end

    for m, c in pairs(selected) do
        local st = activeLoot[m]
        if st then
            refreshLootOverlay(m, st)
        else
            local nst = createLootOverlay(m, c, now)
            if nst then activeLoot[m] = nst end
        end
    end
end

-- ────────────────────────────────────────────────────────── menu UI ──
local cleanup

local SMALL_COUNT = function(t)
    local n = 0
    for _ in pairs(t) do n += 1 end
    return n
end
local countKeys = SMALL_COUNT

local guiParent = nil
do
    local ok, res = pcall(gethui)
    if ok and res then guiParent = res end
    if not guiParent then
        local ok2, cg = pcall(function() return game:GetService("CoreGui") end)
        if ok2 and cg then guiParent = cg end
    end
    if not guiParent then guiParent = LP:WaitForChild("PlayerGui") end
end

local root = Instance.new("ScreenGui")
root.Name = "KobaltSkinChangerGui"
root.ResetOnSpawn = false
root.IgnoreGuiInset = true
root.DisplayOrder = 1002
root.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
root.Enabled = false
local parentOk = pcall(function() root.Parent = guiParent end)
if not parentOk then root.Parent = LP:WaitForChild("PlayerGui") end

local function mk(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props or {}) do o[k] = v end
    if parent then o.Parent = parent end
    return o
end

local function corner(o, r)
    local c = Instance.new("UICorner")
    c.CornerRadius = UDim.new(0, r)
    c.Parent = o
    return c
end

local function stroke(o, color, thick)
    local s = Instance.new("UIStroke")
    s.Color = color
    s.Thickness = thick or 1
    s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
    s.Parent = o
    return s
end

local UI_BG = Color3.fromRGB(12, 14, 13)
local UI_SIDEBAR = Color3.fromRGB(9, 11, 10)
local UI_ROW = Color3.fromRGB(20, 23, 22)
local UI_BTN = Color3.fromRGB(26, 31, 29)
local UI_TRACK = Color3.fromRGB(38, 45, 42)
local UI_ACCENT = Color3.fromRGB(0, 230, 118)
local UI_TEXT = Color3.fromRGB(236, 241, 238)
local UI_MUTED = Color3.fromRGB(112, 124, 118)
local UI_BORDER = Color3.fromRGB(28, 36, 33)
local UI_SELECTED = Color3.fromRGB(18, 51, 38)
local UI_DANGER = Color3.fromRGB(214, 92, 92)

local UI_FONT = Enum.Font.Gotham
local UI_FONT_MED = Enum.Font.GothamMedium
local UI_FONT_BOLD = Enum.Font.GothamBold

local PANEL_W, PANEL_H = 720, 528
local TITLE_H = 38
local SIDEBAR_W = 156
local PANEL_X, PANEL_Y = 168, 54
local CONTENT_W = PANEL_W - PANEL_X - 16 -- 536
local CONTENT_H = PANEL_H - PANEL_Y - 10 -- 464

-- Skin picker (two-pane list inside the content area)
local PICKER_COLS = 11          -- rows per page in each pane
local PICKER_LEFT_W = 200
local PICKER_RIGHT_X = 212
local PICKER_RIGHT_W = CONTENT_W - PICKER_RIGHT_X -- 324
local PICKER_ROW_H = 29
local PICKER_ROW_STEP = 31
local PICKER_ROWS_Y = 58
local PICKER_PAGER_Y = 404

local initVp = Camera and Camera.ViewportSize or Vector2.new(1280, 720)
if initVp.X < 100 or initVp.Y < 100 then initVp = Vector2.new(1280, 720) end
local panelPos = Vector2.new(
    math.clamp(math.floor((initVp.X - PANEL_W) / 2), 0, math.max(initVp.X - PANEL_W, 0)),
    math.clamp(math.floor((initVp.Y - PANEL_H) / 2), 0, math.max(initVp.Y - PANEL_H, 0))
)

local panel = mk("Frame", {
    Name = "Panel",
    Position = UDim2.fromOffset(panelPos.X, panelPos.Y),
    Size = UDim2.fromOffset(PANEL_W, PANEL_H),
    BackgroundColor3 = UI_BG,
    BorderSizePixel = 0,
}, root)
corner(panel, 10)
stroke(panel, UI_BORDER, 1)

mk("TextLabel", {
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(18, 0),
    Size = UDim2.fromOffset(340, TITLE_H),
    Font = UI_FONT_BOLD,
    TextSize = 19,
    TextXAlignment = Enum.TextXAlignment.Left,
    RichText = true,
    Text = string.format('<font color="%s">KOBALT</font> <font color="%s">SKIN CHANGER</font>', "#ECF1EE", "#00E676"),
}, panel)

mk("TextLabel", {
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(PANEL_W - 140, 10),
    Size = UDim2.fromOffset(86, 20),
    Font = UI_FONT,
    TextSize = 12,
    TextColor3 = UI_MUTED,
    TextXAlignment = Enum.TextXAlignment.Right,
    Text = "RightShift",
}, panel)

local closeBtn = mk("TextLabel", {
    BackgroundColor3 = UI_ROW,
    BorderSizePixel = 0,
    Position = UDim2.fromOffset(PANEL_W - 44, 8),
    Size = UDim2.fromOffset(28, 24),
    Font = UI_FONT_BOLD,
    TextSize = 16,
    TextColor3 = UI_MUTED,
    Text = "x",
}, panel)
corner(closeBtn, 6)

local sidebar = mk("Frame", {
    BackgroundColor3 = UI_SIDEBAR,
    BorderSizePixel = 0,
    Position = UDim2.fromOffset(0, TITLE_H),
    Size = UDim2.fromOffset(SIDEBAR_W, PANEL_H - TITLE_H),
}, panel)
corner(sidebar, 10)

local TABS = {
    { id = "Skin Changer", label = "Skin Changer" },
    { id = "Ground Loot", label = "Ground Loot" },
    { id = "Config", label = "Config" },
}
local activeTab = "Skin Changer"
local sidebarTabs = {}
local regions = {}
local sliderDrag = nil
local dragging = nil
local uiWeaponId = nil
local uiWeaponIdx = 1
local pickerOpen = false
local pickerFocus = "weapon"
local uiPickerPageW = 1
local uiPickerPageS = 1
local menuOpen = false
local infoLabel = nil
local lootStatusLabel = nil
local configStatusLabel = nil

for i, t in ipairs(TABS) do
    local y = 10 + (i - 1) * 40
    local frame = mk("Frame", {
        BackgroundColor3 = UI_SIDEBAR,
        BorderSizePixel = 0,
        Position = UDim2.fromOffset(10, y),
        Size = UDim2.fromOffset(SIDEBAR_W - 20, 34),
    }, sidebar)
    corner(frame, 6)
    local bar = mk("Frame", {
        BackgroundColor3 = UI_ACCENT,
        BorderSizePixel = 0,
        Position = UDim2.fromOffset(0, 8),
        Size = UDim2.fromOffset(3, 18),
        Visible = false,
    }, frame)
    corner(bar, 2)
    local lbl = mk("TextLabel", {
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(14, 0),
        Size = UDim2.new(1, -14, 1, 0),
        Font = UI_FONT_MED,
        TextSize = 14,
        TextColor3 = UI_MUTED,
        TextXAlignment = Enum.TextXAlignment.Left,
        Text = t.label,
    }, frame)
    sidebarTabs[#sidebarTabs + 1] = { id = t.id, frame = frame, label = lbl, bar = bar, y = y, h = 34 }
end

local content = mk("Frame", {
    BackgroundTransparency = 1,
    Position = UDim2.fromOffset(PANEL_X, PANEL_Y),
    Size = UDim2.fromOffset(CONTENT_W, CONTENT_H),
}, panel)

local cursorFrame = mk("Frame", {
    Name = "Cursor",
    BackgroundColor3 = Color3.fromRGB(255, 255, 255),
    BorderSizePixel = 0,
    Position = UDim2.fromOffset(-50, -50),
    Size = UDim2.fromOffset(10, 10),
    ZIndex = 100,
    Visible = false,
}, root)
corner(cursorFrame, 5)
stroke(cursorFrame, Color3.fromRGB(0, 0, 0), 1)

local function updateSidebar()
    for _, t in ipairs(sidebarTabs) do
        local on = t.id == activeTab
        t.frame.BackgroundColor3 = on and UI_ROW or UI_SIDEBAR
        t.label.TextColor3 = on and UI_TEXT or UI_MUTED
        t.bar.Visible = on
    end
end

local function addLabel(parent, x, y, w, h, text, color, size, font, align, wrapped)
    local lbl = mk("TextLabel", {
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(x, y),
        Size = UDim2.fromOffset(w, h),
        Font = font or UI_FONT,
        TextSize = size or 13,
        TextColor3 = color or UI_TEXT,
        Text = text or "",
        TextXAlignment = align or Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Center,
        TextWrapped = wrapped == true,
    }, parent)
    return lbl
end

local function addRegion(kind, x, y, w, h, data)
    local r = data or {}
    r.kind = kind
    r.x = x
    r.y = y
    r.w = w
    r.h = h
    if not r.id then r.id = kind end
    regions[#regions + 1] = r
    return r
end

local function makeRow(y, h)
    local row = mk("Frame", {
        BackgroundColor3 = UI_ROW,
        BorderSizePixel = 0,
        Position = UDim2.fromOffset(0, y),
        Size = UDim2.fromOffset(CONTENT_W, h or 36),
    }, content)
    corner(row, 6)
    return row
end

local function addToggle(y, key, title)
    local row = makeRow(y, 36)
    addLabel(row, 12, 0, CONTENT_W - 72, 36, title, UI_TEXT, 13, UI_FONT_MED)
    local on = cfg[key] == true
    local pill = mk("Frame", {
        BackgroundColor3 = on and UI_ACCENT or UI_TRACK,
        BorderSizePixel = 0,
        Position = UDim2.new(1, -50, 0.5, -10),
        Size = UDim2.fromOffset(38, 20),
    }, row)
    corner(pill, 10)
    local knob = mk("Frame", {
        BackgroundColor3 = on and UI_SIDEBAR or UI_TEXT,
        BorderSizePixel = 0,
        Position = UDim2.fromOffset(on and 21 or 3, 3),
        Size = UDim2.fromOffset(14, 14),
    }, pill)
    corner(knob, 7)
    addRegion("toggle", 0, y, CONTENT_W, 36, { id = "toggle:" .. key, key = key })
end

local function updateSliderVisual(reg, value)
    local pct = 0
    if reg.max > reg.min then
        pct = math.clamp((value - reg.min) / (reg.max - reg.min), 0, 1)
    end
    if reg.fill and reg.fill.Parent then
        reg.fill.Size = UDim2.fromOffset(math.max(1, math.floor(reg.trackW * pct + 0.5)), 6)
    end
    if reg.knob and reg.knob.Parent then
        reg.knob.Position = UDim2.fromOffset(math.floor(reg.trackX + reg.trackW * pct - 6 + 0.5), 12)
    end
    if reg.label and reg.label.Parent then
        reg.label.Text = reg.fmt(value)
    end
end

local function applySlider(reg, absX)
    local rel = absX - (panelPos.X + PANEL_X) - reg.trackX
    local pct = math.clamp(rel / reg.trackW, 0, 1)
    local raw = reg.min + (reg.max - reg.min) * pct
    local v = math.floor(raw / reg.step + 0.5) * reg.step
    v = math.clamp(v, reg.min, reg.max)
    v = math.floor(v + 0.5)
    if cfg[reg.key] ~= v then
        cfg[reg.key] = v
        markCfgDirty()
        lootDirty = true
        nextLootAt = 0
        if reg.onChange then reg.onChange(v) end
    end
    updateSliderVisual(reg, v)
end

local function addSlider(y, key, title, min, max, step, fmt)
    local row = makeRow(y, 36)
    addLabel(row, 12, 0, 140, 36, title, UI_TEXT, 13, UI_FONT_MED)
    local trackX, trackW = 160, 292
    local value = cfg[key] or min
    local pct = math.clamp((value - min) / (max - min), 0, 1)
    local track = mk("Frame", {
        BackgroundColor3 = UI_TRACK, BorderSizePixel = 0,
        Position = UDim2.fromOffset(trackX, 15), Size = UDim2.fromOffset(trackW, 6),
    }, row)
    corner(track, 3)
    local fill = mk("Frame", {
        BackgroundColor3 = UI_ACCENT, BorderSizePixel = 0,
        Position = UDim2.fromOffset(trackX, 15),
        Size = UDim2.fromOffset(math.max(1, math.floor(trackW * pct + 0.5)), 6),
    }, row)
    corner(fill, 3)
    local knob = mk("Frame", {
        BackgroundColor3 = UI_TEXT, BorderSizePixel = 0,
        Position = UDim2.fromOffset(math.floor(trackX + trackW * pct - 6 + 0.5), 12),
        Size = UDim2.fromOffset(12, 12),
    }, row)
    corner(knob, 6)
    local valLbl = addLabel(row, CONTENT_W - 66, 0, 56, 36, fmt(value), UI_ACCENT, 13, UI_FONT_MED, Enum.TextXAlignment.Right)
    local reg = addRegion("slider", 0, y, CONTENT_W, 36, {
        id = "slider:" .. key, key = key, min = min, max = max, step = step,
        trackX = trackX, trackW = trackW, fmt = fmt, label = valLbl, fill = fill, knob = knob,
    })
    updateSliderVisual(reg, value)
    return reg
end

local function makeButton(x, y, w, h, text, data, opts)
    opts = opts or {}
    local frame = mk("Frame", {
        BackgroundColor3 = opts.bg or UI_BTN,
        BorderSizePixel = 0,
        Position = UDim2.fromOffset(x, y),
        Size = UDim2.fromOffset(w, h),
    }, content)
    corner(frame, 6)
    stroke(frame, opts.border or UI_BORDER, 1)
    addLabel(frame, 0, 0, w, h, text, opts.color or UI_TEXT, opts.size or 13,
        opts.font or UI_FONT_MED, Enum.TextXAlignment.Center)
    local d = data or {}
    d.id = d.id or ("btn:" .. text)
    local r = addRegion(d.kind or "button", x, y, w, h, d)
    r.frame = frame
    return r
end

local function syncUiSelection()
    if #catalogWeapons == 0 then
        uiWeaponId = nil
        return
    end
    if not uiWeaponId or not skinsByWeapon[uiWeaponId] then
        uiWeaponIdx = 1
        -- open on the first weapon that already has a saved pick
        for i, w in ipairs(catalogWeapons) do
            local s = cfg.weaponSkins[w]
            if type(s) == "string" and isValidSkin(w, s) then
                uiWeaponIdx = i
                break
            end
        end
    elseif catalogWeapons[uiWeaponIdx] ~= uiWeaponId then
        for i, w in ipairs(catalogWeapons) do
            if w == uiWeaponId then uiWeaponIdx = i break end
        end
    end
    uiWeaponIdx = math.clamp(uiWeaponIdx or 1, 1, #catalogWeapons)
    uiWeaponId = catalogWeapons[uiWeaponIdx]
end

local function findEquippedWeapon()
    if ViewmodelSvc and type(ViewmodelSvc.subjectWeapon) == "function" then
        local ok, res = pcall(ViewmodelSvc.subjectWeapon)
        if ok then
            if type(res) == "string" and res ~= "" then return res end
            if type(res) == "table" and type(res.id) == "string" then return res.id end
        end
    end
    return nil
end

local function skinInfoText()
    local weapon = uiWeaponId or "—"
    local chosen = uiWeaponId and cfg.weaponSkins[uiWeaponId]
    local entry = chosen and getSkinEntry(uiWeaponId, chosen)
    local applied = 0
    for _, st in pairs(gearInfo) do
        if st.applied then applied += 1 end
    end
    local eq = findEquippedWeapon() or "—"
    local line1 = string.format("Weapon %s  •  pick: %s", weapon,
        entry and (entry.name .. " [" .. entry.rarity .. "]") or "Default")
    local line2 = string.format("Skin Changer %s  •  equipped: %s  •  gear skinned: %d  •  LP attrs: %d",
        cfg.enabled and "ON" or "OFF", eq, applied, countKeys(lpInfo))
    local line3 = string.format("Auto tier (Ground Loot): %s  •  assets pending: %d  •  status: %s",
        (uiWeaponId and topTierLabel[uiWeaponId]) or "—", pendingAssetCount(), statusMsg)
    return line1 .. "\n" .. line2 .. "\n" .. line3
end

local function lootModeLabel()
    if cfg.lootMode == "Auto" then return "Auto — Legendary/Mythic only" end
    if cfg.enabled then return "Sync with hand (Auto fallback)" end
    return "Sync paused (Skin Changer OFF) — Auto fallback"
end

local function lootInfoText()
    return string.format(
        "Overlays active: %d / %d  •  Templates cached: %d  •  Assets streaming: %d\nIn range: %d skinnable  •  Loot pool: %d models\nMode: %s  •  Salt: %d  •  Last error: %s",
        countKeys(activeLoot), math.floor(cfg.lootMaxActive), countKeys(templates), pendingAssetCount(),
        lootScanned, lootPoolCount, lootModeLabel(), cfg.lootSalt, lastLootErr or "none")
end

local function configInfoText()
    local gear = getGear()
    return string.format(
        "Status: %s\nModules: %s  •  Catalog: %d weapons / %d skins\nGear: %s  •  Loot overlays: %d",
        configStatus, modulesReady and "ready" or "loading", #catalogWeapons, catalogTotalSkins,
        gear and gear:GetFullName() or "none", countKeys(activeLoot))
end

-- ─────────────────────────────────────────────────── menu actions + tabs ──
local cleaned = false
local renderPage

local function setWeaponSkinInternal(weaponId, skinId, noRender)
    if type(weaponId) ~= "string" or not skinsByWeapon[weaponId] then return false end
    if skinId == nil or skinId == "" then
        if cfg.weaponSkins[weaponId] ~= nil then cfg.weaponSkins[weaponId] = nil end
    else
        if type(skinId) ~= "string" or not isValidSkin(weaponId, skinId) then return false end
        cfg.weaponSkins[weaponId] = skinId
    end
    markCfgDirty()
    lootDirty = true
    nextLootAt = 0
    if not noRender and menuOpen then renderPage() end
    return true
end

-- Right-hand pane of the picker: row 1 is Default, rows 2..n mirror skinsByWeapon.
local function skinPickerEntries(weaponId)
    local entries = { { id = nil, name = "Default", rarity = "", rarityHex = "#ECF1EE", order = -1 } }
    local list = weaponId and skinsByWeapon[weaponId] or nil
    if list then
        for _, e in ipairs(list) do entries[#entries + 1] = e end
    end
    return entries
end

local function skinEntryIndex(weaponId, skinId)
    if type(skinId) ~= "string" or skinId == "" then return 1 end
    local list = weaponId and skinsByWeapon[weaponId] or nil
    if not list then return 1 end
    for i, e in ipairs(list) do
        if e.id == skinId then return i + 1 end
    end
    return 1
end

local function focusPickerOnWeapon(weaponId)
    local idx = skinEntryIndex(weaponId, cfg.weaponSkins[weaponId])
    uiPickerPageS = math.max(1, math.ceil(idx / PICKER_COLS))
end

local function openPicker(pane)
    if #catalogWeapons == 0 then return false end
    syncUiSelection()
    pickerOpen = true
    pickerFocus = pane == "skin" and "skin" or "weapon"
    uiPickerPageW = math.max(1, math.ceil(uiWeaponIdx / PICKER_COLS))
    focusPickerOnWeapon(uiWeaponId)
    if menuOpen then renderPage() end
    return true
end

local function closePicker()
    if not pickerOpen then return end
    pickerOpen = false
    if menuOpen then renderPage() end
end

local function pickRandomSkin()
    if not uiWeaponId then return end
    local list = skinsByWeapon[uiWeaponId] or {}
    if #list == 0 then return end
    local cur = cfg.weaponSkins[uiWeaponId]
    local pick = list[math.random(1, #list)]
    for _ = 1, 10 do
        if pick.id ~= cur or #list == 1 then break end
        pick = list[math.random(1, #list)]
    end
    setWeaponSkinInternal(uiWeaponId, pick.id, true)
    if menuOpen then renderPage() end
end

local function clearWeaponSkin()
    if not uiWeaponId then return end
    setWeaponSkinInternal(uiWeaponId, nil, true)
    if menuOpen then renderPage() end
end

local function doReloadConfig()
    local ok = loadConfig()
    resetAssetState()
    if ok then
        configStatus = "reloaded " .. os.date("%H:%M:%S")
    else
        configStatus = "reload failed (missing/invalid)"
    end
    cfgDirty = false
    lootDirty = true
    nextLootAt = 0
    if not cfg.lootEnabled then pcall(clearLoot, false) end
    if menuOpen then renderPage() end
    return ok
end

local function doResetConfig()
    applyConfig(nil)
    resetAssetState()
    cfgDirty = false
    local ok = saveConfig()
    configStatus = "defaults restored" .. (ok and " & saved" or "")
    lootDirty = true
    nextLootAt = 0
    if not cfg.lootEnabled then pcall(clearLoot, false) end
    if menuOpen then renderPage() end
end

local function renderSkinTab()
    addToggle(0, "enabled", "Enable Skin Changer")
    local list = uiWeaponId and skinsByWeapon[uiWeaponId] or {}
    local cur = uiWeaponId and cfg.weaponSkins[uiWeaponId] or nil
    local entry = cur and getSkinEntry(uiWeaponId, cur) or nil

    -- Field 1: weapon. Tapping anywhere on the row opens the picker on the weapon list.
    local wf = mk("Frame", {
        BackgroundColor3 = UI_ROW, BorderSizePixel = 0,
        Position = UDim2.fromOffset(0, 40), Size = UDim2.fromOffset(CONTENT_W, 42),
    }, content)
    corner(wf, 6)
    stroke(wf, UI_BORDER, 1)
    addLabel(wf, 12, 0, 70, 42, "Weapon", UI_MUTED, 11, UI_FONT_MED)
    local wfVal = addLabel(wf, 86, 0, CONTENT_W - 86 - 62, 42,
        uiWeaponId and string.format("%s  •  %d skins", uiWeaponId, #list) or "catalog loading...",
        UI_TEXT, 14, UI_FONT_MED)
    wfVal.TextTruncate = Enum.TextTruncate.AtEnd
    addLabel(wf, CONTENT_W - 58, 0, 46, 42, "OPEN", UI_ACCENT, 11, UI_FONT_BOLD, Enum.TextXAlignment.Right)
    addRegion("openPicker", 0, 40, CONTENT_W, 42, { id = "openPicker:weapon", pane = "weapon" })

    -- Field 2: skin. Tapping opens the picker on the skin list.
    local skinColor = UI_MUTED
    if entry then skinColor = parseHex(entry.rarityHex) or UI_TEXT end
    local sf = mk("Frame", {
        BackgroundColor3 = UI_ROW, BorderSizePixel = 0,
        Position = UDim2.fromOffset(0, 88), Size = UDim2.fromOffset(CONTENT_W, 42),
    }, content)
    corner(sf, 6)
    stroke(sf, UI_BORDER, 1)
    addLabel(sf, 12, 0, 70, 42, "Skin", UI_MUTED, 11, UI_FONT_MED)
    local sdot = mk("Frame", {
        BackgroundColor3 = entry and skinColor or UI_TRACK, BorderSizePixel = 0,
        Position = UDim2.fromOffset(86, 17), Size = UDim2.fromOffset(8, 8),
    }, sf)
    corner(sdot, 4)
    local sfVal = addLabel(sf, 100, 0, CONTENT_W - 100 - 62, 42,
        entry and (entry.name .. "  [" .. entry.rarity .. "]") or "Default",
        entry and UI_TEXT or UI_MUTED, 14, UI_FONT_MED)
    sfVal.TextTruncate = Enum.TextTruncate.AtEnd
    addLabel(sf, CONTENT_W - 58, 0, 46, 42, "OPEN", UI_ACCENT, 11, UI_FONT_BOLD, Enum.TextXAlignment.Right)
    addRegion("openPicker", 0, 88, CONTENT_W, 42, { id = "openPicker:skin", pane = "skin" })

    makeButton(0, 140, 264, 34, "Random Skin", { id = "btn:random", kind = "randomSkin" }, { border = UI_ACCENT })
    makeButton(272, 140, 264, 34, "Default Skin", { id = "btn:default", kind = "defaultSkin" })

    -- Summary card
    local card = mk("Frame", {
        BackgroundColor3 = UI_ROW, BorderSizePixel = 0,
        Position = UDim2.fromOffset(0, 186), Size = UDim2.fromOffset(CONTENT_W, 156),
    }, content)
    corner(card, 8)
    stroke(card, UI_BORDER, 1)
    addLabel(card, 16, 10, 300, 18, "CURRENT PICK", UI_MUTED, 11, UI_FONT_BOLD)
    local bigDot = mk("Frame", {
        BackgroundColor3 = entry and skinColor or UI_TRACK, BorderSizePixel = 0,
        Position = UDim2.fromOffset(16, 46), Size = UDim2.fromOffset(12, 12),
    }, card)
    corner(bigDot, 6)
    local hero = addLabel(card, 38, 34, CONTENT_W - 38 - 16, 32,
        entry and entry.name or "Default",
        entry and UI_TEXT or UI_MUTED, 20, UI_FONT_BOLD)
    hero.TextTruncate = Enum.TextTruncate.AtEnd
    addLabel(card, 16, 72, CONTENT_W - 32, 18,
        entry and (entry.rarity .. "  •  " .. (uiWeaponId or "—")) or ("No skin selected  •  " .. (uiWeaponId or "—")),
        entry and skinColor or UI_MUTED, 12, UI_FONT_MED)
    addLabel(card, 16, 98, CONTENT_W - 32, 18,
        "Auto tier (Ground Loot): " .. ((uiWeaponId and topTierLabel[uiWeaponId]) or "—"),
        UI_MUTED, 12, UI_FONT)
    addLabel(card, 16, 124, CONTENT_W - 32, 18,
        string.format("Ground loot: %s  •  %d weapons / %d skins", lootModeLabel(), #catalogWeapons, catalogTotalSkins),
        UI_MUTED, 12, UI_FONT)

    infoLabel = addLabel(content, 0, 352, CONTENT_W, 106, skinInfoText(), UI_MUTED, 12, UI_FONT, Enum.TextXAlignment.Left, true)
    infoLabel.TextYAlignment = Enum.TextYAlignment.Top
end

local function renderPicker()
    addLabel(content, 0, 0, CONTENT_W - 120, 34,
        string.format("SELECT SKIN  •  %s", uiWeaponId or "—"), UI_TEXT, 14, UI_FONT_BOLD)
    makeButton(CONTENT_W - 96, 2, 96, 30, "Done", { id = "picker:close", kind = "pickerClose" })

    -- Left pane: weapons
    local wCount = #catalogWeapons
    local wPages = math.max(1, math.ceil(wCount / PICKER_COLS))
    uiPickerPageW = math.clamp(uiPickerPageW or 1, 1, wPages)
    addLabel(content, 2, 40, PICKER_LEFT_W - 4, 16, string.format("WEAPONS  •  %d", wCount),
        pickerFocus == "weapon" and UI_ACCENT or UI_MUTED, 11, UI_FONT_BOLD)
    for slot = 0, PICKER_COLS - 1 do
        local idx = (uiPickerPageW - 1) * PICKER_COLS + slot + 1
        local w = catalogWeapons[idx]
        if w then
            local y = PICKER_ROWS_Y + slot * PICKER_ROW_STEP
            local sel = w == uiWeaponId
            local row = mk("Frame", {
                BackgroundColor3 = sel and UI_SELECTED or UI_ROW, BorderSizePixel = 0,
                Position = UDim2.fromOffset(0, y), Size = UDim2.fromOffset(PICKER_LEFT_W, PICKER_ROW_H),
            }, content)
            corner(row, 5)
            stroke(row, sel and UI_ACCENT or UI_BORDER, 1)
            local savedId = cfg.weaponSkins[w]
            local savedEntry = savedId and getSkinEntry(w, savedId) or nil
            local dc = savedEntry and (parseHex(savedEntry.rarityHex) or UI_TEXT) or UI_TRACK
            local dot = mk("Frame", {
                BackgroundColor3 = dc, BorderSizePixel = 0,
                Position = UDim2.fromOffset(10, 11), Size = UDim2.fromOffset(7, 7),
            }, row)
            corner(dot, 4)
            local nl = addLabel(row, 24, 0, 116, PICKER_ROW_H, w,
                (sel or savedEntry) and UI_TEXT or UI_MUTED, 12, UI_FONT_MED)
            nl.TextTruncate = Enum.TextTruncate.AtEnd
            addLabel(row, 140, 0, 52, PICKER_ROW_H, tostring(#(skinsByWeapon[w] or {})),
                UI_MUTED, 11, UI_FONT, Enum.TextXAlignment.Right)
            addRegion("pickWeapon", 0, y, PICKER_LEFT_W, PICKER_ROW_H, { id = "picker:weapon:" .. w, weaponId = w })
        end
    end
    makeButton(0, PICKER_PAGER_Y, 34, 28, "<", { id = "picker:wprev", kind = "pickerWPage", dir = -1 })
    addLabel(content, 36, PICKER_PAGER_Y, PICKER_LEFT_W - 72, 28, string.format("%d / %d", uiPickerPageW, wPages),
        UI_MUTED, 11, UI_FONT_MED, Enum.TextXAlignment.Center)
    makeButton(PICKER_LEFT_W - 34, PICKER_PAGER_Y, 34, 28, ">", { id = "picker:wnext", kind = "pickerWPage", dir = 1 })

    -- Right pane: skins for the selected weapon (Default first)
    local entries = skinPickerEntries(uiWeaponId)
    local sCount = #entries - 1
    local sPages = math.max(1, math.ceil(#entries / PICKER_COLS))
    uiPickerPageS = math.clamp(uiPickerPageS or 1, 1, sPages)
    addLabel(content, PICKER_RIGHT_X + 2, 40, PICKER_RIGHT_W - 4, 16,
        string.format("SKINS  •  %s  •  %d", uiWeaponId or "—", sCount),
        pickerFocus == "skin" and UI_ACCENT or UI_MUTED, 11, UI_FONT_BOLD)
    local cur = uiWeaponId and cfg.weaponSkins[uiWeaponId] or nil
    for slot = 0, PICKER_COLS - 1 do
        local idx = (uiPickerPageS - 1) * PICKER_COLS + slot + 1
        local e = entries[idx]
        if e then
            local y = PICKER_ROWS_Y + slot * PICKER_ROW_STEP
            local isDefault = e.id == nil
            local sel = (isDefault and cur == nil) or (not isDefault and cur == e.id)
            local row = mk("Frame", {
                BackgroundColor3 = sel and UI_SELECTED or UI_ROW, BorderSizePixel = 0,
                Position = UDim2.fromOffset(PICKER_RIGHT_X, y), Size = UDim2.fromOffset(PICKER_RIGHT_W, PICKER_ROW_H),
            }, content)
            corner(row, 5)
            stroke(row, sel and UI_ACCENT or UI_BORDER, 1)
            local rc = isDefault and UI_MUTED or (parseHex(e.rarityHex) or UI_TEXT)
            local dot = mk("Frame", {
                BackgroundColor3 = isDefault and UI_TRACK or rc, BorderSizePixel = 0,
                Position = UDim2.fromOffset(10, 11), Size = UDim2.fromOffset(7, 7),
            }, row)
            corner(dot, 4)
            local nl = addLabel(row, 24, 0, PICKER_RIGHT_W - 24 - 96, PICKER_ROW_H, e.name,
                isDefault and UI_MUTED or UI_TEXT, 12, UI_FONT_MED)
            nl.TextTruncate = Enum.TextTruncate.AtEnd
            addLabel(row, PICKER_RIGHT_W - 92, 0, 82, PICKER_ROW_H, isDefault and "No skin" or e.rarity,
                isDefault and UI_MUTED or rc, 10, UI_FONT, Enum.TextXAlignment.Right)
            if isDefault then
                addRegion("pickDefault", PICKER_RIGHT_X, y, PICKER_RIGHT_W, PICKER_ROW_H,
                    { id = "picker:default", weaponId = uiWeaponId })
            else
                addRegion("pickSkin", PICKER_RIGHT_X, y, PICKER_RIGHT_W, PICKER_ROW_H,
                    { id = "picker:skin:" .. e.id, weaponId = uiWeaponId, skinId = e.id })
            end
        end
    end
    makeButton(PICKER_RIGHT_X, PICKER_PAGER_Y, 34, 28, "<", { id = "picker:sprev", kind = "pickerSPage", dir = -1 })
    addLabel(content, PICKER_RIGHT_X + 36, PICKER_PAGER_Y, PICKER_RIGHT_W - 72, 28,
        string.format("%d / %d  •  %d skins", uiPickerPageS, sPages, sCount),
        UI_MUTED, 11, UI_FONT_MED, Enum.TextXAlignment.Center)
    makeButton(PICKER_RIGHT_X + PICKER_RIGHT_W - 34, PICKER_PAGER_Y, 34, 28, ">", { id = "picker:snext", kind = "pickerSPage", dir = 1 })

    local hint = addLabel(content, 0, 438, CONTENT_W, 22,
        "Tap a weapon on the left, then a skin on the right to apply and return.",
        UI_MUTED, 11, UI_FONT)
    hint.TextXAlignment = Enum.TextXAlignment.Center
end

local function renderLootTab()
    addToggle(0, "lootEnabled", "Skins on Ground Loot")
    local modeRow = makeRow(40, 36)
    addLabel(modeRow, 12, 0, 110, 36, "Skin Mode", UI_TEXT, 13, UI_FONT_MED)
    for i, m in ipairs({ { value = "Sync", label = "Sync Hand" }, { value = "Auto", label = "Auto Top" } }) do
        local mode = m.value
        local bx = 132 + (i - 1) * 200
        local on = cfg.lootMode == mode
        local f = mk("Frame", {
            BackgroundColor3 = on and UI_SELECTED or UI_TRACK,
            BorderSizePixel = 0,
            Position = UDim2.fromOffset(bx, 4),
            Size = UDim2.fromOffset(192, 28),
        }, modeRow)
        corner(f, 5)
        stroke(f, on and UI_ACCENT or UI_BORDER, 1)
        addLabel(f, 0, 0, 192, 28, m.label, on and UI_TEXT or UI_MUTED, 12, UI_FONT_MED, Enum.TextXAlignment.Center)
        addRegion("selectMode", bx, 40, 192, 36, { id = "mode:" .. mode, value = mode })
    end
    addSlider(80, "lootMaxDist", "Max Distance", 10, 300, 5, function(v) return tostring(v) .. " m" end)
    addSlider(120, "lootMaxActive", "Max Skinned Loot", 1, 48, 1, function(v) return tostring(v) end)
    makeButton(0, 160, 264, 34, "Reroll Loot", { id = "btn:reroll", kind = "reroll" }, { border = UI_ACCENT })
    makeButton(272, 160, 264, 34, "Rescan Now", { id = "btn:rescan", kind = "rescan" })
    lootStatusLabel = addLabel(content, 0, 204, CONTENT_W, 54, lootInfoText(), UI_MUTED, 12, UI_FONT, Enum.TextXAlignment.Left, true)
    lootStatusLabel.TextYAlignment = Enum.TextYAlignment.Top

    local box = mk("Frame", {
        BackgroundColor3 = UI_ROW, BorderSizePixel = 0,
        Position = UDim2.fromOffset(0, 264), Size = UDim2.fromOffset(CONTENT_W, 192),
    }, content)
    corner(box, 6)
    local notes = addLabel(box, 14, 10, CONTENT_W - 28, 172,
        "Sync Hand (default): every ground weapon wears the same skin as the Skin Changer pick for that weapon, so ground and hand match.\n"
        .. "Weapons with no Skin Changer pick fall back to Auto: Legendary/Mythic only; melee and pistols (no Legendary/Mythic) use their highest rarity.\n"
        .. "Auto Top ignores the hand pick and hashes a Legendary/Mythic skin per loot model using LootUid and Salt, so each model keeps its skin until you Reroll.\n"
        .. "Max Distance is metres (1 m = 0.36 studs). Max Skinned Loot caps active overlays, nearest first. Overlays hide the original loot parts locally and copy the game's skinned WeaponRig build scaled 0.8.\n"
        .. "Only catalog weapons are skinned. Throwables (Frag, Smoke, Stun, Molotov) are skipped.",
        UI_MUTED, 12, UI_FONT, Enum.TextXAlignment.Left, true)
    notes.TextYAlignment = Enum.TextYAlignment.Top
end

local function renderConfigTab()
    makeButton(0, 0, 264, 36, "Save Config", { id = "btn:save", kind = "saveConfig" }, { border = UI_ACCENT })
    makeButton(272, 0, 264, 36, "Reload Config", { id = "btn:reload", kind = "reloadConfig" })
    makeButton(0, 44, 264, 36, "Reset Defaults", { id = "btn:reset", kind = "resetConfig" })
    makeButton(272, 44, 264, 36, "Cleanup & Unload", { id = "btn:cleanup", kind = "cleanup" }, { color = UI_DANGER })
    addLabel(content, 0, 90, CONTENT_W, 22, "Config: " .. CONFIG_FILE .. " (executor workspace)", UI_MUTED, 12, UI_FONT)
    configStatusLabel = addLabel(content, 0, 116, CONTENT_W, 58, configInfoText(), UI_MUTED, 12, UI_FONT, Enum.TextXAlignment.Left, true)
    configStatusLabel.TextYAlignment = Enum.TextYAlignment.Top
    local box = mk("Frame", {
        BackgroundColor3 = UI_ROW, BorderSizePixel = 0,
        Position = UDim2.fromOffset(0, 180), Size = UDim2.fromOffset(CONTENT_W, 284),
    }, content)
    corner(box, 6)
    local notes = addLabel(box, 14, 10, CONTENT_W - 28, 264,
        "Controls\n"
        .. "RightShift toggles the menu. Cursor key: KobaltSkinChangerMenu. Drag the title bar to move; drag sliders to change values.\n\n"
        .. "Persistence\n"
        .. "Config auto-saves ~0.4 s after a change. KobaltSkinChanger_config.json lives in the executor workspace. Save / Reload / Reset control it.\n\n"
        .. "Cleanup & Unload\n"
        .. "Restores every touched SkinId and Skin_<weapon> attribute, removes trigger parts, rebuilds gear visuals, restores loot transparency, destroys overlays/templates and the menu.\n\n"
        .. "Independent of KobaltHub.luau (RightCtrl). API: getgenv().KobaltSkinChanger. Re-queues on teleport.",
        UI_MUTED, 12, UI_FONT, Enum.TextXAlignment.Left, true)
    notes.TextYAlignment = Enum.TextYAlignment.Top
end

renderPage = function()
    if cleaned then return end
    for _, ch in ipairs(content:GetChildren()) do
        ch:Destroy()
    end
    regions = {}
    infoLabel = nil
    lootStatusLabel = nil
    configStatusLabel = nil
    sliderDrag = nil
    dragging = nil
    syncUiSelection()
    if activeTab == "Skin Changer" then
        if pickerOpen then renderPicker() else renderSkinTab() end
    elseif activeTab == "Ground Loot" then
        renderLootTab()
    else
        renderConfigTab()
    end
    updateSidebar()
end

local function setTab(id)
    local ok = false
    for _, t in ipairs(TABS) do
        if t.id == id then ok = true break end
    end
    if not ok then return false end
    activeTab = id
    pickerOpen = false
    sliderDrag = nil
    dragging = nil
    if menuOpen then renderPage() else updateSidebar() end
    return true
end

local function cursorPos()
    return UIS:GetMouseLocation()
end

local function activateRegion(reg, cx)
    local kind = reg.kind
    if kind == "toggle" then
        cfg[reg.key] = not cfg[reg.key]
        markCfgDirty()
        if reg.key == "enabled" or reg.key == "lootEnabled" or reg.key == "lootMode" or reg.key == "lootMaxDist"
            or reg.key == "lootMaxActive" or reg.key == "lootSalt" then
            lootDirty = true
            nextLootAt = 0
            if reg.key == "lootEnabled" and cfg.lootEnabled == false then
                pcall(clearLoot, false)
            end
        end
        renderPage()
    elseif kind == "openPicker" then
        openPicker(reg.pane)
    elseif kind == "pickerClose" then
        closePicker()
    elseif kind == "pickWeapon" then
        local w = reg.weaponId
        for i, cw in ipairs(catalogWeapons) do
            if cw == w then
                uiWeaponIdx = i
                uiWeaponId = w
                break
            end
        end
        focusPickerOnWeapon(uiWeaponId)
        pickerOpen = true
        renderPage()
    elseif kind == "pickSkin" then
        setWeaponSkinInternal(reg.weaponId, reg.skinId, true)
        pickerOpen = false
        renderPage()
    elseif kind == "pickDefault" then
        setWeaponSkinInternal(reg.weaponId, nil, true)
        pickerOpen = false
        renderPage()
    elseif kind == "pickerWPage" then
        local pages = math.max(1, math.ceil(#catalogWeapons / PICKER_COLS))
        uiPickerPageW = math.clamp((uiPickerPageW or 1) + reg.dir, 1, pages)
        renderPage()
    elseif kind == "pickerSPage" then
        local entries = skinPickerEntries(uiWeaponId)
        local pages = math.max(1, math.ceil(#entries / PICKER_COLS))
        uiPickerPageS = math.clamp((uiPickerPageS or 1) + reg.dir, 1, pages)
        renderPage()
    elseif kind == "randomSkin" then
        pickRandomSkin()
    elseif kind == "defaultSkin" then
        clearWeaponSkin()
    elseif kind == "selectMode" then
        cfg.lootMode = reg.value
        markCfgDirty()
        lootDirty = true
        nextLootAt = 0
        renderPage()
    elseif kind == "slider" then
        sliderDrag = reg
        applySlider(reg, cx or cursorPos().X)
    elseif kind == "saveConfig" then
        saveConfig()
        if menuOpen then renderPage() end
    elseif kind == "reloadConfig" then
        doReloadConfig()
    elseif kind == "resetConfig" then
        doResetConfig()
    elseif kind == "cleanup" then
        if cleanup then cleanup() end
    elseif kind == "reroll" then
        cfg.lootSalt = (tonumber(cfg.lootSalt) or 0) + 1
        markCfgDirty()
        lootDirty = true
        nextLootAt = 0
        local ok, err = pcall(scanLoot, os.clock())
        if not ok then lastLootErr = tostring(err) end
        if menuOpen then renderPage() end
    elseif kind == "rescan" then
        lootDirty = true
        nextLootAt = 0
        local ok, err = pcall(scanLoot, os.clock())
        if not ok then lastLootErr = tostring(err) end
        if menuOpen then renderPage() end
    elseif kind == "button" and reg.fn then
        reg.fn()
    end
end

local function setGameCursor(open)
    if hasNativeCursor and CameraSvc then
        local ok = pcall(CameraSvc.setCursorUnlocked, MENU_CURSOR_KEY, open == true)
        if ok then return true end
    end
    return false
end

local function setMenu(open)
    if cleaned then return end
    refreshCursorCapability()
    menuOpen = open == true
    if not menuOpen then pickerOpen = false end
    root.Enabled = menuOpen
    local native = setGameCursor(menuOpen)
    if menuOpen then
        dragging = nil
        sliderDrag = nil
        renderPage()
        local cur = cursorPos()
        cursorFrame.Position = UDim2.fromOffset(cur.X - 5, cur.Y - 5)
        cursorFrame.Visible = true
        if not native then
            pcall(function()
                UIS.MouseBehavior = Enum.MouseBehavior.Default
                UIS.MouseIconEnabled = true
            end)
        end
    else
        dragging = nil
        sliderDrag = nil
        cursorFrame.Visible = false
        if not native then
            pcall(function()
                UIS.MouseBehavior = Enum.MouseBehavior.LockCenter
                UIS.MouseIconEnabled = false
            end)
        end
    end
end

local function handlePressAt(cx, cy)
    if cleaned then return end
    local px, py = cx - panelPos.X, cy - panelPos.Y
    if px < 0 or py < 0 or px > PANEL_W or py > PANEL_H then return end
    if px >= PANEL_W - 44 and px <= PANEL_W - 16 and py >= 8 and py <= 32 then
        setMenu(false)
        return
    end
    if py <= TITLE_H and px <= PANEL_W - 150 then
        dragging = { dx = cx - panelPos.X, dy = cy - panelPos.Y }
        return
    end
    if px <= SIDEBAR_W and py >= TITLE_H then
        local ry = py - TITLE_H
        for _, t in ipairs(sidebarTabs) do
            if ry >= t.y and ry <= t.y + t.h then
                setTab(t.id)
                return
            end
        end
        return
    end
    if px >= PANEL_X and py >= PANEL_Y then
        local rx, ry = px - PANEL_X, py - PANEL_Y
        if rx < 0 or ry < 0 or rx > CONTENT_W or ry > CONTENT_H then return end
        for _, reg in ipairs(regions) do
            if rx >= reg.x and rx <= reg.x + reg.w and ry >= reg.y and ry <= reg.y + reg.h then
                activateRegion(reg, cx)
                return
            end
        end
    end
end

local lastToggleAt = 0
bind(UIS.InputBegan, function(input)
    local ut = input.UserInputType
    if ut == Enum.UserInputType.Keyboard and input.KeyCode == Enum.KeyCode.RightShift then
        local now = os.clock()
        if now - lastToggleAt < 0.12 then return end
        lastToggleAt = now
        setMenu(not menuOpen)
        return
    end
    if menuOpen and ut == Enum.UserInputType.MouseButton1 then
        local cur = cursorPos()
        handlePressAt(cur.X, cur.Y)
    end
end)

local CAMERA_PRIORITY = Enum.RenderPriority.Camera.Value + 1
local function onRender()
    if cleaned then return end
    if menuOpen then
        if not hasNativeCursor then
            if UIS.MouseBehavior ~= Enum.MouseBehavior.Default then
                UIS.MouseBehavior = Enum.MouseBehavior.Default
            end
            if not UIS.MouseIconEnabled then
                UIS.MouseIconEnabled = true
            end
        end
        local cur = cursorPos()
        cursorFrame.Position = UDim2.fromOffset(cur.X - 5, cur.Y - 5)
        cursorFrame.Visible = true
        if UIS:IsMouseButtonPressed(Enum.UserInputType.MouseButton1) then
            if dragging then
                local cam = workspace.CurrentCamera
                local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
                if vp.X < 100 or vp.Y < 100 then vp = Vector2.new(1280, 720) end
                local px = math.clamp(cur.X - dragging.dx, -PANEL_W + 140, math.max(vp.X - 140, 0))
                local py = math.clamp(cur.Y - dragging.dy, 0, math.max(vp.Y - 44, 0))
                panelPos = Vector2.new(px, py)
                panel.Position = UDim2.fromOffset(px, py)
            elseif sliderDrag then
                applySlider(sliderDrag, cur.X)
            end
        else
            dragging = nil
            sliderDrag = nil
        end
    elseif cursorFrame.Visible then
        cursorFrame.Visible = false
    end
end
RunService:BindToRenderStep(RENDER_NAME, CAMERA_PRIORITY, onRender)
setGameCursor(false)

-- ───────────────────────────────────────────────────── pump + teardown ──
local lastPumpErr = nil
local lastModuleAttempt = 0

local function updateLiveLabels()
    if not menuOpen then return end
    if activeTab == "Skin Changer" and infoLabel and infoLabel.Parent then
        infoLabel.Text = skinInfoText()
    elseif activeTab == "Ground Loot" and lootStatusLabel and lootStatusLabel.Parent then
        lootStatusLabel.Text = lootInfoText()
    elseif activeTab == "Config" and configStatusLabel and configStatusLabel.Parent then
        configStatusLabel.Text = configInfoText()
    end
end

local function pumpOnce()
    local now = os.clock()
    if (not modulesReady or not catalogReady) and now - lastModuleAttempt >= 0.5 then
        lastModuleAttempt = now
        local okM, ready, changed = pcall(ensureModules)
        if okM then
            refreshCursorCapability()
            if ready and not catalogReady then
                local built = buildCatalog()
                if built and menuOpen then renderPage() end
            elseif changed and menuOpen then
                renderPage()
            end
        end
    end
    if catalogReady then
        local okA, errA = pcall(flushAssetAsks, now)
        if not okA then statusMsg = "asset queue error: " .. tostring(errA) end
        local okS, errS = pcall(processSkinChanger, now)
        if not okS then lastPumpErr = "skin: " .. tostring(errS) end
        nudgeViewmodel(now)
        if cfg.lootEnabled then
            if lootDirty or now >= nextLootAt then
                lootDirty = false
                nextLootAt = now + 0.35
                local okL, errL = pcall(scanLoot, now)
                if not okL then
                    lastLootErr = tostring(errL)
                    lastPumpErr = "loot: " .. tostring(errL)
                end
            end
        else
            if next(activeLoot) ~= nil then pcall(clearLoot, false) end
            lootScanned = 0
            lootDirty = false
            nextLootAt = now + 0.35
        end
    end
    if cfgDirty and now - cfgDirtyAt >= 0.4 then
        saveConfig()
    end
    updateLiveLabels()
end

local api
cleanup = function()
    if cleaned then return end
    cleaned = true
    pcall(RunService.UnbindFromRenderStep, RunService, RENDER_NAME)
    for _, c in ipairs(conns) do
        pcall(function() c:Disconnect() end)
    end
    table.clear(conns)
    pcall(clearLoot, true)

    local gear = getGear()
    local list = {}
    for item, st in pairs(gearInfo) do list[#list + 1] = { item = item, st = st } end
    table.clear(gearInfo)
    for _, e in ipairs(list) do
        local canRebuild = false
        if gear then pcall(function() canRebuild = e.item.Parent == gear end) end
        pcall(restoreGearItem, e.item, e.st, canRebuild)
    end

    local vmTouched = false
    local lpKeys = {}
    for weapon in pairs(lpInfo) do lpKeys[#lpKeys + 1] = weapon end
    for _, weapon in ipairs(lpKeys) do
        local info = lpInfo[weapon]
        lpInfo[weapon] = nil
        if info then
            local orig = nil
            if info.had then orig = info.val end
            pcall(function() LP:SetAttribute("Skin_" .. weapon, orig) end)
            vmTouched = true
        end
    end
    if vmTouched and ViewmodelSvc and type(ViewmodelSvc.onEquip) == "function" then
        pcall(ViewmodelSvc.onEquip, nil, nil, nil)
    end

    pcall(function() root:Destroy() end)
    local wasOpen = menuOpen
    menuOpen = false
    if hasNativeCursor and CameraSvc then
        pcall(CameraSvc.setCursorUnlocked, MENU_CURSOR_KEY, false)
    end
    if wasOpen then
        pcall(function() UIS.MouseBehavior = Enum.MouseBehavior.Default end)
        pcall(function() UIS.MouseIconEnabled = true end)
    end
    local env = getgenv()
    if rawget(env, "KobaltSkinChanger") == api then env.KobaltSkinChanger = nil end
    if rawget(env, "__KobaltSkinChangerCleanup") == cleanup then env.__KobaltSkinChangerCleanup = nil end
end

local function simplifiedRegions()
    local out = {}
    local baseX, baseY = panelPos.X + PANEL_X, panelPos.Y + PANEL_Y
    for _, r in ipairs(regions) do
        local e = {
            id = r.id, kind = r.kind, key = r.key,
            x = baseX + r.x, y = baseY + r.y, w = r.w, h = r.h,
        }
        if r.kind == "slider" then
            e.trackX = baseX + r.trackX
            e.trackW = r.trackW
            e.min, e.max, e.step = r.min, r.max, r.step
        end
        out[#out + 1] = e
    end
    return out
end

local function copyTable(t)
    local out = {}
    for k, v in pairs(t) do out[k] = v end
    return out
end

local function gearListSnapshot()
    local out = {}
    for item, st in pairs(gearInfo) do
        local attr = nil
        pcall(function() attr = item:GetAttribute("SkinId") end)
        out[#out + 1] = {
            item = tostring(item.Name),
            weapon = st.weapon,
            attr = attr,
            orig = st.origHad and st.origVal or nil,
            applied = st.applied,
            target = st.target,
            phase = st.phase,
            trigger = st.trigger ~= nil and st.trigger.Parent == item,
        }
    end
    return out
end

local function lpAttrSnapshot()
    local out = {}
    for weapon, info in pairs(lpInfo) do
        out[weapon] = {
            current = LP:GetAttribute("Skin_" .. weapon),
            orig = info.had and info.val or nil,
            had = info.had,
        }
    end
    return out
end

local function lootListSnapshot()
    local out = {}
    for m, st in pairs(activeLoot) do
        local hidden = 0
        for _ in pairs(st.hidden) do hidden += 1 end
        out[#out + 1] = {
            loot = tostring(m.Name),
            weaponId = st.weaponId,
            skin = st.skin,
            overlay = st.overlay and st.overlay.Name or nil,
            hidden = hidden,
            overlayParts = st.overlay and #st.overlay:GetDescendants() or 0,
        }
    end
    table.sort(out, function(a, b) return a.loot < b.loot end)
    return out
end

local function setSliderValue(key, value)
    local defs = {
        lootMaxDist = { 10, 300, 5 },
        lootMaxActive = { 1, 48, 1 },
    }
    local d = defs[key]
    local v = tonumber(value)
    if not d or not v then return false end
    v = math.clamp(math.floor(v / d[3] + 0.5) * d[3], d[1], d[2])
    if cfg[key] ~= v then
        cfg[key] = v
        markCfgDirty()
    end
    lootDirty = true
    nextLootAt = 0
    if menuOpen then renderPage() end
    return true
end

api = {
    version = "1.0",
    cfg = cfg,
    setMenu = function(open, tab)
        if tab then setTab(tab) end
        setMenu(open)
    end,
    toggleMenu = function() setMenu(not menuOpen) end,
    isMenuOpen = function() return menuOpen end,
    setTab = setTab,
    getActiveTab = function() return activeTab end,
    getPanelPos = function() return panelPos end,
    setPanelPos = function(x, y)
        panelPos = Vector2.new(tonumber(x) or panelPos.X, tonumber(y) or panelPos.Y)
        if panel and panel.Parent then panel.Position = UDim2.fromOffset(panelPos.X, panelPos.Y) end
    end,
    layout = function()
        return {
            panelW = PANEL_W, panelH = PANEL_H, panelX = PANEL_X, panelY = PANEL_Y,
            contentW = CONTENT_W, contentH = CONTENT_H,
            panelPos = panelPos, activeTab = activeTab, regions = simplifiedRegions(),
            sidebarTabs = sidebarTabs,
        }
    end,
    clickAt = function(x, y) handlePressAt(x, y) end,
    click = function(id)
        for _, r in ipairs(simplifiedRegions()) do
            if r.id == id then
                handlePressAt(r.x + r.w * 0.5, r.y + r.h * 0.5)
                return true
            end
        end
        return false
    end,
    clickSliderAt = function(id, pct)
        for _, r in ipairs(regions) do
            if r.id == id and r.kind == "slider" then
                local tx = panelPos.X + PANEL_X + r.trackX
                local ty = panelPos.Y + PANEL_Y + r.y + r.h * 0.5
                handlePressAt(tx + math.clamp(pct or 0, 0, 1) * r.trackW, ty)
                return true
            end
        end
        return false
    end,
    setSlider = setSliderValue,
    weapons = function()
        local out = {}
        for _, w in ipairs(catalogWeapons) do
            out[#out + 1] = {
                id = w,
                skins = #(skinsByWeapon[w] or {}),
                chosen = cfg.weaponSkins[w],
            }
        end
        return out
    end,
    skins = function(weaponId)
        local list = skinsByWeapon[weaponId]
        if not list then return {} end
        local out = {}
        for i, e in ipairs(list) do
            out[i] = { id = e.id, name = e.name, rarity = e.rarity, order = e.order }
        end
        return out
    end,
    selectWeapon = function(weaponId)
        for i, w in ipairs(catalogWeapons) do
            if w == weaponId then
                uiWeaponIdx = i
                uiWeaponId = w
                uiPickerPageW = math.max(1, math.ceil(i / PICKER_COLS))
                focusPickerOnWeapon(w)
                if menuOpen then renderPage() end
                return true
            end
        end
        return false
    end,
    isPickerOpen = function() return pickerOpen end,
    openPicker = function(pane) return openPicker(pane) end,
    closePicker = function() closePicker() end,
    pickerEntries = function()
        if not uiWeaponId then return {} end
        local out = {}
        for i, e in ipairs(skinPickerEntries(uiWeaponId)) do
            out[i] = { id = e.id, name = e.name, rarity = e.rarity }
        end
        return out
    end,
    topSkins = function(weaponId)
        local list = topSkinsByWeapon[weaponId]
        if not list then return {} end
        local out = {}
        for i, e in ipairs(list) do out[i] = { id = e.id, name = e.name, rarity = e.rarity } end
        return out
    end,
    topTierLabel = function(weaponId) return topTierLabel[weaponId] end,
    getWeaponSkin = function(weaponId) return cfg.weaponSkins[weaponId] end,
    setWeaponSkin = function(weaponId, skinId)
        local ok = setWeaponSkinInternal(weaponId, skinId, true)
        if ok and menuOpen then renderPage() end
        return ok
    end,
    saveConfig = function() return saveConfig() end,
    loadConfig = doReloadConfig,
    reloadConfig = doReloadConfig,
    resetConfig = doResetConfig,
    gearList = gearListSnapshot,
    lpAttrs = lpAttrSnapshot,
    lootList = lootListSnapshot,
    cleanup = cleanup,
    state = function()
        local gear = getGear()
        local gearName = nil
        if gear then pcall(function() gearName = gear:GetFullName() end) end
        local hasSubject = false
        local subject = nil
        if ViewmodelSvc and type(ViewmodelSvc.getSubject) == "function" then
            local ok, s = pcall(ViewmodelSvc.getSubject)
            if ok then
                hasSubject = s ~= nil
                if s ~= nil then pcall(function() subject = s:GetFullName() end) end
            end
        end
        local appliedGear, triggers = 0, 0
        for item, st in pairs(gearInfo) do
            if st.applied then appliedGear += 1 end
            local okT, hasT = pcall(function() return st.trigger ~= nil and st.trigger.Parent == item end)
            if okT and hasT then triggers += 1 end
        end
        local lpApplied = 0
        for _ in pairs(lpInfo) do lpApplied += 1 end
        return {
            cleaned = cleaned,
            menuOpen = menuOpen,
            activeTab = activeTab,
            panelPos = panelPos,
            mouseBehavior = tostring(UIS.MouseBehavior),
            mouseIcon = UIS.MouseIconEnabled,
            nativeCursor = hasNativeCursor,
            modules = {
                weaponRig = WeaponRig ~= nil, viewmodel = ViewmodelSvc ~= nil,
                cosmetics = CosmeticConfig ~= nil, assets = AssetLookup ~= nil,
                camera = CameraSvc ~= nil, ready = modulesReady,
            },
            catalogReady = catalogReady,
            catalogWeapons = #catalogWeapons,
            catalogSkins = catalogTotalSkins,
            uiWeaponId = uiWeaponId,
            pickerOpen = pickerOpen,
            pickerFocus = pickerFocus,
            pickerPageW = uiPickerPageW,
            pickerPageS = uiPickerPageS,
            enabled = cfg.enabled,
            weaponSkins = copyTable(cfg.weaponSkins),
            lootEnabled = cfg.lootEnabled,
            lootMode = cfg.lootMode,
            lootMaxDist = cfg.lootMaxDist,
            lootMaxActive = cfg.lootMaxActive,
            lootSalt = cfg.lootSalt,
            character = LP.Character and LP.Character.Name or nil,
            gear = gearName,
            equipped = findEquippedWeapon(),
            hasSubject = hasSubject,
            subject = subject,
            gearTracked = countKeys(gearInfo),
            gearApplied = appliedGear,
            gearTriggers = triggers,
            lpApplied = lpApplied,
            assetRequests = countKeys(assetReq),
            assetPending = pendingAssetCount(),
            assetQueue = countKeys(assetAskQueue),
            lootActive = countKeys(activeLoot),
            lootTemplates = countKeys(templates),
            lootScanned = lootScanned,
            lootPoolCount = lootPoolCount,
            lootDirty = lootDirty,
            vmNudges = nudgeCount,
            statusMsg = statusMsg,
            lastLootErr = lastLootErr,
            lastPumpErr = lastPumpErr,
            configStatus = configStatus,
            configDirty = cfgDirty,
            configFile = CONFIG_FILE,
        }
    end,
}

getgenv().__KobaltSkinChangerCleanup = cleanup
getgenv().KobaltSkinChanger = api

task.spawn(function()
    while not cleaned do
        local ok, err = pcall(pumpOnce)
        if not ok then lastPumpErr = tostring(err) end
        task.wait(0.18)
    end
end)

