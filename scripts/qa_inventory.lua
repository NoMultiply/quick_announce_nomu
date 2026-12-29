-- scripts/qa_inventory.lua
-- 负责配方材料、容器、制作栏、物品栏等界面宣告

local QA = GLOBAL.NOMU_QA
local LOCAL_STRINGS = GLOBAL.STRINGS.NOMU_QA or {}
local DEBUG_STR = LOCAL_STRINGS.DEBUG or {}
local MEASURE_WORD = LOCAL_STRINGS.MEASURE_WORD or "个"

local function GetSafeDisplayName(ent)
    if not ent then return "" end
    if type(ent.GetDisplayName) == "function" then
        return ent:GetDisplayName() or ent.prefab or ""
    end
    return ent.name or ent.prefab or ""
end

local function GetSafeBasicName(ent)
    if not ent then return "" end
    if type(ent.GetBasicDisplayName) == "function" then
        return ent:GetBasicDisplayName() or ent.name or ""
    end
    return ent.name or ""
end

local function GetStackSize(ent)
    return (ent and ent.replica and ent.replica.stackable and ent.replica.stackable:StackSize()) or 1
end

local function CollectSortedChildren(root)
    local list = {}
    if root and root.children then
        for _, v in pairs(root.children) do
            table.insert(list, v)
        end
        table.sort(list, function(a, b)
            local pos_a = type(a.GetPosition) == "function" and a:GetPosition()
            local pos_b = type(b.GetPosition) == "function" and b:GetPosition()
            return (pos_a and pos_a.x or 0) < (pos_b and pos_b.x or 0)
        end)
    end
    return list
end

--------------------------------------------------------------------------------
-- 1. 配方材料反查与缺失计算
--------------------------------------------------------------------------------
local function GetFocusedIngredientType(recipe, focused_index)
    if not recipe or not focused_index then return nil end

    local all_reqs = {}
    if recipe.tech_ingredients then
        for _, v in ipairs(recipe.tech_ingredients) do
            if type(v.type) == "string" and v.type:sub(-9) == "_material" then
                table.insert(all_reqs, v.type)
            end
        end
    end
    if recipe.ingredients then
        for _, v in ipairs(recipe.ingredients) do
            table.insert(all_reqs, v.type)
        end
    end
    if recipe.character_ingredients then
        for _, v in ipairs(recipe.character_ingredients) do
            table.insert(all_reqs, v.type)
        end
    end

    return all_reqs[focused_index]
end

local function GetPrototype(knows, recipe, owner)
    local prototyper, raw_tech
    if not knows then
        local hud = GLOBAL.ThePlayer and GLOBAL.ThePlayer.HUD
        local crafting = hud and hud.controls and hud.controls.craftingmenu
        local details = crafting and crafting.craftingmenu and crafting.craftingmenu.details_root
        if details and type(details._GetHintTextForRecipe) == "function" then
            raw_tech = details:_GetHintTextForRecipe(owner, recipe)
        end

        local qa_recipe = QA.SCHEME and QA.SCHEME.RECIPE
        local proto_map = qa_recipe and qa_recipe.MAPPINGS and qa_recipe.MAPPINGS.DEFAULT and qa_recipe.MAPPINGS.DEFAULT.PROTOTYPER
        if proto_map then
            prototyper = (raw_tech and proto_map[raw_tech]) or proto_map["UNKNOWN_PROTOTYPE"]
        end
    end
    return prototyper or "", raw_tech or ""
end

local function GetAllMissingIngredients(recipe, builder, inventory)
    if not (recipe and builder and inventory) then return nil end
    local missing = {}
    local ing_mod = builder:IngredientMod()

    if recipe.ingredients then
        for _, v in pairs(recipe.ingredients) do
            local is_catalyst = (v.amount == 0)
            local actual_needed = is_catalyst and 1 or GLOBAL.RoundBiasedUp(v.amount * ing_mod)
            local _, num_found = inventory:Has(v.type, actual_needed, true)
            if num_found < actual_needed then
                local diff = actual_needed - num_found
                local item_name = QA.GetLocalizedName(v.type, v.type)
                table.insert(missing, is_catalyst and item_name or (diff .. MEASURE_WORD .. item_name))
            end
        end
    end

    if recipe.character_ingredients then
        for _, v in pairs(recipe.character_ingredients) do
            local is_catalyst = (v.amount == 0)
            local actual_needed = is_catalyst and 1 or v.amount
            local _, num_found = builder:HasCharacterIngredient(v)
            if num_found < actual_needed then
                local diff = actual_needed - num_found
                local item_name = QA.GetLocalizedName(v.type, v.type)
                table.insert(missing, is_catalyst and item_name or (diff .. MEASURE_WORD .. item_name))
            end
        end
    end

    return #missing > 0 and table.concat(missing, ", ") or nil
end

local function FindRecipeIngredient(recipe, target_type, builder, inventory)
    if type(target_type) == "string" and target_type:sub(-9) == "_material" then
        local is_unlocked = builder:KnowsRecipe(recipe.name) or GLOBAL.CanPrototypeRecipe(recipe.level, builder:GetTechTrees())
        return 1, is_unlocked and 1 or 0, true
    end

    if recipe.character_ingredients then
        for _, v in pairs(recipe.character_ingredients) do
            if target_type == v.type then
                local is_catalyst = (v.amount == 0)
                local actual_needed = is_catalyst and 1 or v.amount
                local _, num_found = builder:HasCharacterIngredient(v)
                return actual_needed, num_found, is_catalyst
            end
        end
    end

    for _, v in pairs(recipe.ingredients or {}) do
        if target_type == v.type then
            local is_catalyst = (v.amount == 0)
            local actual_needed = is_catalyst and 1 or GLOBAL.RoundBiasedUp(v.amount * builder:IngredientMod())
            local _, num_found = inventory:Has(target_type, actual_needed, true)
            return actual_needed, num_found, is_catalyst
        end
    end

    local _, num_found = inventory:Has(target_type, 1, true)
    return 1, num_found, false
end

function QA.AnnounceMergedRecipe(recipe, builder, inventory, owner, specific_ingredient_type, force_all_materials)
    if not (recipe and builder and inventory) then return false end

    local qa_recipe = QA.SCHEME and QA.SCHEME.RECIPE
    local qa_const = QA.SCHEME and QA.SCHEME.CONSTRUCTION_AND_TRADE
    if not (qa_recipe and qa_recipe.FORMATS and qa_const and qa_const.FORMATS) then return false end

    local buffered = builder:IsBuildBuffered(recipe.name)
    local knows = builder:KnowsRecipe(recipe.name) or GLOBAL.CanPrototypeRecipe(recipe.level, builder:GetTechTrees())
    local can_build = builder:CanBuild(recipe.name)

    local strings_name = (recipe.nameoverride and QA.GetLocalizedName(recipe.nameoverride))
        or (recipe.name and QA.GetLocalizedName(recipe.name))
        or (recipe.product and QA.GetLocalizedName(recipe.product))

    local name = strings_name and strings_name:lower() or (LOCAL_STRINGS.UNKNOWN_NAME or tostring(recipe.name))
    name = QA.ApplyCustomName(recipe.nameoverride or recipe.name or recipe.product, name)

    local prototype, raw_tech = GetPrototype(knows, recipe, owner)
    local debug_str = string.format(DEBUG_STR.RECIPE_CODE or "[配方代码: %s]", tostring(recipe.name))
    if raw_tech and raw_tech ~= "" then
        debug_str = debug_str .. string.format(DEBUG_STR.TECH_CODE or " [科技代码: %s]", string.lower(tostring(raw_tech)))
    end

    if buffered then
        return QA.Announce(GLOBAL.subfmt(qa_recipe.FORMATS.BUFFERED, {
            ITEM = name, PROTOTYPE = prototype
        }), nil, debug_str, QA.GetStatementLoc("RECIPE", "BUFFERED"))
    end

    local and_proto_fmt = QA.GetMapping(qa_const, "WORDS", "AND_PROTOTYPE")
    local but_proto_fmt = QA.GetMapping(qa_const, "WORDS", "BUT_PROTOTYPE")
    local and_proto = (prototype ~= "" and and_proto_fmt) and GLOBAL.subfmt(and_proto_fmt, { PROTOTYPE = prototype }) or ""
    local but_proto = (prototype ~= "" and but_proto_fmt) and GLOBAL.subfmt(but_proto_fmt, { PROTOTYPE = prototype }) or ""

    if specific_ingredient_type and not force_all_materials then
        local actual_needed, num_found, is_catalyst = FindRecipeIngredient(recipe, specific_ingredient_type, builder, inventory)
        local num_missing = actual_needed - num_found
        local ingredient_name = QA.GetLocalizedName(specific_ingredient_type, specific_ingredient_type)

        if type(specific_ingredient_type) == "string" and specific_ingredient_type:sub(-9) == "_material"
            and qa_recipe.MAPPINGS and qa_recipe.MAPPINGS.DEFAULT and qa_recipe.MAPPINGS.DEFAULT.PROTOTYPER then
            ingredient_name = qa_recipe.MAPPINGS.DEFAULT.PROTOTYPER[specific_ingredient_type:upper()] or ingredient_name
        end

        local fmts = {
            RECIPE = name,
            AND_PROTOTYPE = and_proto,
            BUT_PROTOTYPE = but_proto,
        }

        if num_missing <= 0 then
            fmts.INGREDIENT = ingredient_name
            if is_catalyst and qa_const.FORMATS.CRAFT_HAVE_CATALYST then
                return QA.Announce(GLOBAL.subfmt(qa_const.FORMATS.CRAFT_HAVE_CATALYST, fmts), nil, debug_str, QA.GetStatementLoc("CONSTRUCTION_AND_TRADE", "CRAFT_HAVE_CATALYST"))
            else
                fmts.TOTAL_NUM = num_found
                fmts.REQ_NUM = actual_needed
                fmts.CRAFT_COUNT = actual_needed > 0 and math.floor(num_found / actual_needed) or 1
                return QA.Announce(GLOBAL.subfmt(qa_const.FORMATS.CRAFT_HAVE, fmts), nil, debug_str, QA.GetStatementLoc("CONSTRUCTION_AND_TRADE", "CRAFT_HAVE"))
            end
        elseif not QA.DATA.ANNOUNCE_ALL_MISSING_INGREDIENTS then
            local amount_fmt = QA.GetMapping(qa_const, "WORDS", "AMOUNT_FMT") or ("{NUM}" .. MEASURE_WORD .. "{ITEM}")
            fmts.INGREDIENT = is_catalyst and ingredient_name or GLOBAL.subfmt(amount_fmt, { NUM = num_missing, ITEM = ingredient_name })
            return QA.Announce(GLOBAL.subfmt(qa_const.FORMATS.CRAFT_NEED, fmts), nil, debug_str, QA.GetStatementLoc("CONSTRUCTION_AND_TRADE", "CRAFT_NEED"))
        end
    end

    if not force_all_materials and can_build and knows then
        return QA.Announce(GLOBAL.subfmt(qa_recipe.FORMATS.WILL_MAKE, {
            ITEM = name, PROTOTYPE = prototype
        }), nil, debug_str, QA.GetStatementLoc("RECIPE", "WILL_MAKE"))
    end

    if not force_all_materials and not QA.DATA.ANNOUNCE_ALL_MISSING_INGREDIENTS and not specific_ingredient_type then
        local fmt_key = knows and "WE_NEED" or "CAN_SOMEONE"
        return QA.Announce(GLOBAL.subfmt(qa_recipe.FORMATS[fmt_key], {
            ITEM = name, PROTOTYPE = prototype
        }), nil, debug_str, QA.GetStatementLoc("RECIPE", fmt_key))
    end

    local missing_str = GetAllMissingIngredients(recipe, builder, inventory)
    if missing_str then
        return QA.Announce(GLOBAL.subfmt(qa_const.FORMATS.CRAFT_NEED, {
            INGREDIENT = missing_str, RECIPE = name, AND_PROTOTYPE = and_proto
        }), nil, debug_str, QA.GetStatementLoc("CONSTRUCTION_AND_TRADE", "CRAFT_NEED"))
    else
        return QA.Announce(GLOBAL.subfmt(qa_const.FORMATS.CRAFT_HAVE_ALL, {
            RECIPE = name, BUT_PROTOTYPE = but_proto
        }), nil, debug_str, QA.GetStatementLoc("CONSTRUCTION_AND_TRADE", "CRAFT_HAVE_ALL"))
    end
end

--------------------------------------------------------------------------------
-- 2. 容器单次遍历统计、物品槽位与施工点宣告
--------------------------------------------------------------------------------
local TUNING = GLOBAL.TUNING or {}
local RECHARGEABLE_PREFABS = {
    wurt_swampitem_shadow = TUNING.WURT_TERRAFORMING_RECHARGE_TIME,
    wurt_swampitem_lunar  = TUNING.WURT_TERRAFORMING_RECHARGE_TIME,
    shadow_beef_bell      = TUNING.SHADOW_BEEF_BELL_REVIVE_COOLDOWN,
    pocketwatch_heal      = TUNING.POCKETWATCH_HEAL_COOLDOWN,
    pocketwatch_revive    = TUNING.POCKETWATCH_REVIVE_COOLDOWN,
    pocketwatch_warp      = TUNING.POCKETWATCH_WARP_COOLDOWN,
    pocketwatch_recall    = TUNING.POCKETWATCH_RECALL_COOLDOWN,
    pocketwatch_portal    = TUNING.POCKETWATCH_RECALL_COOLDOWN
}

local function CountItemsDual(container, target_name, target_prefab, use_alias, visited)
    if not container or visited[container] then return 0, 0 end
    visited[container] = true

    local alias_map = QA.ITEM_PREFAB_ALIAS or {}
    local prefab_count, name_count = 0, 0

    local function Accumulate(v)
        if not v then return end
        local matched = (use_alias and alias_map[v.prefab] == target_prefab)
            or (not use_alias and v.prefab == target_prefab)
        if matched then
            local s = GetStackSize(v)
            prefab_count = prefab_count + s
            if target_name == nil or GetSafeDisplayName(v) == target_name then
                name_count = name_count + s
            end
        end
    end

    if container.GetItems then
        for _, v in pairs(container:GetItems() or {}) do
            Accumulate(v)
        end
    end
    if container.GetBoatEquips then
        for _, v in pairs(container:GetBoatEquips() or {}) do
            Accumulate(v)
        end
    end
    if container.GetActiveItem then
        Accumulate(container:GetActiveItem())
    end
    if container.GetOverflowContainer then
        local overflow = container:GetOverflowContainer()
        if overflow then
            local sub_p, sub_n = CountItemsDual(overflow, target_name, target_prefab, use_alias, visited)
            prefab_count = prefab_count + sub_p
            name_count = name_count + sub_n
        end
    end

    return prefab_count, name_count
end

local function GetContainerItemCounts(container, item)
    if not (container and item) then return 0, 0 end
    local alias = QA.ITEM_PREFAB_ALIAS and QA.ITEM_PREFAB_ALIAS[item.prefab]
    if not alias and container.Has and not container.GetBoatEquips and not container:Has(item.prefab, 1) then
        return 0, 0
    end
    return CountItemsDual(container, GetSafeDisplayName(item), alias or item.prefab, alias ~= nil, {})
end

local function get_container_name(container)
    if not container then return nil end
    local name = GetSafeBasicName(container)
    local prefab = container.prefab

    if type(name) == "string" and name:find("^[ \t\r\n]*$") and prefab and prefab:find("_container") then
        local base_key = prefab:sub(1, prefab:find("_container") - 1):upper()
        name = GLOBAL.STRINGS and GLOBAL.STRINGS.NAMES and GLOBAL.STRINGS.NAMES[base_key]
    end
    return (prefab and LOCAL_STRINGS[prefab:upper()]) or (type(name) == "string" and name ~= "" and name:lower()) or nil
end

local EQUIP_SLOT_MAP = {
    HEAD = "SLOT_HEAD", HANDS = "SLOT_HANDS", BODY = "SLOT_BODY",
    BACK = "SLOT_BACK", NECK = "SLOT_NECK", BELLY = "SLOT_BELLY", MEDAL = "SLOT_MEDAL"
}

local function GetEquipSlotName(qa_scheme, equipslot)
    if not equipslot then return nil end
    local key = string.upper(tostring(equipslot))
    for k, v in pairs(GLOBAL.EQUIPSLOTS or {}) do
        if equipslot == v then
            key = k
            break
        end
    end
    return (EQUIP_SLOT_MAP[key] and QA.GetMapping(qa_scheme, "WORDS", EQUIP_SLOT_MAP[key])) or tostring(equipslot)
end

function QA.AnnounceConstructionSite(site, container_widget, slot_index)
    local site_rep = site and site.replica and site.replica.constructionsite
    if not site_rep then return false end

    local cplans = GLOBAL.CONSTRUCTION_PLANS or {}
    local plans = site_rep:GetIngredients()
        or cplans[site.prefab]
        or (site.nameoverride and cplans[site.nameoverride])
    if not plans then return false end

    local qa_const = QA.SCHEME and QA.SCHEME.CONSTRUCTION_AND_TRADE
    if not (qa_const and qa_const.FORMATS) then return false end

    local container_rep = container_widget and container_widget.inst and container_widget.inst.replica and container_widget.inst.replica.container
    local site_name = QA.GetEntityName(site, false)
    local is_trade = site:HasTag("offerconstructionsite")
        or (container_widget and container_widget.inst and container_widget.inst:HasTag("offerconstructionsite"))

    local prefix = is_trade and "TRADE_" or "CONS_"
    local debug_str = string.format(
        DEBUG_STR.SITE_CODE or "[施工点代码: %s] [容器代码: %s]",
        tostring(site.prefab),
        tostring(container_widget and container_widget.inst and container_widget.inst.prefab or DEBUG_STR.NONE or "无")
    )

    local function GetSlotCurrent(idx)
        local in_slot = container_rep and container_rep:GetItemInSlot(idx)
        local slot_cnt = in_slot and GetStackSize(in_slot) or 0
        return (site_rep:GetSlotCount(idx) or 0) + slot_cnt
    end

    if slot_index and plans[slot_index] then
        local plan = plans[slot_index]
        local missing = plan.amount - GetSlotCurrent(slot_index)
        local ing_name = QA.GetLocalizedName(plan.type, plan.type)
        local amount_fmt = QA.GetMapping(qa_const, "WORDS", "AMOUNT_FMT") or ("{NUM}" .. MEASURE_WORD .. "{ITEM}")

        if missing <= 0 then
            local fmt_name = prefix .. (qa_const.FORMATS[prefix .. "HAVE_ITEM"] and "HAVE_ITEM" or "HAVE")
            return QA.Announce(GLOBAL.subfmt(qa_const.FORMATS[fmt_name], {
                RECIPE = site_name,
                INGREDIENT = GLOBAL.subfmt(amount_fmt, { NUM = plan.amount, ITEM = ing_name })
            }), nil, debug_str, QA.GetStatementLoc("CONSTRUCTION_AND_TRADE", fmt_name))
        elseif not QA.DATA.ANNOUNCE_ALL_MISSING_INGREDIENTS then
            local fmt_name = prefix .. "NEED"
            return QA.Announce(GLOBAL.subfmt(qa_const.FORMATS[fmt_name], {
                INGREDIENT = GLOBAL.subfmt(amount_fmt, { NUM = missing, ITEM = ing_name }),
                RECIPE = site_name
            }), nil, debug_str, QA.GetStatementLoc("CONSTRUCTION_AND_TRADE", fmt_name))
        end
    end

    local missing, total_req = {}, {}
    for i, plan in ipairs(plans) do
        local current = GetSlotCurrent(i)
        local name = QA.GetLocalizedName(plan.type, plan.type)
        table.insert(total_req, plan.amount .. MEASURE_WORD .. name)
        if plan.amount - current > 0 then
            table.insert(missing, (plan.amount - current) .. MEASURE_WORD .. name)
        end
    end

    if #missing > 0 then
        local fmt_name = prefix .. "NEED"
        return QA.Announce(GLOBAL.subfmt(qa_const.FORMATS[fmt_name], {
            INGREDIENT = table.concat(missing, ", "), RECIPE = site_name
        }), nil, debug_str, QA.GetStatementLoc("CONSTRUCTION_AND_TRADE", fmt_name))
    else
        local fmt_name = prefix .. "HAVE"
        return QA.Announce(GLOBAL.subfmt(qa_const.FORMATS[fmt_name], {
            RECIPE = site_name, INGREDIENT = table.concat(total_req, ", ")
        }), nil, debug_str, QA.GetStatementLoc("CONSTRUCTION_AND_TRADE", fmt_name))
    end
end

function QA.AnnounceItem(slot, classname)
    if not slot then return false end
    if not (slot.tile and slot.tile.item) then
        return QA.AnnounceSlot(slot, classname)
    end

    local qa_item = QA.SCHEME and QA.SCHEME.ITEM
    local ThePlayer = GLOBAL.ThePlayer
    if not (qa_item and qa_item.FORMATS and ThePlayer) then return false end

    local item = slot.tile.item
    local is_player_inv = (slot.container == nil or slot.container.type == "pack" or slot.container.inst == ThePlayer)
    local container = is_player_inv and (ThePlayer.replica and ThePlayer.replica.inventory) or slot.container
    local is_external = (container ~= nil and container ~= (ThePlayer.replica and ThePlayer.replica.inventory) and container.inst ~= ThePlayer)

    local percent, percent_type
    local inv_classified = item.replica and item.replica.inventoryitem and item.replica.inventoryitem.classified
    if slot.tile.percent then
        percent = slot.tile.percent:GetString()
        percent_type = "DURABILITY"
    elseif slot.tile.hasspoilage and inv_classified and inv_classified.perish then
        percent = math.floor(inv_classified.perish:value() * (1 / .62)) .. "%"
        percent_type = "FRESHNESS"
    end

    local num_equipped_prefab, num_equipped_name = 0, 0
    local found_self_equipped = false
    local alias_map = QA.ITEM_PREFAB_ALIAS or {}
    local item_alias = alias_map[item.prefab]
    local target_prefab = item_alias or item.prefab
    local item_display_name = GetSafeDisplayName(item)

    if not is_external and ThePlayer.replica and ThePlayer.replica.inventory then
        for _, _slot in pairs(GLOBAL.EQUIPSLOTS or {}) do
            local eq = ThePlayer.replica.inventory:GetEquippedItem(_slot)
            if eq then
                if eq == item then found_self_equipped = true end
                local matched = (item_alias and alias_map[eq.prefab] == target_prefab) or (eq.prefab == target_prefab)
                if matched then
                    local s = GetStackSize(eq)
                    num_equipped_prefab = num_equipped_prefab + s
                    if GetSafeDisplayName(eq) == item_display_name then
                        num_equipped_name = num_equipped_name + s
                    end
                end
            end
        end
    end

    if classname == "equipslot" and not found_self_equipped then
        local s = GetStackSize(item)
        num_equipped_prefab = num_equipped_prefab + s
        num_equipped_name = num_equipped_name + s
    end

    local container_inst = is_external and (container.inst or (container.entity and container)) or nil
    local container_name = nil
    if container_inst then
        container_name = get_container_name(container_inst)
        if not container_name then
            local parent_ent = container_inst.entity and container_inst.entity:GetParent()
            local cb = parent_ent and parent_ent.components and parent_ent.components.constructionbuilder
            if cb and cb.constructionsite then
                container_name = get_container_name(cb.constructionsite)
            end
        end
    end

    local display_name, prefab_name, is_player_named = QA.GetEntityName(item, false)
    local inv_count_prefab, inv_count_name = GetContainerItemCounts(container, item)

    local num_found_prefab = inv_count_prefab + num_equipped_prefab
    local num_found_name = inv_count_name + num_equipped_name
    if num_found_prefab <= 0 then
        local self_stack = GetStackSize(item)
        num_found_prefab = self_stack
        num_found_name = math.max(num_found_name, self_stack)
    end

    local item_num_fmt = QA.GetMapping(qa_item, "WORDS", "ITEM_NUM")
    local fmts = {
        PRONOUN = QA.GetMapping(qa_item, "PRONOUN", "I") or "",
        NUM = num_found_prefab,
        EQUIP_NUM = num_equipped_prefab,
        ITEM = "",
        IN_CONTAINER = "",
        WITH_PERCENT = "",
        POST_STATE = "",
        SHOW_ME = "",
        ITEM_NUM = (num_equipped_prefab ~= num_found_prefab and item_num_fmt)
            and GLOBAL.subfmt(item_num_fmt, { NUM = num_found_prefab })
            or ""
    }

    if is_player_named or (num_found_prefab > num_found_name and display_name ~= prefab_name) then
        local item_name_fmt = QA.GetMapping(qa_item, "WORDS", "ITEM_NAME")
        fmts.ITEM = prefab_name
        fmts.ITEM_NAME = item_name_fmt
            and GLOBAL.subfmt(item_name_fmt, { NUM = num_found_name, NAME = display_name })
            or ""
    else
        fmts.ITEM_NAME = ""
        fmts.ITEM = display_name
    end

    if container_name then
        local in_cont_fmt = QA.GetMapping(qa_item, "WORDS", "IN_CONTAINER")
        fmts.PRONOUN = QA.GetMapping(qa_item, "PRONOUN", "WE") or fmts.PRONOUN
        fmts.IN_CONTAINER = in_cont_fmt and GLOBAL.subfmt(in_cont_fmt, { NAME = container_name }) or ""
    end

    if classname == "equipslot" then
        fmts.SLOT_CODE = tostring(slot.equipslot)
        fmts.EQUIPSLOT = tostring(slot.equipslot)
    end

    if percent then
        local pct_fmt = QA.GetMapping(qa_item, "WORDS", "WITH_PERCENT")
        if pct_fmt then
            fmts.WITH_PERCENT = GLOBAL.subfmt(pct_fmt, {
                THIS_ONE = num_found_prefab > 1 and (QA.GetMapping(qa_item, "WORDS", "THIS_ONE") or "") or "",
                PERCENT = percent,
                TYPE = QA.GetMapping(qa_item, "PERCENT_TYPE", percent_type) or ""
            })
        end
    end

    if QA.DATA.ENABLE_SPECIAL_STATE and item.prefab == "heatrock" then
        local heat_stat = QA.GetHeatrockStat(item)
        if heat_stat then
            fmts.POST_STATE = QA.GetMapping(qa_item, "HEAT_ROCK", heat_stat) or ""
        end
    end

    local recharge_netvar = inv_classified and inv_classified.recharge
    local recharge_val = recharge_netvar and recharge_netvar:value()
    local is_rechargeable = item:HasTag("rechargeable") or (recharge_val and recharge_val < 180)

    if is_rechargeable and recharge_val then
        if RECHARGEABLE_PREFABS[item.prefab] then
            local seconds = (180 - recharge_val) / 180 * RECHARGEABLE_PREFABS[item.prefab]
            if seconds <= 0 then
                fmts.POST_STATE = QA.GetMapping(qa_item, "RECHARGE", "FULL") or ""
            else
                local mins = math.modf(seconds / 60)
                local secs = math.modf(math.fmod(seconds, 60))
                local charging_fmt = QA.GetMapping(qa_item, "RECHARGE", "CHARGING")
                if charging_fmt then
                    fmts.POST_STATE = GLOBAL.subfmt(charging_fmt, {
                        TIME = (mins > 0 and (mins .. (QA.GetMapping(qa_item, "TIME", "MINUTES") or "")) or "")
                            .. secs .. (QA.GetMapping(qa_item, "TIME", "SECONDS") or "")
                    })
                end
            end
        elseif recharge_val == 180 then
            fmts.POST_STATE = QA.GetMapping(qa_item, "RECHARGE", "FULL") or ""
        else
            local pct_recharge_fmt = QA.GetMapping(qa_item, "RECHARGE", "PERCENT")
            if pct_recharge_fmt then
                fmts.POST_STATE = GLOBAL.subfmt(pct_recharge_fmt, {
                    PERCENT = math.floor((180 - recharge_val) / 180 * 100)
                })
            end
        end
    end

    local start_line = #(string.split(GetSafeBasicName(item), "\n")) + 1
    local show_me_str = QA.GetShowMeString(item, qa_item, start_line, nil, nil, 2)
    if show_me_str ~= "" then
        fmts.SHOW_ME = show_me_str
    end

    local result_str
    local fmt_loc_key = "INV_SLOT"
    if classname == "invslot" then
        result_str = GLOBAL.subfmt(qa_item.FORMATS.INV_SLOT, fmts)
    else
        local is_heavy = item:HasTag("heavy")
        local slot_pos_name = GetEquipSlotName(qa_item, slot.equipslot)
        if slot_pos_name then
            fmts.SLOT_POS = slot_pos_name
            fmts.v = slot_pos_name
            fmt_loc_key = (is_heavy and qa_item.FORMATS.EQUIP_SLOT_HEAVY_POS) and "EQUIP_SLOT_HEAVY_POS" or "EQUIP_SLOT_POS"
        else
            fmt_loc_key = (is_heavy and qa_item.FORMATS.EQUIP_SLOT_HEAVY) and "EQUIP_SLOT_HEAVY" or "EQUIP_SLOT"
        end
        result_str = GLOBAL.subfmt(qa_item.FORMATS[fmt_loc_key] or qa_item.FORMATS.EQUIP_SLOT, fmts)
    end

    local slot_name = classname == "equipslot" and tostring(slot.equipslot) or ("inv_" .. tostring(slot.num))
    local debug_txt = QA.GetContainerSlotDebugString(item, container and container.inst, slot_name, classname)
    return QA.Announce(result_str, nil, debug_txt, QA.GetStatementLoc("ITEM", fmt_loc_key))
end

local CONSTRUCTION_CONTAINERS = {
    construction_container = true,
    construction_container_1x1 = true,
    enable_shadow_rift_construction_container = true,
}

function QA.AnnounceSlot(w, classname)
    if not w then return false end
    classname = classname or (w.equipslot and "equipslot" or "invslot")
    local container = w.container or (GLOBAL.ThePlayer and GLOBAL.ThePlayer.replica and GLOBAL.ThePlayer.replica.inventory)

    if container and container.inst and (CONSTRUCTION_CONTAINERS[container.inst.prefab] or container.inst:HasTag("offerconstructionsite")) then
        local site = GLOBAL.ThePlayer and GLOBAL.ThePlayer.components and GLOBAL.ThePlayer.components.constructionbuilderuidata
            and GLOBAL.ThePlayer.components.constructionbuilderuidata:GetTarget()
        if not site and container.inst.Transform then
            local px, py, pz = container.inst.Transform:GetWorldPosition()
            if px and py and pz then
                local ents = GLOBAL.TheSim:FindEntities(px, py, pz, 4, { "constructionsite" })
                site = ents and ents[1]
            end
        end
        if site and QA.AnnounceConstructionSite(site, container, w.num) then
            return true
        end

    elseif w.tile and w.tile.item then
        return QA.AnnounceItem(w, classname)

    elseif classname == "equipslot" then
        local qa_item = QA.SCHEME and QA.SCHEME.ITEM
        if not (qa_item and qa_item.FORMATS and qa_item.FORMATS.EQUIP_SLOT_EMPTY) then return false end

        local slot_code = tostring(w.equipslot or "unknown")
        local slot_pos_name = GetEquipSlotName(qa_item, w.equipslot) or slot_code
        local debug_str = QA.GetContainerSlotDebugString(
            nil, container and container.inst, slot_code, "equipslot",
            string.format(DEBUG_STR.EQUIP_SLOT_CODE or "[装备栏位代码: %s]", slot_code)
        )

        return QA.Announce(GLOBAL.subfmt(qa_item.FORMATS.EQUIP_SLOT_EMPTY, {
            PRONOUN = QA.GetMapping(qa_item, "PRONOUN", "I") or "",
            SLOT_POS = slot_pos_name,
            v = slot_pos_name,
            SLOT_CODE = slot_code,
            EQUIPSLOT = slot_code,
            CODE = slot_code,
        }), nil, debug_str, QA.GetStatementLoc("ITEM", "EQUIP_SLOT_EMPTY"))

    elseif container and container.GetNumSlots and container.GetItems then
        local space_formats = QA.SCHEME and QA.SCHEME.SPACE and QA.SCHEME.SPACE.FORMATS
        if not space_formats then return false end

        local free_slots, total_slots = QA.GetContainerSlotStats(container)
        local inst = container.inst or (container.entity and container)
        local is_player = (inst == GLOBAL.ThePlayer)
        local is_pack = (container.type == "pack") or (inst and (inst:HasTag("INLIMBO") or inst:HasTag("inlimbo")))
        local cont_type = is_player and "PLAYER" or (is_pack and "INV" or "CONTAINER")

        local ui_code = classname == "invslot" and "inv" or tostring(classname)
        local slot_name = w.num and ("slot_" .. tostring(w.num)) or (w.equipslot and tostring(w.equipslot)) or "empty_slot"
        local debug_str = QA.GetContainerSlotDebugString(
            nil, inst, slot_name, ui_code,
            string.format(DEBUG_STR.CONTAINER_CAP or "[容器容量: %d/%d]", free_slots, total_slots)
        )

        local target_fmt = space_formats[cont_type] or space_formats.CONTAINER or space_formats.PLAYER
        if not target_fmt then return false end

        local container_name = get_container_name(inst) or (inst and inst.prefab) or LOCAL_STRINGS.DEFAULT_CONTAINER_NAME or "容器"
        return QA.Announce(GLOBAL.subfmt(target_fmt, {
            COUNT = free_slots,
            TOTAL = total_slots,
            CONTAINER_NAME = container_name,
            CONTAINER_CODE = inst and inst.prefab or "unknown"
        }), nil, debug_str, QA.GetStatementLoc("SPACE", cont_type))
    end

    return false
end

--------------------------------------------------------------------------------
-- 3. 制作栏与皮肤宣告
--------------------------------------------------------------------------------
function QA.AnnounceSkin(recipepopup)
    if not (recipepopup and recipepopup.focus and recipepopup.recipe) then return false end
    local qa_skin = QA.SCHEME and QA.SCHEME.SKIN
    if not (qa_skin and qa_skin.FORMATS) then return false end

    local skin_name = (recipepopup.skins_spinner and type(recipepopup.skins_spinner.GetItem) == "function" and recipepopup.skins_spinner.GetItem())
        or (type(recipepopup.GetItem) == "function" and recipepopup:GetItem())
    local recipe = recipepopup.recipe

    local names_tbl = GLOBAL.STRINGS and GLOBAL.STRINGS.NAMES or {}
    local upper_override = recipe.nameoverride and string.upper(recipe.nameoverride) or nil
    local upper_name = recipe.name and string.upper(recipe.name) or nil
    local upper_product = recipe.product and string.upper(recipe.product) or nil

    local item_name = (upper_override and names_tbl[upper_override])
        or (upper_name and names_tbl[upper_name])
        or (upper_product and names_tbl[upper_product])
        or recipe.name

    local prefab = recipe.product or recipe.name
    local skins_options = recipepopup.skins_options or {}
    local prefab_skins = GLOBAL.PREFAB_SKINS and GLOBAL.PREFAB_SKINS[prefab]

    if skin_name == nil then
        if #skins_options == 1 then
            local fmt_key = (not prefab_skins or #prefab_skins == 0) and "NO_SKIN" or "HAS_NO_SKIN"
            if qa_skin.FORMATS[fmt_key] then
                return QA.Announce(GLOBAL.subfmt(qa_skin.FORMATS[fmt_key], { ITEM = item_name }), nil, nil, QA.GetStatementLoc("SKIN", fmt_key))
            end
        end
        return false
    end

    if skin_name ~= item_name and qa_skin.FORMATS.DEFAULT then
        local num = math.max(0, #skins_options - 1)
        return QA.Announce(GLOBAL.subfmt(qa_skin.FORMATS.DEFAULT, {
            SKIN = GLOBAL.GetSkinName(skin_name),
            ITEM = item_name,
            NUM = num,
            TOTAL = prefab_skins and #prefab_skins or num
        }), nil, nil, QA.GetStatementLoc("SKIN", "DEFAULT"))
    end

    return false
end

function QA.AnnounceRecipePinSlot(slot, recipepopup, ingnum)
    if not (slot and slot.craftingmenu and slot.owner and slot.owner.replica) then return false end
    local recipe_state = slot.craftingmenu:GetRecipeState(slot.recipe_name)
    if not (recipe_state and recipe_state.recipe) then return false end

    local specific_ingredient_type = nil
    local recipe = recipe_state.recipe
    recipepopup = recipepopup or slot.recipe_popup

    if recipepopup then
        local ing = recipepopup.ing or {}
        if #ing == 0 and recipepopup.ingredients and recipepopup.ingredients.ingredient_widgets then
            ing = recipepopup.ingredients.ingredient_widgets
        elseif #ing == 0 and recipepopup.ingredients and recipepopup.ingredients.children then
            local first_key = next(recipepopup.ingredients.children)
            local root = first_key and recipepopup.ingredients.children[first_key]
            ing = CollectSortedChildren(root)
        end

        local focused_index = ingnum
        if not focused_index then
            for i, _ing in ipairs(ing) do
                if _ing.focus then
                    focused_index = i
                    break
                end
            end
        end
        specific_ingredient_type = GetFocusedIngredientType(recipe, focused_index)
    end

    return QA.AnnounceMergedRecipe(recipe, slot.owner.replica.builder, slot.owner.replica.inventory, slot.owner, specific_ingredient_type)
end

function QA.AnnounceRecipeGrid(grid, owner)
    if not (grid and grid.focus and grid.items and #grid.items > 0 and owner and owner.replica) then
        return false
    end
    local idx = (grid.focused_widget_index or 0) + (grid.displayed_start_index or 0)
    if grid.items[idx] and grid.items[idx].recipe then
        return QA.AnnounceMergedRecipe(grid.items[idx].recipe, owner.replica.builder, owner.replica.inventory, owner, nil)
    end
    return false
end

function QA.AnnounceRecipeCMIngredients(ingredients)
    if not (ingredients and ingredients.recipe and ingredients.owner and ingredients.owner.replica) then
        return false
    end
    local recipe = ingredients.recipe

    local focused_index = nil
    if ingredients.ingredient_widgets then
        for i, widget in ipairs(ingredients.ingredient_widgets) do
            if widget.focus then
                focused_index = i
                break
            end
        end
    elseif ingredients.children then
        local first_key = next(ingredients.children)
        local root = first_key and ingredients.children[first_key]
        for i, _ing in ipairs(CollectSortedChildren(root)) do
            if _ing.focus then
                focused_index = i
                break
            end
        end
    end

    return QA.AnnounceMergedRecipe(
        recipe,
        ingredients.owner.replica.builder,
        ingredients.owner.replica.inventory,
        ingredients.owner,
        GetFocusedIngredientType(recipe, focused_index)
    )
end