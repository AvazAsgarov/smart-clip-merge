# Smart Clip Merge 📋🤖

> A lightweight Windows utility that groups your copied code, logs, and screenshots within a 50-second sliding window, pasting them as a single chronological block when you press `Ctrl+Shift+V` inside **Claude Desktop**, **VS Code**, or **Antigravity IDE**.

<p align="center">
  <a href="https://github.com/AvazAsgarov/smart-clip-merge/blob/main/LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="License: MIT"></a> <img src="https://img.shields.io/badge/Platform-Windows-0078d7.svg" alt="Platform: Windows"> <img src="https://img.shields.io/badge/Language-AutoHotkey%20v2-green.svg" alt="Language: AutoHotkey v2">
</p>

<p align="center">
  <img src="docs/demo.gif" alt="Smart Clip Merge Demo" width="700">
</p>

---

## 💡 How it Works

1. **Copy Context**: Copy text blocks, code lines, or take screenshots as you normally do.
2. **Auto-Grouping**: Items copied within **50 seconds** of each other are automatically grouped. The timer resets with each new copy.
3. **Smart Paste**: Press **`Ctrl+Shift+V`** inside Claude, VS Code, or Antigravity to paste the entire group. 
   - Consecutive text items are merged with a blank line in between.
   - Images/screenshots are uploaded sequentially with safe delays to prevent uploads from freezing.
4. **Cleanup**: Once pasted, the queue is cleared, and the clipboard is restored to its original state.

*Standard `Ctrl+V` pasting remains completely untouched everywhere, pasting only the single last copied item.*

---

## ✨ Features

- ⏱️ **50s Sliding Window**: Group copies dynamically. The queue resets after 50 seconds of inactivity or immediately after a paste.
- 🚫 **Duplicate Prevention**: 
  - Identical text copies are automatically deduplicated.
  - Duplicate screenshots/images are checked byte-for-byte using the Windows `RtlCompareMemory` API and discarded.
- ⚡ **User-Only Captures**: Monitors copy hotkeys and mouse clicks. Discards silent system updates (like Snipping Tool video recording paths).
- 🚀 **Autostart**: Optional Windows Startup integration via registry — **off by default**, enable it any time from the system tray menu.
- 🪶 **Minimal Footprint**: Built on AutoHotkey v2, using under 3MB of RAM.

---

## 🚀 Getting Started

1. **Install AutoHotkey v2** from the [official website](https://www.autohotkey.com/).
2. Download [smart-clip-merge.ahk](smart-clip-merge.ahk) and double-click to run it.
3. A clipboard icon will appear in your system tray. Right-click it to toggle **Run at Startup**.

---

## ⚙️ Configuration

Open `smart-clip-merge.ahk` in any editor to adjust settings at the top of the file:

| Variable | Default Value | Description |
| :--- | :--- | :--- |
| `TimeThreshold` | `50000` | Time window in milliseconds (50 seconds) to group copies. |
| `TextSeparator` | `"\n\n"` | Separator used between consecutive text blocks. |
| `TextPasteDelay` | `150` | Delay (ms) after pasting text to let the editor register it. |
| `ImagePasteDelay` | `450` | Delay (ms) after pasting an image/file to let the editor upload it. |

---

## 🔧 FAQ & Troubleshooting

### Adding Custom Applications
Open `smart-clip-merge.ahk` and append your preferred editor process name to the `#HotIf` line:
```autohotkey
; Example: Adding Cursor IDE (Cursor.exe)
#HotIf WinActive("ahk_exe Claude.exe") || WinActive("ahk_exe Code.exe") || WinActive("ahk_exe Antigravity.exe") || WinActive("ahk_exe Cursor.exe")
```

### Paste Ignored in Elevated Windows
If VS Code or Antigravity is running as Administrator, standard scripts cannot send keystrokes to them. To fix this, right-click the script's tray icon, select **Exit**, and run `smart-clip-merge.ahk` as **Administrator**.

---

## 📬 Contact & Support

Created by **Avaz Asgarov** - feel free to reach out!
- **LinkedIn**: [avaz-asgarov](https://www.linkedin.com/in/avaz-asgarov/)

---

## 🛡️ License

Distributed under the MIT License. See [LICENSE](LICENSE) for more details.
