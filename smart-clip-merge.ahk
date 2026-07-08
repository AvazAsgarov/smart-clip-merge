#Requires AutoHotkey v2.0
#SingleInstance Force

/*
================================================================================
    smart-clip-merge.ahk
    
    A smart clipboard utility for AI-assisted development.
    Groups copied text and images within a sliding time window and pastes them
    sequentially when pasting (Ctrl+V) inside Claude Desktop, VS Code, and Antigravity.
    
    GitHub: https://github.com/avaza/smart-clip-merge
================================================================================
*/

; --- Configuration Settings ---
global TimeThreshold := 50000   ; Time window in milliseconds (50 seconds)
global TextSeparator := "`n`n"  ; Separator used between consecutive text blocks (blank line)
global TextPasteDelay := 150    ; Delay (ms) after pasting text to allow the app to process
global ImagePasteDelay := 450   ; Delay (ms) after pasting images/files to allow the app to upload

; --- Internal State Variables ---
global ClipHistory := []
global LastCopyTime := 0
global IsScriptChanging := false

; --- User Interaction Monitoring ---
global LastUserCopyTime := 0
global LastUserScreenshotTime := 0
global LastUserRightClickTime := 0
global LastUserLeftClickTime := 0

; Keyboard Copy Shortcuts (Ctrl+C, Ctrl+X, Ctrl+Insert, Shift+Delete)
~^c::
~^x::
~^Insert::
~+Delete:: {
    global LastUserCopyTime
    LastUserCopyTime := A_TickCount
}

; Screenshot Shortcuts (PrintScreen, Alt+PrintScreen, Win+Shift+S)
~PrintScreen::
~!PrintScreen::
~#+s:: {
    global LastUserScreenshotTime
    LastUserScreenshotTime := A_TickCount
}

; Mouse Clicks (Context menu copy actions & UI button clicks)
~RButton:: {
    global LastUserRightClickTime
    LastUserRightClickTime := A_TickCount
}
~LButton:: {
    global LastUserLeftClickTime
    LastUserLeftClickTime := A_TickCount
}

; --- Startup & System Tray Configuration ---
TraySetIcon("shell32.dll", 261) ; Set tray icon to a clipboard icon
A_IconTip := "smart-clip-merge"

; Registry key path for Windows Startup
global StartupRegKey := "HKCU\Software\Microsoft\Windows\CurrentVersion\Run"
global StartupValueName := "smart-clip-merge"

; Configure Tray Menu
A_TrayMenu.Delete() ; Clear default Windows tray items
A_TrayMenu.Add("smart-clip-merge (Running)", (*) => {})
A_TrayMenu.Disable("smart-clip-merge (Running)")
A_TrayMenu.Add() ; Add separator
A_TrayMenu.Add("Run at Startup", ToggleStartup)
A_TrayMenu.Add() ; Add separator
A_TrayMenu.Add("Reload Script", (*) => Reload())
A_TrayMenu.Add("Exit", (*) => ExitApp())

ConfigureStartupMenu()

/**
 * Checks the registry status for Startup and registers the script automatically on first run.
 */
ConfigureStartupMenu() {
    global StartupRegKey, StartupValueName
    startupVal := ""
    try {
        startupVal := RegRead(StartupRegKey, StartupValueName)
    }
    
    if (startupVal == "") {
        ; Write to registry by default so it runs automatically at boot out-of-the-box
        try {
            RegWrite('"' A_ScriptFullPath '"', "REG_SZ", StartupRegKey, StartupValueName)
            A_TrayMenu.Check("Run at Startup")
        }
    } else {
        ; If path changed, update it. Always keep menu checked.
        if (startupVal != '"' A_ScriptFullPath '"') {
            try {
                RegWrite('"' A_ScriptFullPath '"', "REG_SZ", StartupRegKey, StartupValueName)
            }
        }
        A_TrayMenu.Check("Run at Startup")
    }
}

/**
 * Toggles the startup registry key when clicked in the tray menu.
 */
ToggleStartup(ItemName, ItemPos, MyMenu) {
    global StartupRegKey, StartupValueName
    try {
        ; If key exists, delete it (toggle off)
        RegRead(StartupRegKey, StartupValueName)
        RegDelete(StartupRegKey, StartupValueName)
        MyMenu.Uncheck(ItemName)
    } catch {
        ; If key doesn't exist, create it (toggle on)
        RegWrite('"' A_ScriptFullPath '"', "REG_SZ", StartupRegKey, StartupValueName)
        MyMenu.Check(ItemName)
    }
}


; Register the clipboard change monitor
OnClipboardChange ClipChanged

/**
 * Event handler triggered when the system clipboard changes.
 * Determines if the clipboard update was initiated by a user action or background process.
 * @param Type 0 = Empty, 1 = Text, 2 = Binary (Images, files, formatted text)
 */
ClipChanged(Type) {
    global IsScriptChanging, ClipHistory, LastCopyTime, TimeThreshold
    global LastUserCopyTime, LastUserScreenshotTime, LastUserRightClickTime, LastUserLeftClickTime
    
    ; Ignore changes triggered by the script itself during paste operations
    if (IsScriptChanging)
        return
        
    currentTime := A_TickCount
    elapsed := currentTime - LastCopyTime
    
    ; Calculate elapsed times since user copy/interaction events
    elapsedCopy := currentTime - LastUserCopyTime
    elapsedScreenshot := currentTime - LastUserScreenshotTime
    elapsedRightClick := currentTime - LastUserRightClickTime
    elapsedLeftClick := currentTime - LastUserLeftClickTime
    
    ; If the sliding time window has elapsed, flush the previous group
    if (ClipHistory.Length > 0 && elapsed > TimeThreshold) {
        ClipHistory := []
    }
    
    ; Extract and store the data based on clipboard content type
    if (Type == 1) {
        clipData := A_Clipboard
        
        ; Detect if the copied text is a Windows file path (e.g. C:\path or \\server)
        isFilePath := (RegExMatch(clipData, "^[A-Za-z]:\\") || RegExMatch(clipData, "^\\\\")) && !InStr(clipData, "`n")
        
        if (isFilePath) {
            ; File paths are ONLY allowed if explicitly copied via hotkey (Ctrl+C, etc.)
            ; Discards silent background updates like Snipping Tool recording paths
            if (elapsedCopy > 1500) {
                return
            }
        } else {
            ; Normal text is allowed if copied via hotkey OR if a mouse click occurred recently (e.g. web "Copy Code" button)
            if (elapsedCopy > 1500 && elapsedLeftClick > 2000) {
                return
            }
        }
    } else if (Type == 2) {
        clipData := ClipboardAll()
        
        ; Binary data (images/files) is only allowed if user copied via hotkey, screenshot, or right-click menu
        ; Discards automatic background file updates (like Snipping Tool recording file drops)
        if (elapsedCopy > 1500 && elapsedScreenshot > 15000 && elapsedRightClick > 5000) {
            return
        }
    } else {
        return ; Ignore empty or unsupported formats
    }
    
    ; Prevent duplicate/conflict items from rapid consecutive system updates (e.g. double triggers, Excel formats)
    if (ClipHistory.Length > 0) {
        lastIndex := ClipHistory.Length
        lastItem := ClipHistory[lastIndex]
        
        ; If updates occur within a short interval (< 350ms), they are part of the same clipboard update transaction
        if (elapsed < 350) {
            if (Type == 2 && lastItem.type == 1) {
                ; Replace text representation (like file path) with the richer binary format (the actual file/image)
                ClipHistory[lastIndex] := { type: Type, data: clipData, time: currentTime }
                LastCopyTime := currentTime
                return
            }
            if (Type == 1 && lastItem.type == 2) {
                ; Ignore text (path) representation since we already captured the richer binary file/image
                return
            }
            if (Type == 1 && lastItem.type == 1) {
                ; If both are text and identical, discard. Otherwise, keep the latest version.
                if (clipData == lastItem.data) {
                    return
                }
                ClipHistory[lastIndex] := { type: Type, data: clipData, time: currentTime }
                LastCopyTime := currentTime
                return
            }
            if (Type == 2 && lastItem.type == 2) {
                ; If both are binary and identical (e.g. duplicate screenshots), discard.
                if (BuffersAreEqual(clipData, lastItem.data)) {
                    return
                }
                ; Otherwise, replace last binary with new binary
                ClipHistory[lastIndex] := { type: Type, data: clipData, time: currentTime }
                LastCopyTime := currentTime
                return
            }
        } else {
            ; Outside the rapid transaction window, still prevent consecutive identical duplicates
            if (Type == 1 && lastItem.type == 1 && clipData == lastItem.data) {
                return
            }
            if (Type == 2 && lastItem.type == 2 && BuffersAreEqual(clipData, lastItem.data)) {
                return
            }
        }
    }
    
    ; Add the new item to our sliding window queue
    ClipHistory.Push({ type: Type, data: clipData, time: currentTime })
    LastCopyTime := currentTime
}

/**
 * Compares two binary buffers (like ClipboardAll data) for byte-for-byte equality.
 * @param buf1 First buffer object.
 * @param buf2 Second buffer object.
 * @returns {Boolean} True if identical, False otherwise.
 */
BuffersAreEqual(buf1, buf2) {
    if (buf1.Size != buf2.Size)
        return false
    return DllCall("Ntdll.dll\RtlCompareMemory", "Ptr", buf1.Ptr, "Ptr", buf2.Ptr, "UPtr", buf1.Size, "UPtr") == buf1.Size
}

; --- Context-Specific Hotkey (Only intercepts Ctrl+V in target AI/Code applications) ---
#HotIf WinActive("ahk_exe Claude.exe") || WinActive("ahk_exe Code.exe") || WinActive("ahk_exe Antigravity.exe")
$^+v:: {
    global ClipHistory, IsScriptChanging, TextSeparator, TextPasteDelay, ImagePasteDelay
    
    ; If there is only 0 or 1 item in the queue, fallback to default paste behavior
    if (ClipHistory.Length <= 1) {
        Send "^v"
        return
    }
    
    ; Start the group pasting process
    IsScriptChanging := true
    
    try {
        ; Backup the current clipboard state to restore it later
        originalClip := ClipboardAll()
        
        ; Process the queue to merge consecutive text blocks together
        pasteQueue := []
        currentText := ""
        
        for item in ClipHistory {
            if (item.type == 1) {
                if (currentText != "") {
                    currentText .= TextSeparator . item.data
                } else {
                    currentText := item.data
                }
            } else {
                ; If we have accumulated text, push it first before the binary item
                if (currentText != "") {
                    pasteQueue.Push({ type: 1, data: currentText })
                    currentText := ""
                }
                pasteQueue.Push(item)
            }
        }
        
        ; Push any remaining text block
        if (currentText != "") {
            pasteQueue.Push({ type: 1, data: currentText })
        }
        
        ; Paste each processed item sequentially
        Loop pasteQueue.Length {
            item := pasteQueue[A_Index]
            
            A_Clipboard := item.data
            Send "^v"
            
            ; Wait for the application to register the paste before modifying the clipboard again
            if (item.type == 2) {
                Sleep ImagePasteDelay
            } else {
                Sleep TextPasteDelay
            }
        }
        
        ; Restore the original clipboard state
        A_Clipboard := originalClip
        Sleep 100
        
        ; Clear the history queue now that the group has been pasted
        ClipHistory := []
        
    } finally {
        ; Ensure script change flag is always reset to false
        IsScriptChanging := false
    }
}
#HotIf
