# QQ 互联续授权离线回归

从仓库根目录运行 `sh sdk/account-tests/qq-consent/run.sh`。脚本默认使用已有的 macOS Debug Flutter 框架，也可把包含 `FlutterMacOS.framework` 的目录作为第一个参数。

回归以合成数据检查授权入口和回调的 `state`、Cookie 路径和 HttpOnly 属性、WebKit 非持久存储的隔离、TLS、两套内容规则的 WebKit 实际编译、子框导航、取消、超时和重放。测试进程仅使用非持久 Cookie 存储和规则编译器，无窗口、无真实账号。

匿名 `/oauth2.0/authorize` 会跳转到 `/oauth2.0/show?which=Login&display=pc&…`。窗口保留已校验的官方授权地址，不完整的授权地址由客户端用本轮参数构造 `/oauth2.0/authorize`。官方授权脚本从 `p_skey` 计算表单的 `g_tk`，并让 `ui` Cookie 与表单使用同一标识。 [官方授权页样式](https://imgcache.qq.com/open/connect/widget/pc/login/qlogin_v2.min.css?max_age=2592000&v=20210112) · [官方授权页脚本](https://imgcache.qq.com/c/=/open/connect/widget/pc/login/pt_adapt.js,qlogin_v2.js?v=20181229)

当官方页面的 `Q.isNeedLogin` 为真，用户点击「继续 QQ 登录」才开放原页面的登录子框。授权页和登录子框使用同一个临时存储。子框仅可访问核实的 `xui.ptlogin2.qq.com` 登录入口、`ssl.ptlogin2.graph.qq.com/check_sig` 与 `graph.qq.com/oauth2.0/login_jump`，并按资源类型加载固定的官方扫码路由及静态资源。`qq-web.cdn-go.cn` 和 `imgcache.qq.com` 的放行资源禁用 Cookie。动态验证码、遥测和本机探测路由仍被阻断。 [QQ 登录脚本](https://qq-web.cdn-go.cn/monorepo/526f1ebd/ptlogin/js/c_login_2.js) · [QQ 互联登录回跳](https://graph.qq.com/oauth2.0/login_jump)
