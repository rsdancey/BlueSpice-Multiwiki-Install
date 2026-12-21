# BlueSpice MediaWiki Multi-Wiki Deployment System

BlueSpice is an enhanced MediaWiki distribution developed by [Hallo Welt!](https://bluespice.com/). This system automates deploying and managing multiple isolated BlueSpice wiki instances on a single host using Docker Compose, with shared infrastructure (database, search, cache, proxy) and per-wiki containers.

Repository: https://github.com/rsdancey/BlueSpice-Multiwiki-Install

---

## System Requirements

- Debian/Ubuntu Linux
- `sudo` access
- Docker with the Compose plugin
- `git`, `curl`, `openssl`
- ~5 GB disk space per wiki (minimum)

---

## First-Time Setup

### 1. Install Docker and the other prerequisites

A fresh server may not have `git` yet, and Docker must be in place before the
shared services start, so install everything first:

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates curl gnupg git openssl
sudo install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/debian/gpg \
  | sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg
sudo chmod a+r /etc/apt/keyrings/docker.gpg
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] \
  https://download.docker.com/linux/debian $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
  | sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo groupadd --force bluespice
sudo usermod --append --groups docker,bluespice "$USER"
```

The `bluespice` group owns the shared data directory (`/bluespice`); the setup
scripts fail if it doesn't exist.

On Ubuntu, replace `debian` with `ubuntu` in both Docker URLs.

Log out and back in for the group changes to take effect, then check that
`docker run --rm hello-world` works without `sudo`. Do this before step 3:
the setup scripts run `docker` as your user.

### 2. Clone the repository

```bash
sudo mkdir -p /core
sudo chgrp $(whoami) /core
sudo chmod 775 /core
cd /core
git clone https://github.com/rsdancey/BlueSpice-Multiwiki-Install.git core_install
cd core_install
```

### 3. Start shared services

```bash
./setup-shared-services
```

This creates the infrastructure shared by all wikis:

| Service | Container | Role |
|---|---|---|
| MariaDB | `bluespice-database` | One DB server; isolated per-wiki databases and users |
| OpenSearch | `bluespice-search` | Full-text search |
| Memcached | `bluespice-cache` | Object cache |
| Nginx | `bluespice-proxy` | Reverse proxy; HTTPS via Let's Encrypt or an installed certificate |

This only needs to be run once.

---

## Creating a Wiki

```bash
./initialize-wiki
```

The interactive wizard prompts for:

- Wiki name (identifier, e.g. `mywiki`)
- Domain name (e.g. `mywiki.example.com`)
- Language
- SMTP settings for outbound email (with Let's Encrypt, the SMTP username/email is also the registration address, so the wiki's certificate auto-renews)
- Whether to install **OAuth / Google login** (PluggableAuth + OpenIDConnect extensions)
- Whether to install **Google Analytics** (GTag extension; prompts for your tracking ID if yes)
- Whether to install **Semantic Web** support (SemanticMediaWiki + SESP extensions)
- SSL preference, and for a public domain served over HTTPS, the certificate source:
  **Let's Encrypt** (the default; visitors reach the server directly) or a
  **Cloudflare Origin Certificate** (the domain is proxied by Cloudflare; see below).
  Non-public domains such as `.local` or `.internal` always get a self-signed certificate.
  **HTTP only** skips all of this: no certificate, no redirect to HTTPS, no HSTS,
  and the wiki builds `http://` links.
- Optional: restore from a database backup and/or image archive

The wizard creates:

| Path | Contents |
|---|---|
| `/core/wikis/WIKI_NAME/.env` | All settings including auto-generated secrets |
| `/core/wikis/WIKI_NAME/docker-compose.main.yml` | Container definition |
| `/core/wikis/WIKI_NAME/pre-init-settings.php` | PHP loaded before BlueSpice initializes |
| `/core/wikis/WIKI_NAME/post-init-settings.php` | PHP loaded after BlueSpice initializes |
| `/bluespice/WIKI_NAME/` | Persistent runtime data (uploads, extensions, logs, cache) |

It also creates a MariaDB database `WIKI_NAME_wiki` and user `WIKI_NAME_user`, then starts the wiki containers.

### Wikis behind Cloudflare

When the wiki's DNS record is proxied by Cloudflare (orange cloud), Let's
Encrypt's HTTP check can't reach the server, so use a Cloudflare Origin
Certificate instead:

1. In Cloudflare, set **SSL/TLS > Overview** to **Full (strict)**.
2. Create the certificate under **SSL/TLS > Origin Server > Create Certificate**
   (a wildcard such as `*.example.com` covers every wiki on that domain). Save
   the certificate and the private key as two PEM files.
3. Copy both files onto the server, e.g. `scp origin.pem origin.key server:~/`.
4. Run `./initialize-wiki` and choose **Cloudflare Origin Certificate**. The
   wizard checks that the key matches the certificate and that the certificate
   covers the wiki's domain, then installs them as
   `/bluespice/proxy/certs/<domain>.crt` and `.key`. Let's Encrypt is turned
   off for that wiki (`LETSENCRYPT_HOST` is left unset in its `.env`).

5. Install the proxy's Cloudflare real-IP config, so visitors aren't all seen
   as Cloudflare's addresses (which would put them under one shared rate
   limit):

   ```bash
   sudo cp /core/core_install/proxy-config/03-cloudflare-real-ip.conf /bluespice/proxy/conf.d/
   docker exec bluespice-proxy nginx -t && docker exec bluespice-proxy nginx -s reload
   ```

After setup you can delete the copies from step 3. A Cloudflare Origin
Certificate is trusted only by Cloudflare, so the wiki is reachable only
through Cloudflare's proxy.

### Initial admin credentials

Admin username is `WikiSysop`. Retrieve the generated password:

```bash
cat /bluespice/WIKI_NAME/initialAdminPassword
```

---

## Architecture

### Directory layout

```
/core/
  core_install/          # This repo — scripts, libraries, templates
    lib/                 # Bash libraries sourced by the main scripts
    wiki-template/       # docker-compose template for new wikis
    shared/              # Shared services compose files and .shared.env
    BLUESPICE_VERSION    # Canonical target version for new installs
  wikis/
    WIKI_NAME/           # Per-wiki configuration (git-tracked)
      .env
      docker-compose.main.yml
      pre-init-settings.php
      post-init-settings.php

/bluespice/
  WIKI_NAME/             # Per-wiki runtime data (not git-tracked)
    images/              # Uploaded files
    extensions/          # OAuth extensions (PluggableAuth, OpenIDConnect)
    logs/                # Update and install logs
    cache/               # Wiki cache files

/opt/bluespice/
  scripts/               # Container entrypoint wrapper scripts
    start-web-wrapper.sh
    start-task-wrapper.sh
    patch-bluespice.sh
```

### Containers

Each wiki runs two containers:

| Container | Role |
|---|---|
| `bluespice-WIKI_NAME-wiki-web` | Serves HTTP/PHP (php-fpm + nginx) |
| `bluespice-WIKI_NAME-wiki-task` | Runs background jobs (`--runAll`) |

Both containers mount `/bluespice/WIKI_NAME` as `/data/bluespice` inside the container.

### Configuration model

BlueSpice 5.x uses `/app/conf/LocalSettings.php` (referenced via `MW_CONFIG_FILE`) as its settings file. This file is baked into the Docker image and reads all configuration from **environment variables** at runtime — there is no generated `LocalSettings.php`.

Custom settings go in two PHP files on the persistent host volume:

| File | When loaded | Use for |
|---|---|---|
| `pre-init-settings.php` | Before BlueSpice initializes | Low-level overrides |
| `post-init-settings.php` | After BlueSpice initializes | Extensions, SMTP, most customizations |

Host path: `/bluespice/WIKI_NAME/pre-init-settings.php`  
Container path: `/data/bluespice/pre-init-settings.php`

### Startup wrapper scripts

`/app` inside the container is **ephemeral** — it is reset to the image contents on every container recreate (i.e. on every upgrade). The entrypoint wrapper scripts at `/opt/bluespice/scripts/` override the official entrypoint and:

1. Call `init-envs` and source `/app/.env` to populate secrets into the environment
2. Run `substitutePlaceholders` and `init-datadirectory` to prepare config and data
3. Run `patch-bluespice.sh` to re-apply local fixes to files under `/app`
4. Exec the original `start-web` or `start-task` script

The scripts are shipped in the repo under `scripts/` and installed to `/opt/bluespice/scripts/` by `install_wrapper_scripts()` (`lib/wrapper-scripts.sh`), which both `bluespice-deploy-wiki` and `upgrade-bluespice` call before the containers start. The same function installs the PHP-FPM pool config, `php-fpm/www.conf`, to `/opt/bluespice/php-fpm/www.conf`, which `wiki-web` bind-mounts over the image's own.

Installing the scripts is not enough on its own: the wiki's `docker-compose.main.yml` also has to set `entrypoint` to them and bind-mount `/opt/bluespice/scripts` as `/scripts:ro`. New wikis get both from `wiki-template/`; a wiki whose compose file predates the wrappers is repaired by `upgrade-bluespice` in Step 1c3, before the containers are recreated. Without that repair the scripts sit on the host and are never executed.

### Patching BlueSpice (`patch-bluespice.sh`)

Because `/app` is reset from the image on every container create, fixes to BlueSpice's own extension files cannot be made once — they have to be re-applied at each container start. `scripts/patch-bluespice.sh` does this, and currently carries five fixes to the ConfigManager Authentication tab:

| Fix | File | Problem |
|---|---|---|
| `KeyObjectInputWidget` JSON sub-field encoding | `BlueSpiceFoundation/src/Html/OOUI/KeyObjectInputWidget.php` | `getValueInput()` re-encoded the whole entry into every JSON sub-field, so reopening the tab showed "Data object (JSON)" holding the entire entry and "Group sync settings (JSON)" holding that again, nested. Saving from that form wrote the corruption back and wiped the OAuth config. |
| ConfigManager selected-tab restore | `BlueSpiceConfigManager/resources/ui/panel/ConfigManager.js` | The booklet stores the selected page *name* but compared it against ConfigPage *objects*, so every reload fell through to the first tab. After saving you landed on Administration instead of the tab you were editing, making a successful save look like it had done nothing. |
| `change` propagation (3 patches) | `BlueSpiceFoundation/resources/bluespice.oojs/ui/widget/{JsonArrayInputWidget,ObjectInputWidget,KeyValueInputWidget}.js` | `KeyValueInputWidget` emitted `change` only from `onAddClick()`/`onDeleteClick()`, and nothing subscribed to the inputs of an entry that already existed. Editing a saved OAuth config was invisible to the form, so Save stayed greyed out and the entry had to be deleted and re-added. The three patches reconnect the chain: inner text widget -> `JsonArrayInputWidget` -> `ObjectInputWidget` -> `KeyValueInputWidget`. Only rows added with `addToWidgets` are connected, so typing in the "Add new entry" form still does not arm Save before the check button commits it. |

Each patch is idempotent and never fatal. If BlueSpice fixes one upstream the search text stops matching and the script logs a `SKIP` line instead of failing — check `docker logs` for `patch-bluespice:` after a version bump and drop patches that are no longer needed.

### Verifying the patches (`tests/`)

A `SKIP` line only proves a patch did not apply; it cannot prove the result behaves. A patch that applies cleanly can still be defeated by upstream restructuring the code around it. `verify_configmanager_patches()` in `lib/verify-patches.sh` closes that gap with one harness per patch group. Each pulls the live sources out of the running wiki container — so it sees exactly what the entrypoint left in `/app` — and exercises them:

| Harness | Covers | Runs under |
|---|---|---|
| `tests/configmanager-keyobject-harness.php` | `KeyObjectInputWidget.php` — each JSON sub-field carries its own value, not the whole entry | `php`, inside the wiki container |
| `tests/configmanager-panel-harness.js` | `ConfigManager.js` — the selected tab survives a store reload, and is stored as a name | `node` |
| `tests/configmanager-widget-harness.js` | the three OOUI widgets — editing a saved entry arms Save while the add-new form stays silent | `node` |

The PHP harness drives the real `getValueInput()` through reflection under the wiki's own maintenance runner. The JS harnesses evaluate the real sources against a minimal stub of the `OO.ui`/jQuery surface they touch, using the genuine `oojs.js` from the image.

It runs automatically at the end of a wiki upgrade (Step 14) and after a fresh install. Both treat it as non-fatal — a failure is reported loudly but does not roll anything back.

The wiki image ships no `node`, so the two JS harnesses run elsewhere: any running container that has one (in practice `bluespice-formula`), otherwise a throwaway `docker run --rm` container from a local image that does. The PHP harness needs only the wiki container, so it runs even when there is no `node` anywhere. A check that cannot run is reported as an **error** — `NOT VERIFIED` — so an unverified upgrade is never mistaken for a verified one.

To run it by hand:

```bash
SCRIPT_DIR=/core/core_install bash -c '
  source lib/logging.sh; source lib/verify-patches.sh
  verify_configmanager_patches WIKI_NAME'
```

Exit status is 0 when everything ran and passed, 1 if any check failed, 2 if any check could not run.

OAuth, GTag, and Semantic extensions are restored separately via direct volume mounts in `docker-compose.main.yml` (from `/bluespice/WIKI_NAME/extensions/`), not by the wrapper scripts.

### Secrets

Each wiki has three secrets stored in its `.env` and passed to the container:

| Variable | Purpose |
|---|---|
| `INTERNAL_WIKI_SECRETKEY` | `$wgSecretKey` — required for ResourceLoader, sessions, CSRF |
| `INTERNAL_WIKI_UPGRADEKEY` | `$wgUpgradeKey` |
| `INTERNAL_WIKI_TOKEN_AUTH_SALT` | Token authenticator salt |

Generated automatically by `initialize-wiki`. If missing, the wiki UI displays raw `(bs-xxxxx)` placeholder strings instead of translated text.

### OAuth / Google login

`PluggableAuth` and `OpenIDConnect` are installed to `/bluespice/WIKI_NAME/extensions/` and mounted into the container on each start via the volume mounts in `docker-compose.main.yml`.

OAuth client credentials are configured via BlueSpice's ConfigManager UI and stored in the wiki database — not in the `.env` file.

---

## Scripts Reference

| Script | Purpose |
|---|---|
| `initialize-wiki` | Interactive wizard to create a new wiki |
| `setup-shared-services` | Start/update shared infrastructure (run once) |
| `bluespice-shared-services` | Start, stop, or check status of shared services |
| `upgrade-bluespice` | Interactive upgrade: shared services or a single wiki |
| `check-bluespice-versions` | Show running version and container status for all wikis |
| `bluespice-deploy-wiki` | Start/reinstall containers for a specific wiki |
| `import-images.sh` | Import an image archive into a wiki's data volume |
| `smart_db_import.sh` | Import a SQL database dump into a wiki |
| `mediawiki_backup.sh` | Database backup helper |

### bluespice-shared-services

```bash
./bluespice-shared-services start           # start all shared services
./bluespice-shared-services stop            # stop all shared services
./bluespice-shared-services restart         # restart all shared services
./bluespice-shared-services status          # show status of shared containers
./bluespice-shared-services --help          # show available subcommands
```

---

## Common Operations

### Check version status

```bash
./check-bluespice-versions
```

### Upgrade wikis

See [UPGRADE_README.md](UPGRADE_README.md) for full details.

```bash
./upgrade-bluespice
```

The script is interactive. It will:

1. Auto-detect the latest BlueSpice version from Docker Hub
2. Ask whether to upgrade shared services or a single wiki
3. For a wiki upgrade: list available wikis, then ask whether to install or remove Google Analytics (GTag), OAuth, and Semantic Web (SemanticMediaWiki + SESP) support
4. Perform the upgrade, installing or removing each extension as requested

### Restart a wiki

```bash
docker compose -f /core/wikis/WIKI_NAME/docker-compose.main.yml \
  --env-file /core/wikis/WIKI_NAME/.env restart
```

### Rebuild search index

```bash
docker exec bluespice-WIKI_NAME-wiki-web /app/bin/rebuild-searchindex --main
```

### Run a MediaWiki maintenance script

```bash
docker exec bluespice-WIKI_NAME-wiki-web \
  php /app/bluespice/w/maintenance/run.php SCRIPT [OPTIONS]
```

### Test outbound email

```bash
docker exec bluespice-WIKI_NAME-wiki-web \
  php /app/bluespice/w/maintenance/sendTestEmail.php --to=you@example.com
```

---

## Import Utilities

These run automatically during `initialize-wiki` when restoring from backup, but can be invoked independently.

### Import a database

```bash
./smart_db_import.sh /path/to/backup.sql [wiki_dir]
```

`wiki_dir` is the path to the wiki's config directory (e.g. `/core/wikis/WIKI_NAME`); it defaults to the current directory. The script reads DB credentials from the `.env` file found there. Use a full SQL dump of the wiki database (not a MediaWiki XML export).

### Import images

```bash
./import-images.sh --wiki-name=WIKI_NAME --images-archive=/path/to/images.zip
```

The zip should contain the contents of the wiki's `images/` directory.

---

## Backup

```bash
BACKUP_DIR="/backup/$(date +%Y%m%d_%H%M%S)"
mkdir -p "$BACKUP_DIR"

# All databases
DB_ROOT_PASS=$(grep DB_ROOT_PASS /core/core_install/shared/.shared.env | cut -d= -f2)
docker exec bluespice-database \
  mariadb-dump -uroot -p"$DB_ROOT_PASS" --all-databases --single-transaction \
  > "$BACKUP_DIR/all-databases.sql"

# Per-wiki runtime data and config
for wiki in /core/wikis/*/; do
  name=$(basename "$wiki")
  tar -czf "$BACKUP_DIR/${name}-data.tar.gz" "/bluespice/$name/"
  cp "$wiki/.env" "$BACKUP_DIR/${name}.env"
done

# Configuration repo
tar -czf "$BACKUP_DIR/core_install.tar.gz" /core/core_install/ /core/wikis/
```

---

## Debugging

```bash
# Container status
docker ps | grep bluespice

# Container logs
docker logs bluespice-WIKI_NAME-wiki-web
docker logs bluespice-WIKI_NAME-wiki-task

# Shell into container
docker exec -it bluespice-WIKI_NAME-wiki-web bash

# Check running version
docker exec bluespice-WIKI_NAME-wiki-web cat /app/bluespice/w/BLUESPICE-VERSION

# Verify wgSecretKey is set
docker exec bluespice-WIKI_NAME-wiki-web \
  php -r 'echo empty(getenv("INTERNAL_WIKI_SECRETKEY")) ? "MISSING\n" : "OK\n";'
```

### UI shows `(bs-xxxxx)` placeholder strings

`$wgSecretKey` is empty. Check that `INTERNAL_WIKI_SECRETKEY` exists in `/core/wikis/WIKI_NAME/.env` and is passed via the `docker-compose.main.yml` environment section. Run `upgrade-bluespice --wiki WIKI_NAME --force` to regenerate missing secrets.

### Search returns "Query cannot be executed"

The OpenSearch index has stale field mappings. Rebuild it:

```bash
docker exec bluespice-WIKI_NAME-wiki-web /app/bin/rebuild-searchindex --main
```

---

## Contributing

- Lint shell scripts with `shellcheck -S style`
- Lint YAML files with `yamllint`
- Test a complete `initialize-wiki` run before submitting

---

## License

[MIT License](https://opensource.org/license/mit)

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.

---

*Created by Ryan S. Dancey, derived from the BlueSpice deployment system by Hallo Welt!*
