param(
    [Parameter(Mandatory)][ValidateSet('x64', 'arm64')][string] $Arch,
    [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string] $Version
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$bundle = Join-Path $root "build\windows\$Arch\runner\Release"
$out = Join-Path $root 'build\installers'
$tools = Join-Path $root '.build\inno-6.7.3'
New-Item -ItemType Directory -Force $out, $tools | Out-Null
foreach ($file in 'BaoClient.exe', 'bao_iroh.dll', 'bao_screen_plugin.dll', 'data\app.so', 'flutter_windows.dll') {
    if (!(Test-Path -LiteralPath "$bundle\$file" -PathType Leaf)) { throw "Missing $file in $bundle" }
}
if (((Get-Item "$bundle\BaoClient.exe").VersionInfo.ProductVersion -split '\+')[0] -ne $Version) {
    throw "Built executable version does not match $Version"
}

# Include the redistributable matching the target architecture in both packages.
$locator = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$vs = & $locator -latest -products '*' -property installationPath
$crt = Get-ChildItem "$vs\VC\Redist\MSVC\*\$Arch\Microsoft.VC*.CRT" -Directory |
    Sort-Object { [version]$_.Parent.Parent.Name } -Descending | Select-Object -First 1
if (!$crt) { throw "MSVC runtime missing for $Arch" }
Copy-Item "$($crt.FullName)\*.dll" -Destination $bundle -Force
Copy-Item "$root\LICENSE" -Destination $bundle -Force

# Verify the exact portable Inno Setup package before extracting it.
$archive = "$tools\compiler.zip"
if (!(Test-Path -LiteralPath $archive)) {
    Invoke-WebRequest 'https://api.nuget.org/v3-flatcontainer/tools.innosetup/6.7.3/tools.innosetup.6.7.3.nupkg' -OutFile $archive
}
if ((Get-FileHash $archive -Algorithm SHA256).Hash -ne 'F780898E402FF80612CC8D9FCB8C6E02932BD1CB4C900FFDAA31F9341CFB49F4') {
    throw 'Inno Setup package checksum mismatch'
}
Expand-Archive -LiteralPath $archive -DestinationPath $tools -Force
& "$tools\tools\ISCC.exe" /Qp "/DVersion=$Version" "/DArch=$Arch" "/DBundle=$bundle" "$PSScriptRoot\baoclient.iss"
if ($LASTEXITCODE -ne 0) { throw 'Inno Setup compilation failed' }
$stem = "BaoClient-$Version-windows-$Arch"
if (!(Test-Path "$out\$stem-setup.exe")) { throw 'No installer produced' }
Compress-Archive -Path "$bundle\*" -DestinationPath "$out\$stem-portable.zip" -Force
