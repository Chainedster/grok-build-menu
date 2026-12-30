# Open with Grok Build

I got tired of clicking **Show more options** every time I wanted to open a folder in Cursor / Grok Build on Windows 11, so I built my own shortcut.

Right-click a folder or empty space inside one and choose **Open with Grok Build**. It shows up in the main Explorer menu alongside **Open in Terminal**.

![Windows 11 right-click menu showing Open with Grok Build above Open in Terminal](assets/explorer-menu.jpg)

## What you need

- Windows 11 x64 and an administrator account.
- Grok Build installed under `%LOCALAPPDATA%\Programs\cursor`. The script checks for both `Cursor.exe` and `resources\app\bin\grok-build.cmd` so it can tell Grok Build apart from regular Cursor. Standalone Cursor and custom install paths aren't supported.
- [Visual Studio Build Tools](https://visualstudio.microsoft.com/downloads/#build-tools-for-visual-studio-2022) with **Desktop development with C++**, including the MSVC x64 tools and a Windows SDK.

## Install

[Download GrokBuildMenu.ps1](https://raw.githubusercontent.com/Chainedster/grok-build-menu/main/GrokBuildMenu.ps1) and review it. That's the only file you need from this repo. Open Windows PowerShell in the folder where you saved it and run

```powershell
.\GrokBuildMenu.ps1
```

If Windows marks the downloaded script as blocked, review the file before choosing **Properties > Unblock**. Follow your organization's script policy on managed devices.

The script compiles the embedded C++ extension locally and packages it as an unsigned MSIX. Windows asks for administrator approval to install it for your account. Approve with the same account. If the menu doesn't appear right away, reopen Explorer or sign out and back in.

## Uninstall

```powershell
.\GrokBuildMenu.ps1 -Uninstall
```

This removes the menu package and leaves your editor and its original shortcut alone.

## How it works

Explorer calls an [IExplorerCommand extension](https://learn.microsoft.com/en-us/windows/apps/desktop/modernize/integrate-packaged-app-with-file-explorer) for a single folder or the current folder background. The extension passes the folder directly to Grok Build. It uses the installed editor's icon and keeps the Windows 11 menu layout.

To inspect the package before installing, run ` .\GrokBuildMenu.ps1 -BuildOnly`. This writes `GrokBuildMenu.msix` next to the script without elevation. Move the file before building again. The [unsigned package](https://learn.microsoft.com/en-us/windows/msix/package/unsigned-package) is intended for local use. Some Windows policies block installation.

This is an unofficial project.
