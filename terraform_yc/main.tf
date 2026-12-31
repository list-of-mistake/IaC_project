terraform {
  required_providers {
    yandex = {
      source = "yandex-cloud/yandex"
    }
  }
}

provider "yandex" {
  cloud_id = "b1g99dmjfjj6ckghn547"
  folder_id = "b1gvpss0vm7sugkp8gts"
  zone = "ru-central1-d" # Зона доступности по умолчанию
  service_account_key_file = "${path.module}/key.json"
}

# Облачная сеть
resource "yandex_vpc_network" "network-1" {
  name = "k8s-network"
}

# Подсеть
resource "yandex_vpc_subnet" "subnet-1" {
  name           = "k8s-subnet"
  zone           = "ru-central1-d"
  network_id     = yandex_vpc_network.network-1.id
  v4_cidr_blocks = ["192.168.10.0/24"]
}

resource "yandex_vpc_subnet" "subnet-2" {
  name   = "k8s-subnet-a"
  zone   = "ru-central1-a"
  network_id  = yandex_vpc_network.network-1.id
  v4_cidr_blocks = ["192.168.20.0/24"]
}

#security group
resource "yandex_vpc_security_group" "ssh-sg" {
  name		= "ssh-sg"
  network_id	= yandex_vpc_network.network-1.id
  ingress {
    protocol	= "UDP"
    description	= "Flannel VXLAN"
    v4_cidr_blocks = ["0.0.0.0/0"]
    port	= 8472
  }

  ingress {
    protocol	= "TCP"
    description = "K8s API"
    v4_cidr_blocks = ["0.0.0.0/0"]
    port	= 6443 
  }

  ingress {
    protocol	= "TCP"
    description = "K8s kubelet"
    v4_cidr_blocks = ["0.0.0.0/0"]
    port	= 10250 
  }

  ingress {
    protocol	= "TCP"
    description = "K8s NodePort"
    v4_cidr_blocks = ["0.0.0.0/0"]
    from_port	= 30000
    to_port	= 32767 
  }

  ingress {
    protocol	= "UDP"
    description = "Calico VXLAN"
    v4_cidr_blocks = ["0.0.0.0/0"]
    port	= 4789 
  }


  ingress {
    protocol	= "TCP"
    description = "SSH"
    v4_cidr_blocks = ["0.0.0.0/0"]
    port	= 22
  }

  egress {
    protocol	= "ANY"
    description = "any"
    v4_cidr_blocks = ["0.0.0.0/0"]
  }
}

# Загрузочный диск для Control Plane (20 ГБ)
resource "yandex_compute_disk" "boot-disk-cp" {
  name     = "boot-disk-cp"
  type     = "network-hdd"
  zone     = "ru-central1-d"
  size     = "20"
  image_id = "fd83anp6cr7rbbs16uf6"
}

# Загрузочный диск для Worker (20 ГБ)
resource "yandex_compute_disk" "boot-disk-worker" {
  name     = "boot-disk-worker"
  type     = "network-hdd"
  zone     = "ru-central1-a"
  size     = "20"
  image_id = "fd83anp6cr7rbbs16uf6" 
}

# Виртуальная машина 1: Control Plane (2 vCPU, 4 ГБ RAM)
resource "yandex_compute_instance" "cp-vm" {
  name        = "k8s-control-plane"
  platform_id = "standard-v3"
  zone = "ru-central1-d"
  resources {
    cores  = 2
    core_fraction = 50
    memory = 6
  }
  boot_disk {
    disk_id = yandex_compute_disk.boot-disk-cp.id
  }
  network_interface {
    subnet_id = yandex_vpc_subnet.subnet-1.id
    nat       = true # Публичный IP-адрес
    security_group_ids = [yandex_vpc_security_group.ssh-sg.id]
  }
  metadata = {
    user-data = templatefile("${path.module}/cloud-config.tpl", {
    ssh_public_key = trimspace(file("/home/vboxuser/.ssh/id_rsa.pub")) # Путь к вашему публичному SSH-ключу
  })
  }
}

# Виртуальная машина 2: Worker (2 vCPU, 4 ГБ RAM)
resource "yandex_compute_instance" "worker-vm" {
  name        = "k8s-worker"
  platform_id = "standard-v3"
  zone = "ru-central1-a"
  resources {
    cores  = 2
    core_fraction = 100
    memory = 6
  }
  boot_disk {
    disk_id = yandex_compute_disk.boot-disk-worker.id
  }
  network_interface {
    subnet_id = yandex_vpc_subnet.subnet-2.id
    nat       = true
    security_group_ids = [yandex_vpc_security_group.ssh-sg.id]
  }
  metadata = {
    user-data = templatefile("${path.module}/cloud-config.tpl", {
    ssh_public_key = trimspace(file("/home/vboxuser/.ssh/id_rsa.pub")) # Путь к вашему публичному SSH-ключу
  })
  }
}

# Вывод внешних IP-адресов созданных ВМ
output "cp_external_ip" {
  value = yandex_compute_instance.cp-vm.network_interface.0.nat_ip_address
}

output "worker_external_ip" {
  value = yandex_compute_instance.worker-vm.network_interface.0.nat_ip_address
}
