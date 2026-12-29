-- scripts/qa_meme.lua
-- 负责聊天栏与大厅表情包资源注册、消息渲染、自适应排版与悬浮放大预览

local QA = GLOBAL.NOMU_QA
if not (QA and QA.ENABLE_MEME_SYSTEM) then
    return
end

local oldNetworking_Say = GLOBAL.Networking_Say
GLOBAL.Networking_Say = function(guid, userid, name, prefab, message, colour, whisper, isemote, user_vanity)
    if type(message) == "string" and string.match(message, "%[Meme:.-%]") then
        message = message .. "\n "
    end
    if oldNetworking_Say then
        return oldNetworking_Say(guid, userid, name, prefab, message, colour, whisper, isemote, user_vanity)
    end
end

local function SafeResolvePath(path)
    if GLOBAL.resolvefilepath_soft then
        return GLOBAL.resolvefilepath_soft(path)
    end
    local ok, res = pcall(GLOBAL.resolvefilepath, path)
    return ok and res or nil
end


local MEME_PACKS = {
    { title = "杂图",     prefix = "zayu",        count = 185, atlas = "images/meme/zayu.xml" },
    { title = "菲比",     prefix = "feibi",       count = 80,  atlas = "images/meme/feibi.xml" },
    { title = "塞西莉亚", prefix = "hewu",        count = 101, atlas = "images/meme/hewu.xml" },
    { title = "柴郡",     prefix = "chaijun",     count = 160, atlas = "images/meme/chaijun.xml" },
    { title = "动图",     prefix = "gif_catmeme", count = 78,  atlas = "images/meme/gif_catmeme.xml", is_anim = true },
    { title = "塔菲",     prefix = "taff",        count = 80,  atlas = "images/meme/taff.xml" },
    { title = "月薪猫",   prefix = "yuexin",      count = 20,  atlas = "images/meme/yuexin.xml" },
    { title = "喜羊羊",   prefix = "xiyy",        count = 129, atlas = "images/meme/xiyy.xml" },
    { title = "蜜桃猫",   prefix = "mtcat",       count = 30,  atlas = "images/meme/mtcat.xml" },
    { title = "嘉然",     prefix = "jiaran",      count = 25,  atlas = "images/meme/jiaran.xml" },
    { title = "Doro",     prefix = "doro",        count = 70,  atlas = "images/meme/doro.xml" },
}

local LIST = { List_0 = {} }
local LIST_DATA = {
    List_0 = { title = "收藏", atlas = nil, prefix = nil },
}
local VALID_MEME_NAMES = {}
local Prefix_Atlas_Map = {}

table.insert(Assets, Asset("ATLAS", "images/meme/meme_icon.xml"))
table.insert(Assets, Asset("IMAGE", "images/meme/meme_icon.tex"))

for idx, pack in ipairs(MEME_PACKS) do
    local list_key = "List_" .. idx
    local items = {}

    LIST[list_key] = items
    LIST_DATA[list_key] = {
        title = pack.title,
        atlas = pack.atlas,
        prefix = pack.prefix,
    }

    if pack.prefix and pack.atlas then
        Prefix_Atlas_Map[pack.prefix] = pack.atlas
    end

    if pack.atlas then
        table.insert(Assets, Asset("ATLAS", pack.atlas))
        table.insert(Assets, Asset("IMAGE", pack.atlas:gsub("%.xml$", ".tex")))
    end

    local is_anim_pack = pack.is_anim or (pack.prefix and pack.prefix:sub(1, 4) == "gif_")
    for i = 1, pack.count do
        local name = pack.prefix .. "_" .. i
        table.insert(items, name)
        VALID_MEME_NAMES[name] = true
        if is_anim_pack then
            table.insert(Assets, Asset("ANIM", "anim/" .. name .. ".zip"))
        end
    end
end

QA.MEME_LIST = LIST
QA.MEME_LIST_DATA = LIST_DATA
QA.VALID_MEME_NAMES = VALID_MEME_NAMES
QA.Prefix_Atlas_Map = Prefix_Atlas_Map

-- 安全加载高清图集
local HD_MEMES = {}
local hd_xml_path = SafeResolvePath("images/meme/meme_hd.xml")
if hd_xml_path then
    local ok, xml_data = pcall(function()
        local file = GLOBAL.io.open(hd_xml_path, "r")
        if file then
            local content = file:read("*a")
            file:close()
            return content
        end
    end)
    if ok and xml_data then
        for meme_name in string.gmatch(xml_data, 'name="(.-)%.tex"') do
            HD_MEMES[meme_name] = true
        end
    end
    table.insert(Assets, Asset("ATLAS", "images/meme/meme_hd.xml"))
    table.insert(Assets, Asset("IMAGE", "images/meme/meme_hd.tex"))
end
QA.HD_MEMES = HD_MEMES

-- 悬浮放大预览
QA.AttachHoverZoom = function(parent_root, meme_widget, meme_name, atlas, is_anim)
    if not (parent_root and meme_widget and VALID_MEME_NAMES[meme_name]) then return nil end

    local Image = GLOBAL.require("widgets/image")
    local UIAnim = GLOBAL.require("widgets/uianim")
    local Widget = GLOBAL.require("widgets/widget")

    local dummy_tracker = parent_root:AddChild(Widget("dummy_tracker"))
    local mx, my = meme_widget:GetPosition():Get()
    dummy_tracker:SetPosition(mx + 100, my + 38)

    local is_hd = not is_anim and QA.HD_MEMES and QA.HD_MEMES[meme_name]
    local follow_task = nil
    local hover_task = nil

    local function UpdatePreviewPosition(hp)
        if not (hp and hp.inst:IsValid() and dummy_tracker.inst:IsValid()) then return end
        local w_pos = dummy_tracker:GetWorldPosition()
        if is_hd then
            hp:SetPosition(w_pos.x + 45, w_pos.y + 38, w_pos.z)
        else
            hp:SetPosition(w_pos:Get())
        end
    end

    local function HideHover()
        if follow_task then
            follow_task:Cancel()
            follow_task = nil
        end
        if meme_widget.hover_preview and meme_widget.hover_preview.inst:IsValid() then
            meme_widget.hover_preview:Kill()
        end
        meme_widget.hover_preview = nil
    end

    local function ShowHover()
        if QA.DATA and QA.DATA.DISABLE_MEME_PREVIEW then return end
        if meme_widget.hover_preview and meme_widget.hover_preview.inst:IsValid() then return end

        local top_parent = GLOBAL.TheFrontEnd and GLOBAL.TheFrontEnd.overlayroot
        if not top_parent then return end

        local ui_scale = GLOBAL.TheFrontEnd:GetHUDScale() or 1
        local hp

        if is_anim then
            hp = top_parent:AddChild(UIAnim())
            hp:GetAnimState():SetBank(meme_name)
            hp:GetAnimState():SetBuild(meme_name)
            hp:GetAnimState():PlayAnimation("idle", true)
            hp:GetAnimState():SetTime(GLOBAL.GetTime())
            hp:SetScale(1.80 * ui_scale, 1.80 * ui_scale, 1.80 * ui_scale)
        elseif is_hd then
            hp = top_parent:AddChild(Image("images/meme/meme_hd.xml", meme_name .. ".tex", meme_name .. ".tex"))
            hp:SetScale(0.80 * ui_scale, 0.80 * ui_scale, 0.80 * ui_scale)
        else
            hp = top_parent:AddChild(Image(atlas, meme_name .. ".tex", meme_name .. ".tex"))
            hp:SetScale(1.80 * ui_scale, 1.80 * ui_scale, 1.80 * ui_scale)
        end

        hp:SetClickable(false)
        hp:MoveToFront()
        UpdatePreviewPosition(hp)

        follow_task = hp.inst:DoPeriodicTask(0.03, function()
            if not (meme_widget.inst:IsValid() and dummy_tracker.inst:IsValid() and parent_root.shown) then
                HideHover()
                return
            end
            UpdatePreviewPosition(hp)
        end)

        meme_widget.hover_preview = hp
    end

    local function CleanupAll()
        HideHover()
        if hover_task then
            hover_task:Cancel()
            hover_task = nil
        end
    end

    meme_widget.inst:ListenForEvent("onremove", CleanupAll)
    dummy_tracker.inst:ListenForEvent("onremove", CleanupAll)
    meme_widget:SetOnGainFocus(function()
        meme_widget.ui_focus = true
        ShowHover()
    end)
    meme_widget:SetOnLoseFocus(function()
        meme_widget.ui_focus = false
        if not meme_widget.manual_hover then HideHover() end
    end)

    hover_task = dummy_tracker.inst:DoPeriodicTask(0.1, function()
        if not (meme_widget.inst:IsValid() and dummy_tracker.inst:IsValid()) then
            CleanupAll()
            return
        end

        if not parent_root.shown then
            if meme_widget.manual_hover then
                meme_widget.manual_hover = false
                if not meme_widget.ui_focus then HideHover() end
            end
            return
        end

        local hud = GLOBAL.ThePlayer and GLOBAL.ThePlayer.HUD
        if hud and hud.IsChatInputScreenOpen and hud:IsChatInputScreenOpen() then
            if meme_widget.manual_hover then
                meme_widget.manual_hover = false
                if not meme_widget.ui_focus then HideHover() end
            end
            return
        end

        local mouse_pos = GLOBAL.TheInput:GetScreenPosition()
        local widget_pos = meme_widget:GetWorldPosition()
        local ui_scale = (GLOBAL.TheFrontEnd and GLOBAL.TheFrontEnd:GetHUDScale()) or 1
        local threshold = 35 * ui_scale
        local dx, dy = mouse_pos.x - widget_pos.x, mouse_pos.y - widget_pos.y

        if dx * dx + dy * dy <= threshold * threshold then
            if not meme_widget.manual_hover then
                meme_widget.manual_hover = true
                ShowHover()
            end
        elseif meme_widget.manual_hover then
            meme_widget.manual_hover = false
            if not meme_widget.ui_focus then HideHover() end
        end
    end)

    return dummy_tracker
end

--------------------------------------------------------------------------------
-- 3. 聊天行与大厅聊天行表情渲染注入
--------------------------------------------------------------------------------
local function InjectMemeHover(self, is_lobby)
    local Image = GLOBAL.require("widgets/image")
    local UIAnim = GLOBAL.require("widgets/uianim")

    self.meme_alpha = self.meme_alpha or 1

    local old_SetChatData = self.SetChatData
    if old_SetChatData then
        self.SetChatData = function(w, ...)
            local ret = old_SetChatData(w, ...)
            w:UpdateMemeDisplay()
            return ret
        end
    elseif is_lobby and self.message then
        local old_SetString = self.message.SetString
        self.message.SetString = function(msg_self, str, ...)
            local ret = old_SetString and old_SetString(msg_self, str, ...)
            self:UpdateMemeDisplay()
            return ret
        end
        local old_SetTruncatedString = self.message.SetTruncatedString
        if old_SetTruncatedString then
            self.message.SetTruncatedString = function(msg_self, str, ...)
                local ret = old_SetTruncatedString(msg_self, str, ...)
                self:UpdateMemeDisplay()
                return ret
            end
        end
    end

    if not is_lobby then
        local old_UpdateAlpha = self.UpdateAlpha
        self.UpdateAlpha = function(w, alpha, ...)
            local ret = old_UpdateAlpha and old_UpdateAlpha(w, alpha, ...)
            if w.meme then
                if w.meme.isanim then
                    w.meme:GetAnimState():SetMultColour(1, 1, 1, alpha)
                else
                    w.meme:SetFadeAlpha(alpha)
                end
                w.meme_alpha = alpha
            end
            return ret
        end
    end

    self.UpdateMemeDisplay = function(w)
        if not w.root then return end

        local is_skin_announcement = not is_lobby and w.type == (GLOBAL.ChatTypes and GLOBAL.ChatTypes.SkinAnnouncement or 4)
        local str = (not is_skin_announcement and w.message and w.message.GetString) and w.message:GetString() or nil
        local meme_name = type(str) == "string" and string.match(str, "%[Meme:(.-)%]") or nil

        if meme_name and not VALID_MEME_NAMES[meme_name] then
            meme_name = nil
        end

        if w.current_meme_name == meme_name then
            if w.message then
                if meme_name then
                    w.message:Hide()
                elseif not is_skin_announcement then
                    w.message:Show()
                end
            end
            return
        end
        w.current_meme_name = meme_name

        if w.meme then w.meme:Kill(); w.meme = nil end
        if w.meme_dummy_tracker then w.meme_dummy_tracker:Kill(); w.meme_dummy_tracker = nil end

        if meme_name then
            if w.message then w.message:Hide() end

            if meme_name:sub(1, 4) == "gif_" then
                w.meme = w.root:AddChild(UIAnim())
                w.meme:GetAnimState():SetBank(meme_name)
                w.meme:GetAnimState():SetBuild(meme_name)
                w.meme:GetAnimState():PlayAnimation("idle", true)
                w.meme:GetAnimState():SetTime(GLOBAL.GetTime())
                if not is_lobby then
                    w.meme:GetAnimState():SetMultColour(1, 1, 1, w.meme_alpha)
                end
                w.meme.isanim = true
                w.meme.atlas = nil
            else
                local prefix = meme_name:match("^(.*)_%d+")
                local atlas = (prefix and Prefix_Atlas_Map[prefix]) or ("images/meme/" .. meme_name .. ".xml")
                w.meme = w.root:AddChild(Image(atlas, meme_name .. ".tex", meme_name .. ".tex"))
                if not is_lobby then
                    w.meme:SetFadeAlpha(w.meme_alpha)
                end
                w.meme.isanim = false
                w.meme.atlas = atlas
            end

            -- 自适应排版
            if is_lobby and w.message then
                local mx, my = w.message:GetPosition():Get()
                local mw = w.message:GetRegionSize() or 0
                local line_start_x = mx - mw * 0.5

                local user_w = 0
                local has_colon = false
                if w.user and (not w.user.IsVisible or w.user:IsVisible()) then
                    local user_str = (w.user.GetString and w.user:GetString()) or ""
                    if user_str ~= "" then
                        local uw = w.user.GetRegionSize and w.user:GetRegionSize() or 0
                        user_w = uw
                        has_colon = string.find(user_str, "[:：]") ~= nil
                    end
                end

                local colon_w = 0
                if w.colon and (not w.colon.IsVisible or w.colon:IsVisible()) and w.colon.GetRegionSize then
                    colon_w = w.colon:GetRegionSize() or 0
                    has_colon = true
                end

                local spacing = has_colon and 16 or 28
                local name_total_w = user_w + colon_w
                local target_left_x = (name_total_w > 0) and (line_start_x + name_total_w + spacing) or (line_start_x + 12)

                local scale = 0.35
                w.meme:SetScale(scale)

                if w.meme.isanim then
                    local anim_half_w = 24
                    if w.meme.GetAnimState and w.meme:GetAnimState().GetVisualBB then
                        local x1 = w.meme:GetAnimState():GetVisualBB()
                        if x1 and x1 < 0 then
                            anim_half_w = math.abs(x1) * scale
                        end
                    end
                    w.meme:SetPosition(target_left_x + anim_half_w, my - 12)
                else
                    local gw = (w.meme.GetSize and w.meme:GetSize()) or 0
                    local sw = (gw > 0) and gw or 140
                    w.meme:SetPosition(target_left_x + sw * scale * 0.5, my - 12)
                end

                if w.extra_line_count then
                    w.extra_line_count = w.extra_line_count + 1
                end
            else
                if w.meme.isanim then
                    w.meme:SetPosition(-268, -8)
                else
                    local mw = (w.meme.GetSize and w.meme:GetSize()) or 0
                    w.meme:SetPosition(-294 + (mw * 0.4) / 2, -8)
                end
                w.meme:SetScale(0.4)
            end

            if w.meme.isanim and type(w.meme.SetRegionSize) == "function" then
                w.meme:SetRegionSize(100, 100)
            end
            w.meme:SetClickable(true)
            w.meme_dummy_tracker = QA.AttachHoverZoom(w.root, w.meme, meme_name, w.meme.atlas, w.meme.isanim)
        else
            if w.message and not is_skin_announcement then
                w.message:Show()
            end
        end
    end

    if is_lobby and not old_SetChatData then
        self:UpdateMemeDisplay()
    end
end

AddClassPostConstruct("widgets/redux/chatline", function(self) InjectMemeHover(self, false) end)
AddClassPostConstruct("widgets/redux/lobbychatline", function(self) InjectMemeHover(self, true) end)