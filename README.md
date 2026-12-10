# Lumi for Windows

Lumi Focus can close distracting tabs. This setup prepares Thorough mode on Windows: a small helper Firefox can talk to, plus Ollama and a Gemma model that stay on this computer.

It is meant for someone who does not have developer tools installed. It does not need administrator rights. It only changes the Windows user who runs it.

## For testers

1. Download **Install-Lumi.exe**. It is one file. There is nothing to unzip, and there is no script to find.
2. Double-click **Install-Lumi.exe**. A normal window opens. You can move it by the title bar. The Lumi icon is on the window, the taskbar, and the file itself.
3. Windows may say it does not recognize the app. That is expected while Lumi is not signed with a paid certificate. On the SmartScreen panel **Windows protected your PC**, choose **More info**, then **Run anyway**. If you see "Do you want to run this file?", choose **Run**.
4. Lumi asks once more before it installs anything. It will install Ollama, an app for running AI models, and Gemma, a small language model. Choose **Yes, install**, or **Not now**.
5. Wait. The window names each step, from Step 1 of 5 through Step 5 of 5. Longer program output is saved in the Lumi folder, not shown on screen. Ollama is a download of about 1.9 GB and Gemma about 3 GB.
6. When Firefox asks to add **Lumi Focus**, choose **Add**.
7. When you see a blue Lumi and **Close this tab and let's get started!**, close the window and open Firefox.

You need about 10 GB of free space. Windows 10 or 11 with Firefox 142 or newer. A recent NVIDIA graphics card makes Thorough mode faster, but it is not required.

If Firefox is missing or too old, setup still finishes and tells you what to do next. Install or update Firefox, then open **Install Lumi** from the Start menu so Lumi can add itself.

Setup picks the newest signed Lumi Focus add-on from the [Lumi releases page](https://github.com/Glaferg/lumi-blocker/releases) and opens it in Firefox. Firefox always asks before adding it. If setup cannot do that, download the `.xpi` there and open it in Firefox.

### Windows warnings

- **SmartScreen, "Windows protected your PC":** choose **More info**, then **Run anyway**. The warning appears because Lumi is not signed with a paid certificate yet.
- **Windows Security (Defender):** it can occasionally flag a small unsigned helper such as `LumiHelper.exe`. If it does, open Windows Security, then Protection history, and choose Allow, then run setup again.
- You do not need to open PowerShell or change an execution policy. Double-click `Install-Lumi.exe`.
- **"Scripts are turned off on this computer":** an administrator rule (Group Policy) blocks PowerShell scripts and Lumi respects it. Ask whoever manages the computer to allow scripts, then run setup again. Without such a rule, the Windows default (scripts off) does not matter: the setup program lets its own engine run for that one run and changes nothing on the computer.

To bring back the last tab Lumi closed, press **Ctrl+Alt+S**. Firefox can also bring it back with **Ctrl+Shift+T**. If Ctrl+Alt+S does nothing, the note in the Lumi folder explains how to set it in Firefox. On some versions that shortcut belongs to the Debugger while developer tools are open.

To remove Lumi, open the Start menu and choose **Uninstall Lumi**. That program asks before it removes anything. It removes Lumi's files and its Firefox registration. Ollama stays, because you might use it for something else. **Uninstall Lumi and Ollama** also removes Ollama, but only if Lumi installed it. Then remove the Lumi Focus add-on in Firefox (`about:addons`). `Uninstall-Lumi.exe` is the same kind of single program as the installer.

Running setup again is safe. It keeps choices you already made and does not download the model a second time.

## What setup changes

- Files for this user, under `%LOCALAPPDATA%\Lumi`
- A Firefox helper registration for this user only (`lumi_focus`)
- The user setting `OLLAMA_ORIGINS`, with `moz-extension://*` added so the Firefox add-on can reach Ollama. Without that, Thorough mode quietly uses Balanced instead
- Ollama for this user, if it is not already installed, and the Gemma model `gemma3:4b`
- The newest signed Lumi Focus add-on, offered to Firefox for you to accept

Nothing is sent to Lumi. Page titles are not written to the helper log.

## Shared consent

`share/consent.txt` is the shared note about what Thorough mode does. The Windows window asks once more, in its own words, before it installs Ollama and Gemma. A Mac installer can show the shared note. This repository does not contain the Mac installer.

## Helper defaults

`share/default-settings.json` is what a new install stores:

- Mode starts at Thorough, and falls back to Balanced if the model cannot be reached
- The model is `gemma3:4b` on `http://127.0.0.1:11434`
- Light mode keeps a page open at or below 0.17
- **Ctrl+Alt+S** on Windows reopens the last tab Lumi closed
- No personal data is collected, and page text is not sent off the computer

The extension project is not in this repository. Those values are the contract this helper serves. If the add-on has a newer cutoff, the add-on should keep its own copy.

`share/firefox-command.json` is the Firefox command the add-on should ship, with `Ctrl+Alt+S` suggested on Windows.

## Build

On Windows:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File build\Build-Installer.ps1
```

That compiles `LumiHelper.exe` and the two programs `dist\Install-Lumi.exe` and `dist\Uninstall-Lumi.exe` with the .NET Framework compiler that ships with Windows. Each program is one file, with the Lumi icon. The published folder does not contain a zip, a command script, or a script host file.

GitHub Actions runs that build on `windows-latest`, marks `Install-Lumi.exe` as a downloaded file, checks that a second double-click does not open a second window, installs into a temporary folder, checks the helper registration and file layout, runs setup again, removes Lumi, and checks that the registration is gone. That workflow does not download the real Ollama app or the real Gemma model. It serves a tiny stand-in and still walks through the download, model, and startup steps.

A second workflow, `real-ollama-e2e.yml`, runs on the same branch. It downloads the built programs, marks them as downloaded from the internet, installs the real Ollama app and `gemma3:4b`, checks the Firefox permission and the helper, then removes them. It saves a picture of every setup screen.
