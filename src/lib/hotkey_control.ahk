; == 热键控制 ==
class HotkeyController {
    ; 热键状态
    static HotkeyState := true
    
    ; 初始化热键控制器
    static Init() {
        HotkeyController._SubscribeEvents()
    }
    
    ; 内部：订阅热键事件
    static _SubscribeEvents() {
        EventBus.Subscribe("HotkeyOff", (*) => this.HotkeyOff())
        EventBus.Subscribe("UnsetSwitchKey", (*) => this.UnsetSwitchKey())
        EventBus.Subscribe("HotkeyOn", (*) => this.HotkeyOn())
        EventBus.Subscribe("SetSwitchKey", (*) => this.SetSwitchKey())
        EventBus.Subscribe("SwitchHotkey", (*) => this.SwitchHotkey())
    }

    ; 热键回调函数映射表
    static ActionCallbacks := Map(
        "PressPause", ActionPressPause,
        "ReleasePause", ActionReleasePause,
        "GameSpeed", ActionGameSpeed,
        "16ms", Action16ms,
        "33ms", Action33ms,
        "166ms", Action166ms,
        "PauseSelect", ActionPauseSelect,
        "Skill", ActionSkill,
        "Retreat", ActionRetreat,
        "OneClickSkill", ActionOneClickSkill,
        "OneClickRetreat", ActionOneClickRetreat,
        "PauseSkill", ActionPauseSkill,
        "PauseRetreat", ActionPauseRetreat,
        "AutoBeginPauseSwitch", ActionBeginPauseSwitch,
        "LButtonClick", ActionLButtonClick,
        "CeaseOperations", ActionCeaseOperations,
        "Skip", ActionSkip,
        "Back", ActionBack,
        "Harvest", ActionHarvest,
        "CollectCollectibles", ActionCollectCollectibles,
        "SwitchView", ActionSwitchView,
        "BeginPause", ActionBeginPause,
        "CheckEnemies", ActionCheckEnemies,
        "DispatchCenter", ActionDispatchCenter,
        "Freeze", ActionFreeze,
        "Refresh", ActionRefresh,
        "Upgrade", ActionUpgrade,
        "Sell", ActionSell,
        "Ready", ActionReady,
        "StrongHoldProtocolLButtonClick", ActionLButtonClick,
        "StrongHoldProtocolRetreat", ActionRetreat,
        "StrongHoldProtocolOneClickRetreat", ActionOneClickRetreat,
        "OneClickSell", ActionOneClickSell,
        "OneClickPurchase", ActionOneClickPurchase
    )

    ; 热键分组定义
    static CombatHotkeys := Map(
        "PressPause", true,
        "ReleasePause", true,
        "GameSpeed", true,
        "PauseSelect", true,
        "Skill", true,
        "Retreat", true,
        "16ms", true,
        "33ms", true,
        "166ms", true,
        "OneClickSkill", true,
        "OneClickRetreat", true,
        "PauseSkill", true,
        "PauseRetreat", true,
        "SwitchView", true,
        "BeginPause", true,
        "AutoBeginPauseSwitch", true
    )

    static QuickHotkeys := Map(
        "LButtonClick", true,
        "CeaseOperations", true,
        "Skip", true,
        "Back", true,
        "Harvest", true,
        "CollectCollectibles", true
    )

    static StrongHoldHotkeys := Map(
        "CheckEnemies", true,
        "DispatchCenter", true,
        "Freeze", true,
        "Refresh", true,
        "Upgrade", true,
        "Sell", true,
        "Ready", true,
        "StrongHoldProtocolLButtonClick", true,
        "StrongHoldProtocolRetreat", true,
        "StrongHoldProtocolOneClickRetreat", true,
        "OneClickSell", true,
        "OneClickPurchase", true
    )

    ; 持久化 HotIf 上下文。注销热键时必须使用同一个函数对象。
    static WindowContext := (*) => WinActive("ahk_exe Arknights.exe")
    static CombatContext := (*) => WinActive("ahk_exe Arknights.exe") && (!Config.IsSafeCombatHotkeysEnabled() || BattleSceneDetector.IsConfirmed())

    ; 已激活热键注册记录：注册键名、动作名和 HotIf 上下文
    static ActiveHotkeys := Map()
    static NextRegistrationId := 0

    ; 已激活启用/禁用热键快捷键
    static ActiveSwitchHotkey := ""
    static ActiveSwitchContext := ""

    ; 启用热键
    static HotkeyOn(*) {
        this.HotkeyOff()
        for keyVar, _ in Constants.KeyNames {
            this.EnableHotkey(keyVar)
        }
    }

    ; 禁用热键
    static HotkeyOff(*) {
        for _, registration in this.ActiveHotkeys
            this.DisableRegistration(registration)
        HotkeyController.ActiveHotkeys := Map()
    }

    ; 启用指定组的热键
    static EnableGroup(groupMap) {
        for keyVar, _ in groupMap {
            this.EnableHotkey(keyVar)
        }
    }

    ; 禁用指定组的热键
    static DisableGroup(groupMap) {
        toDelete := []
        for registrationId, registration in this.ActiveHotkeys {
            if groupMap.Has(registration.keyVar) {
                this.DisableRegistration(registration)
                toDelete.Push(registrationId)
            }
        }
        index := toDelete.Length
        while (index >= 1) {
            this.ActiveHotkeys.Delete(toDelete[index])
            index--
        }
    }

    ; 注册单个配置热键
    static EnableHotkey(keyVar) {
        if !this.ActionCallbacks.Has(keyVar)
            return

        hotkeyValue := Config.GetHotkey(keyVar)
        if (hotkeyValue = "")
            return

        callback := this.GetCallback(keyVar, this.ActionCallbacks[keyVar])
        registrationValue := hotkeyValue
        if (keyVar == "ReleasePause" && !InStr(hotkeyValue, "Wheel"))
            registrationValue .= " Up"

        if !(hotkeyValue ~= GameKeys.GetInterceptPattern())
            registrationValue := "~" registrationValue

        context := this.GetContext(keyVar)
        HotIf(context)
        Hotkey(registrationValue, callback, "On")
        HotIf

        this.NextRegistrationId++
        this.ActiveHotkeys[this.NextRegistrationId] := {
            keyVar: keyVar,
            hotkey: registrationValue,
            context: context
        }
    }

    ; 动作包装器：HotIf 使用缓存，动作执行前再同步复核一帧。
    static GetCallback(keyVar, callback) {
        ; 该切换动作只修改 AFA 配置，不向游戏发送合成输入。
        if (keyVar == "AutoBeginPauseSwitch")
            return callback
        return ObjBindMethod(this, "RunGuardedAction", callback)
    }

    static RunGuardedAction(callback, thisHotkey := "") {
        ; A_TimeSinceThisHotkey 补入回调启动前的 HotIf、调度和 Critical 等待时间。
        triggerDelay := (thisHotkey != "") ? Max(0, A_TimeSinceThisHotkey) : 0
        guardStart := A_TickCount
        safeCombat := Config.IsSafeCombatHotkeysEnabled()
        if safeCombat {
            try {
                expectedHwnd := WinActive("ahk_exe Arknights.exe")
                if !expectedHwnd
                    return
                if !BattleSceneDetector.ConfirmNow(expectedHwnd)
                    return
                if (WinActive("ahk_exe Arknights.exe") != expectedHwnd)
                    return
            } finally {
                guardLatency := A_TickCount - guardStart
                endToEndLatency := triggerDelay + guardLatency
                BattleSceneDetector.RecordHotkeyLatency(guardLatency, endToEndLatency)
            }
        }
        callback(thisHotkey)
    }

    ; 按动作类型选择 HotIf 上下文。
    static GetContext(keyVar) {
        if (keyVar == "AutoBeginPauseSwitch")
            return this.WindowContext
        return this.CombatContext
    }

    ; 使用注册时保存的函数对象注销热键。
    static DisableRegistration(registration) {
        try {
            HotIf(registration.context)
            Hotkey(registration.hotkey, , "Off")
        } finally {
            HotIf
        }
    }

    ; 根据标签页启用对应热键组
    static EnableByTab(tabName) {
        this.HotkeyOff()  ; 先禁用所有热键
        if (tabName = "keyBind" || tabName = "quick") {
            this.EnableGroup(this.CombatHotkeys)
            this.EnableGroup(this.QuickHotkeys)
        }
        else if (tabName = "strongHoldProtocol") {
            this.EnableGroup(this.StrongHoldHotkeys)
        }
    }

    ; 切换热键启用/禁用
    static SwitchHotkey() {
        if(HotkeyController.HotkeyState == true) {
            HotkeyController.HotkeyOff()
            HotkeyController.HotkeyState := false
            GuiManager.IsOnStrongHoldProtocol := false
            TrayTip
            TrayTip("热键已禁用", "AFA")
            A_IconTip := "AFA`n热键已禁用"
            return
        }
        if(HotkeyController.HotkeyState == false) {
            HotkeyController.HotkeyState := true
            ; 根据最后选中的标签页启用对应热键组
            HotkeyController.EnableByTab(GuiManager.LastActiveTab)
            if (GuiManager.LastActiveTab == "strongHoldProtocol")
                GuiManager.IsOnStrongHoldProtocol := true
            TrayTip
            TrayTip("热键已启用", "AFA")
            A_IconTip := "AFA`n热键已启用"
            return
        }
    }

    ; 设置热键启用/禁用快捷键
    static SetSwitchKey() {
        this.UnsetSwitchKey()
        switchKey := Config.GetCustom("SwitchHotkey")
        if (switchKey != "") {
            HotIf(this.WindowContext)
            Hotkey(switchKey, this.SwitchHotkey, "On")
            HotIf
            this.ActiveSwitchHotkey := switchKey
            this.ActiveSwitchContext := this.WindowContext
        }
        if (switchKey == "") {
            A_TrayMenu.Rename("2&", "启用/禁用热键")
            return
        }
        A_TrayMenu.Rename("2&", "启用/禁用热键(" KeyBinder.VirtualNewkeyFormat(switchKey) ")")
    }
    ; 解除设置热键启用/禁用快捷键
    static UnsetSwitchKey() {
        switchKey := this.ActiveSwitchHotkey
        context := this.ActiveSwitchContext
        if (switchKey != "" && context != "") {
            try {
                HotIf(context)
                Hotkey(switchKey, , "Off")
            } finally {
                HotIf
            }
        }
        this.ActiveSwitchHotkey := ""
        this.ActiveSwitchContext := ""
        A_TrayMenu.Rename("2&", "启用/禁用热键")
    }
}
; 初始化热键控制器
HotkeyController.Init()
