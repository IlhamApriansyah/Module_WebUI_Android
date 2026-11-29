#!/system/bin/sh
ui_print "- Mengatur struktur dan izin Modem WebUI..."
set_perm_recursive $MODPATH 0 0 0755 0644
set_perm $MODPATH/service.sh 0 0 0755
set_perm $MODPATH/webroot/cgi-bin/api.sh 0 0 0755
set_perm $MODPATH/config.env 0 0 0666
ui_print "- Selesai. Silakan reboot perangkat."
