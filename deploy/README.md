# Despliegue en el VPS (Ubuntu 24.04)

La guía paso a paso para el usuario está en el PDF "Como publicar la app en el VPS". Aquí, lo técnico.

| Archivo | Qué hace |
|---|---|
| `config.sh` | Valores compartidos: dominio, carpetas, usuario, base de datos, puerto. |
| `setup-server.sh` | Instalación inicial, como root. Se puede volver a correr: no toca el `.env`, la base ni el sitio de Nginx que ya existan. |
| `update.sh` | Saca una copia, descarga los dos repositorios (`git pull`), aplica las migraciones, compila el frontend y reinicia la API. |
| `backup.sh` | `pg_dump` y un `tar` de las fotos en `/var/backups/inversiones`. Guarda 14 días. Lo ejecuta cron a las 2:30 a. m. |
| `nginx.conf` | Sitio de Nginx: entrega el frontend y reenvía `/api` a Node. Redirige `www` al dominio principal. Certbot le agrega el HTTPS. |
| `inversiones-api.service` | Servicio de systemd para la API. Corre con el usuario `inversiones`, no como root. |

## Arquitectura en el servidor

- **Un solo dominio:**
  - Nginx entrega `/var/www/inversiones` (la carpeta `dist/` del frontend);
  - `/api/` va a `127.0.0.1:3000`;
  - por eso el frontend usa `VITE_API_URL=/api` y no hace falta CORS.
- **Carpetas:**
  - código en `/opt/inversiones/{backend,frontend}`;
  - fotos en `/var/lib/inversiones/storage` (`STORAGE_DRIVER=local`);
  - copias en `/var/backups/inversiones`.
- **Base de datos:** PostgreSQL en el mismo servidor, que solo acepta conexiones desde el propio equipo (localhost). Usuario y base: `inversiones` / `loan_management`.
- **El archivo `.env`:**
  - lo genera `setup-server.sh` con `DB_PASSWORD` y `JWT_SECRET` al azar, con permisos `600`;
  - la contraseña del administrador no se guarda ahí: se pasa al seed solo por variables de entorno.
- **Firewall:** `ufw` solo deja entrar por SSH, el 80 y el 443. Además corre fail2ban para SSH.

## Comandos

```bash
systemctl status inversiones-api
journalctl -u inversiones-api -f
bash /opt/inversiones/backend/deploy/update.sh
```
