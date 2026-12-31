# Инфраструктура как код

**Цель работы** — развернуть инфраструктуру в Yandex Cloud с помощью Terraform, Ansible, Docker и Kubernetes, разместить в ней веб-приложение, а затем изменить вычислительные ресурсы и состав пользователей.

<img width="882" height="676" alt="image" src="https://github.com/user-attachments/assets/033d4849-5d65-49e6-921f-b8ba7696c7a5" />


| Инструмент | Назначение в проекте | Файлы проекта |
|---|---|---|
| Terraform | Создание и изменение виртуальных машин, сетей, подсетей, статических IP и групп безопасности | `terraform_yc/main.tf`, `terraform_yc/cloud-config.tpl` |
| Ansible | Подготовка ОС, установка Docker и containerd, настройка пользователей, инициализация K8s, сборка образов и деплой | `ansible/ansible.cfg`, `ansible/inventory.ini`, `ansible/playbook.yml`, `ansible/k8s-cluster.yml`, `ansible/deploy-app.yml`, `ansible/update_inventory.sh` |
| Docker | Сборка образов приложения (БД, backend, frontend) и локальная проверка | `app/app/db/Dockerfile`, `app/app/backend/Dockerfile`, `app/app/frontend/Dockerfile`, `app/app/docker-compose.yml` |
| Kubernetes | Управление репликами приложения, сервисами, конфигурациями и сетевым доступом | `k8s/namespace.yaml`, `k8s/db.yaml`, `k8s/backend.yaml`, `k8s/frontend-nginx-config.yaml`, `k8s/frontend.yaml` |

---

## 1. Создание облачной инфраструктуры с помощью Terraform

В манифестах Terraform были описаны облачная сеть `k8s-network`, две подсети в разных зонах доступности, группа безопасности `ssh-sg` и две виртуальные машины на базе **Debian 12 (Bookworm)**:

- `k8s-control-plane` — зона `ru-central1-d`, подсеть `192.168.10.0/24`, внутренний IP `192.168.10.x`;
- `k8s-worker` — зона `ru-central1-a` (в дальнейшем `ru-central1-e`), подсеть `192.168.20.0/24`, внутренний IP `192.168.20.x`.

Каждой ВМ было выделено 2 vCPU и 4 ГиБ RAM. Для доступа использовалась группа безопасности `ssh-sg`, в которой разрешались:

- `TCP/22` — SSH;
- `TCP/6443` — Kubernetes API;
- `TCP/10250` — kubelet;
- `TCP/30000–32767` — NodePort;
- `UDP/4789` — Calico VXLAN (позже заменено/дополнено на `UDP/8472` для Flannel VXLAN);
- `ANY` egress.

Первичная инициализация Terraform и применение конфигурации выполнялись с локальной машины с использованием сервисного аккаунта (`service_account_key_file = "${path.module}/key.json"`).

<img width="735" height="539" alt="image" src="https://github.com/user-attachments/assets/7ae60dc0-1a4f-44a8-9f67-436f14548312" />

> *Рисунок 1. Создание сетевых ресурсов и виртуальных машин через Terraform.*

### Проблемы квот и размещение ВМ в разных зонах

При попытке создать обе ВМ в одной зоне доступности возникла ошибка `ResourceExhausted`:

1. квота на суммарный объём дисков `network-hdd` в одной зоне — **20 ГБ**;
2. квота на количество vCPU в одной зоне — **2 ядра** (для двух ВМ по 2 vCPU не хватало).

Для решения проблемы ВМ и их диски были разнесены по двум зонам доступности (`ru-central1-d` и `ru-central1-a`), а также созданы две отдельные подсети `subnet-1` (`192.168.10.0/24`) и `subnet-2` (`192.168.20.0/24`), объединённые в одну сеть `k8s-network`.

<img width="735" height="539" alt="image" src="https://github.com/user-attachments/assets/59634cb2-4b8d-4913-a611-3fbbf3ba5ba7" />

> *Рисунок 2. Создание VM, дисков, сетей и подсетейс помощью terraform apply*

### Настройка SSH-доступа и `cloud-config.tpl`

Для первичной инициализации пользователя `debian` и добавления SSH-ключа использовался шаблон `cloud-config.tpl`, подставляемый через `templatefile()`:

## 2. Подготовка виртуальных машин с помощью Ansible
Для автоматизации настройки и развёртывания использовались три основных плейбука (playbook.yml, k8s-cluster.yml, deploy-app.yml) и вспомогательный скрипт update_inventory.sh для генерации inventory.ini из terraform output.

Настройка ansible.cfg и inventory.ini
В ansible.cfg были заданы параметры подключения и устойчивости к сетевым таймаутам.

Также был создан скрипт для быстрого обновления inventory.ini update_inventory.sh

<img width="981" height="543" alt="image" src="https://github.com/user-attachments/assets/10471b06-de67-4140-8696-72199af5f795" />

> *Рисунок 3. Проверка доступности узлов через Ansible.*

##Плейбук playbook.yml: пакеты, Docker/containerd, пользователи  


Плейбуком playbook.yml на обеих ВМ были выполнены:

обновление пакетов (apt update && upgrade);

установка предварительных пакетов (ca-certificates, curl, gnupg, lsb-release, software-properties-common);

добавление GPG-ключа и репозитория Docker для Debian (https://download.docker.com/linux/debian {{ ansible_distribution_release }} stable — после исправления ошибки с репозиторием ubuntu bookworm);

установка docker-ce, docker-ce-cli, containerd.io, docker-buildx-plugin, docker-compose-plugin;

создание пользователей developer и admin, добавление обоих в группу docker (работа с Docker без sudo), а admin — в группу sudo с беспарольным sudo (/etc/sudoers.d/90-admin-nopasswd);

копирование публичного SSH-ключа новым пользователям через ansible.posix.authorized_key.

<img width="979" height="106" alt="image" src="https://github.com/user-attachments/assets/08af52a2-80f9-44b4-91c7-6d29f8fde81b" />

> *Рисунок 4. Успешное выполнение плейбука подготовки (playbook.yml).*


<img width="639" height="71" alt="image" src="https://github.com/user-attachments/assets/e50cb2e9-9156-4466-96d7-862661dee068" />

> *Рисунок 5. Пользователи developer и admin работают с Docker без sudo.*

## 3. Развёртывание кластера Kubernetes и настройка доступа


Плейбук k8s-cluster.yml выполняет полную настройку кластера:

Включает CRI-плагин в /etc/containerd/config.toml (disabled_plugins = []) и устанавливает SystemdCgroup = true.

Выполняет kubeadm init --apiserver-advertise-address=<IP> --pod-network-cidr=10.244.0.0/16 на control-plane.

Устанавливает сетевой плагин (CNI).

Присоединяет worker-vm командой kubeadm join.

Раскладывает kubeconfig (/etc/kubernetes/admin.conf) пользователям debian, developer, admin на обеих ВМ с правами 0600.

Выбор CNI: переход с Calico на Flannel
Первоначально предпринималась попытка установить Calico v3.33.1 через Tigera Operator. Однако на Kubernetes v1.38.0 возникли проблемы совместимости:

под calico-node оставался в 0/1 Running;

в логах фиксировались ошибки BIRD is not ready и отсутствие /etc/calico/confd/config/bird.cfg;

IPPool застревал в состоянии Terminating из-за финализаторов.

Для стабильной работы учебного кластера было принято решение перейти на Flannel (VXLAN, UDP 8472), который не требует BIRD/Tigera Operator и использует дефолтный Pod CIDR 10.244.0.0/16.

Плейбуком k8s-cluster.yml автоматически выполняется очистка старых конфигураций (kubeadm reset, очистка /etc/cni/net.d), повторная инициализация с --pod-network-cidr=10.244.0.0/16, установка Flannel (kube-flannel.yml) и ожидание готовности подов и узлов.

<img width="1096" height="541" alt="image" src="https://github.com/user-attachments/assets/85dfa780-db5f-48fc-a479-cc9bee8b71b2" />

> *Рисунок 6. Узлы control-plane и worker-vm в состоянии Ready, системные поды и Flannel в Running.*

Проверка доступа без sudo  
От имени developer и admin на обеих ВМ выполнялась команда:

kubectl get nodes

<img width="578" height="77" alt="image" src="https://github.com/user-attachments/assets/b650b954-a496-43f8-a0d7-2569b4ac4512" />

> *Рисунок 7. Работа с Kubernetes без sudo для пользователей developer и admin.*

## 4. Разработка приложения и сборка Docker-образов

В проекте использовано трёхкомпонентное веб-приложение (Todo), размещённое в каталоге app/app:

db — postgres:15-alpine с инициализацией через init.sql (todo_user, пароль pass, БД todo);

backend — Python 3.11 (Flask + Gunicorn), слушает порт 5000, подключается к БД по DATABASE_HOST=db;

frontend — nginx:alpine, раздаёт статику и проксирует /api/ на сервис backend:5000.


Автоматизация сборки и доставки образов
Плейбук deploy-app.yml автоматически:

Копирует исходники приложения на worker-vm.

Заменяет в frontend/app.js захардкоженный http://localhost:5000 на относительный путь, чтобы запросы шли через Nginx-прокси /api/....

Собирает три образа: todo-db:1.0, todo-backend:1.0, todo-frontend:1.0.

Сохраняет образы в архив и импортирует их в containerd в namespace k8s.io на обоих узлах (ctr -n k8s.io images import -).

<img width="1091" height="565" alt="image" src="https://github.com/user-attachments/assets/52712c24-cb71-49a1-8d4d-408a041060cc" />

> *Рисунок 8. Автоматическая сборка образов и импорт в containerd на узлах кластера.*

## 5. Развёртывание приложения и сохранение версии v1.0

Kubernetes-манифесты (k8s/)
namespace.yaml — namespace todo.

db.yaml — Secret postgres-secret, PV postgres-pv (hostPath: /var/lib/postgresql-data, storageClassName: ""), PVC postgres-pvc (2Gi), Deployment db, Service db (ClusterIP, порт 5432).

backend.yaml — Deployment backend, Service backend (5000).

frontend-nginx-config.yaml — ConfigMap с конфигурацией Nginx (location /api/ { proxy_pass http://backend:5000/api/; }).

frontend.yaml — Deployment frontend с монтированием ConfigMap в /etc/nginx/conf.d/default.conf, Service frontend типа NodePort (30080 -> 80)

Сохранение версии v1.0 в Git
Весь инфраструктурный код, плейбуки Ansible, исходники приложения, Dockerfile и Kubernetes-манифесты были добавлены в единый репозиторий ~/iac_project (вложенный .git из app/ был удалён). В .gitignore исключены .terraform/, *.tfstate*, key.json, *.tar.gz, *.retry.

После коммита, соответствующего этапам 1–7, был создан аннотированный тег:

git tag -a v1.0 -m "v1.0: Stages 1-7. Terraform VMs, Ansible Docker/users, K8S cluster, app Docker+K8S manifests"  
git push origin main --tags


<img width="750" height="200" alt="image" src="https://github.com/user-attachments/assets/555d6890-2381-46a8-81c1-1515a80190e5" />

> *Рисунок 9. Версии инфраструктуры и приложения (v1.0 и v2.0).*

## 6. Изменение инфраструктуры и развёртывание версии v2.0

На этапах 8–11 были изменены вычислительные ресурсы, состав пользователей и выполнено повторное развёртывание инфраструктуры и приложения полностью из кода.

Сравнение версий v1.0 и v2.0

| Параметр | v1.0 | v2.0 |
|---|---|---|
| RAM  | 4 Gb | 6 Gb |
| Доля vCPU | 100% | 50% на CP|
| Пользователи на обеих ВМ | developer, admin | developer, admin, devops |
| Доступ devops к K8s | - | kubeconfig разложен через Ansible |
| Git-версия | v1.0 | v2.0 |

---

Изменения в Terraform (terraform_yc/main.tf)  
В блоке resources для worker-vm (и/или cp-vm) был увеличен объём оперативной памяти, изменена core_fraction, а в группе безопасности ssh-sg добавлено правило UDP/8472 для Flannel VXLAN.

<img width="560" height="330" alt="image" src="https://github.com/user-attachments/assets/8fc170ff-f58d-4916-ba1a-e83390e87d91" />

> *Рисунок 10. Изменение ресурсов ВМ и правил группы безопасности в Terraform.*


Изменения в Ansible (playbook.yml и k8s-cluster.yml)

В playbook.yml в цикл создания пользователей добавлен devops (группы docker,sudo), обновлён список для authorized_key.

В k8s-cluster.yml в задачи создания /home/<user>/.kube и копирования kubeconfig добавлен пользователь devops.

##Подъём новой инфраструктуры с приложением

Полный цикл развёртывания с локальной машины (без ручных заходов на ВМ):

cd ~/iac_project/terraform_yc
terraform apply -auto-approve

cd ~/iac_project/ansible
./update_inventory.sh
ansible all -m ping
ansible-playbook playbook.yml
ansible-playbook k8s-cluster.yml
ansible-playbook deploy-app.yml

Версии v1.0 и v2.0 зафиксированы в Git

## Выводы

В Yandex Cloud была развёрнута инфраструктура из двух виртуальных машин (control-plane и worker), расположенных в разных зонах доступности для обхода зональных квот на vCPU и диски. С помощью Terraform и Ansible автоматизированы создание ВМ, настройка cloud-init и SSH, установка Docker и containerd, создание пользователей developer, admin и devops с доступом к Docker и Kubernetes без sudo.

Развёрнут кластер Kubernetes v1.38 (1 CP + 1 Worker) с сетевым плагином Flannel (10.244.0.0/16), настроен доступ через персональные kubeconfig. Трёхуровневое приложение (PostgreSQL + Flask/Gunicorn + Nginx) упаковано в Docker-образы, доставлено в containerd и развёрнуто в Kubernetes с доступом через NodePort 30080.

Обе версии инфраструктуры (v1.0 и v2.0) зафиксированы в Git с помощью аннотированных тегов. Изменения ресурсов (RAM/CPU) и состава пользователей внесены декларативно в код, после чего новая инфраструктура с приложением поднята полностью автоматически командами Terraform и Ansible без ручного входа на виртуальные машины.
