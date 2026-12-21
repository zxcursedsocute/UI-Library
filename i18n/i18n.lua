--[[
    Mini6 I18N runtime
    ------------------------------------------------------------------
    One small module for all scripts. It does NOT contain translations:
    catalogs are fetched only for the currently selected language from
    <BaseUrl>/translations/<code>.json and cached in getgenv()/shared.

    Public API used by the patched main script:
        local I18N = loadstring(game:HttpGet("<...>/i18n/i18n.lua"))()
        local T = I18N.T
        I18N.Init(gui, windowConfig)          -- wraps Mini6 once
        I18N.ShouldShowPicker(windowConfig)   -- respects Trans = false
        I18N.ShowPicker(gui, windowConfig)    -- first-run language window
        I18N.InstallSettings(Settings, windows)

    Build-time tools (prepare_source.py / build_translations.py) generate:
        i18n/translations/en.json, es.json, fr.json, ...
--]]

local I18N = {}
I18N.Version = "1.0.0"

local HttpService = game:GetService("HttpService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local LocalizationService = game:GetService("LocalizationService")
local CoreGui = game:GetService("CoreGui")
local Players = game:GetService("Players")

local BASE_URL = "https://raw.githubusercontent.com/zxcursedsocute/UI-Library/refs/heads/main/i18n/"
local STATE_FILE = "zxcursedsocute/i18n_lang.txt"

local SHARED = (getgenv and getgenv()) or shared or _G
SHARED.CursedI18N_Catalogs = SHARED.CursedI18N_Catalogs or {}
SHARED.CursedI18N_State = SHARED.CursedI18N_State or nil

local LANGS = {
    { code = "en", name = "English",              flag = "🇬🇧", google = "en" },
    { code = "es", name = "Español",              flag = "🇪🇸", google = "es" },
    { code = "fr", name = "Français",             flag = "🇫🇷", google = "fr" },
    { code = "de", name = "Deutsch",              flag = "🇩🇪", google = "de" },
    { code = "pt", name = "Português (Brasil)",   flag = "🇧🇷", google = "pt-BR" },
    { code = "ru", name = "Русский",              flag = "🇷🇺", google = "ru" },
    { code = "zh", name = "简体中文",             flag = "🇨🇳", google = "zh-CN" },
    { code = "ja", name = "日本語",               flag = "🇯🇵", google = "ja" },
    { code = "ko", name = "한국어",               flag = "🇰🇷", google = "ko" },
    { code = "ar", name = "العربية",              flag = "🇸🇦", google = "ar", rtl = true },
    { code = "hi", name = "हिन्दी",                flag = "🇮🇳", google = "hi" },
    { code = "tr", name = "Türkçe",               flag = "🇹🇷", google = "tr" },
    { code = "id", name = "Bahasa Indonesia",     flag = "🇮🇩", google = "id" },
}

local LANGS_BY_CODE = {}
local function rebuildLangIndex()
    LANGS_BY_CODE = {}
    for _, lang in ipairs(LANGS) do LANGS_BY_CODE[lang.code] = lang end
end
rebuildLangIndex()

-- Theme backgrounds from Mini6. Used only by the first-run picker.
local THEME_BG = {
    Darkness                       = "rbxassetid://71126967316056",
    ["Forest 2021"]                = "rbxassetid://101614984726336",
    ["Two Time Femboy (by Mary)"]   = "rbxassetid://94836966125792",
    ["Jane Doe (by Entity)"]        = "rbxassetid://83231488479500",
    Halloween                       = "rbxassetid://127251215871026",
    ["New Year 2027"]               = "rbxassetid://110886761415355",
    Dark                            = "rbxassetid://124703424830654",
    Black                           = "rbxassetid://135546341015171",
    Cursed                          = "rbxassetid://139069464889319",
    White                           = "rbxassetid://85154344778026",
    ["Skitty (by Cozy)"]            = "rbxassetid://115751114629485",
}

local THEME_NAMES = {
    "Darkness", "Forest 2021", "Two Time Femboy (by Mary)",
    "Jane Doe (by Entity)", "Halloween", "New Year 2027", "Dark",
    "Black", "Cursed", "White", "Skitty (by Cozy)",
}

-- Values that must never be translated. Extend at runtime with I18N.Protect().
local PROTECTED_EXACT = {}
local function protect(v) if v ~= nil then PROTECTED_EXACT[v] = true end end
for _, v in ipairs(THEME_NAMES) do protect(v) end
for _, lang in ipairs(LANGS) do protect(lang.name) end
for _, v in ipairs({
    "Cursedsaken — Forsaken", "Cursedsaken", "Forsaken", "CursedSaken",
    "Lzzsnz", "UI", "HP", "STM", "HTTP", "HTTPS", "API", "ID",
    "URL", "MP3", "JSON", "Lua", "Roblox", "RGB", "ms", "m/s", "ms",
    "OK", "N/A", "version 1.7",
}) do protect(v) end

local state = SHARED.CursedI18N_State
if not state then
    state = {
        enabled = true,
        lang = "en",
        catalog = {},
        reverse = {},
        gui = nil,
        dropdowns = {},
        pickerOpen = false,
        initialized = false,
        onLanguageChanged = nil,
    }
    SHARED.CursedI18N_State = state
end

----------------------------------------------------------------------
-- HTTP / catalogs / persistence
----------------------------------------------------------------------
local function httpGet(url)
    if game.HttpGet then
        local ok, body = pcall(game.HttpGet, game, url)
        if ok and type(body) == "string" and body ~= "" then return body end
    end
    local req = (syn and syn.request) or (http and http.request) or http_request or request
    if req then
        local ok, res = pcall(req, { Url = url, Method = "GET" })
        if ok and type(res) == "table" then
            local body = res.Body or res.body
            if type(body) == "string" and body ~= "" then return body end
        end
    end
    local ok, body = pcall(function() return HttpService:GetAsync(url) end)
    if ok and type(body) == "string" and body ~= "" then return body end
    return nil
end

local function getCatalog(code)
    code = code or "en"
    local cache = SHARED.CursedI18N_Catalogs
    if cache[code] and next(cache[code]) ~= nil then return cache[code] end
    local result = {}
    local raw = httpGet(BASE_URL .. "translations/" .. code .. ".json")
    if raw then
        local ok, parsed = pcall(HttpService.JSONDecode, HttpService, raw)
        if ok and type(parsed) == "table" then result = parsed end
    end
    -- Do not cache an empty failure/404: a later language selection can retry
    -- after a transient network problem or after the catalog has been published.
    if next(result) ~= nil then cache[code] = result end
    return result
end

local function stateFolder()
    return STATE_FILE:match("^(.*)/[^/]+$")
end

local function loadSavedLang()
    if readfile and isfile then
        local ok, raw = pcall(function()
            if isfile(STATE_FILE) then return readfile(STATE_FILE) end
        end)
        if ok and type(raw) == "string" then
            local code = raw:gsub("%s+", "")
            if LANGS_BY_CODE[code] then return code end
        end
    end
    local code = SHARED.CursedI18N_Lang
    if type(code) == "string" and LANGS_BY_CODE[code] then return code end
    return nil
end

local function saveLang(code)
    SHARED.CursedI18N_Lang = code
    if not writefile then return end
    pcall(function()
        local folder = stateFolder()
        if folder and makefolder and isfolder and not isfolder(folder) then makefolder(folder) end
        writefile(STATE_FILE, code)
    end)
end

local function clearSavedLang()
    SHARED.CursedI18N_Lang = nil
    if delfile and isfile then
        pcall(function() if isfile(STATE_FILE) then delfile(STATE_FILE) end end)
    elseif writefile then
        pcall(writefile, STATE_FILE, "")
    end
end

----------------------------------------------------------------------
-- Translation + live refresh
----------------------------------------------------------------------
local function translateText(text, ...)
    if type(text) ~= "string" then return text end
    local out = text
    if state.enabled then
        out = state.catalog[text] or text
        if out == text then
            -- Mini7 adds layout padding (for example, three spaces before a button
            -- label). Translate the visible text while keeping that padding intact.
            local leading, core, trailing = text:match("^(%s*)(.-)(%s*)$")
            if core and core ~= "" and core ~= text then
                local translated = state.catalog[core]
                if translated then out = leading .. translated .. trailing end
            end
        end
    end
    if select("#", ...) > 0 then
        local ok, formatted = pcall(string.format, out, ...)
        return ok and formatted or out
    end
    return out
end
I18N.T = translateText

function I18N.TranslateFor(code, text, ...)
    if type(text) ~= "string" then return text end
    local out = (getCatalog(code)[text] or text)
    if select("#", ...) > 0 then
        local ok, formatted = pcall(string.format, out, ...)
        return ok and formatted or out
    end
    return out
end

local function rebuildReverse()
    state.reverse = {}
    -- Source keys are the keys of the selected locale catalog, so we can build
    -- both directions from that one file instead of downloading English too.
    for en, tr in pairs(state.catalog) do
        state.reverse[en] = en
        if type(tr) == "string" then state.reverse[tr] = en end
    end
end

local function getRoots()
    -- Never scan all of CoreGui/PlayerGui: other Roblox/game interfaces may contain
    -- matching English words. Only this script's own Mini7 ScreenGui is in scope.
    local roots = {}
    local win = state.window
    local root
    pcall(function() root = win and (win.UI or win.ScreenGui) end)
    if root then table.insert(roots, root) end
    return roots
end

local function traverseTextObjects(fn)
    for _, root in ipairs(getRoots()) do
        local ok, descendants = pcall(function() return root:GetDescendants() end)
        if ok and type(descendants) == "table" then
            for _, obj in ipairs(descendants) do
                local isText = false
                pcall(function() isText = obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox") end)
                if isText then
                    local noRefresh = false
                    pcall(function() noRefresh = obj:GetAttribute("__i18n_no_refresh") == true end)
                    if not noRefresh then pcall(fn, obj) end
                end
            end
        end
    end
end

local function applyRTL()
    -- Preserve authored layout. Roblox shapes Arabic glyphs automatically; changing
    -- alignment across CoreGui/PlayerGui makes the entire game UI jump to the right.
    -- If an older runtime already flipped alignment, restore each object's saved value.
    traverseTextObjects(function(obj)
        local attr
        pcall(function() attr = obj:GetAttribute("__i18n_align") end)
        if not attr then return end
        pcall(function()
            obj.TextXAlignment = Enum.TextXAlignment[attr] or Enum.TextXAlignment.Left
        end)
    end)
end

local function fitLocalizedText(obj)
    -- Preserve authored font sizes. Set the native truncation policy on localized
    -- text; Roblox applies it only when the text actually exceeds its own bounds.
    -- This prevents spill/overlap without shrinking short labels or buttons.
    pcall(function() obj.TextTruncate = Enum.TextTruncate.AtEnd end)
end

local function refreshAllText(oldReverse)
    oldReverse = oldReverse or state.reverse
    traverseTextObjects(function(obj)
        local old = obj.Text
        local leading, core, trailing = old:match("^(%s*)(.-)(%s*)$")
        local en
        pcall(function() en = obj:GetAttribute("__i18n_source") end)
        if type(en) ~= "string" or en == "" then
            en = oldReverse[old] or (state.catalog[old] and old)
            if not en and core and core ~= "" then
                en = oldReverse[core] or (state.catalog[core] and core)
            end
            if en then pcall(function() obj:SetAttribute("__i18n_source", en) end) end
        end
        if en then
            local newText = translateText(en)
            if leading and core ~= old then newText = leading .. newText .. trailing end
            if newText ~= old then obj.Text = newText end
            fitLocalizedText(obj)
        end
    end)
    for i = #state.dropdowns, 1, -1 do
        local wrapper = state.dropdowns[i]
        if wrapper and wrapper.obj and wrapper.Refresh then
            local ok = pcall(wrapper.Refresh, wrapper)
            if not ok then table.remove(state.dropdowns, i) end
        else
            table.remove(state.dropdowns, i)
        end
    end
    applyRTL()
end

-- Mini7 renders tab contents lazily. Translate new TextLabels/TextButtons on
-- DescendantAdded and on their Text property changes; no polling or rescanning.
local function translateNewTextObject(obj)
    pcall(function()
        if not (obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox")) then return end
        if obj:GetAttribute("__i18n_no_refresh") == true then return end
        local text = obj.Text
        if type(text) ~= "string" or text == "" then return end
        local key
        pcall(function() key = obj:GetAttribute("__i18n_source") end)
        local leading, core, trailing = text:match("^(%s*)(.-)(%s*)$")
        if type(key) ~= "string" or key == "" then
            key = state.reverse[text] or (state.catalog[text] and text)
            if not key and core and core ~= "" then key = state.reverse[core] or (state.catalog[core] and core) end
            if key then pcall(function() obj:SetAttribute("__i18n_source", key) end) end
        end
        if key then
            local translated = translateText(key)
            if leading and core ~= text then translated = leading .. translated .. trailing end
            if translated ~= text then obj.Text = translated end
            fitLocalizedText(obj)
        end
    end)
end

local function watchTextObject(obj)
    local ok, isText = pcall(function() return obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox") end)
    if not ok or not isText then return end
    state.textObjectConnections = state.textObjectConnections or setmetatable({}, { __mode = "k" })
    if state.textObjectConnections[obj] then return end
    local connected, connection = pcall(function()
        return obj:GetPropertyChangedSignal("Text"):Connect(function()
            task.defer(translateNewTextObject, obj)
        end)
    end)
    if connected and connection then state.textObjectConnections[obj] = connection end
    task.defer(translateNewTextObject, obj)
end

local function ensureLazyTextRefresh()
    state.textConnections = state.textConnections or {}
    for _, root in ipairs(getRoots()) do
        if not state.textConnections[root] then
            local ok, connection = pcall(function()
                return root.DescendantAdded:Connect(watchTextObject)
            end)
            if ok and connection then state.textConnections[root] = connection end
        end
    end
end

local function restoreForeignUI(ourRoot)
    local roots = {}
    if gethui then pcall(function() table.insert(roots, gethui()) end) end
    table.insert(roots, CoreGui)
    pcall(function()
        local lp = Players.LocalPlayer
        if lp then table.insert(roots, lp:FindFirstChildOfClass("PlayerGui")) end
    end)
    local seen = {}
    for _, root in ipairs(roots) do
        if root and not seen[root] then
            seen[root] = true
            local ok, descendants = pcall(function() return root:GetDescendants() end)
            if ok then
                for _, obj in ipairs(descendants) do
                    local isText = false
                    pcall(function() isText = obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox") end)
                    if isText then
                        local inside = false
                        pcall(function() inside = ourRoot and obj:IsDescendantOf(ourRoot) end)
                        if not inside then
                            local source, align
                            pcall(function() source = obj:GetAttribute("__i18n_source"); align = obj:GetAttribute("__i18n_align") end)
                            if type(source) == "string" and source ~= "" then
                                local text = obj.Text or ""
                                local leading, _, trailing = text:match("^(%s*)(.-)(%s*)$")
                                pcall(function() obj.Text = (leading or "") .. source .. (trailing or "") end)
                            end
                            if align then pcall(function() obj.TextXAlignment = Enum.TextXAlignment[align] or obj.TextXAlignment end) end
                            if source then pcall(function() obj:SetAttribute("__i18n_source", nil) end) end
                            if align then pcall(function() obj:SetAttribute("__i18n_align", nil) end) end
                        end
                    end
                end
            end
        end
    end
end

function I18N.AttachWindow(win)
    state.window = win
    local root
    pcall(function() root = win and (win.UI or win.ScreenGui) end)
    -- Mini7 writes its page header directly during native tab selection. Watch
    -- only this script-window title so it cannot fall back to English on clicks.
    if state.titleConnection then pcall(function() state.titleConnection:Disconnect() end) end
    local title
    pcall(function() title = win and win.TextLabel_5 end)
    if title and title.GetPropertyChangedSignal then
        state.titleConnection = title:GetPropertyChangedSignal("Text"):Connect(function()
            if state.titleRefreshing then return end
            local current = title.Text
            if type(current) ~= "string" or current == "" then return end
            local source
            pcall(function() source = title:GetAttribute("__i18n_source") end)
            -- Native page selection can replace the title text while the source
            -- attribute still belongs to the previous page. Resolve the new
            -- visible text first; only fall back to the prior attribute if it is
            -- not a known catalog key/translation.
            source = state.reverse[current] or source or current
            local translated = state.catalog[source]
            if type(translated) == "string" and translated ~= current then
                state.titleRefreshing = true
                pcall(function() title:SetAttribute("__i18n_source", source); title.Text = translated end)
                state.titleRefreshing = false
            elseif type(source) == "string" then
                pcall(function() title:SetAttribute("__i18n_source", source) end)
            end
        end)
    end
    -- Disconnect broad-root watchers left by an older runtime before narrowing scope.
    for watchedRoot, connection in pairs(state.textConnections or {}) do
        if watchedRoot ~= root then
            pcall(function() connection:Disconnect() end)
            state.textConnections[watchedRoot] = nil
        end
    end
    for obj, connection in pairs(state.textObjectConnections or {}) do
        local inside = false
        pcall(function() inside = root and obj:IsDescendantOf(root) end)
        if not inside then
            pcall(function() connection:Disconnect() end)
            state.textObjectConnections[obj] = nil
        end
    end
    restoreForeignUI(root)
    refreshAllText(state.reverse)
    ensureLazyTextRefresh()
    return win
end

function I18N.SetLanguage(code, skipSave)
    if not LANGS_BY_CODE[code] then code = "en" end
    if not state.enabled then code = "en" end
    local oldReverse = state.reverse
    local oldLang = state.lang
    state.lang = code
    state.catalog = getCatalog(code)
    rebuildReverse()
    if not skipSave then saveLang(code) end
    refreshAllText(oldReverse)
    ensureLazyTextRefresh()
    if state.onLanguageChanged then task.spawn(state.onLanguageChanged, code, oldLang) end
    return code
end

function I18N.GetLanguage() return state.lang end
function I18N.IsEnabled() return state.enabled end
function I18N.GetSavedLanguage() return loadSavedLang() end
function I18N.GetLanguages() return table.clone(LANGS) end
function I18N.GetLanguageInfo()
    local info = LANGS_BY_CODE[state.lang] or LANGS_BY_CODE.en
    return { code = info.code, name = info.name, flag = info.flag, rtl = info.rtl == true }
end
function I18N.GetSuggestedLanguage()
    local id = "en"
    pcall(function() id = tostring(LocalizationService.SystemLocaleId or "en") end)
    local prefix = id:lower():match("^([a-z]+)") or "en"
    local map = { en="en", es="es", fr="fr", de="de", pt="pt", ru="ru", zh="zh", ja="ja", ko="ko", ar="ar", hi="hi", tr="tr", id="id" }
    return map[prefix] or "en"
end
function I18N.OnLanguageChanged(fn) state.onLanguageChanged = fn end
function I18N.Protect(value) protect(value) end
function I18N.ProtectOptions(list)
    if type(list) ~= "table" then return end
    for _, v in ipairs(list) do protect(v) end
end
function I18N.MarkNoRefresh(obj) pcall(function() obj:SetAttribute("__i18n_no_refresh", true) end) end
function I18N.MarkNoRTL(obj) pcall(function() obj:SetAttribute("__i18n_no_rtl", true) end) end
function I18N.Refresh() refreshAllText(state.reverse); ensureLazyTextRefresh() end
function I18N.ResetLanguage()
    clearSavedLang()
    return I18N.SetLanguage("en", true)
end

function I18N.Configure(opts)
    opts = opts or {}
    if opts.BaseUrl then
        BASE_URL = tostring(opts.BaseUrl)
        if not BASE_URL:match("/$") then BASE_URL = BASE_URL .. "/" end
        SHARED.CursedI18N_Catalogs = {}
        state.initialized = false
    end
    if opts.StateFile then STATE_FILE = tostring(opts.StateFile) end
    if type(opts.Languages) == "table" and #opts.Languages > 0 then
        LANGS = opts.Languages
        rebuildLangIndex()
        for _, lang in ipairs(LANGS) do protect(lang.name) end
    end
    return I18N
end

----------------------------------------------------------------------
-- Mini6 wrappers
----------------------------------------------------------------------
local function isProtectedValue(v)
    if type(v) ~= "string" then return true end
    if PROTECTED_EXACT[v] then return true end
    if v:match("^rbxasset") or v:match("^http") or v:match("^rbxthumb") then return true end
    if v:match("%.json$") or v:match("%.txt$") or v:match("%.lua$") or v:match("%.png$") then return true end
    if v:match("^%d+$") then return true end
    return false
end

local function isProtectedOption(v)
    if isProtectedValue(v) then return true end
    if v:match("^%d+$") or v:match("%.json$") or v:match("%.txt$") then return true end
    return false
end

local function translateConfig(cfg, fields)
    if type(cfg) ~= "table" then return cfg end
    local out = table.clone(cfg)
    for _, field in ipairs(fields or {}) do
        local value = out[field]
        if type(value) == "string" and not isProtectedValue(value) then
            out[field] = translateText(value)
        end
    end
    return out
end

local function fixAllElementsKey(tab, bucket, translatedName, originalName, obj)
    if not tab or not tab.AllElements or not bucket then return end
    if type(originalName) ~= "string" then return end
    local store = tab.AllElements[bucket]
    if type(store) ~= "table" then return end
    if translatedName ~= originalName then store[translatedName] = nil end
    store[originalName] = obj
    if type(obj) == "table" then obj._i18nOriginalName = originalName end
end

local TAB_METHODS = {
    AddButton       = { fields = { "Name", "Description" } },
    AddToggle       = { fields = { "Name", "Description" }, bucket = "Toggles" },
    AddKeybind      = { fields = { "Name", "Description" }, bucket = "Keybinds" },
    AddInput        = { fields = { "Name", "Description", "PlaceholderText", "Placeholder" }, bucket = "Inputs" },
    AddSlider       = { fields = { "Name", "Description" }, bucket = "Sliders" },
    AddColorPicker  = { fields = { "Name", "Description" }, bucket = "ColorPickers" },
    AddList         = { fields = { "Name" } },
    AddDiscordInvite= { fields = {} },
    AddImage        = { fields = {} },
    AddParagraph    = { positional = { 1, 2 } },
    AddSection      = { positional = { 1 } },
}

local function makeDropdownMaps(options)
    local translated, toOrig, toTrans = {}, {}, {}
    for i, orig in ipairs(options or {}) do
        local label = orig
        if type(orig) == "string" and not isProtectedOption(orig) then
            label = translateText(orig)
        end
        if toOrig[label] and toOrig[label] ~= orig then label = orig end
        translated[i] = label
        toOrig[label] = orig
        toTrans[orig] = label
    end
    return translated, toOrig, toTrans
end

local function convertToOriginal(value, toOrig, multi)
    if multi then
        if type(value) ~= "table" then return {} end
        local out = {}
        for k, v in pairs(value) do
            if v then out[toOrig[k] or k] = true end
        end
        return out
    end
    if type(value) == "string" then return toOrig[value] or value end
    return value
end

local function convertToTranslated(value, toTrans, multi)
    if multi then
        if type(value) ~= "table" then return {} end
        local out = {}
        for k, v in pairs(value) do
            if v then out[toTrans[k] or k] = true end
        end
        return out
    end
    if type(value) == "string" then return toTrans[value] or value end
    return value
end

local function updateDropdownLabel(obj, multi)
    if not obj or not obj._textLabel then return end
    local text = ""
    if multi then
        for k, v in pairs(obj.Selected or {}) do
            if v then text = (text == "" and k) or (text .. ", " .. k) end
        end
    else
        text = obj.Selected and tostring(obj.Selected) or translateText("Select...")
    end
    obj._textLabel.Text = (text ~= "" and text) or translateText("Select...")
end

local function wrapDropdown(tab, origMethod, cfg, originalName)
    local multi = cfg.Multi == true
    local originalOptions = cfg.Options or {}
    local translated, toOrig, toTrans = makeDropdownMaps(originalOptions)
    local userCallback = cfg.Callback

    local newCfg = table.clone(cfg)
    newCfg.Options = translated
    newCfg.Default = convertToTranslated(cfg.Default, toTrans, multi)
    newCfg.Callback = function(selected)
        if userCallback then
            userCallback(convertToOriginal(selected, toOrig, multi))
        end
    end

    local obj = origMethod(tab, newCfg)
    if type(obj) ~= "table" then return obj end
    fixAllElementsKey(tab, "Dropdowns", newCfg.Name, originalName, obj)
    updateDropdownLabel(obj, multi)

    local origSetValue = obj.SetValue
    local origUpdateOptions = obj.UpdateOptions
    local origGetValue = obj.GetValue
    local origDestroy = obj.Destroy

    local wrapper = {
        obj = obj,
        tab = tab,
        multi = multi,
        originalOptions = originalOptions,
        translatedOptions = translated,
        toOrig = toOrig,
        toTrans = toTrans,
        originalName = originalName,
    }

    function wrapper.Refresh(self)
        local oldToOrig = self.toOrig
        local originals = convertToOriginal(obj.Selected, oldToOrig, self.multi)
        local newTranslated, newToOrig, newToTrans = makeDropdownMaps(self.originalOptions)
        self.translatedOptions = newTranslated
        self.toOrig = newToOrig
        self.toTrans = newToTrans
        obj.Options = newTranslated
        if self.multi then
            local newSelected = {}
            for orig, v in pairs(originals) do
                if v then newSelected[newToTrans[orig] or orig] = true end
            end
            obj.Selected = newSelected
        else
            obj.Selected = newToTrans[originals] or originals
        end
        updateDropdownLabel(obj, self.multi)
        if obj._isDropdownOpen and obj._isDropdownOpen() and obj._openDropdown then
            pcall(obj._openDropdown)
        end
        if obj._refreshVisuals then pcall(obj._refreshVisuals) end
    end

    obj.SetValue = function(self, value, ...)
        local converted = convertToTranslated(value, wrapper.toTrans, wrapper.multi)
        return origSetValue(self, converted, ...)
    end
    obj.UpdateOptions = function(self, newOptions, newDefault, ...)
        wrapper.originalOptions = newOptions or {}
        local nT, nO, nR = makeDropdownMaps(wrapper.originalOptions)
        wrapper.translatedOptions, wrapper.toOrig, wrapper.toTrans = nT, nO, nR
        obj.Options = nT
        local convertedDefault = convertToTranslated(newDefault, nR, wrapper.multi)
        return origUpdateOptions(self, nT, convertedDefault, ...)
    end
    obj.GetValue = function(self, ...)
        if origGetValue then
            local raw = origGetValue(self, ...)
            return convertToOriginal(raw, wrapper.toOrig, wrapper.multi)
        end
        return convertToOriginal(obj.Selected, wrapper.toOrig, wrapper.multi)
    end
    obj.Destroy = function(self, ...)
        local idx = table.find(state.dropdowns, wrapper)
        if idx then table.remove(state.dropdowns, idx) end
        if origDestroy then return origDestroy(self, ...) end
    end

    obj._i18nWrapper = wrapper
    table.insert(state.dropdowns, wrapper)
    return obj
end

local function wrapTab(tab)
    if not tab or tab.__i18nWrapped then return tab end
    tab.__i18nWrapped = true

    for name, spec in pairs(TAB_METHODS) do
        local orig = tab[name]
        if type(orig) == "function" then
            tab[name] = function(self, ...)
                local args = table.pack(...)
                if args.n >= 1 and type(args[1]) == "table" then
                    local originalName = args[1].Name
                    local cfg = translateConfig(args[1], spec.fields)
                    args[1] = cfg
                    local obj = orig(self, table.unpack(args, 1, args.n))
                    if obj and spec.bucket then
                        fixAllElementsKey(self, spec.bucket, cfg.Name, originalName, obj)
                    end
                    return obj
                elseif spec.positional then
                    for _, idx in ipairs(spec.positional) do
                        if type(args[idx]) == "string" then args[idx] = translateText(args[idx]) end
                    end
                    return orig(self, table.unpack(args, 1, args.n))
                end
                return orig(self, table.unpack(args, 1, args.n))
            end
        end
    end

    local origDropdown = tab.AddDropdown
    if type(origDropdown) == "function" then
        tab.AddDropdown = function(self, cfg, ...)
            if type(cfg) ~= "table" then return origDropdown(self, cfg, ...) end
            local originalName = cfg.Name
            local translatedCfg = translateConfig(cfg, { "Name", "Description" })
            return wrapDropdown(self, origDropdown, translatedCfg, originalName)
        end
    end
    return tab
end
I18N.WrapTab = wrapTab

local function wrapCategory(category)
    if not category or category.__i18nWrapped then return category end
    category.__i18nWrapped = true
    local originalAddTab = category.AddTab
    if type(originalAddTab) == "function" then
        category.AddTab = function(self, name, ...)
            local originalName = name
            if type(name) == "string" then name = translateText(name) end
            local tab = originalAddTab(self, name, ...)
            if tab and type(originalName) == "string" then tab._i18nOriginalName = originalName end
            return wrapTab(tab)
        end
    end
    return category
end

local WINDOW_METHODS = {
    AddTab      = { positional = { 1 }, wrapResult = true },
    AddCategory = { positional = { 1 }, wrapCategory = true },
    Notification= { fields = { "Name", "Description" } },
}

local function wrapWindow(win)
    if not win or win.__i18nWrapped then return win end
    win.__i18nWrapped = true
    for name, spec in pairs(WINDOW_METHODS) do
        local orig = win[name]
        if type(orig) == "function" then
            win[name] = function(self, ...)
                local args = table.pack(...)
                local originalFirst = args[1]
                if spec.fields and args.n >= 1 and type(args[1]) == "table" then
                    args[1] = translateConfig(args[1], spec.fields)
                elseif spec.positional then
                    for _, idx in ipairs(spec.positional) do
                        if type(args[idx]) == "string" then args[idx] = translateText(args[idx]) end
                    end
                end
                local result = orig(self, table.unpack(args, 1, args.n))
                if result and spec.wrapCategory then wrapCategory(result) end
                if spec.wrapResult and result then
                    if type(originalFirst) == "string" and result._i18nOriginalName == nil then
                        result._i18nOriginalName = originalFirst
                    end
                    wrapTab(result)
                end
                return result
            end
        end
    end
    local originalSelectTab = win.SelectTab
    if type(originalSelectTab) == "function" then
        win.SelectTab = function(self, tab, button, ...)
            local currentName = tab and tab.Name
            local sourceName = tab and (tab._i18nOriginalName or (type(currentName) == "string" and state.reverse[currentName]) or currentName)
            local translatedName
            if tab and type(sourceName) == "string" then
                tab._i18nOriginalName = sourceName
                translatedName = translateText(sourceName)
                tab.Name = translatedName
            end
            local result = originalSelectTab(self, tab, button, ...)
            if self.TextLabel_5 and type(sourceName) == "string" then
                pcall(function()
                    self.TextLabel_5:SetAttribute("__i18n_source", sourceName)
                    self.TextLabel_5.Text = translatedName or translateText(sourceName)
                end)
            end
            -- Mini7's native SelectTab writes the raw tab name into TextLabel_5.
            -- Re-run the scoped refresh after that write so page headers and any
            -- lazily-created labels follow the selected locale on every tab switch.
            refreshAllText(state.reverse)
            ensureLazyTextRefresh()
            return result
        end
    end
    return win
end
I18N.WrapWindow = wrapWindow

function I18N.WrapLibrary(gui)
    if not gui or gui.__i18nWrapped then return gui end
    local origCreateWindow = gui.CreateWindow
    if type(origCreateWindow) ~= "function" then return gui end
    gui.__i18nWrapped = true
    function gui.CreateWindow(cfg, ...)
        local translated = type(cfg) == "table" and translateConfig(cfg, { "Name", "Description" }) or cfg
        local win = origCreateWindow(translated, ...)
        wrapWindow(win)
        return win
    end
    state.gui = gui
    return gui
end

----------------------------------------------------------------------
-- UI Settings -> Language
----------------------------------------------------------------------
function I18N.InstallSettings(tab, window)
    if not state.enabled or not tab or tab.__i18nSettingsInstalled then return nil end
    tab.__i18nSettingsInstalled = true
    tab:AddSection("Language")
    local names, codeByName = {}, {}
    for _, lang in ipairs(LANGS) do
        table.insert(names, lang.name)
        codeByName[lang.name] = lang.code
        protect(lang.name)
    end
    local current = LANGS_BY_CODE[state.lang] or LANGS_BY_CODE.en
    return tab:AddDropdown({
        Name = "Language",
        Description = "Choose interface language",
        Options = names,
        Default = current.name,
        Callback = function(selectedName)
            I18N.SetLanguage(codeByName[selectedName] or "en")
        end,
    })
end

----------------------------------------------------------------------
-- First-run picker
----------------------------------------------------------------------
function I18N.ShouldShowPicker(opts)
    if not state.enabled then return false end
    if opts and opts.Trans == false then return false end
    if opts and opts.ForcePicker then return true end
    if loadSavedLang() then return false end
    return true
end

local function makeSignal()
    local connections = {}
    local signal = {}
    function signal:Connect(fn)
        local conn = { Connected = true, _fn = fn }
        table.insert(connections, conn)
        function conn:Disconnect()
            self.Connected = false
            for i, c in ipairs(connections) do if c == self then table.remove(connections, i) break end end
        end
        return conn
    end
    function signal:Fire(...)
        for _, c in ipairs(table.clone(connections)) do if c.Connected then c._fn(...) end end
    end
    return signal
end

local function tween(obj, props, duration)
    if not TweenService or not obj then return nil end
    local ok, tw = pcall(function()
        return TweenService:Create(obj, TweenInfo.new(duration or 0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), props)
    end)
    if ok and tw then pcall(function() tw:Play() end) return tw end
    return nil
end

local function getGuiParent()
    local parent
    if gethui then pcall(function() parent = gethui() end) end
    if not parent then parent = CoreGui end
    return parent
end

function I18N.ShowPicker(gui, opts, window)
    opts = opts or {}
    if not state.enabled or opts.Trans == false or state.pickerOpen then return state.lang end
    state.pickerOpen = true
    if gui and type(gui.CreateLanguagePicker) == "function" then
        local langOptions = {}
        for _, lang in ipairs(LANGS) do
            table.insert(langOptions, { Code = lang.code, Name = lang.name })
        end
        local native = gui.CreateLanguagePicker(window, {
            ThemeName = opts.Theme,
            Languages = langOptions,
            Selected = (function()
                local current = LANGS_BY_CODE[state.lang] or LANGS_BY_CODE.en
                return { Code = current.code, Name = current.name }
            end)(),
            Title = I18N.TranslateFor("en", "Select a language"),
            Subtitle = "You can always change it later (UI settings -> Language)",
            ContinueText = I18N.TranslateFor("en", "Continue") .. "  ›",
            OnSelect = function(lang)
                I18N.SetLanguage((lang and lang.Code) or "en")
                state.pickerOpen = false
            end,
        })
        if native then return native end
    end
    local selected = LANGS_BY_CODE[state.lang] or LANGS_BY_CODE.en
    local chosen, expanded = false, false

    local screen = Instance.new("ScreenGui")
    screen.Name = "CursedI18N_Picker"
    screen.ResetOnSpawn = false
    screen.IgnoreGuiInset = true
    screen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    pcall(function() screen.DisplayOrder = 9999 end)
    screen.Parent = getGuiParent()

    local dim = Instance.new("Frame")
    dim.Name = "Dim"
    dim.Size = UDim2.new(1,0,1,0)
    dim.BackgroundColor3 = Color3.new(0,0,0)
    dim.BackgroundTransparency = 0.58
    dim.BorderSizePixel = 0
    dim.Parent = screen

    local panel = Instance.new("Frame")
    panel.Name = "LanguagePicker"
    panel.AnchorPoint = Vector2.new(0.5,0.5)
    panel.Position = UDim2.new(0.5,0,0.5,0)
    panel.Size = UDim2.new(0,390,0,208)
    panel.BackgroundColor3 = Color3.fromRGB(12,12,13)
    panel.BorderSizePixel = 0
    panel.Parent = dim
    pcall(function() local c=Instance.new("UICorner"); c.CornerRadius=UDim.new(0,30); c.Parent=panel end)

    local step = Instance.new("Frame")
    step.Position = UDim2.new(0,20,0,20); step.Size = UDim2.new(0,30,0,30)
    step.BackgroundColor3 = Color3.fromRGB(55,55,58); step.BorderSizePixel=0; step.Parent=panel
    pcall(function() local c=Instance.new("UICorner"); c.CornerRadius=UDim.new(1,0); c.Parent=step end)
    local stepLabel=Instance.new("TextLabel"); stepLabel.BackgroundTransparency=1; stepLabel.Size=UDim2.new(1,0,1,0)
    stepLabel.Font=Enum.Font.GothamBold; stepLabel.Text="1"; stepLabel.TextColor3=Color3.new(1,1,1); stepLabel.TextSize=16; stepLabel.Parent=step

    local title=Instance.new("TextLabel"); title.Name="Title"; title.BackgroundTransparency=1
    title.Position=UDim2.new(0,60,0,19); title.Size=UDim2.new(1,-80,0,32)
    title.Font=Enum.Font.GothamMedium; title.Text="Select a language"
    title.TextColor3=Color3.fromRGB(248,248,248); title.TextSize=22; title.TextXAlignment=Enum.TextXAlignment.Left; title.Parent=panel
    local subtitle=Instance.new("TextLabel"); subtitle.Name="Subtitle"; subtitle.BackgroundTransparency=1
    subtitle.Position=UDim2.new(0,20,0,57); subtitle.Size=UDim2.new(1,-40,0,24)
    subtitle.Font=Enum.Font.Gotham; subtitle.Text="You can always change it later (UI settings -> Language)"
    subtitle.TextColor3=Color3.fromRGB(157,157,161); subtitle.TextSize=14; subtitle.TextXAlignment=Enum.TextXAlignment.Left; subtitle.Parent=panel

    local choice=Instance.new("TextButton"); choice.Name="LanguageChoice"; choice.Position=UDim2.new(0,18,0,96)
    choice.Size=UDim2.new(1,-36,0,38); choice.BackgroundColor3=Color3.fromRGB(49,49,51); choice.BorderSizePixel=0; choice.Text=""; choice.Parent=panel
    pcall(function() local c=Instance.new("UICorner"); c.CornerRadius=UDim.new(0,20); c.Parent=choice end)
    local choiceName=Instance.new("TextLabel"); choiceName.Name="SelectedLanguage"; choiceName.BackgroundTransparency=1
    choiceName.Position=UDim2.new(0,14,0,0); choiceName.Size=UDim2.new(1,-52,1,0); choiceName.Font=Enum.Font.Gotham
    choiceName.Text=selected.name; choiceName.TextColor3=Color3.fromRGB(245,245,245); choiceName.TextSize=16; choiceName.TextXAlignment=Enum.TextXAlignment.Left; choiceName.Parent=choice
    local arrow=Instance.new("TextLabel"); arrow.BackgroundTransparency=1; arrow.Position=UDim2.new(1,-34,0,0); arrow.Size=UDim2.new(0,22,1,0)
    arrow.Font=Enum.Font.Gotham; arrow.Text="›"; arrow.TextColor3=Color3.fromRGB(210,210,210); arrow.TextSize=28; arrow.Parent=choice

    local list=Instance.new("ScrollingFrame"); list.Name="LanguageOptions"; list.Position=UDim2.new(0,18,0,139)
    list.Size=UDim2.new(1,-36,0,150); list.BackgroundColor3=Color3.fromRGB(39,39,41); list.BorderSizePixel=0
    list.ScrollBarThickness=3; list.CanvasSize=UDim2.new(0,0,0,#LANGS*34); list.Visible=false; list.ZIndex=5; list.Parent=panel
    pcall(function() local c=Instance.new("UICorner"); c.CornerRadius=UDim.new(0,12); c.Parent=list end)
    local layout=Instance.new("UIListLayout"); layout.SortOrder=Enum.SortOrder.LayoutOrder; layout.Parent=list

    local continue=Instance.new("TextButton"); continue.Name="Continue"; continue.Position=UDim2.new(1,-140,0,150)
    continue.Size=UDim2.new(0,122,0,40); continue.BackgroundColor3=Color3.fromRGB(239,82,60); continue.BorderSizePixel=0
    continue.Font=Enum.Font.GothamMedium; continue.Text=I18N.TranslateFor(selected.code,"Continue").."  ›"
    continue.TextColor3=Color3.new(1,1,1); continue.TextSize=16; continue.Parent=panel
    pcall(function() local c=Instance.new("UICorner"); c.CornerRadius=UDim.new(0,22); c.Parent=continue end)

    local function setExpanded(value)
        expanded=value; list.Visible=value
        panel.Size=value and UDim2.new(0,390,0,360) or UDim2.new(0,390,0,208)
        continue.Position=value and UDim2.new(1,-140,0,305) or UDim2.new(1,-140,0,150)
        arrow.Text=value and "⌄" or "›"
    end
    for i,lang in ipairs(LANGS) do
        local option=Instance.new("TextButton"); option.Name="Option_"..lang.code; option.LayoutOrder=i
        option.Size=UDim2.new(1,-6,0,32); option.BackgroundColor3=Color3.fromRGB(39,39,41); option.BorderSizePixel=0
        option.Font=Enum.Font.Gotham; option.Text="  "..lang.name; option.TextColor3=Color3.fromRGB(245,245,245); option.TextSize=14
        option.TextXAlignment=Enum.TextXAlignment.Left; option.ZIndex=6; option.Parent=list
        option.MouseButton1Click:Connect(function() selected=lang; choiceName.Text=lang.name; setExpanded(false) end)
        I18N.MarkNoRefresh(option)
    end
    choice.MouseButton1Click:Connect(function() setExpanded(not expanded) end)
    continue.MouseButton1Click:Connect(function()
        if chosen then return end
        chosen=true; I18N.SetLanguage(selected.code); state.pickerOpen=false
        pcall(function() screen:Destroy() end)
    end)
    return selected.code
end
----------------------------------------------------------------------
-- Init
----------------------------------------------------------------------
function I18N.Init(gui, opts)
    if state.initialized then return I18N end
    state.initialized = true
    opts = opts or {}
    state.enabled = opts.Trans ~= false
    state.gui = gui
    if not state.enabled then
        state.lang = "en"
        state.catalog = {}
        rebuildReverse()
        return I18N
    end
    local saved = loadSavedLang()
    state.lang = saved or "en"
    state.catalog = getCatalog(state.lang)
    rebuildReverse()
    if gui then I18N.WrapLibrary(gui) end
    return I18N
end

return I18N
