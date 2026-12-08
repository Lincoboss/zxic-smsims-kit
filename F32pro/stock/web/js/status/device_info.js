define(["jquery", "service", "knockout", "config/config"], function (e, f, i, a) {
    function b() {
        var j = this;
        var l = f.getDeviceInfo();
        j.showDomain = i.observable(a.SHOW_DOMAIN);
        j.ssid = i.observable(g(l.ssid));
        j.m_ssid = i.observable(g(l.m_ssid));
        j.m_max_access_num = i.observable(g(l.m_max_access_num));
        j.showMssid = i.observable(l.multi_ssid_enable == "1" && a.HAS_MULTI_SSID);
        j.ipAddress = i.observable(g(l.ipAddress));
        j.wanIpAddress = i.observable();
        j.ipv6WanIpAddress = i.observable();
        j.macAddress = i.observable(g(l.macAddress));
        j.simSerialNumber = i.observable(g(l.simSerialNumber));
        j.sim_iccid = i.observable(g(l.sim_iccid));
        j.lanDomain = i.observable(g(l.lanDomain));
        j.imei = i.observable(g(l.imei));
        j.sw_version = i.observable(g(l.web_version));
        j.fw_version = i.observable(g(l.fw_version));
        j.hw_version = i.observable(g(l.hw_version));
        j.max_access_num = i.observable(g(l.max_access_num));
        j.showMacAddress = i.observable(a.SHOW_MAC_ADDRESS);
        j.hasWifi = i.observable(a.HAS_WIFI);
        var m = l.ipv6PdpType.toLowerCase().indexOf("v6") > 0;
        j.showIpv6WanIpAddr = i.observable();
        j.showIpv4WanIpAddr = i.observable();
        j.imsi = i.observable(g(l.imsi));
        j.signal = i.observable(c(l.signal));
        if (a.IPV6_SUPPORT) {
            if (l.pdpType == "IP") {
                j.showIpv6WanIpAddr(false);
                j.showIpv4WanIpAddr(true)
            } else {
                if (l.pdpType == "IPv6") {
                    j.showIpv6WanIpAddr(true);
                    j.showIpv4WanIpAddr(false)
                } else {
                    if (l.pdpType == "IPv4v6") {
                        j.showIpv6WanIpAddr(true);
                        j.showIpv4WanIpAddr(true)
                    } else {
                        j.showIpv6WanIpAddr(false);
                        j.showIpv4WanIpAddr(true)
                    }
                }
            }
        } else {
            j.showIpv6WanIpAddr(false);
            j.showIpv4WanIpAddr(true)
        }
        var k = d(l.connectStatus);
        if (k == 1) {
            j.wanIpAddress(g(l.wanIpAddress));
            j.ipv6WanIpAddress(g(l.ipv6WanIpAddress))
        } else {
            if (k == 2) {
                j.wanIpAddress(g(l.wanIpAddress));
                j.ipv6WanIpAddress(g(l.ipv6WanIpAddress))
            } else {
                if (k == 3) {
                    j.wanIpAddress(g(l.wanIpAddress));
                    j.ipv6WanIpAddress(g(l.ipv6WanIpAddress))
                } else {
                    j.wanIpAddress("— —");
                    j.ipv6WanIpAddress("— —")
                }
            }
        }
        j.wifiRange = i.observable("wifi_" + l.wifiRange)
    }

    function g(j) {
        if (j && j != "") {
            return j
        } else {
            return "— —"
        }
    }

    function d(j) {
        if (j == "ppp_disconnected" || j == "ppp_connecting" || j == "ppp_disconnecting") {
            return 0
        } else {
            if (j == "ppp_connected") {
                return 1
            } else {
                if (j == "ipv6_connected") {
                    return 2
                } else {
                    if (j == "ipv4_ipv6_connected") {
                        return 3
                    }
                }
            }
        }
    }

    function c(j) {
        if (j) {
            return j + " dBm"
        } else {
            return "— —"
        }
    }

    function h() {
        var j = e("#container")[0];
        i.cleanNode(j);
        var k = new b();
        i.applyBindings(k, j);
        addInterval(function () {
            f.getDeviceInfo({}, function (l) {
                k.signal(c(l.signal))
            })
        }, 1000)
    }

    return {init: h}
});