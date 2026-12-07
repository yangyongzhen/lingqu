package lingqu

import std.collection.*
import std.fs.*
import stdx.encoding.json.*
import lingqu.port.*

/*
 * 飞轮阶段 4：用户级认知层（0.39.113）。
 *
 * 要解决的问题（docs/AI自进化飞轮.md §8 阶段 4）：经验裁决入库后，用户若没登录 atomgit、
 * 也不想给 lingqu 源仓提 PR，这条经验就**只对本工程有效**，下个工程又从零撞一遍。
 * 「贡献公共仓」是可选的分享，**本地飞轮必须是默认自用**——两条轨道分开，别把
 * "没账号" 当成 "不想积累"。
 *
 * 本地认知层 = `~/.lingqu/flywheel/`（`LINGQU_FLYWHEEL_DIR` 可覆盖，探针与多"用户"用它）：
 *   fingerprints.json  用户级错误指纹（**数据**：`diagnose` 会把它合并进内置库）
 *   lessons.md         用户级经验本（文本：跨工程累积、按 `lessonKeyOf` 去重）
 *   rules.json         规则**清单**（只读说明，见下面的诚实边界）
 *   skills/            用户级技能（照旧 `t2h:skill` → `~/.cjh/skills/`，这里只留位）
 *
 * 诚实边界：`R2-PORT-*` 规则是确定性的**文本变换函数**（`src/port/port.cj`），
 * 一份 JSON 没法安全地执行它们 ⇒ 用户级层**不装可执行规则**，只装指纹与经验/技能。
 * 想加规则仍得改仓（`--to repo` 出草稿 PR）。把安全边界让给"便利"才是真的坑。
 *
 * 合并口径（纯函数在 `lingqu.port` 的 diagnose.cj 里，同类知识放一处）：
 * 用户级指纹排前 + 同 id 用用户版本。
 */

/** 覆盖用户级认知层目录的环境变量（探针/多用户/测试都靠它，别去改真用户的 home） */
public let FLYWHEEL_ENV_DIR: String = "LINGQU_FLYWHEEL_DIR"

public let USER_FP_FILE: String = "fingerprints.json"
public let USER_RULES_FILE: String = "rules.json"
public let USER_LESSONS_FILE: String = "lessons.md"
public let USER_SKILLS_SUBDIR: String = "skills"

/** `t2h:notes --action archive --to <目标>` 的两个目标 */
public let ARCHIVE_TO_USER: String = "user"
public let ARCHIVE_TO_REPO: String = "repo"

/**
 * 纯函数：剥掉末尾路径分隔符（`/` 与 `\` **两种都认**——`§4-26` 的同族：只认一种必翻车）。
 * 盘符根（`C:\`）不剥：剥了就变成 `C:`，那已经不是目录了。
 */
func stripTrailingSepOf(p: String): String {
    var s = p
    var guard: Int64 = 0
    while (guard < 8 && s.size > 1) {
        if (!(s.endsWith("/") || s.endsWith("\\"))) {
            break
        }
        let bs = s.toArray()
        if (bs.size == 3 && bs[1] == 58) {
            break
        }
        s = s[0..(s.size - 1)]
        guard += 1
    }
    return s
}

/**
 * 纯函数：用户级认知层目录。
 *
 * `override` 非空就用它（测试/探针/多"用户"都走这条），否则 `home/.lingqu/flywheel`。
 * `home` 为空（容器里 USERPROFILE 与 HOME 都没设）→ 空串，**调用方必须如实报错**，
 * 不许默默写进当前工作目录（那会把"用户级"降级成"工程级"，还看不出来）。
 */
public func userFlywheelDirOf(override: String, home: String): String {
    let o = override.trimAscii()
    if (o.size > 0) {
        return stripTrailingSepOf(o)
    }
    let h = home.trimAscii()
    if (h.size == 0) {
        return ""
    }
    let sep = cjhPathSep()
    return stripTrailingSepOf(h) + sep + ".lingqu" + sep + "flywheel"
}

/** 动作层：本机用户级认知层目录（`LINGQU_FLYWHEEL_DIR` 优先，否则 `~/.lingqu/flywheel`） */
public func userFlywheelDir(): String {
    return userFlywheelDirOf(envOr(FLYWHEEL_ENV_DIR, ""), userHomeDir())
}

public func userFingerprintsPathOf(dir: String): String {
    if (dir.size == 0) {
        return ""
    }
    return dir + cjhPathSep() + USER_FP_FILE
}

public func userLessonsPathOf(dir: String): String {
    if (dir.size == 0) {
        return ""
    }
    return dir + cjhPathSep() + USER_LESSONS_FILE
}

public func userRulesPathOf(dir: String): String {
    if (dir.size == 0) {
        return ""
    }
    return dir + cjhPathSep() + USER_RULES_FILE
}

public func userSkillsDirOf(dir: String): String {
    if (dir.size == 0) {
        return ""
    }
    return dir + cjhPathSep() + USER_SKILLS_SUBDIR
}

public func userFingerprintsPath(): String {
    return userFingerprintsPathOf(userFlywheelDir())
}

public func userLessonsPath(): String {
    return userLessonsPathOf(userFlywheelDir())
}

/** 动作层：读用户级指纹 JSON 文本（读不到就是 ""；条数由调用方回投，别静默） */
public func readUserFingerprintsText(): String {
    return readTextOrEmpty(userFingerprintsPath())
}

/** 纯函数：用户级经验本全文（头 + 每条一段；沿用 `renderLesson` 的段落格式） */
public func renderUserLessonsFile(list: ArrayList<LessonNote>): String {
    var s = "# 灵渠用户级经验本（跨工程 · 本机自用）\n\n"
    s += "> 由 `lingqu-cli notes --action archive --to user` 累积，同一个坑自动去重。\n"
    s += "> **重跑归档不会让「次数」虚增**（归档是幂等动作）。\n"
    s += "> 想分享给所有人：用 `--to repo` 出草稿 PR，或直接在本仓提 PR。\n\n"
    for (n in list) {
        s += renderLesson(n) + "\n"
    }
    return s
}

/**
 * 纯函数：并入用户级经验本——同 `lessonKeyOf` **只留已有的那条，不累加次数**。
 *
 * 为什么不累加：归档是**幂等**动作。要是每跑一次 `archive` 就把次数 +1，
 * 用户看到的"出现 5 次"只是他手勤，而不是这个坑真的常见（假数据，§4-94 同族）。
 */
public func unionUserLessons(existing: ArrayList<LessonNote>,
    incoming: ArrayList<LessonNote>): ArrayList<LessonNote> {
    let out = ArrayList<LessonNote>()
    let seen = HashSet<String>()
    for (x in existing) {
        let k = lessonKeyOf(x)
        if (k.size == 0 || seen.contains(k)) {
            continue
        }
        seen.add(k)
        out.add(x)
    }
    for (x in incoming) {
        let k = lessonKeyOf(x)
        if (k.size == 0 || seen.contains(k)) {
            continue
        }
        seen.add(k)
        out.add(x)
    }
    return out
}

/** 建目录（已存在不算错，§4-89；建完核一次 exists，失败别假装成功） */
func ensureUserDirOf(dir: String): Bool {
    if (exists(Path(dir))) {
        return true
    }
    try {
        Directory.create(Path(dir), recursive: true)
    } catch (e: Exception) {
        let _ = e
    }
    return exists(Path(dir))
}

/** 动作层：把一批经验并入 `~/.lingqu/flywheel/lessons.md`；返回 `ok:` / `skip:` / `error:` */
public func mergeIntoUserLessons(lessons: ArrayList<LessonNote>): String {
    if (lessons.size == 0) {
        return "skip:没有可并入用户级认知层的经验"
    }
    let dir = userFlywheelDir()
    if (dir.size == 0) {
        return "error:拿不到用户主目录（USERPROFILE/HOME 为空）——无法定位用户级认知层"
    }
    let p = userLessonsPathOf(dir)
    let old = parseLessons(readTextOrEmpty(p))
    let merged = unionUserLessons(old, lessons)
    if (!ensureUserDirOf(dir)) {
        return "error:建用户级目录失败：${dir}"
    }
    try {
        File.writeTo(p, renderUserLessonsFile(merged).toArray())
    } catch (e: Exception) {
        return "error:写用户级经验本失败：${e}"
    }
    let added = Int64(merged.size) - Int64(old.size)
    return "ok:${p}（用户级经验 ${merged.size} 条，本次新增 ${added}）"
}

/**
 * 动作层：把**本工程已归档的经验**并进用户级经验本。
 *
 * 为什么读归档件而不是读主页：`archiveLessons` 已经把已入库的条目从主文件挪走了，
 * 主文件里只剩待裁决的（`§4-33`：产出方与消费方对同一份落档要有一致的认知）。
 */
public func mergeArchivedIntoUserBook(projDir: String, projName: String): String {
    let t = readTextOrEmpty(archivedNotesPathOf(projDir, projName))
    if (t.trimAscii().size == 0) {
        return "skip:本工程还没有已归档的经验（先在条目下补归档引用再试）"
    }
    return mergeIntoUserLessons(parseLessons(t))
}

/*
 * 经验**用起来**那一环（0.39.150）。
 *
 * 过去 `lessons.md` 攒下的经验只服务"本工程 + 本仓文档"，下个工程又从零撞同一个坑
 * （交接文档「未完成第 3 条」）。三条候选通道逐条比过：
 *   ① 技能（`~/.cjh/skills/`）——cjh ≤1.6.18 的技能区有总量上限、超出按目录顺序**静默丢弃**
 *      （§4-214），而且技能是"按需读"，agent 撞坑时未必想得到去翻；
 *   ② 用户级指纹——只收**唯一可识别**的报错串（§4-164），大部分"形态选择"类经验进不去；
 *   ③ **任务书**——agent 每轮必读（`docs/任务书规范.md` §5）。
 * 能靠得住的只有 ③，所以每轮把已入库经验的**摘要**拼进任务书。
 *
 * 两条界限（都是实测逼出来的）：
 *   - **限条数**：经验本是长期累积的，无上限下发等于把任务书变成一本手册；
 *   - **限字节**：0.37.2 实测 4433 字任务书单帧被 cjh 静默丢弃 ⇒ 越长越危险，不是越全越好。
 */

/** 任务书里「已入库经验摘要」的条数上限 */
public let LESSON_DIGEST_MAX: Int64 = 8
/** 每条摘要的标题 / 正文截断字节数（**按完整字符切**，不许切出半个中文） */
public let LESSON_DIGEST_TITLE_BYTES: Int64 = 96
public let LESSON_DIGEST_BODY_BYTES: Int64 = 216
/** 整段摘要的字节上限：宁可少给两条，也不能把任务书撑到被丢弃 */
public let LESSON_DIGEST_MAX_BYTES: Int64 = 1800

/** 纯函数：UTF-8 首字节决定这个字符占几字节（非法首字节按 1 处理，绝不越界） */
func utf8CharLenOf(b: Int64): Int64 {
    if (b < 128) {
        return 1
    }
    if ((b & 224) == 192) {
        return 2
    }
    if ((b & 240) == 224) {
        return 3
    }
    if ((b & 248) == 240) {
        return 4
    }
    return 1
}

/**
 * 纯函数：按字节截断，但**只在完整字符边界切**。
 *
 * 为什么不直接取字节前缀：那会切出半个中文，`String.fromUtf8` 当场抛
 * `IllegalArgumentException: Invalid utf8 byte sequence`（§4-113 / §4-116 同族）。
 */
public func truncateUtf8BytesOf(s: String, maxBytes: Int64): String {
    if (maxBytes <= 0) {
        return ""
    }
    let bs = s.toArray()
    if (Int64(bs.size) <= maxBytes) {
        return s
    }
    var i: Int64 = 0
    while (i < Int64(bs.size)) {
        let len = utf8CharLenOf(Int64(bs[i]))
        if (i + len > maxBytes) {
            break
        }
        i += len
    }
    if (i <= 0) {
        return ""
    }
    return String.fromUtf8(bs[0..i])
}

/**
 * 纯函数：按字符截断，**被截了就加省略号**。
 *
 * 为什么不直接用 `truncateUtf8BytesOf`：摘要里出现「…否则 h」「…不」这种半句话，
 * 读的人会以为原文就这么断（0.39.150 实测），排除故障时反而误导；
 * 加个「…」能一眼看出"这里被截了，细节去查入库那条规则"。
 */
public func clippedUtf8Of(s: String, maxBytes: Int64): String {
    let t = truncateUtf8BytesOf(s, maxBytes)
    if (t.size >= s.size) {
        return t
    }
    return t + "…"
}

/** 纯函数：一条经验的摘要行（标题 + **修法**，修法空就退回根因；已入库的带上引用） */
public func lessonsDigestLineOf(n: LessonNote): String {
    let title = clippedUtf8Of(oneLineOf(n.title), LESSON_DIGEST_TITLE_BYTES)
    if (title.size == 0) {
        return ""
    }
    var body = oneLineOf(n.fix)
    if (body.size == 0) {
        body = oneLineOf(n.cause)
    }
    body = clippedUtf8Of(body, LESSON_DIGEST_BODY_BYTES)
    var s = "- **" + title + "**"
    if (body.size > 0) {
        s += "：" + body
    }
    let ref = oneLineOf(n.archivedRef)
    if (ref.size > 0) {
        s += "（入库：${ref}）"
    }
    return s + "\n"
}

/**
 * 纯函数：把经验列表压成"任务书用"的摘要（限条数 + 限总字节）。
 *
 * 顺序就是入参顺序（用户级本按归档先后追加，先入库的通常更常见）。
 * 空列表 → 空串，**调用方据此让整节不出现**——留个空标题等于告诉 agent「经验库是空的」（§4-136）。
 */
public func lessonsDigestOf(list: ArrayList<LessonNote>, maxItems: Int64): String {
    var out = ""
    var shown: Int64 = 0
    for (n in list) {
        if (shown >= maxItems) {
            break
        }
        let line = lessonsDigestLineOf(n)
        if (line.size == 0) {
            continue
        }
        if (Int64(out.size) + Int64(line.size) > LESSON_DIGEST_MAX_BYTES) {
            break
        }
        out += line
        shown += 1
    }
    return out
}

/** 纯函数：经验本全文 → 摘要（解析宽容：认不出的段落跳过，绝不抛） */
public func lessonsDigestFromText(text: String, maxItems: Int64): String {
    return lessonsDigestOf(parseLessons(text), maxItems)
}

/** 纯函数：摘要里有几条（回投给界面/落档当证据，别只说"加上了"） */
public func lessonsDigestCountOf(digest: String): Int64 {
    var n: Int64 = 0
    for (line in digest.split("\n", -1)) {
        if (line.startsWith("- ")) {
            n += 1
        }
    }
    return n
}

/** 动作层：读用户级经验本并压成摘要（读不到 = 空串——"还没有经验"不是错误） */
public func readUserLessonsDigest(maxItems: Int64): String {
    return lessonsDigestFromText(readTextOrEmpty(userLessonsPath()), maxItems)
}

/** 用户级指纹写回结果（把"新增几条 / 覆盖几条"当证据回投，别只说成功） */
public class FpUpsertResult {
    public var text: String = ""
    public var added: Int64 = 0
    public var replaced: Int64 = 0
    public var total: Int64 = 0
}

/** 纯函数：一条指纹的**单行** JSON（走对象 `toJsonString()` 保证转义，再压掉换行） */
func fingerprintJsonLineOf(fp: Fingerprint): String {
    let o = JsonObject()
    o.put("id", JsonString(fp.id))
    o.put("marker", JsonString(fp.marker))
    o.put("rootCause", JsonString(fp.rootCause))
    o.put("fix", JsonString(fp.fix))
    o.put("ruleId", JsonString(fp.ruleId))
    o.put("patchKind", JsonString(fp.patchKind))
    return o.toJsonString().replace("\r\n", " ").replace("\n", " ").replace("\r", " ")
}

/** 纯函数：渲染用户级指纹文件（一条一行，便于 `git diff` 看人眼；末尾留换行） */
public func renderUserFingerprints(list: ArrayList<Fingerprint>): String {
    var s = "[\n"
    var i: Int64 = 0
    let n = Int64(list.size)
    while (i < n) {
        s += "  " + fingerprintJsonLineOf(list[i])
        if (i + 1 < n) {
            s += ","
        }
        s += "\n"
        i += 1
    }
    return s + "]\n"
}

/**
 * 纯函数：把一批指纹并进现有文件文本（同 id **覆盖**，新 id 追加）。
 *
 * 同一批里重复写同一个 id：**先写的算**（后写的当笔误忽略，不吵不闹）。
 */
public func upsertUserFingerprints(existingText: String,
    incoming: ArrayList<Fingerprint>): FpUpsertResult {
    let res = FpUpsertResult()
    let old = parseFingerprintsJson(existingText)
    let byId = HashMap<String, Fingerprint>()
    for (x in incoming) {
        let id = x.id.trimAscii()
        if (id.size > 0 && !byId.contains(id)) {
            byId.add(id, x)
        }
    }
    let out = ArrayList<Fingerprint>()
    let seen = HashSet<String>()
    for (x in old) {
        let id = x.id.trimAscii()
        if (id.size == 0 || seen.contains(id)) {
            continue
        }
        seen.add(id)
        match (byId.get(id)) {
            case Some(nv) =>
                out.add(nv)
                res.replaced += 1
            case None => out.add(x)
        }
    }
    for (x in incoming) {
        let id = x.id.trimAscii()
        if (id.size == 0 || seen.contains(id)) {
            continue
        }
        seen.add(id)
        out.add(x)
        res.added += 1
    }
    res.text = renderUserFingerprints(out)
    res.total = Int64(out.size)
    return res
}

/** 动作层：写回用户级 `fingerprints.json`；返回 `ok:` / `skip:` / `error:` */
public func addUserFingerprints(list: ArrayList<Fingerprint>): String {
    if (list.size == 0) {
        return "skip:没有要写的指纹"
    }
    let dir = userFlywheelDir()
    if (dir.size == 0) {
        return "error:拿不到用户主目录（USERPROFILE/HOME 为空）——无法定位用户级认知层"
    }
    let p = userFingerprintsPathOf(dir)
    let up = upsertUserFingerprints(readTextOrEmpty(p), list)
    if (!ensureUserDirOf(dir)) {
        return "error:建用户级目录失败：${dir}"
    }
    try {
        File.writeTo(p, up.text.toArray())
    } catch (e: Exception) {
        return "error:写用户级指纹失败：${e}"
    }
    return "ok:${p}（新增 ${up.added} / 覆盖 ${up.replaced} / 共 ${up.total} 条）"
}

/**
 * 纯函数：解析 `--body <文件>` 里的用户级指纹。
 *
 * 三种写法都认：单条对象 / 数组 / `{"fingerprints":[…]}`（与手写库文件的形态一致）。
 * 缺 `id` 自动编号（`FP-U001` 起）——用户手写时最容易被这一步卡住；
 * 缺 `marker` **直接报错**：没有触发串的指纹永远不会命中，写进去只是让"我有 12 条指纹"
 * 看起来很美（§4-94 同族：不许拿看起来像数据的假值充数）。
 */
public func parseUserFpBody(text: String,
    existing: ArrayList<Fingerprint>): (ArrayList<Fingerprint>, String) {
    let out = ArrayList<Fingerprint>()
    if (text.trimAscii().size == 0) {
        return (out, "error:--body 指向的指纹 JSON 是空的")
    }
    var v: JsonValue
    try {
        v = JsonValue.fromStr(text)
    } catch (e: Exception) {
        return (out, "error:指纹 JSON 解析失败：${e}")
    }
    var arr = JsonArray()
    match (v.kind()) {
        case JsonKind.JsObject =>
            let o = v.asObject()
            match (o.get(USER_FP_CONTAINER_KEY)) {
                case Some(k) =>
                    match (k.kind()) {
                        case JsonKind.JsArray => arr = k.asArray()
                        case _ => return (out, "error:${USER_FP_CONTAINER_KEY} 必须是数组")
                    }
                case None => arr.add(v)
            }
        case JsonKind.JsArray => arr = v.asArray()
        case _ => return (out, "error:指纹 JSON 顶层只能是对象或数组")
    }
    // 编号要在**已有 + 本次已收**之上算，否则一批里两条都会拿到 FP-U001
    let assigned = ArrayList<Fingerprint>()
    for (x in existing) {
        assigned.add(x)
    }
    var i: Int64 = 0
    while (i < arr.size()) {
        match (arr[i].kind()) {
            case JsonKind.JsObject =>
                let o = arr[i].asObject()
                if (fpStrFieldOf(o, "id").trimAscii().size == 0) {
                    o.put("id", JsonString(nextUserIdOf(assigned)))
                }
                match (fingerprintFromJson(o)) {
                    case Some(fp) =>
                        out.add(fp)
                        assigned.add(fp)
                    case None => return (out, "error:第 ${i + 1} 条缺 marker（没有触发串的指纹永远不会命中）")
                }
            case _ => return (out, "error:第 ${i + 1} 条不是 JSON 对象")
        }
        i += 1
    }
    if (out.size == 0) {
        return (out, "error:这只 body 里一条指纹都没有")
    }
    return (out, "")
}

/**
 * 纯函数：`--to` 目标归一（空 → `user`；认不出 → 空串）。
 *
 * 认不出**必须**回空串：默默当成 `user` 的话，用户以为自己的经验进了仓库 PR 队列，
 * 实际只落在本机——这种"期望与结果不一致且不报错"最难查（§4-111 同族）。
 */
public func archiveTargetOf(raw: String): String {
    let t = raw.trimAscii()
    if (t.size == 0) {
        return ARCHIVE_TO_USER
    }
    if (t == ARCHIVE_TO_USER || t == ARCHIVE_TO_REPO) {
        return t
    }
    return ""
}

// ===== R-1 观测（0.39.206）：飞轮三件事各自有没有落到盘上 =====

/**
 * 纯函数：非空行数（`misses.jsonl` 这类 JSONL 台账的条数）。
 *
 * 不用 `split().size`：末尾换行会产生一条空行，数出来永远多 1。
 */
public func countNonEmptyLinesOf(text: String): Int64 {
    var n: Int64 = 0
    for (line in text.split("\n", -1)) {
        if (line.trimAscii().size > 0) {
            n += 1
        }
    }
    return n
}

/**
 * 纯函数：飞轮三件事的**读数**（界面与 ui_report 共用一句话）。
 *
 * 为什么单列：R-1 判据是"八步全过 + 写经验 / 记未命中 / 提 PR 三件事都发生"，
 * 而 0.39.129 只把 `notes` 一件做成可断言 ⇒ 另外两件"没发生"在界面上完全看不见。
 */
public func flywheelEvidenceOf(notesBytes: Int64, missLines: Int64, prFiles: Int64): String {
    let notesPart = if (notesBytes > 0) {
        "${notesBytes} B"
    } else {
        "未落档"
    }
    return "经验 ${notesPart}｜未命中台账 ${missLines} 条｜PR 草稿 ${prFiles} 件"
}

/**
 * 纯函数：还缺哪几件（三件齐了返回空串）。
 *
 * 与 `flywheelEvidenceOf` 分开：读数要一直显示，缺口提示只在"缺东西"时出现——
 * 两种信息抢同一行时，总是信息量大的那份该留下（§4-151 判据③）。
 */
public func flywheelGapTextOf(notesBytes: Int64, missLines: Int64, prFiles: Int64): String {
    let gaps = ArrayList<String>()
    if (notesBytes <= 0) {
        gaps.add("经验(notes)")
    }
    if (missLines <= 0) {
        gaps.add("未命中(misses)")
    }
    if (prFiles <= 0) {
        gaps.add("PR 草稿(pr)")
    }
    if (gaps.size == 0) {
        return ""
    }
    var s = ""
    for (i in 0..gaps.size) {
        if (i > 0) {
            s += "、"
        }
        s += gaps[i]
    }
    return "R-1 三件未全发生：缺 ${s}"
}
