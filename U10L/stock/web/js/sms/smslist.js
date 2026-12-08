define(["underscore", "jquery", "knockout", "config/config", "service", "lib/jquery/chosen.jquery"], function (W, z, R, D, d, H) {
    var n = 1;
    var f = false, M = false;
    var O = null, K = null, v = null, c = null, m = [], t = [], i = {}, A = {}, u = true;

    function P(X) {
        return d.getSMSMessages({
            page: 0,
            smsCount: 500,
            nMessageStoreType: 1,
            tags: 10,
            orderBy: "order by id desc"
        }, function (Y) {
            cleanSmsList();
            tryToDisableCheckAll(z("#smslist-checkAll", "#smsListForm"), Y.messages.length);
            D.dbMsgs = Y.messages;
            D.listMsgs = k(D.dbMsgs);
            X()
        }, function () {
            tryToDisableCheckAll(z("#smslist-checkAll", "#smsListForm"), 0);
            D.dbMsgs = [];
            D.listMsgs = [];
            cleanSmsList()
        })
    }

    cleanSmsList = function () {
        z("#smslist_container").empty()
    };

    function k(Y) {
        var X = {}, Z = [];
        D.listMsgs = [];
        m = [];
        z.each(Y, function (aa, ac) {
            if (ac.tag == "4" && ac.groupId != "") {
                m.push(ac);
                return
            }
            ac.target = ac.number;
            if (parseInt(ac.id, 10) > D.smsMaxId) {
                D.smsMaxId = ac.id
            }
            var ab = getLast8Number(ac.number);
            if (ab in X) {
                X[ab].push(ac)
            } else {
                X[ab] = [ac];
                Z.push(ac)
            }
        });
        Z = W.sortBy(Z, function (aa) {
            return 0 - parseInt(aa.id + "", 10)
        });
        z.each(Z, function (af, ad) {
            var ab = getLast8Number(ad.number);
            var ac = 0;
            var ae = false;
            for (var aa = 0; aa < X[ab].length; aa++) {
                if (X[ab][aa].isNew) {
                    ac++
                }
                if (X[ab][aa].tag == "4" && X[ab][aa].groupId == "") {
                    ae = true
                }
            }
            D.listMsgs.push({
                id: X[ab][0].id,
                name: "",
                number: X[ab][0].number,
                latestId: X[ab][0].id,
                totalCount: X[ab].length,
                newCount: ac,
                latestSms: X[ab][0].content,
                latestTime: X[ab][0].time,
                checked: false,
                itemId: getLast8Number(ab),
                groupId: X[ab][0].groupId,
                hasDraft: ae
            })
        });
        return D.listMsgs
    }

    function I() {
        var X = d.getPhoneBooks({page: 0, data_per_page: 2000, orderBy: "name", isAsc: true});
        if (z.isArray(X.pbm_data) && X.pbm_data.length > 0) {
            D.phonebook = X.pbm_data
        }
        B()
    }

    function B() {
        var af = z("#chosenUserList .chzn-select-deselect");
        af.empty();
        var X = [];
        var al = [];
        var am = [];
        for (var ah = 0; ah < D.phonebook.length; ah++) {
            var ab = D.phonebook[ah];
            var Y = getLast8Number(ab.pbm_number);
            if (z.inArray(Y, am) == -1 && z.trim(Y) != "") {
                X.push(new Option(ab.pbm_name + "/" + ab.pbm_number, Y, false, true));
                if (z.inArray(Y, al) == -1) {
                    al.push(Y)
                }
                am.push(Y)
            }
        }
        var ad = [];
        for (var ag = 0; ag < m.length; ag++) {
            if (z.inArray(m[ag].groupId, ad) == -1) {
                ad.push(m[ag].groupId);
                var ae = m[ag];
                i[m[ag].groupId] = [ae]
            } else {
                var ae = m[ag];
                i[m[ag].groupId].push(ae)
            }
            var aa = getLast8Number(m[ag].number);
            if (z.inArray(aa, al) == -1) {
                X.push(new Option(m[ag].number, aa));
                al.push(aa)
            }
        }
        for (var ak in i) {
            var Z = i[ak];
            var an = Z[Z.length - 1];
            an.draftShowName = "";
            an.draftShowNameTitle = "";
            z.each(Z, function (ap, ar) {
                var aq = getShowNameByNumber(ar.number);
                an.draftShowName += (ap == 0 ? "" : ";") + aq;
                an.draftShowNameTitle += (ap == 0 ? "" : ";") + aq
            });
            var aj = 45;
            if (getEncodeType(an.draftShowName).encodeType == "UNICODE") {
                aj = 30
            }
            an.draftShowName = an.draftShowName.length > aj ? an.draftShowName.substring(0, aj) + "..." : an.draftShowName;
            an.totalCount = Z.length;
            an.hasDraft = true;
            an.latestTime = an.time;
            t.push(an)
        }
        for (var ai = 0; ai < D.listMsgs.length; ai++) {
            var ao = D.listMsgs[ai];
            for (var ah = 0; ah < D.phonebook.length; ah++) {
                var ab = D.phonebook[ah];
                var Y = getLast8Number(ab.pbm_number);
                if (ao.itemId == Y) {
                    ao.name = ab.pbm_name;
                    for (var ag = 0; ag < X.length; ag++) {
                        if (Y == X[ag].value) {
                            X[ag].value = getLast8Number(ao.number);
                            X[ag].text = ab.pbm_name + "/" + ao.number;
                            break
                        }
                    }
                    break
                }
            }
            if (z.inArray(ao.itemId, al) == -1) {
                X.push(new Option(ao.number, getLast8Number(ao.number)));
                al.push(ao.itemId)
            }
        }
        var ac = "";
        z.each(X, function (ap, aq) {
            ac += "<option value='" + aq.value + "'>" + aq.text + "</option>"
        });
        af.append(ac);
        af.chosen({max_selected_options: 5, search_contains: true, width: "694px"});
        y();
        V();
        f = true
    }

    function y() {
        if (K == null) {
            K = z.template("smsListTmpl", z("#smsListTmpl"))
        }
        z.tmpl("smsListTmpl", {data: D.listMsgs}).translate().appendTo("#smslist_container");
        if (D.HAS_PHONEBOOK) {
            z(".sms-add-contact-icon").removeClass("hide")
        } else {
            z(".sms-add-contact-icon").addClass("hide")
        }
    }

    function V() {
        if (t.length == 0) {
            return false
        }
        if (K == null) {
            K = z.template("smsListTmpl", z("#smsListTmpl"))
        }
        z.tmpl("smsListTmpl", {data: t}).translate().prependTo("#smslist_container")
    }

    function h() {
        var X = [];
        var Y = W.range((n - 1) * 5, n * 5);
        z.each(Y, function (Z, aa) {
            if (D.listMsgs[aa]) {
                X.push(D.listMsgs[aa])
            }
        });
        n++;
        if (K == null) {
            K = z.template("smsListTmpl", z("#smsListTmpl"))
        }
        z.tmpl("smsListTmpl", {data: X}).translate().appendTo("#smslist_container");
        renderCheckbox();
        if (X.length == 0) {
            disableBtn(z("#smslist-delete-all"));
            tryToDisableCheckAll(z("#smslist-checkAll", "#smsListForm"), 0)
        } else {
            enableBtn(z("#smslist-delete-all"));
            tryToDisableCheckAll(z("#smslist-checkAll", "#smsListForm"), 1)
        }
        if (n == 2 && window.innerHeight == z("body").height()) {
            h()
        }
        return X
    }

    checkboxClickHandler = function (X) {
        checkDeleteBtnStatus()
    };
    getSelectedItem = function () {
        var Y = [];
        var X = z("#smslist_container input:checkbox:checked");
        X.each(function (Z, aa) {
            Y.push(z(aa).val())
        });
        return Y
    };
    checkDeleteBtnStatus = function () {
        var X = getSelectedItem().length;
        if (X == 0) {
            disableBtn(z("#smslist-delete"))
        } else {
            enableBtn(z("#smslist-delete"))
        }
    };
    refreshClickHandler = function () {
        z("#smslist_container").empty();
        disableBtn(z("#smslist-delete"));
        disableCheckbox(z("#smslist-checkAll", "#smsListForm"));
        N();
        renderCheckbox()
    };
    deleteAllClickHandler = function () {
        showConfirm("confirm_data_delete", function () {
            showLoading("deleting");
            d.deleteAllMessages({location: "native_inbox"}, function (X) {
                cleanSmsList();
                tryToDisableCheckAll(z("#smslist-checkAll", "#smsListForm"), 0);
                successOverlay()
            }, function (X) {
                errorOverlay(X.errorText)
            })
        })
    };
    deleteSelectClickHandler = function () {
        showConfirm("confirm_data_delete", function () {
            showLoading("deleting");
            var Z = X();
            d.deleteMessage({ids: Z.ids}, function (aa) {
                Y(Z);
                disableBtn(z("#smslist-delete"));
                z("#checkbox-all").removeAttr("checked");
                renderCheckbox();
                successOverlay()
            }, function (aa) {
                errorOverlay(aa.errorText)
            })
        });

        function Y(Z) {
            var aa = Z.ids;
            var ab = [];
            z.each(D.dbMsgs, function (ac, ad) {
                if (z.inArray(ad.id, Z.normalIds) != -1) {
                    ab.push(ad.number)
                }
            });
            ab = W.uniq(ab);
            z.each(ab, function (ac, ad) {
                z("#smslist-item-" + getLast8Number(ad)).hide().remove()
            });
            z.each(Z.groups, function (ac, ad) {
                z("#smslist-item-" + ad).hide().remove()
            });
            synchSmsList(ab, aa)
        }

        function X() {
            var ad = [];
            var aa = [];
            var ab = [];
            var Z = [];
            var ac = getSelectedItem();
            z.each(ac, function (ae, ag) {
                var af = z("#checkbox" + ag);
                if (af.attr("groupid")) {
                    Z.push(af.attr("groupid"))
                } else {
                    ad.push(getLast8Number(af.attr("number")))
                }
            });
            z.each(D.dbMsgs, function (ae, af) {
                if (z.inArray(getLast8Number(af.number), ad) != -1 && (typeof af.groupId == "undefined" || W.isEmpty(af.groupId + ""))) {
                    aa.push(af.id);
                    ab.push(af.id)
                } else {
                    if (z.inArray(af.groupId + "", Z) != -1) {
                        aa.push(af.id)
                    }
                }
            });
            aa = W.uniq(aa);
            return {ids: aa, groups: Z, normalIds: ab}
        }
    };
    newMessageClickHandler = function () {
        z("#chosenUser1", "#smsChatRoom").addClass("hide");
        z("#chosenUser", "#smsChatRoom").show();
        cleanChatInput();
        E();
        z("select.chzn-select-deselect").val("").trigger("liszt:updated");
        z("#smslist-main").slideUp(function () {
            z("#smsChatRoom").slideDown(gotoBottom);
            clearChatList()
        })
    };
    chatCancelClickHandler = function () {
        if (D.CONTENT_MODIFIED.modified) {
            var Z = "sms_to_save_draft";
            var X = syncSelectAndChosen(z("select#chosenUserSelect"), z(".search-choice", "#chosenUserSelect_chzn"));
            var Y = !X || X.length == 0;
            if (Y) {
                Z = "sms_no_recipient"
            }
            if (Y) {
                showConfirm(Z, {
                    ok: function () {
                        if (!Y) {
                            C({content: z("#chat-input", "#smsChatRoom").val(), numbers: X, isFromBack: true})
                        }
                        D.resetContentModifyValue();
                        q()
                    }, no: function () {
                        if (Y) {
                            return true
                        }
                        D.resetContentModifyValue();
                        q()
                    }
                })
            } else {
                C({content: z("#chat-input", "#smsChatRoom").val(), numbers: X, isFromBack: true});
                D.resetContentModifyValue();
                q()
            }
            return false
        }
        q()
    };

    function q() {
        z("select.chzn-select-deselect").val("").trigger("liszt:updated");
        D.currentChatObject = null;
        z(".smslist-btns", "#smslist-main").removeClass("smsListFloatButs");
        z("#smsChatRoom").slideUp(function () {
            z("#smslist-main").slideDown()
        })
    }

    var r = null;
    addSendSmsError = function (X) {
        if (r) {
            window.clearTimeout(r);
            r = null
        }
        z("#sendSmsErrorLi").text(z.i18n.prop(X));
        r = addTimeout(function () {
            z("#sendSmsErrorLi").text("")
        }, 5000)
    };
    sendSmsClickHandler = function () {
        if (!u) {
            showAlert("sms_capacity_is_full_for_send");
            return
        }
        var Y = z("#chat-input", "#smsChatRoom");
        var ab = Y.val();
        if (ab == z.i18n.prop("chat_input_placehoder")) {
            Y.val("");
            ab = ""
        }
        var aa = syncSelectAndChosen(z("select#chosenUserSelect"), z(".search-choice", "#chosenUserSelect_chzn"));
        if (z.isArray(aa)) {
            aa = z.grep(aa, function (ad, ac) {
                return !W.isEmpty(ad)
            })
        }
        if (!aa || aa.length == 0) {
            addSendSmsError("sms_contact_required");
            return
        }
        if (aa.length + A.nvUsed > A.nvTotal) {
            showAlert({msg: "sms_capacity_will_full_just", params: [A.nvTotal - A.nvUsed]});
            return
        }
        if (aa.length == 1) {
            D.currentChatObject = getLast8Number(aa[0]);
            showLoading("sending")
        } else {
            if (aa.length > 1) {
                showLoading("sending", "<button id='sms_cancel_sending' onclick='cancelSending()' class='btn-1 btn-primary'>" + z.i18n.prop("sms_stop_sending") + "</button>");
                D.currentChatObject = null
            }
        }
        var X = 0;
        var Z = aa.length;
        T = true;
        disableBtn(z("#btn-send", "#inputpanel"));
        sendSms = function () {
            if (!T) {
                hideLoading();
                return
            }
            var ac = {id: -1, number: aa[X], content: ab, isNew: false};
            if (Z == 1) {
                z("#loading #loading_container").html("")
            }
            Z--;
            d.sendSMS({number: ac.number, message: ac.content, id: -1}, function (ae) {
                var ad = getLatestMessage() || {
                    id: parseInt(D.smsMaxId, 10) + 1,
                    time: transUnixTime(z.now()),
                    number: ac.number
                };
                D.smsMaxId = ad.id;
                ac.id = D.smsMaxId;
                ac.time = ad.time;
                ac.tag = 2;
                ac.hasDraft = false;
                if (aa.length > 1) {
                    ac.targetName = getNameOrNumberByNumber(ac.number)
                }
                addSendMessage(ac, X + 1 != aa.length);
                Q(ac);
                e(ac);
                tryToDisableCheckAll(z("#smslist-checkAll", "#smsListForm"), z(".smslist-item", "#smslist_container").length);
                gotoBottom();
                if (X + 1 == aa.length) {
                    updateChatInputWordLength();
                    enableBtn(z("#btn-send", "#inputpanel"));
                    hideLoading();
                    return
                }
                X++;
                sendSms()
            }, function (ad) {
                var ae = getLatestMessage() || {
                    id: parseInt(D.smsMaxId, 10) + 1,
                    time: transUnixTime(z.now()),
                    number: ac.number
                };
                D.smsMaxId = ae.id;
                ac.id = D.smsMaxId;
                ac.time = ae.time;
                ac.errorText = z.i18n.prop(ad.errorText);
                ac.tag = 3;
                ac.target = ac.number;
                ac.hasDraft = false;
                if (aa.length > 1) {
                    ac.targetName = getNameOrNumberByNumber(ac.number)
                }
                addSendMessage(ac, X + 1 != aa.length);
                Q(ac);
                e(ac);
                tryToDisableCheckAll(z("#smslist-checkAll", "#smsListForm"), z(".smslist-item", "#smslist_container").length);
                gotoBottom();
                if (X + 1 == aa.length) {
                    updateChatInputWordLength();
                    enableBtn(z("#btn-send", "#inputpanel"));
                    hideLoading();
                    return
                }
                X++;
                sendSms()
            })
        };
        sendSms()
    };
    var T = true;
    cancelSending = function () {
        T = false;
        z("#loading #loading_container").html(z.i18n.prop("sms_cancel_sending"))
    };
    getLatestMessage = function () {
        var Y = d.getSMSMessages({page: 0, smsCount: 5, nMessageStoreType: 1, tags: 10, orderBy: "order by id desc"});
        if (Y.messages.length > 0) {
            for (var X = 0; X < Y.messages.length; X++) {
                if (Y.messages[X].tag == "2" || Y.messages[X].tag == "3") {
                    return Y.messages[X]
                }
            }
            return null
        } else {
            return null
        }
    };

    function Q(Z) {
        if (D.dbMsgs.length == 0) {
            D.dbMsgs = [Z]
        } else {
            for (var Y = 0; Y < D.dbMsgs.length; Y++) {
                if (D.dbMsgs[Y].id == Z.id) {
                    D.dbMsgs[Y] = Z;
                    return
                } else {
                    var X = [Z];
                    z.merge(X, D.dbMsgs);
                    D.dbMsgs = X;
                    return
                }
            }
        }
    }

    function e(ae, ab, X) {
        if ((!ae || !ae.number) && !ab) {
            return
        }
        var ad = "";
        if (ae && typeof ae.groupId != "undefined" && ae.groupId != "") {
            ad = ae.groupId
        } else {
            ad = getLast8Number(ab || ae.number)
        }
        var aa = z("#smslist-item-" + ad);
        if (aa && aa.length > 0) {
            var ac = aa.find(".smslist-item-total-count");
            var Z = ac.text();
            Z = Number(Z.substring(1, Z.length - 1));
            if (ab) {
                if (Z == 1 || ae == null) {
                    aa.hide().remove();
                    return
                } else {
                    ac.text("(" + (Z - (X || 1)) + ")");
                    aa.find(".smslist-item-draft-flag").addClass("hide")
                }
            } else {
                ac.text("(" + (Z + 1) + ")");
                if (ae.tag == "4") {
                    aa.find(".smslist-item-draft-flag").removeClass("hide")
                }
            }
            aa.find(".smslist-item-checkbox p.checkbox").attr("id", ae.id);
            aa.find(".smslist-item-checkbox input:checkbox").val(ae.id).attr("id", "checkbox" + ae.id);
            aa.find(".smslist-item-msg pre").text(ae.content);
            aa.find(".smslist-item-repeat span").die().click(function () {
                forwardClickHandler(ae.id)
            });
            aa.find("span.clock-time").text(ae.time);
            var Y = aa;
            aa.hide().remove();
            z("#smslist_container").prepend(Y.show())
        } else {
            if (K == null) {
                K = z.template("smsListTmpl", z("#smsListTmpl"))
            }
            ae.checked = false;
            ae.newCount = 0;
            ae.latestId = ae.id;
            ae.latestSms = ae.content;
            ae.latestTime = ae.time;
            if (ae.groupId == "" || typeof ae.groupId == "undefined") {
                ae.totalCount = 1
            }
            if (!ae.hasDraft) {
                ae.hasDraft = false
            }
            ae.itemId = ad;
            ae.name = getNameByNumber(ae.number);
            z.tmpl("smsListTmpl", {data: [ae]}).translate().prependTo("#smslist_container")
        }
        if (D.HAS_PHONEBOOK) {
            z(".sms-add-contact-icon").removeClass("hide")
        } else {
            z(".sms-add-contact-icon").addClass("hide")
        }
    }

    addSendMessage = function (X, Y) {
        if (c == null) {
            c = z.template("smsMeTmpl", z("#smsMeTmpl"))
        }
        z.tmpl("smsMeTmpl", X).appendTo("#chatlist");
        z("#chatlist").translate();
        if (!Y) {
            cleanChatInput()
        }
        clearMySmsErrorMessage(X.id)
    };
    clearMySmsErrorMessage = function (X) {
        addTimeout(function () {
            z("div.error", "#talk-item-" + X).text("")
        }, 3000)
    };
    var p = false;
    hidePopup = function () {
        z(".tagPopup").remove();
        p = false
    };
    clearChatList = function () {
        z("#chatlist").empty();
        updateChatInputWordLength()
    };
    dealContent = function (X) {
        if (D.HAS_PHONEBOOK) {
            return HTMLEncode(X).replace(/(\d{3,})/g, function (Z) {
                var Y = (new Date().getTime() + "").substring(6) + (getRandomInt(1000) + 1000);
                return "<a id='aNumber" + Y + "' href='javascript:openPhoneBook(\"" + Y + '", "' + Z + "\")'>" + Z + "</a>"
            })
        } else {
            return HTMLEncode(X)
        }
    };
    openPhoneBook = function (X, ab) {
        var ae = null;
        var ad = "";
        var ac = null;
        var aa = false;
        if (!X) {
            ae = z("#listNumber" + getLast8Number(ab));
            ad = ".smslist-item";
            ac = z("#smslist_container")
        } else {
            ae = z("#aNumber" + X);
            ad = ".msg_container";
            ac = z("#chatlist");
            aa = true
        }
        if (p) {
            hidePopup()
        }
        p = true;
        z("#tagPopup").remove();
        if (O == null) {
            O = z.template("addPhonebookTmpl", z("#addPhonebookTmpl"))
        }
        z.tmpl("addPhonebookTmpl", {number: ab}).appendTo(ac);
        var Y = ae.position();
        var ak = ae.closest(ad);
        var Z = ak.position();
        var aj = 0, ah = 0;
        if (aa) {
            var af = ac.width();
            var ai = ac.height();
            var ag = z("#innerTagPopup");
            aj = Z.left + Y.left;
            ah = Z.top + Y.top + 20;
            if (ag.width() + aj > af) {
                aj = af - ag.width() - 20
            }
            if (ai > 100 && ag.height() + ah > ai) {
                ah = ai - ag.height() - 5
            }
        } else {
            aj = Y.left;
            ah = Y.top
        }
        z("#innerTagPopup").css({top: ah + "px", left: aj + "px"});
        z("#quickSaveContactForm").translate().validate({
            submitHandler: function () {
                quickSaveContact(aa)
            }, rules: {name: "name_check", number: "phonenumber_check"}
        })
    };
    quickSaveContact = function () {
        var X = z(".tagPopup #innerTagPopup #name").val();
        var aa = z(".tagPopup #innerTagPopup #number").val();
        var Z = {
            index: -1,
            location: 1,
            name: X,
            mobile_phone_number: aa,
            home_phone_number: "",
            office_phone_number: "",
            mail: ""
        };
        var Y = d.getDevicePhoneBookCapacity();
        if (Y.pcPbmUsedCapacity >= Y.pcPbmTotalCapacity) {
            showAlert("device_full");
            return false
        }
        showLoading();
        d.savePhoneBook(Z, function (ab) {
            D.phonebook.push({pbm_name: X, pbm_number: aa});
            s(X, aa);
            hidePopup();
            successOverlay()
        }, function (ab) {
            errorOverlay()
        })
    };

    function s(Y, Z) {
        var X = getLast8Number(Z);
        z("div.smslist-item-name span", "#smslist-item-" + X).text(Y + "/" + Z);
        z("#listNumber" + X).hide()
    }

    deleteSingleItemClickHandler = function (Z, X) {
        if (X) {
            Y(Z)
        } else {
            showConfirm("confirm_data_delete", function () {
                showLoading("deleting");
                Y(Z)
            })
        }

        function Y(aa) {
            d.deleteMessage({ids: [aa]}, function (ab) {
                var ac = z(".smslist-item-delete", "#talk-item-" + aa).attr("target");
                z("#talk-item-" + aa).hide().remove();
                synchSmsList(null, [aa]);
                e(getPeopleLatestMsg(ac), ac);
                if (X) {
                    X()
                } else {
                    hideLoading()
                }
                tryToDisableCheckAll(z("#smslist-checkAll", "#smsListForm"), z(".smslist-item", "#smslist_container").length)
            }, function (ab) {
                if (X) {
                    X()
                } else {
                    hideLoading()
                }
            })
        }
    };

    function g(Y, X) {
        x();
        d.deleteMessage({ids: Y}, function (aa) {
            j(null, function () {
                L();
                S()
            });
            for (var Z = 0; Z < X.length; Z++) {
                e(getPeopleLatestMsg(X[Z]), X[Z], Y.length)
            }
            synchSmsList(null, Y);
            tryToDisableCheckAll(z("#smslist-checkAll", "#smsListForm"), z(".smslist-item", "#smslist_container").length)
        }, function (Z) {
            S()
        })
    }

    function G(Y, X) {
        d.deleteMessage({ids: Y}, function (Z) {
            synchSmsList(null, Y);
            z("#smslist-item-" + X).hide().remove();
            E();
            tryToDisableCheckAll(z("#smslist-checkAll", "#smsListForm"), z(".smslist-item", "#smslist_container").length)
        }, function (Z) {
        })
    }

    getCurrentChatObject = function () {
        var X = z("select.chzn-select-deselect").val();
        if (!X) {
            D.currentChatObject = null
        } else {
            if (X.length == 1) {
                D.currentChatObject = getLast8Number(X)
            } else {
                if (X.length > 1) {
                    D.currentChatObject = null
                }
            }
        }
        return D.currentChatObject
    };
    getPeopleLatestMsg = function (Y) {
        for (var X = 0; X < D.dbMsgs.length; X++) {
            if (!D.dbMsgs[X].groupId && getLast8Number(D.dbMsgs[X].number) == getLast8Number(Y)) {
                return D.dbMsgs[X]
            }
        }
        return null
    };
    resendClickHandler = function (ab) {
        if (!u) {
            showAlert("sms_capacity_is_full_for_send");
            return
        }
        showLoading("sending");
        z("div.error", "#talk-item-" + ab).text(z.i18n.prop("sms_resending"));
        var aa = z("div.smslist-item-resend", "#talk-item-" + ab).attr("target");
        var Z = z("div.J_content", "#talk-item-" + ab).text();
        for (var Y = 0; Y < D.dbMsgs.length; Y++) {
            if (D.dbMsgs[Y].id == ab) {
                Z = D.dbMsgs[Y].content
            }
        }
        disableBtn(z("#btn-send", "#inputpanel"));
        var X = {id: -1, number: aa, content: Z, isNew: false};
        d.sendSMS({number: X.number, message: X.content, id: -1}, function (ad) {
            var ac = getLatestMessage() || {
                id: parseInt(D.smsMaxId, 10) + 1,
                time: transUnixTime(z.now()),
                number: X.number
            };
            D.smsMaxId = ac.id;
            X.id = D.smsMaxId;
            X.time = ac.time;
            X.tag = 2;
            X.target = ac.number;
            X.targetName = getNameOrNumberByNumber(aa);
            Q(X);
            e(X);
            deleteSingleItemClickHandler(ab, function () {
                addSendMessage(X, true);
                updateChatInputWordLength();
                enableBtn(z("#btn-send", "#inputpanel"));
                hideLoading();
                gotoBottom()
            })
        }, function (ac) {
            var ad = getLatestMessage() || {
                id: parseInt(D.smsMaxId, 10) + 1,
                time: transUnixTime(z.now()),
                number: X.number
            };
            D.smsMaxId = ad.id;
            X.id = D.smsMaxId;
            X.time = ad.time;
            X.errorText = z.i18n.prop("sms_resend_fail");
            X.tag = 3;
            X.target = ad.number;
            X.targetName = getNameOrNumberByNumber(aa);
            Q(X);
            e(X);
            deleteSingleItemClickHandler(ab, function () {
                addSendMessage(X, true);
                updateChatInputWordLength();
                enableBtn(z("#btn-send", "#inputpanel"));
                hideLoading();
                gotoBottom()
            })
        })
    };
    gotoBottom = function () {
        z("#chatpanel .clear-container").animate({scrollTop: z("#chatlist").height()})
    };
    var J = 0;
    var U = false;

    function o() {
        n = 1;
        D.dbMsgs = [];
        D.listMsgs = null;
        D.smsMaxId = 0;
        D.phonebook = [];
        f = false;
        shownMsgs = [];
        U = false;
        J = 0;
        m = t = [];
        i = {}
    }

    function F() {
        showLoading("waiting");
        D.currentChatObject = null;
        var X = function () {
            d.getSMSReady({}, function (aa) {
                if (aa.sms_cmd_status_result == "2") {
                    z("input:button", "#smsListForm .smslist-btns").attr("disabled", "disabled");
                    hideLoading();
                    showAlert("sms_init_fail")
                } else {
                    if (aa.sms_cmd_status_result == "1") {
                        addTimeout(X, 1000)
                    } else {
                        if (D.HAS_PHONEBOOK) {
                            Z()
                        } else {
                            Y(false)
                        }
                    }
                }
            })
        };
        var Z = function () {
            d.getPhoneBookReady({}, function (aa) {
                if (aa.pbm_init_flag == "6") {
                    Y(false)
                } else {
                    if (aa.pbm_init_flag != "0") {
                        addTimeout(Z, 1000)
                    } else {
                        Y(true)
                    }
                }
            })
        };
        var Y = function (aa) {
            o();
            if (aa) {
                P(function () {
                    I();
                    hideLoading()
                })
            } else {
                P(function () {
                    D.phonebook = [];
                    if (!D.HAS_PHONEBOOK) {
                        B()
                    }
                    hideLoading()
                })
            }
            bindingEvents();
            a();
            window.scrollTo(0, 0);
            w()
        };
        X()
    }

    function w() {
        var X = z("#smsCapability");
        j(X);
        b();
        addInterval(function () {
            j(X);
            b()
        }, 5000)
    }

    function b() {
        var X = d.getStatusInfo();
        if (X.simStatus != "modem_init_complete") {
            disableBtn(z("#btn-send"));
            z("#sendSmsErrorLi").html('<span trans="no_sim_card_message">' + z.i18n.prop("no_sim_card_message") + "</span>");
            z("#chatpanel .smslist-item-resend:visible").hide()
        } else {
            enableBtn(z("#btn-send"));
            z("#chatpanel .smslist-item-resend:hidden").show()
        }
    }

    function j(X, Y) {
        d.getSmsCapability({}, function (Z) {
            if (X != null) {
                X.text("(" + (Z.nvUsed > Z.nvTotal ? Z.nvTotal : Z.nvUsed) + "/" + Z.nvTotal + ")")
            }
            u = Z.nvUsed < Z.nvTotal;
            A = Z;
            if (z.isFunction(Y)) {
                Y()
            }
        })
    }

    function N() {
        F()
    }

    bindingEvents = function () {
        var Z = z(window);
        var Y = z("#smslist-main .smslist-btns");
        var X = z("#mainContainer").offset().top;
        Z.unbind("scroll").scroll(function () {
            if (Z.scrollTop() > X) {
                Y.addClass("smsListFloatButs marginnone")
            } else {
                Y.removeClass("smsListFloatButs marginnone")
            }
        });
        z("#smslist_container p.checkbox").die().live("click", function () {
            checkboxClickHandler(z(this).attr("id"))
        });
        z("#smslist-checkAll", "#smsListForm").die().live("click", function () {
            checkDeleteBtnStatus()
        });
        z("#chat-input", "#smsChatRoom").die().live("drop", function () {
            z("#inputpanel .chatform").addClass("chatformfocus");
            var aa = z(this);
            aa.removeAttr("trans");
            if (aa.val() == z.i18n.prop("chat_input_placehoder")) {
                aa.val("")
            }
            updateChatInputWordLength()
        }).live("focusin", function () {
            z("#inputpanel .chatform").addClass("chatformfocus");
            var aa = z(this);
            aa.removeAttr("trans");
            if (aa.val() == z.i18n.prop("chat_input_placehoder")) {
                aa.val("")
            }
            updateChatInputWordLength()
        }).live("focusout", function () {
            z("#inputpanel .chatform").removeClass("chatformfocus");
            var aa = z(this);
            if (aa.val() == "" || aa.val() == z.i18n.prop("chat_input_placehoder")) {
                aa.val(z.i18n.prop("chat_input_placehoder")).attr("trans", "chat_input_placehoder")
            }
            updateChatInputWordLength()
        }).live("keyup", function () {
            updateChatInputWordLength()
        }).live("paste", function () {
            window.setTimeout(function () {
                updateChatInputWordLength()
            }, 0)
        }).live("cut", function () {
            window.setTimeout(function () {
                updateChatInputWordLength()
            }, 0)
        }).live("drop", function () {
            window.setTimeout(function () {
                updateChatInputWordLength()
            }, 0)
        }).live("contextmenu", function () {
            return false
        });
        z("select.chzn-select-deselect", "#smsChatRoom").die().live("change", function () {
            L()
        })
    };
    getShowNameByNumber = function (X) {
        for (var Y = 0; Y < D.phonebook.length; Y++) {
            if (getLast8Number(D.phonebook[Y].pbm_number) == getLast8Number(X)) {
                return D.phonebook[Y].pbm_name + "/" + X
            }
        }
        return X
    };
    getNameByNumber = function (X) {
        for (var Y = 0; Y < D.phonebook.length; Y++) {
            if (getLast8Number(D.phonebook[Y].pbm_number) == getLast8Number(X)) {
                return D.phonebook[Y].pbm_name
            }
        }
        return ""
    };
    getNameOrNumberByNumber = function (X) {
        for (var Y = 0; Y < D.phonebook.length; Y++) {
            if (D.phonebook[Y].pbm_number == X) {
                return D.phonebook[Y].pbm_name
            }
        }
        for (var Y = 0; Y < D.phonebook.length; Y++) {
            if (getLast8Number(D.phonebook[Y].pbm_number) == getLast8Number(X)) {
                return D.phonebook[Y].pbm_name
            }
        }
        return X
    };
    smsItemClickHandler = function (Z) {
        if (M) {
            return false
        }
        M = true;
        if (v == null) {
            v = z.template("smsOtherTmpl", z("#smsOtherTmpl"))
        }
        if (c == null) {
            c = z.template("smsMeTmpl", z("#smsMeTmpl"))
        }
        var Y = getShowNameByNumber(Z);
        z("#chosenUser", "#smsChatRoom").hide();
        z("#chosenUser1", "#smsChatRoom").addClass("hide");
        D.currentChatObject = getLast8Number(Z);
        setAsRead(Z);
        cleanChatInput();
        clearChatList();
        var X = z("select.chzn-select-deselect", "#smsChatRoom");
        var ab = z("option", X);
        var ac = false;
        for (var aa = 0; aa < ab.length; aa++) {
            var ad = ab[aa];
            if (getLast8Number(ad.value) == D.currentChatObject) {
                Z = ad.value;
                ac = true;
                break
            }
        }
        if (!ac) {
            X.append("<option value='" + D.currentChatObject + "' selected='selected'>" + Z + "</option>")
        }
        z("select.chzn-select-deselect").val(D.currentChatObject).trigger("liszt:updated");
        z("#smslist-main").slideUp(function () {
            z("#smsChatRoom").slideDown(function () {
                D.dbMsgs = W.sortBy(D.dbMsgs, function (ak) {
                    return 0 - ak.id
                });
                var af = [];
                var aj = [];
                var ae = [];
                var ah = false;
                for (var ag = D.dbMsgs.length - 1; ag >= 0; ag--) {
                    var ai = D.dbMsgs[ag];
                    if (W.indexOf(ae, ai.id) != -1) {
                        continue
                    }
                    if (getLast8Number(ai.number) == D.currentChatObject && W.isEmpty(ai.groupId)) {
                        ai.isNew = false;
                        ai.errorText = "";
                        ai.targetName = "";
                        if (ai.tag == "0" || ai.tag == "1") {
                            z.tmpl("smsOtherTmpl", ai).appendTo("#chatlist");
                            ae.push(ai.id);
                            aj.push(ai)
                        } else {
                            if (ai.tag == "2" || ai.tag == "3") {
                                z.tmpl("smsMeTmpl", ai).appendTo("#chatlist");
                                ae.push(ai.id);
                                aj.push(ai)
                            } else {
                                if (ai.tag == "4") {
                                    af.push(ai.id);
                                    z("#chat-input", "#smsChatRoom").val(ai.content).removeAttr("trans");
                                    updateChatInputWordLength();
                                    ah = true
                                }
                            }
                        }
                    } else {
                        ae.push(ai.id);
                        aj.push(ai)
                    }
                }
                z("#chatlist").translate();
                if (ah) {
                    z("#chosenUser", "#smsChatRoom").show();
                    z("#chosenUser1", "#smsChatRoom").addClass("hide")
                } else {
                    z("#chosenUser", "#smsChatRoom").hide();
                    z("#chosenUser1", "#smsChatRoom").removeClass("hide").html(Y)
                }
                D.dbMsgs = aj.reverse();
                if (af.length > 0) {
                    g(af, [Z])
                } else {
                    E()
                }
                b();
                gotoBottom();
                M = false
            })
        })
    };

    function E() {
        var X = z("#smsCapability");
        j(X);
        addTimeout(function () {
            if (!u) {
                showAlert("sms_capacity_is_full_for_send")
            }
        }, 2000)
    }

    cleanChatInput = function () {
        z("#chat-input", "#smsChatRoom").val(z.i18n.prop("chat_input_placehoder")).attr("trans", "chat_input_placehoder")
    };
    setAsRead = function (X) {
        var Y = [];
        z.each(D.dbMsgs, function (Z, aa) {
            if (getLast8Number(aa.number) == getLast8Number(X) && aa.isNew) {
                Y.push(aa.id);
                aa.isNew = false
            }
        });
        if (Y.length > 0) {
            d.setSmsRead({ids: Y}, function (Z) {
                if (Z.result) {
                    z("#smslist-item-" + getLast8Number(X) + " .smslist-item-new-count").text("").addClass("hide");
                    z("#smslist-item-" + getLast8Number(X) + " .smslist-item-msg pre").removeClass("txtBold")
                }
                z.each(D.listMsgs, function (aa, ab) {
                    if (ab.number == X && ab.newCount > 0) {
                        ab.newCount = 0
                    }
                })
            })
        }
    };
    forwardClickHandler = function (Z) {
        clearChatList();
        D.currentChatObject = null;
        z("#chosenUser1", "#smsChatRoom").addClass("hide");
        z("#chosenUser", "#smsChatRoom").show();
        for (var Y = 0; Y < D.dbMsgs.length; Y++) {
            if (D.dbMsgs[Y].id == Z) {
                var X = z("#chat-input", "#smsChatRoom");
                X.val(D.dbMsgs[Y].content);
                setInsertPos(X[0], D.dbMsgs[Y].content.length)
            }
        }
        updateChatInputWordLength();
        z("select.chzn-select-deselect").val("").trigger("liszt:updated");
        addTimeout(function () {
            z("#chosen-search-field-input").focus()
        }, 300);
        z("#smslist-main").slideUp(function () {
            z("#smsChatRoom").slideDown(gotoBottom)
        })
    };
    updateChatInputWordLength = function () {
        var al = z("#chat-input", "#smsChatRoom");
        var aj = al[0];
        var an = al.val();
        var ap = getEncodeType(an);
        var ad = ap.encodeType == "UNICODE" ? 335 : 765;
        if (an.length + ap.extendLen > ad) {
            var Y = aj.scrollTop;
            var X = getInsertPos(aj);
            var ag = an.length + ap.extendLen - ad;
            var ac = an.substr(X - ag > 0 ? X - ag : 0, ag);
            var Z = ac.split("").reverse();
            var ai = 0;
            var ab = 0;
            for (var ak = 0; ak < Z.length; ak++) {
                if (getEncodeType(Z[ak]).extendLen > 0) {
                    ai += 2
                } else {
                    ai++
                }
                if (ai >= ag) {
                    ab = ak + 1;
                    break
                }
            }
            var ao = X - ab;
            aj.value = an.substr(0, ao) + an.substr(X);
            if (aj.value.length > ad) {
                aj.value = aj.value.substr(0, ad)
            }
            setInsertPos(aj, ao);
            aj.scrollTop = Y
        }
        var ah = 0;
        var af = z(aj).val();
        var aq = {encodeType: "GSM7_default", extendLen: 0};
        if (af != z.i18n.prop("chat_input_placehoder")) {
            aq = getEncodeType(af)
        }
        var am = aq.encodeType == "UNICODE" ? 335 : 765;
        var aa = z("#inputcount", "#inputpanel");
        var ae = z("#inputItemCount", "#inputpanel");
        if (af.length + aq.extendLen >= am) {
            aa.addClass("colorRed");
            ae.addClass("colorRed")
        } else {
            z("#inputcount", "#inputpanel").removeClass("colorRed");
            z("#inputItemCount", "#inputpanel").removeClass("colorRed")
        }
        if ("" != af && z.i18n.prop("chat_input_placehoder") != af) {
            ah = af.length + aq.extendLen
        }
        aa.html("(" + ah + "/" + am + ")");
        ae.html("(" + getSmsCount(af) + "/5)");
        L()
    };

    function L() {
        var Y = z("#chat-input", "#smsChatRoom").val();
        if (u) {
            var Z = getSelectValFromChosen(z(".search-choice", "#chosenUserSelect_chzn"));
            var aa = !Z || Z.length == 0;
            var X = typeof Y != "undefined" && Y != "" && Y != z.i18n.prop("chat_input_placehoder");
            if (!X) {
                D.resetContentModifyValue();
                return
            }
            if (X && !aa) {
                D.CONTENT_MODIFIED.modified = true;
                D.CONTENT_MODIFIED.message = "sms_to_save_draft";
                D.CONTENT_MODIFIED.callback.ok = C;
                D.CONTENT_MODIFIED.callback.no = z.noop;
                D.CONTENT_MODIFIED.data = {content: z("#chat-input", "#smsChatRoom").val(), numbers: Z};
                return
            }
            if (X && aa) {
                D.CONTENT_MODIFIED.modified = true;
                D.CONTENT_MODIFIED.message = "sms_no_recipient";
                D.CONTENT_MODIFIED.callback.ok = z.noop;
                D.CONTENT_MODIFIED.callback.no = function () {
                    return true
                };
                return
            }
        } else {
            D.resetContentModifyValue()
        }
    }

    function C(Y) {
        var aa = new Date();
        var Z = {
            index: -1,
            currentTimeString: getCurrentTimeString(aa),
            groupId: Y.numbers.length > 1 ? aa.getTime() : "",
            message: Y.content,
            numbers: Y.numbers
        };
        d.saveSMS(Z, function () {
            if (Y.isFromBack) {
                X(Y.numbers)
            } else {
                successOverlay("sms_save_draft_success")
            }
        }, function () {
            errorOverlay("sms_save_draft_failed")
        });

        function X(ab) {
            d.getSMSMessages({
                page: 0,
                smsCount: 5,
                nMessageStoreType: 1,
                tags: 4,
                orderBy: "order by id desc"
            }, function (ah) {
                if (ah.messages && ah.messages.length > 0) {
                    var ag = "", ai = "", ac = "", aj = 0, ae = [];
                    for (; aj < ah.messages.length; aj++) {
                        var ad = ah.messages[aj];
                        for (var af = 0; af < ab.length; af++) {
                            var ak = ab[af];
                            if (ak.indexOf(ad.number) == 0) {
                                ad.number = ak
                            }
                        }
                        if (ag != "" && ag != ad.groupId) {
                            break
                        }
                        Q(ad);
                        if (ad.groupId == "") {
                            break
                        } else {
                            ag = ad.groupId;
                            var am = getShowNameByNumber(ad.number);
                            ai += (aj == 0 ? "" : ";") + am;
                            ac += (aj == 0 ? "" : ";") + am
                        }
                        ae.push(ad)
                    }
                    if (ag == "") {
                        var ad = ah.messages[0];
                        ad.hasDraft = true;
                        e(ad)
                    } else {
                        var ad = ah.messages[0];
                        var al = 45;
                        if (getEncodeType(ai).encodeType == "UNICODE") {
                            al = 30
                        }
                        ad.draftShowNameTitle = ac;
                        ad.draftShowName = ai.length > al ? ai.substring(0, al) + "..." : ai;
                        ad.hasDraft = true;
                        ad.totalCount = aj;
                        i[ag] = ae;
                        e(ad)
                    }
                    tryToDisableCheckAll(z("#smslist-checkAll", "#smsListForm"), z(".smslist-item", "#smslist_container").length);
                    successOverlay("sms_save_draft_success")
                }
            }, function () {
            })
        }
    }

    draftSmsItemClickHandler = function (Z) {
        if (M) {
            return false
        }
        M = true;
        var ab = i[Z];
        var X = [];
        var aa = [];
        for (var Y = 0; ab && Y < ab.length; Y++) {
            X.push(getLast8Number(ab[Y].number));
            aa.push(ab[Y].id + "")
        }
        z("#chosenUser", "#smsChatRoom").show();
        z("#chosenUser1", "#smsChatRoom").addClass("hide").html("");
        z("select.chzn-select-deselect").val(X).trigger("liszt:updated");
        z("#chat-input", "#smsChatRoom").val(ab[0].content);
        updateChatInputWordLength();
        clearChatList();
        G(aa, Z);
        z("#smslist-main").slideUp(function () {
            z("#smsChatRoom").slideDown(function () {
                j(null, function () {
                    L()
                });
                gotoBottom();
                M = false
            })
        })
    };
    deletePhoneMessageClickHandler = function (X) {
        showConfirm("confirm_data_delete", function () {
            showLoading("deleting");
            var Y = [];
            z.each(D.dbMsgs, function (Z, aa) {
                if (aa.number == X) {
                    Y.push(aa.id)
                }
            });
            d.deleteMessage({ids: Y}, function (Z) {
                z("#smslist-item-" + getLast8Number(X)).hide().remove();
                synchSmsList([X], Y);
                successOverlay();
                tryToDisableCheckAll(z("#smslist-checkAll", "#smsListForm"), z(".smslist-item", "#smslist_container").length)
            }, function (Z) {
                errorOverlay(Z.errorText)
            })
        })
    };
    synchSmsList = function (Z, X) {
        if (Z && Z.length > 0) {
            D.listMsgs = z.grep(D.listMsgs, function (ab, aa) {
                return z.inArray(ab.number, Z) == -1
            })
        }
        if (X && X.length > 0) {
            var Y = [];
            z.each(D.dbMsgs, function (aa, ab) {
                if (z.inArray(ab.id, X) == -1) {
                    Y.push(ab)
                }
            });
            D.dbMsgs = Y
        }
    };

    function a() {
        var Y = z(".smslist-item");
        var X;
        if (Y.length > 0) {
            X = Y[Y.length - 1]
        } else {
            X = Y[0]
        }
        J = X ? X.offsetTop : 600
    }

    function l() {
        if (f && !U && J < (z(window).scrollTop() + z(window).height()) && z(".smslist-item").length != D.listMsgs.length) {
            U = true;
            addTimeout(function () {
                removeChecked("smslist-checkAll");
                h();
                a();
                U = false
            }, 100)
        }
    }

    function x() {
        disableBtn(z("#btn-back"));
        z("a", "#left").bind("click", function () {
            return false
        });
        z("a", "#list-nav").bind("click", function () {
            return false
        })
    }

    function S() {
        enableBtn(z("#btn-back"));
        z("a", "#left").unbind("click");
        z("a", "#list-nav").unbind("click")
    }

    return {init: N}
});