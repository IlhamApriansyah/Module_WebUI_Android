#!/system/bin/sh

echo "Content-Type: application/json"
echo "Access-Control-Allow-Origin: *"
echo ""

BB="/data/adb/ksu/bin/busybox"
MODDIR="/data/adb/modules/modem_webui"
CONF="$MODDIR/config.env"

if [ ! -f "$CONF" ]; then
    cat << 'EOF' > "$CONF"
WEB_USER="default"
WEB_PASS="default"
HS_SSID="AndroidModem"
HS_PASS="12345678"
HS_BAND="2"
AT_PORT="auto"
EOF
fi

. "$CONF"

urldecode() {
    "$BB" httpd -d "$1" 2>/dev/null || echo "$1" | sed 's/+/ /g;s/%20/ /g'
}

json_escape() {
    echo "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr -d '\r\n'
}

get_param() {
    RAW=$(echo "$QUERY_STRING" | tr '&' '\n' | grep "^$1=" | head -n1 | cut -d'=' -f2-)
    urldecode "$RAW"
}

save_config() {
    cat << EOF > "$CONF"
WEB_USER="$WEB_USER"
WEB_PASS="$WEB_PASS"
HS_SSID="$HS_SSID"
HS_PASS="$HS_PASS"
HS_BAND="$HS_BAND"
AT_PORT="$AT_PORT"
EOF
}

# Konversi KB → human readable
format_size() {
    FS_KB=${1:-0}
    case "$FS_KB" in
        ''|*[!0-9]*) echo "-"; return ;;
    esac
    [ "$FS_KB" -le 0 ] && { echo "-"; return; }
    if [ "$FS_KB" -ge 1048576 ]; then
        "$BB" awk "BEGIN {printf \"%.1f GB\", $FS_KB/1048576}"
    elif [ "$FS_KB" -ge 1024 ]; then
        "$BB" awk "BEGIN {printf \"%.0f MB\", $FS_KB/1024}"
    else
        echo "${FS_KB} KB"
    fi
}

ACTION=$(get_param "action")
USER=$(get_param "user")
PASS=$(get_param "pass")

# Login tidak wajib username
if [ "$ACTION" != "login" ]; then
    if [ "$USER" != "$WEB_USER" ] || [ "$PASS" != "$WEB_PASS" ]; then
        echo '{"status":"error","msg":"Sesi tidak valid. Silakan login ulang."}'
        exit 0
    fi
fi

detect_qc_port() {
    if [ "$AT_PORT" != "auto" ] && [ -e "$AT_PORT" ]; then
        echo "$AT_PORT"
        return
    fi
    for p in /dev/smd7 /dev/smd11 /dev/smd8 /dev/at_mdm0; do
        if [ -e "$p" ]; then
            echo "$p"
            return
        fi
    done
    echo ""
}

case "$ACTION" in
    login)
        if [ -z "$PASS" ]; then
            echo '{"status":"error","msg":"Password wajib diisi"}'
            exit 0
        fi
        if [ "$PASS" != "$WEB_PASS" ]; then
            echo '{"status":"error","msg":"Password salah!"}'
            exit 0
        fi
        echo "{\"status\":\"ok\",\"msg\":\"Login berhasil\",\"user\":\"$(json_escape "$WEB_USER")\"}"
        ;;

    change_auth)
        NEW_USER=$(get_param "new_user")
        NEW_PASS=$(get_param "new_pass")
        [ -z "$NEW_USER" ] && NEW_USER="$WEB_USER"
        if [ -z "$NEW_PASS" ]; then
            echo '{"status":"error","msg":"Password baru tidak boleh kosong"}'
            exit 0
        fi
        WEB_USER="$NEW_USER"
        WEB_PASS="$NEW_PASS"
        save_config
        echo "{\"status\":\"ok\",\"msg\":\"Kredensial berhasil diperbarui\",\"user\":\"$(json_escape "$WEB_USER")\"}"
        ;;

    debug)
        echo "{\"status\":\"ok\",\"bb\":\"$BB\",\"bb_exists\":$([ -x "$BB" ] && echo true || echo false),\"stat_r\":$([ -r /proc/stat ] && echo true || echo false),\"meminfo_r\":$([ -r /proc/meminfo ] && echo true || echo false),\"arp_r\":$([ -r /proc/net/arp ] && echo true || echo false),\"arp_lines\":\"$(wc -l < /proc/net/arp 2>/dev/null || echo 0)\",\"battery_dirs\":\"$(ls /sys/class/power_supply/ 2>/dev/null | tr '\n' ',' || echo none)\",\"df_out\":\"$(df -k /data 2>&1 | tr '\n' '|' | cut -c1-300)\",\"uname\":\"$(uname -a 2>&1 | cut -c1-200)\"}"
        ;;

    device_info)
        # --- CPU sample 1 (natural delay oleh kerja lain di bawah) ---
        set -- $("$BB" awk 'NR==1 {t=0; for(i=2;i<=9;i++) t+=$i; print t, $5+$6; exit}' /proc/stat 2>/dev/null)
        CPU_T1=${1:-0}
        CPU_I1=${2:-0}

        # --- Identitas ---
        MKT_NAME=$(getprop ro.product.marketname)
        [ -z "$MKT_NAME" ] && MKT_NAME=$(getprop ro.product.model)
        [ -z "$MKT_NAME" ] && MKT_NAME=$(getprop ro.product.device)
        [ -z "$MKT_NAME" ] && MKT_NAME="Android Device"

        PLATFORM=$(getprop ro.board.platform)
        [ -z "$PLATFORM" ] && PLATFORM=$(getprop ro.hardware)
        [ -z "$PLATFORM" ] && PLATFORM="unknown"

        ANDROID_VER=$(getprop ro.build.version.release)
        [ -z "$ANDROID_VER" ] && ANDROID_VER="?"

        # --- Baterai ---
        BAT_CAP="-"
        for cp in /sys/class/power_supply/battery/capacity \
                  /sys/class/power_supply/bms/capacity \
                  /sys/class/power_supply/main/capacity ; do
            if [ -r "$cp" ]; then
                V=$("$BB" cat "$cp" 2>/dev/null | "$BB" head -n1 | "$BB" tr -d '[:space:]')
                case "$V" in
                    ''|*[!0-9]*) ;;
                    *) BAT_CAP="$V"; break ;;
                esac
            fi
        done

        # --- Suhu ---
        BAT_TEMP="-"
        for tp in /sys/class/power_supply/battery/temp \
                  /sys/class/power_supply/bms/temp \
                  /sys/class/power_supply/main/temp ; do
            if [ -r "$tp" ]; then
                RAW=$("$BB" cat "$tp" 2>/dev/null | "$BB" head -n1 | "$BB" tr -d '[:space:]')
                case "$RAW" in
                    ''|*[!0-9-]*) ;;
                    *)
                        BAT_TEMP=$("$BB" awk "BEGIN {printf \"%.1f\", $RAW/10}")
                        break
                        ;;
                esac
            fi
        done

        # --- Model CPU ---
        CPU_MODEL=$(getprop ro.soc.model)
        [ -z "$CPU_MODEL" ] && CPU_MODEL=$(getprop ro.board.platform)
        [ -z "$CPU_MODEL" ] && CPU_MODEL=$(getprop ro.hardware)
        if [ -z "$CPU_MODEL" ] && [ -r /proc/cpuinfo ]; then
            CPU_MODEL=$("$BB" awk -F':' '/^[Hh]ardware/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2; exit}' /proc/cpuinfo 2>/dev/null)
        fi
        [ -z "$CPU_MODEL" ] && CPU_MODEL="Tidak diketahui"

        # --- RAM ---
        MEM_TOTAL_KB=$("$BB" awk '/^MemTotal:/ {print $2; exit}' /proc/meminfo 2>/dev/null)
        MEM_AVAIL_KB=$("$BB" awk '/^MemAvailable:/ {print $2; exit}' /proc/meminfo 2>/dev/null)
        if [ -z "$MEM_AVAIL_KB" ]; then
            MEM_FREE=$("$BB" awk '/^MemFree:/ {print $2; exit}' /proc/meminfo 2>/dev/null)
            MEM_BUF=$("$BB" awk '/^Buffers:/ {print $2; exit}' /proc/meminfo 2>/dev/null)
            MEM_CACHE=$("$BB" awk '/^Cached:/ {print $2; exit}' /proc/meminfo 2>/dev/null)
            MEM_AVAIL_KB=$(( ${MEM_FREE:-0} + ${MEM_BUF:-0} + ${MEM_CACHE:-0} ))
        fi
        MEM_TOTAL_KB=${MEM_TOTAL_KB:-0}
        MEM_AVAIL_KB=${MEM_AVAIL_KB:-0}
        MEM_USED_KB=$((MEM_TOTAL_KB - MEM_AVAIL_KB))
        [ "$MEM_USED_KB" -lt 0 ] && MEM_USED_KB=0
        MEM_PERCENT=0
        [ "$MEM_TOTAL_KB" -gt 0 ] && MEM_PERCENT=$((MEM_USED_KB * 100 / MEM_TOTAL_KB))
        MEM_TOTAL_STR=$(format_size "$MEM_TOTAL_KB")
        MEM_USED_STR=$(format_size "$MEM_USED_KB")

        # --- Storage ---
        STORAGE_TOTAL_KB=0
        STORAGE_USED_KB=0
        STORAGE_LINE=$("$BB" df -k /data 2>/dev/null | "$BB" tail -n1)
        if [ -n "$STORAGE_LINE" ]; then
            STORAGE_TOTAL_KB=$("$BB" echo "$STORAGE_LINE" | "$BB" awk '{print $2}')
            STORAGE_USED_KB=$("$BB" echo "$STORAGE_LINE" | "$BB" awk '{print $3}')
            case "$STORAGE_TOTAL_KB" in ''|*[!0-9]*) STORAGE_TOTAL_KB=0 ;; esac
            case "$STORAGE_USED_KB" in ''|*[!0-9]*) STORAGE_USED_KB=0 ;; esac
        fi
        STORAGE_PERCENT=0
        [ "$STORAGE_TOTAL_KB" -gt 0 ] && STORAGE_PERCENT=$((STORAGE_USED_KB * 100 / STORAGE_TOTAL_KB))
        STORAGE_TOTAL_STR=$(format_size "$STORAGE_TOTAL_KB")
        STORAGE_USED_STR=$(format_size "$STORAGE_USED_KB")

        # --- IPs ---
        IPS=""
        for iface in ap0 swlan0 wlan0 rndis0 eth0; do
            IP_FOUND=$(ip -4 addr show "$iface" 2>/dev/null | "$BB" grep -oE 'inet [0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | "$BB" awk '{print $2}' | "$BB" head -n1)
            [ -z "$IP_FOUND" ] && continue
            [ -n "$IPS" ] && IPS="$IPS, "
            IPS="${IPS}${iface}: ${IP_FOUND}"
        done
        [ -z "$IPS" ] && IPS="Tidak ada IP lokal aktif"

        # --- Gabungkan lease DHCP (untuk hostname) ---
        LEASE_DATA=""
        for lf in \
            /data/misc/apexdata/com.android.tethering/misc/softap/hostapd.leases \
            /data/misc/wifi/hostapd.leases \
            /data/misc/softap/hostapd.leases \
            /data/misc/dhcp/dnsmasq.leases \
            /data/misc/ethernet/dhcpd.leases \
            /data/vendor/tethering/dnsmasq.leases ; do
            if [ -f "$lf" ] && [ -r "$lf" ] && [ -s "$lf" ]; then
                LEASE_DATA="${LEASE_DATA}$("$BB" cat "$lf" 2>/dev/null)
"
            fi
        done

        # --- Clients dari /proc/net/arp (reliable di semua ROM) ---
        CLIENTS_JSON=""
        SEEN_MACS="|"
        OLD_IFS="$IFS"
        IFS='
'
        for line in $("$BB" cat /proc/net/arp 2>/dev/null); do
            case "$line" in
                "IP address"*) continue ;;
            esac
            C_IP=$("$BB" echo "$line" | "$BB" awk '{print $1}')
            C_MAC=$("$BB" echo "$line" | "$BB" awk '{print $4}')
            C_DEV=$("$BB" echo "$line" | "$BB" awk '{print $6}')
            [ -z "$C_IP" ] && continue
            [ -z "$C_MAC" ] && continue
            [ "$C_MAC" = "00:00:00:00:00:00" ] && continue
            case "$C_DEV" in
                ap*|swlan*|wlan*|rndis*|eth*|softap*) ;;
                *) continue ;;
            esac
            MAC_LC=$("$BB" echo "$C_MAC" | "$BB" tr 'A-F' 'a-f')
            case "$SEEN_MACS" in *"|$MAC_LC|"*) continue ;; esac
            SEEN_MACS="${SEEN_MACS}${MAC_LC}|"

            C_HOST=""
            if [ -n "$LEASE_DATA" ]; then
                MAC_NOSEP=$("$BB" echo "$MAC_LC" | "$BB" tr -d ':-')
                L=$("$BB" echo "$LEASE_DATA" | "$BB" grep -i "$MAC_LC" | "$BB" head -n1)
                [ -z "$L" ] && L=$("$BB" echo "$LEASE_DATA" | "$BB" grep -i "$MAC_NOSEP" | "$BB" head -n1)
                if [ -n "$L" ]; then
                    C_HOST=$("$BB" echo "$L" | "$BB" awk '{print $4}')
                    if [ "$C_HOST" = "*" ] || [ "$C_HOST" = "-" ]; then
                        C_HOST=""
                    fi
                fi
            fi

            C_HOST_IS_MAC=false
            if [ -z "$C_HOST" ]; then
                SHORT=$("$BB" echo "$C_MAC" | "$BB" awk -F: '{print $4$5$6}')
                C_HOST="Device-${SHORT}"
                C_HOST_IS_MAC=true
            fi

            [ -n "$CLIENTS_JSON" ] && CLIENTS_JSON="${CLIENTS_JSON},"
            CLIENTS_JSON="${CLIENTS_JSON}{\"ip\":\"$(json_escape "$C_IP")\",\"mac\":\"$(json_escape "$C_MAC")\",\"iface\":\"$(json_escape "$C_DEV")\",\"state\":\"REACHABLE\",\"hostname\":\"$(json_escape "$C_HOST")\",\"hostname_is_mac\":$C_HOST_IS_MAC}"
        done
        IFS="$OLD_IFS"

        # --- CPU sample 2 (delta waktu sudah terbentuk dari kerja di atas) ---
        set -- $("$BB" awk 'NR==1 {t=0; for(i=2;i<=9;i++) t+=$i; print t, $5+$6; exit}' /proc/stat 2>/dev/null)
        CPU_T2=${1:-0}
        CPU_I2=${2:-0}
        CPU_USAGE=0
        DT=$((CPU_T2 - CPU_T1))
        DI=$((CPU_I2 - CPU_I1))
        if [ "$DT" -gt 0 ]; then
            CPU_USAGE=$(( (DT - DI) * 100 / DT ))
            [ "$CPU_USAGE" -lt 0 ] && CPU_USAGE=0
            [ "$CPU_USAGE" -gt 100 ] && CPU_USAGE=100
        fi

        echo "{\"status\":\"ok\",\"model\":\"$(json_escape "$MKT_NAME")\",\"platform\":\"$(json_escape "$PLATFORM")\",\"android\":\"$(json_escape "$ANDROID_VER")\",\"battery\":\"$BAT_CAP\",\"temp\":\"$BAT_TEMP\",\"cpu_model\":\"$(json_escape "$CPU_MODEL")\",\"cpu_usage\":$CPU_USAGE,\"ram_total\":\"$MEM_TOTAL_STR\",\"ram_used\":\"$MEM_USED_STR\",\"ram_percent\":$MEM_PERCENT,\"storage_total\":\"$STORAGE_TOTAL_STR\",\"storage_used\":\"$STORAGE_USED_STR\",\"storage_percent\":$STORAGE_PERCENT,\"ips\":\"$(json_escape "$IPS")\",\"hs_ssid\":\"$(json_escape "$HS_SSID")\",\"hs_pass\":\"$(json_escape "$HS_PASS")\",\"hs_band\":\"$HS_BAND\",\"clients\":[$CLIENTS_JSON]}"
        ;;

    hotspot_config)
        NEW_SSID=$(get_param "ssid")
        NEW_PASS=$(get_param "hspass")
        NEW_BAND=$(get_param "band")
        if [ -z "$NEW_SSID" ] || [ ${#NEW_PASS} -lt 8 ]; then
            echo '{"status":"error","msg":"Nama hotspot wajib diisi & password minimal 8 karakter"}'
            exit 0
        fi
        HS_SSID="$NEW_SSID"
        HS_PASS="$NEW_PASS"
        [ -n "$NEW_BAND" ] && HS_BAND="$NEW_BAND"
        save_config
        cmd wifi stop-softap >/dev/null 2>&1
        sleep 1
        cmd wifi start-softap "$HS_SSID" wpa2 "$HS_PASS" -b "$HS_BAND" >/dev/null 2>&1 || \
        cmd wifi start-softap "$HS_SSID" wpa2 "$HS_PASS" >/dev/null 2>&1
        BAND_LABEL="2.4 GHz"
        [ "$HS_BAND" = "5" ] && BAND_LABEL="5 GHz"
        echo "{\"status\":\"ok\",\"msg\":\"Hotspot '$HS_SSID' ($BAND_LABEL) diterapkan & dinyalakan\"}"
        ;;

    hotspot_toggle)
        STATE=$(get_param "val")
        if [ "$STATE" = "on" ]; then
            cmd wifi stop-softap >/dev/null 2>&1
            sleep 1
            cmd wifi start-softap "$HS_SSID" wpa2 "$HS_PASS" -b "$HS_BAND" >/dev/null 2>&1 || \
            cmd wifi start-softap "$HS_SSID" wpa2 "$HS_PASS" >/dev/null 2>&1
            echo "{\"status\":\"ok\",\"msg\":\"Hotspot '$HS_SSID' dinyalakan\"}"
        else
            cmd wifi stop-softap >/dev/null 2>&1
            echo '{"status":"ok","msg":"Hotspot dimatikan"}'
        fi
        ;;

    network_mode)
        VAL=$(get_param "val")
        case "$VAL" in
            lte_only)
                cmd phone set-allowed-network-types-for-users -s 0 4096 >/dev/null 2>&1
                settings put global preferred_network_mode 11
                MSG="Mode dikunci ke 4G LTE Only"
                ;;
            3g_4g)
                cmd phone set-allowed-network-types-for-users -s 0 20480 >/dev/null 2>&1
                settings put global preferred_network_mode 9
                MSG="Mode diatur ke 3G / 4G"
                ;;
            auto)
                cmd phone set-allowed-network-types-for-users -s 0 544768 >/dev/null 2>&1
                settings put global preferred_network_mode 26
                MSG="Mode diatur ke Otomatis (5G/4G/3G)"
                ;;
        esac
        echo "{\"status\":\"ok\",\"msg\":\"$MSG\"}"
        ;;

    band_qualcomm)
        BANDS=$(get_param "val")
        PORT=$(detect_qc_port)
        if [ -z "$PORT" ]; then
            echo '{"status":"error","msg":"Port AT Qualcomm tidak ditemukan"}'
            exit 0
        fi
        MASK_DEC=0
        QC_LIST=""
        for b in $(echo "$BANDS" | tr ',' ' '); do
            case "$b" in
                B1)  MASK_DEC=$((MASK_DEC + 1));   QC_LIST="${QC_LIST:+$QC_LIST,}18" ;;
                B3)  MASK_DEC=$((MASK_DEC + 4));   QC_LIST="${QC_LIST:+$QC_LIST,}20" ;;
                B5)  MASK_DEC=$((MASK_DEC + 16));  QC_LIST="${QC_LIST:+$QC_LIST,}22" ;;
                B8)  MASK_DEC=$((MASK_DEC + 128)); QC_LIST="${QC_LIST:+$QC_LIST,}25" ;;
                B40) MASK_DEC=$((MASK_DEC + 549755813888)); QC_LIST="${QC_LIST:+$QC_LIST,}46" ;;
                ALL) MASK_DEC=549755814037; QC_LIST="18,20,22,25,46"; break ;;
            esac
        done
        HEX_MASK=$(printf "%X" "$MASK_DEC" 2>/dev/null)
        printf "AT\$QCBANDPREF=1,\"%s\"\r\n" "$QC_LIST" > "$PORT"
        sleep 0.3
        printf "AT+QNWPREFCFG=\"lte_band\",%s\r\n" "$HEX_MASK" > "$PORT"
        cmd connectivity airplane-mode enable >/dev/null 2>&1
        sleep 1.5
        cmd connectivity airplane-mode disable >/dev/null 2>&1
        echo "{\"status\":\"ok\",\"msg\":\"Band Qualcomm ($BANDS) dikirim ke $PORT (Mask: 0x$HEX_MASK)\"}"
        ;;

    *)
        echo '{"status":"error","msg":"Endpoint API tidak dikenal"}'
        ;;
esac