"""Write the cloud-init NoCloud seed files (meta-data, user-data, network-config) for the three VMs.

  python make_seeds.py <ssh key path without .pub> <output dir>

Each VM: hostname, user `bench` (SSH key only, password login off, passwordless sudo), fixed IPv4 on the bench
switch. x86-vm-c (the client) also receives the private key, so it can reach x86-vm-a and -b (lab VMs on a private
Hyper-V switch). create_vms.ps1 copies each folder onto a small FAT disk labelled CIDATA.
"""
import os
import sys

import yaml

key, out = sys.argv[1], sys.argv[2]
pub = open(key + ".pub").read().strip()
priv = open(key).read()
for vm, ip in [("x86-vm-a", 11), ("x86-vm-b", 12), ("x86-vm-c", 13)]:
    d = os.path.join(out, vm)
    os.makedirs(d, exist_ok=True)
    meta = {"instance-id": f"{vm}-1", "local-hostname": vm}
    net = {"version": 2, "ethernets": {"eth0": {
        "match": {"driver": "hv_netvsc"}, "set-name": "eth0",
        "addresses": [f"192.168.77.{ip}/24"],
        "routes": [{"to": "default", "via": "192.168.77.1"}],
        "nameservers": {"addresses": ["1.1.1.1", "8.8.8.8"]}}}}
    user = {"hostname": vm, "manage_etc_hosts": True, "ssh_pwauth": False,
            "users": [{"name": "bench", "groups": ["sudo"], "shell": "/bin/bash",
                       "sudo": "ALL=(ALL) NOPASSWD:ALL", "lock_passwd": True, "ssh_authorized_keys": [pub]}],
            "package_update": False, "package_upgrade": False}
    if vm == "x86-vm-c":
        user["write_files"] = [
            {"path": "/home/bench/.ssh/id_ed25519", "owner": "bench:bench", "permissions": "0600", "defer": True, "content": priv},
            {"path": "/home/bench/.ssh/id_ed25519.pub", "owner": "bench:bench", "permissions": "0644", "defer": True, "content": pub + "\n"}]
    for name, obj, head in [("meta-data", meta, ""), ("network-config", net, ""), ("user-data", user, "#cloud-config\n")]:
        with open(os.path.join(d, name), "w", newline="\n") as f:
            f.write(head + yaml.safe_dump(obj, sort_keys=False))
    print("seed written:", d)
