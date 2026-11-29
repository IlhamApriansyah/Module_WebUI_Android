#!/system/bin/sh
MODDIR=${0%/*}
BB="/data/adb/ksu/bin/busybox"

while [ "$(getprop sys.boot_completed)" != "1" ]; do
    sleep 2
done

# Pastikan port 80 tidak diblokir firewall tethering/Custom ROM
iptables -C INPUT -p tcp --dport 80 -j ACCEPT 2>/dev/null || \
iptables -I INPUT -p tcp --dport 80 -j ACCEPT 2>/dev/null

# Hentikan instance lama jika ada, lalu bind ke semua interface (0.0.0.0)
pkill -f "httpd -p 0.0.0.0:80" 2>/dev/null
"$BB" httpd -p 0.0.0.0:80 -h "$MODDIR/webroot"
