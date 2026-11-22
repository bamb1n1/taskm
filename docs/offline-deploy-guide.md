# Офлайн-развёртывание Task Manager

1. На машине с интернетом выполните `./prepare_offline.sh`.
2. Скопируйте папку `offline_bundle/` целиком на USB-носитель.
3. На целевом сервере (Docker Engine + Compose v2 уже установлены):
   - `cp .env.example .env` и заполните все пароли и JWT_SECRET_KEY;
   - `./deploy_offline.sh`.
4. Откройте `http://<IP-сервера>:8080` и войдите под учётной записью Администратора.
