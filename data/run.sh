#!/usr/bin/with-contenv bashio

bashio::log.info "Preparing SNMP Sensor Server, please wait.."
CONFIG="/etc/snmp/snmpd.conf"
COMMUNITY=$(bashio::config 'community')
IPV6_SOURCE=$(bashio::config 'ipv6_source')
# Bashio returns null if the option is absent from an older configuration.
[[ "$IPV6_SOURCE" == null ]] && IPV6_SOURCE=''
SNMPD_CONFIG_ARGS=()

if [[ -n "$IPV6_SOURCE" ]]; then
	# Validate before writing a value into snmpd.conf. Never accept ::/0.
	if ! IPV6_SOURCE=$(python3 - "$IPV6_SOURCE" 2>/dev/null <<'PY'
from ipaddress import IPv6Network
from sys import argv

if "%" in argv[1]:
    raise ValueError("Scoped IPv6 addresses are not supported")
network = IPv6Network(argv[1])
if not network.prefixlen or network.network_address.ipv4_mapped:
    raise ValueError("An explicit IPv6 source is required")
print(network)
PY
	); then
		bashio::exit.nok "ipv6_source must be an IPv6 address or CIDR network other than ::/0"
	fi
	# With -c below, skip the default search to avoid loading agentAddress twice.
	SNMPD_CONFIG_ARGS=(-C)
fi

{
	if [[ -n "$IPV6_SOURCE" ]]; then
		echo "agentAddress udp:161,udp6:161"
		printf 'com2sec6 readonly %s %s\n' "$IPV6_SOURCE" "$COMMUNITY"
	fi
	echo "com2sec readonly default $COMMUNITY"
	echo "sysname $(bashio::config 'sysname')"
	echo "syslocation $(bashio::config 'location')"
	echo "syscontact $(bashio::config 'name') <$(bashio::config 'email')>"
	echo "group MyROGroup v2c readonly"
	echo "view all included .1 80"
	echo "access MyROGroup ''      any       noauth    exact  all    none   none"
} > "${CONFIG}"


if bashio::var.true "$(bashio::config 'expose_sensors')"; then
	bashio::log.info "Generating OID for HA sensors.."
	apk add py3-requests
	OUTPUT=$(python3 snmpd-configurator.py ${CONFIG} "$(bashio::config 'expose_sensors_OID_base')" "$(bashio::config 'sensors_to_expose')")
	bashio::log.info "${OUTPUT}"
fi


bashio::log.info "Listening SNMP Sensor Server..."
exec /usr/sbin/snmpd \
	"${SNMPD_CONFIG_ARGS[@]}" \
	-c "${CONFIG}" \
	-f \
	< /dev/null
