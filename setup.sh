#!/usr/bin/env bash
set -euo pipefail

BASE_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$BASE_DIR"

# Parse arguments
FORCE_NEW=false
DRY_RUN=false
while [[ $# -gt 0 ]]; do
  case $1 in
    --new) FORCE_NEW=true; shift ;;
    --dry-run) DRY_RUN=true; shift ;;
    *) echo "Unknown option: $1"; exit 1 ;;
  esac
done

if [ "$DRY_RUN" = true ]; then
  echo "=========================================="
  echo "  Ghostscale - DRY RUN (no changes)"
  echo "=========================================="
else
  echo "=========================================="
  echo "  Ghostscale - Self-hosted VPN Setup"
  echo "=========================================="
fi
echo ""

CONFIG_FILE="$BASE_DIR/.env"

# Load existing config if present
if [ -f "$CONFIG_FILE" ]; then
  echo "Found existing config: $CONFIG_FILE"
  source "$CONFIG_FILE"
  echo ""
  printf "Use existing config? [Y/n]: "
  read -r USE_EXISTING
  if [[ "$USE_EXISTING" == "n" || "$USE_EXISTING" == "N" ]]; then
    unset DOMAIN NAMECHEAP_USERNAME NAMECHEAP_API_KEY PORT CERTS_DIR CHECK_INTERVAL DYNDNS_INTERVAL
  fi
  echo ""
fi

# Prompt for all values
echo "Enter configuration (press Enter to keep default):"
echo ""

printf "Domain (e.g., vpn.example.com)${DOMAIN:+ [$DOMAIN]}: "
read -r INPUT
DOMAIN="${INPUT:-${DOMAIN:-}}"

printf "Namecheap username${NAMECHEAP_USERNAME:+ [$NAMECHEAP_USERNAME]}: "
read -r INPUT
NAMECHEAP_USERNAME="${INPUT:-${NAMECHEAP_USERNAME:-}}"

printf "Namecheap API key${NAMECHEAP_API_KEY:+ [****]}: "
read -r INPUT
NAMECHEAP_API_KEY="${INPUT:-${NAMECHEAP_API_KEY:-}}"

printf "Port [${PORT:-1114}]: "
read -r INPUT
PORT="${INPUT:-${PORT:-1114}}"

printf "Certificate directory [${CERTS_DIR:-$HOME/.ghostscale/certs}]: "
read -r INPUT
CERTS_DIR="${INPUT:-${CERTS_DIR:-$HOME/.ghostscale/certs}}"

printf "IP check interval in seconds [${CHECK_INTERVAL:-300}]: "
read -r INPUT
CHECK_INTERVAL="${INPUT:-${CHECK_INTERVAL:-300}}"

printf "DNS update interval in minutes [${DYNDNS_INTERVAL:-5}]: "
read -r INPUT
DYNDNS_INTERVAL="${INPUT:-${DYNDNS_INTERVAL:-5}}"

# Validate required fields
if [ -z "$DOMAIN" ] || [ -z "$NAMECHEAP_USERNAME" ] || [ -z "$NAMECHEAP_API_KEY" ]; then
  echo ""
  echo "Error: Domain, Namecheap username, and API key are required."
  exit 1
fi

# Extract host and base domain from full domain
HOST="${DOMAIN%%.*}"
BASE_DOMAIN="${DOMAIN#*.}"

# Extract SLD and TLD from base domain (e.g., example.com -> SLD=example, TLD=com)
SLD="${BASE_DOMAIN%%.*}"
TLD="${BASE_DOMAIN#*.}"

# Get public IP
echo ""
echo "Fetching public IP..."
PUBLIC_IP=$(curl -s ifconfig.me)
echo "Your public IP: $PUBLIC_IP"
echo ""

echo "Configuration summary:"
echo "  Domain:       $DOMAIN"
echo "  Host:         $HOST"
echo "  Base domain:  $BASE_DOMAIN (SLD=$SLD, TLD=$TLD)"
echo "  Port:         $PORT"
echo "  Certs:        $CERTS_DIR"
echo "  IP check:     every ${CHECK_INTERVAL}s"
echo "  DNS update:   every ${DYNDNS_INTERVAL}m"
echo ""

# Namecheap API base URL
NC_API="https://api.namecheap.com/xml.response"

# Function to call Namecheap API
nc_api_call() {
  local command="$1"
  shift
  curl -s "${NC_API}?ApiUser=${NAMECHEAP_USERNAME}&ApiKey=${NAMECHEAP_API_KEY}&UserName=${NAMECHEAP_USERNAME}&ClientIp=${PUBLIC_IP}&Command=${command}$@"
}

# Fetch and display existing DNS records
echo "Fetching existing DNS records..."
echo ""

HOSTS_XML=$(nc_api_call "namecheap.domains.dns.getHosts" "&SLD=${SLD}&TLD=${TLD}")

if echo "$HOSTS_XML" | grep -q 'Status="ERROR"'; then
  echo "ERROR: Could not fetch DNS records"
  echo ""
  ERROR_MSG=$(echo "$HOSTS_XML" | grep -o '<Error[^>]*>[^<]*</Error>' | sed 's/<[^>]*>//g')
  echo "Reason: $ERROR_MSG"
  echo ""
  echo "Check:"
  echo "  - API key is valid"
  echo "  - Public IP ($PUBLIC_IP) is whitelisted in Namecheap API settings"
  exit 1
fi

echo "Current DNS records for $BASE_DOMAIN:"
echo "----------------------------------------"

RECORD_COUNT=0
FOUND_TARGET=false
while IFS= read -r line; do
  rec_host=$(echo "$line" | grep -o 'Name="[^"]*"' | cut -d'"' -f2)
  rec_type=$(echo "$line" | grep -o 'Type="[^"]*"' | cut -d'"' -f2)
  rec_addr=$(echo "$line" | grep -o 'Address="[^"]*"' | cut -d'"' -f2)
  rec_ttl=$(echo "$line" | grep -o 'TTL="[^"]*"' | cut -d'"' -f2)
  
  [ -z "$rec_host" ] || [ -z "$rec_type" ] && continue
  
  RECORD_COUNT=$((RECORD_COUNT + 1))
  
  # Mark if this is our target
  MARKER=""
  if [ "$rec_host" = "$HOST" ] && [ "$rec_type" = "A" ]; then
    MARKER=" <-- WILL UPDATE"
    FOUND_TARGET=true
  fi
  
  printf "  %-20s %-8s %-30s TTL=%-6s%s\n" "$rec_host" "$rec_type" "$rec_addr" "$rec_ttl" "$MARKER"
done < <(echo "$HOSTS_XML" | grep -o '<host[^>]*>' || true)

if [ $RECORD_COUNT -eq 0 ]; then
  echo "  (no records found)"
fi

echo "----------------------------------------"
echo ""

if [ "$FOUND_TARGET" = true ]; then
  echo "Action: UPDATE existing '$HOST' A record -> $PUBLIC_IP"
else
  echo "Action: CREATE new '$HOST' A record -> $PUBLIC_IP"
fi
echo "All other records will be PRESERVED"
echo ""

# If dry run, stop here
if [ "$DRY_RUN" = true ]; then
  echo "=========================================="
  echo "  DRY RUN COMPLETE"
  echo "=========================================="
  echo ""
  echo "No changes were made. Run without --dry-run to proceed."
  echo ""
  exit 0
fi

printf "Continue with setup? [Y/n]: "
read -r CONFIRM
if [[ "$CONFIRM" == "n" || "$CONFIRM" == "N" ]]; then
  echo "Aborted."
  exit 0
fi

# Create directories
mkdir -p "$CERTS_DIR"
mkdir -p "$BASE_DIR/data"

# Save config
cat > "$CONFIG_FILE" <<EOF
# Ghostscale Configuration
# Generated by setup.sh

DOMAIN=$DOMAIN
NAMECHEAP_USERNAME=$NAMECHEAP_USERNAME
NAMECHEAP_API_KEY=$NAMECHEAP_API_KEY
PORT=$PORT
CERTS_DIR=$CERTS_DIR
CHECK_INTERVAL=$CHECK_INTERVAL
DYNDNS_INTERVAL=$DYNDNS_INTERVAL
HOST=$HOST
BASE_DOMAIN=$BASE_DOMAIN
SLD=$SLD
TLD=$TLD
EOF

echo ""
echo "Config saved to $CONFIG_FILE"

# Build DNS update params
echo ""
echo "Updating DNS record for $HOST.$BASE_DOMAIN -> $PUBLIC_IP"

EXISTING_PARAMS=""
HOST_NUM=1
while IFS= read -r line; do
  rec_host=$(echo "$line" | grep -o 'Name="[^"]*"' | cut -d'"' -f2)
  rec_type=$(echo "$line" | grep -o 'Type="[^"]*"' | cut -d'"' -f2)
  rec_addr=$(echo "$line" | grep -o 'Address="[^"]*"' | cut -d'"' -f2)
  rec_ttl=$(echo "$line" | grep -o 'TTL="[^"]*"' | cut -d'"' -f2)
  
  # Skip if this is our host (we'll add it fresh)
  if [ "$rec_host" = "$HOST" ] && [ "$rec_type" = "A" ]; then
    continue
  fi
  
  # Skip empty records
  if [ -z "$rec_host" ] || [ -z "$rec_type" ]; then
    continue
  fi
  
  EXISTING_PARAMS="${EXISTING_PARAMS}&HostName${HOST_NUM}=${rec_host}&RecordType${HOST_NUM}=${rec_type}&Address${HOST_NUM}=${rec_addr}&TTL${HOST_NUM}=${rec_ttl:-1800}"
  HOST_NUM=$((HOST_NUM + 1))
done < <(echo "$HOSTS_XML" | grep -o '<host[^>]*>' || true)

# Add our A record
EXISTING_PARAMS="${EXISTING_PARAMS}&HostName${HOST_NUM}=${HOST}&RecordType${HOST_NUM}=A&Address${HOST_NUM}=${PUBLIC_IP}&TTL${HOST_NUM}=300"

# Set the hosts
SET_RESULT=$(nc_api_call "namecheap.domains.dns.setHosts" "&SLD=${SLD}&TLD=${TLD}${EXISTING_PARAMS}")

if echo "$SET_RESULT" | grep -q 'Status="OK"'; then
  echo "DNS record created/updated: $HOST.$BASE_DOMAIN -> $PUBLIC_IP"
else
  echo "Warning: Could not update DNS record"
  echo "You may need to create it manually in Namecheap dashboard"
  echo ""
  ERROR_MSG=$(echo "$SET_RESULT" | grep -o '<Error[^>]*>[^<]*</Error>' | sed 's/<[^>]*>//g')
  echo "Reason: $ERROR_MSG"
fi

# Certificate setup
echo ""
if [ "$FORCE_NEW" = false ] && [ -f "$CERTS_DIR/cert.pem" ] && [ -f "$CERTS_DIR/key.pem" ]; then
  echo "Certificates already exist at $CERTS_DIR"
  echo "(Use './setup.sh --new' to regenerate)"
else
  if [ "$FORCE_NEW" = true ]; then
    echo "Regenerating certificates..."
  else
    echo "Generating certificates..."
  fi
  
  # Install acme.sh if needed
  if [ ! -f "$HOME/.acme.sh/acme.sh" ]; then
    echo "Installing acme.sh..."
    curl -s https://get.acme.sh | sh -s email=admin@$BASE_DOMAIN
    source "$HOME/.acme.sh/acme.sh.env" 2>/dev/null || true
  fi
  
  export NAMECHEAP_API_KEY="$NAMECHEAP_API_KEY"
  export NAMECHEAP_USERNAME="$NAMECHEAP_USERNAME"
  export NAMECHEAP_SOURCEIP="$PUBLIC_IP"
  
  echo "Requesting certificate from Let's Encrypt..."
  if [ "$FORCE_NEW" = true ]; then
    "$HOME/.acme.sh/acme.sh" --issue --force --dns dns_namecheap -d "$DOMAIN"
  else
    "$HOME/.acme.sh/acme.sh" --issue --dns dns_namecheap -d "$DOMAIN"
  fi

  # Find certificate directory
  if [ -d "$HOME/.acme.sh/${DOMAIN}_ecc" ]; then
    CERT_DIR="$HOME/.acme.sh/${DOMAIN}_ecc"
  else
    CERT_DIR="$HOME/.acme.sh/$DOMAIN"
  fi
  
  if [ -f "$CERT_DIR/$DOMAIN.cer" ] && [ -f "$CERT_DIR/$DOMAIN.key" ]; then
    echo "Certificate issued successfully"
    cp "$CERT_DIR/$DOMAIN.cer" "$CERTS_DIR/cert.pem"
    cp "$CERT_DIR/$DOMAIN.key" "$CERTS_DIR/key.pem"
    echo "Certificates installed to $CERTS_DIR"
  else
    echo "Failed to get certificate. Check:"
    echo "  - Public IP ($PUBLIC_IP) whitelisted in Namecheap API"
    echo "  - Valid API credentials"
    echo "  - DNS propagation (retry in a few minutes)"
    exit 1
  fi
fi

# Generate Headscale config
echo ""
echo "Generating Headscale configuration..."
sed -e "s|{{DOMAIN}}|$DOMAIN|g" \
    -e "s|{{PORT}}|$PORT|g" \
    "$BASE_DIR/config/config.yaml.template" > "$BASE_DIR/config/config.yaml"

# Start services
echo "Starting Ghostscale..."
docker compose up -d

echo ""
echo "=========================================="
echo "  Setup Complete"
echo "=========================================="
echo ""
echo "Ghostscale running at https://$DOMAIN:$PORT"
echo ""
echo "Port forwarding required:"
echo "  - $PORT (TCP) - Headscale"
echo "  - 50443 (TCP) - gRPC"
echo ""
echo "Connect a device:"
echo "  tailscale up --login-server=https://$DOMAIN:$PORT"
echo ""
echo "Commands:"
echo "  docker compose logs -f             # all logs"
echo "  docker compose logs -f ip-monitor  # IP status"
echo "  docker compose down                # stop"
echo ""
