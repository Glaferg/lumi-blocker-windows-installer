# Lumi Windows guest test report

**Host:** Gabriel’s Mac (`lumi-mac`)  
**Date:** 2026-12-09  
**Artifacts:** PR `cursor/refine-windows-installer-6a2a` / Actions run `47411261530` (`Install-Lumi.exe`, `Uninstall-Lumi.exe`)  
**Hypervisor:** existing VirtualBox 7.2.22 (no other hypervisor present)  
**Guest:** `Lumi-Windows` — Windows 11 Pro ARM evaluation ISO (`Win11_arm64_en-us.iso`), unattended install  
**Guest caps used:** 3072 MB RAM (≤ 4 GB), 2 CPUs, 64 GB dynamic VDI  

## Host gates

| Check | Result |
|---|---|
| RAM ≥ 16 GB | Pass — 16.0 GiB physical |
| Free disk ≥ 80 GB | Pass — ~423 GiB free on `/` |

## Checklist results

| # | Check | Result | Evidence |
|---|---|---|---|
| 1 | Window opens with the Lumi icon | **Pass** | Title-bar crop + full desktop shot: icon in chrome, content, and taskbar. `ICON_PASS` (189 non-empty icon pixels). |
| 2 | Title bar moves | **Pass** | Window moved on-screen from `/hold` off-screen coords; then `SetWindowPos` 40,20 → 100,60 (`TITLEBAR_MOVE_PASS`). `FormBorderStyle.FixedSingle` keeps a normal movable title bar. |
| 3 | Picture does not flash while progress updates | **Pass** | `/draw progress` twice → identical face-region and full-frame bitmaps (`face_diffs=0`). Form is `DoubleBuffered`; progress UI reuses the dashed face bitmap. |
| 4 | Remove Lumi asks before it deletes anything | **Pass** | `Uninstall-Lumi.exe` shows **“Remove Lumi from this computer?”** with Not now / Remove. Sentinel file under `%LOCALAPPDATA%\Lumi` remained while the prompt was held (`UNINSTALL_ASKS_BEFORE_DELETE_PASS`). |
| 5 | Keep the removal steps that already work | **Pass** | Silent uninstall exit `0` twice with nothing/partial install (`SILENT_EXIT=0`, `SILENT_EXIT2=0`). Confirm UI still present before delete (item 4). |

## Peak host memory

- Approximate host “in-use” (wired + compressor + active + inactive + speculative) sampled during the run: **peak ~15.12 GiB** of 16 GiB.
- Guest was capped at **3 GiB** for this run to leave headroom; VirtualBox headless stayed within the 4 GiB guest cap.
- Host was under memory pressure (swap/compressor active) before and during the guest run.

## Installer bugs needing a code fix

**None found for the five checklist items.**

Optional hardening (not a checklist failure): in `src/setup/LumiSetup.cs` (`LumiWindow.Apply`), every `LUMIUI|step` / `detail` line does `face.Image = dashed`. That is stable with the current dashed bitmap and `DoubleBuffered = true` (verified). If flicker ever appears on slower machines, only assign when the image reference changes.

## Environment notes (test harness, not installer)

- First boot after install hung the guest framebuffer once; a VM reset recovered it.
- USB keyboard/mouse injection via `VBoxManage keyboardputstring` did not reach the guest; testing used Guest Additions `guestcontrol` after unattended GA install.
- Guest NIC count stayed `0` (no outbound network); installers were transferred via VirtualBox shared folder `L:` and payload ISO `E:`.
- Related checklist: `/Users/gabriel/Downloads/Lumi-Windows-Test-Checklist.md` (manual PC day checklist; not re-run here).

## Evidence paths

- `vm-setup/test-out/install-visible.png` — Install consent window with Lumi title-bar icon  
- `vm-setup/test-out/titlebar-strip.png` — title-bar icon crop  
- `vm-setup/test-out/uninstall-visible-ok.png` — Remove Lumi confirm prompt  
- `vm-setup/serve/out/progress-a.png` / `progress-b.png` — identical progress frames  
- `vm-setup/serve/out/ui-checks2.log` / `finish.log` — machine log lines  

## Guest state after test

Guest **powered off** (`VMState=poweroff`). No guest left running.
