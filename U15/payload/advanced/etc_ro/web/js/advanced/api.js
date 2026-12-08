define(["jquery", "advanced/imei-protocol"], function ($, imeiProtocol) {
    "use strict";
    var queue = [], running = false, nextAT = 0;

    function rejected(message) {
        return $.Deferred().reject(message).promise();
    }

    function request(data, post, rawAT) {
        var result = $.Deferred();
        $.ajax({
            url: "/goform/goform_" + (post ? "set" : "get") + "_cmd_process",
            type: post ? "POST" : "GET",
            data: $.extend({ isTest: false }, data),
            dataType: "text", cache: false, timeout: 20000
        }).done(function (text) {
            var response;
            try { response = JSON.parse(text); }
            catch (error) {
                // This firmware escapes CR/LF but leaves quotes in AT output unescaped.
                var match = rawAT && /^\s*\{"result":"([\s\S]*)"\}\s*$/.exec(text);
                if (!match) { result.reject("设备返回了无法解析的数据，请确认管理登录仍有效。"); return; }
                response = { result: match[1].replace(/\\r/g, "\r").replace(/\\n/g, "\n") };
            }
            if (!response || typeof response !== "object" || $.isArray(response)) {
                result.reject("设备返回的数据格式不正确。"); return;
            }
            if (response.errorType || response.error || response.result === "not_login") {
                result.reject("设备拒绝了请求，请检查登录状态或接口是否可用。"); return;
            }
            result.resolve(response);
        }).fail(function (xhr, status) {
            result.reject(status === "timeout" ? "设备响应超时，请稍后刷新确认结果。" : "无法连接设备，请检查连接和管理登录。");
        });
        return result.promise();
    }

    function get(fields) { return request({ cmd: fields, multi_data: 1 }, false); }
    function set(data) {
        return request(data, true).then(function (response) {
            if (response.result !== "success") { return rejected("设备未接受设置（返回：" + String(response.result || "无结果") + "）。"); }
            return response;
        });
    }
    function pump() {
        if (running || !queue.length) { return; }
        running = true;
        window.setTimeout(function () {
            var job = queue.shift();
            request({ goformId: "EXECUTE_AT_COMMAND", at_cmd: job.command }, true, true)
                .done(function (response) {
                    var output = response.result;
                    if (typeof output !== "string" || !$.trim(output) || /^(failure|fail|error|[0-9])$/i.test($.trim(output))) {
                        job.result.reject("AT 接口未返回命令输出，请检查设备权限或固件支持。");
                    } else { job.result.resolve(output); }
                }).fail(function (message) { job.result.reject(message); })
                .always(function () { running = false; nextAT = Date.now() + 3000; pump(); });
        }, Math.max(0, nextAT - Date.now()));
    }
    function isValidAT(command) {
        return /^AT(?:[+&^%#][\x20-\x7e]*|[A-Z0-9][\x20-\x7e]*)?$/i.test(command) && command.length <= 120;
    }
    function runAT(command) {
        command = $.trim(command || "");
        if (!isValidAT(command)) {
            return rejected("请输入一条 AT 命令（最多 120 个 ASCII 字符，不允许换行）。");
        }
        var result = $.Deferred();
        queue.push({ command: command, result: result }); pump();
        return result.promise();
    }
    function hasATError(output) { return /(?:^|\r?\n)\s*(?:ERROR|\+CME ERROR|\+CMS ERROR|NO CARRIER)/i.test(output); }
    function parseImei(output) {
        var match = /(?:^|\r?\n)\s*(?:\+(?:IMEI|CGSN):\s*)?(\d{15})\s*(?=\r?\n|$)/i.exec(output || "");
        return match ? match[1] : null;
    }
    function readImeiCommand(command) {
        return runAT(command).then(function (output) {
            var imei = !hasATError(output) && parseImei(output);
            return imei ? { imei: imei, output: output } : rejected("设备未返回有效的 IMEI。" + $.trim(output));
        });
    }
    function readImei() { return readImeiCommand("AT+IMEI?"); }
    function readImeiCgsn() { return readImeiCommand("AT+CGSN"); }
    function readImeiState() {
        return readImei().then(function (saved) {
            return readImeiCgsn().then(function (current) { return { saved: saved.imei, current: current.imei }; });
        });
    }
    function imeiCheckDigit(prefix) {
        if (!/^\d{14}$/.test(prefix)) { return null; }
        // GSMA TS.06 section 5.1.5: Luhn check digit for the preceding fourteen digits.
        var sum = 0;
        for (var index = 0; index < prefix.length; index++) {
            var digit = Number(prefix.charAt(index));
            if (index % 2 === 1) { digit *= 2; if (digit > 9) { digit -= 9; } }
            sum += digit;
        }
        return String((10 - sum % 10) % 10);
    }
    function imeiValidationError(imei) {
        if (typeof imei !== "string" || !/^\d{15}$/.test(imei)) { return "IMEI 必须为 15 位纯数字。"; }
        var expected = imeiCheckDigit(imei.slice(0, 14));
        if (imei.charAt(14) !== expected) {
            return "IMEI 校验不通过：最后一位应为 " + expected + "，当前为 " + imei.charAt(14) + "。最后一位是校验位，不能单独随意修改。";
        }
        return null;
    }
    function imeiWriteSupportError(data) {
        if (!data || data.loginfo !== "ok") { return "管理登录已失效，请重新登录后刷新当前 IMEI。"; }
        if (!imeiProtocol.supports(data.cr_version)) {
            return "当前固件的 IMEI 写入协议尚未验证，已暂停写入。固件版本：" + String(data.cr_version || "未获取到") + "。";
        }
        return null;
    }
    function imeiWriteError(output) {
        var match = /\+CME ERROR:\s*(\d+)/i.exec(output), explanation = "";
        if (match && match[1] === "8003") { explanation = "设备拒绝了写入，请刷新确认当前 IMEI；如仍失败，需要继续检查固件写入限制。"; }
        if (match && match[1] === "8001") { explanation = "设备认为 IMEI 格式不正确。"; }
        if (match && match[1] === "6003") { explanation = "当前固件不支持此写入请求。"; }
        return "IMEI 写入未成功。" + explanation + "设备返回：" + $.trim(output);
    }
    function writeImei(imei, expectedCurrent, expectedSaved) {
        var validationError = imeiValidationError(imei);
        if (validationError) { return rejected(validationError); }
        return get("loginfo,cr_version").then(function (data) {
            var supportError = imeiWriteSupportError(data);
            return supportError ? rejected(supportError) : readImeiState();
        }).then(function (current) {
            if (expectedCurrent && current.current !== expectedCurrent) {
                return rejected("当前 IMEI 已发生变化，请刷新后重新确认修改。");
            }
            if (expectedSaved && current.saved !== expectedSaved) {
                return rejected("已写入的 IMEI 已发生变化，请刷新后重新确认修改。");
            }
            // A pending NV value can be replaced before reboot; compare against NV for a no-op.
            if (current.saved === imei) { return { alreadyTarget: true }; }
            // Both fields are required by the verified firmware; the checksum is separate from Luhn.
            return runAT(imeiProtocol.command(imei)).then(function (output) {
                if (hasATError(output) || !/(?:^|\r?\n)\s*OK\s*(?=\r?\n|$)/i.test(output)) {
                    return rejected(imeiWriteError(output));
                }
                return { output: output };
            }, function (message) {
                // The HTTP response may be lost after the device accepted the write. Never retry it.
                return $.Deferred().reject("写入响应未确认：" + message, { uncertain: true }).promise();
            });
        });
    }
    function parseMask(output) {
        var match = /\+ZLTEBAND:\s*(\d+(?:\s*,\s*\d+){8})(?=\s*(?:\r?\n|$))/i.exec(output || "");
        if (!match) { return null; }
        var bytes = $.map(match[1].split(","), function (part) { return Number($.trim(part)); });
        for (var i = 0; i < bytes.length; i++) { if (bytes[i] > 255) { return null; } }
        return bytes;
    }
    function bandsFromMask(bytes) {
        var bands = [];
        $.each(bytes || [], function (index, value) {
            for (var bit = 0; bit < 8; bit++) { if (value & (1 << bit)) { bands.push(index * 8 + bit + 1); } }
        });
        return bands;
    }
    function maskFromBands(bands) {
        var bytes = [0, 0, 0, 0, 0, 0, 0, 0, 0];
        $.each(bands, function (_, band) {
            if (band >= 1 && band <= 72) { bytes[Math.floor((band - 1) / 8)] |= 1 << ((band - 1) % 8); }
        });
        return bytes.join(",");
    }
    return { get: get, set: set, runAT: runAT, isValidAT: isValidAT, rejected: rejected, hasATError: hasATError,
        parseMask: parseMask, bandsFromMask: bandsFromMask, maskFromBands: maskFromBands,
        parseImei: parseImei, readImei: readImei, readImeiCgsn: readImeiCgsn, writeImei: writeImei,
        readImeiState: readImeiState,
        imeiWriteSupportError: imeiWriteSupportError,
        imeiCheckDigit: imeiCheckDigit, imeiValidationError: imeiValidationError };
});
