#cloud-config
ssh_pwauth: yes
users:
  - name: debian
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    ssh_authorized_keys:
      - ${ssh_public_key}
chpasswd:
  list: |
    debian:CHme1234
  expire: False
runcmd:
  - ip link set dev eth0 mtu 1450
  - iptables -t mangle -A POSTROUTING -p tcp --tcp-flags SYN,RST, SYN -j TCMPSS --clamp-mss-to-pmtu
