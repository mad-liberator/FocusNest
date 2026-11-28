#!/bin/sh
# Local backup: ./scripts/backup.sh  (copy the resulting file to a NAS / external disk)
mkdir -p backups
docker compose exec -T db pg_dump -U focus focusnest > backups/focusnest_$(date +%Y%m%d_%H%M%S).sql
echo "Backup done."
# Restore: docker compose exec -T db psql -U focus focusnest < backups/<file>.sql
