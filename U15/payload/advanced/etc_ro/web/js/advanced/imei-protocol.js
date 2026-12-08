define([], function () {
    "use strict";
    // Verified against libatext.so twimeiWrite_act_func and libencryption.so create_crc_data.
    var firmware = "MU1502_BAK_4G030X_T3_FF023", table = [], indexByHighByte = [];
    for (var index = 0; index < 256; index++) {
        var value = index;
        for (var bit = 0; bit < 8; bit++) {
            value = (value >>> 1) ^ (value & 1 ? 0xedb88320 : 0);
        }
        table[index] = value >>> 0;
        indexByHighByte[value >>> 24] = index;
    }
    function hex(value, width) {
        return ("00000000" + (value >>> 0).toString(16)).slice(-width);
    }
    function checksum(imei) {
        if (typeof imei !== "string" || !/^\d{15}$/.test(imei)) { throw new Error("IMEI 必须为 15 位纯数字。"); }
        // The handler inserts ASCII '5' before digit 14, then reverses the sixteen digits.
        var seed = (imei.slice(0, 13) + "5" + imei.slice(13)).split("").reverse().join("");
        var first = Number(seed.slice(0, 8)), second = Number(seed.slice(8));
        var a = indexByHighByte[first >>> 24], b = indexByHighByte[second >>> 24];
        return hex((first ^ table[a]) << 8, 8) + hex((second ^ table[b]) << 8, 8) + hex(a, 2) + hex(b, 2);
    }
    function command(imei) { return "AT+IMEI=" + imei + "," + checksum(imei); }
    function supports(version) { return typeof version === "string" && version === firmware; }
    return { checksum: checksum, command: command, supports: supports };
});
