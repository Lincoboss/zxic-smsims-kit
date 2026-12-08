define(["jquery", "knockout", "advanced/api", "advanced/common"], function ($, ko, api, common) {
    "use strict";
    var lastConfirmedState = null;
    function ViewModel() {
        var self = this, pendingKey = "u15.imei.pendingTarget", pendingTarget = null;
        try {
            var storedTarget = window.sessionStorage.getItem(pendingKey);
            if (/^\d{15}$/.test(storedTarget || "")) { pendingTarget = storedTarget; }
        } catch (ignore) {}
        self.current = ko.observable(lastConfirmedState ? lastConfirmedState.current : "—"); self.newImei = ko.observable("");
        self.saved = ko.observable(lastConfirmedState ? lastConfirmedState.saved : "—");
        self.pending = ko.observable(!!lastConfirmedState && lastConfirmedState.saved !== lastConfirmedState.current);
        self.busy = ko.observable(false); self.message = ko.observable(""); self.error = ko.observable(false);
        self.canWrite = ko.observable(false);
        function rememberTarget(target) {
            pendingTarget = target;
            try { window.sessionStorage.setItem(pendingKey, target); } catch (ignore) {}
        }
        function clearTarget() {
            pendingTarget = null;
            try { window.sessionStorage.removeItem(pendingKey); } catch (ignore) {}
        }
        function notify(message, error) { self.message(message); self.error(!!error); }
        function displayState(data) {
            // Keep CGSN as the current value; the NV read must never replace it in that field.
            lastConfirmedState = { current: data.current, saved: data.saved };
            self.current(data.current); self.saved(data.saved); self.pending(data.saved !== data.current);
        }
        self.refresh = function () {
            if (self.busy()) { return; }
            self.busy(true); self.canWrite(false); notify("正在查询两条 IMEI 结果…");
            var status;
            api.get("imei,imei_enable,loginfo,cr_version").then(function (data) {
                if (!self.alive()) { return api.rejected("页面已关闭。"); }
                status = data;
                if (data.loginfo !== "ok") { return api.rejected(api.imeiWriteSupportError(data)); }
                return api.readImeiState();
            }).done(function (data) {
                if (!self.alive()) { return; }
                var supportError = api.imeiWriteSupportError(status);
                displayState(data);
                self.canWrite(!supportError);
                if (supportError) { notify(supportError, true); }
                else if (self.pending()) {
                    rememberTarget(data.saved);
                    notify("IMEI 已更新，但尚未生效，请手动重启设备后刷新确认。", true);
                } else if (pendingTarget && data.current !== pendingTarget) {
                    notify("两条查询一致，但与上次写入目标不一致，未确认修改成功。请检查设备是否恢复了旧值。", true);
                } else {
                    var wasPending = !!pendingTarget;
                    clearTarget();
                    notify(wasPending ? "两条查询均与写入目标一致，IMEI 修改已确认。" : "当前 IMEI 已从设备查询确认，两条查询一致。");
                }
            }).fail(function (message) {
                if (self.alive()) { notify("当前 IMEI 尚未查询确认，请刷新后再修改。" + message, true); }
            }).always(function () { if (self.alive()) { self.busy(false); } });
        };
        function verify(target, attempt, responseUnknown) {
            api.readImeiState().done(function (data) {
                if (!self.alive()) { return; }
                displayState(data);
                if (data.saved === target) { rememberTarget(target); }
                if (data.saved === target && data.current === target) {
                    notify("IMEI 写入已完成，两条查询均为新值。请手动重启设备后刷新，确认重启后仍然保留。");
                    self.newImei(""); self.canWrite(true); self.busy(false);
                } else if (data.saved === target) {
                    notify("IMEI 已更新，但尚未生效，请手动重启设备后刷新确认。", true);
                    self.newImei(""); self.canWrite(true); self.busy(false);
                } else if (attempt >= 2) {
                    self.canWrite(true);
                    notify(self.pending() ? (data.saved === target ? "IMEI 已更新，但尚未生效，请手动重启设备后刷新确认。" : "两条 IMEI 查询结果不一致，未确认修改成功。请手动重启后刷新检查。") :
                        (responseUnknown ? "写入响应未确认，实际 IMEI 与目标不一致，未确认修改成功。请刷新检查。" : "设备返回 OK，但实际 IMEI 与目标不一致，未确认修改成功。请刷新检查。"), true);
                    self.busy(false);
                } else { self.later(function () { verify(target, attempt + 1, responseUnknown); }, 1000); }
            }).fail(function (message) { if (self.alive()) { notify("修改请求已提交。" + message + "请重新连接后刷新确认。", true); self.busy(false); } });
        }
        self.save = function () {
            if (self.busy()) { return; }
            var target = $.trim(self.newImei());
            var validationError = api.imeiValidationError(target);
            if (validationError) { notify(validationError, true); return; }
            if (!self.canWrite()) { notify("请先刷新，确认当前 IMEI、登录状态和固件支持后再修改。", true); return; }
            if (!/^\d{15}$/.test(self.current())) { notify("请先读取有效的当前 IMEI 再修改。", true); return; }
            if (target === self.saved()) {
                notify(self.pending() ? "IMEI 已更新，但尚未生效，请手动重启设备后刷新确认。" : "新 IMEI 与当前值相同，无需修改。", self.pending()); return;
            }
            var expectedCurrent = self.current(), expectedSaved = self.saved();
            common.confirm((self.pending() ? "将已写入的新 IMEI 从 " : "将 IMEI 从 ") + expectedSaved + " 修改为 " + target + "？", function () {
                if (!self.alive() || self.busy() || !self.canWrite()) { return; }
                self.busy(true); self.canWrite(false); notify("正在检查设备状态、提交修改并回读确认…");
                api.writeImei(target, expectedCurrent, expectedSaved).done(function () {
                    if (self.alive()) { self.later(function () { verify(target, 0); }, 1000); }
                }).fail(function (message, detail) {
                    if (!self.alive()) { return; }
                    if (detail && detail.uncertain) {
                        notify(message + "正在回读确认结果…");
                        self.later(function () { verify(target, 0, true); }, 1000);
                    } else { notify(message, true); self.busy(false); }
                });
            });
        };
    }
    return { init: function () {
        var model = common.mount(new ViewModel(), "u15IMEI", "#advance3112"); model.refresh();
    } };
});
