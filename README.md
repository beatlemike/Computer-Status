<img src="Computer%20Status%20Report%20Icon.png" alt="Computer Status Report" width="128">

# Computer Status
![platform][platform-Jamf-shield] ![language][language-zshell-shield] ![language][language-html-shield]

**macOS** script for use in **Jamf Pro** that builds a local HTML Computer Status Report for desktop techs. It covers directory and management status, tattoo user info, computer info, required applications, network and compliance.

---

## Overview

| Script | HTML Report | Status Cards | Compliance Checks | Login Agent | swiftDialog |
|--------|-------------|--------------|-------------------|-------------|-------------|
| Computer_Status_Report.zsh | ✅ | ✅ | ✅ | ✅ | ❌ |

---

## Table of Contents

- [What It Does](#what-it-does)
- [Where It Looks](#where-it-looks)
- [How It Works](#how-it-works)
- [Usage](#usage)
- [Notes for Developers](#notes-for-developers)

---

## What It Does

- Builds a branded Your Organization HTML report that supports light and dark mode
- Shows status cards for Active Directory or Platform SSO, Jamf Pro and Entra ID
- Reads the tattoo file to show user info: Employee ID, location, role, division, image date and more
- Collects OS, hardware, FileVault, Bootstrap Token, SIP and battery info
- Checks required applications and their versions, and adds Rapid7 and CrowdStrike based on the tattoo
- Lists active network adapters and runs a network speed test
- Runs the compliance checks: macOS version, free space, Defender, CrowdStrike, Jamf check-in, last reboot and MDM profile
- **Enrollment:** saves the Post Imaging OSD Report and installs a LaunchAgent that opens it at login until it expires
- **Self Service:** saves the Computer Status Report, removes the LaunchAgent and opens the report for the logged in user right away

---

## Where It Looks

**Report output:**
```
/Library/Application Support/JAMF/ORG/Computer Status Report/OSDReport.html     (enrollment)
/Library/Application Support/JAMF/ORG/Computer Status Report/StatusReport.html  (selfservice)
```

**LaunchAgent (enrollment only):**
```
/Library/LaunchAgents/com.example.computerstatusreport.plist
```

**System-level paths:**
- `/var/db/ORG*Info.xml` (tattoo file)
- `/Library/Preferences/com.jamfsoftware.jamf.plist` (Jamf Pro URL)
- `/usr/local/bin/jamf` (Jamf binary, `checkJSSConnection`)
- `/private/var/log/jamf.log` (last recurring check-in)
- `/Applications/Falcon.app/Contents/Resources/falconctl` (CrowdStrike state)
- `/System/Library/CoreServices/Setup Assistant.app/Contents/Resources/en.lproj/OSXSoftwareLicense.rtf` (macOS name)
- `/Applications/*.app` and `/opt/rapid7/ir_agent/` (required app checks)

**Binaries used:**
- `dsconfigad`, `dscacheutil`, `dsmemberutil`, `kinit`, `nc` (AD health)
- `app-sso platform -s` (Platform SSO registration, device ID and tokens)
- `profiles` (MDM enrollment, Bootstrap Token, MDM profile)
- `system_profiler`, `sw_vers`, `sysctl`, `df`, `fdesetup`, `csrutil` (computer info)
- `networksetup`, `ipconfig`, `networkQuality` (network)

**User paths (logged-in user only):**
- `~/Library/Logs/ORG/`

**Log file:**
```
~/Library/Logs/ORG/Computer Status Report <date>.log
```

---

## How It Works

1. **Startup checks**
   - Confirms it is running as root and that the run mode is `enrollment` or `selfservice`
   - Gets the logged in user, their home folder and UID

2. **Status checks**
   - Reads Platform SSO state with `app-sso` as the logged in user, gets the Entra device ID from the device signing certificate, and finds the login type and token status
   - If the Mac computer is bound to AD, checks DNS, LDAP (port 389) and the computer account trust, then builds the **Active Directory** card. Otherwise, builds the **Platform SSO** card
   - Checks the Jamf binary, MDM enrollment and the Jamf Pro connection for the **Jamf Pro** card
   - Builds the **Entra ID** card from the Platform SSO registration

3. **Tattoo and computer info**
   - Reads every key from the tattoo XML and fills the User Information card
   - Gathers OS, hardware, free space, FileVault, Bootstrap Token and SIP info
   - Adds a battery section for laptops only

4. **Applications**
   - Adds Rapid7 Insight Agent if `orgComputerLevel1` is `True`, and CrowdStrike Falcon if `orgHighRiskUser` is `True`
   - Sorts the list, then checks each app's path and reads its version

5. **Network and compliance**
   - Lists each active adapter with its IP and runs `networkQuality` for download, upload and latency
   - Runs each compliance check and counts the passes

6. **Build and deliver the report**
   - Writes the HTML report to the report folder
   - **Enrollment:** installs a LaunchAgent that waits 60 seconds after login, then opens the report in Safari until `open_hours` have passed
   - **Self Service:** removes the LaunchAgent and opens the report in Safari for the logged in user

---

## Usage

Intended to be deployed as a Jamf Pro policy:

- Must be run as root
- Two policies: one at **enrollment** (`$4 = enrollment`) and one in **Software Center** (`$4 = selfservice`)
- A logged in user is needed for the Platform SSO and Entra checks and to open the report; without one, those cards show **Pending**
- Requires macOS 15 or later

**Parameters:**

| Parameter | Variable | Description | Default |
|-----------|----------|-------------|---------|
| 4 | `run_mode` | Run mode: `enrollment` or `selfservice` | `selfservice` |
| 5 | `report_dir` | Folder the report is saved to | `/Library/Application Support/JAMF/ORG/Computer Status Report` |
| 6 | `open_hours` | Hours the login agent keeps opening the report | `12` |
| 7 | `min_os_version` | Minimum macOS version for compliance | `26.7.3` |
| 8 | `min_free_gb` | Minimum free space in GB for compliance | `50` |
| 9 | `checkin_days` | Max days since the last Jamf check-in | `7` |
| 10 | `reboot_days` | Max days since the last reboot | `7` |

---

## Notes for Developers

- FileVault moved from a compliance check in the legacy script to a Computer Information row in the new one, so it no longer counts toward the compliance score
- Required apps are in `app_list` as `Label|Path`. Paths ending in `.app` read `CFBundleShortVersionString`; other paths run `--version`
- User Information rows come from `tattoo_fields` as `Label|XML key`. Add a line there to show another tattoo key
- The AD card is used only when `dsconfigad` returns a domain; Platform SSO is the fallback. AD trust passes if the computer account is in Domain Computers **or** `kinit -k` succeeds
- The Jamf check-in date in `jamf.log` has no year, so `date -j` assumes the current year. A check-in from late December read in early January will be off
- The LaunchAgent is not removed when it expires. It just stops opening the report. Running the Software Center policy removes it
- `os_name` comes from the license file on release builds. On betas, it falls back to a major version lookup (`15`, `26`, `27`) that needs updating for new OS releases
- All the HTML and CSS is inline in `writeReport` using the brand palette, so the report needs no outside files

[platform-Jamf-shield]: https://img.shields.io/badge/platform-Jamf-blue
[language-zshell-shield]: https://img.shields.io/badge/language-zshell-green
[language-html-shield]: https://img.shields.io/badge/language-html-green