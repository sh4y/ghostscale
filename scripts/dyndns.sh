#!/bin/sh
set -eu

# Required env vars
if [ -z "${NAMECHEAP_USERNAME:-}" ] || [ -z "${NAMECHEAP_API_KEY:-}" ] || [ -z "${SLD:-}" ] || [ -z "${TLD:-}" ] || [ -z "${HOST:-}" ]; then
  echo "Error: NAMECHEAP_USERNAME, NAMECHEAP_API_KEY, SLD, TLD, and HOST must be set"
  exit 1
fi

INTERVAL_MINUTES="${DYNDNS_INTERVAL:-5}"
NC_API="https://api.namecheap.com/xml.response"
LAST_IP=""

echo "Starting DNS updater for ${HOST}.${SLD}.${TLD}"
echo "Update interval: ${INTERVAL_MINUTES} minutes"
echo ""

while true; do
  # Get current public IP
  PUBLIC_IP=$(curl -s --max-time 10 ifconfig.me || echo "")
  
  if [ -z "$PUBLIC_IP" ]; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] Warning: Could not fetch public IP"
    sleep "$((INTERVAL_MINUTES * 60))"
    continue
  fi
  
  # Skip if IP hasn't changed
  if [ "$PUBLIC_IP" = "$LAST_IP" ]; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] IP unchanged: $PUBLIC_IP"
    sleep "$((INTERVAL_MINUTES * 60))"
    continue
  fi
  
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] IP changed: $LAST_IP -> $PUBLIC_IP"
  echo "Updating DNS..."
  
  # Get existing hosts
  HOSTS_XML=$(curl -s "${NC_API}?ApiUser=${NAMECHEAP_USERNAME}&ApiKey=${NAMECHEAP_API_KEY}&UserName=${NAMECHEAP_USERNAME}&ClientIp=${PUBLIC_IP}&Command=namecheap.domains.dns.getHosts&SLD=${SLD}&TLD=${TLD}")
  
  if echo "$HOSTS_XML" | grep -q 'Status="ERROR"'; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] Error fetching DNS records"
    sleep "$((INTERVAL_MINUTES * 60))"
    continue
  fi
  
  # Build params preserving existing records
  PARAMS=""
  HOST_NUM=1
  FOUND_HOST=false
  
  # Process existing records
  for rec in $(echo "$HOSTS_XML" | grep -o '<host[^>]*>' | tr ' ' '|'); do
    rec_host=$(echo "$rec" | grep -o 'Name="[^"]*"' | cut -d'"' -f2)
    rec_type=$(echo "$rec" | grep -o 'Type="[^"]*"' | cut -d'"' -f2)
    rec_addr=$(echo "$rec" | grep -o 'Address="[^"]*"' | cut -d'"' -f2)
    rec_ttl=$(echo "$rec" | grep -o 'TTL="[^"]*"' | cut -d'"' -f2)
    
    [ -z "$rec_host" ] || [ -z "$rec_type" ] && continue
    
    # Update our host's IP
    if [ "$rec_host" = "$HOST" ] && [ "$rec_type" = "A" ]; then
      rec_addr="$PUBLIC_IP"
      FOUND_HOST=true
    fi
    
    PARAMS="${PARAMS}&HostName${HOST_NUM}=${rec_host}&RecordType${HOST_NUM}=${rec_type}&Address${HOST_NUM}=${rec_addr}&TTL${HOST_NUM}=${rec_ttl:-1800}"
    HOST_NUM=$((HOST_NUM + 1))
  done
  
  # Add host if not found
  if [ "$FOUND_HOST" = "false" ]; then
    PARAMS="${PARAMS}&HostName${HOST_NUM}=${HOST}&RecordType${HOST_NUM}=A&Address${HOST_NUM}=${PUBLIC_IP}&TTL${HOST_NUM}=300"
  fi
  
  # Update DNS
  RESULT=$(curl -s "${NC_API}?ApiUser=${NAMECHEAP_USERNAME}&ApiKey=${NAMECHEAP_API_KEY}&UserName=${NAMECHEAP_USERNAME}&ClientIp=${PUBLIC_IP}&Command=namecheap.domains.dns.setHosts&SLD=${SLD}&TLD=${TLD}${PARAMS}")
  
  if echo "$RESULT" | grep -q 'Status="OK"'; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] DNS updated: ${HOST}.${SLD}.${TLD} -> $PUBLIC_IP"
    LAST_IP="$PUBLIC_IP"
  else
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] DNS update failed"
  fi
  
  sleep "$((INTERVAL_MINUTES * 60))"
done
