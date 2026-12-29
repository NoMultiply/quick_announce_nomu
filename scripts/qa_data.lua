local _G = GLOBAL

_G.NOMU_QA.VERSION = 1

local function DeepCopy(orig, copies)
    copies = copies or {}
    if type(orig) ~= "table" then return orig end
    if copies[orig] then return copies[orig] end

    local copy = {}
    copies[orig] = copy
    for k, v in next, orig, nil do
        copy[DeepCopy(k, copies)] = DeepCopy(v, copies)
    end
    setmetatable(copy, DeepCopy(getmetatable(orig), copies))
    return copy
end
_G.NOMU_QA.DeepCopy = DeepCopy

local function escape_pattern(text)
    return text:gsub("([%(%)%.%%%+%-%*%?%[%^%$])", "%%%1")
end
_G.NOMU_QA.escape_pattern = escape_pattern

_G.NOMU_QA.DATA = {
    ALT_MODE = 1,
    SHIFT_MODE = 1,
    DEFAULT_WHISPER = false,
    CHARACTER_SPECIFIC = true,
    FREQ_AUTO_CLOSE = true,
    SHOW_ME = 1,
    ANNOUNCE_RANGE = 40,
    FUZZY_ANNOUNCE = false,
    DISABLE_MEME_PREVIEW = false,
    SHOW_DISTANCE = 0,
    SHOW_MOD_NAME = false,
    SHOW_ASSET_INFO = 0,
    BLOCK_ACTION = true,
    ANNOUNCE_ALL_MISSING_INGREDIENTS = true,
    DEBUG_MODE = false,
    ENABLE_FORBIDDEN = true,
    ENABLE_REPLACE = true,
    MEME_FAVS = {},
    FREQ_LIST = { _G.STRINGS.NOMU_QA.FREQ_EXAMPLE },
    ENABLE_CUSTOM_PREFAB_NAME = true,
    ENABLE_SPECIAL_STATE = true,
    ENABLE_SHOWME_FILTER = true,
    CUSTOM_PREFAB_NAMES = {},
    SHOWME_FILTERS = {},
    FORBIDDEN_WORDS = {},
    REPLACEMENTS = {},
    FORBIDDEN_WORDS_ESCAPED = {},
    REPLACEMENTS_ESCAPED = {},
    SCHEMES = {
        {
            name = _G.STRINGS.NOMU_QA.TITLE_TEXT_DEFAULT_SCHEME,
            data = DeepCopy(_G.STRINGS.DEFAULT_NOMU_QA),
            version = _G.NOMU_QA.VERSION
        }
    },
    CURRENT_SCHEME = {
        name = _G.STRINGS.NOMU_QA.TITLE_TEXT_DEFAULT_SCHEME,
        data = DeepCopy(_G.STRINGS.DEFAULT_NOMU_QA),
        version = _G.NOMU_QA.VERSION
    }
}
_G.NOMU_QA.SCHEME = _G.STRINGS.DEFAULT_NOMU_QA

local function MergeTables(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" and type(dst[k]) == "table" then
            MergeTables(dst[k], v)
        else
            dst[k] = type(v) == "table" and DeepCopy(v) or v
        end
    end
end

local function FillMissingData(dst, src)
    if type(src) ~= "table" or type(dst) ~= "table" then return false end
    local changed = false
    for k, v in pairs(src) do
        if dst[k] == nil then
            dst[k] = (type(v) == "table") and DeepCopy(v) or v
            changed = true
        elseif type(dst[k]) == "table" and type(v) == "table" then
            if FillMissingData(dst[k], v) then changed = true end
        end
    end
    return changed
end

local LEGACY_WTEMP_FORMATS = {
    "START_RAIN", "NO_RAIN", "STOP_RAIN", "START_FOG", "FOGGING", "BWB_CAVE_WEATHER", "TEST"
}

local function CleanLegacyFields(scheme_data)
    local wtemp = scheme_data and scheme_data.WORLD_TEMPERATURE_AND_RAIN
    if type(wtemp) ~= "table" then return end

    if type(wtemp.FORMATS) == "table" then
        for _, k in ipairs(LEGACY_WTEMP_FORMATS) do
            wtemp.FORMATS[k] = nil
        end
    end
    if type(wtemp.MAPPINGS) == "table" then
        for _, char_map in pairs(wtemp.MAPPINGS) do
            if type(char_map) == "table" then
                char_map.BWB_WORDS = nil
            end
        end
    end
end

local function SyncScheme(scheme)
    if not scheme or type(scheme) ~= "table" then return false end
    if not scheme.data or type(scheme.data) ~= "table" then
        scheme.data = DeepCopy(_G.STRINGS.DEFAULT_NOMU_QA)
        return true
    end
    CleanLegacyFields(scheme.data)
    return FillMissingData(scheme.data, _G.STRINGS.DEFAULT_NOMU_QA)
end
_G.NOMU_QA.SyncScheme = SyncScheme

local function GetMergedBuiltin(target_source)
    local merged = DeepCopy(_G.STRINGS.DEFAULT_NOMU_QA)
    if target_source and target_source ~= _G.STRINGS.DEFAULT_NOMU_QA then
        MergeTables(merged, target_source)
    end
    return merged
end

_G.NOMU_QA.GetBuiltinSchemes = function()
    local S = _G.STRINGS.NOMU_QA
    return {
        { name = S.TITLE_TEXT_DEFAULT_SCHEME,  source = _G.STRINGS.DEFAULT_NOMU_QA },
        { name = S.TITLE_TEXT_CAT_SCHEME,      source = GetMergedBuiltin(_G.STRINGS.CAT_NOMU_QA) },
        { name = S.TITLE_TEXT_TSUNDERE_SCHEME, source = GetMergedBuiltin(_G.STRINGS.TSUNDERE_NOMU_QA) },
        { name = S.TITLE_TEXT_CUTE_SCHEME,     source = GetMergedBuiltin(_G.STRINGS.CUTE_NOMU_QA) },
    }
end

_G.NOMU_QA.IsBuiltinSchemeName = function(name)
    if not name then return false end
    for _, tpl in ipairs(_G.NOMU_QA.GetBuiltinSchemes()) do
        if tpl.name == name then
            return true
        end
    end
    return false
end

_G.NOMU_QA.ApplyScheme = function(scheme)
    if not scheme then return end
    if not scheme.data or type(scheme.data) ~= "table" then
        print((_G.STRINGS.NOMU_QA and _G.STRINGS.NOMU_QA.SCHEME_DATA_LOST_MSG) or "[NoMu QA] Scheme data lost, restored default.")
        scheme.data = DeepCopy(_G.STRINGS.DEFAULT_NOMU_QA)
    else
        SyncScheme(scheme)
    end
    _G.NOMU_QA.SCHEME = scheme.data
    _G.NOMU_QA.ACTIVE_SCHEME = scheme
end

local DATA_FILE = "mod_config_data/nomu_quick_announce_v3"

_G.NOMU_QA.UpdateEscapedCaches = function()
    local data = _G.NOMU_QA.DATA
    data.FORBIDDEN_WORDS_ESCAPED = {}
    for _, word in ipairs(data.FORBIDDEN_WORDS or {}) do
        if type(word) == "string" and word ~= "" then
            table.insert(data.FORBIDDEN_WORDS_ESCAPED, escape_pattern(word))
        end
    end
    data.REPLACEMENTS_ESCAPED = {}
    for _, rule in ipairs(data.REPLACEMENTS or {}) do
        if type(rule) == "table" and type(rule.target) == "string" and rule.target ~= "" then
            local safe_result = tostring(rule.result or ""):gsub("%%", "%%%%")
            table.insert(data.REPLACEMENTS_ESCAPED, {
                target = escape_pattern(rule.target),
                result = safe_result
            })
        end
    end
end

local function EnsureDataType(template_val, saved_val)
    if template_val == nil then return saved_val end
    local t_type, s_type = type(template_val), type(saved_val)
    if t_type == s_type then return saved_val end
    if t_type == "number" and s_type == "boolean" then return saved_val and 1 or 0 end
    if t_type == "boolean" and s_type == "number" then return saved_val > 0 end
    return template_val
end

_G.NOMU_QA.LoadData = function()
    _G.TheSim:GetPersistentString(DATA_FILE, function(load_success, str)
        if load_success and #str > 0 then
            local run_success, data = _G.RunInSandboxSafe(str)
            if run_success and type(data) == "table" then
                for k, template_value in pairs(_G.NOMU_QA.DATA) do
                    if data[k] ~= nil then
                        _G.NOMU_QA.DATA[k] = EnsureDataType(template_value, data[k])
                    end
                end
            end
        end

        local BUILTIN_SCHEMES = _G.NOMU_QA.GetBuiltinSchemes()
        local builtin_name_set = {}
        for _, tpl in ipairs(BUILTIN_SCHEMES) do
            builtin_name_set[tpl.name] = true
        end

        local saved_builtin_map = {}
        local custom_schemes = {}
        for _, s in ipairs(_G.NOMU_QA.DATA.SCHEMES or {}) do
            if type(s) == "table" and type(s.name) == "string" and s.name ~= "" then
                if builtin_name_set[s.name] then
                    if not saved_builtin_map[s.name] then
                        saved_builtin_map[s.name] = s
                    end
                else
                    SyncScheme(s)
                    table.insert(custom_schemes, s)
                end
            end
        end

        local rebuilt_schemes = {}
        local rebuilt_by_name = {}
        for _, tpl in ipairs(BUILTIN_SCHEMES) do
            local prev = saved_builtin_map[tpl.name]
            local builtin_entry = {
                name = tpl.name,
                data = DeepCopy(tpl.source),
                version = _G.NOMU_QA.VERSION,
                source_template = tpl.name,
                custom_prefix = prev and prev.custom_prefix or nil,
                custom_suffix = prev and prev.custom_suffix or nil,
            }
            table.insert(rebuilt_schemes, builtin_entry)
            rebuilt_by_name[tpl.name] = builtin_entry
        end

        for _, cs in ipairs(custom_schemes) do
            table.insert(rebuilt_schemes, cs)
            if not rebuilt_by_name[cs.name] then
                rebuilt_by_name[cs.name] = cs
            end
        end

        _G.NOMU_QA.DATA.SCHEMES = rebuilt_schemes

        local current = _G.NOMU_QA.DATA.CURRENT_SCHEME
        if type(current) == "table" and type(current.name) == "string" and rebuilt_by_name[current.name] then
            local matched = rebuilt_by_name[current.name]
            if builtin_name_set[current.name] then
                if current.custom_prefix ~= nil and matched.custom_prefix == nil then
                    matched.custom_prefix = current.custom_prefix
                end
                if current.custom_suffix ~= nil and matched.custom_suffix == nil then
                    matched.custom_suffix = current.custom_suffix
                end
            end
            _G.NOMU_QA.DATA.CURRENT_SCHEME = matched
        elseif type(current) ~= "table" or type(current.data) ~= "table" then
            _G.NOMU_QA.DATA.CURRENT_SCHEME = rebuilt_schemes[1]
        end

        _G.NOMU_QA.ApplyScheme(_G.NOMU_QA.DATA.CURRENT_SCHEME)
        _G.NOMU_QA.UpdateEscapedCaches()
    end)
end

_G.NOMU_QA.SaveData = function()
    _G.NOMU_QA.UpdateEscapedCaches()

    local builtin_name_set = {}
    for _, tpl in ipairs(_G.NOMU_QA.GetBuiltinSchemes()) do
        builtin_name_set[tpl.name] = true
    end

    local save_tbl = {}
    for k, v in pairs(_G.NOMU_QA.DATA) do
        if k == "FORBIDDEN_WORDS_ESCAPED" or k == "REPLACEMENTS_ESCAPED" then
        elseif k == "SCHEMES" then
            local slim_schemes = {}
            for _, s in ipairs(v or {}) do
                if type(s) == "table" and type(s.name) == "string" then
                    if builtin_name_set[s.name] then
                        table.insert(slim_schemes, {
                            name = s.name,
                            custom_prefix = s.custom_prefix,
                            custom_suffix = s.custom_suffix,
                        })
                    else
                        table.insert(slim_schemes, s)
                    end
                end
            end
            save_tbl.SCHEMES = slim_schemes
        elseif k == "CURRENT_SCHEME" then
            if type(v) == "table" and type(v.name) == "string" and builtin_name_set[v.name] then
                save_tbl.CURRENT_SCHEME = {
                    name = v.name,
                    custom_prefix = v.custom_prefix,
                    custom_suffix = v.custom_suffix,
                }
            else
                save_tbl.CURRENT_SCHEME = v
            end
        else
            save_tbl[k] = v
        end
    end

    _G.SavePersistentString(DATA_FILE, _G.DataDumper(save_tbl, nil, true), false, nil)
end