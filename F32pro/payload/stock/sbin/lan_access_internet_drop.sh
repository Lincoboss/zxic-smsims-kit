#!/bin/sh
#
# $Id: lan_access_internet_drop.sh
#

# Started by AICoder, pid:re9b773beal8ec814a290907d0f2db4de184088e 
# Check if LAN access to the internet is enabled
lan_access_internet_by_flag=`nv get lan_access_internet_by_flag`
if [ "$lan_access_internet_by_flag" != "1" ]; then
    echo "NV lan_access_internet_by_flag is disable"
    exit
fi

# Get the WAN IPv4 device name, default to "wan1" if not set
wan_v4_dev_name=`nv get wan_v4_dev_name`
if [ "$wan_v4_dev_name" == "" ]; then
    wan_v4_dev_name="wan1"
fi

# Get the disable connect flag for Zhongyuan
zhongyuan_disable_connect_flag=`nv get zhongyuan_disable_connect_flag`
echo "zhongyuan_disable_connect_flag=$zhongyuan_disable_connect_flag"

# Check if the lan_access_internet_drop chain exists in the filter table
ret=`iptables -t filter -nvxL lan_access_internet_drop`
if [ "$ret" == "" -o "$ret" == "iptables: No chain/target/match by that name." ] ; then
    iptables -t filter -N lan_access_internet_drop
    ip6tables -t filter -N lan_access_internet_drop
fi

# Check if the FORWARD chain has a rule pointing to lan_access_internet_drop
ret=`iptables -t filter -nvxL FORWARD | grep lan_access_internet_drop`
if [ "$ret" == "" -o "$ret" == "iptables: No chain/target/match by that name." ] ; then
    iptables -t filter -I FORWARD 1 -j lan_access_internet_drop
    ip6tables -t filter -I FORWARD 1 -j lan_access_internet_drop
fi

# Flush the rules in the lan_access_internet_drop chain
iptables -t filter -F lan_access_internet_drop
ip6tables -t filter -F lan_access_internet_drop

# If the disable connect flag is set, block all traffic to the internet
if [ "$zhongyuan_disable_connect_flag" == "1" ]; then
    # Disable connection to the internet
    iptables -A lan_access_internet_drop -i $wan_v4_dev_name -j DROP
    ip6tables -A lan_access_internet_drop -i $wan_v4_dev_name -j DROP
    echo 0 > /proc/net/fastnat_level
else
    echo 2 > /proc/net/fastnat_level
fi
# Ended by AICoder, pid:re9b773beal8ec814a290907d0f2db4de184088e 