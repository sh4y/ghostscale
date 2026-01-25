# Ghostscale

Self-hosted VPN using Headscale with automatic DNS management.

## Quick Guide

```bash
# 1. Get your Namecheap API key (Profile → Tools → API Access)
#    Whitelist your IP: curl ifconfig.me

# 2. Set up port forwarding on your router
#    Forward port 1114 (TCP) to this machine

# 3. Run setup
./setup.sh

# 4. Create a user
docker compose exec ghostscale headscale users create myuser

# 5. Connect a device
#    On the device, run:
tailscale up --login-server=https://your-domain.com:1114

# 6. Register the device (use the nodekey from step 5)
docker compose exec ghostscale headscale nodes register --user myuser --key nodekey:abc123...
```

Done. Your VPN is running.

## How It Works

```mermaid
flowchart TD
    A[Run setup.sh] --> B[DNS A record created via Namecheap API]
    B --> C[TLS certs issued via acme.sh]
    C --> D[Headscale starts on your server]
    D --> E[Device runs tailscale up with your domain]
    E --> F[Register node or use preauth key]
    F --> G[Device connects through Headscale]
    G --> H[DNS updater keeps record in sync]
```

## Prerequisites

- Docker and Docker Compose
- Domain managed by Namecheap
- Namecheap API key (Profile → Tools → API Access → Enable API → Whitelist your IP)
- Router access for port forwarding

## Setup

### 1. Port Forwarding

Forward this port to the machine running Ghostscale:

| Port | Protocol | Purpose |
|------|----------|---------|
| 1114 | TCP | Headscale |

**Note:** Only one port is needed. Headscale handles gRPC over the same port - no separate gRPC port forwarding required.

### 2. Run Setup

```bash
./setup.sh
```

The script will prompt for your domain and Namecheap credentials, then:
1. Create the DNS A record automatically
2. Generate Let's Encrypt TLS certificates
3. Start all services

Use `./setup.sh --dry-run` to preview changes without making them.

### 3. Create Users

```bash
docker compose exec ghostscale headscale users create <username>
```

### 4. Connect Devices

On each device, install Tailscale and run:

```bash
tailscale up --login-server=https://your-domain.com:1114
```

On macOS, you may need to set the control URL first:
```bash
defaults write io.tailscale.ipn.macos ControlURL "https://your-domain.com:1114"
# Then restart Tailscale app
```

### 5. Register Devices

After running `tailscale up`, you'll get a node key. Register it:

```bash
docker compose exec ghostscale headscale nodes register --user <username> --key <nodekey>
```

On macOS/iOS GUI, you'll be prompted to add a custom login server. It opens a browser tab and shows a ready-to-run command. It may look like this (no `nodekey:` prefix):

```bash
docker compose exec ghostscale headscale nodes register --user <username> --key FJgxXmZ-hIXvWsSkV
```

Or generate a pre-auth key for automatic registration:
```bash
docker compose exec ghostscale headscale preauthkeys create --user <username>
# Then on the device:
tailscale up --login-server=https://your-domain.com:1114 --authkey=<preauthkey>
```

## Commands

```bash
# Logs
docker compose logs -f
docker compose logs -f ghostscale

# User management
docker compose exec ghostscale headscale users list
docker compose exec ghostscale headscale users create <name>

# Node management
docker compose exec ghostscale headscale nodes list
docker compose exec ghostscale headscale nodes delete -i <id>

# Restart
docker compose restart

# Stop
docker compose down

# Regenerate certificates
./setup.sh --new
```

## Configuration

Settings in `.env` (created by setup.sh):

| Variable | Default | Description |
|----------|---------|-------------|
| `DOMAIN` | - | Full VPN domain (e.g., vpn.example.com) |
| `NAMECHEAP_API_KEY` | - | Namecheap API key |
| `PORT` | 1114 | Headscale port |
| `CHECK_INTERVAL` | 300 | IP monitor interval (seconds) |
| `DYNDNS_INTERVAL` | 5 | DNS update interval (minutes) |

## How IP Changes Are Handled

When your public IP changes:
1. The DNS updater detects it and updates Namecheap via API
2. DNS propagates (usually seconds)
3. Clients automatically reconnect via the domain

If you have a static IP (or run on a VPS), the DNS updater is optional.

## Use Cases

- **Remote access** - Access home servers from anywhere
- **Secure public WiFi** - Route traffic through your home network
- **Multi-location** - Connect home, office, and cloud into one network
- **Self-hosted Tailscale** - Full control, no third-party dependencies

## FAQ

**Do I need a static IP?**
No. The DNS updater automatically updates your DNS record when your IP changes.

**Can I use a different DNS provider?**
Currently Namecheap only. For other providers, modify `scripts/dyndns.sh` and the acme.sh DNS plugin in `setup.sh`.

**Is the DNS updater required?**
Only if your public IP changes. If you have a static IP or a VPS, you can disable the `dyndns` service in `docker-compose.yml`.

**How do I renew certificates?**
acme.sh handles automatic renewal every 90 days.

**What if my home internet is down?**
Devices can't connect to the Headscale server. For high availability, run on a VPS.

## Files

```
ghostscale/
├── setup.sh              # Setup script
├── docker-compose.yml    # Services
├── .env                  # Config (generated)
├── config/
│   ├── config.yaml.template
│   └── acl.yaml
├── scripts/
│   ├── dyndns.sh
│   └── ip-monitor.sh
└── data/                 # Headscale data
```

## Troubleshooting

**Certificate generation fails**
- Verify your IP is whitelisted in Namecheap API settings
- Wait for DNS propagation and retry

**Clients can't connect**
- Check port forwarding (1114)
- Verify DNS: `dig your-domain.com`
- Check logs: `docker compose logs ghostscale`

**macOS Tailscale CLI doesn't work**
Use the defaults command to set the control URL, then restart the Tailscale app.
