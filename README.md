# Zebrunner MCloud

Zebrunner MCloud is a Device Farm for automated test execution (Appium) and remote web access by humans to physical devices (Android and iOS) including phones, tablets, and TVs. It is fully integrated into the [Zebrunner (Community Edition)](https://zebrunner.github.io/community-edition) ecosystem and can be used both for manual and automated testing.

This repository is the server side of the farm: the docker compose services of [STF](https://github.com/zebrunner/stf) (a fork of [DeviceFarmer/stf](https://github.com/DeviceFarmer/stf) with iOS devices and the Zebrunner sign-in), the Selenium/Appium hub [mcloud-grid](https://github.com/zebrunner/mcloud-grid) and the nginx in front of them, managed by `zebrunner.sh`. The devices are connected by [mcloud-agent](https://github.com/zebrunner/mcloud-agent).

Feel free to support the development with a [**donation**](https://www.paypal.com/donate/?hosted_button_id=MNHYYCYHAKUVA) for the next improvements.

<p align="center">
  <a href="https://zebrunner.com/"><img alt="Zebrunner" src="https://github.com/zebrunner/zebrunner/raw/master/docs/img/zebrunner_intro.png"></a>
</p>

## Run

### System requirements

| Requirement | Value |
| --- | --- |
| Operating System | Ubuntu 24.04, macOS |
| CPU | 4+ Cores |
| Memory | 16 Gb RAM |
| Free space | SSD 32Gb+ of free space |

- Docker v27+ with the Docker compose plugin
- git 2.20.0+
- openssl with X25519 (OpenSSL 1.1.1+) or Python 3: the setup makes the [CURVE keys](#authentication-of-the-nodes) of the server with them (the LibreSSL of macOS has no X25519, Python 3 is used there); `./zebrunner.sh node-invite` makes the pin of the certificate with openssl (LibreSSL too) or Python 3
- curl: the [node commands](#commands-of-the-nodes) call the STF API with it
- a certificate of the host for https (`configuration/stf-proxy/ssl`, see [https](#https)): the nodes are enrolled over https only
- the optional [WireGuard tunnel of the nodes](#wireguard-tunnel-of-the-nodes): a Linux server with the `wireguard` module of its kernel (Linux 5.6+, the docker host itself, not the VM of Docker Desktop)

The recommendations for the server on AWS, a dedicated server and a server with a node on the same host: [Hardware of MCloud](docs/hardware.md#server).

### Installation

The folder of MCloud holds its settings, its secrets and its backups (`backup/`): a folder of its own, not the home folder of a person. A recommendation for a new server, not a requirement (a folder in use stays where it is):

| OS | Folder | Why |
| --- | --- | --- |
| Linux | `/opt/zebrunner/mcloud`, of the user of the deployment, the parent `750` | `/opt` is the place of the add-on software of a host (the Filesystem Hierarchy Standard): the deployment does not depend on the account of a person |
| macOS | `~/zebrunner/mcloud` of the user of the deployment | Docker Desktop shares `/Users`, `/Volumes`, `/private` and `/tmp` with its containers by default, not `/opt`: the services mount the files of `configuration/` |

```bash
sudo install -d -o "$USER" -g "$(id -gn)" -m 750 /opt/zebrunner
git clone https://github.com/zebrunner/mcloud.git /opt/zebrunner/mcloud
```

- The name of the folder stays `mcloud`: docker compose names the project and its volumes by it (`mcloud_stf-db-volume`, `mcloud_mcloud-mdm-*`), a folder of another name is another project with an empty database (unless `COMPOSE_PROJECT_NAME` of `.env` names it, see [Configuration](#configuration)).
- [Zebrunner CE](#zebrunner-ce) keeps `mcloud` in its own folder.

The server:

1. Clone [mcloud](https://github.com/zebrunner/mcloud), put the certificate of the host into `configuration/stf-proxy/ssl/ssl.crt` and its key into `configuration/stf-proxy/ssl/ssl.key` ([https](#https); in a private network a self-signed certificate of the LAN address of the server is fine, see [A self-signed certificate or one of a private CA](#a-self-signed-certificate-or-one-of-a-private-ca)) and set it up with the protocol `https`, the host name and the port (e.g. `443`): the first interactive setup offers `https`, the public IPv4 address of the host and the port `443`, the next ones the answers of the previous setup (`backup/settings.env`). The first setup asks the third-party service `ifconfig.me` for the public address (`curl -s ifconfig.me`); `ZBR_HOSTNAME=<host> ./zebrunner.sh setup` offers that host instead and sends no request.

   ```bash
   git clone https://github.com/zebrunner/mcloud.git && cd mcloud && ./zebrunner.sh setup
   ```

2. Set `AGENTS_ADDRESS` of `.env` to the address of the server the nodes reach (its LAN address for the nodes in its network or on the server itself, see [Nodes in a private network](#nodes-in-a-private-network) and [Devices on the MCloud server](#devices-on-the-mcloud-server)); `0.0.0.0`, the default, lets the nodes use the public name of `STF_URL`. Or, instead, `NODES_WIREGUARD=true`: every flow between the server and its nodes goes through a WireGuard tunnel, see [WireGuard tunnel of the nodes](#wireguard-tunnel-of-the-nodes); the interactive setup asks it for a public `STF_URL`.
3. Start the services: the setup offers it, otherwise `./zebrunner.sh start`.
4. Open `https://<host>:<port>/stf` and sign in (a public `STF_URL` offers OAuth2 by default, see [Sign-in](#sign-in)): the mock sign-in asks the user and the password the setup printed (`STF_AUTH_MOCK_BASIC_AUTH_*` of `variables.env`), then the name and the email of the admin (`STF_ADMIN_*`); the setup also offers OAuth2 and LDAP, see [Sign-in](#sign-in).
5. `STF_TOKEN` of `variables.env`, the access token of the admin the grid reserves the devices with (the [node commands](#commands-of-the-nodes), `adb-relay` and `wireguard` read the registry of the nodes with it): `start` makes it when it is empty, see [STF_TOKEN](#stf_token).

Every node (a Linux or macOS host with Android and iOS devices, [mcloud-agent](https://github.com/zebrunner/mcloud-agent)):

1. On the server: `./zebrunner.sh node-invite <label> <address>` prints the join string of the node once, see [Enrollment](#enrollment).
2. On the node: `./zebrunner.sh setup` of mcloud-agent, then `./zebrunner.sh join` with the join string, the devices of the node in its settings, `./zebrunner.sh ansible` and `zebrunner-farm start`, as mcloud-agent describes; `./zebrunner.sh doctor` of mcloud-agent checks the node.
3. On the server: `./zebrunner.sh nodes check <label>` shows the node, its devices in STF and whether the server reaches their screens, see [Diagnostics](#diagnostics).

Use `https://<host>:<port>/mcloud/grid/console` to see the devices of the grid (signed in to STF) and `https://<user>:<token>@<host>:<port>/mcloud/wd/hub` as the Selenium/Appium hub URL for test automation, with an access token of the user in STF (Settings, Keys), see [Access to the grid](#access-to-the-grid). Follow the installation and configuration guide in [Zebrunner CE](https://zebrunner.github.io/community-edition) to reuse MCloud components effectively for Test Automation.

The commands of `./zebrunner.sh`:

| Command | What it does |
| --- | --- |
| `setup` | writes `.env`, `variables.env` and `configuration/stf-proxy/nginx.conf` from their `*.original` files, then offers to start the services; the values of the previous setup are kept, a `nginx.conf` changed by hand is kept as `nginx.conf.previous` (its changes are made again in the new one, see [Security headers](#security-headers)) |
| `start` | starts the services and shows their URLs, makes an empty `STF_TOKEN` (see [STF_TOKEN](#stf_token)) and warns while it stays empty and while `AGENTS_ADDRESS` is `0.0.0.0`; the first start (no `.env` yet) runs `setup` instead and exits with `1` without starting the services: run `./zebrunner.sh start` again |
| `stop` | stops the services, the containers are kept |
| `restart` | `down` and `start` |
| `down` | stops and removes the containers, the data is kept |
| `shutdown` | removes the containers, the data and the settings with their backup copies (`*.bak`, they hold the secrets); the certificate of `configuration/stf-proxy/ssl` (and its copies) and the archives of `backup/` (`rethinkdb.tar.gz`, `mdm-*.tar.gz`, the [encrypted ones](#encrypted-backup) of `backup/encrypted`) stay, remove them by hand. The [MDM](#mdm) (its volumes `mcloud-mdm-*`, `mdm.env` and `mdm.env.bak`) only on a question of its own (`n` by default: the enrolled devices are lost without it), or with `MDM_SHUTDOWN_CONFIRMED=1`; `SHUTDOWN_CONFIRMED=1` of Zebrunner CE keeps it |
| `backup`, `restore` | the settings to `*.bak`, the database to `backup/rethinkdb.tar.gz` and the volumes of the [MDM](#mdm) with its state to `backup/mdm-<volume>.tar.gz`, and back; `backup` stops the database and the STF units for the copy (the UI and the devices are unavailable meanwhile), the services of the MDM for theirs, and starts them again, a database being written is not copied consistently; `restore` checks the backup first (the `*.bak` files, the archives can be read, `mdm.env.bak` with the archives of the MDM: otherwise it changes nothing), stops the services, puts the settings back and extracts the archive over the volume of the database (it is not emptied first: the files of the archive replace their copies, the files that are not in the archive stay), replaces the content of the volumes of the MDM with their archives (it creates the missing ones), then removes the containers: `./zebrunner.sh start` runs it again; a failed extraction is reported and leaves the services stopped. With `BACKUP_AGE_RECIPIENTS` of `.env` `backup` also writes all of them into one archive encrypted with age, see [Encrypted backup](#encrypted-backup) |
| `version` | the version of MCloud: the release of this checkout of git (its tag `X.Y` or `X.Y.Z`), `develop-<sha>` of another commit (the first 7 characters of the commit); a folder without git shows the tag of the STF image (`TAG_STF`, `develop` for `develop-latest`) |
| `doctor` | the diagnostics of the server: a status and a fix per check, see [Doctor](#doctor) |
| `node-invite <label> <address> [<minutes>]` | an invite of a node: prints the join string once, see [Nodes](#nodes); with the [WireGuard tunnel](#wireguard-tunnel-of-the-nodes) the address is optional: `node-invite <label> [<address>] [<minutes>]` |
| `nodes [list]`, `nodes check <label>`, `nodes revoke <label>`, `nodes delete <label>` | the nodes, the diagnostics of a node, the revocation of a node, the removal of a revoked node, see [Nodes](#nodes) |
| `help [<command>]` | the help of all the commands, or the usage, the description and the arguments of one command without running it; `./zebrunner.sh <command> --help` (or `-h`) is the same, e.g. `./zebrunner.sh shutdown --help` shuts nothing down |
| `completion bash\|zsh` | the completion of the commands for the shell, see [Completion](#completion) |

The commands print their messages in the style of `patch/ui.sh` (CONVENTIONS.md#terminal-output): colors on a terminal only (`NO_COLOR` or `UI_COLOR=never` turns them off, `UI_COLOR=always` on), Unicode glyphs with a UTF-8 locale (`UI_ASCII=true` for ASCII). Without colors the statuses are the words `ok`, `info`, `warn`, `FAIL` and a warning is a block with a bar at the left of `WARNING` and its text, so a log stays readable. The data stays plain: the output of `version`, the join string of `node-invite`, the tables of `nodes`.

`./zebrunner.sh`, `help` and `--help` print the help (without a command it exits with `1`, as before). An unknown command exits with `2`: it is named with the closest commands (e.g. `./zebrunner.sh strat`: `Did you mean 'start'?`) and the usage, on stderr; the other exit codes are the ones of the commands.

### Encrypted backup

`BACKUP_AGE_RECIPIENTS` of `.env` (empty by default: `backup` is the one above, nothing more) makes `backup` also write the backup into one archive encrypted with [age](https://age-encryption.org) for these public keys, ready to be copied off the server (e.g. to S3); MCloud uploads nothing itself and adds no schedule:

| Setting | Default | What it is |
| --- | --- | --- |
| `BACKUP_AGE_RECIPIENTS` | empty | the public keys the archive is encrypted for, separated by commas only (a space is not a separator; each item is trimmed, empty items are ignored): the keys of `age-keygen`, post-quantum hybrid (ML-KEM-768 + X25519) `age1pq1...` (about 2000 characters; the default of age 1.4+, `-pq` of age 1.3) or classic X25519 `age1...` (62 characters; `-pq=false` of age 1.4+), and `ssh-ed25519 AAAA...` or `ssh-rsa AAAA...` public keys, with or without their comment (age gets the type and the key only; e.g. `age1abc..., ssh-ed25519 AAAAC3Nza... user@host`); age does not mix the post-quantum keys with the classic ones (`age1...`, ssh): all of one kind; any one of their private keys decrypts it |
| `BACKUP_KEEP` | `7` | the newest encrypted archives kept in `backup/encrypted`, the older ones (and their `.sha256`) are removed |

- After a complete backup only: `backup/encrypted/mcloud-<host>-<UTC time>.tar.age` (`hostname -s`, e.g. `mcloud-farm1-20261201T221500Z.tar.age`, unique per server and time) and its `.sha256` (`sha256sum -c` in the folder checks it): a tar of `variables.env.bak`, `.env.bak`, `backup/settings.env.bak`, `configuration/stf-proxy/nginx.conf.bak` (and its `.sha256.bak`), the `.bak` copies of the certificate (and of its CA `ca.crt`), of `mdm.env` and of `acme.env` when there are any, `backup/rethinkdb.tar.gz` and `backup/mdm-<volume>.tar.gz`, with their paths in the folder of MCloud. The tar goes to age through a pipe, it is never on the disk unencrypted; the archive is renamed into place once complete, a failure leaves no part of it. The folder is readable for its owner only (`700`, the files `600`); `shutdown` keeps it.
- age: the `age` of the server when it has one, otherwise the one of the packages of `alpine:${TAG_ALPINE}` (`apk add age`, apk checks their signatures) in a container that gets the tar on its stdin and gives the archive on its stdout.
- Invalid settings (e.g. a private key `AGE-SECRET-KEY-...`, two keys separated by a space instead of a comma, `age1pq1...` mixed with `age1...` or ssh keys, a `BACKUP_KEEP` that is not a positive number) or a failed age: `backup` makes its plain copies as always, reports why it made no encrypted archive and exits with `1`; the earlier archives stay. `./zebrunner.sh doctor` warns about invalid settings and when the newest archive is missing or older than 7 days.

The private key stays off the server (in the store of the secrets, with a copy offline), the server only has the public key:

```bash
age-keygen -o key.txt          # prints the public key: age1pq1... (age 1.4+; age 1.3: age-keygen -pq), or age1... (-pq=false)
age-keygen -y key.txt          # the public key again
# .env of the server
BACKUP_AGE_RECIPIENTS=age1pq1...
```

Restore: check the archive, decrypt it into the folder of MCloud (the same one, or a new one set up and started once: `restore` extracts the database into the volume of its container), then `restore`; the private key is on the server for that only:

```bash
sha256sum -c mcloud-farm1-20261201T221500Z.tar.age.sha256
age -d -i key.txt mcloud-farm1-20261201T221500Z.tar.age | tar -x -C /opt/zebrunner/mcloud
cd /opt/zebrunner/mcloud && ./zebrunner.sh restore && ./zebrunner.sh start
```

A copy to S3 (not done by MCloud: a cron job or the backup system of the server): `aws s3 cp backup/encrypted/<file> s3://<bucket>/<prefix>/` with its `.sha256`, as a user or an instance role that may put objects under the prefix only, so the server can neither read nor delete the copies; the bucket with versioning and Object Lock (or a lifecycle rule for the expiry of the old copies):

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {"Effect": "Allow", "Action": "s3:PutObject", "Resource": "arn:aws:s3:::<bucket>/<prefix>/*"}
  ]
}
```

### Completion

`./zebrunner.sh completion bash` (or `zsh`) prints the completion of the commands for bash and zsh ([patch/completion.sh](patch/completion.sh)); add its eval with the path of the folder to `~/.bashrc` (`~/.zshrc` for zsh), the command prints the line on a terminal:

```bash
eval "$(/opt/zebrunner/mcloud/zebrunner.sh completion bash)"
```

A TAB after `./zebrunner.sh` (or `zebrunner.sh`) completes the commands and the options (`--help`, `-h`), the subcommands of `nodes` (`list`, `check`, `revoke`, `delete`), the commands of `help` and the shells of `completion`. The labels of the nodes are not completed: only the STF API knows them, and the completion runs no request; the label and the address of `node-invite` are free text.

The completion asks the `zebrunner.sh` of the command line for the candidates (`./zebrunner.sh __complete <index> <words...>`, CONVENTIONS.md#completion), which answers at once and changes nothing: no docker, no network, no file written, no question. It runs only a `zebrunner.sh` of the current user or of root that the group and the others cannot write, so a TAB in a folder of someone else does not run its script.

## Configuration

`./zebrunner.sh setup` writes the settings from the `*.original` files, `./zebrunner.sh restart` applies their changes. The next setup keeps every value of the previous `.env` and `variables.env`, also the ones changed by hand and the variables added to them (e.g. `COMPOSE_PROJECT_NAME` of `.env`, which names the volume of the database, or `STF_SESSION_TTL_SECONDS` of `variables.env`), but the ones it writes itself: `STF_URL` and `STF_PORT` (the protocol, host and port of its answers), `STF_URL_CA_FILE`, `NODES_HOST`, the values derived from the settings of the [WireGuard tunnel](#wireguard-tunnel-of-the-nodes) (`NODES_ADDRESS`, `NODES_WG_ENDPOINT`, `NODES_WG_PUBLIC_KEY`, `NODES_WG_SERVER_ADDRESS`), the sign-in (`AUTH_SYSTEM`, `AUTH_URL`, `OAUTH_CALLBACK_URL`, the `ZEBRUNNER_*` URLs of Zebrunner CE) and the image tags `TAG_*` of `.env.original`, the images of the release (see [Upgrade](#upgrade)). The previous values are the defaults of its questions (the admin of `STF_ADMIN_*` too), the generated secrets are kept. A value with other characters than letters, digits and `_./:@%+,=-` is written in single quotes.

`.env`, the settings of `docker-compose.yml`:

| Variable | Default | Description |
| --- | --- | --- |
| `STF_URL` | the setup | the public URL of MCloud: the protocol, host and port of the setup, `https` for the nodes (the interactive setup offers `https` and the port `443` first, see [Run](#run)) |
| `STF_PORT` | the setup | the port of `stf-proxy` on the host, the one of the setup; `8082` in [Zebrunner CE](#zebrunner-ce), its nginx is in front |
| `STF_URL_CA_FILE` | | written by `setup` and `start`, not set by hand: the CA of a self-signed certificate of `STF_URL` or of one of a private CA in the containers (`/etc/mcloud/ca/ca-<hash>.pem`, the file of `configuration/ca`), which the STF units and the MDM trust; empty for http and a public CA, see [A self-signed certificate or one of a private CA](#a-self-signed-certificate-or-one-of-a-private-ca) |
| `AGENTS_ADDRESS` | `0.0.0.0` | the address of the host the ports of the nodes are published on (ZeroMQ of STF and the grid, see [Firewall](#firewall)) and the host of the join string: the LAN address of the server for the nodes in its network or on the server itself; `0.0.0.0` publishes them on every address and gives the nodes the host of `STF_URL`, `start` warns about it; not used with `NODES_WIREGUARD=true`; the value of the previous setup is kept |
| `NODES_HOST` | `localhost` | written by `setup` and `start`, not set by hand: `AGENTS_ADDRESS`, the host of `STF_URL` for `0.0.0.0`, the WireGuard address of the server with `NODES_WIREGUARD=true`; the host of the ZeroMQ endpoints `stf-api` gives the nodes (`--nodes-connect-*` in `docker-compose.yml`) and, without the tunnel, of the join string |
| `NODES_WIREGUARD` | `false` | `true`: the [WireGuard tunnel of the nodes](#wireguard-tunnel-of-the-nodes) (the service `wireguard`), every flow between the server and its nodes goes through it and the ports of the nodes listen on its address only; the interactive setup asks it for a public `STF_URL` (on by default for a first setup on a Linux server with the `wireguard` module, otherwise the value of the previous setup), for a private one the value of the previous setup is kept |
| `NODES_WG_PORT` | `51820` | the UDP port of the tunnel on the server, opened in the firewall for the nodes; the value of the previous setup is kept |
| `NODES_WG_NETWORK` | `10.234.0.0/24` | the network of the tunnel, a private `<network address>/<16-30>` out of `10.233.0.0/16` (the docker networks of the devices of a node): the server is its first host, the nodes get the next ones; the value of the previous setup is kept |
| `NODES_WG_SYNC_SECONDS` | `5` | `wireguard` reads the nodes of the registry of STF every these seconds: an enrolled node is let in and a revoked node is cut within this time; the value of the previous setup is kept |
| `NODE_LEGACY_REGISTRATION` | `true` | not in `.env.original`, added by hand: `false` makes the grid refuse the nodes of an earlier release (they take the node token back from the grid) and the plain registrations without the tunnel (the node token crosses the network unencrypted), see [Grid of the nodes](#grid-of-the-nodes); deprecated, set it to `false` once every node is updated |
| `NODES_ADDRESS`, `NODES_GRID_PORT`, `NODES_WG_ENDPOINT`, `NODES_WG_PUBLIC_KEY`, `NODES_WG_SERVER_ADDRESS` | | written by `setup` and `start`, not set by hand, empty without the tunnel: the address the ports of the nodes are published on (`AGENTS_ADDRESS` when empty; `127.0.0.1` with the tunnel, the relay of `wireguard` listens on the WireGuard address of the server for them), the port of `stf-proxy` the published grid of the nodes leads to (`4446` when empty; `4447` with the tunnel, the listener with the PROXY protocol of the relay), the UDP endpoint of the server for the nodes (`<host of STF_URL>:<NODES_WG_PORT>`), the public key of `NODES_WG_PRIVATE_KEY` and the WireGuard address of the server (the first host of `NODES_WG_NETWORK`) |
| `ADB_RELAY` | `false` | `true`: `adb-relay` relays the remote debug ports of the Android devices of the nodes, see [Remote debug through the adb relay](#remote-debug-through-the-adb-relay); the value of the previous setup is kept |
| `ADB_RELAY_PORTS` | | mandatory with `ADB_RELAY=true`: `adb-relay` relays the ports of this range only, `<first>-<last>` (e.g. `7400-7999`): the range opened in the firewall; empty or invalid: no port is relayed (`start` warns, `doctor` fails), since a node chooses the remote debug ports of its devices; the value of the previous setup is kept |
| `ADB_RELAY_ADDRESSES` | | the IPv4 addresses of this server `adb-relay` listens on, separated by commas (e.g. its LAN address a NAT forwards `ADB_RELAY_PORTS` to); empty: every address. Another address keeps its ports for other programs, e.g. the devices of a node on this server in the WireGuard tunnel (see [Devices on the MCloud server](#devices-on-the-mcloud-server)); an invalid value relays no port (`start` warns, `doctor` fails, also for an address that is not one of this server); the value of the previous setup is kept |
| `ADB_RELAY_SYNC_SECONDS` | `300` | `adb-relay` reads the devices of the nodes every these seconds: a new device is relayed within this time (at once after `./zebrunner.sh restart`); the value of the previous setup is kept |
| `ADB_RELAY_PROXY_PROTOCOL` | `true` | `adb-relay` sends the address of the user to the node in a PROXY protocol header first: the allowlist of the remote debug of the node checks it (the node takes the header from `STF_CONNECT_PROXY_FROM` of mcloud-agent only, the address of this server as the node sees it); `false`: the node sees this server instead of the users and its allowlist refuses the relayed connections (`start` warns), see [Remote debug through the adb relay](#remote-debug-through-the-adb-relay); the value of the previous setup is kept |
| `ADB_RELAY_CLIENT_CONNECTIONS` | `64` | `adb-relay` takes so many connections of one client address at a time, over all the relayed ports: a flood of connections of one address does not take the relay from the other users, see [Remote debug through the adb relay](#remote-debug-through-the-adb-relay); `0`: no limit (`start` and `doctor` warn); an invalid value keeps `64` (`start` and `doctor` warn); the value of the previous setup is kept |
| `MDM_ENABLED` | `false` | `true`: the MDM of the devices (the profile `mdm`), with an `https` `STF_URL` only, see [MDM](#mdm); the value of the previous setup is kept |
| `MDM_SITE_ADDRESSES` | | the fixed public addresses of the sites of the devices and of the nodes, comma separated (`203.0.113.10,198.51.100.0/24`): the only ones that reach the MDM; the value of the previous setup is kept |
| `MDM_SERVER_NODE` | `false` | `true`: a node on this server reaches the paths of the nodes of the MDM (with its node token) from the gateway of the docker network `infra`, the address docker gives its calls, see [Devices on the MCloud server](#devices-on-the-mcloud-server); the paths of the devices and MQTT stay for `MDM_SITE_ADDRESSES` only; the value of the previous setup is kept |
| `MDM_MQTT_PORT` | `31443` | the port of MQTT over TLS of the Android agents (`mcloud-mdm-mqtt`), opened in the firewall for `MDM_SITE_ADDRESSES`; the value of the previous setup is kept |
| `MDM_ADMIN_PORT` | `9101` | the admin UI of `mcloud-mdm` on `127.0.0.1` of the server, an ssh tunnel; the value of the previous setup is kept |
| `MDM_ADMIN_PUBLIC` | `false` | `true`: the admin UI is also `/mcloud/mdm/` for the admins of STF; the value of the previous setup is kept |
| `TRUSTED_PROXY_ADDRESSES` | | the proxies in front of `stf-proxy`, comma separated addresses of the proxies only (`10.0.0.5,10.0.0.6`), never a docker network or its gateway: the only clients whose `X-Forwarded-For` and `X-Forwarded-Proto` it takes, see [A proxy in front of stf-proxy](#a-proxy-in-front-of-stf-proxy); empty: none; an invalid address is reported and skipped; the value of the previous setup is kept |
| `ACME_ENABLED` | `false` | `true`: the service `acme` (the profile `acme`) gets and renews the certificate of https from an ACME CA, with an `https` `STF_URL` only, see [ACME](#acme); `false`: the certificate of `configuration/stf-proxy/ssl` is the one of the user; the value of the previous setup is kept |
| `ACME_EMAIL` | | mandatory with `ACME_ENABLED=true`: the email of the account with the CA; the value of the previous setup is kept |
| `ACME_DNS_PROVIDER` | | mandatory with `ACME_ENABLED=true`: the code of the [DNS provider of lego](https://go-acme.github.io/lego/dns/) of the DNS-01 challenge (e.g. `route53`, `cloudflare`), its credentials in `acme.env`; the value of the previous setup is kept |
| `ACME_DOMAINS` | | the names of the certificate, comma separated (e.g. a wildcard `*.example.com`); empty: the host of `STF_URL`; the value of the previous setup is kept |
| `ACME_SERVER` | | the directory of the ACME CA; empty: Let's Encrypt (`https://acme-v02.api.letsencrypt.org/directory`); the value of the previous setup is kept |
| `ACME_RENEW_DAYS` | `30` | `acme` renews the certificate these days before its expiry (a third of the validity of the certificates of the CA when it is not shorter than that); the value of the previous setup is kept |
| `ACME_OPTIONS` | | more options of lego, space separated (e.g. `--dns.resolvers 1.1.1.1:53`); the value of the previous setup is kept |
| `MDM_ENFORCE_NODE_BINDING` | `true` | `true`: a node acts on the MDM of the devices STF binds to it only (`STF_TOKEN`, made by `start`), see [Node binding of the MDM](#node-binding-of-the-mdm); `false`: every node acts on every device and gets the secrets of every Android agent (`doctor` warns). An MDM that ran with the earlier default `false` keeps it, see [Safe defaults of the MDM](#safe-defaults-of-the-mdm); the value of the previous setup is kept |
| `MDM_ANDROID_SHARED_SECRET_ALLOWED` | `false` | `false`: every Android agent has the secret of its device, the shared secret of Headwind MDM is refused; `true`: the agents not enrolled again keep the shared secret (`doctor` warns, and lists them), see [Secrets of the Android agents](#secrets-of-the-android-agents). An MDM that ran with the earlier default `true` keeps it; the value of the previous setup is kept |
| `MDM_ANDROID_LEGACY_SETUP` | `false` | `false`: the secret of an Android agent never goes into a command line of its device (the staged setup of mcloud-agent); `true`, an opt-in for Android 8 and the agents without the staged setup: the setup and the release with the secret in their arguments, readable by the remote debug of the users of the device while they run (`doctor` warns). An MDM that ran with the earlier default `true` keeps it; the value of the previous setup is kept |
| `BACKUP_AGE_RECIPIENTS` | | the public keys of age `backup` also encrypts the backup for, separated by commas only, all post-quantum (`age1pq1...`) or all classic (`age1...`, ssh); empty: no encrypted archive, see [Encrypted backup](#encrypted-backup); the value of the previous setup is kept |
| `BACKUP_KEEP` | `7` | the newest encrypted archives kept in `backup/encrypted`, see [Encrypted backup](#encrypted-backup); the value of the previous setup is kept |
| `LOG_MAX_SIZE`, `LOG_MAX_FILE` | `50m`, `5` | the rotation of the logs of every service (the json-file driver of docker): the size of a file and the number of the files; the values of the previous setup are kept |
| `MEM_LIMIT_*`, `RETHINKDB_CACHE_SIZE`, `HMDM_JAVA_OPTS` | see [Memory limits](#memory-limits) | the memory limits of the services, the cache of RethinkDB and the heap of Headwind MDM; the values of the previous setup are kept |
| `TAG_NGINX` | `1.31.10` | the tag of `nginx` |
| `TAG_ALPINE` | `3.24.4` | the tag of `alpine` (the services `wireguard` and `acme`, the archives of the volumes of the MDM, age of the [encrypted backup](#encrypted-backup) on a server without it) |
| `TAG_SELENIUM_HUB` | `develop-latest` | the tag of `public.ecr.aws/zebrunner/mcloud-grid`: on `develop` the newest image of the `develop` of mcloud-grid, a release pins the latest release of mcloud-grid |
| `TAG_RETHINKDB` | `2.4.4-bookworm-slim` | the tag of `rethinkdb` |
| `TAG_STF` | `develop-latest` | the tag of `public.ecr.aws/zebrunner/stf`: on `develop` the newest image of the `develop` of zebrunner/stf, a release pins the latest release of zebrunner/stf |
| `TAG_MDM` | `develop-latest` | the tag of `public.ecr.aws/zebrunner/mcloud-mdm` (the MDM): on `develop` the newest image of the `develop` of mcloud-mdm, a release pins the latest release of mcloud-mdm |
| `TAG_NANOHUB` | `0.2.0` | the tag of `ghcr.io/micromdm/nanohub` (the MDM of iOS) |
| `TAG_MDM_MYSQL` | `8.4.13` | the tag of `mysql` (the storage of NanoHUB): a patch version, so two setups of a commit run the same MySQL; a newer one of 8.4 is a change of this tag |
| `TAG_HMDM` | `0.1.9` | the tag of `headwindmdm/hmdm` (the MDM of Android, amd64 only) |
| `TAG_MDM_POSTGRES` | `16.16-alpine` | the tag of `postgres` (the storage of Headwind MDM): a patch version, as `TAG_MDM_MYSQL`; a newer one of 16 is a change of this tag |
| `AUTH_SYSTEM` | `auth-mock` | the sign-in unit of STF: `auth-mock`, `auth-oauth2` or `auth-ldap` of the [setup](#sign-in), `auth-zebrunner` in [Zebrunner CE](#zebrunner-ce) by default |
| `AUTH_URL` | `auth/mock/` | the path of the sign-in: `auth/mock/`, `auth/oauth/`, `auth/ldap/`, `auth/zebrunner/` |

`variables.env`, the settings of the STF units and of the grid: the STF units get all of them, the grid only `STF_TOKEN`, `PLAYWRIGHT_ENABLED`, `METRICS_ENABLED`, its [settings](#more-settings) and `GRID_AUTH_SECRET`, which `setup` and `start` copy into `grid.env` (its env file, readable for its owner only), so it gets none of the other secrets; change them in `variables.env`, then `./zebrunner.sh restart`:

| Variable | Default | Description |
| --- | --- | --- |
| `SECRET` | generated | the secret of the sessions of STF; the setup generates it once, a change of it ends the sessions. The access tokens made with it by an earlier STF (signed with it, `STF_TOKEN` too) work with it only: `stf migrate` hashes the ones of the current `SECRET` and keeps the others failing, see [Access tokens](#access-tokens); the tokens STF makes now are hashes and do not depend on it |
| `STF_STORAGE_TOKEN` | generated | the internal token of the STF units: the storage, the triproxies and the internal routes of the registry of the nodes; the nodes use their own tokens |
| `STF_TOKEN` | made by `start` | the access token of an admin of STF: the grid reserves the devices and verifies the tokens of the nodes with it, the [node commands](#commands-of-the-nodes), `adb-relay` and `wireguard` read the registry of the nodes with it; see [STF_TOKEN](#stf_token) |
| `GRID_AUTH_SECRET` | generated | the secret `stf-proxy` gives the grid with the users of STF it let in, see [Access to the grid](#access-to-the-grid); `setup` generates it once (`start` too for a `variables.env` of an earlier MCloud) and writes it into `grid.env` and `configuration/stf-proxy/grid-auth.conf` |
| `STF_URL` | the setup | the public URL of MCloud, `STF_URL` of `.env`, also the one the enrollment gives the nodes |
| `STF_ROOT_GROUP_NAME` | `MCloud` | the root group of STF |
| `STF_ADMIN_NAME`, `STF_ADMIN_EMAIL` | `admin`, `admin@zebrunner.com` | the administrator of STF, the owner of the root group |
| `ZEBRUNNER_LOGIN_URL`, `ZEBRUNNER_USERINFO_URL` | | the endpoints of Zebrunner IAM for `auth-zebrunner`, set by the setup of Zebrunner CE |
| `STF_AUTH_MOCK_USE_BASIC_AUTH`, `STF_AUTH_MOCK_BASIC_AUTH_USERNAME`, `STF_AUTH_MOCK_BASIC_AUTH_PASSWORD` | `true`, `mcloud`, generated | the shared user and password in front of the mock sign-in |
| `STF_AUTH_MOCK_ADMIN_BASIC_AUTH_USERNAME`, `STF_AUTH_MOCK_ADMIN_BASIC_AUTH_PASSWORD` | `mcloud-admin`, generated | the user and the password the admins of STF sign in with: the shared password of the users signs in no admin; `setup` and, for a `variables.env` of an earlier MCloud, `start` make them and print them once |
| `OAUTH_AUTHORIZATION_URL`, `OAUTH_TOKEN_URL`, `OAUTH_USERINFO_URL`, `OAUTH_CLIENT_ID`, `OAUTH_CLIENT_SECRET`, `OAUTH_SCOPE`, `OAUTH_DOMAIN` | | the OAuth2 sign-in, asked by the setup; `OAUTH_CALLBACK_URL` is `<STF_URL>/auth/oauth/callback`; `OAUTH_ALLOW_MISSING_EMAIL_VERIFIED` (`false`) and `OAUTH_STATE` (`true`, not in the file), see [OAuth2](#oauth2) |
| `LDAP_URL`, `LDAP_BIND_DN`, `LDAP_BIND_CREDENTIALS`, `LDAP_SEARCH_DN`, `LDAP_SEARCH_FIELD` | | the LDAP sign-in, asked by the setup |
| `RETHINKDB_PORT_28015_TCP` | `tcp://rethinkdb:28015` | the database of STF |
| `RETHINKDB_ENV_AUTHKEY` | generated | the password of the `admin` of RethinkDB the STF units connect with, `stf-migrate` sets it in the database |
| `STF_ZMQ_CURVE_SERVER_SECRET_KEY`, `STF_ZMQ_CURVE_SERVER_PUBLIC_KEY` | generated | the CURVE key pair of the triproxies of STF, the enrollment gives the public key to the node |
| `STF_ZMQ_CURVE_SECRET_KEY` | generated | the CURVE key of the STF units |
| `NODES_WG_PRIVATE_KEY` | made by `setup` and `start` | the private key of the [WireGuard tunnel of the nodes](#wireguard-tunnel-of-the-nodes) (base64, as `wg genkey`): made with `NODES_WIREGUARD=true` when it is empty (openssl or `patch/curve_keygen.py`) and kept afterwards, also when the tunnel is turned off; no STF unit gets it, `wireguard` reads it from `configuration/wireguard/private-key`; a new key needs a new invite of every node |
| `STF_NODES_API_URL` | `http://stf-api:3000` | the API of the nodes for the units without the database, called with `STF_STORAGE_TOKEN`: the triproxies read the keys of the nodes every 5 seconds, the storage checks the token of a node there and trusts a valid one 30 seconds (a refused one 5 seconds); `stf-proxy` refuses its internal routes (`/api/v1/zebrunner/nodes`) |

### More settings

`variables.env.original` lists the other settings an operator may change, commented with their defaults and what they do: uncomment one in `variables.env` with a value (in single quotes when it has other characters than letters, digits and `_./:@%+,=-`: `setup` and `start` read the file as a shell script), then `./zebrunner.sh restart`; `setup` keeps them.

- STF (every STF unit gets them, an empty value is not the default): `STF_SESSION_TTL_SECONDS`, the lifetime of a session; `STF_CONTACT_EMAIL`, the address of "Contact Support"; `STF_STORAGE_TEMP_DOWNLOAD_ALLOW`, the private networks the apps may be installed from by URL; `STF_APP_USER_PROFILE_URL`, the profile page of a user; `STF_PROCESSOR_LOW_BATTERY_THRESHOLD` and `STF_PROCESSOR_LOW_BATTERY_RELEASE`, `15` and `25` %, the [low battery](#devices-skipped-by-automation) of the devices; `STF_PROCESSOR_AUTO_RESTORE_OWNER`; `OAUTH_STATE` and `LDAP_SEARCH_CLASS`, `LDAP_SEARCH_SCOPE`, `LDAP_SEARCH_FILTER`, `LDAP_TIMEOUT`, `LDAP_USERNAME_FIELD` of the [sign-in](#sign-in). They are described in [ZEBRUNNER.md of STF](https://github.com/zebrunner/stf/blob/develop/ZEBRUNNER.md#configuration) and by `stf <unit> --help`.
- The grid (`GRID_SETTINGS` of `zebrunner.sh`, described in [mcloud-grid](https://github.com/zebrunner/mcloud-grid#configuration)): the timeouts of the sessions and of the devices skipped (`GRID_TIMEOUT`, `STF_TIMEOUT`, `STF_DEVICE_*_TIMEOUT`, ...), `MAX_NEW_COMMAND_TIMEOUT`, `NODE_ALLOWED_NETWORKS`, `MCLOUD_LOG_LEVEL` (`FINE` for the details of the grid in its JSON logs), `JAVA_HEAP_OPTS` (within `MEM_LIMIT_GRID` of `.env`), ... `setup` and `start` copy the ones with a value into `grid.env`; an empty one is the default of MCloud (`GRID_NEW_SESSION_WAIT_TIMEOUT=600000`, a new session waits for a device up to 10 minutes, nginx of `stf-proxy` 20; `CHECK_APPIUM_STATUS=true`), or of the grid. `docker-compose.yml` sets no setting of the grid: its `environment` would override them.

### STF_TOKEN

`./zebrunner.sh start` makes an empty `STF_TOKEN` of `variables.env` before it starts the services: `stf migrate` (it creates the admin of `STF_ADMIN_NAME` and `STF_ADMIN_EMAIL`), then `stf token-add` of the STF image (`docker compose run` of `stf-migrate`) creates an access token of the admin in the database (STF keeps its hash, see [Access tokens](#access-tokens)), with the title `mcloud` (Settings, Keys of the admin). No sign-in is needed, so it works with every sign-in (mock, OAuth2, LDAP, Zebrunner). The token is written to `variables.env` and `grid.env`; a token that is set is never replaced, so set your own one there to use it, or empty it and run `./zebrunner.sh restart` for a new one (the earlier token titled `mcloud` is removed). When the token can't be made (an STF image of `TAG_STF` without `stf token-add`, a database that does not start), `start` goes on and warns: generate an access token of the admin in STF (Settings, Keys), set it as `STF_TOKEN` and run `./zebrunner.sh restart`.

#### Access tokens

STF keeps the sha256 of every access token (`STF_TOKEN`, the tokens of the tests and of CI), never the token: a copy of the database or of its backup (`backup/rethinkdb.tar.gz`) gives no token. The tokens of an earlier STF are replaced by their hashes by `stf migrate`, which `./zebrunner.sh start` and `restart` run before the services: they keep working, nothing is to be done (a token made with another `SECRET`, which did not work, is left as it is). A token may get an expiry (Settings, Keys: "Expires in (days)"; `ttl` of `POST /api/v1/user/accessTokens`), `STF_TOKEN` has none. A token that is lost can't be shown again: remove it in Settings, Keys and generate a new one (for `STF_TOKEN`: empty it in `variables.env` and run `./zebrunner.sh restart`). An earlier `TAG_STF` does not read the hashes: after going back to it, generate new tokens.

### Sign-in

The interactive setup asks the sign-in of STF; Zebrunner CE signs in through Zebrunner IAM (`auth-zebrunner`) by default, see [Zebrunner CE](#zebrunner-ce). The default of the first setup is `mock` for a private `STF_URL` (a loopback or private address, `localhost`, a name of `.local`, `.lan`, `.internal` or `.home.arpa`) and `oauth2` for any other: the mock sign-in at a public address needs the answer `y` to its own question, as its users may sign in as each other (the end of the input there ends the setup), and `start` and `doctor` warn about it. The values the setup asks are written quoted into `variables.env` (quotes and backslashes are not supported) and are the defaults of the next setup.

| Sign-in | Who is the user | The setup asks |
| --- | --- | --- |
| `mock` (default at a private address) | anyone who knows the shared user and password (basic authentication) types a name and an email; an admin of STF (`STF_ADMIN_*` and the users made admins) signs in only with the user and the password of the admins (`STF_AUTH_MOCK_ADMIN_BASIC_AUTH_*`), the shared ones sign in no admin. The users may still sign in as each other (any name and email): share the password with the trusted users only, use OAuth2 or LDAP for users who must not | nothing, both passwords are generated and printed |
| `oauth2` | the user of an OpenID Connect / OAuth2 provider (Google, Azure AD, Keycloak, GitLab, ...): an email of `OAUTH_DOMAIN` that the provider reports as verified (`email_verified`), see [OAuth2](#oauth2); the admin is the user with the email `STF_ADMIN_EMAIL` | the authorization, token and user info URLs, the client of MCloud at the provider (its redirect URL is `<STF_URL>/auth/oauth/callback`), the scope (`openid email`), the domain (the setup and `doctor` warn when it is empty) |
| `ldap` | the user of the directory with its password | the URL, the bind DN and password (empty for an anonymous search), the search DN and the attribute of the user name (`uid`) |

#### OAuth2

The email of the profile of the user info URL is the identity of the user, so set `OAUTH_DOMAIN` (the email domain of the users, `user@<domain>` only): without it every account of the provider with a verified email signs in, with a public provider such as Google anyone; `./zebrunner.sh setup` and `doctor` warn about it. STF takes only a profile that reports the email as verified (`email_verified` `true`, or `verified_email` of the v1/v2 user info of Google) and checks the `state` parameter of the sign-in in a cookie of its own (STF of `TAG_STF` with the OAuth2 hardening; an earlier one took a profile without `email_verified`).

| Variable of `variables.env` | Default | Effect |
| --- | --- | --- |
| `OAUTH_DOMAIN` | | the email domain of the users; empty: any (a warning of `doctor`, a failure with `OAUTH_ALLOW_MISSING_EMAIL_VERIFIED=true`) |
| `OAUTH_ALLOW_MISSING_EMAIL_VERIFIED` | `false` | `true`: a profile without `email_verified` signs in too, for a provider that never sends it (the user info `https://graph.microsoft.com/oidc/userinfo` of Azure AD / Entra ID, a generic OAuth2 user info); only with `OAUTH_DOMAIN` and a provider where no user sets an email of somebody else (a single-tenant application of Azure AD). A profile with `email_verified` `false` is refused anyway |
| `OAUTH_STATE` | `true` | `false` turns the `state` parameter off, for a provider that drops it (a page of another site could then sign a browser in as somebody else) |

Google: authorization URL `https://accounts.google.com/o/oauth2/v2/auth`, token URL `https://oauth2.googleapis.com/token`, user info URL `https://openidconnect.googleapis.com/v1/userinfo`, scope `openid email`, `OAUTH_DOMAIN` the domain of the Google Workspace. Another OpenID Connect provider (Keycloak, Okta, Auth0, GitLab): the `authorization_endpoint`, `token_endpoint` and `userinfo_endpoint` of its `/.well-known/openid-configuration`; its user info must give `email` and `email_verified` (Keycloak: the "Email verified" of the user). `docker logs stf-auth` tells why a sign-in was refused.

### https

`./zebrunner.sh setup` with the `https` protocol turns on the ssl of `stf-proxy` with the certificate of the host: put it into `configuration/stf-proxy/ssl/ssl.crt` and its key into `configuration/stf-proxy/ssl/ssl.key` (PEM). Without them the setup warns and goes on, but `./zebrunner.sh start` starts nothing until they are there (nginx of `stf-proxy` does not start without them); the setup fails for a key of another certificate and for the self-signed pair the repository had (its private key is public), then nothing but the answers is written: they are the defaults of the next setup. Zebrunner CE gives its own certificate (`nginx/ssl` of Zebrunner CE, its nginx is in front of `stf-proxy`): the setup copies it and warns when it is missing or the self-signed one of the repository of Zebrunner CE. `shutdown` keeps the certificate. `stf-proxy` passes its own scheme to STF (`X-Forwarded-Proto`, the one of a [trusted proxy in front of it](#a-proxy-in-front-of-stf-proxy) when there is one, never the header of a client); STF also makes its cookies `Secure` for an https `STF_URL` whatever the headers say. The ssl settings allow TLS 1.2 and 1.3 only. The nodes trust the certificate by its pin, a self-signed one is fine for them. [ACME](#acme) gets and renews a certificate of a public CA instead.

#### A self-signed certificate or one of a private CA

A server in a private network (a lab, a home) needs no public address, no DNS name and no public CA: `STF_URL` may be the LAN address of the server with a self-signed certificate of that address, e.g. `openssl req -x509 -newkey rsa:2048 -nodes -days 825 -subj /CN=192.0.2.10 -addext subjectAltName=IP:192.0.2.10 -keyout configuration/stf-proxy/ssl/ssl.key -out configuration/stf-proxy/ssl/ssl.crt` (the name or address of `STF_URL` in its `subjectAltName`), or a certificate of a private CA. The STF units fetch the files of the storage from `STF_URL` (the resizing of the screenshots, the install of the apps, the upload of an app by its URL) and the [MDM](#mdm) gives its CA to the devices, so `setup` and `start` give them the CA of such a certificate:

- a self-signed `ssl.crt` (or a chain of `ssl.crt` with the self-signed root of a private CA): the certificate (the root) itself;
- a certificate of a private CA whose root is not in `ssl.crt`: put the certificate of the CA (PEM) into `configuration/stf-proxy/ssl/ca.crt`; the setup reports a certificate no CA of the server verifies without it. `ca.crt` must verify `ssl.crt` (`openssl verify -CAfile ca.crt -untrusted ssl.crt ssl.crt`), otherwise `start` warns and `doctor` fails; only its certificates are taken;
- a certificate the CAs of the server verify (a public CA, ACME): nothing, the containers trust the public CAs.

The CA is written into `configuration/ca/ca-<the first 12 characters of its SHA-256>.pem` (readable for every user, a certificate is no secret) and its path in the containers into `STF_URL_CA_FILE` of `.env`: every STF unit trusts it besides the public CAs (`NODE_EXTRA_CA_CERTS`, with `configuration/ca` mounted at `/etc/mcloud/ca`), `mcloud-mdm` gives it to the iOS devices in the enrollment profile, which pins the MDM to it (`MDM_TLS_CA_FILE`), and to the Android agents with their setup (`HMDM_TLS_CA_FILE`). A new CA has a new name, so `start` (also `restart`) recreates the containers that read it; run `./zebrunner.sh start` after a change of the certificate. A new self-signed certificate is a new CA: the iOS devices enrolled with the old one enroll again, the Android agents need a new setup; with a private CA (`ca.crt`) a new certificate of it keeps the CA. `NODE_TLS_REJECT_UNAUTHORIZED=0` in `variables.env`, the workaround of an earlier MCloud, turns off the check of every certificate of the STF units: remove it, `doctor` warns about it. The browsers and the clients of the grid (the tests) trust the certificate only when their system or their settings have it (or its CA), otherwise they warn or refuse it.

### ACME

`ACME_ENABLED=true` of `.env` (off by default) gets the certificate of https from an ACME CA, Let's Encrypt by default, instead of the one of the user, and renews it: the service `acme` (the profile `acme`, `alpine` with `lego` and `openssl` of its packages) checks `configuration/stf-proxy/ssl/ssl.crt` at its start and every 12 hours and gets a new one when it is missing, not of `ssl.key`, not of the names or expires within `ACME_RENEW_DAYS` (`30`; an `ACME_RENEW_DAYS` not shorter than the validity of the certificates of the CA would renew at every check and reach the limits of the CA, `acme` warns and renews a third of the validity before the expiry instead); after a failure it tries again every hour and the current certificate stays (`ACME_CHECK_SECONDS` and `ACME_RETRY_SECONDS` of `.env` change these times, `43200` and `3600` by default). Not with http, not in [Zebrunner CE](#zebrunner-ce) (its nginx in front has the certificate): `start` warns and `acme` does not run.

- The names: the host of `STF_URL`, or `ACME_DOMAINS` (comma separated, e.g. `mcloud.example.com,*.mcloud.example.com`). A certificate of its own name for every server is better than a wildcard shared by the servers: the key of a server stays on it.
- The challenge: DNS-01 only. The CA checks the TXT record `_acme-challenge.<name>` that `acme` writes with the DNS provider of `ACME_DNS_PROVIDER` (the code of a [DNS provider of lego](https://go-acme.github.io/lego/dns/), e.g. `route53`, `cloudflare`, `gcloud`, `azuredns`): no port is opened, it works behind NAT and for a wildcard. The credentials of the provider are its variables of lego in `acme.env` of the folder (e.g. `AWS_ACCESS_KEY_ID`; `LEGO_EAB_KID` and `LEGO_EAB_HMAC` with `--eab` of `ACME_OPTIONS` for a CA with External Account Binding): the env file of `acme` only, readable for its owner, `backup` copies it, `shutdown` keeps it; `start` warns without it (an empty file for a provider without credentials, e.g. an IAM role of the instance).
- The key: kept. The new certificate has the key of `ssl.key` (also of a certificate put there by hand before), so the pins of the nodes (the join string) and of the Android agents (`HMDM_TLS_PIN` of mcloud-mdm) stay valid; a new key (`ec256`) only without a usable `ssl.key` (missing, of another certificate, or the public one of the self-signed pair of the repositories). A new key on purpose: remove `ssl.crt` and `ssl.key`, `./zebrunner.sh start`, then invite the nodes that pin the old key again.
- The install: the new pair is checked (its key, its names, its dates), written next to the old one and renamed over it for the owner of the folder (`ssl.key` readable for it only); `stf-proxy` and `mcloud-mdm-mqtt` check the files every minute and reload nginx after `nginx -t` (`configuration/acme/ssl-reload.sh`, which the entrypoint of the nginx image runs with `ACME_ENABLED=true` only): no restart, and no container gets the socket of docker.
- The first certificate: `./zebrunner.sh start` without a valid certificate starts `acme` first and waits 10 minutes at most for its certificate; the setup of https with ACME needs none.
- `ACME_SERVER`: another CA (e.g. `https://acme-staging-v02.api.letsencrypt.org/directory` of Let's Encrypt for a trial, its certificates are not trusted); `ACME_OPTIONS`: more options of lego (e.g. `--dns.resolvers 1.1.1.1:53`).
- `docker logs acme` shows every check; `./zebrunner.sh doctor` the settings and the health of `acme` (unhealthy after a failed check). `ACME_ENABLED=false` and `./zebrunner.sh start` remove `acme` (a running one would still replace the certificate), the last certificate stays. `start` takes no certificate as ready for `stf-proxy` that is the self-signed pair of the repositories: `acme` replaces it first.

Route53 of AWS, with a user that changes the TXT record of the challenge in the hosted zone of the name only:

```bash
# .env
ACME_ENABLED=true
ACME_EMAIL=admin@example.com
ACME_DNS_PROVIDER=route53
# acme.env
AWS_ACCESS_KEY_ID=<access key id>
AWS_SECRET_ACCESS_KEY=<secret access key>
AWS_REGION=us-east-1
AWS_HOSTED_ZONE_ID=<hosted zone id>
```

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {"Effect": "Allow", "Action": "route53:GetChange", "Resource": "arn:aws:route53:::change/*"},
    {"Effect": "Allow", "Action": "route53:ListResourceRecordSets", "Resource": "arn:aws:route53:::hostedzone/<hosted zone id>"},
    {
      "Effect": "Allow",
      "Action": "route53:ChangeResourceRecordSets",
      "Resource": "arn:aws:route53:::hostedzone/<hosted zone id>",
      "Condition": {
        "ForAllValues:StringEquals": {
          "route53:ChangeResourceRecordSetsNormalizedRecordNames": ["_acme-challenge.mcloud.example.com"],
          "route53:ChangeResourceRecordSetsRecordTypes": ["TXT"],
          "route53:ChangeResourceRecordSetsActions": ["UPSERT", "DELETE"]
        }
      }
    }
  ]
}
```

The credentials of the main zone need not be on the server at all: a CNAME `_acme-challenge.mcloud.example.com` to a name of a zone of its own (e.g. `mcloud.acme.example.com`) moves the challenge there, lego follows it; the user then changes that name of that zone only.

### Zebrunner CE

[Zebrunner CE](https://zebrunner.github.io/community-edition) runs `./zebrunner.sh setup` of its `mcloud` folder with `ZBR_INSTALLER=1` and its settings: the URL of Zebrunner CE, its nginx is in front of `stf-proxy` (its port `STF_PORT` is `8082`, the port of Zebrunner CE belongs to its nginx), its certificate, the sign-in through Zebrunner IAM. `./zebrunner.sh setup` run in the `mcloud` folder of Zebrunner CE keeps them (from `backup/settings.env` of the last setup of Zebrunner CE) and asks only the admin and the sign-in: `zebrunner` (Zebrunner IAM), `mock`, `oauth2` or `ldap`; the setup of Zebrunner CE keeps that sign-in. Restart the services after it: `./zebrunner.sh restart`.

### A proxy in front of stf-proxy

`stf-proxy` gives STF the scheme and the address of the client itself: `X-Forwarded-Proto` is its own scheme, `X-Forwarded-For` and `X-Real-IP` the address of the client of the connection, on every location; the `X-Forwarded-*` and `X-Real-IP` headers of a client are ignored, so it cannot drop the `Secure` flag of the session cookie or pass for another address (in the logs, the limits of the enrollment, the port forwards of STF). A proxy in front of `stf-proxy` that ends TLS or holds the address of the client (e.g. a load balancer, the nginx of [Zebrunner CE](#zebrunner-ce)) is trusted only when its address is in `TRUSTED_PROXY_ADDRESSES` of `.env` (e.g. `TRUSTED_PROXY_ADDRESSES=10.0.0.5`, the address of the proxy as `stf-proxy` sees it): its `X-Forwarded-Proto` (`http` or `https`) is the scheme, and the last address of its `X-Forwarded-For` that is not one of the trusted proxies is the client (the `realip` module of nginx). Such a proxy must set both headers itself (`X-Forwarded-Proto $scheme`, `X-Forwarded-For $proxy_add_x_forwarded_for` of nginx) and be the only way to `stf-proxy`. Trust the address of the proxy only, never a docker network (e.g. `172.18.0.0/16` of `infra`) or its gateway (`docker network inspect infra`): the network holds every container of `infra` (the device containers of a node on the server too) and its gateway, and docker gives `stf-proxy` from the gateway every connection of the server and of the containers of its other networks to the published ports of `stf-proxy`, and the IPv6 clients `docker-proxy` forwards to the IPv4-only network `infra`. Any of them would set its own `X-Forwarded-For` and `X-Forwarded-Proto`: another client address for the sites of the [MDM](#mdm), the limits of the enrollment and the logs, or the `Secure` flag dropped from the session cookie. A proxy in a container of `infra` (e.g. the nginx of Zebrunner CE) has an address docker may change at its next start, unless its network has a subnet of its own and the proxy a fixed address in it (`ipv4_address` of docker compose); a proxy on the server itself reaches `stf-proxy` from the gateway, so trust the gateway for it only when no other host reaches `STF_PORT` (closed in the firewall of the server, IPv6 too; docker publishes its IPv4 ports past the `INPUT` rules, use the `DOCKER-USER` chain of iptables). `./zebrunner.sh doctor` warns when `TRUSTED_PROXY_ADDRESSES` covers the gateway of `infra`. `setup` and `start` write `configuration/stf-proxy/trusted-proxies.conf` from it, a running `stf-proxy` reads a change at `start`; `start` writes the `nginx.conf` of an earlier setup again (unless it was changed by hand, then it warns: run `./zebrunner.sh setup`).

### Security headers

`stf-proxy` adds `Strict-Transport-Security` over https (its own, or a trusted proxy in front of it), `Referrer-Policy: no-referrer`, `X-Content-Type-Options: nosniff`, `X-Frame-Options: SAMEORIGIN` and `Content-Security-Policy: frame-ancestors 'self'` to every response and removes `X-Powered-By`: MCloud is not embedded into the pages of other sites. A site that frames MCloud (e.g. another host of Zebrunner) needs `frame-ancestors 'self' https://<host>` instead and no `X-Frame-Options` in `configuration/stf-proxy/nginx.conf`; `./zebrunner.sh setup` writes it again from `nginx.conf.original` and keeps the changed one as `nginx.conf.previous`. The setup stores the SHA-256 of the `nginx.conf` it writes in `configuration/stf-proxy/nginx.conf.sha256` (`backup` and `restore` copy it with `nginx.conf`): the previous `nginx.conf` is a changed one only when its checksum is another one, so a change of the protocol or a new `nginx.conf.original` of an upgrade keeps no `nginx.conf.previous`. Without the checksum (the first setup after the upgrade from a release without it) a `nginx.conf` other than the one of the current `nginx.conf.original` for http or https is taken as changed.

### Authentication of the nodes

The nodes connect to ZeroMQ of STF (the triproxies), their Appium nodes register in the grid, their devices upload to the storage of STF. None of them has an authentication of its own: anyone who reaches their ports reads the events of all the devices or sends commands to them, and an Appium node registered in the grid gets the sessions of its device with their capabilities (the personal `zebrunner:STF_TOKEN` too). So every node has an identity of its own, given by its [enrollment](#enrollment) and kept by STF in its registry of the nodes:

- the triproxies let in the STF units and the CURVE keys of the active nodes only ([ZeroMQ of STF](https://github.com/zebrunner/stf/blob/develop/ZEBRUNNER.md#zeromq)), the traffic is encrypted; `./zebrunner.sh setup` makes the keys of the server (X25519, as `stf curve-keygen`) with openssl or, where it has no X25519, with `patch/curve_keygen.py`;
- the grid registers an Appium node only with the token of an active node, which STF verifies for the address of that node ([Node registration of mcloud-grid](https://github.com/zebrunner/mcloud-grid#node-registration)), over TLS or the WireGuard tunnel (see [Grid of the nodes](#grid-of-the-nodes)), and sends a hub token derived from it with its requests to it, never the node token: the Appium of a device answers the grid only, the devices are used through `/mcloud/wd/hub` and reserved in STF;
- STF binds a device to its node only with a proof of the token of the node from the address of the node, and refuses the registration of any other device;
- the storage of STF accepts the uploads of the devices with the token of an active node only;
- RethinkDB has a password, `RETHINKDB_ENV_AUTHKEY`, its web console is off and its port is not published: only the STF units of the server use the database.

The nodes need mcloud-agent, mcloud-grid and STF of the same MCloud release.

### Grid of the nodes

The node token is the credential of a node for STF, the storage and the MDM, so it never crosses a network unencrypted:

- The Appium of a node registers in the grid with its node token over TLS: `https://<host of STF_URL>:<STF_PORT>/grid/register` and `GET /grid/api/proxy` of `stf-proxy` (the server of `STF_URL`, its certificate and the pin of the join string, as the containers of STF of the node), which pass them on to the grid and answer `404` for the other paths of `/grid` but the console resources. With the [WireGuard tunnel of the nodes](#wireguard-tunnel-of-the-nodes) the nodes register on the port of the grid of the nodes (`4446`) through the tunnel, encrypted by it, and `stf-proxy` answers `/grid/register` and `/grid/api/proxy` of `STF_PORT` `404` too: no path of the grid of the nodes is on the public port (`$nodes_grid_tls` of `configuration/stf-proxy/nodes-grid.conf`, written by `./zebrunner.sh setup` and `start` from `NODES_WIREGUARD`; `start` writes a generated `nginx.conf` of an earlier MCloud without its include again and warns about one changed by hand). mcloud-agent decides it for its node (`SELENIUM_PROTOCOL` of zebrunner/appium).
- A node asks the grid every few seconds whether it is still registered (`GET /grid/api/proxy?id=<node url>`) with its hub token: the grid tells only the requests with the hub token of that node that it is registered, anyone else learns nothing about the nodes and the Appium ports of their devices ([Node registration of mcloud-grid](https://github.com/zebrunner/mcloud-grid#node-registration)). The nodes of an earlier zebrunner/appium send no hub token in this check and are told about to anyone until they are updated.
- The grid answers the registration with a hub token of the node (`X-MCloud-Hub-Token`, an HMAC of the node token with a secret of the grid, new at every start of the grid) and sends that one to the Appium of the node with its requests, never the node token: the hub token opens the Appium of the devices of that node only, see [Hub token of mcloud-grid](https://github.com/zebrunner/mcloud-grid#hub-token-of-a-node). The grid reaches Appium over plain HTTP at the address of the node, so outside a trusted network the nodes use the tunnel: mcloud-agent refuses to deploy a node without the tunnel whose server or own address is not private.
- `stf-proxy` tells the grid how a node reached it (`X-MCloud-Node-Transport`: `tls`, `wireguard`, or `plain` for the port `4446` without the tunnel, never a header of the node). The plain registration without the tunnel and the nodes of an earlier release (they take the node token back from the grid) are deprecated: the grid takes them and logs a warning (once in 10 minutes), `./zebrunner.sh doctor` tells it; `NODE_LEGACY_REGISTRATION=false` in `.env` and `./zebrunner.sh restart` make the grid refuse them once every node is updated.

The rollout: update this server first (`stf-proxy` serves the registration over TLS, the grid gives the hub tokens and still takes the nodes of the earlier release), then mcloud-agent and the images of the nodes. A node updated before the server fails closed: its registration over TLS is answered `404` by the earlier `stf-proxy` and its Appium logs the reason (update the server); the earlier grid sends it the node token as before.

### Screens of the devices

The screen of a device is a WebSocket of its STF provider on the node, which the browser opens through `stf-proxy`: `/d/<address of the node>/<serial>/<port>/`, on a port 1024-65535. `stf-proxy` asks `stf-api` first (`auth_request` of `/api/v1/zebrunner/screen-auth` with the session cookie or the access token of the request and its URI in `X-Original-URI`, no other header of the user); `stf-api` allows it (`204`) only when the user is signed in (`401` otherwise) and uses the device (or is an admin of STF), the device is bound to an active node whose registered address is `<address of the node>` and `<port>` is the screen port of the device; anything else gets `403`. `stf-proxy` passes only the headers of the WebSocket to the node, with the screen ticket `stf-api` gives with the `204` (`X-MCloud-Screen-Ticket`, never given to the users: `/api/v1/zebrunner/screen-auth` answers them `403`; signed with the hash of the token of the node for the serial, the port and the user, valid for 30 seconds and for one connection): never the session cookie, the `Authorization` header, `X-Stf-Internal-Token` or another `X-Stf-*` header of the user. The screen WebSocket of the node takes a connection only with a valid ticket it did not take before, made for the user who uses the device at that moment (or for an admin of STF), so the screen ports of the nodes are no screens for the other hosts of their networks and a ticket seen on the way cannot be used again ([ZEBRUNNER.md of STF](https://github.com/zebrunner/stf/blob/develop/ZEBRUNNER.md#screens)). Keep the clocks of the server and the nodes in sync (NTP): a node whose clock is ahead refuses a ticket once its clock passed the expiry. Update the server and the nodes (their device images) together: the nodes of an earlier version refuse these tickets; until every node is updated, `STF_SCREEN_TICKET_V1=true` in `variables.env` (and `./zebrunner.sh restart`) makes `stf-api` give the reusable tickets of 60 seconds of the earlier versions, which the updated nodes take too. Remove it afterwards.

### Nodes in a private network

The nodes may be in a private network (LAN) with the MCloud server, only the server is public. The address of the invite of a node is its LAN address (or a LAN host name), its `STF_PROVIDER_HOST`, and `AGENTS_ADDRESS` of `.env` is the LAN address of the server:

- the screens: browser -> `wss://<public host>/d/<address of the node>/...` -> `stf-proxy` -> the node over the LAN;
- the tests: client -> `mcloud-grid` -> the Appium node of the node over the LAN; the hub registers an Appium node only when it reaches `http://<address of the node>:<Appium port>`, otherwise it answers the registration with `500` and logs `Node <url> is not reachable from the hub`;
- the enrollment, ZeroMQ of STF, the grid registration, the storage and S3 are outbound connections of the node, to the host of the join string (`AGENTS_ADDRESS`).

A public address of a node as its address, or a public name of the server for the node, often fails inside the LAN (no NAT hairpin): neither the hub nor `stf-proxy` connects to it, or the node does not reach the server. Only the remote debug of a user (`adb connect`) needs a route from the user to the node, or [the adb relay](#remote-debug-through-the-adb-relay).

### Remote debug through the adb relay

STF shows the remote debug of an Android device as `adb connect <host>:<port>`: the host is the address of its node (or `REMOTE_CONNECT_HOST` of mcloud-agent), the port is the remote debug port of the device on its node, `connect_port` of the device in mcloud-agent or `min_port` + 1 by default (its `min_port` is its screen). A node in a private network, where only the server of MCloud is public, works through the server, but the users do not reach the ports of its devices. The optional `adb-relay` relays the remote debug ports through the server:

1. Set `ADB_RELAY=true` of `.env` and `ADB_RELAY_PORTS` to the range of the remote debug ports the server relays, the one opened in its firewall (e.g. `ADB_RELAY_PORTS=7400-7999`).
2. Run `./zebrunner.sh restart`: it starts `adb-relay` and warns about an empty `STF_TOKEN` of `variables.env` and the invalid settings.
3. Set `REMOTE_CONNECT_HOST` of mcloud-agent of these nodes to the public name of MCloud (the host of `STF_URL`) and deploy it again: STF shows `adb connect <REMOTE_CONNECT_HOST>:<port>` then (mcloud-agent passes it to [mcloud-device](https://github.com/zebrunner/mcloud-device)). `connect_port` of a device in mcloud-agent is optional: it sets the remote debug port, e.g. to keep the ports of the devices in `ADB_RELAY_PORTS`. Set `STF_CONNECT_PROXY_FROM` of mcloud-agent to the address of this server as the node sees it (not needed with the [WireGuard tunnel](#wireguard-tunnel-of-the-nodes): the node takes its address in the tunnel), so the node takes the address of the user from the relay (`ADB_RELAY_PROXY_PROTOCOL`).
4. Open `ADB_RELAY_PORTS` in the firewall of the server for the users, see [Firewall](#firewall), and the remote debug ports of the devices of the nodes for the server.

`adb-relay` reads the Android devices of the active nodes from the STF API (`GET /api/v1/nodes/relay`) every `ADB_RELAY_SYNC_SECONDS` (`300`) and relays the remote debug port of every one of them (`connectPort` of the device in STF) to the same port of the registered address of its node, present or not (the node refuses the port of an absent device): the address the admin gave in the invite, never an address the node or the device reports. It skips the addresses of the loopback (`127.x`, `0.x`, `localhost`), of the link (link-local `169.254.x`) and multicast or broadcast ones (`224.x` and above), as the registry of STF does: it resolves no host name and does not know the other addresses of the server, so a host name or another address of the server itself in an invite is relayed like the address of a node. It relays only the ports of `ADB_RELAY_PORTS` (none without it) and skips a port of MCloud, also before its service listens (`STF_PORT`, `4446`, `4447`, `7150`, `7160`, `7170`, `7250`, `7260`, `7270`, `MDM_MQTT_PORT` `31443`, `MDM_ADMIN_PORT` `9101`, `NODES_WG_PORT` `51820`) and a port another program of the server listens on (with `ADB_RELAY_ADDRESSES`: on one of these addresses or on every address); the screen ports are never relayed. A port of two devices is relayed for one of them: the device the relay already relays keeps it, otherwise the first by the label of its node and its serial; the log names the skipped one (a node can't take the port of a device of another node): change `connect_port` of one of the devices in mcloud-agent. As the absent devices stay relayed, the servers of nginx change only when a device is added to STF, removed from it or gets another port: then `adb-relay` reloads nginx, the open adb sessions go on, and checks that nginx listens on every port of the new servers (it keeps its old servers when a port can't be bound): when it does not, the error is logged, `adb-relay` keeps the servers nginx has and tries again on the next sync. `docker logs adb-relay` lists the relayed devices and the skipped ones with the reason whenever they change, and every session: the client, the port, the node, the bytes and the duration.

STF is the single source of truth of the nodes and of their devices: the nodes need no channel and no secret to the relay, and after a restart of the relay, of STF or of a node the relay comes back to the devices of STF by itself. A new device is relayed within `ADB_RELAY_SYNC_SECONDS`, or at once after `./zebrunner.sh restart` (or `docker restart adb-relay`).

The relay reads the API with `STF_TOKEN` of `variables.env`, an access token of an admin: `./zebrunner.sh setup`, `start` and `restart` copy only this token into `configuration/adb-relay/stf-token` (readable for its owner only, empty with `ADB_RELAY=false`), the only secret of MCloud the relay on the network of the host gets, given to curl on its stdin; the relay reads it on every sync, so a new token needs `./zebrunner.sh start`, not a restart of the relay. It reaches the API through `stf-proxy` on `127.0.0.1:STF_PORT` of the server with the scheme of `STF_URL` (the certificate of the public name is not checked on the loopback address); when the API fails, the relay keeps its devices.

`adb-relay` is the nginx of `stf-proxy` (`TAG_NGINX`) in the network of the host (`network_mode: host`: a port per device, not published one by one) with `configuration/adb-relay/adb-relay.sh`, the sync: it listens on every relayed port on every address of the server (on the addresses of `ADB_RELAY_ADDRESSES` only when set) and connects to the same port of the node; an idle session ends after 24 hours. One client address has at most `ADB_RELAY_CLIENT_CONNECTIONS` (`64`) connections to the relay at a time, over all its ports (the `limit_conn` of nginx, `worker_connections` `16384` for every relayed port, adb session and connection to a node): a flood of connections of one address does not take the relay from the others. The address is the one the relay sees, the address it gives the node in the PROXY protocol header: the users behind one NAT share it, raise the limit for them (one `adb connect` is one connection). A connection over the limit is closed at once, before the node (`adb connect` fails), and `docker logs adb-relay` shows it with the status `503` and `limiting connections by zone "adb_relay_clients"`. `./zebrunner.sh` starts it (the compose profile `adb-relay`) only with `ADB_RELAY=true`; `stop`, `down`, `restart` and `shutdown` take it along also after it is turned off: run `./zebrunner.sh restart` after a change of the `ADB_RELAY*` settings (also in Zebrunner CE). On macOS the network of the host of Docker Desktop is the one of its VM: the ports need its host networking (Settings, Resources, Network).

The relay has no authentication of its own, the nodes check every connection. The remote debug port of a device listens only while a user of STF uses the device (the Remote debug of its dashboard starts it) and accepts (see [Remote debug of STF](https://github.com/zebrunner/stf/blob/develop/ZEBRUNNER.md#remote-debug)):

- the addresses of that user only: the browser that opened the dashboard of the device and the client of the `remoteConnect` API, as `stf-proxy` sees them (see [A proxy in front of stf-proxy](#a-proxy-in-front-of-stf-proxy)); the relay gives the node the address of the user in a PROXY protocol header (`ADB_RELAY_PROXY_PROTOCOL`), which the node takes from the address of `STF_CONNECT_PROXY_FROM` of mcloud-agent only. A connection from another address is closed before a byte of adb, and the dashboard of the user shows it;
- TLS 1.3: the node asks adb (platform-tools 30.0.0 or later) to upgrade the connection (STLS, as wireless debugging of Android 11 does), a plain `adb connect` is encrypted without `adb pair`;
- an adb key of that user only (STF, Settings, ADB keys): an unknown key makes STF ask that user to add it, add only your own keys.

Update the nodes (mcloud-agent with the STF of this MCloud) together with this server: a node of an earlier STF does not expect the PROXY protocol header and refuses the relayed connections (`ADB_RELAY_PROXY_PROTOCOL=false` until it is updated), and a node of this STF refuses the connections of the users while this server runs an earlier STF (it does not send their addresses).

### WireGuard tunnel of the nodes

Without the tunnel the server and its nodes talk over the network between them: the ports of the nodes of the server (`4446`, `7250`, `7270`) are open to the nodes, and the server reaches the screens, Appium and the remote debug of the devices at the address of their node, over plain HTTP and WebSocket (only ZeroMQ and the [registration of the grid](#grid-of-the-nodes) over the TLS of `STF_URL` are encrypted; the grid sends Appium the hub token of the node, not its node token). So mcloud-agent deploys a node without the tunnel only when its address and the address of the server are private (a LAN), see [mcloud-agent](https://github.com/zebrunner/mcloud-agent#wireguard-tunnel). With `NODES_WIREGUARD=true` (off by default; the interactive setup asks it for a public `STF_URL`, on by default for a first setup where the kernel has the `wireguard` module, and a change of it there needs a new invite of every node) every flow between the server and its nodes goes through a WireGuard tunnel instead: ZeroMQ, the grid registration, the grid to Appium, `stf-proxy` to the screens and `adb-relay` to the remote debug ports are encrypted and authenticated by the key of every node, the ports of the nodes of the server listen on its WireGuard address only (no rule of the firewall for them), and a node publishes the ports of its devices on its WireGuard address only. A node behind NAT or in another network needs no inbound port: it dials the server. The users (STF, the grid), the enrollment of a node and its `STF_URL` (https with the pin of the certificate) and the devices to the [MDM](#mdm) stay on the public network.

- The network is `NODES_WG_NETWORK` (`10.234.0.0/24`): the server is its first host (`10.234.0.1`), every node gets its own address there, which is its address in STF (the address of its invite), so the screens, the grid, `adb-relay` and `nodes check` work with it as with any address. Keep the network out of `10.233.0.0/16`, the docker networks of the devices of a node, and of the networks of the server and of the nodes.
- The server listens on the UDP port `NODES_WG_PORT` (`51820`) of the host of `STF_URL`, the nodes dial it there (`PersistentKeepalive` 25 seconds, for the nodes behind NAT).
- `./zebrunner.sh node-invite <label>` takes the address of the node of the label when it has one, otherwise the next free address of the network (not an address of a node of the registry, revoked ones too: `nodes delete` frees it); `node-invite <label> <address> [<minutes>]` takes an address of the network. The join string has the host of `STF_URL` and `grid=<WireGuard address of the server>:4446`. Two invites of new labels before one of them joins get the same address: STF refuses the second enrollment, invite it again.
- The enrollment gives the node the endpoint, the public key and the address of the server and its own address (`--nodes-wg-*` of `stf-api`); the node sends its WireGuard key with its CURVE key. STF refuses the enrollment of a node without a WireGuard key with `403` (`docker logs stf-api`: `the head needs WireGuard: update mcloud-agent`), and a key of another node.
- The service `wireguard` (the profile `wireguard`, `./zebrunner.sh start` runs it with `NODES_WIREGUARD=true` only) creates the interface `mcloud` in the network of the host with the private key of the server and its address and makes its peers the active nodes of the registry of STF with a WireGuard key and an address of the network, read every `NODES_WG_SYNC_SECONDS` (`5`) with `STF_TOKEN` as `adb-relay` does (`GET /api/v1/nodes` through `stf-proxy` on `127.0.0.1:STF_PORT`): an enrolled node is let in and a revoked or deleted node is cut within that time, without a restart; a failed read keeps the peers. `docker logs wireguard` shows the peers it adds and removes and the active nodes that are no peer, with the reason; it never logs the key of the server.
- The ports of the nodes: `stf-proxy` (`4446`) and `stf-triproxy-dev` (`7250`, `7270`) publish them on `127.0.0.1` of the server (`NODES_ADDRESS`), which exists at the boot already, and the relay of `wireguard` (the stream module of nginx) listens on the WireGuard address of the server for them once the interface is up and connects every connection to the same port of `127.0.0.1`. Docker starts the containers at the boot of the server in any order (`restart: always`, not the order of `docker-compose.yml`), so none of them waits for another one and the farm comes back by itself after a reboot; the relay connects to a port once it is published. Nothing listens on the WireGuard address while `wireguard` is stopped (`docker stop` removes the interface, a killed container takes its relay with it): the nodes reach nothing, the tunnel fails closed.
- The relay gives the grid of the nodes the address of the node by the PROXY protocol: the published `127.0.0.1:4446` leads to the listener `4447` of `stf-proxy` (`NODES_GRID_PORT`, `listen 4447 proxy_protocol` of `configuration/stf-proxy/nginx.conf`), which takes nothing without it, and `X-Real-IP` and `X-Forwarded-For` of `4446` are that address, never a header of the node (`start` writes the `nginx.conf` of an earlier setup again, a changed one gets a warning). ZeroMQ (`7250`, `7270`) is plain TCP: it authenticates the CURVE key of a node, not its address, and the triproxy logs the gateway of docker for the nodes. The relay has no idle timeout for days (the ZeroMQ connections of the devices stay open without traffic) and TCP keepalive on both sides; `docker logs wireguard` shows its failures (e.g. a port of the nodes taken on the WireGuard address), each one once a minute at most, a relay that stops is started again within 30 seconds. The healthcheck of `wireguard` is the interface with the address of the server and the relay listening on every port of the nodes.
- `wireguard` is the `alpine` image (`TAG_ALPINE`) with `wireguard-tools`, `iproute2`, `curl`, `nginx` with `nginx-mod-stream` and `bash` of its packages, installed by `apk` (signed packages) at the first start of the container, and `configuration/wireguard/wireguard.sh`: no image of its own to build or to keep up to date, the packages of the release of alpine. The tunnel is the `wireguard` module of the kernel of the server (Linux 5.6+), not a user space one: a server without it (`modprobe wireguard`) logs it and has no tunnel; Docker Desktop runs the tunnel in its VM but publishes the ports on its host, so the head with the tunnel needs a Linux server.
- The private key of the server is `NODES_WG_PRIVATE_KEY` of `variables.env`, made by `setup` or `start` once and kept; `setup` and `start` write it into `configuration/wireguard/private-key` (`600`, empty without the tunnel), which `wireguard` reads: never an environment variable or an argument of a process.

To turn it on for a farm:

1. Update STF first (`TAG_STF` of the release with the `--nodes-wg-*` options of `stf-api`, an STF without them does not start with the tunnel), then this repository, then mcloud-agent of the nodes (it sends its WireGuard key with the enrollment and runs the interface `mcloud` of the node).
2. Set `NODES_WIREGUARD=true` of `.env` (and `NODES_WG_NETWORK`, `NODES_WG_PORT` if needed), run `./zebrunner.sh setup` (or `start`: it makes the key) and `./zebrunner.sh restart`.
3. Open the UDP port `NODES_WG_PORT` of the server for the nodes; `4446`, `7250` and `7270` need no rule any more, close them on the public addresses (see [Firewall](#firewall)).
4. Invite every node again, `./zebrunner.sh node-invite <label>`: it enrolls with a WireGuard key and gets its address of the network (the nodes enrolled before the tunnel keep their old address and have no tunnel: `./zebrunner.sh nodes` shows `WIREGUARD no`, the server does not reach them). On the node: `./zebrunner.sh join`, `./zebrunner.sh ansible` and `zebrunner-farm restart` of mcloud-agent.
5. `./zebrunner.sh doctor` checks the tunnel: the network, the interface, the ports of the nodes on `127.0.0.1` (published by docker) and on the WireGuard address (the relay) and the latest handshake of every node (`warn` after 3 minutes or none); `./zebrunner.sh doctor` of mcloud-agent checks it on the node.

`NODES_WIREGUARD=false` and `./zebrunner.sh restart` turn it off: the ports of the nodes are on `AGENTS_ADDRESS` again, the key stays in `variables.env`; the nodes join again with an invite of the address the server reaches them at (`node-invite <label> <address>`).

### MDM

The MDM of the devices, [mcloud-mdm](https://github.com/zebrunner/mcloud-mdm): iOS with NanoHUB, Android with Headwind MDM and the agent of mcloud-mdm as the device owner (no factory reset), the admin UI of mcloud-mdm. Optional (the profile `mdm`), `https` only, on the domain of MCloud: no DNS name or certificate of its own; with a self-signed certificate or one of a private CA the devices get its CA, see [A self-signed certificate or one of a private CA](#a-self-signed-certificate-or-one-of-a-private-ca).

1. Set `MDM_ENABLED=true` of `.env` and `MDM_SITE_ADDRESSES` to the fixed public addresses of the sites of the devices and of the nodes (`curl ifconfig.me` on a node and on a device on the Wi-Fi of the site; a site in the network of the server: its private network too).
2. Put the agent of mcloud-mdm (`make agent` of mcloud-mdm, signed with the key of the farms) into `configuration/mdm/android/mcloud-mdm-agent.apk`.
3. Run `./zebrunner.sh start`: it generates `mdm.env`, the secrets of the MDM (the enrollment token of the nodes, the admin token of `mcloud-mdm` `MDM_ADMIN_TOKEN`, the API key of NanoHUB, the passwords of the databases and of Headwind MDM, the shared secret of the agents, the admin password of the MQTT broker of Headwind MDM `HMDM_MQTT_ADMIN_PASSWORD`; with `STF_TOKEN` of `variables.env` also the API of STF for the names, nodes, locations and users of the devices in the admin UI, written again at every start), and the locations of `stf-proxy` (`configuration/stf-proxy/mdm`), then starts the profile `mdm`. A `configuration/stf-proxy/nginx.conf` of a setup before the MDM gets the includes of its locations (one changed by hand: a warning, add them or run `./zebrunner.sh setup`). Open `MDM_MQTT_PORT` for `MDM_SITE_ADDRESSES`, see [Firewall](#firewall).
4. Open the admin UI: `ssh -L 9101:127.0.0.1:9101 <server>`, then `http://127.0.0.1:9101` (`MDM_ADMIN_PORT`); the browser asks for a password: `MDM_ADMIN_TOKEN` of `mdm.env` (any user). `MDM_ADMIN_PUBLIC=true`: also `/mcloud/mdm/` for the admins of STF, `stf-proxy` sends the admin token itself. Every request of the admin listener needs the token, NanoHUB sends it with its webhook (`NANOHUB_WEBHOOK_URL` of `mdm.env`). Upload the APNs push certificate of iOS there.
5. The nodes enroll their devices with `./zebrunner.sh mdm enroll <device>` of [mcloud-agent](https://github.com/zebrunner/mcloud-agent): they reach the MDM with their node token, `stf-proxy` checks it (`GET /api/v1/nodes/self` of `stf-api`) and calls `mcloud-mdm` with `MDM_ENROLL_TOKEN` of `mdm.env` and the label of the node in `X-MCloud-Node`; the nodes need no setting of their own.
6. `./zebrunner.sh doctor`: the group MDM checks the binding of the nodes (`MDM_ENFORCE_NODE_BINDING=true` by default, see [Node binding of the MDM](#node-binding-of-the-mdm)) and the secrets of the Android agents.

`stf-proxy` publishes for `MDM_SITE_ADDRESSES` only (`403` for any other address; the paths of the nodes also for a node on the server with `MDM_SERVER_NODE=true`, see [Devices on the MCloud server](#devices-on-the-mcloud-server)), the address of the client as in [A proxy in front of stf-proxy](#a-proxy-in-front-of-stf-proxy); the MDM services get the scheme and the address of the client from `stf-proxy` (`X-Forwarded-Proto`, `X-Forwarded-For`, `X-Real-IP`), never the ones of a client:

| Path | Service | Clients |
| --- | --- | --- |
| `/mdm`, `/checkin` | `mcloud-mdm-nanohub` | the iOS devices (the MDM protocol, signed with their device identities) |
| `/scep` | `mcloud-mdm` | the iOS devices (SCEP with one-time challenges) |
| `/android/agent.apk` | `mcloud-mdm` | the nodes (the agent they install) |
| `/mdm/enroll`, `/mdm/status`, `/mdm/release`, `/android/enroll`, `/android/status`, `/android/release` | `mcloud-mdm` | the nodes, with their node token (`401` without it); with `MDM_ENFORCE_NODE_BINDING=true` for their own devices only (`403` otherwise) |
| `/hmdm/...` | `mcloud-mdm` (the gateway) -> `mcloud-mdm-hmdm` | the Android agents: their paths only, the web panel and the API of Headwind MDM are not published (`404`) |
| `MDM_MQTT_PORT` (TLS, the certificate of `stf-proxy`) | `mcloud-mdm-mqtt` -> `mcloud-mdm` (the MQTT proxy, `1883`) -> `mcloud-mdm-hmdm` | the Android agents (the push of the commands) |

Headwind MDM (`headwindmdm/hmdm`) fetches its web application (`HMDM_URL` of `docker-compose.yml`) and the APKs of its applications (`CLIENT_VERSION`) from `https://h-mdm.com/files` at its start, without a checksum: its entrypoint (`configuration/mdm/hmdm-entrypoint.sh`, of mcloud-mdm) fetches them first and keeps them only with their SHA-256 of `configuration/mdm/hmdm.sha256`; another content or a missing sum stops `mcloud-mdm-hmdm` with the reason in its log (fails closed), a cached file of another content is fetched again. The update of its web panel ("Check for updates") is not applied: a new version of Headwind MDM is a new `HMDM_URL` with its sum (`sha256sum` of the file).

`mdm.env` is readable for its owner only and kept from setup to setup (`backup` copies it, with the volumes of the MDM that have its state: `mcloud-mdm-data`, `mcloud-mdm-mysql`, `mcloud-mdm-postgres`, `mcloud-mdm-hmdm-config`; `mcloud-mdm-ca` and `mcloud-mdm-hmdm-work` are made again). `start` never makes a secret of a database that exists again: a `mdm.env` without `MYSQL_PASSWORD` while the volume `mcloud-mdm-mysql` exists, or without `HMDM_PASSWORD`, `HMDM_SHARED_SECRET` or `SQL_PASS` while `mcloud-mdm-postgres` exists (another clone of the folder, a deleted file), stops the start with the way to restore it, as new secrets would lock the MDM out of its databases and the Android agents out of the MDM; no container gets it: `start` writes the env file of every MDM service (`configuration/mdm/env/<service>.env`, `600`) with the secrets of that service only (MySQL and PostgreSQL their passwords, NanoHUB its API key, its database and its webhook, Headwind MDM its database, the shared secret and the admin password of its MQTT broker, `mcloud-mdm` its tokens, the shared secret, `MDM_ANDROID_DEVICE_KEY` and `STF_TOKEN`); keep a copy in the store of the secrets: without `MDM_ANDROID_DEVICE_KEY`, `HMDM_SHARED_SECRET` and the server only a factory reset removes the device owner of the Android agents. The databases of the MDM are the volumes `mcloud-mdm-*`: `mcloud-mdm-data` has the SCEP CA, without it every iOS device enrolls again. NanoHUB, published on `/mdm` and `/checkin`, gets the certificate of the SCEP CA only: the one-shot service `mcloud-mdm-ca` copies `scep/ca.pem` of `mcloud-mdm-data` into the volume `mcloud-mdm-ca` at every start, the key of the CA and `state.json` (the unlock tokens of the devices) stay with `mcloud-mdm`. The MQTT broker of Headwind MDM (behind the MQTT proxy of `mcloud-mdm`, never published) authenticates the agents with a password derived from the shared secret (they only read their pushes) and Headwind MDM itself, the only publisher, with `HMDM_MQTT_ADMIN_PASSWORD` (`configuration/mdm/hmdm-entrypoint.sh` writes it at every start, Headwind MDM does not start without it): the default admin password built into Headwind MDM does not work; a new one is harmless, no agent knows it. `MDM_ENABLED=false` and `./zebrunner.sh restart` remove the services of the MDM, their volumes stay; `shutdown` removes them.

#### Safe defaults of the MDM

A new MCloud has the safe settings of the MDM: `MDM_ENFORCE_NODE_BINDING=true`, `MDM_ANDROID_SHARED_SECRET_ALLOWED=false` and `MDM_ANDROID_LEGACY_SETUP=false`. Their earlier defaults were `false`, `true` and `true` (`MDM_ANDROID_LEGACY_SETUP` was not in `.env`, `mcloud-mdm` had it on): an MDM that ran with them (a volume of the MDM exists) keeps them, so its nodes and agents keep working, `setup` and `start` write them into a `.env` that has not the setting, and `./zebrunner.sh doctor` warns while they are on. Then turn them to the safe values in this order: [Node binding of the MDM](#node-binding-of-the-mdm), [Secrets of the Android agents](#secrets-of-the-android-agents), and `MDM_ANDROID_LEGACY_SETUP=false` once every node has the staged setup (mcloud-agent) and no Android 8 device is enrolled; each one is `.env` and `./zebrunner.sh restart`.

#### The MDM in a new MCloud

A new MCloud (another folder or server, a new database of STF) keeps the devices enrolled in the MDM of an earlier one with its `mdm.env` and the archives of its volumes `backup/mdm-<volume>.tar.gz` of `./zebrunner.sh backup`; `restore` takes a whole backup only, the database of STF too. In the folder of the new MCloud, before its first `start` with the MDM:

1. `./zebrunner.sh setup` without the start; `MDM_ENABLED=true` and the settings of the MDM of the earlier `.env` (`MDM_SITE_ADDRESSES`, `MDM_ENFORCE_NODE_BINDING`, `MDM_ANDROID_SHARED_SECRET_ALLOWED`, `MDM_ANDROID_LEGACY_SETUP`: a new folder gets the safe defaults); the certificate of `stf-proxy` with the same key (`configuration/stf-proxy/ssl`: the Android agents pin the key, see [ACME](#acme)) and the agent into `configuration/mdm/android/mcloud-mdm-agent.apk`.
2. `mdm.env` of the backup into the folder (`600`), the archives into `backup/`.
3. The volumes of the archives in the project of the folder (its name, or `COMPOSE_PROJECT_NAME` of `.env`), as `restore` makes them:

   ```bash
   project=mcloud
   for volume in mcloud-mdm-data mcloud-mdm-mysql mcloud-mdm-postgres mcloud-mdm-hmdm-config; do
     docker volume create --label "com.docker.compose.project=${project}" --label "com.docker.compose.volume=${volume}" "${project}_${volume}"
     docker run --rm -v "${project}_${volume}:/data" -v "$PWD/backup:/var/backup:ro" alpine:3.24.4 tar -xzf "/var/backup/mdm-${volume}.tar.gz" -C /data
   done
   ```

4. `./zebrunner.sh start` and `./zebrunner.sh doctor`: the group MDM counts the Android agents, they connect again within a minute. Invite the nodes again: with `MDM_ENFORCE_NODE_BINDING=true` a node acts on the MDM of a device once the device is in the STF of the new MCloud; an iOS device checks in after its next push.

#### Node binding of the MDM

Every node reaches the MDM with the same enrollment token behind `stf-proxy`: with `MDM_ENFORCE_NODE_BINDING=false` (the earlier default) a node can ask the MDM about any device of the farm, release it (the `RemoveProfile` of iOS, the release of Android), enroll and rename it, and gets the setup and the release of the Android agents with the secrets of their devices (and the shared secret of the farm, `HMDM_SHARED_SECRET`, for the agents still on it). `mcloud-mdm` knows the node of a device from STF only, so without the binding it cannot limit these calls: `./zebrunner.sh doctor` warns while it is off. `MDM_ENFORCE_NODE_BINDING=true`, the default, limits every node to the devices STF binds to it (the `node` of the device, the node it registered from):

- `stf-api` answers the label of the node of the token in `X-MCloud-Node` (`GET /api/v1/nodes/self`), `stf-proxy` passes it to `mcloud-mdm` (the header of the client is overwritten, an empty one is not sent);
- `mcloud-mdm` reads the node of the udid or the serial of the call from STF (`STF_TOKEN`, written into the env of `mcloud-mdm` by `start`) and refuses another node, a device STF does not know (deploy a new device first: it registers with its containers) and a call without the header with `403`, logged with the node and the device (`docker logs mcloud-mdm`); it answers `503` when STF does not answer; the SCEP challenge of an iOS profile signs the identity of its udid only;
- fail closed: an STF without `X-MCloud-Node` makes `mcloud-mdm` refuse every MDM call of the nodes (logged: update stf and mcloud); a `mcloud-mdm` before the setting ignores it (`./zebrunner.sh doctor` warns).

A new MCloud has it on (`STF_TOKEN` of `variables.env`, made by `start`, goes to `mcloud-mdm` as `MDM_STF_TOKEN`). An MDM that ran with the earlier default keeps `MDM_ENFORCE_NODE_BINDING=false`; its rollout, in this order (each step alone changes nothing for the nodes):

1. Update STF (`TAG_STF` with `X-MCloud-Node`) and `mcloud-mdm` (`TAG_MDM` with `MDM_ENFORCE_NODE_BINDING`), i.e. this MCloud release: `./zebrunner.sh start` writes the header into the locations of `stf-proxy` and keeps `MDM_ENFORCE_NODE_BINDING=false` of `.env` (adds it to the `.env` of an MDM that ran before the setting).
2. Update mcloud-agent on the nodes: it names the serial in `GET /android/release` (an older one is refused with the setting on).
3. Check that every device to manage is in STF and bound to its node: `./zebrunner.sh nodes check <label>` (`bound`).
4. Set `MDM_ENFORCE_NODE_BINDING=true` of `.env`, `./zebrunner.sh restart`, then `./zebrunner.sh doctor` (the group MDM) and a `./zebrunner.sh mdm status` of mcloud-agent on a node.

Back: `MDM_ENFORCE_NODE_BINDING=false` and `./zebrunner.sh restart`. With [the secrets of the Android agents](#secrets-of-the-android-agents) and `MDM_ANDROID_SHARED_SECRET_ALLOWED=false` a node gets the secrets of its own devices only.

#### Secrets of the Android agents

Every Android agent `6.40.2-mcloud`+ gets a secret of its own device instead of the shared secret of Headwind MDM (`HMDM_SHARED_SECRET`): whoever reads it from a device can act as that device only, not as every agent of the farm, and cannot release the other devices (mcloud-mdm README, Per-device secrets). `start` generates `MDM_ANDROID_DEVICE_KEY` into `mdm.env` (kept from setup to setup; `mcloud-mdm` derives the secret of every device from it) and routes the agents through `mcloud-mdm`: `/hmdm/...` to its gateway (it checks the signature of the device of each request and signs for Headwind MDM with the shared secret), `MDM_MQTT_PORT` to its MQTT proxy (it authenticates each agent, limits it to its own topic and signs every push for it). Agents with the shared secret keep working through them while `MDM_ANDROID_SHARED_SECRET_ALLOWED=true` (an MDM that ran before; `false` by default), but not for a device that used its own secret once, and a node gets the shared secret for no device whose agent has its own one. The agent `6.40.5-mcloud`+ also refuses a setup with the shared secret that changes its server or its TLS pin: only the secret of its device does. `TAG_MDM` must have the gateway: `./zebrunner.sh doctor` fails for an older one (the agents reach no server then).

The secret of an agent goes to its device on the stdin of `content write` (the staged setup of mcloud-agent), never in a command line, which the remote debug of the users of the device could read while it runs. Android 8 (no `content write`) and the agents without the staged setup need `MDM_ANDROID_LEGACY_SETUP=true` (an opt-in, `doctor` warns): set it for the time of their enrollment only.

The migration of a running farm:

1. Update MCloud (`./zebrunner.sh start` adds `MDM_ANDROID_DEVICE_KEY` to `mdm.env`, an MDM that ran keeps `MDM_ANDROID_SHARED_SECRET_ALLOWED=true` of `.env`) and mcloud-agent on the nodes; publish the agent `6.40.5-mcloud` of mcloud-mdm (the same signing key) as `configuration/mdm/android/mcloud-mdm-agent.apk`.
2. `./zebrunner.sh mdm enroll <devices>` of mcloud-agent on every node: it installs the new agent over the old one (the device owner and the data stay) and sets it up with the secret of its device. An agent on the shared secret whose TLS pin changed since its last setup refuses it (the shared secret keeps the server and the pin): `./zebrunner.sh mdm release <device>`, then `./zebrunner.sh mdm enroll <device>` again.
3. `./zebrunner.sh doctor` (the group MDM) lists the agents still on the shared secret (or not seen); when none is left: `MDM_ANDROID_SHARED_SECRET_ALLOWED=false` of `.env` and `./zebrunner.sh restart`. Optionally a new `HMDM_SHARED_SECRET` in `mdm.env` then (no device has it any more), `./zebrunner.sh restart`.

A rotation of `MDM_ANDROID_DEVICE_KEY`: put the old key as `MDM_ANDROID_DEVICE_KEY_PREVIOUS` into `mdm.env` (kept by `start`, it goes to `mcloud-mdm`), a new `MDM_ANDROID_DEVICE_KEY`, `./zebrunner.sh restart`, `./zebrunner.sh mdm enroll` of every device (the doctor shows `device-previous` until then), then remove `MDM_ANDROID_DEVICE_KEY_PREVIOUS`.

### Firewall

The ports of the host and who needs them; close the others:

| Port | Service | Clients |
| --- | --- | --- |
| `STF_PORT` | `stf-proxy` | the users, the tests, the nodes (the enrollment, the storage, the diagnostics, the registration of Appium over TLS without the WireGuard tunnel) |
| `NODES_WG_PORT` (`51820`, UDP) | `wireguard` (optional) | the nodes: the [WireGuard tunnel of the nodes](#wireguard-tunnel-of-the-nodes); with it `4446`, `7250` and `7270` are on the WireGuard address of the server only, no rule for them |
| `7250`, `7270` (`AGENTS_ADDRESS`) | ZeroMQ of STF (`stf-triproxy-dev`: the devices subscribe to `7250` and push to `7270`; the dealers `7160`, `7260` are not published, STF refuses the keys of the nodes there) | the nodes |
| `4446` (`AGENTS_ADDRESS`) | `stf-proxy` -> `mcloud-grid` | the nodes of the WireGuard tunnel and of an earlier release: the registration of Appium only (`/grid/register`, `GET /grid/api/proxy`), the other paths answer `403`; plain HTTP, the other nodes register over TLS on `STF_PORT` ([Grid of the nodes](#grid-of-the-nodes)); the tests use `/mcloud/wd/hub` of `STF_PORT` |
| `MDM_MQTT_PORT` (`31443`) | `mcloud-mdm-mqtt` (optional) | the Android agents of `MDM_SITE_ADDRESSES`: MQTT over TLS of the MDM, see [MDM](#mdm) |
| `ADB_RELAY_PORTS` (`ADB_RELAY_ADDRESSES`) | `adb-relay` (optional) | the users: `adb connect` of the remote debug of the devices of the nodes in a private network, see [Remote debug through the adb relay](#remote-debug-through-the-adb-relay) |

`AGENTS_ADDRESS` publishes the ports of the nodes on one address of the host, the one the nodes reach (the join string gives it to them, the host of `STF_URL` for `0.0.0.0`); with the WireGuard tunnel they are published on `127.0.0.1` (`NODES_ADDRESS`) and the relay of `wireguard` listens on the WireGuard address for them. A node publishes the ports of its devices (the screens, Appium, the remote debug) for the server: `stf-proxy` serves the screens to the users, the grid connects to Appium, see [mcloud-agent](https://github.com/zebrunner/mcloud-agent).

### Access to the grid

The grid (`/mcloud`) is for the users of STF only. A test gives the access token of its user in STF (Settings, Keys of STF) in the URL of the hub, the clients of Selenium, Appium and WebdriverIO send it as `Authorization: Basic`; any other client sends `Authorization: Bearer <token>`:

```text
https://<user>:<token>@<host>:<port>/mcloud/wd/hub
```

`<user>` is any name, STF knows the user by the token; the clients take no `@` there (an email needs `%40`).

`stf-proxy` asks `stf-api` about every request of the grid (`auth_request` of `/api/v1/zebrunner/hub-auth`, see [ZEBRUNNER.md of STF](https://github.com/zebrunner/stf/blob/develop/ZEBRUNNER.md#grid-authentication)) and lets it in with the user STF answered:

| Path | Who | Without |
| --- | --- | --- |
| `/mcloud/wd/hub/status` | a user signed in to STF or with an access token (a monitoring: `Basic <user>:<token>`): the status of the hub, with the versions of the system and Java of the grid | `401` |
| `/mcloud/wd/hub`, `/mcloud/playwright/<session id>`, `POST /mcloud/grid/admin/TerminateSessionServlet` | a user with an access token | `401`, an error of WebDriver |
| `/mcloud/grid/console` | a user signed in to STF (or an access token) | the sign-in of STF |
| `/mcloud/grid/admin/DevicesServlet`, `/mcloud/grid/admin/AllSessionsServlet` (also at `/mcloud/wd/hub/sessions`, the path of MCloud 3.0) | a user signed in to STF or with an access token | `401` |
| `/mcloud/grid/admin/MetricsServlet` | an admin of STF (Prometheus: an access token of an admin as `Bearer`) | `401`, `403` for a user |
| the other paths of `/mcloud` (the API of the hub, the registration of the nodes) | nobody | `404` |

- The hub takes the access token only, never the session cookie of STF: a page of another site would start sessions with it; a `401` asks for a `Bearer` token, so a browser asks no password and keeps none for the pages of other sites.
- The grid gets the user (`X-MCloud-User`, `X-MCloud-Admin`, `X-MCloud-Token`) with `GRID_AUTH_SECRET` of `variables.env` (`X-MCloud-Auth`, `configuration/stf-proxy/grid-auth.conf` of `stf-proxy`), and trusts these headers only with it; never the `Authorization` or the `Cookie` of the client, nor gives them to a node. See [Authentication of the users of mcloud-grid](https://github.com/zebrunner/mcloud-grid#authentication-of-the-users).
- A session belongs to its user: the commands of the session of another user are answered `404` (an unknown session), an admin of STF uses any session; the console and `DevicesServlet` show whose a session is, its details to its user only. The device of a session is reserved in STF with the token of its user, so the groups of STF apply; a device the user reserved in STF before stays reserved after the session. A capability `zebrunner:STF_TOKEN` is not needed any more (another token than the one of the URL is refused).
- STF keeps the user of a token for 5 s: a removed access token or a changed privilege takes effect within that time.
- The grid keeps the reservation of the device of a session in STF while the session runs (`STF_TIMEOUT` counts the time without a message for the device, a test sends none), and ends a session whose device is released in STF meanwhile, see [mcloud-grid](https://github.com/zebrunner/mcloud-grid#stf-and-device-health).
- The port of the nodes (`4446`) serves the registration of the nodes only. A `configuration/stf-proxy/nginx.conf` of an earlier MCloud does not send the users to the grid: `./zebrunner.sh start` refuses it and starts nothing until `./zebrunner.sh setup` writes the new one; the htpasswd file of the basic authentication of an earlier MCloud (`configuration/stf-proxy/htpasswd/mcloud.htpasswd`) is not used any more, `start` warns about it.

### Metrics

The Prometheus metrics of the farm are an option, off by default: set `METRICS_ENABLED=true` in `variables.env` and run `./zebrunner.sh restart` (`./zebrunner.sh setup` keeps the values). `start` makes the metrics token (`METRICS_TOKEN` of `variables.env`, 48 characters; set another one of at least 32 letters, digits and `._~+/=-`, then `restart`), and `stf-proxy` serves the metrics to that token as `Bearer`:

| Path | What |
| --- | --- |
| `/mcloud/metrics/grid` | the metrics of the grid: the devices and their status, the queue, the sessions of every device by outcome (completed, aborted, not started), the waits in the queue and the durations of the sessions, the JVM of the hub, see [mcloud-grid](https://github.com/zebrunner/mcloud-grid#metrics) |
| `/mcloud/metrics/stf` | the metrics of STF: the devices, the users and the groups, the state and the battery of every device, the process of `stf-api`, see [ZEBRUNNER.md of STF](https://github.com/zebrunner/stf/blob/develop/ZEBRUNNER.md#metrics) |

```yaml
scrape_configs:
  - job_name: mcloud-grid
    scheme: https
    metrics_path: /mcloud/metrics/grid
    authorization:
      credentials_file: /etc/prometheus/mcloud-metrics-token
    static_configs:
      - targets: ["mcloud.example.com"]
  - job_name: mcloud-stf
    scheme: https
    metrics_path: /mcloud/metrics/stf
    scrape_interval: 30s
    authorization:
      credentials_file: /etc/prometheus/mcloud-metrics-token
    static_configs:
      - targets: ["mcloud.example.com"]
```

- The metrics token opens these two paths only, never STF or the grid: `stf-proxy` gives the grid the admin `metrics` with `GRID_AUTH_SECRET` and STF the access token of the admin (`STF_TOKEN`), the client gets neither; no header of the client reaches them. `/mcloud/grid/admin/MetricsServlet` with an access token of an admin of STF works as before.
- Without the option the paths answer `404`, the grid does not map its metrics (`METRICS_ENABLED` of `grid.env`) and records nothing, and `stf-api` starts no metrics of its process: nothing runs for the metrics. With it the metrics are computed when they are asked: the grid counts the events of the sessions in memory, STF reads its devices, users and groups at every scrape (a scrape every 30 s is enough for it).
- `configuration/stf-proxy/metrics.conf` (written by `setup` and `start`) has the metrics token and `STF_TOKEN`: it is readable for its owner only. A `METRICS_TOKEN` of other characters stops `start`: `stf-proxy` would read it as a part of its configuration.
- The nodes have metrics of their own: `METRICS_ENABLED` of [mcloud-agent](https://github.com/zebrunner/mcloud-agent#metrics).

### Files and secrets

`variables.env`, `backup/settings.env`, the key of the certificate (`configuration/stf-proxy/ssl/ssl.key`), the access token of the auto mode of `adb-relay` (`configuration/adb-relay/stf-token`), the private key and the access token of the WireGuard tunnel (`configuration/wireguard/private-key`, `configuration/wireguard/stf-token`), the variables of the grid (`grid.env`, `STF_TOKEN`, `GRID_AUTH_SECRET` and the settings of the grid), the secret of the grid for `stf-proxy` (`configuration/stf-proxy/grid-auth.conf`), the metrics token and `STF_TOKEN` for `stf-proxy` (`configuration/stf-proxy/metrics.conf`, see [Metrics](#metrics)), the archive of the database (`backup/rethinkdb.tar.gz`), the [encrypted archives](#encrypted-backup) (`backup/encrypted`, the folder `700`), the credentials of the DNS provider of [ACME](#acme) (`acme.env`), the secrets of the MDM (`mdm.env`, the env files of its services `configuration/mdm/env/*.env`, `configuration/stf-proxy/mdm/server-mdm.conf` with its enrollment token and, with `MDM_ADMIN_PUBLIC=true`, its admin token) and their backups hold the secrets of the deployment: `setup`, `start`, `backup` and `restore` keep them readable for their owner only (`600`). Run `zebrunner.sh` as the user of the deployment; a `sudo ./zebrunner.sh` gives the files it writes back to the owner of the folder.

## Nodes

A node is a host of [mcloud-agent](https://github.com/zebrunner/mcloud-agent) with its devices. The admin invites a node by its label and its address, the node joins with the invite and gets an identity of its own: its CURVE key for ZeroMQ and its token for the grid and the storage, kept by STF in its registry of the nodes. The devices of a node are bound to it, the screens and the remote debug of them go to its registered address only, and a node is revoked alone.

The recommendations for the hardware of a node (CPU, memory, storage, USB, hubs, remote management): [Hardware of MCloud](docs/hardware.md#nodes).

### Enrollment

The server needs https with the certificate of the host ([https](#https)), the services running, `STF_TOKEN` of `variables.env` of an admin of STF and `AGENTS_ADDRESS` of `.env` the nodes reach ([Run](#run)), or the [WireGuard tunnel of the nodes](#wireguard-tunnel-of-the-nodes): then the address of `node-invite` is optional, the next free address of `NODES_WG_NETWORK`.

1. On the server: `./zebrunner.sh node-invite <label> <address> [<minutes>]`, e.g. `./zebrunner.sh node-invite lab-1 192.168.77.2`:
   - the label is the name of the node, unique, 1-40 lower case letters, digits and `-`; `enroll`, `invites`, `relay` and `verify` are reserved by STF;
   - the address is the one the server connects to (the screens, Appium), the `STF_PROVIDER_HOST` of the node: an IPv4 address or a host name without the protocol and the port, not a loopback (`127.x`, `localhost`), `0.0.0.0`, link-local or multicast one, unique among the nodes; a host name is taken as it is, not resolved, so a name of a service of MCloud (e.g. `stf-api`) is accepted too and `stf-proxy` and the grid would connect to that service in the docker network: give the address or the DNS name of the node only; a node on the server itself has the LAN address of the server, see [Devices on the MCloud server](#devices-on-the-mcloud-server);
   - the invite is valid 60 minutes, `<minutes>` sets 1-1440, and enrolls once.
2. It prints the join string once, a secret: copy it to the node over a trusted channel. The join string is alone on stdout (its own line), the lines around it go to stderr.
3. On the node: `./zebrunner.sh join` of mcloud-agent reads the join string from stdin or a hidden prompt (never from its arguments), checks the certificate of `stf-proxy` by the pin, enrolls the key of the node with the invite and writes the token and the settings of MCloud into the settings of mcloud-agent; then `./zebrunner.sh ansible` and `zebrunner-farm restart` deploy them.
4. `./zebrunner.sh nodes` shows the node `active`, with the time the grid last saw it; `./zebrunner.sh nodes check <label>` checks it and its devices ([Diagnostics](#diagnostics)).

A new invite of an enrolled label enrolls the node again: its new key and token replace the old ones at once, the regular way to rotate them (the devices bind to it again on their next registration, after `zebrunner-farm restart`). A new invite of a label also cancels the earlier invites of that label that are not used yet.

### The join string

```text
mcloud-join://<host>:<port>?label=<label>&grid=<grid host>:<grid port>&pin=<pin>&token=<invite>
```

| Part | Value |
| --- | --- |
| `<host>` | `NODES_HOST`: `AGENTS_ADDRESS` of `.env`, the host of `STF_URL` when it is `0.0.0.0` (every address) or with the [WireGuard tunnel](#wireguard-tunnel-of-the-nodes) |
| `<port>` | `STF_PORT`, the port of `stf-proxy`: the enrollment, the storage, the API |
| `label` | the label of the node |
| `grid` | `<host>:4446`, the published port of the grid (`docker-compose.yml`); with the WireGuard tunnel the WireGuard address of the server, `<NODES_WG_SERVER_ADDRESS>:4446` |
| `pin` | base64 of the SHA-256 of the public key (DER SubjectPublicKeyInfo) of `configuration/stf-proxy/ssl/ssl.crt`, as `curl --pinnedpubkey 'sha256//<pin>'` takes it, with `+`, `/` and `=` percent-encoded (`%2B`, `%2F`, `%3D`); `node-invite` also prints it as it is |
| `token` | the invite, `mci1.<secret>` |

The parameters are in this order and URL-safe. The node takes the ports of ZeroMQ from the answer of the enrollment (`stf-api` gives `tcp://<NODES_HOST>:<port>`, the WireGuard address of the server with the tunnel) and, without the tunnel, their host from the join string: the triproxies publish `7250` and `7270` on `AGENTS_ADDRESS`, the same host, see [Firewall](#firewall) (the dealers `7160` and `7260` of the answer are not published: the nodes do not use them). The answer also has the public URL of MCloud for the node, `STF_URL` of `variables.env`. A new certificate of `stf-proxy` changes the pin of the next invites.

### Commands of the nodes

| Command | What it does |
| --- | --- |
| `./zebrunner.sh node-invite <label> <address> [<minutes>]` | an invite of a node, the join string is printed once; with the [WireGuard tunnel](#wireguard-tunnel-of-the-nodes) `node-invite <label> [<address>] [<minutes>]` |
| `./zebrunner.sh nodes`, `nodes list` | the nodes of the registry: the label, the address, `active` or `revoked`, the time the grid last saw it, the time of its enrollment, the first characters of its key; with the WireGuard tunnel also whether it enrolled with a WireGuard key (`WIREGUARD`) |
| `./zebrunner.sh nodes check <label>` | the diagnostics of a node, see [Diagnostics](#diagnostics) |
| `./zebrunner.sh nodes revoke <label>` | revokes a node: STF refuses its token and its key, the triproxies end its open ZeroMQ sessions within 5 seconds (the other nodes reconnect at once) |
| `./zebrunner.sh nodes delete <label>` | removes a revoked node from the registry: its label and its address are free again |

They call the STF API through `stf-proxy` on `127.0.0.1:STF_PORT` of the server (with the scheme of `STF_URL`, the certificate is not checked on the loopback address) with `STF_TOKEN` of `variables.env`, which goes to curl on its stdin and is never printed. The API answers an error without details, `docker logs stf-api` has them.

### Diagnostics

`./zebrunner.sh nodes check <label>` on the server shows:

- the record of the node: `active` or `revoked`, its address, the time of its enrollment and the time the grid last saw it (`-`: no Appium of the node registered with its token yet);
- the devices STF binds to the node, with the platform, present or not, the screen port and the remote debug port;
- for every present device, whether `stf-proxy` connects to `<address of the node>:<screen port>` (from inside the container, the path of the screens): `reachable` or `NOT REACHABLE`;
- a status per check (`ok` or `FAIL` with its fix, `warn`) and the summary of them, e.g. `2 ok, 0 warn, 1 fail`.

It exits with `1` and a hint when something is wrong: an unknown or revoked node, a node the grid has not seen, no device bound to the node (the devices register with the token of the node from its address, `docker logs stf-processor001` names the refused registrations), `stf-proxy` not running, a screen the server does not reach (the address of the invite is not the one the server reaches the node at, the firewall of the node, a public address inside the LAN, NAT hairpin). `./zebrunner.sh doctor` of mcloud-agent checks the same from the node with its token (`GET /api/v1/nodes/self`, limited by `stf-proxy` to 30 a minute per address): the enrollment, the address, the devices STF knows and the deployed devices that are missing in STF.

### Devices skipped by automation

STF tells why the grid does not take a free device:

- `Low Battery` (orange): the device is charged below `STF_PROCESSOR_LOW_BATTERY_THRESHOLD` (`15` %) and is not low again once charged to `STF_PROCESSOR_LOW_BATTERY_RELEASE` (`25` %); the grid skips it, a user may still use it (its button tells the level). Set them in `variables.env` (added there, `setup` keeps them), then `./zebrunner.sh restart`; `0` turns the check off. A device that stays low does not charge: its cable, the port of its hub (`zebrunner-farm doctor usb-map` of [mcloud-agent](https://github.com/zebrunner/mcloud-agent)) or its battery.
- `Unhealthy` (red) after a reservation it did not answer (STF answered `504`): STF marks it and sets it online again as soon as its unit answers, e.g. when an earlier reservation of the device ends; the grid skips it meanwhile. A device that stays so has a unit that hangs: `zebrunner-farm restart <device>` on its node. `Unhealthy` from appium of the node (no space left, an unfinished setup) or from an admin stays until the device is restarted or an admin changes it (`PUT /api/v1/devices/<serial>` with `{"status": "available"}` and the token of an admin).

See [ZEBRUNNER.md of STF](https://github.com/zebrunner/stf/blob/develop/ZEBRUNNER.md#rest-api) for the API of the statuses.

### Revocation

Revoke a node that is lost or given away, whose host or settings may be read by others, or that is not needed any more: `./zebrunner.sh nodes revoke <label>`. STF refuses its token and its devices lose their binding at once (no screen); the triproxies refuse its key and end its open ZeroMQ sessions within 5 seconds (they read the keys every 5 seconds and bind the ports of the nodes again when a key they let in is refused, [ZeroMQ of STF](https://github.com/zebrunner/stf/blob/develop/ZEBRUNNER.md#zeromq); the other nodes reconnect at once), also for a revocation in the UI or the API and for the old key of a node enrolled again; the storage refuses its token within 30 seconds (it trusts a checked token 30 seconds); `adb-relay` drops its devices on its next sync (`ADB_RELAY_SYNC_SECONDS`, or `./zebrunner.sh restart` at once); the grid drops its Appium nodes on the next check of their token (every 60 seconds); the [WireGuard tunnel](#wireguard-tunnel-of-the-nodes) cuts it within `NODES_WG_SYNC_SECONDS`. A new invite of the label enrolls it again with a new key and token; `nodes delete` removes it.

### Devices on the MCloud server

The server of MCloud may be a node too: mcloud-agent on the same machine, its device containers in the docker network `infra` of MCloud.

1. Set `AGENTS_ADDRESS` of `.env` to the LAN address of the machine (not `127.0.0.1`, not `0.0.0.0`) and run `./zebrunner.sh restart`: the ports of the nodes are published on it and the join string has it; the device containers reach `stf-proxy`, the grid and the triproxies there. With `0.0.0.0` the node gets the public name of `STF_URL`, which the machine often does not reach from inside (NAT hairpin): `start` warns about it.
2. Invite the node with the same LAN address: `./zebrunner.sh node-invite <label> <LAN address>`; a loopback address, `localhost` or `0.0.0.0` is refused, the server connects to the screens and Appium of the node at that address.
3. The ports of the devices in mcloud-agent (`appium_port`, `adb_port`, `min_port`-`max_port`, `connect_port`) must not be the ports of MCloud: `STF_PORT`, `4446`, `7250`, `7270` and the ports of `ADB_RELAY_PORTS` (with `ADB_RELAY=true` on every address); `./zebrunner.sh doctor` of mcloud-agent checks the collisions.
   With the [WireGuard tunnel](#wireguard-tunnel-of-the-nodes) the node publishes the ports of its devices on its address in the tunnel only, and the users reach its remote debug through `adb-relay` like the one of the other nodes: set `ADB_RELAY_ADDRESSES` to the addresses the users reach (e.g. the LAN address a NAT forwards `ADB_RELAY_PORTS` to), so the relay listens on the `connect_port` of these devices there while the node keeps it on its address in the tunnel, and `REMOTE_CONNECT_HOST` of the node as for the other nodes. The connections of the relay to a device of this machine come from the gateway of the docker network of the device (docker translates the address of a connection of the machine to its own published port), which mcloud-agent adds to `STF_CONNECT_PROXY_FROM` of the node by itself (see [mcloud-agent](https://github.com/zebrunner/mcloud-agent#remote-debug)).
4. With the [MDM](#mdm): set `MDM_SERVER_NODE=true` of `.env` and run `./zebrunner.sh start`. The node calls `stf-proxy` from the server itself, and docker gives such a connection to a published port the gateway of the docker network of `stf-proxy`, `infra` (e.g. `172.18.0.1`; `docker-proxy` or the NAT hairpin of docker), not an address of `MDM_SITE_ADDRESSES`: without the setting `./zebrunner.sh mdm status` of the node says `MCloud refuses this address` for every device. `setup` and `start` write the gateways of `infra` (`docker network inspect infra`) into `configuration/stf-proxy/mdm/http-mdm.conf` for the paths of the nodes only: `/mdm/enroll`, `/mdm/status`, `/mdm/release`, `/android/enroll`, `/android/status`, `/android/release` (the node token checked by `stf-api` and, with `MDM_ENFORCE_NODE_BINDING=true`, the devices of that node only) and `/android/agent.apk`; the paths of the devices (`/mdm`, `/checkin`, `/scep`, `/hmdm/...`) and MQTT stay for `MDM_SITE_ADDRESSES` only, the devices reach the MDM over the Wi-Fi of their site. Adding the gateway to `MDM_SITE_ADDRESSES` instead would open the paths of the devices too. The gateway is not the node alone: it is the address of every connection of this server and of its other containers to the published ports, and, on a server with IPv6, `docker-proxy` gives an IPv4-only network such as `infra` its IPv6 clients from the gateway as well, so with the setting they reach the paths of the nodes from any site (still with a node token): close `STF_PORT` to IPv6 in the firewall of the server, `./zebrunner.sh doctor` warns about it. Keep the setting off without a node on the server.
5. `./zebrunner.sh nodes check <label>` shows whether `stf-proxy` reaches the screens of the devices.

### Security

What the enrollment gives:

- every node has its own key and token (`mcn1.<label>.<secret>`, 256 random bits): a node is revoked alone, the others go on; STF keeps the SHA-256 of the tokens and the invites only;
- an invite has 256 random bits, is used once (also by two parallel enrollments), expires (60 minutes by default) and is bound to the label and the address the admin chose; the enrollment is limited in `stf-proxy` to 6 a minute per client address (a burst of 3, then `429`);
- the node trusts the server by the pin of the certificate of `stf-proxy`, a self-signed certificate is fine; the join string is never an argument of a command (the process list), the server prints it once;
- the address of a node is the one of the admin, never one the node reports: the grid takes a node token only for an Appium node at that address, a device is bound to the node only with a proof of the token of the node (an HMAC) and at that address, the screens and the remote debug relay go to the registered address only, so a node cannot point the server at another host;
- the screens are served to the user of the device only, and `stf-proxy` never passes the session cookie, the access token or the `X-Stf-*` headers of the user to the node;
- `STF_TOKEN` stays on the server: the commands give it to curl on its stdin, `adb-relay` and `wireguard` get it alone (in a file of their own, `600`);
- `stf-proxy` refuses the internal routes of the registry (`/api/v1/zebrunner/nodes`, the keys and the tokens for the triproxies and the storage on `stf-api:3000`) and the decision about the grid (`/api/v1/zebrunner/hub-auth`) with `403`;
- the grid is for the users of STF only, each with the own sessions, and a node never gets their tokens or cookies, see [Access to the grid](#access-to-the-grid).

The risks that stay:

- the join string is a secret until it is used or expires: whoever uses it first enrolls as that node (still bound to its address). Send it over a trusted channel, keep the validity short and revoke a node enrolled by surprise (`nodes` shows the key and the time it was last seen);
- whoever is root on a node, or in its docker group, has its key and token and acts as that node (its devices, the sessions of its devices, its uploads) until it is revoked, not as another node;
- without the [WireGuard tunnel of the nodes](#wireguard-tunnel-of-the-nodes) the server reaches the screens and Appium of a node over plain HTTP and WebSocket at its address; only ZeroMQ and the registration of the grid (TLS) are encrypted. Someone who takes the address of a node in its network (ARP or DNS spoofing) sees that traffic and the hub token of the node (it opens the Appium of that node, not STF): keep the nodes in a trusted network (mcloud-agent refuses a node without the tunnel when an address is not private), or turn the tunnel on;
- the limits of `stf-proxy` are per client address: behind another proxy all the clients share one, and many addresses only slow down; the 256 bits of an invite keep the guessing hopeless anyway;
- a revocation ends the open ZeroMQ sessions of the node within 5 seconds (the triproxy of the devices ends and docker starts it again: all the nodes reconnect once), the grid drops a revoked node within 60 seconds and the storage may accept its token for up to 60 seconds (its cache);
- `STF_TOKEN` of `variables.env` is a token of an admin of STF: `variables.env` is readable for its owner only, see [Files and secrets](#files-and-secrets).

## Services

All the services but `adb-relay` and `wireguard` (the network of the host) and the MDM are in the external docker network `infra`, which `./zebrunner.sh start` creates. The MDM services are in the networks `mcloud-mdm` (with `stf-proxy` and `stf-api`, the only services of MCloud they talk to) and `mcloud-mdm-db` (internal: MySQL and PostgreSQL, no other container and no internet), never in `infra`, where the containers of the devices of a node on the server are. The STF units read `variables.env` (also the variables added there by hand) with the secrets they use only, the others are empty in their environment (`docker-compose.yml`, checked by `tests/compose_env_test.sh`): `STF_TOKEN` (the access token of the admin, for the grid, `adb-relay`, `wireguard` and the MDM), `GRID_AUTH_SECRET` and `NODES_WG_PRIVATE_KEY` (the private key of the WireGuard tunnel) reach no STF unit, and:

| Secret of `variables.env` | STF units that get it |
| --- | --- |
| `SECRET` (the session cookies, the sign-in tokens) | `stf-app`, `stf-auth`, `stf-api`, `stf-websocket`, `stf-storage-temp`, `stf-migrate` (`stf token-add`) |
| `RETHINKDB_ENV_AUTHKEY` (the password of RethinkDB) | `stf-migrate`, `stf-app`, `stf-auth`, `stf-api`, `stf-websocket`, `stf-processor001`, `stf-reaper`, `stf-api-groups-engine` |
| `STF_STORAGE_TOKEN` (the token of the server units) | `stf-storage-temp`, `stf-api` (its internal routes), `stf-triproxy-app`, `stf-triproxy-dev` (the keys of the nodes) |
| `STF_ZMQ_CURVE_SERVER_SECRET_KEY` (the CURVE key of the server) | `stf-triproxy-app`, `stf-triproxy-dev` |
| `STF_ZMQ_CURVE_SECRET_KEY` (the CURVE key of the server units) | the units with ZeroMQ: `stf-api`, `stf-websocket`, `stf-processor001`, `stf-reaper`, `stf-api-groups-engine`, the triproxies |
| the passwords of the sign-ins (`LDAP_BIND_CREDENTIALS`, `OAUTH_CLIENT_SECRET`, `STF_AUTH_MOCK_BASIC_AUTH_PASSWORD`, `STF_AUTH_MOCK_ADMIN_BASIC_AUTH_PASSWORD`) | `stf-auth` |

The storage plugins (`stf-storage-plugin-apk`, `stf-storage-plugin-image`, which parse the uploaded files) get none.

| Service | Image | What it does |
| --- | --- | --- |
| `stf-proxy` | `nginx` | the entry point on `STF_PORT`: STF, the grid under `/mcloud`, the static files of the grid console, the screens of the devices |
| `mcloud-grid` | `public.ecr.aws/zebrunner/mcloud-grid` | the Selenium/Appium hub of the devices, not published: `/mcloud` of `stf-proxy` for the users, the port `4446` of `stf-proxy` (`AGENTS_ADDRESS`) for the registration of the nodes |
| `rethinkdb` | `rethinkdb` | the database of STF, the volume `stf-db-volume`, with the password `RETHINKDB_ENV_AUTHKEY` and without its web console, not published on the host |
| `stf-migrate` | `public.ecr.aws/zebrunner/stf` | creates and updates the tables of the database (the registry of the nodes too), the other STF units start after it |
| `stf-app`, `stf-auth`, `stf-api`, `stf-websocket` | `public.ecr.aws/zebrunner/stf` | the UI, the sign-in, the REST API (the registry of the nodes too) and the websocket of STF |
| `stf-processor001`, `stf-reaper`, `stf-api-groups-engine` | `public.ecr.aws/zebrunner/stf` | the device events (the binding of the devices to their nodes), the heartbeats and the groups of STF |
| `stf-triproxy-app`, `stf-triproxy-dev` | `public.ecr.aws/zebrunner/stf` | the message brokers of the STF units and of the devices, the ports `7250` and `7270` of the host (`AGENTS_ADDRESS`) |
| `stf-storage-temp`, `stf-storage-plugin-apk`, `stf-storage-plugin-image` | `public.ecr.aws/zebrunner/stf` | the storage of the apps and screenshots, the volume `stf-temp-volume`; for the STF units and the tokens of the nodes only |
| `mcloud-mdm`, `mcloud-mdm-ca`, `mcloud-mdm-nanohub`, `mcloud-mdm-mysql`, `mcloud-mdm-hmdm`, `mcloud-mdm-postgres`, `mcloud-mdm-hmdm-init`, `mcloud-mdm-mqtt` | `public.ecr.aws/zebrunner/mcloud-mdm`, `nginx`, `ghcr.io/micromdm/nanohub`, `mysql`, `headwindmdm/hmdm`, `postgres`, `nginx` | optional, with `MDM_ENABLED=true` only: the MDM of the devices, see [MDM](#mdm) |
| `wireguard` | `alpine` | optional, with `NODES_WIREGUARD=true` only: the WireGuard tunnel of the nodes, the interface `mcloud` in the network of the host and its peers, see [WireGuard tunnel of the nodes](#wireguard-tunnel-of-the-nodes) |
| `acme` | `alpine` | optional, with `ACME_ENABLED=true` only: gets and renews the certificate of https from an ACME CA into `configuration/stf-proxy/ssl`, see [ACME](#acme) |
| `adb-relay` | `nginx` | optional, with `ADB_RELAY=true` only: the TCP relay of the remote debug ports of the devices of the nodes in a private network, in the network of the host, see [Remote debug through the adb relay](#remote-debug-through-the-adb-relay) |

Every service has a healthcheck (`docker ps` shows `unhealthy` for one that stopped answering): the STF units with an HTTP port and the triproxies (a TCP connection), `stf-proxy`, `rethinkdb`, `adb-relay` (nginx listens on its ports), `wireguard` (the interface is up with the address of the server and the relay listens there on the ports of the nodes), `acme` (its last check of the certificate passed), `mcloud-grid` (the one of its image: `/grid/api/health` of the hub, `unhealthy` while the hub does not answer in time or a registration of a node hangs; the image stops a hub that stays `unhealthy` for 5 minutes and the container exits, so docker starts it again, see [mcloud-grid](https://github.com/zebrunner/mcloud-grid#exit-codes-and-health)), and the units without a port, `stf-processor001`, `stf-reaper` and `stf-api-groups-engine`: they are healthy while they are connected to their ZeroMQ brokers and to RethinkDB (`stf-migrate` runs once); `stf-proxy` starts once `stf-app` is healthy. Docker restarts a service when it exits, not when it is unhealthy (`mcloud-grid` exits itself, see above). The checks run every 2 s while a service starts (the `start_interval` of its start period: `depends_on` starts the next services at once) and every 30 s once it is healthy, so a service that stopped answering is `unhealthy` within ~1.5 minutes: every check is a `docker exec` of ~60 ms of CPU, and the earlier intervals of 2-10 s were the largest CPU consumer of an idle server. The logs of every service are rotated (`LOG_MAX_SIZE`, `LOG_MAX_FILE`).

### Memory limits

Every service has a memory limit (`mem_limit`): a service that grows over it (a leak, a burst of load) is killed by the kernel and started again by docker (`restart: always`), alone. Without the limits the services, the databases and the JVMs, and the containers of the devices of a node on the same server share its memory with no bounds, and the OOM killer of the host picks any of them. The limits leave room above the use of a test farm (the peaks of a day: an STF unit up to ~150 MB, `mcloud-grid` ~1 GB, `mcloud-mdm-hmdm` ~1.3 GB before its heap was bounded, MySQL ~0.5 GB).

| Variable of `.env` | Default | Services |
| --- | --- | --- |
| `MEM_LIMIT_STF` | `1g` | every STF unit and `stf-migrate` |
| `MEM_LIMIT_RETHINKDB`, `RETHINKDB_CACHE_SIZE` | `2g`, `1024` | `rethinkdb` and its cache in MB (`--cache-size`, in the limit: keep it about half of the limit; the earlier `8192` needs a bigger limit) |
| `MEM_LIMIT_GRID` | `5g` | `mcloud-grid`: its image runs the hub with a heap up to 4 GB (`-Xmx4G`) |
| `MEM_LIMIT_HMDM`, `HMDM_JAVA_OPTS` | `2g`, `-Xmx1g` | `mcloud-mdm-hmdm` and the options of its JVM (`CATALINA_OPTS` of Tomcat): without `-Xmx` the JVM takes up to a quarter of the memory of the host |
| `MEM_LIMIT_MDM_DB` | `1g` | `mcloud-mdm-mysql`, `mcloud-mdm-postgres` |
| `MEM_LIMIT_NGINX` | `512m` | `stf-proxy`, `adb-relay`, `mcloud-mdm-mqtt` |
| `MEM_LIMIT_TOOLS` | `512m` | `wireguard`, `acme`, `mcloud-mdm`, `mcloud-mdm-ca`, `mcloud-mdm-nanohub`, `mcloud-mdm-hmdm-init` |

The values are the ones of docker (`768m`, `2g`); a change of `.env` needs `./zebrunner.sh restart`. `docker stats` shows the use and the limit of every service; a service that was killed for its limit has `OOMKilled` true (`docker inspect`) and is restarted: raise its limit.

## Endpoints

| Endpoint | Content |
| --- | --- |
| `/stf` | the UI of STF |
| `/api/v1/` | the REST API of STF, with an access token |
| `POST /api/v1/nodes/enroll` | the enrollment of a node with its invite, limited to 6 a minute per address (a burst of 3, then `429`), see [Nodes](#nodes) |
| `GET /api/v1/nodes/self` | the record of a node and its devices, with the token of the node (`./zebrunner.sh doctor` of mcloud-agent), limited to 30 a minute per address (a burst of 10, then `429`) |
| `/mdm`, `/checkin`, `/scep`, `/mdm/*`, `/android/*`, `/hmdm/*` | the MDM, from `MDM_SITE_ADDRESSES` only (the paths of the nodes also from a node on the server with `MDM_SERVER_NODE=true`), see [MDM](#mdm) |
| `/d/<address of the node>/<serial>/<port>/` | the screen of a device, see [Screens of the devices](#screens-of-the-devices) |
| `/mcloud/wd/hub` | the Selenium/Appium hub URL, with an access token of STF: `https://<user>:<token>@<host>:<port>/mcloud/wd/hub`, see [Access to the grid](#access-to-the-grid) |
| `/mcloud/wd/hub/status` | the status of the hub, for the users of STF (the session cookie or an access token) |
| `/mcloud/playwright/<session id>` | the WebSocket of a Playwright session of the grid with the access token of its user, see [Playwright](#playwright) |
| `/mcloud/grid/console` | the grid console with the devices, for the users signed in to STF |
| `/mcloud/grid/admin/DevicesServlet` | the devices of the grid as JSON: their status and sessions (the details of the own sessions) |
| `/mcloud/grid/admin/AllSessionsServlet` | the own active sessions as JSON, all of them for an admin |
| `/mcloud/wd/hub/sessions` | the same as `/mcloud/grid/admin/AllSessionsServlet`: the path of the sessions of MCloud 3.0 for the tools of the earlier farms |
| `/mcloud/grid/admin/MetricsServlet` | the Prometheus metrics of the grid, for an admin of STF |
| `/mcloud/metrics/grid`, `/mcloud/metrics/stf` | the Prometheus metrics of the grid and of STF with the metrics token, see [Metrics](#metrics) |
| `POST /mcloud/grid/admin/TerminateSessionServlet` | terminates a session with the access token of its user (or of an admin), see [mcloud-grid](https://github.com/zebrunner/mcloud-grid#terminating-a-session) |

## Playwright

[Playwright](https://playwright.dev/docs/api/class-android) tests run on the Android devices of the farm, from any machine that reaches MCloud (e.g. a CI runner, no adb there). It is an option of the farm, off by default: set `PLAYWRIGHT_ENABLED=true` in `variables.env` and run `./zebrunner.sh restart` (`./zebrunner.sh setup` keeps the value). Without it the grid refuses the Playwright sessions at once (`Playwright sessions are not enabled on this grid`, no device is reserved) and their WebSocket with `501`; the other sessions are not affected.

The test starts an Appium session of the `Playwright` automation through the grid, which queues it, reserves a device and records its video as for any session, and connects Playwright to the WebSocket of the session:

```js
// POST /mcloud/wd/hub/session {"capabilities": {"alwaysMatch": {"platformName": "Android", "appium:automationName": "Playwright"}}}
// with the access token of the user of STF in Authorization: Basic base64(<user>:<token>), on the WebSocket too
const device = await _android.connect(`wss://mcloud.example.com/mcloud/playwright/${sessionId}`, {headers: {authorization}});
const context = await device.launchBrowser(); // Chrome of the device
// ... the tests; then DELETE /mcloud/wd/hub/session/<sessionId>
```

[examples/playwright](examples/playwright) has the fixtures of `@playwright/test`: every worker takes a device (`MCLOUD_DEVICES` workers, the devices in parallel) and returns it after its tests, the tests get Chrome of the device as `page` and `context`, the device itself as `device`; the capabilities of the grid select the devices (`MCLOUD_CAPS`, e.g. `{"appium:platformVersion": "14+"}`). Run it from CI:

```bash
cd examples/playwright && npm ci && MCLOUD_URL=https://<user>:<token>@mcloud.example.com MCLOUD_DEVICES=2 npx playwright test
```

- Any Playwright version works: the node serves the version of the client and installs another one on its first use (the device host needs the npm registry), see [zebrunner/appium](https://github.com/zebrunner/appium#playwright).
- Chrome of a device that is neither rooted nor debuggable reads the command line of Playwright only with `chrome://flags/#enable-command-line-on-non-rooted-devices` enabled: enable it once on such devices.
- The session lives as long as its WebSocket; a client that is gone leaves it to the timeout of the grid, see [mcloud-grid](https://github.com/zebrunner/mcloud-grid#playwright).
- Android only: Playwright has no automation of Safari of iOS devices.

## Upgrade

An MCloud release works with mcloud-agent of the same release only (the images of the nodes, the enrollment): update the server and all the nodes together.

1. Update the repository: `git pull`, or `git fetch --tags && git checkout <version>` for a release (`./zebrunner.sh version` shows the version of the checkout).
2. Run `./zebrunner.sh setup`: it keeps the settings of the previous setup and generates the missing ones (e.g. `GRID_AUTH_SECRET`), and writes the new `configuration/stf-proxy/nginx.conf`. From the release with the [access to the grid](#access-to-the-grid) on, the tests give the access token of their user in the URL of the hub.
3. Restart the services: `./zebrunner.sh restart`; `stf-migrate` updates the tables of the database.
4. Update mcloud-agent of every node to the same release, see its README; a node of a release without the enrollment is enrolled as a new one ([Enrollment](#enrollment)).

## Doctor

`./zebrunner.sh doctor` checks the server and prints `ok`, `warn` or `FAIL` with the fix of every check, then the summary; it changes nothing and exits with `1` when a check fails:

| Group | Checks |
| --- | --- |
| Host | docker answers, docker compose 2.24.0 or newer, the disk of docker (`warn` from 85%, `FAIL` from 95%), the network `infra` |
| Settings | `STF_URL` of `.env` (`warn` for http of a public host, and for the mock sign-in at a public host: use `oauth2` or `ldap` on the internet) and the same one of `variables.env`, `AGENTS_ADDRESS` (`warn` for `0.0.0.0`, `FAIL` for an address that is not of the server; not used with the WireGuard tunnel), the secrets of `variables.env` (`SECRET` not the default, the tokens, the CURVE keys and their pair, the password of the mock sign-in, with the tunnel `NODES_WG_PRIVATE_KEY` and its public key of `.env`), `OAUTH_DOMAIN` of the OAuth2 sign-in (`warn` when empty, `FAIL` when empty with `OAUTH_ALLOW_MISSING_EMAIL_VERIFIED=true`), `TRUSTED_PROXY_ADDRESSES` (`warn` when it covers the gateway of the docker network `infra`, see [A proxy in front of stf-proxy](#a-proxy-in-front-of-stf-proxy)), with `ADB_RELAY=true` `ADB_RELAY_PORTS` and `ADB_RELAY_ADDRESSES` (`FAIL` when invalid) and `ADB_RELAY_CLIENT_CONNECTIONS` (`warn` for `0` and an invalid value), the files with secrets readable for their owner only, with `BACKUP_AGE_RECIPIENTS` the [encrypted backup](#encrypted-backup) (`warn` for invalid settings and when the newest archive is missing or older than 7 days) |
| TLS | for https: the certificate and its key, not the shared pair of Zebrunner CE, its expiry (`warn` within 30 days; with [ACME](#acme) within `ACME_RENEW_DAYS` less a day, `acme` renews it before), its host (the host of `STF_URL`, with an openssl that has `-checkhost`), self-signed or not, the CA the STF units and the MDM trust for a self-signed certificate or one of a private CA (`warn` for a certificate changed since the last `start` and for one of a private CA without `ca.crt`, `fail` for a `ca.crt` of another certificate, see [A self-signed certificate or one of a private CA](#a-self-signed-certificate-or-one-of-a-private-ca)), `NODE_TLS_REJECT_UNAUTHORIZED=0` of `variables.env` (`warn`); with `ACME_ENABLED=true` the settings of ACME (`fail` for invalid ones, `warn` for http and without `acme.env`) |
| Services | the services of `docker-compose.yml` (with the profiles of `ADB_RELAY`, `MDM_ENABLED`, `NODES_WIREGUARD` and `ACME_ENABLED`; an unhealthy `acme` got no new certificate at its last check) are created and run, healthy where they have a healthcheck, the one-shot services (`stf-migrate`, `mcloud-mdm-hmdm-init` and `mcloud-mdm-ca` of the MDM) exited with `0`, no service restarted more than 3 times, the project is not the one of another folder |
| STF API | `STF_TOKEN` is an access token of an admin (the reason of the STF API otherwise), the grid has the same one and answers on `AGENTS_ADDRESS:4446` (the WireGuard address of the server with the tunnel); the grid of the nodes on `STF_PORT` (`/grid/api/proxy`) answers without the tunnel (`FAIL` otherwise) and is closed (`404`) with it (`warn` otherwise, see [Grid of the nodes](#grid-of-the-nodes)); `info` while the grid takes the deprecated registrations (`NODE_LEGACY_REGISTRATION` is not `false`, see [Grid of the nodes](#grid-of-the-nodes)) |
| Ports | `STF_URL` answers from the server (`warn` otherwise: NAT hairpin, DNS), the ports of the nodes (`4446`, `7250`, `7270`, `MDM_MQTT_PORT` of the MDM) listen on `AGENTS_ADDRESS` (with the tunnel: published on `127.0.0.1` and the relay on the WireGuard address of the server); the firewall is not seen from the server, see [Firewall](#firewall) |
| WireGuard | with `NODES_WIREGUARD=true` only: `NODES_WG_NETWORK`, the interface `mcloud` has the address of the server, every active node is a peer with a WireGuard key and its latest handshake (`warn` when it is older than 3 minutes or none, `warn` for a node enrolled without a WireGuard key), see [WireGuard tunnel of the nodes](#wireguard-tunnel-of-the-nodes) |
| MDM | with `MDM_ENABLED=true`: `MDM_ENFORCE_NODE_BINDING=false` (`warn`: every node acts on every device); with `true`, `STF_TOKEN`, the header `X-MCloud-Node` in the locations of `stf-proxy`, `mcloud-mdm` confirmed the setting at its start (`warn` otherwise: an older `TAG_MDM`) and refused no call for a missing header in the last hour (an older `TAG_STF`), see [Node binding of the MDM](#node-binding-of-the-mdm); the secrets of the Android agents (`mcloud-mdm -android-agents`): the counts by secret, the agents still on the shared secret or not seen (`warn`; `fail` with `MDM_ANDROID_SHARED_SECRET_ALLOWED=false`), a `TAG_MDM` without the gateway (`fail`), `MDM_ANDROID_SHARED_SECRET_ALLOWED=true` (`warn`), `MDM_ANDROID_LEGACY_SETUP=true` (`warn`: a secret in a command line of the devices), see [Secrets of the Android agents](#secrets-of-the-android-agents) and [Safe defaults of the MDM](#safe-defaults-of-the-mdm); with `MDM_SERVER_NODE=true` the gateway of the docker network `infra` in the locations of `stf-proxy` (`fail` otherwise) and no global IPv6 address of the server (`warn`: `docker-proxy` may give the IPv6 clients the gateway too), see [Devices on the MCloud server](#devices-on-the-mcloud-server) |
| Nodes | the enrolled nodes (`warn` without one), [`nodes check`](#diagnostics) of every active node |

The host of a node has its own `./zebrunner.sh doctor` of [mcloud-agent](https://github.com/zebrunner/mcloud-agent).

## Troubleshooting

`./zebrunner.sh doctor` checks the whole server first (see [Doctor](#doctor)); `docker logs <service>` shows the log of a service, `docker ps` the unhealthy ones (see [Services](#services)); `./zebrunner.sh nodes check <label>` on the server and `./zebrunner.sh doctor` of mcloud-agent on the node check a node ([Diagnostics](#diagnostics)).

| Symptom | Cause and fix |
| --- | --- |
| `./zebrunner.sh start` fails to pull: `denied: Your authorization token has expired` or `403 Forbidden` from `public.ecr.aws` | an expired login to public.ecr.aws in `~/.docker/config.json` of the user: the images are public, `docker logout public.ecr.aws` (or log in again: `aws ecr-public get-login-password --region us-east-1 \| docker login --username AWS --password-stdin public.ecr.aws`) |
| `./zebrunner.sh start` fails to pull: `toomanyrequests: Rate exceeded` | ECR Public limits the pulls of an address without a login (several servers behind one address, a clean server that pulls every image): `start` pulls the missing images one at a time before `docker compose up` and tries a pull refused for the rate up to 4 times, 15 s apart; when it still fails, run `./zebrunner.sh start` again later, or log in to raise the limit (`aws ecr-public get-login-password --region us-east-1 \| docker login --username AWS --password-stdin public.ecr.aws`, any AWS account) |
| the pull fails with `manifest unknown` | the tag of `TAG_*` of `.env` is not published: the tags of `.env.original` of the current MCloud |
| `./zebrunner.sh node-invite` or `nodes` fails: `stf-proxy does not answer`, `not a valid access token`, `not of an admin`, `no registry of the nodes` | the commands call the STF API through `stf-proxy` on `127.0.0.1:STF_PORT` of the server with `STF_TOKEN` of `variables.env`: the services run (`./zebrunner.sh start`), `STF_TOKEN` is an access token of an admin of STF, `TAG_STF` is the STF of this MCloud release; the API answers the details in `docker logs stf-api` only |
| `./zebrunner.sh node-invite` or `nodes` fails: `the STF API answered 500 to STF_TOKEN of variables.env itself` | STF cannot read the token (nothing in `docker logs stf-api`): it was made with another `SECRET` of `variables.env` or its user is removed. A new setup in a new folder makes a new `SECRET`, while docker compose keeps the database in the volume `<folder>_stf-db-volume` named by the folder: of a folder removed without `./zebrunner.sh shutdown` or of another folder of the same name (e.g. `mcloud` of Zebrunner CE), the setup warns about it. Sign in to STF as an admin, generate an access token (Settings, Keys), set it as `STF_TOKEN` and `./zebrunner.sh restart`; or keep the `SECRET` of that MCloud in `variables.env` |
| `./zebrunner.sh start` (`stop`, `down`, `restart`, `backup`, `restore`, `shutdown`) did nothing: `the docker compose project <name> is the MCloud of <folder>` | another folder of the same name (e.g. `mcloud` of Zebrunner CE) runs MCloud: docker compose names the projects and the volumes by the folder, the command would act on its containers and its database. One MCloud runs on a server: use that folder, or `./zebrunner.sh down` in it (its `shutdown` also removes its database), then `./zebrunner.sh start` here |
| `./zebrunner.sh start` fails: `stf-proxy serves https and needs its certificate` or `is not the key of` | the setup of https went on without the certificate, or the key is of another certificate: put the certificate and its key into `configuration/stf-proxy/ssl/`, see [https](#https), then `./zebrunner.sh start` |
| `./zebrunner.sh start` fails: `the service acme got no certificate` | `acme` did not get the first certificate within 10 minutes, its log is above (`docker logs acme`): the settings of ACME of `.env`, the credentials of the DNS provider in `acme.env` and their rights on the zone of the names (the TXT record `_acme-challenge.<name>`), a CNAME of it that the provider does not serve; Let's Encrypt limits the failed validations to 5 an hour per name, see [ACME](#acme) |
| `./zebrunner.sh node-invite` fails with `The enrollment needs https of stf-proxy` | the node trusts the certificate of `stf-proxy` by its pin only: set MCloud up with https and its certificate, see [https](#https) |
| `./zebrunner.sh node-invite` refuses the address | the address is the one the server connects to: not `127.x`, `localhost`, `0.0.0.0`, link-local or multicast; a node on the server itself has the LAN address of the server, see [Devices on the MCloud server](#devices-on-the-mcloud-server) |
| `./zebrunner.sh mdm status` (`mdm enroll`, `mdm release`) of mcloud-agent says `MCloud refuses this address` | `stf-proxy` answers `403`: the node calls from an address that is not in `MDM_SITE_ADDRESSES` of `.env` (`curl ifconfig.me` on the node; a site in the network of the server: its private network too), then `./zebrunner.sh start`; a node on the server itself calls from the gateway of the docker network `infra`: `MDM_SERVER_NODE=true`, see [Devices on the MCloud server](#devices-on-the-mcloud-server) |
| `./zebrunner.sh join` of the node cannot connect to the server, or fails the pin | the node does not reach the host of the join string (`AGENTS_ADDRESS`, the host of `STF_URL` for `0.0.0.0`) on `STF_PORT`: set `AGENTS_ADDRESS` to an address the node reaches (the LAN address of the server, NAT hairpin), `./zebrunner.sh restart` and a new invite; a pin that does not match is a certificate changed after the invite (a new invite) or another server on the way |
| `./zebrunner.sh join` fails with `403` | the invite is used, expired, replaced by a newer invite of the label, or of another label: a new invite; `docker logs stf-api` tells which |
| `./zebrunner.sh join` fails with `429` | the enrollment is limited to 6 a minute per address: wait a minute; behind another proxy (e.g. the nginx of Zebrunner CE) every node has its address, the join string points to `stf-proxy` itself (`STF_PORT`) |
| `nodes check` shows no device bound to the node; the `stf` container of an Android device restarts after `Providing all 0 of 1 device(s)` | the devices register with the token of the node from its address: `STF_PROVIDER_HOST` of the node is not the address of the invite, the containers run with an old token (after a new enrollment: `./zebrunner.sh ansible` and `zebrunner-farm restart` on the node), or the node is revoked; `docker logs stf-processor001` names the refused registrations, `stf-triproxy-app` or `stf-triproxy-dev` log `Refused the ZeroMQ client <address> with the unknown key "<key>"` for a key that is not of an active node |
| the devices are in STF, not in `/mcloud/grid/console`; `nodes check` shows the node not seen by the grid | `mcloud-grid` logs why it refuses an Appium node: an invalid or revoked token of the node, or the host of the URL of the Appium node is not the address of the node (`STF_PROVIDER_HOST` of the node): enroll it again; `Node <url> is not reachable from the hub`: the grid does not reach `http://<address of the node>:<Appium port>` (the firewall of the node, a public address in the LAN, see [Nodes in a private network](#nodes-in-a-private-network)); `Could not get the device '<udid>' from STF (HTTP 401)`: `STF_TOKEN` of `variables.env` is empty or not an access token of an admin of STF (set it and `./zebrunner.sh restart`) |
| the screen of a device stays gray; `nodes check` shows `NOT REACHABLE` | `stf-proxy` does not reach `<address of the node>:<screen port>`: the address of the invite is not the one the server reaches the node at (a new invite with the right address), the firewall of the node closes the ports of its devices for the server, or a public address inside the LAN (NAT hairpin, use the LAN address) |
| the screen of a device stays gray, `/d/<node>/...` answers `403` | `stf-api` refuses it: the user does not use the device, the device is not bound to an active node, or the host or the port of the URL are not the address of its node and its screen port (see [Screens of the devices](#screens-of-the-devices)); `401`: the user is not signed in; `500`: the STF of `TAG_STF` has no `/api/v1/zebrunner/screen-auth` |
| the screenshots or the app installs of the devices fail with `401` / `403` | the storage refuses the token of the node: the node is revoked or its containers run with an old token (`./zebrunner.sh ansible` and `zebrunner-farm restart` on the node); `self-signed certificate` or `unable to verify the first certificate` in the logs of `stf-storage-plugin-image` or `stf-storage-plugin-apk`: the STF units do not trust the certificate of `STF_URL`: `./zebrunner.sh doctor` tells why (a certificate of a private CA without `ca.crt`, a new certificate without `start`), see [A self-signed certificate or one of a private CA](#a-self-signed-certificate-or-one-of-a-private-ca) |
| `grid.env is not writable` or `configuration/stf-proxy/grid-auth.conf is not writable`, `./zebrunner.sh start` starts nothing | the file was written by root (`sudo ./zebrunner.sh ...`): remove it (`rm -f grid.env`, `rm -f configuration/stf-proxy/grid-auth.conf`) and `./zebrunner.sh start`, which writes it again from `variables.env` |
| a test gets `401` from the hub: `MCloud takes the requests of its users` | the URL of the hub has no access token of STF, or one that STF does not know (removed, of another `SECRET`): `https://<user>:<token>@<host>:<port>/mcloud/wd/hub` with a token of Settings, Keys of STF, see [Access to the grid](#access-to-the-grid) |
| a test gets `401` from the grid itself (`The hub takes the requests of the users of MCloud`), the requests through `stf-proxy` fail | `stf-proxy` and the grid have different `GRID_AUTH_SECRET` (`configuration/stf-proxy/grid-auth.conf`, `grid.env`), or the grid is reached without `stf-proxy`: `./zebrunner.sh restart` writes both from `variables.env` |
| `./zebrunner.sh start` starts nothing: `configuration/stf-proxy/nginx.conf is the one of an earlier MCloud` | the setup of an earlier MCloud wrote the configuration of `stf-proxy`, without the access to the grid (the grid would be open): `./zebrunner.sh setup` writes the new one (`nginx.conf.previous` keeps the old one), then `./zebrunner.sh start` |
| a session fails with `The capability 'zebrunner:STF_TOKEN' is not the access token of the URL of the hub` | the test gives another token in the capability than in the URL: remove the capability, the device is reserved with the token of the URL |
| `configuration/adb-relay/stf-token is not writable` | the file was written by root (`sudo ./zebrunner.sh ...`): remove it (`rm -f configuration/adb-relay/stf-token`) and `./zebrunner.sh restart`; `adb-relay` keeps the token it has until then |
| `adb connect` of STF to a device of a node in a private network times out or fails | the dashboard of the device shows `Connection refused`: the address of `adb` is not the one of the browser of the user (see [Remote debug of STF](https://github.com/zebrunner/stf/blob/develop/ZEBRUNNER.md#remote-debug)); the log of the device container of the node (`docker logs device-<name>-<udid>-stf`) says `a PROXY protocol header from an address that is not in STF_CONNECT_PROXY_FROM`: set it in mcloud-agent to that address; `adb` older than platform-tools 30.0.0 (it does not upgrade to TLS); `REMOTE_CONNECT_HOST` of mcloud-agent is not the public name of MCloud, the relay skips the port or the firewall of the server closes it, see [Remote debug through the adb relay](#remote-debug-through-the-adb-relay): `docker logs adb-relay` lists the relayed devices and the skipped ones with the reason (e.g. a port out of `ADB_RELAY_PORTS`, a port of two devices), a new device is relayed within `ADB_RELAY_SYNC_SECONDS`; it also shows the sessions and why a node refused one |
| `adb connect` through `adb-relay` fails at once while other users connect, `docker logs adb-relay` shows `503` and `limiting connections by zone "adb_relay_clients"` | the client address has `ADB_RELAY_CLIENT_CONNECTIONS` connections open to the relay: close the `adb` sessions not needed (`adb disconnect`), or raise `ADB_RELAY_CLIENT_CONNECTIONS` of `.env` for many users behind one NAT and run `./zebrunner.sh restart`, see [Remote debug through the adb relay](#remote-debug-through-the-adb-relay) |
| `docker logs adb-relay` shows `The STF API ... failed` or `answered without devices` | the relay does not read the devices: `401` is an invalid `STF_TOKEN` of `variables.env` (a new access token of STF, Settings, Keys, then `./zebrunner.sh start` writes it into `configuration/adb-relay/stf-token`), `403` a token of a user that is not an admin, `404` an STF of `TAG_STF` without the registry of the nodes; a failed connection is `stf-proxy` not running or not with the scheme of `STF_URL` (http or https); the relay keeps its devices until the next successful sync |
| `adb-relay` restarts, `docker logs adb-relay` shows `bind() to 0.0.0.0:<port> failed (98: Address already in use)` or `nginx did not take the servers of the devices` | another program of the server listens on a relayed port (e.g. a device of a node on the server itself, see [Devices on the MCloud server](#devices-on-the-mcloud-server)); `adb-relay` skips a port another program listens on at its sync, a program that took the port later fails the reload, which is tried again on every sync: move the ports of the device in mcloud-agent (`connect_port`, `min_port`), keep the port out of `ADB_RELAY_PORTS`, or, when the program listens on another address (a node on this server in the WireGuard tunnel), set `ADB_RELAY_ADDRESSES` to the addresses the users reach |
| `The certificate of Zebrunner CE (../nginx/ssl/ssl.crt and ssl.key) cannot be copied` | the key of Zebrunner CE is readable for root only (e.g. written by certbot): make it readable for the user of the setup (its group and `chmod 640`) instead of `sudo ./zebrunner.sh setup` |
| a device of a gone node is not removed by Settings, Devices of STF (nothing happens) | the removing filters of the page skip the devices that are controlled, booked or annotated, and a device whose node went away during a session stays controlled: set *Controlled* (and the others) of the filters to *Any* |
| macOS (Docker Desktop): `./zebrunner.sh start` hangs, `stf-proxy` stays `Created`, `docker inspect stf-proxy` does not answer | the port forwarding of Docker Desktop hangs (seen after a failed start): `docker desktop restart` (or quit and start Docker Desktop), then `./zebrunner.sh start` |
| `wireguard` restarts, `docker logs wireguard` shows `The interface mcloud is not created` | the kernel of the server has no `wireguard` module (Linux 5.6+: `sudo modprobe wireguard`) or it is Docker Desktop; `is not set up`: another program has the UDP port `NODES_WG_PORT` or the address of the server (`NODES_WG_NETWORK` overlaps a network of the server); `NODES_WG_NETWORK ... is not a private network`: set a valid one, see [WireGuard tunnel of the nodes](#wireguard-tunnel-of-the-nodes) |
| with the WireGuard tunnel `doctor` shows `Ports of the nodes do not listen on <WireGuard address>` | the relay of `wireguard` does not run: `docker logs wireguard` shows why (`The relay of the port ...: ... Address in use`: another program of the server has the port on the WireGuard address); `Ports of the nodes are not published on 127.0.0.1`: `stf-proxy` or `stf-triproxy-dev` does not run (`docker ps`, `./zebrunner.sh start`) |
| with the WireGuard tunnel a node is not reached: `nodes check` shows `NOT REACHABLE`, `doctor` shows no handshake of the node | the node does not reach the UDP port `NODES_WG_PORT` of the host of `STF_URL` (the firewall of the server), it enrolled without a WireGuard key (`./zebrunner.sh nodes`: `WIREGUARD no`, an mcloud-agent without the tunnel: update it and invite it again) or it is no peer (`docker logs wireguard` tells why); on the node `./zebrunner.sh doctor` of mcloud-agent |
| `mcloud-grid` is `unhealthy`, no node registers (`docker logs stf-proxy`: `/grid/register` answered `503` or `504`) | the hub does not answer in time or a registration of a node hangs: `docker logs mcloud-grid` shows `[HEALTH] The hub is not healthy` with the reason and `[NODE REGISTRATION] A registration of a node has been running for ...` with where it waits; the grid restarts itself after 5 minutes of it (`[HEALTH] The hub has not been healthy for 300s` in its log, the container exits with `2` and docker starts it again), or `docker restart mcloud-grid` at once (the nodes register again within seconds); a grid that stays `unhealthy` is of an earlier image (`TAG_SELENIUM_HUB` before 3.1.1) |
| `stf-processor001`, `stf-reaper` or `stf-api-groups-engine` is `unhealthy` | the unit lost its ZeroMQ brokers (`stf-triproxy-*`) or RethinkDB, docker does not restart an unhealthy unit: see the state and the logs of the brokers and of `rethinkdb`, then `./zebrunner.sh restart` |

## Components

- [mcloud-agent](https://github.com/zebrunner/mcloud-agent) - Device Farm agent for connecting Android and iOS devices including phones, tablets, and TVs over USB or Wi-Fi, Android emulators and iOS / tvOS simulators (macOS) via Linux or macOS.
- [mcloud-device](https://github.com/zebrunner/mcloud-device) - Dockerized STF provider image for Android and iOS devices.
- [mcloud-grid](https://github.com/zebrunner/mcloud-grid) - Enhanced Selenium Grid for automating physical devices and emulators/simulators via Appium.
- [stf](https://github.com/zebrunner/stf) - the STF of MCloud with iOS devices and the Zebrunner sign-in.
- [appium](https://github.com/zebrunner/appium) - Enhanced Appium image with low-level video recording and local storage for ipa/apk artifacts.

## Development

| Target | What it checks | Needs |
| --- | --- | --- |
| `make check` | everything below, as CI runs it | |
| `make lint` | `tests/lint.sh`: yamllint, actionlint, pymarkdown, shellcheck, shfmt, ruff, the text files, `docker compose config` with the `*.original` settings, also with the profiles `adb-relay`, `mdm`, `wireguard` and `acme` | Python 3; on macOS `brew install hadolint` |
| `make test` | `tests/zebrunner_test.sh` and `tests/utility_test.sh`: the commands of `zebrunner.sh` on a copy of the repository with `docker` and `curl` stubs (the node commands with answers of the STF API, the configuration of `stf-proxy`); `tests/adb_relay_test.sh`: the sync of `configuration/adb-relay/adb-relay.sh` with answers of the STF API and stubs; `tests/wireguard_test.sh`: the addresses and the keys of the WireGuard tunnel, the sync of the peers and the relay of `configuration/wireguard/wireguard.sh` with answers of the STF API and stubs; `tests/acme_test.sh`: the names and the settings of ACME, the check, the renewal and the install of the certificate of `configuration/acme/acme.sh` with real certificates and a stub of lego; `tests/trust_test.sh`: the CA the STF units and the MDM trust (`patch/trust.sh`) for real self-signed certificates, certificates of a private CA with and without `ca.crt` and http; `tests/release_pins_test.sh`: the pins of `make release` with `gh` and `docker` stubs | bash, openssl, Python 3 |
| `make docker` | `tests/compose_test.sh`: the setup, the start and the endpoints of the services, `adb-relay`, the trust of an STF unit in the self-signed certificate of an https setup, then their shutdown; `tests/adb_relay_docker_test.sh`: the auto mode of `adb-relay` with a fake STF API and a stand-in node (the sessions, the reload, the errors); `tests/stf_proxy_docker_test.sh`: the configuration of `stf-proxy` with a fake `stf-api` and a fake node (the decision about the screens, the headers each side gets, the internal routes, the limits of the enrollment and of the record of a node); `tests/wireguard_docker_test.sh`: the service `wireguard` with stand-ins of `stf-proxy` (a fake STF API) and `stf-triproxy-dev` and a stand-in node with its own interface (the peers, a handshake, the relay of the ports of the nodes, the restarts of the services in a random order and as at the boot, nothing on the WireGuard address without `wireguard`, a revocation; skipped without the `wireguard` module of the kernel of docker); `tests/acme_docker_test.sh`: the service `acme` with Pebble, the test CA of Let's Encrypt, and its DNS server (the first certificate, the files and their owner, a renewal with the same key, no renewal at every check with an `ACME_RENEW_DAYS` longer than the certificates, the reload of nginx by `configuration/acme/ssl-reload.sh`, nothing without `ACME_ENABLED=true`); `tests/backup_docker_test.sh`: the [encrypted backup](#encrypted-backup) on a server without age (age of `alpine` in a container), decrypted with real key pairs of `age-keygen` (classic and post-quantum) and of `ssh-keygen` and extracted into another folder; `TAG_STF=<tag> TAG_SELENIUM_HUB=<tag> make docker` checks other images | Docker, no other MCloud on the machine |
| `make release VERSION=<version>` | not a check: the pull request of a release into `main` with the pins of `tests/release_pins.sh`, see below | `gh` logged in, `docker buildx` |
| `make attest-macos` | the macOS tests of CI on a Mac: `make lint test` of the pushed HEAD without a local change (`PR=<number>` or `REF=<ref>`: of that commit, in a temporary worktree), then the commit status `tests (macos-local)` of it, a tree attested before is not tested again; CI skips the macOS runner for it and the runs waiting for it run again (README.md#the-macos-tests of mcloud-conventions) | macOS, `gh` logged in as an attester |

The tests write JUnit XML into `$JUNIT_DIR` when it is set. CI (`.github/workflows/ci.yml`) runs the jobs `lint`, `tests` (Linux and macOS) and `docker` on the pushes, the pull requests and the merge groups; the macOS tests attested by `make attest-macos` replace the macOS runner (the jobs `macos-gate` and `macos`, the verdict the release needs); a pull request runs `tests` on macOS only when it changes a file of `make test` (`zebrunner.sh`, the `*.original` settings, `docker-compose.yml`, `backup/`, `configuration/`, `patch/`, `tests/*.sh`, `tests/fixtures/`, the `Makefile` or `ci.yml`, the list `.github/macos-paths`). The code that passed the tests before (a merge of a pull request up to date with `develop`, a release, a change of the documentation of `.github/tested-tree-ignore` only) skips them: `tests`, `docker` and `e2e` pass in seconds, and `tests` asks for no macOS runner (README.md#the-tested-trees of mcloud-conventions); a scheduled or a manual run tests everything. A pull request is merged through the merge queue of `develop`: `gh pr merge <number>`, without `--delete-branch`; the group tests the merge with the latest `develop` once, and its push skips the tests (README.md#the-merge-queue of mcloud-conventions). A release is a tag of git `X.Y` or `X.Y.Z` on `main` with its GitHub release, greater than the latest release (the GitHub release marked Latest); no file keeps the version, `develop` has none (CONVENTIONS.md#versions). `develop` takes the newest images of the `develop` of stf, mcloud-grid and mcloud-mdm (`develop-latest` of `TAG_STF`, `TAG_SELENIUM_HUB` and `TAG_MDM`), never pinned there. `make release VERSION=<version>` (`tests/release.sh`, README.md#the-releases of mcloud-conventions) opens the pull request `release: <version>` into `main` of the branch `release-<version>`: `develop` with `main` merged into it and the pins of the hook `tests/release_pins.sh <version>`, `TAG_STF`, `TAG_SELENIUM_HUB` and `TAG_MDM` of `.env.original` and of [Configuration](#configuration) set to the latest releases of zebrunner/stf, mcloud-grid and mcloud-mdm (the GitHub release marked Latest of each one, a tag without a GitHub release is not a release); it fails when one of them has no release or its image is not published. After its CI a maintainer merges it and tags the merge commit (`git fetch origin && git tag <version> origin/main && git push origin <version>`): CI of the tag runs all the checks and creates the GitHub release. The order of a release of the farm: stf, then mcloud-device (its hook pins the latest release of stf), the other images, then mcloud, then mcloud-agent: the hook of mcloud-agent checks that its mcloud-device is on the STF of `TAG_STF` of the latest release of mcloud.

The end-to-end test of the farm (`.github/workflows/e2e.yml`, on the pushes and pull requests, every night and on demand) runs on a GitHub runner with KVM:

1. `tests/e2e/build-images.sh` gives the images of the farm with an Android device of the `develop` branches of their repositories the tags of `.env.original` and of `mcloud-agent`: a repository on `develop` gives the image its CI published, `public.ecr.aws/zebrunner/<repository>:develop-latest` (the only image of `develop`): the one of the commit (its label `org.opencontainers.image.version` is `develop-<sha>`, in the log) or, while the CI of the commit still runs, of the commit before; the other branches are built from their source (and `mcloud-device` on a built `stf`); the uploader is pulled (`artifacts-uploader` is private). The inputs `ref` (all the repositories) and `refs` (single ones: `STF_REF=fix/x MCLOUD_AGENT_REF=feat/y`) of a manual run take other branches, as `E2E_REF` and `E2E_REFS` or `<REPOSITORY>_REF` of the script.
2. `tests/e2e/emulator.sh` starts with an Android emulator (`android-emulator-runner`) and relays its adb to the containers.
3. `tests/e2e/farm_test.sh` sets up and starts MCloud of this checkout with https (a self-signed certificate) and `AGENTS_ADDRESS` of the machine, MinIO for the artifacts and a node of `mcloud-agent` on the same machine with the emulator, enrolled with `node-invite` and `join`, then checks `nodes check`, the containers, the device in STF and in the grid, an Appium session with an app, the screen of the device in STF, the upload of a file to STF and the artifacts of the session (the video too) in S3.

The job frees the port 443 of `stf-proxy` first: the egress proxy some GitHub runners start on `127.0.0.2:443` (`outbound-proxy`, [actions/runner-images#15496](https://github.com/actions/runner-images/issues/15496)) makes the publish of `0.0.0.0:443` fail, so it is stopped, and another listener fails the job with its process; a failed `start` or `restart` of MCloud shows the listeners of the port 443. The logs of every container and of the emulator are the artifact `e2e` of the run (with JUnit XML). The code of this repository that passed the test before skips it; the images of `develop` of the other repositories are not a part of its key, the nightly run tests them. `tests/e2e/farm_test.sh` changes the machine (the ports, udev, `zebrunner-farm`), run it only on disposable machines.

The conventions of the style, the formatting and the tooling of this repository are in [CONVENTIONS.md](CONVENTIONS.md), the same in all the MCloud repositories. The rules of this repository:

- `docker-compose.yml` takes the image tags (`TAG_*`) and the ports from `.env`, the settings of the services from `variables.env`; `./zebrunner.sh setup` writes both from `.env.original` and `variables.env.original`, which keep the defaults. `make lint` checks `docker compose config` with the `*.original` files.
- Every image is pinned by its `TAG_*` in `.env.original`, the table of `.env` shows the same default (both checked by `make lint`).
- `zebrunner.sh` and `patch/*.sh` are [host scripts](CONVENTIONS.md#host-scripts): the interface of Zebrunner CE (`ZBR_INSTALLER`, the `ZBR_*` settings, `SHUTDOWN_CONFIRMED`, `.disabled`) and the commands stay compatible.
- The static files of the Selenium grid console (`configuration/stf-proxy/grid/`) are kept byte for byte: `generated` of `tests/lint_project.sh` and unset formatting in `.editorconfig`.
- A test of the services goes to `tests/compose_test.sh` (`DOCKER_TESTS`), a test of the commands of `zebrunner.sh` without docker to `tests/zebrunner_test.sh`.
- `configuration/adb-relay/adb-relay.sh` runs in the nginx image (bash 5, mawk) and `make test` runs its functions on macOS too (bash 3.2, BSD awk): it stays compatible with both, `tests/adb_relay_docker_test.sh` runs its tests in the image. The same for `configuration/wireguard/wireguard.sh` in the alpine image (bash 5, busybox awk) and `tests/wireguard_docker_test.sh`; `configuration/wireguard/network.sh`, the addresses of the tunnel, is shared by it and `zebrunner.sh`. The same for `configuration/acme/acme.sh` in the alpine image, `configuration/acme/ssl-reload.sh` in the nginx image and `tests/acme_docker_test.sh`; `configuration/acme/domains.sh`, the names and the settings of ACME, is shared by `acme.sh` and `zebrunner.sh`.

## Support

- [Zebrunner PRO](https://zebrunner.com)
- [Zebrunner CE](https://zebrunner.github.io/community-edition)
- [Zebrunner Reporting](https://zebrunner.com/documentation)
- [Carina Guide](http://zebrunner.github.io/carina)
- [Demo Project](https://github.com/zebrunner/carina-demo)
- [Telegram Channel](https://t.me/zebrunner)

## License

[Apache License 2.0](LICENSE)
