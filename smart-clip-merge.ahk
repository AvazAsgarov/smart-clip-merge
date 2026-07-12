#Requires AutoHotkey v2.0
#SingleInstance Force

/*
================================================================================
    smart-clip-merge.ahk
    
    A smart clipboard utility for AI-assisted development.
    Groups copied text and images within a sliding time window and pastes them
    sequentially when pasting (Ctrl+Shift+V) inside Claude Desktop, VS Code, and Antigravity.
    
    GitHub: https://github.com/AvazAsgarov/smart-clip-merge
================================================================================
*/

; --- Configuration Settings ---
global TimeThreshold := 50000       ; Time window in milliseconds (50 seconds)
global TextSeparator := "`n`n"      ; Separator used between consecutive text blocks (blank line)
global TextPasteDelay := 150        ; Delay (ms) after pasting text to allow the app to process
global ImagePasteDelay := 450       ; Delay (ms) after pasting images/files to allow the app to upload
global ClipboardRestoreDelay := 100 ; Delay (ms) after restoring the original clipboard once pasting finishes

; --- Capture-Detection Thresholds ---
; A clipboard change is only captured if it lines up with a recent user action within one
; of these windows (ms). This filters out silent background updates from other applications.
global CopyActionWindow := 1500  ; Max age of a copy hotkey (Ctrl+C/X/Ins, Shift+Del) to count as user-initiated
global ClickActionWindow := 2000 ; Max age of a left click to accept text (e.g. a web "Copy Code" button)
global ScreenshotWindow := 15000 ; Max age of a screenshot key (PrtSc, Win+Shift+S) to accept binary data
global RightClickWindow := 5000  ; Max age of a right click to accept binary data (context-menu copy)
global TransactionWindow := 350  ; Updates closer together than this are treated as one clipboard transaction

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
 * Reflects the current Windows Startup registration in the tray menu.
 * Opt-in by design: the script never adds itself to startup automatically. It only
 * mirrors an existing registration and keeps its stored path current if the script moved.
 */
ConfigureStartupMenu() {
    global StartupRegKey, StartupValueName
    startupVal := ""
    try {
        startupVal := RegRead(StartupRegKey, StartupValueName)
    }

    ; Not registered: leave "Run at Startup" unchecked and do not touch the registry.
    if (startupVal == "")
        return

    ; Already registered by the user: refresh the stored path if the script has moved.
    if (startupVal != '"' A_ScriptFullPath '"') {
        try RegWrite('"' A_ScriptFullPath '"', "REG_SZ", StartupRegKey, StartupValueName)
    }
    A_TrayMenu.Check("Run at Startup")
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
    global CopyActionWindow, ClickActionWindow, ScreenshotWindow, RightClickWindow, TransactionWindow

    ; Ignore changes triggered by the script itself during paste operations
    if (IsScriptChanging)
        return

    currentTime := A_TickCount

    ; Guard against A_TickCount's 32-bit wraparound (~49.7 days of uptime). Without this the
    ; elapsed-time math would go negative and scramble the grouping/dedup logic. On wrap we
    ; flush the group and push the interaction timers into the past so this particular event
    ; is treated as a background update (rejected) rather than a fresh user action.
    if (currentTime < LastCopyTime) {
        ClipHistory := []
        LastCopyTime := currentTime
        LastUserCopyTime := LastUserScreenshotTime := LastUserRightClickTime := LastUserLeftClickTime := currentTime - TimeThreshold
    }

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
            if (elapsedCopy > CopyActionWindow) {
                return
            }
        } else {
            ; Normal text is allowed if copied via hotkey OR if a mouse click occurred recently (e.g. web "Copy Code" button)
            if (elapsedCopy > CopyActionWindow && elapsedLeftClick > ClickActionWindow) {
                return
            }
        }
    } else if (Type == 2) {
        clipData := ClipboardAll()

        ; Binary data (images/files) is only allowed if user copied via hotkey, screenshot, or right-click menu
        ; Discards automatic background file updates (like Snipping Tool recording file drops)
        if (elapsedCopy > CopyActionWindow && elapsedScreenshot > ScreenshotWindow && elapsedRightClick > RightClickWindow) {
            return
        }
    } else {
        return ; Ignore empty or unsupported formats
    }

    ; Prevent duplicate/conflict items from rapid consecutive system updates (e.g. double triggers, Excel formats)
    if (ClipHistory.Length > 0) {
        lastItem := ClipHistory[ClipHistory.Length]

        ; If updates occur within a short interval, they are part of the same clipboard update transaction
        if (elapsed < TransactionWindow) {
            if (Type == 2 && lastItem.type == 1) {
                ; Replace text representation (like file path) with the richer binary format (the actual file/image)
                ReplaceLastItem(Type, clipData, currentTime)
                return
            }
            if (Type == 1 && lastItem.type == 2) {
                ; Ignore text (path) representation since we already captured the richer binary file/image
                return
            }
            if (Type == 1 && lastItem.type == 1) {
                ; If both are text and identical, discard. Otherwise, keep the latest version.
                if (clipData == lastItem.data)
                    return
                ReplaceLastItem(Type, clipData, currentTime)
                return
            }
            if (Type == 2 && lastItem.type == 2) {
                ; If both are binary and identical (e.g. duplicate screenshots), discard; otherwise replace.
                if (BuffersAreEqual(clipData, lastItem.data))
                    return
                ReplaceLastItem(Type, clipData, currentTime)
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
 * Replaces the most recent item in the clip history with a newer capture and refreshes the
 * group timer. Used when a later clipboard format supersedes an earlier one within the same
 * copy transaction (e.g. a file's binary data arriving just after its text path).
 * @param Type Clipboard content type (1 = Text, 2 = Binary).
 * @param clipData The new clipboard data to store.
 * @param currentTime The A_TickCount timestamp of this update.
 */
ReplaceLastItem(Type, clipData, currentTime) {
    global ClipHistory, LastCopyTime
    ClipHistory[ClipHistory.Length] := { type: Type, data: clipData, time: currentTime }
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

; --- Context-Specific Hotkey (Only intercepts Ctrl+Shift+V in target AI/Code applications) ---
#HotIf WinActive("ahk_exe Claude.exe") || WinActive("ahk_exe Code.exe") || WinActive("ahk_exe Antigravity.exe")
$^+v:: {
    global ClipHistory, IsScriptChanging, TextSeparator, TextPasteDelay, ImagePasteDelay, ClipboardRestoreDelay

    ; If there is only 0 or 1 item in the queue, fall back to default paste behavior
    if (ClipHistory.Length <= 1) {
        Send "^v"
        return
    }

    ; Start the group pasting process
    IsScriptChanging := true
    clipSaved := false
    originalClip := ""

    try {
        ; Backup the current clipboard state to restore it later
        originalClip := ClipboardAll()
        clipSaved := true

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
        for item in pasteQueue {
            A_Clipboard := item.data
            Send "^v"

            ; Wait for the application to register the paste before modifying the clipboard again
            Sleep (item.type == 2 ? ImagePasteDelay : TextPasteDelay)
        }

        ; Clear the history queue now that the group has been pasted
        ClipHistory := []

    } finally {
        ; Always restore the user's original clipboard, even if a paste step threw, so we never
        ; leave an internal queue item behind. Done before clearing IsScriptChanging so this
        ; restore isn't recaptured as a new copy.
        if (clipSaved) {
            A_Clipboard := originalClip
            Sleep ClipboardRestoreDelay
        }
        IsScriptChanging := false
    }
}
#HotIf
