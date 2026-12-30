#requires -Version 5.1
<#
.SYNOPSIS
Build and install Open with Grok Build for Windows 11 Explorer.
.DESCRIPTION
Run in Windows PowerShell 5.1. -BuildOnly creates a local MSIX without
installing it. -Uninstall removes the menu for the current account.
#>
[CmdletBinding(DefaultParameterSetName='Build')]
param(
    [Parameter(ParameterSetName='Build')][switch]$BuildOnly,
    [Parameter(ParameterSetName='Remove')][switch]$Uninstall
)
$ErrorActionPreference = 'Stop'
$family = 'Local.GrokBuildMenu_bzamwk3hjqrx6'
function Get-MenuPackage {
    Get-AppxPackage -Name Local.GrokBuildMenu | Where-Object PackageFamilyName -eq $family
}
if ($Uninstall) {
    $installed = Get-MenuPackage
    if (!$installed) { Write-Host 'Menu is already absent.'; return }
    Remove-AppxPackage -Package $installed.PackageFullName
    Write-Host 'Removed the Grok Build menu.'
    return
}
if ([Environment]::OSVersion.Version.Build -lt 22000 -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64') {
    throw 'Run from 64-bit PowerShell on x64 Windows 11.'
}
if (!$BuildOnly) {
    if (Get-MenuPackage) { Write-Host 'Already installed. To rebuild, uninstall first.'; return }
    $editor = Join-Path $env:LOCALAPPDATA 'Programs\cursor'
    foreach ($file in 'Cursor.exe','resources\app\bin\grok-build.cmd') {
        if (!(Test-Path -LiteralPath (Join-Path $editor $file) -PathType Leaf)) {
            throw "Expected Grok Build under $editor. Missing $file."
        }
    }
}
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
if (!(Test-Path -LiteralPath $vswhere)) { throw 'Install Visual Studio Build Tools with Desktop development with C++.' }
$vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
if (!$vs) { throw 'Missing Visual C++ x64 build tools.' }
$envScript = Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat'
$sdk = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots').KitsRoot10
$pack = Get-ChildItem "$sdk\bin\10.*\x64\makeappx.exe" | Sort-Object { [version]$_.Directory.Parent.Name } -Descending | Select-Object -First 1
if (!$pack) { throw 'Install the Windows SDK with MakeAppx.' }

# All native code is included below. The build needs no network connection.
$source = @'
#include <windows.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <shlguid.h>
#include <wrl/client.h>
#include <string>
using Microsoft::WRL::ComPtr;
using namespace std;
const GUID cls = {0x362ac636, 0x24f1, 0x48be, {0xac, 0x79, 0xb6, 0x19, 0x6a, 0x6c, 0x32, 0xf7}};
volatile LONG countObj = 0;
struct Base
{
    LONG refs = 1;
    Base()
    {
        InterlockedIncrement(&countObj);
    }
    virtual ~Base()
    {
        InterlockedDecrement(&countObj);
    }
};
#define REF                                                                                                            \
    STDMETHODIMP_(ULONG) AddRef()                                                                                      \
    {                                                                                                                  \
        return InterlockedIncrement(&refs);                                                                            \
    }                                                                                                                  \
    STDMETHODIMP_(ULONG) Release()                                                                                     \
    {                                                                                                                  \
        auto n = InterlockedDecrement(&refs);                                                                          \
        if (!n)                                                                                                        \
            delete this;                                                                                               \
        return n;                                                                                                      \
    }
wstring exe()
{
    PWSTR p = nullptr;
    if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &p)))
        return {};
    wstring s(p);
    CoTaskMemFree(p);
    s += L"\\Programs\\cursor";
    if (!PathFileExistsW((s + L"\\resources\\app\\bin\\grok-build.cmd").c_str()))
        return {};
    return s + L"\\Cursor.exe";
}
struct Cmd : Base, IExplorerCommand, IObjectWithSite
{
    ComPtr<IUnknown> site;
    REF STDMETHODIMP QueryInterface(REFIID id, void **p)
    {
        static const QITAB t[] = {QITABENT(Cmd, IExplorerCommand), QITABENT(Cmd, IObjectWithSite), {}};
        return QISearch(this, t, id, p);
    }
    STDMETHODIMP SetSite(IUnknown *s)
    {
        site = s;
        return S_OK;
    }
    STDMETHODIMP GetSite(REFIID id, void **p)
    {
        return site ? site->QueryInterface(id, p) : E_FAIL;
    }
    STDMETHODIMP GetTitle(IShellItemArray *, PWSTR *p)
    {
        return SHStrDupW(L"Open with Grok Build", p);
    }
    STDMETHODIMP GetIcon(IShellItemArray *, PWSTR *p)
    {
        return SHStrDupW((exe() + L",0").c_str(), p);
    }
    STDMETHODIMP GetToolTip(IShellItemArray *, PWSTR *p)
    {
        *p = nullptr;
        return E_NOTIMPL;
    }
    STDMETHODIMP GetCanonicalName(GUID *p)
    {
        *p = cls;
        return S_OK;
    }
    STDMETHODIMP GetState(IShellItemArray *a, BOOL, EXPCMDSTATE *p)
    {
        DWORD n = 0;
        if (a)
            a->GetCount(&n);
        *p = (n > 1 || exe().empty()) ? ECS_HIDDEN : ECS_ENABLED;
        return S_OK;
    }
    STDMETHODIMP Invoke(IShellItemArray *a, IBindCtx *)
    {
        // On background clicks, Explorer supplies the current folder through the site.
        ComPtr<IShellItem> item;
        DWORD n = 0;
        if (a)
            a->GetCount(&n);
        if (n == 1)
            a->GetItemAt(0, &item);
        else if (!n && site)
        {
            ComPtr<IFolderView> view;
            if (SUCCEEDED(IUnknown_QueryService(site.Get(), SID_SFolderView, IID_PPV_ARGS(&view))))
                view->GetFolder(IID_PPV_ARGS(&item));
        }
        if (!item)
            return E_FAIL;
        PWSTR path = nullptr;
        HRESULT hr = item->GetDisplayName(SIGDN_FILESYSPATH, &path);
        if (FAILED(hr))
            return hr;
        wstring dir(path);
        CoTaskMemFree(path);
        if (dir.empty())
            return E_FAIL;
        if (dir.back() == L'\\')
            dir += L".";
        auto app = exe();
        if (app.empty())
            return HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND);
        wstring cmd = L"\"" + app + L"\" \"" + dir + L"\"";
        STARTUPINFOW si = {sizeof(si)};
        PROCESS_INFORMATION pi = {};
        if (!CreateProcessW(app.c_str(), cmd.data(), nullptr, nullptr, FALSE, 0, nullptr, nullptr, &si, &pi))
            return HRESULT_FROM_WIN32(GetLastError());
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
        return S_OK;
    }
    STDMETHODIMP GetFlags(EXPCMDFLAGS *p)
    {
        *p = ECF_DEFAULT;
        return S_OK;
    }
    STDMETHODIMP EnumSubCommands(IEnumExplorerCommand **p)
    {
        *p = nullptr;
        return E_NOTIMPL;
    }
};
struct Factory : Base, IClassFactory
{
    REF STDMETHODIMP QueryInterface(REFIID id, void **p)
    {
        static const QITAB t[] = {QITABENT(Factory, IClassFactory), {}};
        return QISearch(this, t, id, p);
    }
    STDMETHODIMP CreateInstance(IUnknown *o, REFIID id, void **p)
    {
        if (o)
            return CLASS_E_NOAGGREGATION;
        auto c = new Cmd;
        auto h = c->QueryInterface(id, p);
        c->Release();
        return h;
    }
    STDMETHODIMP LockServer(BOOL b)
    {
        if (b)
            InterlockedIncrement(&countObj);
        else
            InterlockedDecrement(&countObj);
        return S_OK;
    }
};
STDAPI DllGetClassObject(REFCLSID c, REFIID id, void **p)
{
    if (c != cls)
        return CLASS_E_CLASSNOTAVAILABLE;
    auto f = new Factory;
    auto h = f->QueryInterface(id, p);
    f->Release();
    return h;
}
STDAPI DllCanUnloadNow()
{
    return countObj ? S_FALSE : S_OK;
}

'@
$manifest = @'
<Package xmlns="http://schemas.microsoft.com/appx/manifest/foundation/windows10" xmlns:uap="http://schemas.microsoft.com/appx/manifest/uap/windows10" xmlns:uap3="http://schemas.microsoft.com/appx/manifest/uap/windows10/3" xmlns:com="http://schemas.microsoft.com/appx/manifest/com/windows10" xmlns:d4="http://schemas.microsoft.com/appx/manifest/desktop/windows10/4" xmlns:d5="http://schemas.microsoft.com/appx/manifest/desktop/windows10/5" xmlns:rescap="http://schemas.microsoft.com/appx/manifest/foundation/windows10/restrictedcapabilities" IgnorableNamespaces="uap uap3 com d4 d5 rescap">
  <Identity Name="Local.GrokBuildMenu" Publisher="CN=Local Menu, OID.2.25.311729368913984317654407730594956997722=1" Version="1.0.0.0" ProcessorArchitecture="x64" />
  <Properties>
    <DisplayName>Grok Build Explorer Menu</DisplayName>
    <PublisherDisplayName>Local Menu</PublisherDisplayName>
    <Logo>Logo.png</Logo>
  </Properties>
  <Dependencies>
    <TargetDeviceFamily Name="Windows.Desktop" MinVersion="10.0.22000.0" MaxVersionTested="10.0.26100.0" />
  </Dependencies>
  <Resources>
    <Resource Language="en-US" />
  </Resources>
  <Applications>
    <Application Id="Menu" Executable="Menu.exe" EntryPoint="Windows.FullTrustApplication">
      <uap:VisualElements DisplayName="Grok Build Explorer Menu" Description="Open folders in Grok Build" Square150x150Logo="Logo.png" Square44x44Logo="Logo.png" BackgroundColor="transparent" AppListEntry="none" />
      <Extensions>
        <com:Extension Category="windows.comServer">
          <com:ComServer>
            <com:SurrogateServer DisplayName="Grok Build Explorer Menu">
              <com:Class Id="362ac636-24f1-48be-ac79-b6196a6c32f7" Path="Menu.dll" ThreadingModel="STA" />
            </com:SurrogateServer>
          </com:ComServer>
        </com:Extension>
        <d4:Extension Category="windows.fileExplorerContextMenus">
          <d4:FileExplorerContextMenus>
            <d5:ItemType Type="Directory">
              <d5:Verb Id="OpenGrokBuild" Clsid="362ac636-24f1-48be-ac79-b6196a6c32f7" />
            </d5:ItemType>
            <d5:ItemType Type="Directory\Background">
              <d5:Verb Id="OpenGrokBuild" Clsid="362ac636-24f1-48be-ac79-b6196a6c32f7" />
            </d5:ItemType>
          </d4:FileExplorerContextMenus>
        </d4:Extension>
      </Extensions>
    </Application>
  </Applications>
  <Capabilities>
    <rescap:Capability Name="runFullTrust" />
  </Capabilities>
</Package>
'@
$build = @'
@echo off
call "%MENU_VCVARS%" || exit /b 1
cl /nologo /MT /O2 /EHsc /std:c++17 /LD Menu.cpp shell32.lib shlwapi.lib ole32.lib uuid.lib /link /out:pkg\Menu.dll /export:DllGetClassObject,PRIVATE /export:DllCanUnloadNow,PRIVATE /implib:Menu.lib || exit /b 1
cl /nologo /MT /O2 Stub.cpp /link /subsystem:windows /out:pkg\Menu.exe || exit /b 1
'@
$root = Join-Path ([IO.Path]::GetTempPath()) ('GrokMenu-' + [guid]::NewGuid())
$pkg = New-Item -ItemType Directory -Path "$root\pkg" -Force
$msix = "$root\Menu.msix"
$oldVars = $env:MENU_VCVARS
Push-Location -LiteralPath $root
try {
    $env:MENU_VCVARS = $envScript
    Set-Content -LiteralPath Menu.cpp -Value $source -Encoding ASCII
    Set-Content -LiteralPath pkg\AppxManifest.xml -Value $manifest -Encoding UTF8
    # The package needs an application entry. Explorer calls the DLL through COM.
    Set-Content Stub.cpp 'int __stdcall WinMain(void*,void*,char*,int){return 0;}' -Encoding ASCII
    Set-Content Build.cmd $build -Encoding ASCII
    Add-Type -AssemblyName System.Drawing
    $icon = [Drawing.SystemIcons]::Application.ToBitmap()
    try { $icon.Save("$root\pkg\Logo.png",[Drawing.Imaging.ImageFormat]::Png) } finally { $icon.Dispose() }
    & $env:ComSpec /d /c Build.cmd
    if ($LASTEXITCODE) { throw 'C++ compilation failed.' }
    & $pack.FullName pack /d pkg /p $msix
    if ($LASTEXITCODE) { throw 'MSIX packaging failed.' }
    if ($BuildOnly) {
        $output = Join-Path $PSScriptRoot 'GrokBuildMenu.msix'
        [IO.File]::Copy($msix,$output,$false)
        Write-Host "Built $output"
        return
    }
    # Elevate only deployment. Check the account and package hash again after UAC.
    $deploy = @'
$ErrorActionPreference = 'Stop'
if ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ne '{0}') {{ exit 2 }}
$path = '{1}'
if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne '{2}') {{ exit 3 }}
Add-AppxPackage -Path $path -AllowUnsigned
'@ -f ([Security.Principal.WindowsIdentity]::GetCurrent().User.Value), $msix.Replace("'","''"), (Get-FileHash -LiteralPath $msix).Hash
    $ps = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
    $result = Start-Process -FilePath $ps -Verb RunAs -Wait -PassThru -WorkingDirectory "$env:SystemRoot\System32" -ArgumentList "-NoProfile -NonInteractive -Command `"$deploy`""
    if ($result.ExitCode -ne 0 -or (Get-MenuPackage).Status -ne 'Ok') {
        throw "Deployment failed (exit $($result.ExitCode)). Use the same administrator account and check unsigned MSIX policy."
    }
    Write-Host 'Installed. Right-click inside a folder to try Open with Grok Build.'
} finally {
    Pop-Location
    $env:MENU_VCVARS = $oldVars
    if ($root -eq (Join-Path ([IO.Path]::GetTempPath()) (Split-Path $root -Leaf)) -and (Split-Path $root -Leaf) -match '^GrokMenu-[0-9a-f-]{36}$') {
        Remove-Item -LiteralPath $root -Recurse -Force
    }
}
