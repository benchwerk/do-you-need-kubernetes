# T6 a machine dies: the Windows host half (only the host can switch a VM off). Elevated PowerShell:
#   .\t6.ps1 -Setup k3s -Variant default
#   .\t6.ps1 -Setup compose -Variant default
# Needs the <setup>-2node checkpoint restored and running on x86-vm-a and x86-vm-b, and SSH from the host to
# x86-vm-c as bench (key login). Each run: prep on vm-c, load starts, 10 s later x86-vm-b is powered off hard
# (Stop-VM -TurnOff) for OFF_S (Compose 240 s, Kubernetes 600 s), then started again; the load runs 120 s past that.
param(
    [Parameter(Mandatory = $true)][ValidateSet("compose", "k3s", "kubeadm")][string]$Setup,
    [Parameter(Mandatory = $true)][ValidateSet("default", "best", "tuned")][string]$Variant,
    [int]$Runs = 5,
    [string]$Client = "bench@192.168.77.13"
)
$ErrorActionPreference = "Stop"
function OnClient([string]$cmd) {
    & ssh $Client "bash ~/bench/tests/t6_node.sh $cmd"
    if ($LASTEXITCODE -ne 0) { throw "client step failed: $cmd" }
}
$offS = [int](& ssh $Client "bash ~/bench/tests/t6_node.sh offs $Setup")
for ($r = 1; $r -le $Runs; $r++) {
    Write-Host "[$(Get-Date -Format T)] run $r prep"
    OnClient "prep $Setup $Variant $r"
    OnClient "start $Setup $Variant $r"
    Start-Sleep -Seconds 10
    # the power cut happens between the two marks (each an SSH round trip to x86-vm-c); both are recorded
    OnClient "mark $Setup $Variant $r before"
    Stop-VM -Name x86-vm-b -TurnOff -Force
    OnClient "mark $Setup $Variant $r after"
    Write-Host "[$(Get-Date -Format T)] x86-vm-b off for $offS s"
    Start-Sleep -Seconds $offS
    Start-VM -Name x86-vm-b
    OnClient "mark $Setup $Variant $r on"
    OnClient "finish $Setup $Variant $r"
    Write-Host "[$(Get-Date -Format T)] run $r done"
}
