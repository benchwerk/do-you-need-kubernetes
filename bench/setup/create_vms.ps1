# Create the three study VMs from the Ubuntu 24.04 cloud image, unattended (no installer, no password).
# Elevated PowerShell. Expects, under $Dir:
#   img\base.vhd          from qcow2_to_vhd.py (the official cloud image, SHA-256 checked)
#   seed\<vm>\...         from make_seeds.py (cloud-init NoCloud: hostname, fixed IP, user bench with an SSH key)
# Does: internal switch bw-bench + NAT (192.168.77.0/24, host .1); per VM a dynamic VHDX copy of the image (grown to
# 40/40/30 GB; cloud-init grows the root partition on first boot), a 64 MB FAT disk labelled CIDATA with the seed,
# Generation 2 VM, static memory, Secure Boot with the UEFI CA template; starts the VMs. Log: $Dir\create_vms.log
param([string]$Dir = "C:\HyperV\benchwerk")
$ErrorActionPreference = "Stop"
Start-Transcript -Path "$Dir\create_vms.log" -Force | Out-Null
try {
    $Switch = "bw-bench"
    if (-not (Get-VMSwitch -Name $Switch -ErrorAction SilentlyContinue)) {
        New-VMSwitch -Name $Switch -SwitchType Internal | Out-Null
        Start-Sleep -Seconds 3
        $if = Get-NetAdapter | Where-Object { $_.Name -like "*($Switch)*" }
        New-NetIPAddress -IPAddress 192.168.77.1 -PrefixLength 24 -InterfaceIndex $if.ifIndex | Out-Null
        Write-Host "switch $Switch created, host 192.168.77.1"
    }
    if (-not (Get-NetNat -Name $Switch -ErrorAction SilentlyContinue)) {
        New-NetNat -Name $Switch -InternalIPInterfaceAddressPrefix 192.168.77.0/24 | Out-Null
        Write-Host "NAT $Switch created"
    }
    if (-not (Test-Path "$Dir\img\base.vhdx")) {
        Convert-VHD -Path "$Dir\img\base.vhd" -DestinationPath "$Dir\img\base.vhdx" -VHDType Dynamic
        Write-Host "base.vhdx created"
    }
    $spec = [ordered]@{ "x86-vm-a" = @(2, 4GB, 40GB); "x86-vm-b" = @(2, 4GB, 40GB); "x86-vm-c" = @(1, 2GB, 30GB) }
    foreach ($vm in $spec.Keys) {
        if (Get-VM -Name $vm -ErrorAction SilentlyContinue) { Write-Host "$vm exists, skipped"; continue }
        $cpu, $mem, $disk = $spec[$vm]
        $vd = "$Dir\$vm"
        New-Item -ItemType Directory -Force $vd | Out-Null
        Copy-Item "$Dir\img\base.vhdx" "$vd\disk.vhdx" -Force
        Resize-VHD -Path "$vd\disk.vhdx" -SizeBytes $disk
        # seed disk: FAT, label CIDATA (cloud-init NoCloud reads it on first boot)
        $seed = "$vd\seed.vhdx"
        if (Test-Path $seed) { Remove-Item $seed -Force }
        New-VHD -Path $seed -SizeBytes 64MB -Dynamic | Out-Null
        $d = Mount-VHD -Path $seed -Passthru | Get-Disk
        Initialize-Disk -Number $d.Number -PartitionStyle MBR
        $p = New-Partition -DiskNumber $d.Number -UseMaximumSize -AssignDriveLetter
        Format-Volume -Partition $p -FileSystem FAT32 -NewFileSystemLabel CIDATA -Confirm:$false | Out-Null
        $letter = (Get-Partition -DiskNumber $d.Number | Where-Object DriveLetter).DriveLetter
        Copy-Item "$Dir\seed\$vm\*" "${letter}:\"
        Dismount-VHD -Path $seed
        New-VM -Name $vm -Generation 2 -MemoryStartupBytes $mem -VHDPath "$vd\disk.vhdx" -SwitchName $Switch -Path $Dir | Out-Null
        Set-VM -Name $vm -ProcessorCount $cpu -StaticMemory -AutomaticCheckpointsEnabled $false -CheckpointType Standard
        Add-VMHardDiskDrive -VMName $vm -Path $seed
        Set-VMFirmware -VMName $vm -EnableSecureBoot On -SecureBootTemplate MicrosoftUEFICertificateAuthority
        Start-VM -Name $vm
        Write-Host "$vm created and started ($cpu vCPU, $($mem / 1GB) GB, disk $($disk / 1GB) GB)"
    }
    Get-VM -Name x86-vm-* | Format-Table Name, State, ProcessorCount, MemoryStartup -AutoSize | Out-String | Write-Host
    Write-Host "DONE"
} catch {
    Write-Host "FAILED: $($_.Exception.Message) at line $($_.InvocationInfo.ScriptLineNumber)"
} finally {
    Stop-Transcript | Out-Null
}
