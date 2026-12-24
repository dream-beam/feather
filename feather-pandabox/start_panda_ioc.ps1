# Start the PandABox EPICS Soft IOC (Ctrl+C or type exit() to stop)
$VenvPython = "$PSScriptRoot\.ioc-venv\Scripts\python.exe"
if (-not (Test-Path $VenvPython)) {
    Write-Error "Missing .ioc-venv. Run .\setup_ioc_venv.ps1 first."
    exit 1
}
& $VenvPython "$PSScriptRoot\start_panda_ioc.py" --host 192.168.10.180 --prefix PANDA @args
