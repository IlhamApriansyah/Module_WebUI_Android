#!/system/bin/sh

echo "Content-Type: application/json"
echo "Access-Control-Allow-Origin: *"
echo ""

BB="/data/adb/ksu/bin/busybox"
MODDIR="/data/adb/modules/modem_webui"
CONF="$MODDIR/config.env"

# Buat config default jika belum ada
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

ACTION=$(get_param "action")
USER=$(get_param "user")
PASS=$(get_param "pass")

# Validasi Login
if [ "$USER" != "$WEB_USER" ] || [ "$PASS" != "$WEB_PASS" ]; then
    echo '{"status":"error","msg":"Username atau Password salah!"}'
    exit 0
fi

# Auto-detect port AT Qualcomm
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
        echo '{"status":"ok","msg":"Login berhasil"}'
        ;;

    change_auth)
        NEW_USER=$(get_param "new_user")
        NEW_PASS=$(get_param "new_pass")
        if [ -z "$NEW_USER" ] || [ -z "$NEW_PASS" ]; then
            echo '{"status":"error","msg":"Username dan password baru tidak boleh kosong"}'
            exit 0
        fi
        WEB_USER="$NEW_USER"
        WEB_PASS="$NEW_PASS"
        save_config
        echo '{"status":"ok","msg":"Username & Password berhasil diperbarui"}'
        ;;

    device_info)
        MKT_NAME=$(getprop ro.product.marketname)
        [ -z "$MKT_NAME" ] && MKT_NAME=$(getprop ro.product.model)
        PLATFORM=$(getprop ro.board.platform)
        ANDROID_VER=$(getprop ro.build.version.release)
        BAT_CAP=$(cat /sys/class/power_supply/battery/capacity 2>/dev/null || echo "-")
        BAT_TEMP_RAW=$(cat /sys/class/power_supply/battery/temp 2>/dev/null || echo "0")
        BAT_TEMP=$(awk "BEGIN {printf \"%.1f\", $BAT_TEMP_RAW/10}")

        # Kumpulkan semua IP aktif (Hotspot ap0/swlan0, Wi-Fi wlan0, USB rndis0)
        IPS=""
        for iface in ap0 swlan0 wlan0 rndis0; do
            IP_FOUND=$(ip -4 addr show "$iface" 2>/dev/null | grep -oE 'inet [0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | awk '{print $2}' | head -n1)
            if [ -n "$IP_FOUND" ]; then
                [ -n "$IPS" ] && IPS="$IPS, "
                IPS="${IPS}${iface}: ${IP_FOUND}"
            fi
        done
        [ -z "$IPS" ] && IPS="Tidak ada IP lokal aktif"

        # Ambil daftar perangkat terhubung dari ip neigh & lease DHCP
        LEASE_FILE=""
        for lf in /data/misc/apexdata/com.android.tethering/misc/softap/hostapd.leases \
                  /data/misc/wifi/hostapd.leases \
                  /data/misc/dhcp/dnsmasq.leases; do
            [ -f "$lf" ] && LEASE_FILE="$lf" && break
        done

        CLIENTS_JSON=""
        TMP_NEIGH=$(ip -4 neigh show 2>/dev/null | grep -E "ap0|swlan0|wlan0|rndis0" | grep -v "FAILED")
        OLD_IFS="$IFS"
        IFS='
'
        for line in $TMP_NEIGH; do
            C_IP=$(echo "$line" | awk '{print $1}')
            C_DEV=$(echo "$line" | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1)}')
            C_MAC=$(echo "$line" | awk '{for(i=1;i<=NF;i++) if($i=="lladdr") print $(i+1)}')
            C_STATE=$(echo "$line" | awk '{print $NF}')
            [ -z "$C_MAC" ] && continue

            C_HOST="Perangkat Tanpa Nama"
            if [ -n "$LEASE_FILE" ]; then
                H_MATCH=$(grep -i "$C_MAC" "$LEASE_FILE" | awk '{print $4}' | head -n1)
                [ -n "$H_MATCH" ] && [ "$H_MATCH" != "*" ] && C_HOST="$H_MATCH"
            fi

            [ -n "$CLIENTS_JSON" ] && CLIENTS_JSON="${CLIENTS_JSON},"
            CLIENTS_JSON="${CLIENTS_JSON}{\"ip\":\"$(json_escape "$C_IP")\",\"mac\":\"$(json_escape "$C_MAC")\",\"iface\":\"$(json_escape "$C_DEV")\",\"state\":\"$(json_escape "$C_STATE")\",\"hostname\":\"$(json_escape "$C_HOST")\"}"
        done
        IFS="$OLD_IFS"

        echo "{\"status\":\"ok\",\"model\":\"$(json_escape "$MKT_NAME")\",\"platform\":\"$(json_escape "$PLATFORM")\",\"android\":\"$(json_escape "$ANDROID_VER")\",\"battery\":\"$BAT_CAP\",\"temp\":\"$BAT_TEMP\",\"ips\":\"$(json_escape "$IPS")\",\"hs_ssid\":\"$(json_escape "$HS_SSID")\",\"hs_pass\":\"$(json_escape "$HS_PASS")\",\"hs_band\":\"$HS_BAND\",\"clients\":[$CLIENTS_JSON]}"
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

        # Restart hotspot dengan konfigurasi & band baru (2 = 2.4GHz, 5 = 5GHz)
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
            echo '{"status":"error","msg":"Port AT Qualcomm (/dev/smd7 atau /dev/smd11) tidak ditemukan"}'
            exit 0
        fi

        # Hitung bitmask hex LTE untuk Qualcomm (B1=0x1, B3=0x4, B5=0x10, B8=0x80, B40=0x8000000000)
        # Sekaligus bangun daftar band format AT$QCBANDPREF Qualcomm
        MASK_DEC=0
        QC_LIST=""

        for b in $(echo "$BANDS" | tr ',' ' '); do
            case "$b" in
                B1)
                    MASK_DEC=$((MASK_DEC + 1))
                    QC_LIST="${QC_LIST:+$QC_LIST,}18"
                    ;;
                B3)
                    MASK_DEC=$((MASK_DEC + 4))
                    QC_LIST="${QC_LIST:+$QC_LIST,}20"
                    ;;
                B5)
                    MASK_DEC=$((MASK_DEC + 16))
                    QC_LIST="${QC_LIST:+$QC_LIST,}22"
                    ;;
                B8)
                    MASK_DEC=$((MASK_DEC + 128))
                    QC_LIST="${QC_LIST:+$QC_LIST,}25"
                    ;;
                B40)
                    # Bit 39 (2^39 = 549755813888)
                    MASK_DEC=$((MASK_DEC + 549755813888))
                    QC_LIST="${QC_LIST:+$QC_LIST,}46"
                    ;;
                ALL)
                    MASK_DEC=549755814037
                    QC_LIST="18,20,22,25,46"
                    break
                    ;;
            esac
        done

        HEX_MASK=$(printf "%X" "$MASK_DEC" 2>/dev/null)

        # Kirim perintah AT Qualcomm standar (QCBANDPREF & QNWPREFCFG)
        printf "AT\$QCBANDPREF=1,\"%s\"\r\n" "$QC_LIST" > "$PORT"
        sleep 0.3
        printf "AT+QNWPREFCFG=\"lte_band\",%s\r\n" "$HEX_MASK" > "$PORT"

        # Refresh radio singkat agar baseband Qualcomm langsung berpindah band
        cmd connectivity airplane-mode enable >/dev/null 2>&1
        sleep 1.5
        cmd connectivity airplane-mode disable >/dev/null 2>&1

        echo "{\"status\":\"ok\",\"msg\":\"Band Qualcomm ($BANDS) dikirim ke $PORT (Mask: 0x$HEX_MASK)\"}"
        ;;

    *)
        echo '{"status":"error","msg":"Endpoint API tidak dikenal"}'
        ;;
esac
