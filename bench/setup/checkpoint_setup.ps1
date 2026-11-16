# One elevated run per setup (one UAC prompt): makes the <setup>-1node and <setup>-2node checkpoints.
#   .\checkpoint_setup.ps1 -Setup k3s
# For each of 1node, 2node: restore "clean" on x86-vm-a and -b, start a (and b for 2node), write <Dir>\signal\<S>-<N>.ready,
# then wait (up to 2 h) for <Dir>\signal\<S>-<N>.go, written by whoever ran setup/install.sh on x86-vm-c and shut the
# machines down cleanly; then checkpoint the powered-off machines as <S>-<N> and write <S>-<N>.done.
# x86-vm-c (the client, which keeps the results) is never touched. Log: <Dir>\checkpoint_<S>.log
param([Parameter(Mandatory = $true)][ValidateSet("compose", "k3s", "kubeadm")][string]$Setup,
      [string]$Dir = "C:\HyperV\benchwerk")
$ErrorActionPreference = "Stop"
$sig = "$Dir\signal"; New-Item -ItemType Directory -Force $sig | Out-Null
Start-Transcript -Path "$Dir\checkpoint_$Setup.log" -Force | Out-Null
function WaitOff($vms, $secs) {
    $t = 0
    while (($vms | Where-Object { (Get-VM $_).State -ne "Off" }) -and $t -lt $secs) { Start-Sleep 2; $t += 2 }
    foreach ($vm in $vms) { if ((Get-VM $vm).State -ne "Off") { Write-Host "$vm did not shut down; forcing"; Stop-VM -Name $vm -TurnOff -Force } }
}
try {
    foreach ($n in "1node", "2node") {
        $name = "$Setup-$n"
        $vms = if ($n -eq "1node") { @("x86-vm-a") } else { @("x86-vm-a", "x86-vm-b") }
        Remove-Item "$sig\$name.*" -ErrorAction SilentlyContinue
        foreach ($vm in "x86-vm-a", "x86-vm-b") {
            Stop-VM -Name $vm -TurnOff -Force -ErrorAction SilentlyContinue
            Restore-VMSnapshot -VMName $vm -Name clean -Confirm:$false
            Get-VMSnapshot -VMName $vm -Name $name -ErrorAction SilentlyContinue | Remove-VMSnapshot -Confirm:$false
        }
        foreach ($vm in $vms) { Start-VM -Name $vm }
        Write-Host "$(Get-Date -Format T) $name : clean restored, started $($vms -join ', '); waiting for $name.go"
        New-Item "$sig\$name.ready" -ItemType File -Force | Out-Null
        $t = 0
        while (-not (Test-Path "$sig\$name.go")) {
            if (Test-Path "$sig\$name.abort") { throw "aborted at $name" }
            Start-Sleep 5; $t += 5
            if ($t -gt 7200) { throw "no go signal for $name within 2 h" }
        }
        WaitOff $vms 180
        foreach ($vm in $vms) { Checkpoint-VM -Name $vm -SnapshotName $name; Write-Host "checkpoint $name on $vm" }
        New-Item "$sig\$name.done" -ItemType File -Force | Out-Null
    }
    Get-VMSnapshot -VMName x86-vm-* | Format-Table VMName, Name, CreationTime -AutoSize | Out-String | Write-Host
    Write-Host "DONE"
} catch {
    Write-Host "FAILED: $($_.Exception.Message)"
    New-Item "$sig\$Setup.failed" -ItemType File -Force | Out-Null
} finally { Stop-Transcript | Out-Null }
