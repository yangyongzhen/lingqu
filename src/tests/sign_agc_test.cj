package lingqu.tests

import std.collection.*
import std.fs.*
import stdx.encoding.json.*
import lingqu.compiler.*

/*
 * 自动签名「路线 A」纯函数层单测（0.39.12）。
 *
 * 这些函数决定"我们拼出的 URL / 派生出的名字"是否与 DevEco / AGC 一致——
 * 错一个字符的后果不是报错，而是**静默地问错东西或写出对不上号的文件**，所以逐条钉住。
 * 期望值来自 docs/鸿蒙自动签名机制.md（其 §9 标注了每条事实的源码出处）与独立计算。
 */

@Test
public func testOauthLoginUrlShape(): Unit {
    let u = oauthLoginUrl(18766, "0123456789abcdef0123456789abcdef")
    @Assert(u.startsWith("https://cn.devecostudio.huawei.com/console/DevEcoIDE/apply?"), true)
    @Assert(u.contains("port=18766"), true)
    @Assert(u.contains("appid=1009"), true)          // DevEco 系列固定 appid
    @Assert(u.contains("code=0123456789abcdef"), true)
    // JWT 校验地址与登录页不同源，别混
    @Assert(jwtCheckUrl(), "https://cn.devecostudio.huawei.com/authrouter/auth/api/jwToken/check")
    // AGC 业务接口基址
    @Assert(agcUrl(AGC_CERT_LIST_PATH), "https://connect-api.cloud.huawei.com/api/cps/harmony-cert-manage/v1/cert/list")
}

@Test
public func testTempTokenCheckUrl(): Unit {
    let u = tempTokenCheckUrl("abc123")
    @Assert(u.contains("tempToken=abc123"), true)
    @Assert(u.contains("site=CN"), true)             // 只支持大陆站点
    @Assert(u.contains("version=1.0.0"), true)
    @Assert(u.contains("appid=1009"), true)
    // 浏览器可能拼上额外参数：按 & 截断（flutter 的 .split('&').first）
    let u2 = tempTokenCheckUrl("tok&extra=1")
    @Assert(u2.contains("tempToken=tok&"), true)
    @Assert(u2.contains("extra"), false)
}

@Test
public func testParseQueryParamsAndUrlCodec(): Unit {
    let q = parseQueryParams("tempToken=aa%3Dbb&siteId=1&quit=&state")
    @Assert(q.contains("tempToken"), true)
    @Assert(q.get("tempToken").getOrThrow(), "aa=bb")
    @Assert(q.get("siteId").getOrThrow(), "1")
    @Assert(q.get("quit").getOrThrow(), "")
    // 裸键（无 =）也要收下，值按空串
    @Assert(q.get("state").getOrThrow(), "")
    // 重复键保留第一次
    let dup = parseQueryParams("a=1&a=2")
    @Assert(dup.get("a").getOrThrow(), "1")
    // 空串 / 只有分隔符
    @Assert(parseQueryParams("").size, 0)
    @Assert(parseQueryParams("&&&").size, 0)
    // 编解码往返
    @Assert(urlDecode("a%2Fb+c"), "a/b c")
    @Assert(urlEncode("a/b c"), "a%2Fb%20c")         // 空格必须是 %20，不是 '+'
    @Assert(urlDecode("bad%zz"), "bad%zz")           // 非法转义原样保留，不抛
}

@Test
public func testJwtAndSiteChecks(): Unit {
    @Assert(isJwtShaped("aaa.bbb.ccc"), true)
    @Assert(isJwtShaped("a-b_c.d.e-f_1"), true)
    @Assert(isJwtShaped("aaa.bbb"), false)           // 两段不是 JWT
    @Assert(isJwtShaped("aaa.bbb.ccc.ddd"), false)   // 四段不是
    @Assert(isJwtShaped("aaa.bb b.ccc"), false)      // 含空格
    @Assert(isJwtShaped(""), false)
    // 只认中国大陆站点（字符串 "1"，不是数字）
    @Assert(isChinaSite("1"), true)
    @Assert(isChinaSite(" 1 "), true)
    @Assert(isChinaSite("2"), false)
    @Assert(isChinaSite(""), false)
}

@Test
public func testCertAndProvisionNaming(): Unit {
    // 证书名确定性：auto_debug_<teamId 去掉 \ / . :>.cer
    @Assert(certNameFor("abc123"), "auto_debug_abc123.cer")
    @Assert(certNameFor("team.1/2:3\\4"), "auto_debug_team_1_2_3_4.cer")
    // provisionName = sha256("{product}_{bundle}_{bundle}")[0:16]
    // 期望值由独立实现（PowerShell 的 SHA256）算出，不是自证
    @Assert(provisionNameOf("default", "com.atomgit.m3u8dl_tauri"), "9619c9927145017d")
    @Assert(provisionNameOf("default", "com.a.b"), "751a75f6616cc3d4")
    @Assert(provisionNameOf("default", "com.a.b").size, 16)
    // bundle 出现两次是刻意（DevEco 的确定性命名），改一次就必须两边都改
    @Assert(provisionNameOf("default", "com.a.b"), provisionNameOf("default", "com.a.b"))
}

@Test
public func testAgcResponseJudging(): Unit {
    // 成功判据是 body 里 ret.code == 0，不是 HTTP 200
    let ok = JsonValue.fromStr("{\"ret\":{\"code\":0,\"msg\":\"ok\"}}")
    @Assert(agcSucceeded(ok), true)
    @Assert(agcErrorCode(ok), 0)
    let bad = JsonValue.fromStr("{\"ret\":{\"code\":205389857,\"msg\":\"The device name already exists\"}}")
    @Assert(agcSucceeded(bad), false)
    @Assert(agcErrorCode(bad), 205389857)
    @Assert(agcErrorMsg(bad), "The device name already exists")
    // msg 可能是被 JSON 编码过的字符串 / 对象；对象形态也要能取
    let objMsg = JsonValue.fromStr("{\"ret\":{\"code\":1,\"msg\":{\"detail\":\"x\"}}}")
    @Assert(agcErrorMsg(objMsg).contains("detail"), true)
    // 非对象 / 缺 ret / 缺 code 一律按失败处理（不猜成功）
    @Assert(agcSucceeded(JsonValue.fromStr("[]")), false)
    @Assert(agcSucceeded(JsonValue.fromStr("{}")), false)
    @Assert(agcSucceeded(JsonValue.fromStr("{\"ret\":{}}")), false)
    @Assert(agcErrorCode(JsonValue.fromStr("{}")), -1)
    @Assert(agcErrorMsg(JsonValue.fromStr("{}")), "")
}

// ============================================================
// 0.39.14：登录层的纯函数（loopback 回调与页面文案）
// ============================================================

@Test
public func testLoginPurePartsFromModule(): Unit {
    // 32 位小写 hex（防伪 code 的形态）
    let code = randomHex32()
    @Assert(code.size, 32)
    @Assert(fromHexLower(code).isSome(), true)
    // 两次生成必须不同（随机源真的在动；同值说明拿到了固定种子）
    @Assert(randomHex32() == randomHex32(), false)
    // 成功/失败页文案：成功走绿色、失败走红色，都带"关闭此页"类提示
    let okPage = loginPageHtml(true, "授权完成，可以关闭此页")
    @Assert(okPage.contains("登录成功"), true)
    @Assert(okPage.contains("#1f7a45"), true)
    @Assert(okPage.contains("灵渠迁移台"), true)
    let badPage = loginPageHtml(false, "只支持中国大陆站点账号")
    @Assert(badPage.contains("登录未完成"), true)
    @Assert(badPage.contains("#b03a2e"), true)
    // 用户摘要串：不含任何 token，只放身份与团队
    let o = AgcLoginOutcome()
    o.userId = "u1"
    o.userName = "张三"
    o.countryCode = "CN"
    o.teamId = "t1"
    o.teamName = "我的团队"
    o.teamCount = 1
    let line = agcUserLine(o)
    @Assert(line.contains("uid=u1"), true)
    @Assert(line.contains("我的团队"), true)
    @Assert(line.contains("token"), false)             // 摘要里绝不能出现 token 字样
}

@Test
public func testUrlDecodeLenientAndLoginPageHtmlEscapes(): Unit {
    // #27：非法百分号序列（%FF）不得抛异常
    @Assert(urlDecode("%FF"), "?")
    @Assert(urlDecode("a%ZZb"), "a%ZZb")
    // #19：登录页插值必须 HTML 转义，中文不受影响
    let page = loginPageHtml(false, "非大陆站点账号（siteId=<script>alert(1)</script>）")
    @Assert(page.contains("<script>"), false)
    @Assert(page.contains("&lt;script&gt;"), true)
    @Assert(page.contains("非大陆站点账号"), true)
    @Assert(htmlEscapeOf("a&b<c>\"d\"'e'"), "a&amp;b&lt;c&gt;&quot;d&quot;&#39;e&#39;")
}

// 0.39.17：登录 URL 含 `&`，打开浏览器时**不能经过 shell 解析**
// （实测踩到：`cmd /c start "" <url>` 把 `&appid=...` 当命令执行，浏览器只拿到截断地址）
@Test
public func testLoginUrlCarriesAmpersands(): Unit {
    let u = oauthLoginUrl(21570, "e02979284c2f35434ea60f19eabd8bc5")
    // 三个参数必须都在（少一个就不是能用的登录链接）
    @Assert(u.contains("?port=21570&"), true)
    @Assert(u.contains("&appid=1009&"), true)
    @Assert(u.contains("&code=e02979284c2f35434ea60f19eabd8bc5"), true)
    // 提醒未来改这段代码的人：url 里带 & 就绝不能交给 shell 解析
    @Assert(u.split("&", -1).size >= 3, true)
}

// ============================================================
// 0.39.19：回调判定（纯函数）——把"哪个回调该死、哪个只该忽略"钉死
// ============================================================
//
// 这几条全是实测踩出来的：
//   · 缺 tempToken/siteId 的预检跳转，曾经直接终止整次登录（进程退出、端口不再监听）
//   · 华为回调自带 code，与我们生成的不一致 → 硬比对会把正常登录判成 Bad code
//   · 非大陆站点要拒，但不该终止（用户可能换账号重试）

@Test
public func testJudgeCallbackAcceptsValidCallback(): Unit {
    let v = judgeCallback("abc", "tmp", "1", false, "abc")
    @Assert(v.decision, "accept")
    @Assert(v.tempToken, "tmp")
    @Assert(v.siteId, "1")
    @Assert(v.reason, "")                       // 一切正常时不该有噪音
}

@Test
public func testJudgeCallbackToleratesCodeMismatch(): Unit {
    // code 不一致：**仍然 accept**，只留一句记录（华为回调自带 code）
    let v = judgeCallback("huaweiCode", "tmp", "1", false, "ourCode")
    @Assert(v.decision, "accept")
    @Assert(v.reason.contains("已放行"), true)
}

@Test
public func testJudgeCallbackIgnoresMalformedButKeepsWaiting(): Unit {
    // 缺 tempToken → ignore（不能 quit，也不能 accept）
    let a = judgeCallback("c", "", "1", false, "c")
    @Assert(a.decision, "ignore")
    @Assert(a.reason.contains("tempToken"), true)
    // 缺 siteId → ignore
    let b = judgeCallback("c", "t", "", false, "c")
    @Assert(b.decision, "ignore")
    // 非大陆站点 → ignore（不是 accept、也不是 quit）
    let c = judgeCallback("c", "t", "2", false, "c")
    @Assert(c.decision, "ignore")
    @Assert(c.reason.contains("大陆"), true)
}

@Test
public func testJudgeCallbackOnlyQuitEndsSession(): Unit {
    // 只有显式 quit 才结束会话——这是"别让一次杂请求弄死登录"的核心
    let v = judgeCallback("c", "t", "1", true, "c")
    @Assert(v.decision, "quit")
    @Assert(v.reason.contains("取消"), true)
    // quit 优先于一切（即使参数齐全也不该 accept）
    let w = judgeCallback("c", "t", "1", true, "c")
    @Assert(w.tempToken, "")
}
// ===== 0.39.215：登录链接落档的"还算不算数"判据 =====
//
// 命令行 `sign --login` 与应用是两个进程，只能靠 `~/.lingqu/sign/login-url.json` 互通。
// 判过期的规则必须钉住：不判过期，界面会拿一条早已失效的链接请人去授权（§4-184 同族）。

@Test
public func testLoginUrlFileVerdictOnlyFreshWaiting(): Unit {
    let ttl: Int64 = 15 * 60 * 1000
    // 刚写下的 waiting：可用
    @Assert(loginUrlFileVerdictOf("waiting", 1000, 2000, ttl), "waiting")
    // 边界：age 恰好等于 TTL 仍算可用（"超过"才过期）
    @Assert(loginUrlFileVerdictOf("waiting", 1000, 1000 + ttl, ttl), "waiting")
    // 超时：不给"还能点"的假象
    @Assert(loginUrlFileVerdictOf("waiting", 1000, 1000 + ttl + 1, ttl), "stale")
    // 没有起点（旧档缺字段）：当过期处理，别猜
    @Assert(loginUrlFileVerdictOf("waiting", 0, 5, ttl), "stale")
    // 已结束的档不是待登录
    @Assert(loginUrlFileVerdictOf("done", 1000, 2000, ttl), "")
    @Assert(loginUrlFileVerdictOf("failed", 1000, 2000, ttl), "")
    @Assert(loginUrlFileVerdictOf("", 1000, 2000, ttl), "")
    // 时钟回拨（now < startedAt）不许算成负数而永不过期
    @Assert(loginUrlFileVerdictOf("waiting", 5000, 1000, ttl), "waiting")
}

@Test
public func testLoginUrlFileWriteThenReadRoundTrip(): Unit {
    // 命令行 `sign --login` 与界面是两个进程，靠这一份落档互通 ⇒
    // "写进去 → 界面读得回来"这条链路必须整条跑一遍（只测纯函数不够）
    // 相对路径：`cjpm test` 的 CWD 就是工程根，`target/` 一定存在（不依赖业务包的 getWorkingDirectory）
    let p = "target/sign-login-rt.json"
    if (exists(Path(p))) {
        remove(Path(p))
    }
    let url = "https://developer.huawei.com/consumer/cn/service/josp/agc/index.html#/apply?port=28078&appid=1009"
    @Assert(writeLoginUrlFileAt(p, "waiting", url, 28078, 1000, "", "", ""), "")
    let s = loginUrlStatusOfFile(p, 2000)
    // 界面拿到的必须是"能点的那条链接"，并标明来源（source=file ⇒ 提示语换成"命令行正在等你登录"）
    let got = s.get("url")
    @Assert(got.isSome(), true)
    @Assert(got.getOrThrow().asString().getValue(), url)
    @Assert(s.get("source").getOrThrow().asString().getValue(), "file")
    @Assert(s.get("running").getOrThrow().asBool().getValue(), true)
    // 过期后不再上屏（否则人对着死链反复点）
    @Assert(loginUrlStatusOfFile(p, 1000 + LOGIN_URL_FILE_TTL_MS + 1).get("url").isNone(), true)
    // 收尾成 done：状态文件保留那条链接（失败/重试时要给人照着点），但不再是"待登录"
    @Assert(finishLoginUrlFileAt(p, "done", "someone", "", ""), "")
    @Assert(loginUrlStatusOfFile(p, 3000).get("url").isNone(), true)
    @Assert(String.fromUtf8(File.readFrom(p)).contains("port=28078"), true)
    remove(Path(p))
}
