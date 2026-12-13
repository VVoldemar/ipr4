# Запуск

```bash
yc init
mkdir -p ~/.ssh
test -f ~/.ssh/ipr4.pub || ssh-keygen -t ed25519 -f ~/.ssh/ipr4
export YC_TOKEN="$(yc iam create-token)"
export TF_VAR_folder_id="$(yc config get folder-id)"
zip -j api.zip api.py requirements.txt
terraform init
read -rp "Разрешённый IPv4 с маской /32: " TF_VAR_admin_cidr
export TF_VAR_admin_cidr
terraform plan
terraform apply
```


```bash
terraform destroy
```
