#Requires AutoHotkey v2.0
#SingleInstance Force

; PROTOTYPE — validates AFA's pixel-guard state transitions against a fake Arknights.exe window.

global ClientW := 1280
global ClientH := 720
global ResolutionPresets := Map(
    "960 × 540", [960, 540],
    "1280 × 720", [1280, 720],
    "1600 × 900", [1600, 900],
    "1920 × 1080", [1920, 1080],
    "2560 × 1440", [2560, 1440]
)
global CurrentMode := "exact_gray"
global AutoStage := "manual"
global AutoFinalMode := ""
global EscDownCount := 0
global KeyDownCount := 0
global LastKey := "(none)"

global SimGui := Gui("-Resize -MaximizeBox", "AFA Level Guard Simulator — PROTOTYPE")
SimGui.BackColor := "20242A"
SimGui.SetFont("s10", "Segoe UI")
SimGui.OnEvent("Close", (*) => ExitApp())

; Production guard rectangle for a 1280x720 client: X 4.74%-13.69%, Y 4.44%-6.94%.
global TargetExactGray := SimGui.AddProgress("x55 y27 w130 h28 c8C8C8C Background8C8C8C", 100)
global TargetNearGray := SimGui.AddProgress("x55 y27 w130 h28 c8C8C8D Background8C8C8D Hidden", 100)
global TargetExactYellow := SimGui.AddProgress("x55 y27 w130 h28 cD8D769 BackgroundD8D769 Hidden", 100)
global TargetNearYellow := SimGui.AddProgress("x55 y27 w130 h28 cD8D768 BackgroundD8D768 Hidden", 100)

; Production speed-button scan rectangle: X 84.50%-88.07%, Y 7.13%-8.70%.
global SpeedWhite := SimGui.AddProgress("x1060 y42 w100 h32 cFFFFFF BackgroundFFFFFF", 100)

; Solid stage background plus enlarged Loading fixtures. Progress controls render deterministic pixel colors.
global StageBlackBackground := SimGui.AddProgress("x0 y0 w1280 h720 c000000 Background000000 Hidden", 100)
global LoadingLine1 := SimGui.AddProgress("x1000 y676 w270 h20 cFFFFFF BackgroundFFFFFF Hidden", 100)
global LoadingLine2 := SimGui.AddProgress("x560 y676 w160 h20 cFFFFFF BackgroundFFFFFF Hidden", 100)
global LoadingLine3 := SimGui.AddProgress("x480 y365 w320 h24 cFFFFFF BackgroundFFFFFF Hidden", 100)

global Header := SimGui.AddText("x240 y22 w800 h28 cFFFFFF", "PROTOTYPE — 假 Arknights.exe")
Header.SetFont("s16 bold")
global Explanation := SimGui.AddText("x240 y58 w800 h48 cB8C2CC", "左上角色块是 IsInLevel() 的守卫区域；右上白块是自动暂停的倍速按钮区域。`n让本窗口保持活动，然后触发 AFA 热键。")
global StateView := SimGui.AddText("x240 y125 w800 h315 cFFFFFF Background303640")
StateView.SetFont("s11", "Consolas")

global ResolutionLabel := SimGui.AddText("x60 y554 w100 h24 cFFFFFF", "客户区分辨率")
global ResolutionChoice := SimGui.AddDropDownList("x170 y548 w160", ["960 × 540", "1280 × 720", "1600 × 900", "1920 × 1080", "2560 × 1440"])
ResolutionChoice.Choose(2)
global BtnApplyResolution := SimGui.AddButton("x340 y548 w120 h28", "应用分辨率")

global BtnExactGray := SimGui.AddButton("x60 y600 w140 h32", "精确灰色")
global BtnNearGray := SimGui.AddButton("x210 y600 w140 h32", "灰色偏 1")
global BtnExactYellow := SimGui.AddButton("x360 y600 w140 h32", "精确黄色")
global BtnNearYellow := SimGui.AddButton("x510 y600 w140 h32", "黄色偏 1")
global BtnAbsent := SimGui.AddButton("x660 y600 w140 h32", "无目标色")
global BtnReset := SimGui.AddButton("x810 y600 w140 h32", "清零计数")

global BtnAutoExact := SimGui.AddButton("x270 y652 w290 h36", "自动序列：精确灰色")
global BtnAutoNear := SimGui.AddButton("x590 y652 w290 h36", "自动序列：灰色偏 1")

global UiControls := [
    Header, Explanation, StateView,
    ResolutionLabel, ResolutionChoice, BtnApplyResolution,
    BtnExactGray, BtnNearGray, BtnExactYellow, BtnNearYellow, BtnAbsent, BtnReset,
    BtnAutoExact, BtnAutoNear
]

; Every entry stores a control and its rectangle in the 1280x720 reference layout.
global ScaledControls := [
    [TargetExactGray, 55, 27, 130, 28],
    [TargetNearGray, 55, 27, 130, 28],
    [TargetExactYellow, 55, 27, 130, 28],
    [TargetNearYellow, 55, 27, 130, 28],
    [SpeedWhite, 1060, 42, 100, 32],
    [StageBlackBackground, 0, 0, 1280, 720],
    [LoadingLine1, 1000, 676, 270, 20],
    [LoadingLine2, 560, 676, 160, 20],
    [LoadingLine3, 480, 365, 320, 24],
    [Header, 240, 22, 800, 28],
    [Explanation, 240, 58, 800, 48],
    [StateView, 240, 125, 800, 315],
    [ResolutionLabel, 60, 554, 100, 24],
    [ResolutionChoice, 170, 548, 160, 120],
    [BtnApplyResolution, 340, 548, 120, 28],
    [BtnExactGray, 60, 600, 140, 32],
    [BtnNearGray, 210, 600, 140, 32],
    [BtnExactYellow, 360, 600, 140, 32],
    [BtnNearYellow, 510, 600, 140, 32],
    [BtnAbsent, 660, 600, 140, 32],
    [BtnReset, 810, 600, 140, 32],
    [BtnAutoExact, 270, 652, 290, 36],
    [BtnAutoNear, 590, 652, 290, 36]
]

BtnApplyResolution.OnEvent("Click", ApplySelectedResolution)
BtnExactGray.OnEvent("Click", (*) => SetMode("exact_gray"))
BtnNearGray.OnEvent("Click", (*) => SetMode("near_gray"))
BtnExactYellow.OnEvent("Click", (*) => SetMode("exact_yellow"))
BtnNearYellow.OnEvent("Click", (*) => SetMode("near_yellow"))
BtnAbsent.OnEvent("Click", (*) => SetMode("absent"))
BtnReset.OnEvent("Click", ResetCounts)
BtnAutoExact.OnEvent("Click", (*) => StartAutoSequence("exact_gray"))
BtnAutoNear.OnEvent("Click", (*) => StartAutoSequence("near_gray"))

OnMessage(0x0100, ObserveKeyDown)

SimGui.Show("w1280 h720")
SetMode("exact_gray")

ApplySelectedResolution(*) {
    global ResolutionChoice, ResolutionPresets
    size := ResolutionPresets[ResolutionChoice.Text]
    SetClientResolution(size[1], size[2])
}

SetClientResolution(width, height) {
    global ClientW := width, ClientH := height, CurrentMode
    SimGui.Show("w" width " h" height)
    ApplyScaledLayout()
    SetMode(CurrentMode, false)
    WinRedraw("ahk_id " SimGui.Hwnd)
}

ApplyScaledLayout() {
    global ClientW, ClientH, ScaledControls
    scaleX := ClientW / 1280
    scaleY := ClientH / 720
    for item in ScaledControls {
        item[1].Move(
            Round(item[2] * scaleX),
            Round(item[3] * scaleY),
            Max(1, Round(item[4] * scaleX)),
            Max(1, Round(item[5] * scaleY))
        )
    }
}

SetMode(mode, markManual := true) {
    global CurrentMode, AutoStage
    CurrentMode := mode
    if markManual
        AutoStage := "manual"
    HideTargets()
    if (mode = "exact_gray")
        TargetExactGray.Visible := true
    else if (mode = "near_gray")
        TargetNearGray.Visible := true
    else if (mode = "exact_yellow")
        TargetExactYellow.Visible := true
    else if (mode = "near_yellow")
        TargetNearYellow.Visible := true
    SpeedWhite.Visible := true
    UpdateState()
}

HideTargets() {
    TargetExactGray.Visible := false
    TargetNearGray.Visible := false
    TargetExactYellow.Visible := false
    TargetNearYellow.Visible := false
}

ResetCounts(*) {
    global EscDownCount := 0, KeyDownCount := 0, LastKey := "(none)"
    UpdateState()
}

StartAutoSequence(finalMode) {
    global AutoFinalMode := finalMode, AutoStage := "black"
    SetTimer(ShowLoading, 0)
    SetTimer(ShowBattle, 0)
    HideTargets()
    SpeedWhite.Visible := false
    LoadingLine1.Visible := false
    LoadingLine2.Visible := false
    LoadingLine3.Visible := false
    SetUiVisible(false)
    StageBlackBackground.Visible := true
    WinRedraw("ahk_id " SimGui.Hwnd)
    SetTimer(ShowLoading, -2000)
    SetTimer(ShowBattle, -4000)
}

ShowLoading() {
    global AutoStage := "loading-white"
    LoadingLine1.Visible := true
    LoadingLine2.Visible := true
    LoadingLine3.Visible := true
}

ShowBattle() {
    global AutoStage, AutoFinalMode
    LoadingLine1.Visible := false
    LoadingLine2.Visible := false
    LoadingLine3.Visible := false
    StageBlackBackground.Visible := false
    SetUiVisible(true)
    AutoStage := "battle-" AutoFinalMode
    SetMode(AutoFinalMode, false)
    WinRedraw("ahk_id " SimGui.Hwnd)
}

SetUiVisible(visible) {
    for ctrl in UiControls
        ctrl.Visible := visible
}

ObserveKeyDown(wParam, lParam, msg, hwnd) {
    global EscDownCount, KeyDownCount, LastKey
    if !(hwnd = SimGui.Hwnd || DllCall("IsChild", "ptr", SimGui.Hwnd, "ptr", hwnd))
        return
    KeyDownCount++
    LastKey := GetKeyName("vk" Format("{:X}", wParam))
    if (wParam = 0x1B)
        EscDownCount++
    UpdateState()
}

UpdateState() {
    global ClientW, ClientH, CurrentMode, AutoStage, AutoFinalMode, EscDownCount, KeyDownCount, LastKey
    expected := ExpectedGuardResult()
    targetColor := CurrentTargetColor()
    guardLeft := Round(ClientW * 0.0474)
    guardRight := Round(ClientW * 0.1369)
    guardTop := Round(ClientH * 0.0444)
    guardBottom := Round(ClientH * 0.0694)
    StateView.Text := (
        "process_name       = Arknights.exe`n"
        . "client_size         = " ClientW "x" ClientH "`n"
        . "guard_rect          = x" guardLeft ".." guardRight ", y" guardTop ".." guardBottom "`n"
        . "mode                = " CurrentMode "`n"
        . "target_color        = " targetColor "`n"
        . "expected_guard      = " expected "`n"
        . "auto_stage          = " AutoStage "`n"
        . "auto_final_mode     = " (AutoFinalMode = "" ? "(none)" : AutoFinalMode) "`n"
        . "received_key_down   = " KeyDownCount "`n"
        . "received_ESC_down   = " EscDownCount "`n"
        . "last_key            = " LastKey "`n`n"
        . "判读：守卫放行后，按下暂停/过帧通常会让 ESC 计数增加；`n"
        . "守卫拦截时，只会看到原热键被透传。"
    )
}

ExpectedGuardResult() {
    global CurrentMode
    if (CurrentMode = "exact_gray" || CurrentMode = "exact_yellow")
        return "PASS"
    return "BLOCK"
}

CurrentTargetColor() {
    global CurrentMode
    if (CurrentMode = "exact_gray")
        return "0x8C8C8C"
    if (CurrentMode = "near_gray")
        return "0x8C8C8D"
    if (CurrentMode = "exact_yellow")
        return "0xD8D769"
    if (CurrentMode = "near_yellow")
        return "0xD8D768"
    return "(absent)"
}
