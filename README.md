# Deploy and Host Seafile on Railway

[![Deploy on Railway](https://railway.com/button.svg)](https://railway.com/deploy/seafile-server?referralCode=sLjDXb&utm_medium=integration&utm_source=button&utm_campaign=seafile)

[Seafile](https://github.com/haiwen/seafile) is an open-source file sync and share server, a self-hosted Dropbox or Google Drive: libraries that sync to desktop and mobile clients, share links with passwords and expiry, groups, file history and trash, in-browser previews, and client-side encrypted libraries. This template runs Seafile Community Edition 14 from Seafile Ltd's official image, pinned to a release, on a private MariaDB and Redis, with your admin account created on the first boot.

## About Hosting Seafile

- **Yours from the first second.** The image would create `me@example.com` / `asecret` if nobody set an admin. This template creates the admin from `INIT_SEAFILE_ADMIN_EMAIL` and a generated `INIT_SEAFILE_ADMIN_PASSWORD` before the site answers, and public sign-up is off: only you and the users you add under System Admin can sign in.
- **Three services.** Seafile (the web app, the file server, background events and nginx in one container), MariaDB with Seafile's three databases, and Redis as the cache. Only Seafile has a public domain.
- **Uploads and downloads through your one domain.** The web app and the file server (`/seafhttp`) share the Railway domain, so the browser, the desktop client and the mobile apps all work without extra ports.
- **Data on a volume.** File blocks, configuration, avatars and logs live on the Seafile volume; accounts, libraries and shares live in MariaDB. Both survive redeploys and upgrades.
- **Secrets generated.** The admin password, the database passwords, the Redis password and the JWT key are generated at deploy.
- **A clear page instead of a crash loop.** If a variable is malformed, the database or Redis is unreachable, or the service has too little memory, your domain shows a page that says what to fix.

## Common Use Cases

- A private Dropbox or Google Drive for a team, family or company, with desktop sync
- Sharing large files with clients through password-protected, expiring links
- Client-side encrypted libraries for sensitive documents
- A file backend for phones: the Seafile apps upload camera photos automatically

## Dependencies for Seafile Hosting

- MariaDB 10.11 LTS (included, private network only)
- Redis 8 (included, cache only, private network only)

### Deployment Dependencies

- [Seafile admin manual](https://manual.seafile.com/latest/)
- [Desktop and mobile clients](https://www.seafile.com/en/download/)
- [Seafile server source](https://github.com/haiwen/seafile-server) and [Seahub web app source](https://github.com/haiwen/seahub)
- [Template source on GitHub](https://github.com/two-workspaces/seafile)

### Implementation Details

**Sign in** at your Railway domain with `admin@example.com` (or what you set in `INIT_SEAFILE_ADMIN_EMAIL`) and the `INIT_SEAFILE_ADMIN_PASSWORD` value from the Seafile service's Variables tab. Both are read on the first boot only: change the password and email in the web UI afterwards. Add users under System Admin → Users. To let visitors register, turn on "Allow new registrations" under System Admin → Settings.

**Desktop and mobile clients.** Point them at `https://` plus your domain.

**Custom domain.** After adding one on Railway, set `SEAFILE_SERVER_HOSTNAME` to the bare domain (`files.example.com`, no `https://`) and redeploy. Seafile builds every link, including the upload and download URLs, from it on each boot, so nothing else needs editing.

**WebDAV.** Set `ENABLE_SEAFDAV=true` and redeploy; it is served at `/seafdav` on the same domain.

**Email.** Seafile sends share notifications and password resets by SMTP, which Railway allows only on the Pro plan. Configure it in `/shared/seafile/conf/seahub_settings.py` on the volume (`EMAIL_HOST` etc.) if you need it; everything else works without mail.

**Memory.** Seafile holds about 0.45 GB with one web worker, MariaDB about 0.15–0.2 GB and Redis about 10 MB. It runs on a 0.5 GB plan (tested with 8 parallel users uploading and downloading, no process killed, but close to the limit); 1 GB per service is comfortable. `SEAHUB_WORKERS=auto` starts one web worker under 1.5 GB and two above; each extra worker needs about 100 MB. If the kernel kills a process for memory, the deploy log says so.

**Not included.** SeaDoc (collaborative documents), the notification server and Seafile AI run as separate upstream services and are off here. Full-text search is a Seafile Professional feature.

**Upgrades.** Each release of this template pins a Seafile version; on a newer one the image runs its upgrade scripts on boot. Back up the volume and the database before a major version jump.

## Why Deploy Seafile on Railway?

Railway runs Seafile, its database and its cache together on a private network, with TLS on your domain and a volume for the files. There is no setup wizard to race, no default admin password, and you pay for what the server uses.
