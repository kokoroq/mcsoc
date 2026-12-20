# MCSOC scheduled backup dispatcher (managed by the mcsoc package)
#
# One static entry for ALL containers. It reads each container's backup slot
# from the MCSOC database and starts the backups that are due.
# To change a container's schedule use:  mcsoc set NAME backup enable|disable
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

*/10 * * * * root /opt/mcsoc/scripts/schedule_mcsoc.sh
