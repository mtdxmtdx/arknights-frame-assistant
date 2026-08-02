#Requires AutoHotkey v2.0
#SingleInstance Force

; PROTOTYPE probe: read the rendered simulator using the same rectangle and exact colors as AFA.
outputPath := A_ScriptDir "\probe_rendered_guard.out"
try FileDelete(outputPath)

hwnd := WinExist("ahk_exe Arknights.exe")
if !hwnd {
    FileAppend("error=no_Arknights_window`n", outputPath, "UTF-8")
    ExitApp 2
}

WinActivate("ahk_id " hwnd)
if !WinWaitActive("ahk_id " hwnd, , 2) {
    FileAppend("error=window_not_active`n", outputPath, "UTF-8")
    ExitApp 3
}
Sleep(100)

try oldCtx := DllCall("SetThreadDpiAwarenessContext", "ptr", -3, "ptr")
WinGetClientPos(&clientX, &clientY, &clientW, &clientH, "ahk_id " hwnd)
CoordMode("Pixel", "Screen")

left := Round(clientX + clientW * 0.0474)
right := Round(clientX + clientW * 0.1369)
top := Round(clientY + clientH * 0.0444)
bottom := Round(clientY + clientH * 0.0694)
centerX := Round((left + right) / 2)
centerY := Round((top + bottom) / 2)

grayHit := PixelSearch(&grayX, &grayY, right, bottom, left, top, 0x8c8c8c, 0)
yellowHit := PixelSearch(&yellowX, &yellowY, right, bottom, left, top, 0xd8d769, 0)
fullGrayHit := PixelSearch(&fullGrayX, &fullGrayY, clientX, clientY, clientX + clientW - 1, clientY + clientH - 1, 0x8c8c8c, 0)
centerColor := PixelGetColor(centerX, centerY)
cornerColor := PixelGetColor(left + 2, top + 2)

FileAppend(
    "hwnd=" hwnd " client=" clientX "," clientY "," clientW "," clientH "`n"
    . "guard_rect=" left "," top ".." right "," bottom "`n"
    . "guard_gray_hit=" grayHit " guard_yellow_hit=" yellowHit "`n"
    . "full_client_gray_hit=" fullGrayHit
    . (fullGrayHit ? " at=" fullGrayX "," fullGrayY : "") "`n"
    . "center_color=" Format("0x{:06X}", centerColor)
    . " corner_color=" Format("0x{:06X}", cornerColor) "`n",
    outputPath,
    "UTF-8"
)

try DllCall("SetThreadDpiAwarenessContext", "ptr", oldCtx, "ptr")
ExitApp(grayHit ? 0 : 1)
