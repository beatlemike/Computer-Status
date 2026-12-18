#!/bin/zsh --no-rcs

####################################################################################################
#
# Computer Status Report
#
####################################################################################################
#
# Description
#
#   Builds a local HTML Computer Status Report for desktop techs: AD/PSSO, Jamf Pro and Entra
#   status, ORG tattoo user info, computer info, required applications, network and compliance.
#   $4 = enrollment: saves OSDReport.html (Post Imaging OSD Report) and installs a LaunchAgent
#        that opens it at login until it expires
#   $4 = selfservice: saves StatusReport.html (Computer Status Report), removes the LaunchAgent
#        and opens the report for the logged in user now
#
####################################################################################################
#
# HISTORY
#
#   Version 1.0.0, 12.17.2026, Mike Fredette (@beatlemike)
#
####################################################################################################

####################################################################################################
#
# Global Variables
#
####################################################################################################

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Jamf Parameters
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

run_mode="${4:-"selfservice"}"                          # Run mode (eg: enrollment or selfservice)
report_dir="${5:-"/Library/Application Support/JAMF/ORG/Computer Status Report"}"  # Report folder
open_hours="${6:-"12"}"                                 # Login agent hours (eg: 12)
min_os_version="${7:-"26.7.3"}"                         # Minimum macOS version (eg: 26.7.3)
min_free_gb="${8:-"50"}"                                # Minimum free space in GB (eg: 50)
checkin_days="${9:-"7"}"                                # Max days since Jamf check-in (eg: 7)
reboot_days="${10:-"7"}"                                # Max days since last reboot (eg: 7)

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Variable Types
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

typeset -A tattoo_values
typeset -i installed_count=0
typeset -i compliance_passed=0
typeset -i compliance_total=0

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# User
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Get the logged in user and their home folder
logged_in_user=$(/usr/bin/stat -f %Su /dev/console)
user_home=$(/usr/bin/dscl . -read "/Users/$logged_in_user" NFSHomeDirectory | /usr/bin/awk '{print $2}')
logged_in_uid=$(/usr/bin/id -u "$logged_in_user")
[[ "$logged_in_user" != (|root|_mbsetupuser|loginwindow) ]] && user_present="true"

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Logging
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

log_dir="$user_home/Library/Logs/ORG"
log_name="Computer Status Report $(/bin/date "+%Y-%m-%d %H.%M.%S").log"
logfile="$log_dir/$log_name"

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Report
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

report_title="Post Imaging OSD Report"
report_path="$report_dir/OSDReport.html"
if [[ "$run_mode" == "selfservice" ]]; then
	report_title="Computer Status Report"
	report_path="$report_dir/StatusReport.html"
fi
tattoo_file=( /var/db/ORG*Info.xml(N[1]) )
agent_path="/Library/LaunchAgents/com.example.computerstatusreport.plist"
divider_row='<tr class="divider"><td colspan="2"></td></tr>'

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# User Info Fields
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Tattoo fields shown in the User Information card (Label|XML key)
tattoo_fields=(
	"Employee ID|employeeID"
	"Employee #|employeeNumber"
	"Location|orgLocation"
	"Role|orgComputerUse"
	"Asset Function|orgAssetFunction"
	"Level 1|orgComputerLevel1"
	"High Risk|orgHighRiskUser"
	"Division|orgDivision"
	"AVP/Dean|orgAvpDean"
	"VP/Director|orgVpDirector"
	"Image Date|orgComputerImageDate"
)

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# AD
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

ad_info=$(/usr/sbin/dsconfigad -show 2>/dev/null)
ad_domain=$(echo "$ad_info" | /usr/bin/awk -F'= ' '/Active Directory Domain/ {print $2}')
ad_account=$(echo "$ad_info" | /usr/bin/awk -F'= ' '/Computer Account/ {print $2}')
krb_cache="/tmp/computer_status_report_krb5cc"

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Applications
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Always checked (Rapid7 and CrowdStrike get added in Do The Thing based on the tattoo)
app_list=(
	"Adobe Acrobat|/Applications/Adobe Acrobat DC/Adobe Acrobat.app"
	"Company Portal|/Applications/Company Portal.app"
	"Desktop Notifications|/Applications/Desktop Notifications.app"
	"Microsoft Defender|/Applications/Microsoft Defender.app"
	"Microsoft Excel|/Applications/Microsoft Excel.app"
	"Microsoft OneDrive|/Applications/OneDrive.app"
	"Microsoft OneNote|/Applications/Microsoft OneNote.app"
	"Microsoft Outlook|/Applications/Microsoft Outlook.app"
	"Microsoft PowerPoint|/Applications/Microsoft PowerPoint.app"
	"Microsoft Teams|/Applications/Microsoft Teams.app"
	"Microsoft Word|/Applications/Microsoft Word.app"
	"Zoom Workplace|/Applications/zoom.us.app"
)
rapid7_app="Rapid7 Insight Agent|/opt/rapid7/ir_agent/components/insight_agent/insight_agent"
crowdstrike_app="CrowdStrike Falcon|/Applications/Falcon.app"

####################################################################################################
#
# Functions
#
####################################################################################################

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Logging
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Logs a timestamped message to terminal
logMe() {
	local msg="$1"
	local notimestamp="$2"

	if [[ -z "$msg" || -n "$notimestamp" ]]; then
		echo "$msg"
		[[ -n "$logfile" ]] && echo "$msg" >> "$logfile"
		return
	fi

	local ts
	ts=$(date "+%b %e %T")

	echo "$ts $msg"
	[[ -n "$logfile" ]] && echo "$ts $msg" >> "$logfile"
}

# Logs a success message
logSuccess() {
	logMe "✅ $1"
}

# Logs a warning message
logWarn() {
	logMe "⚠️ $1"
}

# Logs an error message
logError() {
	logMe "❌ $1"
}

# Logs the closing banner and exits with the given code
exitScript() {
	logMe ""
	logMe "================================================================" "banner"
	if [[ "$1" -eq 0 ]]; then
		logMe " ✅ Computer Status Report Complete" "banner"
	else
		logMe " ❌ Computer Status Report Failed ($1)" "banner"
	fi
	logMe "================================================================" "banner"

	exit "$1"
}

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# HTML Helpers
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Builds one key/value row for a list table
listRow() {
	echo "<tr><td>$1:</td><td>$2</td></tr>"
}

# Adds one header status card and logs it (state: ok | warn | bad)
statusCard() {
	local icon
	case "$2" in
		ok)   icon="&#10003;";  logSuccess "$1: $3 ($4)" ;;
		warn) icon="!";         logWarn "$1: $3 ($4)" ;;
		bad)  icon="&#10007;";  logError "$1: $3 ($4)" ;;
	esac
	status_cards+="        <div class=\"stat $2\">
            <span class=\"lbl\">$1</span>
            <span class=\"val\"><span class=\"icon\">$icon</span>$3</span>
            <span class=\"detail\">$4</span>
        </div>"$'\n'
}

# Adds one Compliance table row and counts passes (pass: true or empty)
complianceRow() {
	local badge='<span class="badge bad">&#10007; Fail</span>'
	if [[ "$3" == "true" ]]; then
		badge='<span class="badge ok">&#10003; Pass</span>'
		(( compliance_passed++ ))
		logSuccess "$1: $2"
	else
		logWarn "$1: $2"
	fi
	(( compliance_total++ ))
	compliance_rows+="<tr><td>$1</td><td>$2</td><td>$badge</td></tr>"$'\n'
}

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Status Checks
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Reads PSSO registration, Entra device ID, username, login type and token status
getPSSOState() {
	local psso_output device_cert token_received token_expires received_epoch exp_epoch

	[[ -z "$user_present" ]] && return
	psso_output=$(/bin/launchctl asuser "$logged_in_uid" /usr/bin/sudo -u "$logged_in_user" /usr/bin/app-sso platform -s 2>/dev/null)
	echo "$psso_output" | /usr/bin/grep -q '"registrationCompleted"[[:space:]]*:[[:space:]]*true' || return
	psso_registered="true"

	# Entra device ID is the CN of the device signing cert (base64url DER)
	device_cert=$(echo "$psso_output" | /usr/bin/awk -F'"' '/"deviceSigningCertificate"/ {print $4; exit}' | /usr/bin/tr '_-' '/+')
	while (( ${#device_cert} % 4 )); do device_cert+="="; done
	psso_device_id=$(echo "$device_cert" | /usr/bin/base64 -D 2>/dev/null | /usr/bin/openssl x509 -inform DER -noout -subject 2>/dev/null | /usr/bin/grep -oE '[0-9a-fA-F-]{36}')

	# Username and login type
	psso_user=$(/usr/bin/dscl . read "/Users/$logged_in_user" dsAttrTypeStandard:AltSecurityIdentities 2>/dev/null | /usr/bin/awk -F'SSO:' '/PlatformSSO/ {print $2}')
	case $(echo "$psso_output" | /usr/bin/grep -m1 '"loginType"') in
		*SecureEnclave* ) login_type="Secure Enclave" ;;
		*Password* )      login_type="Password Sync" ;;
	esac

	# Token status: No Tokens, Expired, or Refreshed (UTC dates shown in local time)
	token_received=$(echo "$psso_output" | /usr/bin/grep -A1 "Received:" | /usr/bin/tail -n1 | /usr/bin/awk '{print $1}')
	token_expires=$(echo "$psso_output" | /usr/bin/grep -A1 "Expiration:" | /usr/bin/tail -n1 | /usr/bin/awk '{print $1}')
	received_epoch=$(TZ=UTC /bin/date -j -f "%Y-%m-%dT%H:%M:%SZ" "$token_received" +"%s" 2>/dev/null)
	exp_epoch=$(TZ=UTC /bin/date -j -f "%Y-%m-%dT%H:%M:%SZ" "$token_expires" +"%s" 2>/dev/null)
	if [[ -z "$received_epoch" ]]; then
		token_status="No Tokens"
	elif [[ -n "$exp_epoch" ]] && (( $(/bin/date +%s) > exp_epoch )); then
		token_expired="true"
		token_status="Expired $(/bin/date -r "$exp_epoch" +"%Y-%m-%d %H:%M:%S")"
	else
		token_status="Refreshed $(/bin/date -r "$received_epoch" +"%Y-%m-%d %H:%M:%S")"
	fi
}

# Builds the AD card if bound (from the AD or PSSO Health EA), otherwise the Platform SSO card
getDirectoryStatus() {
	local ad_health="Trust Broken" psso_detail

	if [[ -n "$ad_domain" ]]; then
		if [[ -z $(/usr/bin/dscacheutil -q host -a name "$ad_domain" 2>/dev/null) ]]; then
			ad_health="Offline (DNS)"
		elif ! /usr/bin/nc -z -G 5 "$ad_domain" 389 >/dev/null 2>&1; then
			ad_health="Offline (LDAP)"
		elif /usr/bin/dsmemberutil checkmembership -U "$ad_account" -G "Domain Computers" 2>/dev/null | /usr/bin/grep -q "is a member" \
			|| /usr/bin/kinit -k -c "$krb_cache" "${ad_account}@${ad_domain:u}" >/dev/null 2>&1; then
			ad_health="Healthy"
		fi
		/bin/rm -f "$krb_cache"

		if [[ "$ad_health" == "Healthy" ]]; then
			statusCard "Active Directory" "ok" "Bound" "$ad_domain"
		else
			statusCard "Active Directory" "warn" "Bound - $ad_health" "$ad_domain"
		fi
		return
	fi

	psso_detail="${psso_user:-"No user details"}${login_type:+" · $login_type"}${token_status:+" · $token_status"}"
	if [[ -z "$user_present" ]]; then
		statusCard "Platform SSO" "warn" "Pending" "No user logged in"
	elif [[ -z "$psso_registered" ]]; then
		statusCard "AD / Platform SSO" "bad" "Not Bound" "Platform SSO not registered"
	elif [[ -n "$token_expired" ]]; then
		statusCard "Platform SSO" "warn" "Registered - Token Expired" "$psso_detail"
	else
		statusCard "Platform SSO" "ok" "Registered" "$psso_detail"
	fi
}

# Checks the Jamf binary, MDM enrollment and Jamf Pro connection
getJamfStatus() {
	local jss_url enrollment
	jss_url=$(/usr/bin/defaults read /Library/Preferences/com.jamfsoftware.jamf.plist jss_url 2>/dev/null)
	jss_url="${${jss_url#https://}%/}"
	enrollment=$(/usr/bin/profiles status -type enrollment 2>/dev/null | /usr/bin/awk -F': ' '/MDM enrollment/{print $2}')

	if [[ ! -x /usr/local/bin/jamf ]]; then
		statusCard "Jamf Pro" "bad" "No binary" "/usr/local/bin/jamf not found"
	elif [[ "$enrollment" != Yes* ]]; then
		statusCard "Jamf Pro" "warn" "Not MDM enrolled" "$jss_url"
	elif [[ $(/usr/local/bin/jamf checkJSSConnection -retry 0 2>&1) == *"is available"* ]]; then
		statusCard "Jamf Pro" "ok" "Connected" "$jss_url · MDM $enrollment"
	else
		statusCard "Jamf Pro" "warn" "Jamf Pro unreachable" "$jss_url"
	fi
}

# Builds the Entra card from the Platform SSO registration
getEntraStatus() {
	if [[ -n "$psso_registered" ]]; then
		statusCard "Entra ID" "ok" "Registered" "Entra ID: ${psso_device_id:-"Not found"}"
	elif [[ -z "$user_present" ]]; then
		statusCard "Entra ID" "warn" "Pending" "No user logged in"
	else
		statusCard "Entra ID" "bad" "Not registered" "No Platform SSO registration"
	fi
}

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Report Data
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Reads the ORG tattoo XML into tattoo_values and builds rows for tattoo_fields
getTattooInfo() {
	local key value field

	if [[ -z "$tattoo_file" ]]; then
		logWarn "No tattoo file found at /var/db/ORG*Info.xml"
		tattoo_rows=$(listRow "Tattoo" "Not found")
		return
	fi

	while IFS='|' read -r key value; do
		tattoo_values[$key]="$value"
	done < <(/usr/bin/awk -F'[<>]' 'NF >= 5 && $2 !~ /^[\/?]/ && $4 == "/" $2 {print $2 "|" $3}' "$tattoo_file")

	for field in "${tattoo_fields[@]}"; do
		tattoo_rows+=$(listRow "${field%%|*}" "${tattoo_values[${field#*|}]}")$'\n'
	done
	logSuccess "Read ${#tattoo_values} fields from $tattoo_file"
}

# Gathers OS, hardware and security info into computer_rows
getComputerRows() {
	local hw=$(/usr/sbin/system_profiler SPHardwareDataType 2>/dev/null) battery cycle_count os_name
	hwValue() { echo "$hw" | /usr/bin/awk -F': ' -v k="$1" '$1 ~ k {print $2; exit}' }

	# macOS name from the license file (release builds), or by major version (betas)
	os_name=$(/usr/bin/awk -F 'macOS ' '/SOFTWARE LICENSE AGREEMENT FOR macOS/ {print $NF; exit}' "/System/Library/CoreServices/Setup Assistant.app/Contents/Resources/en.lproj/OSXSoftwareLicense.rtf" 2>/dev/null | /usr/bin/tr -d '\\')
	if [[ -z "$os_name" ]]; then
		case $(/usr/bin/sw_vers -productVersion | /usr/bin/cut -d. -f1) in
			15) os_name="Sequoia" ;;
			26) os_name="Tahoe" ;;
			27) os_name="Golden Gate" ;;
		esac
	fi

	computer_rows="$(listRow "OS Name" "macOS${os_name:+ $os_name}")
$(listRow "OS Version" "$(/usr/bin/sw_vers -productVersion)")
$(listRow "OS Build" "$(/usr/bin/sw_vers -buildVersion)")
$divider_row
$(listRow "Serial Number" "$(hwValue "Serial Number")")
$(listRow "Model" "$(hwValue "Model Name")")
$(listRow "Model Identifier" "$(hwValue "Model Identifier")")
$(listRow "Chip" "$(hwValue "Chip|Processor Name")")
$(listRow "Cores" "$(/usr/sbin/sysctl -n hw.ncpu)")
$(listRow "RAM" "$(hwValue "Memory")")
$(listRow "Free Space" "$(/bin/df -H /System/Volumes/Data | /usr/bin/awk 'NR==2{print substr($4, 1, length($4) - 1) " " substr($4, length($4)) "B"}')")
$divider_row
$(listRow "FileVault" "${$(/usr/bin/fdesetup status | /usr/bin/head -n 1)%.}")
$(listRow "Bootstrap Token" "${(C)$(/usr/bin/profiles status -type bootstraptoken 2>/dev/null | /usr/bin/awk -F': ' '/escrowed/{print $NF}')}")
$(listRow "SIP" "${(C)${$(/usr/bin/csrutil status | /usr/bin/awk -F': ' '{print $2}')%.}}")"

	# Battery subsection (MacBooks only)
	battery=$(/usr/sbin/system_profiler SPPowerDataType 2>/dev/null)
	cycle_count=$(echo "$battery" | /usr/bin/awk -F': ' '/Cycle Count/ {print $2; exit}')
	if [[ -n "$cycle_count" ]]; then
		computer_rows+="
$divider_row
$(listRow "Battery Condition" "$(echo "$battery" | /usr/bin/awk -F': ' '/Condition/ {print $2; exit}')")
$(listRow "Cycle Count" "$cycle_count")"
	fi
	logSuccess "Gathered computer info"
}

# Checks each required app and builds the Applications table rows
getAppRows() {
	local entry app_name app_path version badge
	for entry in "${app_list[@]}"; do
		app_name="${entry%%|*}"
		app_path="${entry#*|}"
		version=""
		badge='<span class="badge bad">&#10007; Not installed</span>'
		if [[ -e "$app_path" ]]; then
			if [[ "$app_path" == *.app ]]; then
				version=$(/usr/bin/defaults read "$app_path/Contents/Info" CFBundleShortVersionString 2>/dev/null)
			else
				version=$("$app_path" --version 2>/dev/null | /usr/bin/awk '/Semantic/ {print $3}')
			fi
			(( installed_count++ ))
			badge='<span class="badge ok">&#10003; Installed</span>'
			logSuccess "$app_name $version"
		else
			logWarn "$app_name not installed"
		fi
		app_rows+="<tr><td>$app_name</td><td>$version</td><td>$badge</td></tr>"$'\n'
	done
}

# Lists active adapters with their IPs and runs a network speed test into network_rows
getNetworkRows() {
	local line port device ip speed_test download upload latency

	while read -r line; do
		port=$(echo "$line" | /usr/bin/awk -F'Hardware Port: |, Device: |\\)' '{print $2}')
		device=$(echo "$line" | /usr/bin/awk -F'Hardware Port: |, Device: |\\)' '{print $3}')
		ip=$(/usr/sbin/ipconfig getifaddr "$device" 2>/dev/null)
		[[ -n "$ip" ]] && network_rows+=$(listRow "$port" "$ip")$'\n'
	done < <(/usr/sbin/networksetup -listnetworkserviceorder | /usr/bin/grep 'Hardware Port')
	[[ -z "$network_rows" ]] && network_rows=$(listRow "Active Connections" "None")$'\n'
	network_rows+="$divider_row"$'\n'

	logMe "Running network speed test..."
	speed_test=$(/usr/bin/networkQuality -c 2>/dev/null)
	download=$(echo "$speed_test" | /usr/bin/plutil -extract dl_throughput raw -o - - 2>/dev/null)
	upload=$(echo "$speed_test" | /usr/bin/plutil -extract ul_throughput raw -o - - 2>/dev/null)
	latency=$(echo "$speed_test" | /usr/bin/plutil -extract base_rtt raw -o - - 2>/dev/null)

	if [[ -z "$download" ]]; then
		logWarn "Network speed test failed"
		network_rows+=$(listRow "Speed Test" "Unavailable")
		return
	fi
	network_rows+="$(listRow "Download" "$(printf '%.0f' $(( download / 1000000.0 ))) Mbps")
$(listRow "Upload" "$(printf '%.0f' $(( upload / 1000000.0 ))) Mbps")
$(listRow "Latency" "$(printf '%.0f' "$latency") ms")"
	logSuccess "Gathered network info"
}

# Runs the compliance checks into compliance_rows
getComplianceRows() {
	local now_epoch os_version free_gb defender_pid falcon_ctl falcon_state checkin_epoch boot_epoch days mdm_profile
	autoload -Uz is-at-least
	now_epoch=$(/bin/date +%s)

	# macOS version and free space
	os_version=$(/usr/bin/sw_vers -productVersion)
	if is-at-least "$min_os_version" "$os_version"; then
		complianceRow "macOS Version" "Meets minimum" "true"
	else
		complianceRow "macOS Version" "Below minimum ($min_os_version)" ""
	fi
	free_gb=$(/bin/df -k /System/Volumes/Data | /usr/bin/awk 'NR==2 {print int($4 * 1024 / 1000000000)}')
	if (( free_gb >= min_free_gb )); then
		complianceRow "Free Space" "Meets minimum" "true"
	else
		complianceRow "Free Space" "Below minimum ($min_free_gb GB)" ""
	fi

	# Defender running, Falcon connected (only if installed)
	defender_pid=$(/bin/launchctl list | /usr/bin/awk '/com\.microsoft\.wdav/ && $1 != "-" {print $1; exit}')
	complianceRow "Microsoft Defender" "${${defender_pid:+Connected}:-Not Connected}" "${defender_pid:+true}"
	falcon_ctl="/Applications/Falcon.app/Contents/Resources/falconctl"
	if [[ -x "$falcon_ctl" ]]; then
		falcon_state=$("$falcon_ctl" stats 2>/dev/null | /usr/bin/awk '/State:/ {print $2; exit}')
		complianceRow "CrowdStrike Falcon" "${(C)falcon_state:-Unknown}" "$([[ "$falcon_state" == "connected" ]] && echo true)"
	fi

	# Days since last Jamf check-in
	checkin_epoch=$(/bin/date -j -f "%b %d %H:%M:%S" "$(/usr/bin/grep 'Checking for policies triggered by "recurring check-in"' /private/var/log/jamf.log | /usr/bin/tail -n 1 | /usr/bin/awk '{print $2, $3, $4}')" +%s 2>/dev/null)
	if [[ -n "$checkin_epoch" ]]; then
		days=$(( (now_epoch - checkin_epoch) / 86400 ))
		complianceRow "Jamf Check-In" "$(/bin/date -r "$checkin_epoch" '+%-m/%-d/%Y %-I:%M %p')" "$( (( days <= checkin_days )) && echo true)"
	else
		complianceRow "Jamf Check-In" "No check-in found" ""
	fi

	# Days since last reboot
	boot_epoch=$(/usr/sbin/sysctl -n kern.boottime | /usr/bin/awk -F'[ ,]+' '{print $4}')
	days=$(( (now_epoch - boot_epoch) / 86400 ))
	complianceRow "Last Reboot" "$days days" "$( (( days <= reboot_days )) && echo true)"

	# MDM profile installed and not expired
	mdm_profile=$(/usr/bin/profiles list -output stdout-xml 2>/dev/null | /usr/bin/grep -A20 "com.apple.mdm")
	if [[ -z "$mdm_profile" || "$mdm_profile" == *ProfileRemovalDate* ]]; then
		complianceRow "MDM Profile" "Not Valid" ""
	else
		complianceRow "MDM Profile" "Valid" "true"
	fi
}

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Report Output
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Writes the full HTML report to report_path
writeReport() {
	/bin/mkdir -p "${report_path:h}"
	/bin/cat > "$report_path" <<EOF
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$report_title</title>
<style>
    /* Your Organization brand palette */
    :root {
        --org-primary: #000080;  --org-accent: #000080;  --avocado: #A4D65E;  --citrus: #FF7500;
        --white: #FFFFFF;  --bay-brown: #CFBAB0;  --black: #121212;  --eggshell: #F2EEE8;

        --bg: var(--eggshell);  --card: var(--white);  --text: var(--black);  --muted: #4a4a4a;
        --heading: var(--org-primary);  --border: #e2dcd3;  --row-alt: #f8f6f2;  --hover: #ebe5dc;
        --ok: var(--eggshell);  --ok-bg: var(--org-primary);  --bad: var(--black);  --bad-bg: var(--citrus);
    }
    @media (prefers-color-scheme: dark) {
        :root {
            --bg: var(--black);  --card: #1c1c1c;  --text: var(--eggshell);  --muted: var(--bay-brown);
            --heading: var(--white);  --border: #2e2e2e;  --row-alt: #232323;  --hover: #000062;
            --ok: var(--black);  --ok-bg: var(--avocado);  --bad: var(--black);  --bad-bg: var(--citrus);
        }
    }
    * { box-sizing: border-box; }
    body {
        margin: 0;
        font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif;
        font-size: 14px; line-height: 1.5;
        background: var(--bg); color: var(--text);
    }
    .hero { background: var(--org-primary); border-bottom: 5px solid var(--white); color: var(--white); padding: 32px 40px; }
    .hero h1 { margin: 0 0 4px; font-size: 28px; font-weight: 600; letter-spacing: -0.01em; }
    .hero .meta { color: var(--eggshell); font-size: 13px; }
    .stats { display: flex; flex-wrap: wrap; gap: 14px; margin-top: 22px; }
    .stat {
        flex: 1 1 260px; max-width: 380px;
        display: flex; flex-direction: column; gap: 6px;
        background: rgba(255,255,255,.08); border: 1px solid rgba(255,255,255,.2);
        border-left-width: 5px; border-radius: 10px; padding: 12px 18px;
    }
    .stat.ok   { border-left-color: var(--avocado); }
    .stat.warn { border-left-color: var(--org-accent); }
    .stat.bad  { border-left-color: var(--citrus); }
    .stat .lbl { font-size: 11px; text-transform: uppercase; letter-spacing: .06em; color: var(--eggshell); }
    .stat .val { display: flex; align-items: center; gap: 10px; font-size: 18px; font-weight: 600; color: var(--white); }
    .stat .icon {
        flex: none; width: 24px; height: 24px; border-radius: 50%;
        display: inline-flex; align-items: center; justify-content: center;
        font-size: 13px; font-weight: 700; color: var(--black);
    }
    .stat.ok   .icon { background: var(--avocado); }
    .stat.warn .icon { background: var(--org-accent); }
    .stat.bad  .icon { background: var(--citrus); }
    .stat .detail { font-family: "SF Mono", Menlo, monospace; font-size: 12px; color: var(--bay-brown); word-break: break-all; }
    main {
        display: grid; gap: 24px; padding: 32px 40px; max-width: 1800px;
        grid-template-columns: minmax(280px, 1fr) minmax(280px, 1fr) minmax(400px, 1.4fr);
        align-items: start;
    }
    @media (max-width: 1200px) { main { grid-template-columns: repeat(auto-fit, minmax(400px, 1fr)); } }
    .col { display: flex; flex-direction: column; gap: 24px; min-width: 0; }
    .card {
        background: var(--card); border: 1px solid var(--border); border-radius: 12px;
        box-shadow: 0 1px 3px rgba(0,0,0,.06), 0 4px 12px rgba(0,0,0,.03); overflow: hidden;
    }
    .card h2 {
        margin: 0; padding: 16px 20px; font-size: 16px; font-weight: 600; color: var(--heading);
        display: flex; justify-content: space-between; align-items: baseline; gap: 12px;
        border-bottom: 1px solid var(--border); border-left: 4px solid var(--org-accent);
    }
    .card h2 .count { font-size: 12px; font-weight: 500; color: var(--muted); white-space: nowrap; }
    table { width: 100%; border-collapse: collapse; }
    th {
        text-align: left; padding: 10px 20px; font-size: 11px; font-weight: 600; text-transform: uppercase;
        letter-spacing: .06em; color: var(--muted); background: var(--row-alt); border-bottom: 1px solid var(--border);
    }
    td { padding: 9px 20px; border-bottom: 1px solid var(--border); vertical-align: top; word-break: break-word; }
    tr:last-child td { border-bottom: none; }
    tr:hover td { background: var(--hover); }
    .list td:first-child { width: 40%; color: var(--muted); font-weight: 500; }
    .list tr.divider td { padding: 0; height: 10px; background: var(--row-alt); }
    .badge { display: inline-block; padding: 2px 10px; border-radius: 999px; font-size: 12px; font-weight: 600; white-space: nowrap; }
    .badge.ok  { color: var(--ok);  background: var(--ok-bg); }
    .badge.bad { color: var(--bad); background: var(--bad-bg); }
    footer { padding: 0 40px 32px; color: var(--muted); font-size: 12px; }
    @media (max-width: 600px) {
        .hero, main, footer { padding-left: 16px; padding-right: 16px; }
        main { grid-template-columns: 1fr; }
    }
</style>
</head>
<body>
<header class="hero">
    <h1>$report_title</h1>
    <div class="meta">$(/usr/sbin/scutil --get ComputerName) &middot; Generated $(/bin/date '+%A, %B %-d, %Y %-I:%M %p')</div>
    <div class="stats">
$status_cards
    </div>
</header>
<main>
    <div class="col">
        <section class="card">
            <h2>User Information</h2>
            <table class="list">
$tattoo_rows
            </table>
        </section>
        <section class="card">
            <h2>Compliance <span class="count">$compliance_passed of $compliance_total passed</span></h2>
            <table class="apps">
<tr><th>Check</th><th>Status</th><th>Result</th></tr>
$compliance_rows
            </table>
        </section>
    </div>
    <div class="col">
        <section class="card">
            <h2>Computer Information</h2>
            <table class="list">
$computer_rows
            </table>
        </section>
        <section class="card">
            <h2>Network</h2>
            <table class="list">
$network_rows
            </table>
        </section>
    </div>
    <div class="col">
        <section class="card">
            <h2>Applications <span class="count">$installed_count of ${#app_list} installed</span></h2>
            <table class="apps">
<tr><th>AppName</th><th>Version</th><th>Installed</th></tr>
$app_rows
            </table>
        </section>
    </div>
</main>
<footer>Report saved to $report_path</footer>
</body>
</html>
EOF

	if [[ ! -s "$report_path" ]]; then
		logError "Report not written to $report_path"
		exitScript 1
	fi
	logSuccess "Report written to $report_path"
}

# Writes a LaunchAgent that opens the report at login until it expires
installLoginAgent() {
	local expire_epoch=$(( $(/bin/date +%s) + open_hours * 3600 ))
	/bin/cat > "$agent_path" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>com.example.computerstatusreport</string>
	<key>ProgramArguments</key>
	<array>
		<string>/bin/zsh</string>
		<string>--no-rcs</string>
		<string>-c</string>
		<string>[[ \$(/bin/date +%s) -lt $expire_epoch ]] &amp;&amp; /bin/sleep 60 &amp;&amp; /usr/bin/open -a Safari "$report_path"</string>
	</array>
	<key>RunAtLoad</key>
	<true/>
</dict>
</plist>
EOF
	logSuccess "Login agent installed, opens report for $open_hours hours"
}

# Removes the login agent and opens the report for the logged in user
openReportNow() {
	/bin/rm -f "$agent_path"
	if [[ -z "$user_present" ]]; then
		logWarn "No user logged in, not opening report"
		return
	fi
	/bin/launchctl asuser "$logged_in_uid" /usr/bin/open -a Safari "$report_path"
	logSuccess "Opened report for $logged_in_user"
}

####################################################################################################
#
# Do The Thing
#
####################################################################################################

/bin/mkdir -p "$log_dir"
/usr/sbin/chown -R "$logged_in_user" "$log_dir"
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Begin Log
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "================================================================" "banner"
logMe " Computer Status Report" "banner"
logMe "================================================================" "banner"
logMe ""

if [[ $EUID -ne 0 ]]; then
	logError "Must run as root (Jamf runs as root, use sudo to test locally)"
	exitScript 1
fi

if [[ "$run_mode" != (enrollment|selfservice) ]]; then
	logError "Invalid run mode: $run_mode (use enrollment or selfservice)"
	exitScript 1
fi

logSuccess "Run mode: $run_mode"
logSuccess "Logged in user: $logged_in_user"
logSuccess "User home: $user_home"
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Status Checks
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "----------------------------------------------------------------" "banner"
logMe " Status Checks" "banner"
logMe "----------------------------------------------------------------" "banner"
logMe ""

getPSSOState
getDirectoryStatus
getJamfStatus
getEntraStatus
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Tattoo & Computer Info
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "----------------------------------------------------------------" "banner"
logMe " Tattoo & Computer Info" "banner"
logMe "----------------------------------------------------------------" "banner"
logMe ""

getTattooInfo
getComputerRows
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Applications
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "----------------------------------------------------------------" "banner"
logMe " Applications" "banner"
logMe "----------------------------------------------------------------" "banner"
logMe ""

# Add role-based apps from the tattoo, same as the Windows report
[[ "${tattoo_values[orgComputerLevel1]}" == "True" ]] && app_list+=( "$rapid7_app" )
[[ "${tattoo_values[orgHighRiskUser]}" == "True" ]] && app_list+=( "$crowdstrike_app" )
app_list=( "${(@oi)app_list}" )

getAppRows
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Network & Compliance
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "----------------------------------------------------------------" "banner"
logMe " Network & Compliance" "banner"
logMe "----------------------------------------------------------------" "banner"
logMe ""

getNetworkRows
getComplianceRows
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Build & Deliver Report
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "----------------------------------------------------------------" "banner"
logMe " Build & Deliver Report" "banner"
logMe "----------------------------------------------------------------" "banner"
logMe ""

writeReport

case "$run_mode" in
	enrollment)  installLoginAgent ;;
	selfservice) openReportNow ;;
esac

####################################################################################################
#
# Exit
#
####################################################################################################

exitScript 0