/* 短信转发内嵌页控制器：地址输入、连接测试、连接成功后加载 iframe */
define([], function () {
	return {
		init: function () {
			var host = location.hostname;
			var KEY = 'smswebhook_addr';
			var dot = document.getElementById('sf_dot');
			if (!dot) return;
			var state = document.getElementById('sf_state');
			var input = document.getElementById('sf_addr');
			var conn = document.getElementById('sf_conn');
			var err = document.getElementById('sf_err');
			var view = document.getElementById('sf_view');

			input.placeholder = 'http://' + host + ':32095';

			function norm(raw) {
				var s = (raw || '').replace(/^\s+|\s+$/g, '');
				if (!s) return '';
				if (!/^https?:\/\//i.test(s)) s = 'http://' + s;
				return s.replace(/\/+$/, '');
			}

			function saved() {
				try { return fixHost(norm(localStorage.getItem(KEY) || '')); } catch (e) { return ''; }
			}

			/* 设备访问 IP 可能不同：历史保存地址若主机不一致，换成当前访问 IP，保留端口 */
			function fixHost(a) {
				var m = a.match(/^(https?:\/\/)([^\/:]+)(:\d+)?/i);
				if (!m) return '';
				if (m[2].toLowerCase() === host.toLowerCase()) return a;
				return m[1] + host + (m[3] || '');
			}

			function save(a) {
				try { localStorage.setItem(KEY, a); } catch (e) {}
			}

			function setState(t, cls) {
				state.textContent = t;
				dot.className = 'sf-dot' + (cls ? ' ' + cls : '');
			}

			function showErr(t) {
				err.textContent = t || '';
				err.style.display = t ? 'block' : 'none';
			}

			function toTop() {
				try {
					window.scrollTo(0, 0);
					document.documentElement.scrollTop = 0;
					document.body.scrollTop = 0;
					var all = document.querySelectorAll('div');
					for (var i = 0; i < all.length; i++) {
						if (all[i].scrollTop > 0) all[i].scrollTop = 0;
					}
					if (view && view.contentWindow) view.contentWindow.scrollTo(0, 0);
				} catch (e) {}
			}

			function load(a) {
				view.src = a + '/embed';
				setTimeout(toTop, 0);
				setTimeout(toTop, 300);
			}

			setTimeout(toTop, 0);
			setTimeout(toTop, 300);

			function testAddr(a) {
				return new Promise(function (resolve) {
					var done = false;
					var ctrl = window.AbortController ? new AbortController() : null;
					var timer = setTimeout(function () {
						if (done) return;
						done = true;
						if (ctrl) ctrl.abort();
						resolve(false);
					}, 2500);
					fetch(a + '/api/status', {
						cache: 'no-store',
						signal: ctrl ? ctrl.signal : undefined
					}).then(function (r) {
						return r.json();
					}).then(function (j) {
						if (done) return;
						done = true;
						clearTimeout(timer);
						resolve(!!(j && j.app === 'smswebhook'));
					}).catch(function () {
						if (done) return;
						done = true;
						clearTimeout(timer);
						resolve(false);
					});
				});
			}

			function connect(raw) {
				var a = norm(raw);
				showErr('');
				if (!a) {
					setState('请输入访问地址，例如 http://' + host + ':32095', 'err');
					return Promise.resolve(false);
				}
				input.value = a;
				setState('正在连接 ' + a + ' …', '');
				return testAddr(a).then(function (ok) {
					if (ok) {
						save(a);
						setState('短信转发已连接（' + a + '）', 'on');
						load(a);
						return true;
					}
					setState('短信转发未连接', 'err');
					showErr('连接失败：无法访问 ' + a + '，请检查服务是否运行、端口是否正确后重试。');
					view.src = 'about:blank';
					return false;
				});
			}

			function auto() {
				var list = [];
				function add(a) {
					a = norm(a);
					if (a && list.indexOf(a) < 0) list.push(a);
				}
				var m = location.search.match(/[?&]addr=([^&]+)/);
				if (m) add(decodeURIComponent(m[1]));
				add(saved());
				add('http://' + host + ':32095');

				var idx = 0;
				function next() {
					if (idx >= list.length) {
						input.value = saved() || ('http://' + host + ':32095');
						setState('短信转发未连接', 'err');
						showErr('连接失败：未找到短信转发服务，请检查地址和端口后重试。');
						view.src = 'about:blank';
						return;
					}
					var a = list[idx++];
					setState('正在连接 ' + a + ' …', '');
					testAddr(a).then(function (ok) {
						if (ok) {
							input.value = a;
							save(a);
							setState('短信转发已连接（' + a + '）', 'on');
							load(a);
						} else {
							next();
						}
					});
				}
				next();
			}

			conn.onclick = function () {
				connect(input.value);
			};
			input.onkeydown = function (e) {
				if (e.keyCode === 13) connect(input.value);
			};

			var m0 = location.search.match(/[?&]addr=([^&]+)/);
			input.value = norm(m0 ? decodeURIComponent(m0[1]) : (saved() || ('http://' + host + ':32095')));
			auto();
		}
	};
});
