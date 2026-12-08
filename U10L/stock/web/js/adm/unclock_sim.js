define(["jquery", "service", "config/config", "knockout"], function (e, a, c, b) {
    function d() {
        var g = this;
        var h;
        var i = a.getDeviceInfo();
        g.unclock_sim = b.observable();
        g.save = function () {
            var j = {};
            j.card_key = g.unclock_sim();
            if (i.simcard_active_slot_temp == "0") {
                showPromptNoImg("NoNeedToChange")
            } else {
                a.SetSIM_UNLOCK_SIMCARD(j, function (k) {
                    if (k.result == "success") {
                        showPromptSUImg("Unlocking_successful")
                    } else {
                        errorOverlay()
                    }
                })
            }
        }
    }

    function f() {
        var g = e("#container")[0];
        b.cleanNode(g);
        var h = new d();
        b.applyBindings(h, g)
    }

    return {init: f}
});