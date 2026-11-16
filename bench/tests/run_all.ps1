# The whole measurement campaign (or a trial of it) from ONE elevated PowerShell on the host (one UAC prompt):
# restores each checkpoint, drives the tests on x86-vm-c over SSH, and powers x86-vm-b off and on for T6.
#   .\run_all.ps1 -Trial                 # RUNS=1, short T1 windows, T6 outage 90 s, results in -trial folders
#   .\run_all.ps1                        # the real campaign (RUNS=5, methodology.md defaults), about 14 h
#   .\run_all.ps1 -Setups k3s -Only t5   # a part
# Log: C:\HyperV\benchwerk\run_all.log (every line the tests print). A failed test is logged and the campaign goes on.
param([switch]$Trial,
      [string[]]$Setups = @("compose", "k3s", "kubeadm"),
      [string[]]$Only = @("baseline", "t1", "t3", "t4", "t5", "t6"),
      [string]$Dir = "C:\HyperV\benchwerk")
$ErrorActionPreference = "Stop"
$Setups = $Setups -split ","; $Only = $Only -split ","   # -File passes "k3s,kubeadm" as one string
$log = "$Dir\run_all.log"
$ssh = "C:\Program Files\Git\usr\bin\ssh.exe"
$cfg = "/c/HyperV/benchwerk/ssh_config"
$envs = if ($Trial) { "TRIAL=1 RUNS=1 SETTLE=60 SAMPLE=60" } else { "" }
$offEnv = if ($Trial) { "OFF_S=90" } else { "" }

function Log($m) { $line = "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') $m"; Add-Content -Path $log -Value $line; Write-Host $line }
function C([string]$cmd) {   # run on x86-vm-c, stream into the log, return the exit code
    Log ">> $cmd"
    & $ssh -F $cfg x86-vm-c "$cmd 2>&1; echo EXIT=`$?" 2>&1 | ForEach-Object { Add-Content -Path $log -Value "   $_"; $_ } |
        Select-Object -Last 1 | ForEach-Object { if ($_ -match 'EXIT=(\d+)') { [int]$Matches[1] } else { 255 } }
}
function Restore([string]$name, [string[]]$start) {
    foreach ($vm in "x86-vm-a", "x86-vm-b") {
        Stop-VM -Name $vm -TurnOff -Force -WarningAction SilentlyContinue
        $snap = Get-VMSnapshot -VMName $vm -Name $name -ErrorAction SilentlyContinue
        if (-not $snap) { $snap = Get-VMSnapshot -VMName $vm -Name clean }   # x86-vm-b has no 1node checkpoint
        Restore-VMSnapshot -VMSnapshot $snap -Confirm:$false
    }
    foreach ($vm in $start) { Start-VM -Name $vm }
    Log "restored $name, started $($start -join ', ')"
    $hosts = ($start | ForEach-Object { if ($_ -eq "x86-vm-a") { "192.168.77.11" } else { "192.168.77.12" } }) -join " "
    $rc = C "rm -f ~/.ssh/cm/*; for h in $hosts; do for i in `$(seq 150); do ssh -o ConnectTimeout=3 bench@`$h true 2>/dev/null && break; sleep 2; done; done"
}
function Kube([string]$name) {   # the matching kubeconfig, then wait until the API answers and every node is Ready
    if ((C "cp ~/.kube/$name.yaml ~/.kube/config && bash -c 'source ~/bench/tests/lib.sh; wait_platform k8s' && kubectl get nodes") -ne 0) {
        Log "Kube ${name}: platform not ready" }
}
function T6([string]$s, [string]$v) {
    $off = [int](& $ssh -F $cfg x86-vm-c "$offEnv bash ~/bench/tests/t6_node.sh offs $s")
    $runs = if ($Trial) { 1 } else { 5 }
    for ($r = 1; $r -le $runs; $r++) {
        $e = "$envs $offEnv"
        if ((C "$e bash ~/bench/tests/t6_node.sh prep $s $v $r") -ne 0) { Log "T6 $s $v run ${r}: prep FAILED"; return }
        [void](C "$e bash ~/bench/tests/t6_node.sh start $s $v $r")
        Start-Sleep -Seconds 10
        [void](C "$e bash ~/bench/tests/t6_node.sh mark $s $v $r before")
        Stop-VM -Name x86-vm-b -TurnOff -Force
        [void](C "$e bash ~/bench/tests/t6_node.sh mark $s $v $r after")
        Log "T6 $s $v run ${r}: x86-vm-b off for $off s"
        Start-Sleep -Seconds $off
        Start-VM -Name x86-vm-b
        [void](C "$e bash ~/bench/tests/t6_node.sh mark $s $v $r on")
        if ((C "$e bash ~/bench/tests/t6_node.sh finish $s $v $r") -ne 0) { Log "T6 $s $v run ${r}: finish FAILED" }
    }
}

Log "==== run_all start (trial: $Trial; setups: $($Setups -join ','); tests: $($Only -join ','))"
try {
    if ($Only -contains "baseline") {
        Restore "clean" @("x86-vm-a")
        if ((C "$envs bash ~/bench/tests/t1_idle.sh none platform") -ne 0) { Log "T1 baseline FAILED" }
    }
    foreach ($s in $Setups) {
        $one = @("t1", "t3", "t4", "t5") | Where-Object { $Only -contains $_ }
        if ($one) {
            Restore "$s-1node" @("x86-vm-a")
            if ($s -ne "compose") { Kube "$s-1node" }
            $tests = @()
            if ($Only -contains "t1") { $tests += "t1_idle.sh $s platform", "t1_idle.sh $s app" }
            if ($Only -contains "t3") { $tests += "t3_crash.sh $s" }
            if ($Only -contains "t4") { $tests += "t4_reboot.sh $s" }
            if ($Only -contains "t5") { $tests += "t5_update.sh $s default", "t5_update.sh $s best" }
            foreach ($t in $tests) { if ((C "$envs bash ~/bench/tests/$t") -ne 0) { Log "FAILED: $t" } else { Log "ok: $t" } }
        }
        if ($Only -contains "t6") {
            Restore "$s-2node" @("x86-vm-a", "x86-vm-b")
            if ($s -ne "compose") { Kube "$s-2node" }
            $variants = if ($s -eq "compose") { @("default") } else { @("default", "best", "tuned") }
            foreach ($v in $variants) { T6 $s $v; Log "T6 $s $v done" }
        }
    }
    Log "==== run_all DONE"
} catch {
    Log "==== run_all STOPPED: $($_.Exception.Message) (line $($_.InvocationInfo.ScriptLineNumber))"
}
