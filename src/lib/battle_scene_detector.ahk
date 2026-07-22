; == 战斗场景安全识别 ==
; 只在启用安全模式时捕获 Arknights.exe 客户区。
; 识别失败一律按非战斗处理，不向游戏发送合成输入。
class BattleSceneDetector {
    ; 归一化参考尺寸
    static REF_WIDTH := 1280
    static REF_HEIGHT := 720

    ; 后台检测频率：10Hz
    static UPDATE_INTERVAL_MS := 100
    static CONFIRM_FRAMES := 2

    ; 暂停按钮亮度特征。ROI 和初始阈值参考公开 HUD 布局，未复制外部模板。
    static PAUSE_X := 1178
    static PAUSE_Y := 33
    static PAUSE_WIDTH := 53
    static PAUSE_HEIGHT := 39
    static PAUSE_BRIGHTNESS := 235
    static PAUSE_BRIGHT_RATIO := 0.097

    ; 顶部 HP 标志区域
    static HP_X := 440
    static HP_Y := 0
    static HP_WIDTH := 100
    static HP_HEIGHT := 35
    static HP_MIN_PIXELS := 24
    static HP_MIN_ROWS := 4
    static HP_MIN_COLUMNS := 8

    ; 顶部击杀标志区域
    static KILLS_X := 150
    static KILLS_Y := 0
    static KILLS_WIDTH := 600
    static KILLS_HEIGHT := 70
    static KILLS_BRIGHTNESS := 210
    static KILLS_MIN_PIXELS := 24
    static KILLS_MIN_ROWS := 4
    static KILLS_MIN_COLUMNS := 6
    static KILLS_MIN_COLUMN_SPAN := 20

    ; 右下费用图标区域
    static COST_X := 1160
    static COST_Y := 495
    static COST_WIDTH := 45
    static COST_HEIGHT := 45
    static COST_MIN_PIXELS := 24
    static COST_MIN_WIDTH := 8
    static COST_MIN_HEIGHT := 8

    ; 持久化运行状态
    static Started := false
    static Timer := ""
    static Confirmed := false
    static PositiveStreak := 0
    static LastPositive := false
    static LastFeatures := {pause: false, hp: false, kills: false, cost: false, semantic: 0, positive: false}

    ; 独立回放状态，不与实时检测确认状态互相污染。
    static ReplayPositiveStreak := 0
    static ReplayConfirmed := false
    static ReplayFrameCount := 0
    static ReplayDetectSamples := []
    static CaptureInProgress := false
    static CaptureReentryDetected := false
    static ReleaseWhenIdle := false

    ; 性能与失败统计
    static FrameCount := 0
    static CaptureFailures := 0
    static CaptureSamples := []
    static DetectSamples := []
    static HotkeyGuardSamples := []
    static HotkeyEndToEndSamples := []
    static MAX_SAMPLES := 256

    ; 按客户区尺寸复用 GDI 捕获表面，避免每帧分配整张像素缓冲。
    static ScreenDc := 0
    static MemoryDc := 0
    static Bitmap := 0
    static OldBitmap := 0
    static BitmapBits := 0
    static CaptureWidth := 0
    static CaptureHeight := 0
    static Pixels := ""

    ; 启动后台检测
    static Start() {
        if (this.Started)
            return
        this.Started := true
        this.Timer := ObjBindMethod(this, "OnTimer")
        SetTimer this.Timer, this.UPDATE_INTERVAL_MS
    }

    ; 停止后台检测并清理确认状态
    static Stop() {
        if (this.Timer != "")
            SetTimer this.Timer, 0
        this.Started := false
        this.Reset()
        this.ResetReplay()
        if this.CaptureInProgress
            this.ReleaseWhenIdle := true
        else {
            this.ReleaseWhenIdle := false
            this.ReleaseCaptureSurface()
        }
    }

    ; 当前缓存是否已连续确认战斗场景
    static IsConfirmed() {
        return this.Confirmed
    }

    ; 后台检测入口
    static OnTimer() {
        this.Update()
    }

    ; 更新缓存。安全模式关闭或游戏不在前台时不截图。
    static Update() {
        if !Config.IsSafeCombatHotkeysEnabled() {
            this.Reset()
            if this.CaptureInProgress
                this.ReleaseWhenIdle := true
            else {
                this.ReleaseWhenIdle := false
                this.ReleaseCaptureSurface()
            }
            return false
        }
        if !WinActive("ahk_exe Arknights.exe") {
            this.Reset()
            return false
        }
        return this.ConfirmNow()
    }

    ; 热键动作执行前的同步复核。
    ; 安全模式关闭时保持现有行为；开启时必须完成当前帧复核。
    ; expectedHwnd 非零时，截图必须来自动作触发时的同一活动窗口。
    static ConfirmNow(expectedHwnd := 0) {
        if !Config.IsSafeCombatHotkeysEnabled()
            return true

        if this.CaptureInProgress {
            this.CaptureReentryDetected := true
            this.Reset()
            return false
        }
        this.CaptureInProgress := true
        this.CaptureReentryDetected := false
        ; 捕获共享同一组 GDI 资源和连续帧状态，不允许定时器与热键线程重入。
        ; 重入调用直接失败关闭，外层调用也在 Critical 保护下完成后再释放资源。
        Critical "On"
        try {
            captureStart := A_TickCount
            frame := this.CaptureClient()
            this.RecordMetric(this.CaptureSamples, A_TickCount - captureStart)
            this.FrameCount++

            if this.CaptureReentryDetected {
                this.Reset()
                return false
            }
            if !IsObject(frame) {
                this.CaptureFailures++
                this.Reset()
                return false
            }
            if (expectedHwnd && frame.hwnd != expectedHwnd) {
                this.Reset()
                return false
            }

            detectStart := A_TickCount
            result := this.DetectFrame(frame)
            this.RecordMetric(this.DetectSamples, A_TickCount - detectStart)
            if this.CaptureReentryDetected {
                this.Reset()
                return false
            }
            this.ApplyResult(result)
            if this.CaptureReentryDetected {
                this.Reset()
                return false
            }
            return result.positive && this.Confirmed
        } finally {
            this.CaptureInProgress := false
            if this.ReleaseWhenIdle {
                this.ReleaseWhenIdle := false
                this.ReleaseCaptureSurface()
            }
            this.CaptureReentryDetected := false
            Critical "Off"
        }
    }

    ; 对已捕获帧执行纯识别，不改变确认状态。
    ; frame 至少需要包含 width、height、stride、pixels 四个字段。
    static DetectFrame(frame) {
        emptyResult := {pause: false, hp: false, kills: false, cost: false, semantic: 0, positive: false}
        if !IsObject(frame)
            return emptyResult
        if (!frame.HasProp("width") || !frame.HasProp("height") || !frame.HasProp("stride") || !frame.HasProp("pixels"))
            return emptyResult
        try {
            width := Integer(frame.width)
            height := Integer(frame.height)
            stride := Integer(frame.stride)
            pixelSize := frame.pixels.Size
        } catch {
            return emptyResult
        }
        if (width < this.REF_WIDTH / 2 || height < this.REF_HEIGHT / 2
            || stride < width * 4 || pixelSize < stride * height)
            return emptyResult

        pause := this.DetectPause(frame)
        hp := this.DetectHp(frame)
        kills := this.DetectKills(frame)
        cost := this.DetectCost(frame)
        semantic := (hp ? 1 : 0) + (kills ? 1 : 0) + (cost ? 1 : 0)
        positive := (pause && semantic >= 1) || semantic >= 2

        return {
            pause: pause,
            hp: hp,
            kills: kills,
            cost: cost,
            semantic: semantic,
            positive: positive
        }
    }

    ; 重置独立回放确认状态。
    static ResetReplay() {
        this.ReplayPositiveStreak := 0
        this.ReplayConfirmed := false
        this.ReplayFrameCount := 0
        this.ReplayDetectSamples := []
    }

    ; 将一帧送入独立回放状态机，返回特征和确认结果。
    ; 不截图、不发送输入，也不修改实时检测状态。
    static ReplayFrame(frame) {
        detectStart := A_TickCount
        result := this.DetectFrame(frame)
        this.RecordMetric(this.ReplayDetectSamples, A_TickCount - detectStart)
        this.ReplayFrameCount++
        if (result.positive)
            this.ReplayPositiveStreak++
        else
            this.ReplayPositiveStreak := 0
        this.ReplayConfirmed := this.ReplayPositiveStreak >= this.CONFIRM_FRAMES
        return {
            pause: result.pause,
            hp: result.hp,
            kills: result.kills,
            cost: result.cost,
            semantic: result.semantic,
            positive: result.positive,
            confirmed: this.ReplayConfirmed
        }
    }

    ; 获取实时捕获和回放检测指标，供调试/回放工具使用。
    static GetMetrics() {
        frames := this.FrameCount
        failures := this.CaptureFailures
        return {
            frames: frames,
            captureFailures: failures,
            captureFailureRate: frames > 0 ? failures / frames : 0,
            captureP50: this.Percentile(this.CaptureSamples, 0.50),
            captureP95: this.Percentile(this.CaptureSamples, 0.95),
            detectP50: this.Percentile(this.DetectSamples, 0.50),
            detectP95: this.Percentile(this.DetectSamples, 0.95),
            hotkeyGuardP50: this.Percentile(this.HotkeyGuardSamples, 0.50),
            hotkeyGuardP95: this.Percentile(this.HotkeyGuardSamples, 0.95),
            hotkeyEndToEndP50: this.Percentile(this.HotkeyEndToEndSamples, 0.50),
            hotkeyEndToEndP95: this.Percentile(this.HotkeyEndToEndSamples, 0.95),
            replayFrames: this.ReplayFrameCount,
            replayDetectP50: this.Percentile(this.ReplayDetectSamples, 0.50),
            replayDetectP95: this.Percentile(this.ReplayDetectSamples, 0.95),
            confirmed: this.Confirmed,
            lastFeatures: this.LastFeatures
        }
    }

    ; 记录安全模式下同步复核耗时，以及从热键触发到动作放行的端到端延迟。
    static RecordHotkeyLatency(guardValue, endToEndValue) {
        this.RecordMetric(this.HotkeyGuardSamples, guardValue)
        this.RecordMetric(this.HotkeyEndToEndSamples, endToEndValue)
    }

    ; 应用连续帧状态策略：两帧为正才确认，任意负帧立即清除。
    static ApplyResult(result) {
        this.LastFeatures := result
        this.LastPositive := result.positive
        if (result.positive)
            this.PositiveStreak++
        else
            this.PositiveStreak := 0
        this.Confirmed := this.PositiveStreak >= this.CONFIRM_FRAMES
    }

    ; 失败或离开游戏窗口时清除缓存确认。
    static Reset() {
        this.PositiveStreak := 0
        this.Confirmed := false
        this.LastPositive := false
        this.LastFeatures := {pause: false, hp: false, kills: false, cost: false, semantic: 0, positive: false}
    }

    ; 通过 HWND 捕获客户区，并在捕获期间使用每像素 DPI 感知上下文。
    ; 不回退到屏幕坐标；所有失败都返回空对象。
    static CaptureClient() {
        oldDpiContext := 0
        try oldDpiContext := DllCall("SetThreadDpiAwarenessContext", "Ptr", -3, "Ptr")
        try {
            return this.CaptureClientNative()
        } finally {
            if oldDpiContext
                try DllCall("SetThreadDpiAwarenessContext", "Ptr", oldDpiContext, "Ptr")
        }
    }

    ; PrintWindow 失败时仅尝试同一 HWND 的客户区 BitBlt。
    static CaptureClientNative() {
        hwnd := WinActive("ahk_exe Arknights.exe")
        if !hwnd
            return ""
        try {
            if (WinGetMinMax("ahk_id " hwnd) = -1)
                return ""
        } catch {
            return ""
        }

        try WinGetClientPos(&clientX, &clientY, &width, &height, "ahk_id " hwnd)
        catch
            return ""

        if (width < 640 || height < 360 || width > 7680 || height > 4320)
            return ""
        aspect := width / height
        if (aspect < 1.55 || aspect > 1.90)
            return ""

        if !this.EnsureCaptureSurface(width, height)
            return ""

        ; PrintWindow 某些窗口可能报告成功但未完整重绘目标 DC，先清空复用表面，避免沿用上一帧战斗像素。
        byteSize := width * height * 4
        DllCall("kernel32\RtlZeroMemory", "Ptr", this.BitmapBits, "UPtr", byteSize)
        captured := DllCall("user32\PrintWindow", "Ptr", hwnd, "Ptr", this.MemoryDc, "UInt", 0x3, "Int")
        if !captured {
            clientDc := DllCall("GetDC", "Ptr", hwnd, "Ptr")
            if clientDc {
                captured := DllCall(
                    "gdi32\BitBlt",
                    "Ptr", this.MemoryDc,
                    "Int", 0,
                    "Int", 0,
                    "Int", width,
                    "Int", height,
                    "Ptr", clientDc,
                    "Int", 0,
                    "Int", 0,
                    "UInt", 0x40CC0020,
                    "Int")
                DllCall("ReleaseDC", "Ptr", hwnd, "Ptr", clientDc)
            }
        }
        if !captured
            return ""
        if !DllCall("gdi32\GdiFlush", "Int")
            return ""

        DllCall("kernel32\RtlMoveMemory", "Ptr", this.Pixels.Ptr, "Ptr", this.BitmapBits, "UPtr", byteSize)
        return {
            hwnd: hwnd,
            width: width,
            height: height,
            stride: width * 4,
            pixels: this.Pixels
        }
    }

    ; 创建或复用指定尺寸的 DIB 捕获表面。
    static EnsureCaptureSurface(width, height) {
        if (this.CaptureWidth = width && this.CaptureHeight = height && IsObject(this.Pixels))
            return true

        this.ReleaseCaptureSurface()
        try {
            this.ScreenDc := DllCall("GetDC", "Ptr", 0, "Ptr")
            if !this.ScreenDc {
                this.ReleaseCaptureSurface()
                return false
            }
            this.MemoryDc := DllCall("gdi32\CreateCompatibleDC", "Ptr", this.ScreenDc, "Ptr")
            if !this.MemoryDc {
                this.ReleaseCaptureSurface()
                return false
            }

            bitmapInfo := Buffer(40, 0)
            NumPut("UInt", 40, bitmapInfo, 0)
            NumPut("Int", width, bitmapInfo, 4)
            NumPut("Int", -height, bitmapInfo, 8)
            NumPut("UShort", 1, bitmapInfo, 12)
            NumPut("UShort", 32, bitmapInfo, 14)
            NumPut("UInt", 0, bitmapInfo, 16)

            bitmapBits := 0
            this.Bitmap := DllCall(
                "gdi32\CreateDIBSection",
                "Ptr", this.ScreenDc,
                "Ptr", bitmapInfo,
                "UInt", 0,
                "Ptr*", &bitmapBits,
                "Ptr", 0,
                "UInt", 0,
                "Ptr")
            this.BitmapBits := bitmapBits
            if !this.Bitmap || !this.BitmapBits {
                this.ReleaseCaptureSurface()
                return false
            }

            this.OldBitmap := DllCall("gdi32\SelectObject", "Ptr", this.MemoryDc, "Ptr", this.Bitmap, "Ptr")
            if !this.OldBitmap {
                this.ReleaseCaptureSurface()
                return false
            }
            this.CaptureWidth := width
            this.CaptureHeight := height
            this.Pixels := Buffer(width * height * 4, 0)
            return true
        } catch {
            this.ReleaseCaptureSurface()
            return false
        }
    }

    ; 释放复用的 GDI 表面。
    static ReleaseCaptureSurface() {
        if this.OldBitmap && this.MemoryDc
            DllCall("gdi32\SelectObject", "Ptr", this.MemoryDc, "Ptr", this.OldBitmap)
        if this.Bitmap
            DllCall("gdi32\DeleteObject", "Ptr", this.Bitmap)
        if this.MemoryDc
            DllCall("gdi32\DeleteDC", "Ptr", this.MemoryDc)
        if this.ScreenDc
            DllCall("ReleaseDC", "Ptr", 0, "Ptr", this.ScreenDc)

        this.ScreenDc := 0
        this.MemoryDc := 0
        this.Bitmap := 0
        this.OldBitmap := 0
        this.BitmapBits := 0
        this.CaptureWidth := 0
        this.CaptureHeight := 0
        this.Pixels := ""
    }

    ; 暂停按钮：高亮像素占比达到参考阈值。
    static DetectPause(frame) {
        rect := this.ScaledRect(frame, this.PAUSE_X, this.PAUSE_Y, this.PAUSE_WIDTH, this.PAUSE_HEIGHT)
        brightCount := 0
        area := 0
        y := rect.top
        while (y < rect.bottom) {
            x := rect.left
            while (x < rect.right) {
                color := this.GetPixel(frame, x, y)
                if (this.Red(color) >= this.PAUSE_BRIGHTNESS
                    && this.Green(color) >= this.PAUSE_BRIGHTNESS
                    && this.Blue(color) >= this.PAUSE_BRIGHTNESS)
                    brightCount++
                area++
                x++
            }
            y++
        }
        return area > 0 && (brightCount / area >= this.PAUSE_BRIGHT_RATIO)
    }

    ; HP 标志：蓝色或红色像素形成足够大的区域。
    static DetectHp(frame) {
        rect := this.ScaledRect(frame, this.HP_X, this.HP_Y, this.HP_WIDTH, this.HP_HEIGHT)
        coloredCount := 0
        rows := Map()
        columns := Map()
        y := rect.top
        while (y < rect.bottom) {
            x := rect.left
            while (x < rect.right) {
                color := this.GetPixel(frame, x, y)
                if (this.IsBlue(color) || this.IsRed(color)) {
                    coloredCount++
                    rows[y] := true
                    columns[x] := true
                }
                x++
            }
            y++
        }
        return coloredCount >= this.ScaledAreaThreshold(frame, this.HP_MIN_PIXELS)
            && rows.Count >= this.ScaledHeightThreshold(frame, this.HP_MIN_ROWS)
            && columns.Count >= this.ScaledWidthThreshold(frame, this.HP_MIN_COLUMNS)
    }

    ; 击杀标志：顶部区域中的中性高亮 HUD 字形，要求有足够的暗背景和横向结构。
    static DetectKills(frame) {
        rect := this.ScaledRect(frame, this.KILLS_X, this.KILLS_Y, this.KILLS_WIDTH, this.KILLS_HEIGHT)
        brightCount := 0
        darkCount := 0
        rows := Map()
        columns := Map()
        y := rect.top
        while (y < rect.bottom) {
            x := rect.left
            while (x < rect.right) {
                color := this.GetPixel(frame, x, y)
                red := this.Red(color)
                green := this.Green(color)
                blue := this.Blue(color)
                luma := (red * 299 + green * 587 + blue * 114) // 1000
                if (luma <= 80)
                    darkCount++
                if (luma >= this.KILLS_BRIGHTNESS && Abs(red - green) <= 45 && Abs(green - blue) <= 45) {
                    brightCount++
                    rows[y] := true
                    columns[x] := true
                }
                x++
            }
            y++
        }

        if (brightCount < this.ScaledAreaThreshold(frame, this.KILLS_MIN_PIXELS)
            || rows.Count < this.ScaledHeightThreshold(frame, this.KILLS_MIN_ROWS)
            || columns.Count < this.ScaledWidthThreshold(frame, this.KILLS_MIN_COLUMNS))
            return false
        if (darkCount < ((rect.right - rect.left) * (rect.bottom - rect.top) * 0.35))
            return false
        return (this.MapSpan(columns) >= this.ScaledWidthThreshold(frame, this.KILLS_MIN_COLUMN_SPAN))
    }

    ; 费用图标：检测金色或青色图标的像素数量及包围范围。
    static DetectCost(frame) {
        rect := this.ScaledRect(frame, this.COST_X, this.COST_Y, this.COST_WIDTH, this.COST_HEIGHT)
        coloredCount := 0
        minX := rect.right
        maxX := rect.left
        minY := rect.bottom
        maxY := rect.top
        y := rect.top
        while (y < rect.bottom) {
            x := rect.left
            while (x < rect.right) {
                color := this.GetPixel(frame, x, y)
                if (this.IsCostColor(color)) {
                    coloredCount++
                    minX := Min(minX, x)
                    maxX := Max(maxX, x)
                    minY := Min(minY, y)
                    maxY := Max(maxY, y)
                }
                x++
            }
            y++
        }
        if (coloredCount < this.ScaledAreaThreshold(frame, this.COST_MIN_PIXELS))
            return false
        return (maxX - minX + 1) >= this.ScaledWidthThreshold(frame, this.COST_MIN_WIDTH)
            && (maxY - minY + 1) >= this.ScaledHeightThreshold(frame, this.COST_MIN_HEIGHT)
    }

    ; 蓝色 HP 像素：允许白色高光之外的饱和蓝色主体。
    static IsBlue(color) {
        red := this.Red(color)
        green := this.Green(color)
        blue := this.Blue(color)
        return blue >= 100 && blue > red + 30 && blue >= green - 10
    }

    ; 红色 HP 像素：允许不同玩法中的红色警示标志。
    static IsRed(color) {
        red := this.Red(color)
        green := this.Green(color)
        blue := this.Blue(color)
        return red >= 100 && red > blue + 30 && red >= green + 15
    }

    ; 费用图标可能呈金色或青色，两个颜色都要求有明显色差。
    static IsCostColor(color) {
        red := this.Red(color)
        green := this.Green(color)
        blue := this.Blue(color)
        gold := red >= 120 && green >= 90 && red > blue + 35 && green > blue + 15
        cyan := blue >= 120 && green >= 90 && blue > red + 25 && green > red + 10
        return gold || cyan
    }

    ; 将参考尺寸中的面积阈值缩放到当前帧，避免分辨率改变阈值严格度。
    static ScaledAreaThreshold(frame, referenceValue) {
        scaleX := frame.width / this.REF_WIDTH
        scaleY := frame.height / this.REF_HEIGHT
        return Max(1, Ceil(referenceValue * scaleX * scaleY))
    }

    ; 将参考尺寸中的宽度阈值缩放到当前帧。
    static ScaledWidthThreshold(frame, referenceValue) {
        return Max(1, Ceil(referenceValue * frame.width / this.REF_WIDTH))
    }

    ; 将参考尺寸中的高度阈值缩放到当前帧。
    static ScaledHeightThreshold(frame, referenceValue) {
        return Max(1, Ceil(referenceValue * frame.height / this.REF_HEIGHT))
    }

    ; 归一化坐标到当前客户区。
    static ScaledRect(frame, x, y, width, height) {
        left := Floor(x * frame.width / this.REF_WIDTH)
        top := Floor(y * frame.height / this.REF_HEIGHT)
        right := Ceil((x + width) * frame.width / this.REF_WIDTH)
        bottom := Ceil((y + height) * frame.height / this.REF_HEIGHT)
        left := Max(0, Min(frame.width - 1, left))
        top := Max(0, Min(frame.height - 1, top))
        right := Max(left + 1, Min(frame.width, right))
        bottom := Max(top + 1, Min(frame.height, bottom))
        return {left: left, top: top, right: right, bottom: bottom}
    }

    ; 从 32bpp BGRA top-down DIB 读取 RGB 整数。
    static GetPixel(frame, x, y) {
        offset := y * frame.stride + x * 4
        blue := NumGet(frame.pixels, offset, "UChar")
        green := NumGet(frame.pixels, offset + 1, "UChar")
        red := NumGet(frame.pixels, offset + 2, "UChar")
        return (red << 16) | (green << 8) | blue
    }

    static Red(color) {
        return (color >> 16) & 0xFF
    }

    static Green(color) {
        return (color >> 8) & 0xFF
    }

    static Blue(color) {
        return color & 0xFF
    }

    ; 计算 Map 数值键的跨度。
    static MapSpan(values) {
        if (values.Count = 0)
            return 0
        minValue := ""
        maxValue := ""
        for value, _ in values {
            if (minValue = "" || value < minValue)
                minValue := value
            if (maxValue = "" || value > maxValue)
                maxValue := value
        }
        return maxValue - minValue + 1
    }

    static RecordMetric(samples, value) {
        samples.Push(value)
        while (samples.Length > this.MAX_SAMPLES)
            samples.RemoveAt(1)
    }

    ; 小型固定窗口排序，避免引入额外依赖。
    static Percentile(samples, ratio) {
        if (samples.Length = 0)
            return 0
        ordered := []
        for _, value in samples
            ordered.Push(value)
        count := ordered.Length
        Loop (count - 1) {
            index := A_Index
            minIndex := index
            nextIndex := index + 1
            while (nextIndex <= count) {
                if (ordered[nextIndex] < ordered[minIndex])
                    minIndex := nextIndex
                nextIndex++
            }
            if (minIndex != index) {
                temp := ordered[index]
                ordered[index] := ordered[minIndex]
                ordered[minIndex] := temp
            }
        }
        target := Max(1, Min(count, Ceil(count * ratio)))
        return ordered[target]
    }
}
