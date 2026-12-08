define(["jquery","service","knockout","config/config"],function(e,f,i,a){
/* F32Pro device info: MAC falls back to wifi_mac (mac_address is empty on this firmware);
   MAC and WAN IPv6 rows are kept visible. Other logic stays identical to stock. */
function wifiMac(){
  var m="";
  try{
    e.ajax({url:"/goform/goform_get_cmd_process?multi_data=1&isTest=false&cmd=wifi_mac",
      async:false,dataType:"json",cache:false,
      headers:{"X-Requested-With":"XMLHttpRequest"},
      success:function(d){if(d&&d.wifi_mac){m=d.wifi_mac;}}});
  }catch(x){}
  return m;
}
function b(){
  var j=this;var l=f.getDeviceInfo();
  j.showDomain=i.observable(a.SHOW_DOMAIN);
  j.ssid=i.observable(g(l.ssid));
  j.m_ssid=i.observable(g(l.m_ssid));
  j.m_max_access_num=i.observable(g(l.m_max_access_num));
  j.showMssid=i.observable(l.multi_ssid_enable=="1"&&a.HAS_MULTI_SSID);
  j.ipAddress=i.observable(g(l.ipAddress));
  j.wanIpAddress=i.observable();
  j.ipv6WanIpAddress=i.observable();
  var realMac=(l.macAddress&&l.macAddress!="")?l.macAddress:wifiMac();
  j.macAddress=i.observable(g(realMac));
  j.simSerialNumber=i.observable(g(l.simSerialNumber));
  j.sim_iccid=i.observable(g(l.sim_iccid||l.simSerialNumber));
  j.lanDomain=i.observable(g(l.lanDomain));
  j.imei=i.observable(g(l.imei));
  j.sw_version=i.observable(g(l.web_version));
  j.fw_version=i.observable(g(l.fw_version));
  j.hw_version=i.observable(g(l.hw_version));
  j.max_access_num=i.observable(g(l.max_access_num));
  j.showMacAddress=i.observable(true);
  j.hasWifi=i.observable(a.HAS_WIFI);
  var m=l.ipv6PdpType.toLowerCase().indexOf("v6")>0;
  j.showIpv6WanIpAddr=i.observable(true);
  j.showIpv4WanIpAddr=i.observable(true);
  j.imsi=i.observable(g(l.imsi));
  j.signal=i.observable(c(l.signal));
  var k=d(l.connectStatus);
  if(k==1){j.wanIpAddress(g(l.wanIpAddress));j.ipv6WanIpAddress(g(l.ipv6WanIpAddress))}else{
  if(k==2){j.wanIpAddress(g(l.wanIpAddress));j.ipv6WanIpAddress(g(l.ipv6WanIpAddress))}else{
  if(k==3){j.wanIpAddress(g(l.wanIpAddress));j.ipv6WanIpAddress(g(l.ipv6WanIpAddress))}else{
  j.wanIpAddress("— —");j.ipv6WanIpAddress("— —")}}}
  j.wifiRange=i.observable("wifi_"+l.wifiRange)
}
function g(j){if(j&&j!=""){return j}else{return"— —"}}
function d(j){if(j=="ppp_disconnected"||j=="ppp_connecting"||j=="ppp_disconnecting"){return 0}else{if(j=="ppp_connected"){return 1}else{if(j=="ipv6_connected"){return 2}else{if(j=="ipv4_ipv6_connected"){return 3}}}}}
function c(j){if(j){return j+" dBm"}else{return"— —"}}
function h(){
  var j=e("#container")[0];
  i.cleanNode(j);
  var k=new b();
  i.applyBindings(k,j);
  addInterval(function(){
    f.getDeviceInfo({},function(l){
      k.signal(c(l.signal));
      k.ipAddress(g(l.ipAddress));
      k.wanIpAddress(g(l.wanIpAddress));
      k.ipv6WanIpAddress(g(l.ipv6WanIpAddress));
    })
  },1000)
}
return{init:h}});
