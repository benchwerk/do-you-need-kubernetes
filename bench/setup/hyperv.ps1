# Hyper-V machines for the study. Run on the Windows host in an elevated PowerShell (Run as administrator).
#   .\hyperv.ps1 create -Iso C:\path\ubuntu-24.04.x-live-server-amd64.iso   # switch, NAT, 3 VMs (then install Ubuntu by hand)
#   .\hyperv.ps1 checkpoint -Name clean -Vms x86-vm-a,x86-vm-b,x86-vm-c       # checkpoint (default: a and b)
#   .\hyperv.ps1 restore -Name k3s-1node [-Vms x86-vm-a]                     # restore + start
#   .\hyperv.ps1 stopvm -Vms x86-vm-b  /  startvm -Vms x86-vm-b
#   .\hyperv.ps1 list
# Machines (naming_convention.md §3): x86-vm-a, x86-vm-b (under test: 2 vCPU, 4 GB static), x86-vm-c (client: 1 vCPU,
# 2 GB static). Static memory so the guest sees a fixed 4 GB; no dynamic memory, no memory ballooning.
param(
    [Parameter(Position = 0, Mandatory = $true)][ValidateSet("create", "checkpoint", "restore", "stopvm", "startvm", "list")][string]$Action,
    [string]$Iso,
    [string]$Name,
    [string[]]$Vms = @("x86-vm-a", "x86-vm-b"),   # vm-c (client, holds the results) only when named
    [string]$Dir = "C:\HyperV\benchwerk"
)
$ErrorActionPreference = "Stop"
$Switch = "bw-bench"

switch ($Action) {
    "create" {
        if (-not $Iso -or -not (Test-Path $Iso)) { throw "Pass -Iso with the Ubuntu 24.04 live server ISO path" }
        if (-not (Get-VMSwitch -Name $Switch -ErrorAction SilentlyContinue)) {
            New-VMSwitch -Name $Switch -SwitchType Internal | Out-Null
            $if = Get-NetAdapter | Where-Object { $_.Name -like "*($Switch)*" }
            New-NetIPAddress -IPAddress 192.168.77.1 -PrefixLength 24 -InterfaceIndex $if.ifIndex | Out-Null
        }
        if (-not (Get-NetNat -Name $Switch -ErrorAction SilentlyContinue)) {
            New-NetNat -Name $Switch -InternalIPInterfaceAddressPrefix 192.168.77.0/24 | Out-Null
        }
        $spec = @{ "x86-vm-a" = @(2, 4GB, 40GB); "x86-vm-b" = @(2, 4GB, 40GB); "x86-vm-c" = @(1, 2GB, 30GB) }
        foreach ($vm in $spec.Keys) {
            if (Get-VM -Name $vm -ErrorAction SilentlyContinue) { Write-Host "$vm exists, skipped"; continue }
            $cpu, $mem, $disk = $spec[$vm]
            New-Item -ItemType Directory -Force "$Dir\$vm" | Out-Null
            New-VM -Name $vm -Generation 2 -MemoryStartupBytes $mem -NewVHDPath "$Dir\$vm\disk.vhdx" -NewVHDSizeBytes $disk -SwitchName $Switch -Path $Dir | Out-Null
            Set-VM -Name $vm -ProcessorCount $cpu -StaticMemory -AutomaticCheckpointsEnabled $false -CheckpointType Standard
            Set-VMFirmware -VMName $vm -SecureBootTemplate MicrosoftUEFICertificateAuthority
            $dvd = @(Get-VMDvdDrive -VMName $vm)
            if ($dvd.Count -eq 0) { Add-VMDvdDrive -VMName $vm -Path $Iso } else { Set-VMDvdDrive -VMDvdDrive $dvd[0] -Path $Iso }
            Set-VMFirmware -VMName $vm -FirstBootDevice (@(Get-VMDvdDrive -VMName $vm)[0])
            Write-Host "created $vm ($cpu vCPU, $($mem/1GB) GB)"
        }
        Write-Host "Next: start each VM, install Ubuntu (SETUP.md step 2), then remove the DVD: Remove-VMDvdDrive"
    }
    "checkpoint" { foreach ($vm in $Vms) { Checkpoint-VM -Name $vm -SnapshotName $Name; Write-Host "checkpoint $Name on $vm" } }
    "restore" {
        foreach ($vm in $Vms) {
            Stop-VM -Name $vm -TurnOff -Force -ErrorAction SilentlyContinue
            Restore-VMSnapshot -VMName $vm -Name $Name -Confirm:$false
            Start-VM -Name $vm
            Write-Host "restored $Name on $vm and started"
        }
    }
    "stopvm" { foreach ($vm in $Vms) { Stop-VM -Name $vm -TurnOff -Force; Write-Host "$vm powered off (hard)" } }
    "startvm" { foreach ($vm in $Vms) { Start-VM -Name $vm; Write-Host "$vm started" } }
    "list" { Get-VM | Where-Object Name -like "x86-vm-*" | Format-Table Name, State, CPUUsage, MemoryAssigned; Get-VMSnapshot -VMName x86-vm-* | Format-Table VMName, Name, CreationTime }
}
