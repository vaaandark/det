param(
    [switch]$Run,
    [switch]$Mirror
)

$ErrorActionPreference = 'Stop'
$flutter = 'C:\Users\vaaan\flutter\bin\flutter.bat'
$unc = '\\wsl.localhost\Ubuntu\home\vaaan\github.com\vaaandark\det\app'
$mirror = 'C:\Users\vaaan\det-build\app'

if ($Mirror) {
    Write-Output "syncing app to $mirror"
    $src = $unc
    $dst = $mirror
    if (Test-Path $dst) { Remove-Item -Recurse -Force $dst }
    New-Item -ItemType Directory -Force -Path $dst | Out-Null
    # robocopy is the fastest way to mirror from the WSL share
    & robocopy.exe $src $dst /MIR /NFL /NDL /NJH /NJS /XD build .dart_tool .git /XF *.log | Out-Null
    Set-Location $dst
} else {
    Set-Location $unc
}

if ($Run) {
    & $flutter run -d windows
} else {
    & $flutter build windows --release
}
