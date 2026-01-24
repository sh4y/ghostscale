#!/bin/sh
set -e

if [ -z "$DOMAIN" ] || [ -z "$CHECK_INTERVAL" ]; then
  echo "Error: DOMAIN and CHECK_INTERVAL required"
  exit 1
fi

echo "Starting IP monitor for $DOMAIN"
echo "Check interval: ${CHECK_INTERVAL}s"
echo ""

while true; do
  PUBLIC_IP=$(curl -s --max-time 10 ifconfig.me || echo "")
  DNS_IP=$(dig +short "$DOMAIN" @1.1.1.1 | tail -n1 || echo "")
  
  if [ -z "$PUBLIC_IP" ]; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] WARNING: Could not fetch public IP"
  elif [ -z "$DNS_IP" ]; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] WARNING: Could not resolve $DOMAIN"
  elif [ "$PUBLIC_IP" != "$DNS_IP" ]; then
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] MISMATCH: Public=$PUBLIC_IP DNS=$DNS_IP"
  else
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] OK: $DOMAIN -> $PUBLIC_IP"
  fi
  
  sleep "$CHECK_INTERVAL"
done
