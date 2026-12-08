define(["jquery", "knockout", "config/config", "advanced/api", "text!tmpl/advanced/nav.html"], function ($, ko, config, api, nav) {
    "use strict";
    function mount(model, id, active) {
        var root = document.getElementById(id);
        model.alive = function () { return document.getElementById(id) === root; };
        model.later = function (callback, delay) {
            return window.setTimeout(function () { if (model.alive()) { callback(); } }, delay);
        };
        model.navItems = ko.observableArray([
            { hash: "#sleep_mode", label: "省电", visible: ko.observable(true) },
            { hash: "#router_setting", label: "路由", visible: ko.observable(true) },
            { hash: "#firewall", label: "防火墙", visible: ko.observable(true) },
            { hash: "#band_settings", label: "频段设置", visible: ko.observable(true) },
            { hash: "#at_command", label: "AT命令", visible: ko.observable(true) },
            { hash: "#advance3112", label: "IMEI修改", visible: ko.observable(true) },
            { hash: "#advance3113", label: "切卡设置", visible: ko.observable(true) },
            { hash: "#power_bank_mode", label: "充电宝模式", visible: ko.observable(true) },
            { hash: "#others", label: "其他", visible: ko.observable(true) }
        ]);
        model.activeNav = active;
        $(root).find(".advanced-nav").html(nav);
        ko.cleanNode(root); ko.applyBindings(model, root);
        api.get("user_web_disp_sim_esim_config")
            .done(function (data) {
                if (!model.alive()) { return; }
                if (String(data.user_web_disp_sim_esim_config) === "2") {
                    $.each(model.navItems(), function (_, item) {
                        if (item.hash === "#advance3113") { item.hash = "#advance3114"; }
                    });
                    model.navItems.valueHasMutated();
                }
            });
        return model;
    }
    function confirmAction(message, callback) {
        window.showConfirm("u15_confirm_message", callback);
        // Use the existing modal, image, button labels and focus handling. Insert dynamic text safely.
        $("#confirm .message").text(message);
    }
    function display(value) { return value === undefined || value === null || value === "" || String(value) === "2147483647" ? "—" : String(value); }
    return { mount: mount, confirm: confirmAction, display: display };
});
