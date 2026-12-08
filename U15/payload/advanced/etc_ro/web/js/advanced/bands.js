define(["jquery", "knockout", "advanced/api", "advanced/common"], function ($, ko, api, common) {
    "use strict";
    var nativeBands = [1, 2, 3, 4, 5, 7, 8, 17, 20, 28, 34, 38, 39, 40, 41];
    var cellFields = "network_provider,network_type,sub_network_type,nv_band,nv_bandwidth,nv_arfcn,nv_pci,nv_cellid,nv_globecellid,nv_enodbid,nv_rsrp,nv_rsrq,nv_sinr,CellLockSet,CellLockState,actionlte,uarfcnlte,cellParaIdlte";
    var bandFields = "LteBandLockSet,LteBandLockState," + $.map(nativeBands, function (band) { return "band_" + band + ",amt_band_" + band; }).join(",");
    function validNumber(value, max) { return /^\d+$/.test(String(value)) && Number(value) <= max; }
    function summary(bands) {
        if (!bands.length) { return "未查询到"; }
        if (bands.length === 72) { return "全部频段（B1–B72）"; }
        return $.map(bands, function (band) { return "B" + band; }).join(" / ");
    }
    function ViewModel() {
        var self = this, supported = [], nativeInfo = {}, cellSequence = 0;
        var cellReadBusy = false, cellTimer = null, cellDisposed = false, watchedCell = null;
        self.cellBusy = ko.observable(false); self.bandBusy = ko.observable(false);
        self.cellRefreshing = ko.observable(false);
        self.cellMessage = ko.observable(""); self.cellError = ko.observable(false);
        self.bandMessage = ko.observable("正在查询设备频段…"); self.bandError = ko.observable(false);
        self.currentBand = ko.observable("—"); self.cellRows = ko.observableArray([]);
        self.lockState = ko.observable("—"); self.lockTarget = ko.observable("—");
        self.arfcn = ko.observable(""); self.pci = ko.observable("");
        self.selectedBands = ko.observableArray([]); self.bandOptions = ko.observableArray([]);
        self.enabledSummary = ko.observable("—"); self.capabilityComplete = ko.observable(false);
        self.rawBands = ko.observable(""); self.showRaw = ko.observable(false);
        self.bandReady = ko.observable(false);
        self.cellReady = ko.observable(false); self.currentCell = null;
        function cellMessage(message, error) { self.cellMessage(message); self.cellError(!!error); }
        function bandMessage(message, error) { self.bandMessage(message); self.bandError(!!error); }
        function cellConfigMatches(target, data) {
            return target.actionlte === "0" ? data.actionlte === "0" || data.CellLockState === "UnLocked" :
                (data.actionlte === "1" || data.actionlte === "2" || data.CellLockState === "Locked") &&
                String(data.uarfcnlte) === target.uarfcnlte && String(data.cellParaIdlte) === target.cellParaIdlte;
        }
        function currentCellMatches(target, data) {
            return self.cellReady() && Number(data.nv_arfcn) === Number(target.uarfcnlte) &&
                Number(data.nv_pci) === Number(target.cellParaIdlte);
        }
        function updateCell(data) {
            self.currentCell = data;
            var current = common.display(data.nv_band);
            self.currentBand(current === "—" ? current : (/^B/i.test(current) ? current : "B" + current));
            self.cellRows([
                { name: "运营商", value: common.display(data.network_provider) },
                { name: "网络制式", value: common.display(data.sub_network_type || data.network_type) },
                { name: "当前频段", value: self.currentBand() },
                { name: "带宽", value: common.display(data.nv_bandwidth) },
                { name: "EARFCN / 频点", value: common.display(data.nv_arfcn) },
                { name: "PCI", value: common.display(data.nv_pci) },
                { name: "小区编号", value: common.display(data.nv_globecellid || data.nv_cellid) },
                { name: "基站编号", value: common.display(data.nv_enodbid) },
                { name: "RSRP", value: common.display(data.nv_rsrp) },
                { name: "RSRQ", value: common.display(data.nv_rsrq) },
                { name: "SINR", value: common.display(data.nv_sinr) }
            ]);
            var unlocked = data.CellLockState === "UnLocked" || data.actionlte === "0";
            var locked = !unlocked && (data.CellLockState === "Locked" || data.actionlte === "1" || data.actionlte === "2");
            self.lockState(unlocked ? "未锁定" : locked ? "已锁定" : common.display(data.CellLockState));
            self.lockTarget(locked ? "EARFCN " + common.display(data.uarfcnlte) + " / PCI " + common.display(data.cellParaIdlte) : "—");
            var network = String(data.sub_network_type || data.network_type || "");
            self.cellReady(/LTE|4G|^(?:FDD|TDD)$/i.test(network) && !/no[_ ]?service|limited/i.test(network) &&
                validNumber(data.nv_arfcn, 262143) && validNumber(data.nv_pci, 503));
            if (watchedCell && !cellConfigMatches(watchedCell, data)) { watchedCell = null; }
            if (watchedCell && currentCellMatches(watchedCell, data)) {
                watchedCell = null; cellMessage("已连接目标小区，小区信息已自动更新。");
            }
        }
        function scheduleCellRefresh() {
            window.clearTimeout(cellTimer);
            if (cellDisposed || !self.alive()) { return; }
            cellTimer = self.later(autoRefreshCell, 3000);
        }
        function autoRefreshCell() {
            if (cellDisposed || !self.alive()) { return; }
            if (document.hidden || self.cellBusy() || self.cellRefreshing() || cellReadBusy) { scheduleCellRefresh(); return; }
            var sequence = cellSequence;
            cellReadBusy = true;
            api.get(cellFields).done(function (data) {
                // A newer write/manual read takes precedence over this background snapshot.
                if (!cellDisposed && self.alive() && sequence === cellSequence) { updateCell(data); }
            }).always(function () {
                cellReadBusy = false; scheduleCellRefresh();
            });
        }
        self.startCellUpdates = function () {
            ko.utils.domNodeDisposal.addDisposeCallback(document.getElementById("u15Bands"), function () {
                cellDisposed = true; cellSequence++; window.clearTimeout(cellTimer);
            });
            scheduleCellRefresh();
        };
        self.refreshCell = function () {
            if (self.cellBusy() || self.cellRefreshing()) { return; }
            var sequence = ++cellSequence;
            self.cellRefreshing(true);
            api.get(cellFields).done(function (data) {
                if (!self.alive() || sequence !== cellSequence) { return; }
                updateCell(data);
                if (!watchedCell) { cellMessage("小区信息已刷新。"); }
            }).fail(function (message) { if (self.alive() && sequence === cellSequence) { cellMessage(message, true); } })
                .always(function () { if (self.alive()) { self.cellRefreshing(false); } });
        };
        function pollCell(target, attempt) {
            api.get(cellFields).done(function (data) {
                if (!self.alive()) { return; }
                updateCell(data);
                var verified = cellConfigMatches(target, data);
                if (verified) {
                    if (target.actionlte === "0") { cellMessage("已解除小区锁定，回读确认成功。"); }
                    else if (currentCellMatches(target, data)) { cellMessage("小区锁定配置已保存，当前已连接目标小区。"); }
                    else {
                        watchedCell = target;
                        cellMessage("小区锁定配置已保存，正在等待连接目标小区；小区信息会自动更新。");
                    }
                    self.cellBusy(false);
                }
                else if (data.CellLockSet === "CellLockFail" || data.CellLockSet === "LockCellFail" || attempt >= 7) {
                    cellMessage("设备已接收请求，但未回读到目标锁定状态，请刷新检查。", true); self.cellBusy(false);
                } else { self.later(function () { pollCell(target, attempt + 1); }, 1500); }
            }).fail(function (message) { if (self.alive()) { cellMessage(message, true); self.cellBusy(false); } });
        }
        function writeCell(target) {
            if (self.cellBusy()) { return; }
            self.cellBusy(true); cellSequence++; watchedCell = null;
            cellMessage("正在提交并确认小区锁定状态…");
            api.set($.extend({ goformId: "SET_LOCK_LTE_CELL_MODE" }, target)).done(function () {
                if (self.alive()) { self.later(function () { pollCell(target, 0); }, 1000); }
            }).fail(function (message) { if (self.alive()) { cellMessage(message, true); self.cellBusy(false); } });
        }
        self.lockManual = function () {
            if (self.cellBusy()) { return; }
            var arfcn = $.trim(self.arfcn()), pci = $.trim(self.pci());
            if (!validNumber(arfcn, 262143) || !validNumber(pci, 503)) {
                cellMessage("EARFCN 请输入 0–262143 的整数，PCI 请输入 0–503 的整数。", true); return;
            }
            common.confirm("锁定到 EARFCN " + arfcn + " / PCI " + pci + "？该小区不可用时可能断网。", function () {
                writeCell({ actionlte: "1", uarfcnlte: String(Number(arfcn)), cellParaIdlte: String(Number(pci)) });
            });
        };
        self.lockCurrent = function () {
            if (self.cellBusy()) { return; }
            // Re-query immediately before confirmation; never lock an old service cell.
            self.cellBusy(true); cellSequence++;
            api.get(cellFields).done(function (data) {
                if (!self.alive()) { return; }
                updateCell(data); self.cellBusy(false);
                if (!self.cellReady()) { cellMessage("未读到有效的当前 LTE 小区。", true); return; }
                self.arfcn(String(data.nv_arfcn)); self.pci(String(data.nv_pci)); self.lockManual();
            }).fail(function (message) { if (self.alive()) { cellMessage(message, true); self.cellBusy(false); } });
        };
        self.unlockCell = function () {
            writeCell({ actionlte: "0", uarfcnlte: "0", cellParaIdlte: "0" });
        };
        function nativeSupported(data) {
            var values = [];
            $.each(data, function (key, value) {
                var match = /^amt_band_(\d+)$/.exec(key);
                if (match && String(value) === "1" && Number(match[1]) <= 72) { values.push(Number(match[1])); }
            });
            return values;
        }
        function applyBandInfo(bytes, choices, complete, mode) {
            supported = choices.sort(function (a, b) { return a - b; });
            var enabled = mode === "at" ? api.bandsFromMask(bytes) : $.map(nativeBands, function (band) {
                return String(nativeInfo["band_" + band]) === "1" ? band : null;
            });
            self.writeMode = mode;
            self.enabledSummary(summary(enabled)); self.capabilityComplete(complete);
            self.bandOptions($.map(supported, function (band) { return { value: String(band), label: "B" + band }; }));
            self.selectedBands($.map(enabled, function (band) { return $.inArray(band, supported) >= 0 ? String(band) : null; }));
            self.bandReady(supported.length > 0);
            bandMessage(complete ? "已按设备返回展示支持的频段。" : "能力查询没有有效返回，仅展示当前允许的频段。");
        }
        function nativeFallback(message) {
            var choices = nativeSupported(nativeInfo);
            var hasValues = false;
            $.each(nativeBands, function (_, band) { if (nativeInfo["band_" + band] === "0" || nativeInfo["band_" + band] === "1") { hasValues = true; } });
            if (choices.length && hasValues) {
                applyBandInfo(null, choices, true, "native"); bandMessage("已使用固件频段接口查询支持的频段。");
            } else { self.bandReady(false); bandMessage(message || "没有查询到可用的频段设置接口。", true); }
            self.bandBusy(false);
        }
        self.refreshBands = function () {
            if (self.bandBusy()) { return; }
            nativeInfo = {};
            self.bandBusy(true); self.bandReady(false); bandMessage("正在查询当前配置和支持的频段…");
            api.get(bandFields).done(function (data) { nativeInfo = data; })
                .always(function () {
                    if (!self.alive()) { return; }
                    api.runAT("AT+ZLTEBAND?").done(function (output) {
                        if (!self.alive()) { return; }
                        self.rawBands(output);
                        var bytes = !api.hasATError(output) && api.parseMask(output);
                        if (!bytes) { nativeFallback("设备没有返回可识别的 9 字节频段配置。"); return; }
                        var known = nativeSupported(nativeInfo);
                        if (known.length) { applyBandInfo(bytes, known, true, "at"); self.bandBusy(false); return; }
                        api.runAT("AT+ZLTEBAND=?").done(function (capability) {
                            if (!self.alive()) { return; }
                            self.rawBands(output + "\n\n能力查询：\n" + capability);
                            var capMask = !api.hasATError(capability) && api.parseMask(capability);
                            var capList = !api.hasATError(capability) && /\+ZLTEBAND:\s*\((\d+(?:\s*,\s*\d+)*)\)/i.exec(capability);
                            var choices = capMask ? api.bandsFromMask(capMask) : capList ? $.map(capList[1].split(","), Number) : [];
                            choices = $.grep(choices, function (band, index) { return band >= 1 && band <= 72 && $.inArray(band, choices) === index; });
                            applyBandInfo(bytes, choices.length ? choices : api.bandsFromMask(bytes), choices.length > 0, "at"); self.bandBusy(false);
                        }).fail(function () { if (self.alive()) { applyBandInfo(bytes, api.bandsFromMask(bytes), false, "at"); self.bandBusy(false); } });
                    }).fail(function (message) { if (self.alive()) { nativeFallback(message); } });
                });
        };
        self.selectAll = function () {
            if (self.bandBusy() || !self.bandReady() || !self.capabilityComplete()) { return; }
            self.selectedBands($.map(supported, String)); bandMessage("已选择全部支持频段，点击“应用锁频”后生效。");
        };
        self.selectNone = function () {
            if (self.bandBusy() || !self.bandReady()) { return; }
            self.selectedBands([]); bandMessage("已清空选择，请至少选择一个频段后应用。");
        };
        function atWrite(desired) {
            api.runAT("AT+ZLTEBAND=" + desired).done(function (output) {
                if (!self.alive()) { return; }
                self.rawBands(output);
                if (api.hasATError(output)) { bandMessage("设备拒绝了锁频命令，请查看查询返回。", true); self.bandBusy(false); return; }
                api.runAT("AT+ZLTEBAND?").done(function (readback) {
                    if (!self.alive()) { return; }
                    self.rawBands(output + "\n\n回读：\n" + readback);
                    var actual = api.parseMask(readback);
                    if (!api.hasATError(readback) && actual && actual.join(",") === desired) {
                        applyBandInfo(actual, supported, self.capabilityComplete(), "at");
                        bandMessage("频段配置已写入并回读一致。若当前连接未切换，请重启设备后刷新。");
                    } else { bandMessage("写入后回读与目标不一致，请刷新确认当前配置。", true); }
                    self.bandBusy(false);
                }).fail(function (message) { if (self.alive()) { bandMessage(message, true); self.bandBusy(false); } });
            }).fail(function (message) { if (self.alive()) { bandMessage(message, true); self.bandBusy(false); } });
        }
        function pollNative(desired, attempt) {
            api.get(bandFields).done(function (data) {
                if (!self.alive()) { return; }
                var verified = true;
                $.each(nativeBands, function (_, band) { if (String(data["band_" + band]) !== desired["band" + band]) { verified = false; } });
                if (verified) { nativeInfo = data; applyBandInfo(null, supported, true, "native"); bandMessage("频段设置已回读确认。若当前连接未切换，请重启后刷新。"); self.bandBusy(false); }
                else if (data.LteBandLockSet === "LockBandFail" || attempt >= 7) { bandMessage("设备未回读到目标频段配置，请刷新检查。", true); self.bandBusy(false); }
                else { self.later(function () { pollNative(desired, attempt + 1); }, 1500); }
            }).fail(function (message) { if (self.alive()) { bandMessage(message, true); self.bandBusy(false); } });
        }
        self.saveBands = function () {
            if (self.bandBusy() || !self.bandReady()) { return; }
            var chosen = $.map(self.selectedBands(), Number);
            if (!chosen.length) { bandMessage("请至少选择一个频段。", true); return; }
            common.confirm("将允许使用的 LTE 频段设为 " + summary(chosen) + "？连接可能短暂中断。", function () {
                self.bandBusy(true); bandMessage("正在写入并回读确认频段配置…");
                if (self.writeMode === "at") { atWrite(api.maskFromBands(chosen)); }
                else {
                    var desired = { goformId: "SET_LOCK_LTE_BAND_MODE" };
                    $.each(nativeBands, function (_, band) { desired["band" + band] = $.inArray(band, chosen) >= 0 ? "1" : "0"; });
                    api.set(desired).done(function () { if (self.alive()) { self.later(function () { pollNative(desired, 0); }, 1000); } })
                        .fail(function (message) { if (self.alive()) { bandMessage(message, true); self.bandBusy(false); } });
                }
            });
        };
        self.toggleRaw = function () { self.showRaw(!self.showRaw()); };
    }
    return { init: function () {
        var model = common.mount(new ViewModel(), "u15Bands", "#band_settings");
        model.refreshCell(); model.refreshBands(); model.startCellUpdates();
    } };
});
