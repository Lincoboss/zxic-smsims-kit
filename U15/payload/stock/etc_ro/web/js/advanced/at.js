define(["jquery", "knockout", "advanced/api", "advanced/common", "advanced/at-catalog"], function ($, ko, api, common, catalog) {
    "use strict";
    var log = ko.observable(""), busy = ko.observable(false), input = ko.observable(""), history = [], historyIndex = 0;
    function timestamp() {
        var date = new Date();
        function pad(value) { return value < 10 ? "0" + value : String(value); }
        return pad(date.getHours()) + ":" + pad(date.getMinutes()) + ":" + pad(date.getSeconds());
    }
    function append(message) {
        var text = log() + "[" + timestamp() + "] " + message + "\n";
        log(text.length > 200000 ? "（较早日志已截断）\n" + text.slice(-180000) : text);
    }
    function ViewModel() {
        var self = this;
        self.commands = catalog.commands; self.categories = catalog.categories;
        self.keyword = ko.observable(""); self.category = ko.observable("all");
        self.filteredCommands = ko.pureComputed(function () {
            var words = $.trim(self.keyword()).toLowerCase().split(/\s+/), category = self.category();
            return $.grep(self.commands, function (item) {
                if (category !== "all" && item.category !== category) { return false; }
                var text = (item.label + " " + item.command + " " + item.description + " " + item.categoryLabel).toLowerCase();
                return words.every(function (word) { return text.indexOf(word) >= 0; });
            });
        });
        self.filterChanged = function () {
            var list = document.getElementById("atCommandList"); if (list) { list.scrollTop = 0; }
        };
        self.log = log; self.command = input; self.busy = busy;
        self.message = ko.observable(""); self.error = ko.observable(false);
        self.chooseCommand = function (item) {
            input(item.command);
            var field = document.getElementById("atInput"); if (field) { field.focus(); }
        };
        function execute(command) {
            if (busy()) { return; }
            busy(true); self.error(false); self.message("正在等待设备返回…");
            append("> " + command);
            if (history[history.length - 1] !== command) { history.push(command); if (history.length > 100) { history.shift(); } }
            historyIndex = history.length;
            api.runAT(command).done(function (output) {
                append(output);
                if (self.alive()) { self.error(api.hasATError(output)); self.message(api.hasATError(output) ? "命令返回错误，详情见日志。" : "命令已返回。固件单次输出最多约 512 字节。"); }
            }).fail(function (message) {
                append("请求失败：" + message);
                if (self.alive()) { self.error(true); self.message(message); }
            }).always(function () { busy(false); if (self.alive()) { self.scrollLog(); } });
        }
        self.send = function () {
            if (busy()) { return; }
            var command = $.trim(input());
            if (!command) { self.message("请输入 AT 命令。"); self.error(true); return; }
            if (/[<>]/.test(command)) { self.message("请先替换命令中的 <参数> 占位内容。"); self.error(true); return; }
            if (!api.isValidAT(command)) { self.message("请输入一条 AT 命令（最多 120 个 ASCII 字符，不允许换行）。"); self.error(true); return; }
            var item = $.grep(self.commands, function (entry) { return entry.command.toUpperCase() === command.toUpperCase(); })[0];
            var query = item ? item.kind === "query" : /\?\s*$/.test(command);
            if (query) { execute(command); }
            else {
                common.confirm("执行命令 " + command + "？\n" + (item ? item.description : "该命令可能修改设备设置或中断连接，请确认后执行。"), function () {
                    if (self.alive()) { execute(command); }
                });
            }
        };
        self.commandKeydown = function (_, event) {
            if (event.keyCode === 38 || event.keyCode === 40) {
                if (!history.length) { return false; }
                historyIndex = Math.max(0, Math.min(history.length, historyIndex + (event.keyCode === 38 ? -1 : 1)));
                input(historyIndex === history.length ? "" : history[historyIndex]);
                return false;
            }
            return true;
        };
        self.scrollLog = function () {
            self.later(function () { var element = document.getElementById("atLog"); if (element) { element.scrollTop = element.scrollHeight; } }, 0);
        };
        self.clearLog = function () { log(""); self.message(""); self.error(false); };
        self.downloadLog = function () {
            var blob = new Blob([log()], { type: "text/plain;charset=utf-8" });
            var url = window.URL.createObjectURL(blob), link = document.createElement("a");
            link.href = url; link.download = "U15-AT-" + new Date().toISOString().replace(/[:.]/g, "-") + ".txt";
            document.body.appendChild(link); link.click(); document.body.removeChild(link);
            window.setTimeout(function () { window.URL.revokeObjectURL(url); }, 1000);
        };
    }
    return { init: function () {
        var model = common.mount(new ViewModel(), "u15AT", "#at_command"); model.scrollLog();
    } };
});
