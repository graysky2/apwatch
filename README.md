# apwatch.sh

A shell script that connects to an OpenWrt access point over SSH and displays all associated Wi-Fi stations, grouped by network (ESSID) and band, with signal strength, security (WPA2/WPA3), and the negotiated down/up MCS and rate for each station.

## Sample output

```
idle: lightsout [5GHz], Amtrack [6GHz]

  device                   sig   dBm  sec   down mcs      up mcs         down/up Mbps

lightsout [2.4GHz]
  cam.doorbell ........... ▂▅█   -43  WPA2  HT7 x2 20     HT7 x2 20       144/130
  cam.livingroom ......... ▂▅█   -50  WPA2  HT6 x2 20     legacy          130/6
  smartplug1 ............. ▂▅█   -54  WPA3  HE5 x1 20     HE3 x1 20        68/32
  smartplug2 ............. ▂▅█   -49  WPA3  HE7 x1 20     HE4 x1 20        86/48
  smartplug3 ............. ▂▅█   -52  WPA3  HE4 x1 20     HE3 x1 20        51/32
  smartplug4 ............. ▂▅█   -51  WPA3  HT7 x1 20     HT7 x1 20        72/72
  thermostat ............. ▂▅█   -45  WPA3  HT7 x1 20     HT7 x1 20        72/65

Amtrack [5GHz]
  tv.bedroom ............. ▂▅_   -69  WPA2  VHT4 x2 80    VHT6 x1 80      390/263
  tv.livingroom .......... ▂▅█   -61  WPA3  HE11 x2 80    HE8 x2 20     1,200/206

Lexington [5GHz]
  phone.kid .............. ▂▅█   -48  WPA3  HE11 x2 80    legacy        1,200/6
  tv.kidroom ............. ▂▅_   -78  WPA3  HE6 x2 80     HE3 x1 80       648/144

Crosstown [6GHz]
  ipad.work .............. ▂▅█   -63  WPA3  HE11 x2 160   HE6 x2 160    2,401/1,297
  laptop.M5-MacBookPro ... ▂▅█   -63  WPA3  EHT11 x2 160  EHT9 x2 20    2,401/229

Lexington [6GHz]
  laptop.kid ............. ▂▅█   -58  WPA3  legacy        EHT9 x2 160     ---/1,921
  laptop.wife ............ ▂▅█   -63  WPA3  HE11 x2 160   legacy        2,401/54
  phone.mine ............. ▂▅_   -77  WPA3  EHT4 x2 160   EHT3 x2 160     864/576
```

**Signal bars:**

| Bar   | Range        | Meaning  |
|-------|--------------|----------|
| `▂▅█` | > −67 dBm   | Strong   |
| `▂▅_` | −67 to −80 dBm | Moderate |
| `▂__` | < −80 dBm   | Weak     |

When run in a terminal, bar and dBm values are colored green / yellow / red respectively. Network names are bold.

**MCS colors** (down and up are colored separately, by modulation; same index on every PHY, HT reduced mod 8):

| MCS   | Modulation                   | Color        |
|-------|------------------------------|--------------|
| 0-2   | BPSK / QPSK                  | red          |
| 3-6   | 16-QAM, 64-QAM 2/3, 3/4      | yellow       |
| 7-9   | 64-QAM 5/6, 256-QAM          | olive        |
| 10-13 | 1024-QAM / 4096-QAM          | green        |
| legacy| non-HT rate                  | dimmed       |

The olive shade needs a 256-color terminal; with fewer colors it falls back to green.

A `---` rate indicates the driver did not report a negotiated rate for that station, which is normal for idle or low-traffic clients on some chipsets.

Networks with no stations are listed on the first `idle:` line. Networks are sorted alphabetically within each band. Stations are sorted alphabetically within each network. Bands appear in order 2.4, 5, then 6 GHz.

---

## Dependencies

**Client machine** (where you run the script):
- `bash`
- `awk` (any POSIX-compatible: gawk, mawk, nawk)
- `ssh`
- `tput` (ncurses), used to detect 256-color support

**Access point** (remote):
- OpenWrt with `iwinfo` installed (included by default on most OpenWrt builds)
- `hostapd` with its ubus interface (default on OpenWrt), used for the security column; without it the column shows `??`
- `/etc/ethers` populated for friendly device names (optional, falls back to MAC address)

---

## Configuration

### SSH access

Pass the access point's IP or hostname as the first argument. With no argument it defaults to `accesspoint.lan`; change `SSH_HOST` at the top of the script to set your own default.

The script always connects as `root` (standard on OpenWrt). A `~/.ssh/config` entry on the client with a key avoids being prompted for a password on every run:

```
Host my-router.lan
    User root
    IdentityFile ~/.ssh/id_ed25519
```

### Device names: `/etc/ethers` on the access point

Without `/etc/ethers`, associated stations display by MAC address. Populate it to get friendly names instead.

Each line is a MAC address followed by a hostname, separated by whitespace:

```
# /etc/ethers
DC:A6:32:00:11:22  pi5.home
F4:5C:89:AA:BB:CC  laptop.mine
3C:22:FB:DD:EE:FF  iphone.wife
00:11:22:33:44:55  printer.office
```

Changes take effect on the next run of `apwatch.sh`, no service restart needed.

---

## Usage

```bash
chmod +x apwatch.sh
./apwatch.sh                  # uses the default host
./apwatch.sh 192.168.1.1      # by IP
./apwatch.sh my-router.lan    # by hostname
```

Or place it somewhere on your `$PATH`:

```bash
cp apwatch.sh ~/bin
apwatch.sh my-router.lan
```

Output is colorized automatically when writing to a terminal, and plain text when piped or redirected.

---
