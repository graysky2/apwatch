#!/usr/bin/env bash
# usage: apwatch.sh [ip-or-hostname]
SSH_HOST="${1:-accesspoint.lan}"
TMPFILE="/tmp/ap.txt"

ssh root@"$SSH_HOST" '
    echo "###ETHERS###"
    cat /etc/ethers
    echo "###IWINFO###"
    iwinfo_out=$(iwinfo)
    printf "%s\n" "$iwinfo_out"
    printf "%s\n" "$iwinfo_out" | awk "/^phy[0-9]/ {print \$1}" | while read -r iface; do
        printf "###IFACE:%s###\n" "$iface"
        iwinfo "$iface" assoclist 2>/dev/null
        printf "###HOSTAPD:%s###\n" "$iface"
        ubus call "hostapd.$iface" get_clients 2>/dev/null
    done
' > "$TMPFILE"
# 255 = ssh itself failed; anything else is just the last remote command's status
if [ $? -eq 255 ]; then
    echo "Error: SSH connection to $SSH_HOST failed" >&2
    exit 1
fi

[ -t 1 ] && use_color=1 || use_color=0
ncolors=$(tput colors 2>/dev/null || echo 8)

awk -v USE_COLOR="$use_color" -v NCOLORS="$ncolors" '
BEGIN {
    if (USE_COLOR) {
        BOLD   = "\033[1m"
        DIM    = "\033[2m"
        RESET  = "\033[0m"
        if (NCOLORS + 0 >= 256) {
            RED    = "\033[38;5;196m"
            YELLOW = "\033[38;5;220m"
            LGREEN = "\033[38;5;142m"
            GREEN  = "\033[32m"
        } else {
            RED    = "\033[31m"
            YELLOW = "\033[33m"
            GREEN  = "\033[32m"
            LGREEN = GREEN
        }
    }
}

/^###ETHERS###$/ { section = "ethers"; next }
/^###IWINFO###$/ { section = "iwinfo"; cur_iface = ""; next }
/^###IFACE:/ {
    iface = $0
    sub(/^###IFACE:/, "", iface)
    sub(/###$/, "",    iface)
    section = "iface"
    cur = iface
    if (!(cur in seen)) {
        iface_order[++iface_count] = cur
        seen[cur] = 1
        station_count[cur] = 0
    }
    next
}

/^###HOSTAPD:/ {
    iface = $0
    sub(/^###HOSTAPD:/, "", iface)
    sub(/###$/,         "", iface)
    section = "hostapd"
    hcur = iface
    hcur_mac = ""
    next
}

section == "ethers" {
    if ($0 ~ /^[[:space:]]*#/ || NF < 2) next
    ethers[toupper($1)] = $2
}

section == "iwinfo" {
    if (/^phy[0-9]/) {
        cur_iface = $1
        s = $0
        if (match(s, /ESSID: "/)) {
            s = substr(s, RSTART + 8)   # skip past ESSID: "
            sub(/".*/, "", s)           # strip closing quote and tail
            essid[cur_iface] = (s == "" || s == "unknown") ? "" : s
        }
    } else if (cur_iface != "" && /GHz\)/) {
        s = $0
        if (match(s, /[0-9]+\.[0-9]+ GHz/)) {
            freq_str = substr(s, RSTART)
            sub(/ GHz.*/, "", freq_str)
            freq_num = freq_str + 0
        iface_band[cur_iface] = (freq_num < 3.0) ? "2.4GHz" : (freq_num < 5.9) ? "5GHz" : "6GHz"
        }
    }
}

section == "iface" && /^[0-9A-Fa-f][0-9A-Fa-f]:[0-9A-Fa-f][0-9A-Fa-f]:/ {
    mac  = toupper($1)
    rssi = $2 + 0
    s = $0
    sub(/.*\(SNR /, "", s)
    sub(/\).*/, "",    s)
    snr = s + 0
    n = ++station_count[cur]
    smac[cur,  n] = mac
    srssi[cur, n] = rssi
    ssnr[cur,  n] = snr
    stx[cur,   n] = 0
    cur_station    = n
}

section == "iface" && /^[[:space:]]+(RX|TX):/ && cur_station > 0 {
    s = $0
    is_tx = (s ~ /TX:/)
    sub(/.*[RT]X:[[:space:]]*/, "", s)
    sub(/[[:space:]]+[0-9]+ Pkts.*/, "", s)
    if (is_tx) { stx[cur, cur_station] = int(s + 0); stxm[cur, cur_station] = mcs_label(s) }
    else       { srx[cur, cur_station] = int(s + 0); srxm[cur, cur_station] = mcs_label(s) }
}

# "1200.9 MBit/s, 80MHz, HE-MCS 11, HE-NSS 2, ..." -> "HE11 x2 80"
function mcs_label(s,    t, kind, mcs, nss, w) {
    if (match(s, /(EHT|HE|VHT)-MCS [0-9]+/)) {
        t = substr(s, RSTART, RLENGTH)
        kind = t; sub(/-MCS.*/, "", kind)
        mcs = t;  sub(/.*MCS /, "", mcs)
        nss = 1
        if (match(s, /NSS [0-9]+/)) nss = substr(s, RSTART + 4, RLENGTH - 4)
    } else if (match(s, /MCS [0-9]+/)) {
        kind = "HT"
        t = substr(s, RSTART + 4, RLENGTH - 4) + 0
        mcs = t % 8; nss = int(t / 8) + 1
    } else {
        return "legacy"
    }
    w = 20
    if (match(s, /[0-9]+MHz/)) w = substr(s, RSTART, RLENGTH - 3)
    return kind mcs " x" nss " " w
}

# by modulation, same MCS index on every PHY (HT already reduced mod 8):
#   red 0-2 BPSK/QPSK, yellow 3-6 16-QAM/64-QAM 2/3,3/4,
#   yellow-green 7-9 64-QAM 5/6/256-QAM, green 10-13 1024/4096-QAM
function mcs_color(label,    n) {
    if (label == "legacy" || label == "") return DIM
    n = label; sub(/^[A-Z]+/, "", n); sub(/ .*/, "", n); n += 0
    if (n <= 2) return RED
    if (n <= 6) return YELLOW
    if (n <= 9) return LGREEN
    return GREEN
}

# 1576 -> "1,576", 0 -> "---"
function rate_str(n,    s) {
    if (n <= 0) return "---"
    s = n ""
    while (s ~ /[0-9][0-9][0-9][0-9]/) sub(/[0-9][0-9][0-9]($|,)/, ",&", s)
    return s
}

function band_label(band) {
    return "[" band "]"
}

section == "hostapd" && /^[[:space:]]*"[0-9A-Fa-f][0-9A-Fa-f](:[0-9A-Fa-f][0-9A-Fa-f])+": \{/ {
    hcur_mac = $1
    gsub(/[":]+$/, "", hcur_mac)
    gsub(/^"/, "", hcur_mac)
    hcur_mac = toupper(hcur_mac)
    next
}

section == "hostapd" && /^[[:space:]]*"akm": "/ && hcur_mac != "" {
    suite = $0
    sub(/^[[:space:]]*"akm": "/, "", suite)
    sub(/".*$/, "", suite)
    akm[hcur, hcur_mac] = suite
    next
}

function akm_label(suite) {
    if (suite == "")                 return "??"
    if (suite == "WPA2-PSK")         return "WPA2"
    if (suite == "WPA2-PSK-SHA256")  return "WPA2"
    if (suite == "SAE")              return "WPA3"
    if (suite == "SAE-EXT-KEY")      return "WPA3"
    return suite
}

function dot_pad(name, width,    pad, i) {
    pad = ""
    for (i = length(name); i < width - 1; i++) pad = pad "."
    return name " " pad
}

function get_band(iface) {
    if (iface in iface_band) return iface_band[iface]
    return "5GHz"   # fallback: phy numbering is unreliable on tri-band; 5GHz is safest default
}

function print_iface(iface,    display, band, header, j, k, mac, rssi, name, bar, padded,
                               n, names, order, tmp, sec, seclabel, seccolor) {
    display = (essid[iface] != "") ? essid[iface] : iface
    band    = get_band(iface)
    header  = display " " band_label(band)
    printf "\n%s%s%s\n", BOLD, header, RESET
    n = station_count[iface]
    # Resolve display names and build index array for sorting
    for (j = 1; j <= n; j++) {
        mac      = smac[iface, j]
        names[j] = (mac in ethers) ? ethers[mac] : mac
        order[j] = j
    }
    # Bubble sort order[] by names[] alphabetically
    for (j = 1; j <= n; j++) {
        for (k = j+1; k <= n; k++) {
            if (names[order[j]] > names[order[k]]) {
                tmp = order[j]; order[j] = order[k]; order[k] = tmp
            }
        }
    }
    for (j = 1; j <= n; j++) {
        idx   = order[j]
        mac   = smac[iface,  idx]
        rssi  = srssi[iface, idx]
        tx    = stx[iface,   idx]
        name  = names[idx]
        if      (rssi > -67) { bar = GREEN "▂▅█" RESET; clr = GREEN  }
        else if (rssi > -80) { bar = YELLOW "▂▅_" RESET; clr = YELLOW }
        else                 { bar = RED "▂__" RESET;    clr = RED    }
        rx       = srx[iface,   idx]
        txm      = stxm[iface, idx]
        rxm      = srxm[iface, idx]
        seclabel = akm_label(akm[iface, mac])
        if      (seclabel == "WPA3") seccolor = GREEN
        else if (seclabel == "WPA2") seccolor = YELLOW
        else                         seccolor = RED
        padded = dot_pad(name, NAME_WIDTH)
        printf "  %s %s  %s%4d%s  %s%-4s%s  %s%-13s%s %s%-13s%s %5s/%s\n", padded, bar, clr, rssi, RESET, seccolor, seclabel, RESET, mcs_color(txm), txm, RESET, mcs_color(rxm), rxm, RESET, rate_str(tx), rate_str(rx)
    }
    # Clear local arrays to avoid bleed between calls
    for (j = 1; j <= n; j++) { delete names[j]; delete order[j] }
}

END {
    # name column: longest display name + 4 (space and at least 3 dots)
    maxlen = 6
    for (i = 1; i <= iface_count; i++) {
        f = iface_order[i]
        for (j = 1; j <= station_count[f]; j++) {
            mac = smac[f, j]
            name = (mac in ethers) ? ethers[mac] : mac
            if (length(name) > maxlen) maxlen = length(name)
        }
    }
    NAME_WIDTH = maxlen + 4
    # Bubble-sort iface_order alphabetically by display name (ESSID or iface fallback)
    for (i = 1; i <= iface_count; i++)
        disp[i] = (essid[iface_order[i]] != "") ? essid[iface_order[i]] : iface_order[i]
    for (i = 1; i <= iface_count; i++) {
        for (j = i+1; j <= iface_count; j++) {
            if (disp[i] > disp[j]) {
                tmp = iface_order[i]; iface_order[i] = iface_order[j]; iface_order[j] = tmp
                tmp = disp[i];        disp[i]        = disp[j];        disp[j]        = tmp
            }
        }
    }
    # empty SSIDs on the very first line, then header, then populated ones
    # 2.4 GHz, then 5 GHz, then 6 GHz, alphabetical within each band
    nb = split("2.4GHz 5GHz 6GHz", bands, " ")
    idle = ""
    for (b = 1; b <= nb; b++) {
        for (i = 1; i <= iface_count; i++) {
            f = iface_order[i]
            if (get_band(f) != bands[b] || station_count[f] > 0) continue
            idle = idle (idle == "" ? "" : ", ") disp[i] " " band_label(bands[b])
        }
    }
    if (idle != "") printf "%sidle: %s%s\n", DIM, idle, RESET
    # column header, below the idle line
    printf "\n  %s%-*s sig  %4s  %-4s  %-13s %-13s %5s/%s%s\n", DIM, NAME_WIDTH, "device", "dBm", "sec", "down mcs", "up mcs", "down", "up Mbps", RESET
    for (b = 1; b <= nb; b++) {
        for (i = 1; i <= iface_count; i++) {
            f = iface_order[i]
            if (get_band(f) == bands[b] && station_count[f] > 0) print_iface(f)
        }
    }
}
' "$TMPFILE"
