# Lessons Learned

## macOS CGEventTap & Accessibility (TCC) Trust

### Problem
CGEventTap requires Accessibility permission. During development, every rebuild-and-reinstall cycle was silently revoking Accessibility trust, causing shortcuts to stop working with no visible error (GUI apps' `print()` goes to nowhere).

### Root Causes Discovered

#### 1. Ad-hoc code signing breaks TCC trust on every rebuild
- **Ad-hoc signing** (`codesign --sign -`) ties TCC trust to the **binary hash**
- Every rebuild produces a different binary → different hash → TCC revokes trust
- **Unsigned apps** are tracked by **path** which is stable across rebuilds
- **Fix**: Don't ad-hoc sign during development. Only sign with a proper Developer ID for distribution.

#### 2. `rm -rf` of the app bundle destroys TCC identity
- `install.sh` originally did `rm -rf ~/Applications/Speakmore.app` before copying
- This deletes the app's identity in the TCC database
- **Fix**: Use `mkdir -p` + `cp -f` to update in-place. Kill the running process first with `pkill -x Speakmore`.

#### 3. GUI app `print()` is invisible
- `print()` in a macOS GUI app launched via `open` goes nowhere — not to Console.app, not to `log show`
- This makes debugging CGEventTap failures extremely difficult
- **Fix**: Write to a file (`~/speakmore-debug.log`) for critical diagnostics. Or run the binary directly from terminal: `~/Applications/Speakmore.app/Contents/MacOS/Speakmore`

#### 4. CGEventTap silently fails when Accessibility is not granted
- `CGEvent.tapCreate()` returns `nil` if the app doesn't have Accessibility permission
- No error message, no exception, no crash — just `nil`
- **Fix**: Always check `AXIsProcessTrusted()` and show a prompt if `false`.

### How TCC Tracks App Identity (Summary)

| Signing State | TCC Tracks By | Stable Across Rebuilds? |
|--------------|---------------|------------------------|
| **Unsigned** | App path | ✅ Yes |
| **Ad-hoc** (`sign -`) | Code hash | ❌ No (changes every build) |
| **Developer ID** | Certificate identity | ✅ Yes |

### Correct `install.sh` Pattern

```bash
# DO: Update in-place
mkdir -p "$MACOS_DIR"
pkill -x Speakmore 2>/dev/null && sleep 0.5 || true
cp -f "$BINARY_PATH" "$MACOS_DIR/Speakmore"

# DON'T: Delete the entire bundle
# rm -rf "$APP_DIR"  ← This kills TCC trust

# DON'T: Ad-hoc sign during development
# codesign --force --sign - "$APP_DIR"  ← This changes identity every build
```

### Debugging Checklist
1. **Is the app running?** → `pgrep -l Speakmore`
2. **Does it have Accessibility?** → Check `~/speakmore-debug.log` or add `AXIsProcessTrusted()` logging
3. **Did CGEventTap create?** → If `nil`, it's an Accessibility issue
4. **Are the flag masks correct?** → Use standalone test script (`/tmp/test_eventap.swift`) to see raw flag values

### Right Cmd / Right Option Detection

The device-dependent modifier flags live in the lower bits of `CGEvent.flags.rawValue`:

| Modifier | Mask | Constant |
|----------|------|----------|
| Left ⌘ | `0x08` | `NX_DEVICELCMDKEYMASK` |
| Right ⌘ | `0x10` | `NX_DEVICERCMDKEYMASK` |
| Left ⌥ | `0x20` | `NX_DEVICELALTKEYMASK` |
| Right ⌥ | `0x40` | `NX_DEVICERALTKEYMASK` |

Single-tap detection: track press/release of the modifier flag. If any other key is pressed between down and up (`otherKeyWhileModifier`), it's a combo (e.g., ⌘V), not a single tap.
