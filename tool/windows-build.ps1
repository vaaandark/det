param(
    [switch]$Run,
    [switch]$Mirror
)

$ErrorActionPreference = 'Stop'
$flutter = 'C:\Users\vaaan\flutter\bin\flutter.bat'
$unc = '\\wsl.localhost\Ubuntu\home\vaaan\github.com\vaaandark\det\app'
$mirrorPath = 'C:\Users\vaaan\det-build\app'

if ($Mirror) {
    Write-Output "syncing app to $mirrorPath"
    $src = $unc
    $dst = $mirrorPath
    New-Item -ItemType Directory -Force -Path $dst | Out-Null
    # rsync from inside WSL is much faster and more reliable than robocopy
    # over the \\wsl.localhost share.
    & wsl.exe rsync -a --delete `
        --exclude build --exclude .dart_tool --exclude .git `
        /home/vaaan/github.com/vaaandark/det/app/ /mnt/c/Users/vaaan/det-build/app/
    if ($LASTEXITCODE -ne 0) { throw "rsync failed with $LASTEXITCODE" }
    Set-Location $dst
} else {
    Set-Location $unc
}

if ($Run) {
    & $flutter run -d windows
} else {
    & $flutter build windows --release
}
