# PH-PANEL

Web hosting control panel for Linux servers: domains, DNS, mail, databases, FTP and PHP in one place.

Made in the E.U.

## Alpha notice

> **Alpha software, for testing.**
> PH-PANEL is alpha software, meant for testing and evaluation on test servers. It is provided "as is"; features and behaviour can change between versions.
> The installer changes the whole system (packages, firewall, DNS, mail, web and database services) and expects a clean server.

## Status

**Rough estimate: about 99% of the planned features are done** (estimated on 2026-12-07). More is added with every release.

| Area | Done | What you can do today |
| --- | --- | --- |
| Base | ~100% | Install a full hosting server in one command (web, PHP 5.6 to 8.6, databases, mail, DNS, FTP, firewall), on Ubuntu 24.04 / 26.04 and Debian 12 / 13. Sign in with two-factor protection and password recovery; administrators, resellers and users with packages; totals for the whole server on the administrator's home page; update PH-PANEL from the panel with a safe way back, and put a database back from its nightly copy. |
| Operations and security | ~100% | Graphs of the server and of every service; alerts by e-mail, SMS, Telegram, Slack and webhook; a daily health check; disk usage, disk and inode limits and CPU, memory and process limits for each account; automatic security updates; Fail2Ban bans (also for addresses that keep tripping the site firewall); the database server tuned to the memory of the machine, with a profile you can change; SSH keys for accounts; an optional malware scan of the site files with quarantine; sending limits for the websites of each account with an automatic pause that you can lift in one click; mail statistics per domain, script and mailbox. The Server page also says in how many days a disk will be full, lists the busiest processes and restarts a service at a time you choose; PHP versions carry their support dates and an administrator can hide the ones past their end of life. A package can limit the traffic of a month: the account gets a warning at 80% and at 100%, and the sites can be paused until the month ends or the limit is raised. Whole countries can be blocked, for the server or for one site. |
| Domains, mail and access | ~96% | Add a domain and get the website, HTTPS, DNS and mail set up in seconds; full DNS editor with DNSSEC and optional Cloudflare sync, including the DNS records of the server's own name; system mail (cron, alerts, password recovery) that reaches other providers, with the exact DNS records shown in every warning or through an SMTP account of your own; an Rspamd page for the administrator; certificates of your own or wildcard; mailboxes with aliases, forwarding, automatic replies and one-click webmail (Roundcube or SnappyMail); FTP accounts; databases with phpMyAdmin; aliases, redirects and custom error pages in each domain's page; pause the sending or receiving of a mailbox or a domain; download or import mail; a backup mail server for a domain hosted elsewhere and an external filtering service; a firewall switch for each site. A daily check connects to every website, mail and FTP name and reports a certificate that has the wrong name or is about to end; outgoing mail of all domains, or of chosen ones, can leave through a relay (smarthost) of your provider. |
| Users' features | ~100% | File manager with editor, a root terminal in the browser for the administrator, cron jobs, calendars and contacts for every mailbox (the contacts are also in webmail), spam settings for each mailbox (also inside webmail, with an optional AI spam check per domain that is off by default), themes of your own with a live editor, WordPress install and safe updates, Laravel and Symfony apps (create or deploy from a zip file or Git, console commands, settings, queue worker and scheduler), a slow-query monitor for your databases, statistics and logs for each domain, clearer Backups pages (one Back up now button, guided restore, schedule presets, a copy you can download) with destinations of your own (your folder, S3, SFTP, FTP), also for administrators, restore of a file, a database or a mailbox, the whole server as one file with an optional password, FTP in one place (accounts, live sessions, activity log, connection details), import a backup from another hosting system (upload it in your browser, pick a file on the server or give an address, choose what to bring in and check it first), suspend an account or a single domain, with e-mail notices for an account, keep a final archive of an account you delete (or only its mail), language files you can export, translate and import (Romanian is included as a sample), five looks for the panel (each with a light and a dark form, one for each person or one for everybody), your own name, logo, colour and sign-in text (resellers too), a setup assistant for a new server, a PHP version for a single folder of a site, PHP extensions you tick for each version, commands and a push address for Git deploys, and import for resellers and users, also into an account that exists. Sentences with bold words and links, and the texts the pages draw in the browser, are translated too; German is added as a second language, and WordPress connects to the Redis cache of the account with one button. Apps keep three earlier versions to go back to and can deploy from a private Git repository with an access token; the php_value lines of a site's .htaccess can be checked and applied; the JIT of PHP can be switched off for one site. The panel speaks English, Romanian, German, French and Portuguese (each user picks the language in the header; the translations are machine-made and not yet reviewed by native speakers, and the command line, the API and webhook messages stay English); the logs of the sites can be sent to Loki or Elasticsearch; a websocket worker for Laravel Reverb, extra PHP modules for single domains and an optional small local AI engine for the spam check are included. |
| Cluster | ~100% | Several servers working together: shared DNS, moving accounts between servers, shared Fail2Ban bans. |
| Ecosystem | ~100% | REST API with API keys, a documented contract and calls for a billing system, and a signed install channel; plug-ins that add pages to the menu, react to events, stop an operation before it runs and answer API calls, installed from Admin, the command line or a signed catalog; a signed licence file for paid editions, checked on the server. |

**Coming next:** learning from Junk and Not junk, real-world checks on more servers and more for plug-ins.

**Services and software.** Admin, Services lists the services of the server and every optional part (PHP versions, Redis, phpMyAdmin, the webmail clients, mail, FTP, Fail2Ban) in one list with filters and search, and installs, removes, starts and stops each one. Nothing that is in use is removed.

## Install

On a clean server (Ubuntu 26.04 / 24.04 or Debian 12 / 13, amd64), as root, install minisign and curl, download the installer, check its signature with the release key and run it, as one line:

```bash
apt-get update && apt-get install -y minisign curl && curl -fsSLO https://ph-panel.com/install.sh -O https://ph-panel.com/install.sh.minisig && minisign -Vm install.sh -P RWTdQ3rZTJw2cM8M2JeDTYHgcq/w0O7lbUXKbKHg/cNgavBfGoM25NZu && bash install.sh
```

Run it as root (on Ubuntu, `sudo -i` first). The first part installs minisign and curl, which check and download the installer.

PH-PANEL has also been installed and tested on a real arm64 (aarch64) server: Ubuntu 26.04 on 2 cores and 4 GB, installed with all PHP versions in about 14 minutes, every program running natively on arm64.

Release key: id `70369C4CD97A43DD`, public key `RWTdQ3rZTJw2cM8M2JeDTYHgcq/w0O7lbUXKbKHg/cNgavBfGoM25NZu` (also published at https://ph-panel.com/minisign.pub).

Optional flags go after the script name, for example a hostname with automatic certificate:

```bash
apt-get update && apt-get install -y minisign curl && curl -fsSLO https://ph-panel.com/install.sh -O https://ph-panel.com/install.sh.minisig && minisign -Vm install.sh -P RWTdQ3rZTJw2cM8M2JeDTYHgcq/w0O7lbUXKbKHg/cNgavBfGoM25NZu && bash install.sh --hostname panel.example.com
```

| Flag | Meaning |
| --- | --- |
| `--hostname FQDN` | the panel hostname (e.g. panel.example.com) |
| `--public-ip IP` | the public IP, if auto-detection is wrong (servers on a LAN) |
| `--profile P` | auto\|minimal\|small\|standard\|large (default: auto, based on RAM) |
| `--php LIST` | auto\|all\|8.4,7.4,... (default: based on profile) |
| `--php-modules LIST` | PHP extensions installed for every version: default, none, or a comma list such as ldap,gmp (default: the usual set) |
| `--admin-email EMAIL` | the first administrator's recovery email (used only to reset the password) |
| `--admin-username NAME` | the administrator's sign-in name and server account name (default: admin plus four random digits, e.g. admin3738) |
| `--join IP` | after the installation, join the cluster of the server at IP (needs --token) |
| `--token TOKEN` | the join token made on that server (Admin, DNS, Cluster, or: phpanel-web cluster token) |
| `--join-port N` | the panel port of that server (default 8443) |
| `--role R` | full (default) or dns-only: a name server with the panel only, secondary for the zones of the cluster |
| `--no-panel` | install only the stack, without the panel daemon |
| `--no-telemetry` | do not send usage statistics to the PH-PANEL team (on by default) |
| `--share-email` | also send the administrator's email to the PH-PANEL team for security and update notices (default: no) |
| `--only STEPS` | run only the given steps (e.g. 03,04) |
| `--force` | also re-run steps that already completed |
| `--dry-run` | show what would be done, without making changes |
| `-h, --help` | this message |

The panel listens on `https://SERVER-IP:8443`. The first administrator, a random username such as `admin3738` with a generated password, is printed at the end of the installation and saved in `~root/.phpanel/admin-initial.txt`.

Sign in with the **username**. The e-mail address is used to recover a forgotten password.

Running the installer again is safe: finished steps are skipped. `--force --only 05,06` repeats some of them. The log is `/var/log/phpanel-install.log`.

## What gets installed

Caddy and Apache (with ModSecurity and OWASP CRS), PHP 5.6 to 8.6 from packages.sury.org, MariaDB, Postfix, Dovecot, Rspamd, Knot DNS with Unbound, Pure-FTPd, Redis, Fail2Ban with an nftables firewall, Roundcube, SnappyMail and phpMyAdmin.

## Privacy

Every 6 hours your server sends the PH-PANEL team a short report: a random server id, the server name, system and PH-PANEL version, load, memory, disk and uptime. It never includes domains, accounts, files, mail or customer data, and your e-mail address is sent only if you choose it.
Turn it off with `--no-telemetry` at install, or later in Admin, Server, Usage statistics.
More in the [privacy page](https://ph-panel.com/privacy).

## Support development

PH-PANEL is free to use. If it helps you, you can [support its development](https://ph-panel.com/donate).

## License

Proprietary, free to use in the Community edition. See [LICENSE](LICENSE).
