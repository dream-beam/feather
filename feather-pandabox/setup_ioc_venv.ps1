# Create or refresh the isolated Python 3.12 virtual environment for pandablocks-ioc
# (pandablocks-ioc pins numpy<2, so keeping it in .ioc-venv protects the base Anaconda environment)
$ErrorActionPreference = "Stop"
$Python312 = "C:\Users\admin\anaconda3\envs\p312\python.exe"
if (-not (Test-Path $Python312)) {
    $Python312 = "python"
}

Write-Host "Creating .ioc-venv using $Python312..."
& $Python312 -m venv "$PSScriptRoot\.ioc-venv"
& "$PSScriptRoot\.ioc-venv\Scripts\python.exe" -m pip install -r "$PSScriptRoot\requirements-ioc.txt"
Write-Host "Done! Start the IOC anytime with .\start_panda_ioc.ps1"
