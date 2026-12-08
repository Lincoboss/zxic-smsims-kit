define(function () {
    "use strict";
    // Standard commands: ETSI TS 127 007 / 127 005. U15 commands: supplied APK and firmware.
    // https://www.etsi.org/deliver/etsi_ts/127000_127099/127007/19.05.00_60/ts_127007v190500p.pdf
    // https://www.etsi.org/deliver/etsi_ts/127000_127099/127005/17.00.00_60/ts_127005v170000p.pdf
    var categories = [
        { value: "all", label: "全部分类" },
        { value: "device", label: "设备 / 终端" }, { value: "sim", label: "SIM / 身份" },
        { value: "network", label: "信号 / 网络" }, { value: "data", label: "拨号 / APN" },
        { value: "sms", label: "短信" }, { value: "u15", label: "U15 / 频段" }
    ];
    var rows = [
        ["device", "设备综合信息", "ATI", "查询型号、版本等标识信息", 1],
        ["device", "制造商", "AT+CGMI", "查询设备制造商"],
        ["device", "设备型号", "AT+CGMM", "查询模块型号", 1],
        ["device", "固件版本", "AT+CGMR", "查询固件版本", 1],
        ["device", "IMEI", "AT+CGSN", "查询设备识别号", 1],
        ["device", "设备能力", "AT+GCAP", "查询支持的能力"],
        ["device", "命令列表", "AT+CLAC", "查询固件支持的命令；U15 当前固件可能不支持"],
        ["device", "功能状态", "AT+CFUN?", "查询当前功能等级"],
        ["device", "功能等级范围", "AT+CFUN=?", "查询支持的功能等级"],
        ["device", "活动状态", "AT+CPAS", "查询设备活动状态"],
        ["device", "设备时钟", "AT+CCLK?", "查询当前时钟"],
        ["device", "错误报告模式", "AT+CMEE?", "查询详细错误报告设置"],
        ["device", "错误模式范围", "AT+CMEE=?", "查询支持的错误报告模式"],
        ["device", "字符集", "AT+CSCS?", "查询终端字符集"],
        ["device", "字符集范围", "AT+CSCS=?", "查询支持的字符集"],
        ["device", "电池状态", "AT+CBC", "查询模块电池信息；读数依固件实现"],
        ["sim", "SIM / PIN 状态", "AT+CPIN?", "查询 SIM 是否就绪或需要 PIN", 1],
        ["sim", "IMSI", "AT+CIMI", "查询 SIM 用户识别号", 1],
        ["sim", "本机号码", "AT+CNUM", "查询 SIM 保存的本机号码", 1],
        ["sim", "SIM 指令能力", "AT+CSIM=?", "查询通用 SIM 指令接口"],
        ["sim", "SIM 文件能力", "AT+CRSM=?", "查询受限 SIM 文件接口"],
        ["sim", "锁定类型范围", "AT+CLCK=?", "查询支持的锁定类型"],
        ["sim", "密码类型范围", "AT+CPWD=?", "查询支持的密码类型；不修改密码"],
        ["sim", "优选运营商", "AT+CPOL?", "查询 SIM 优选运营商列表"],
        ["sim", "运营商名称表", "AT+COPN", "查询运营商名称，返回可能较长"],
        ["network", "信号强度", "AT+CSQ", "查询 RSSI 和误码率", 1],
        ["network", "扩展信号质量", "AT+CESQ", "查询 RSRP / RSRQ 等编码值"],
        ["network", "当前运营商", "AT+COPS?", "查询运营商及网络选择方式", 1],
        ["network", "扫描运营商", "AT+COPS=?", "扫描可见运营商，耗时较长，可能超时"],
        ["network", "网络注册", "AT+CREG?", "查询电路域注册状态"],
        ["network", "分组域注册", "AT+CGREG?", "查询分组域注册状态"],
        ["network", "LTE 注册", "AT+CEREG?", "查询 LTE 注册状态", 1],
        ["network", "注册报告范围", "AT+CEREG=?", "查询支持的 LTE 注册报告模式"],
        ["network", "网络附着", "AT+CGATT?", "查询分组数据网络附着状态", 1],
        ["network", "网络制式设置", "AT+WS46?", "查询当前无线制式配置"],
        ["network", "网络制式范围", "AT+WS46=?", "查询支持的无线制式"],
        ["data", "APN / PDP 配置", "AT+CGDCONT?", "查询已定义的 PDP 上下文", 1],
        ["data", "PDP 参数范围", "AT+CGDCONT=?", "查询支持的上下文和 PDP 类型"],
        ["data", "数据连接状态", "AT+CGACT?", "查询 PDP 上下文激活状态"],
        ["data", "激活参数范围", "AT+CGACT=?", "查询支持的激活状态"],
        ["data", "全部 PDP 地址", "AT+CGPADDR", "查询已分配的 PDP 地址"],
        ["data", "上下文 1 地址", "AT+CGPADDR=1", "查询上下文 1 的 IP 地址"],
        ["data", "PDP 地址范围", "AT+CGPADDR=?", "查询可读取的上下文编号"],
        ["data", "动态 PDP 参数", "AT+CGCONTRDP", "查询活动上下文的 APN、地址和 DNS"],
        ["data", "上下文 1 参数", "AT+CGCONTRDP=1", "查询上下文 1 的动态网络参数"],
        ["data", "动态参数范围", "AT+CGCONTRDP=?", "查询支持的上下文编号"],
        ["data", "EPS QoS 配置", "AT+CGEQOS?", "查询 EPS 服务质量配置"],
        ["data", "EPS QoS 范围", "AT+CGEQOS=?", "查询支持的 EPS QoS 参数"],
        ["data", "卡速率 / AMBR", "AT+CGEQOSRDP=1", "查询上下文 1 的协商速率", 1],
        ["data", "次级上下文", "AT+CGDSCONT?", "查询次级 PDP 上下文"],
        ["data", "数据事件报告", "AT+CGEREP?", "查询数据事件报告设置"],
        ["sms", "短信存储", "AT+CPMS?", "查询存储区、已用及总容量", 1],
        ["sms", "短信存储范围", "AT+CPMS=?", "查询可用的短信存储区"],
        ["sms", "短信格式", "AT+CMGF?", "查询文本 / PDU 模式"],
        ["sms", "短信格式范围", "AT+CMGF=?", "查询支持的短信格式"],
        ["sms", "短信列表参数", "AT+CMGL=?", "查询短信列表支持的状态参数"],
        ["sms", "短信读取能力", "AT+CMGR=?", "查询支持的短信读取参数"],
        ["sms", "短信中心号码", "AT+CSCA?", "查询短信中心地址"],
        ["sms", "新短信通知", "AT+CNMI?", "查询新短信通知配置"],
        ["sms", "通知参数范围", "AT+CNMI=?", "查询支持的新短信通知方式"],
        ["sms", "文本短信参数", "AT+CSMP?", "查询短信有效期和编码等参数"],
        ["sms", "短信头显示", "AT+CSDH?", "查询短信头信息显示设置"],
        ["sms", "短信服务类型", "AT+CSMS?", "查询当前短信服务"],
        ["sms", "短信服务范围", "AT+CSMS=?", "查询支持的短信服务"],
        ["sms", "广播短信设置", "AT+CSCB?", "查询广播短信接收配置"],
        ["u15", "当前小区信息", "AT+ZNCELLINFO?", "U15 APK 使用的小区查询", 1],
        ["u15", "UE 信息", "AT+ZUEINFO?", "U15 APK 使用的 UE 信息查询", 1],
        ["u15", "发射功率", "AT+ZMAXTXPOWER?", "U15 APK 使用的发射功率查询", 1],
        ["u15", "LTE 频段配置", "AT+ZLTEBAND?", "查询九字节 LTE 频段掩码", 1],
        ["u15", "LTE 频段能力", "AT+ZLTEBAND=?", "查询支持频段，部分固件不提供"],
        ["u15", "IMEI 直接查询", "AT+IMEI?", "查询设备 IMEI；已通过本机只读验证", 1]
    ];
    var labels = {};
    categories.forEach(function (category) { labels[category.value] = category.label; });
    var commands = rows.map(function (row) {
        return { category: row[0], categoryLabel: labels[row[0]], label: row[1], command: row[2],
            description: row[3], common: !!row[4], kind: row[5] || "query" };
    });
    return { categories: categories, commands: commands };
});
