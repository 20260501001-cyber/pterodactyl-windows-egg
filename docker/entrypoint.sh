#!/bin/bash
# Standard Pterodactyl entrypoint: expand {{VAR}} in STARTUP and run it.
cd /home/container || exit 1
export INTERNAL_IP=$(ip route get 1 2>/dev/null | awk '{print $(NF-2);exit}')
MODIFIED_STARTUP=$(echo -e "${STARTUP}" | sed -e 's/{{/${/g' -e 's/}}/}/g')
echo "container@pterodactyl~ ${MODIFIED_STARTUP}"
eval "exec ${MODIFIED_STARTUP}"
