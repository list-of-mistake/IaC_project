#cloud-config
ssh_pwauth: yes
users:
  - name: ubuntu
    sudo: ALL=(ALL) NOPASSWD:ALL
    shell: /bin/bash
    ssh_authorized_keys:
      - ${ssh_public_key}
chpasswd:
  list: |
    ubuntu:CHme1234
  expire: False
