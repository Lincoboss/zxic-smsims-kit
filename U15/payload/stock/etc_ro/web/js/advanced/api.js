define(["jquery"], function ($) {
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
    return { get: get, set: set, runAT: runAT, isValidAT: isValidAT, rejected: rejected, hasATError: hasATError };
});
