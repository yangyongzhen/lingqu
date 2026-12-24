package lingqu

import std.collection.*
import std.fs.*
import stdx.encoding.json.*

/*
 * 鸿蒙文档 ↔ 补丁关联（事实层落档，0.39.240，issue #36）。
 *
 * 解决什么：上游升级后要判断一段鸿蒙补丁还要不要保留。只看到"检索过文档"没法确认
 * 当时是哪条 API 限制导致这处改动。所以让迁移智能体在事实层落档里保存：
 *   · 文档标识（docId）/ 文档标题（docTitle）/ 原文链接（docUrl）
 *   · 适用 API（api）
 *   · 受影响的文件（files）
 *   · 补丁位置（patch）
 *   · 原文摘录（quote）→ 复查一条补丁时直接定位原文，无需再发起一次模型调用
 *   · 后续设备验证记录定位（verifyRef；review 时还可自动扫 `.lingqu/verify/<工程>.json`）
 *   · 检索后**未采用**的结果：`adopted:false` 单独标明（不混进已采用）
 *
 * 记录落在 `<工程>/.lingqu/refs/<工程>.json`（schema `lingqu/refs/v1`）。
 * 纪律：① 只记真实读过的（`searchDocuments` / `getDocumentsById` 拿到的标识与原文），不猜；
 * ② 幂等：同 docId+api+patch 覆盖更新，不重复堆；③ 没有记录就返回空、不编数字。
 */

public let REFS_SCHEMA: String = "lingqu/refs/v1"
public let REFS_SUBDIR: String = "refs"

/** 一条「文档 ↔ 补丁」关联（事实层） */
public class DocRef {
    public var docId: String = ""
    public var docTitle: String = ""
    public var docUrl: String = ""
    public var api: String = ""
    public var files: ArrayList<String> = ArrayList<String>()
    public var patch: String = ""
    public var excerpt: String = ""
    /** 是否实际采用；false = 检索后未采用（单独标明） */
    public var adopted: Bool = true
    public var verifyRef: String = ""
    public var note: String = ""
    public var at: String = ""

    public init() {}
}

/** 一条命中的设备验证记录（从 `.lingqu/verify/<工程>.json` 的 items 抽取） */
public class VerifyHit {
    public var id: String = ""
    public var title: String = ""
    public var verdict: String = ""
    public var note: String = ""
    public var evidence: String = ""
    public init(id: String, title: String, verdict: String, note: String, evidence: String) {
        this.id = id
        this.title = title
        this.verdict = verdict
        this.note = note
        this.evidence = evidence
    }
}

/** 落档路径：`<工程>/.lingqu/refs/<工程>.json` */
public func refsPathOf(projDir: String, projName: String): String {
    let base = lqDirOf(projDir)
    return base + cjhPathSep() + REFS_SUBDIR + cjhPathSep() + "${projName}.json"
}

/** 单行化（换行会撑坏单行字段/键） */
func docRefOneLineOf(s: String): String {
    return s.replace("\r", " ").replace("\n", " ").trimAscii()
}

/** 取 JSON 元素里的字符串（非字符串给 ""） */
func docRefJsonStringOf(v: JsonValue): String {
    match (v.kind()) {
        case JsonKind.JsString => return v.asString().getValue()
        case _ => return ""
    }
}

/** 取布尔字段（缺失/类型不符给 None——让调用方决定默认值，不静默当成 false） */
func docRefBoolOptOf(v: JsonValue, key: String): Option<Bool> {
    match (v.kind()) {
        case JsonKind.JsObject =>
            match (v.asObject().get(key)) {
                case Some(x) => match (x.kind()) {
                    case JsonKind.JsBool => return Some(x.asBool().getValue())
                    case JsonKind.JsString =>
                        let s = x.asString().getValue().trimAscii()
                        if (s == "true" || s == "1") {
                            return Some(true)
                        }
                        if (s == "false" || s == "0") {
                            return Some(false)
                        }
                        return None
                    case _ => return None
                }
                case None => return None
            }
        case _ => return None
    }
}

/** 取 files 字段（接受字符串数组或单个字符串） */
func docRefFilesOf(v: JsonValue): ArrayList<String> {
    let out = ArrayList<String>()
    match (v.kind()) {
        case JsonKind.JsObject =>
            match (v.asObject().get("files")) {
                case Some(fv) => match (fv.kind()) {
                    case JsonKind.JsArray =>
                        let arr = fv.asArray()
                        var i: Int64 = 0
                        while (i < arr.size()) {
                            let s = docRefOneLineOf(docRefJsonStringOf(arr[i]))
                            if (s.size > 0) {
                                out.add(s)
                            }
                            i += 1
                        }
                    case JsonKind.JsString =>
                        let s = docRefOneLineOf(fv.asString().getValue())
                        if (s.size > 0) {
                            out.add(s)
                        }
                    case _ => ()
                }
                case None => ()
            }
        case _ => ()
    }
    return out
}

/** 一个 JSON 对象 → 一条关联（宽容：缺字段留空/默认 adopted=true） */
func docRefFromJsonObject(v: JsonValue): DocRef {
    let r = DocRef()
    r.docId = docRefOneLineOf(jsonStrField(v, "docId"))
    r.docTitle = docRefOneLineOf(jsonStrField(v, "docTitle"))
    r.docUrl = docRefOneLineOf(jsonStrField(v, "docUrl"))
    r.api = docRefOneLineOf(jsonStrField(v, "api"))
    r.patch = docRefOneLineOf(jsonStrField(v, "patch"))
    r.excerpt = docRefOneLineOf(jsonStrField(v, "quote"))
    r.verifyRef = docRefOneLineOf(jsonStrField(v, "verifyRef"))
    r.note = docRefOneLineOf(jsonStrField(v, "note"))
    r.at = docRefOneLineOf(jsonStrField(v, "at"))
    r.files = docRefFilesOf(v)
    match (docRefBoolOptOf(v, "adopted")) {
        case Some(b) => r.adopted = b
        case None => r.adopted = true
    }
    return r
}

/** 把根 JSON 拆成待解析的条目（支持数组 / 单对象 / {items:[…]}） */
func docRefJsonItemsOf(root: JsonValue): ArrayList<JsonValue> {
    let out = ArrayList<JsonValue>()
    match (root.kind()) {
        case JsonKind.JsArray =>
            let arr = root.asArray()
            var i: Int64 = 0
            while (i < arr.size()) {
                out.add(arr[i])
                i += 1
            }
        case JsonKind.JsObject =>
            match (root.asObject().get("items")) {
                case Some(iv) => match (iv.kind()) {
                    case JsonKind.JsArray =>
                        let arr = iv.asArray()
                        var i: Int64 = 0
                        while (i < arr.size()) {
                            out.add(arr[i])
                            i += 1
                        }
                    case _ => ()
                }
                case None => out.add(root)
            }
        case _ => ()
    }
    return out
}

/** 解析 `--body` 文本（宽容：坏 JSON 返回空表，不抛） */
public func parseDocRefBody(text: String): ArrayList<DocRef> {
    let out = ArrayList<DocRef>()
    if (text.trimAscii().size == 0) {
        return out
    }
    var root: JsonValue
    try {
        root = JsonValue.fromStr(text)
    } catch (e: Exception) {
        let _ = e
        return out
    }
    for (v in docRefJsonItemsOf(root)) {
        match (v.kind()) {
            case JsonKind.JsObject => out.add(docRefFromJsonObject(v))
            case _ => ()
        }
    }
    return out
}

/** 解析落档文件文本（跳过空条目；坏输入不抛） */
public func parseDocRefsJson(text: String): ArrayList<DocRef> {
    let out = ArrayList<DocRef>()
    for (r in parseDocRefBody(text)) {
        if (r.docId.size > 0 || r.api.size > 0 || r.patch.size > 0) {
            out.add(r)
        }
    }
    return out
}

/** 一条关联 → JSON 对象 */
public func docRefToJson(r: DocRef): JsonObject {
    var o = JsonObject()
    o.put("docId", JsonString(r.docId))
    o.put("docTitle", JsonString(r.docTitle))
    o.put("docUrl", JsonString(r.docUrl))
    o.put("api", JsonString(r.api))
    var fs = JsonArray()
    for (f in r.files) {
        fs.add(JsonString(f))
    }
    o.put("files", fs)
    o.put("patch", JsonString(r.patch))
    o.put("quote", JsonString(r.excerpt))
    o.put("adopted", JsonBool(r.adopted))
    o.put("verifyRef", JsonString(r.verifyRef))
    o.put("note", JsonString(r.note))
    o.put("at", JsonString(r.at))
    return o
}

/** 整份落档文本（schema lingqu/refs/v1） */
public func renderDocRefsJson(projName: String, items: ArrayList<DocRef>): String {
    var root = JsonObject()
    root.put("schema", JsonString(REFS_SCHEMA))
    root.put("project", JsonString(projName))
    var arr = JsonArray()
    for (r in items) {
        arr.add(docRefToJson(r))
    }
    root.put("items", arr)
    return root.toJsonString()
}

/** 去重键：同 docId + api + patch 视为同一条（覆盖更新，不重复堆） */
public func docRefKeyOf(r: DocRef): String {
    return docRefOneLineOf(r.docId) + "|" + docRefOneLineOf(r.api) + "|" + docRefOneLineOf(r.patch)
}

/** 合并两份关联表（同键覆盖更新；顺序按先出现，幂等） */
public func mergeDocRefs(existing: ArrayList<DocRef>, incoming: ArrayList<DocRef>): ArrayList<DocRef> {
    let out = ArrayList<DocRef>()
    for (r in existing) {
        out.add(r)
    }
    for (r in incoming) {
        let k = docRefKeyOf(r)
        var found: Int64 = -1
        var i: Int64 = 0
        while (i < Int64(out.size)) {
            if (docRefKeyOf(out[i]) == k) {
                found = i
                break
            }
            i += 1
        }
        if (found >= 0) {
            out[found].docId = r.docId
            out[found].docTitle = r.docTitle
            out[found].docUrl = r.docUrl
            out[found].api = r.api
            out[found].files = r.files
            out[found].patch = r.patch
            out[found].excerpt = r.excerpt
            out[found].adopted = r.adopted
            out[found].verifyRef = r.verifyRef
            out[found].note = r.note
            out[found].at = r.at
        } else {
            out.add(r)
        }
    }
    return out
}

/** 实际采用的关联 */
public func docRefsAdoptedOf(items: ArrayList<DocRef>): ArrayList<DocRef> {
    let out = ArrayList<DocRef>()
    for (r in items) {
        if (r.adopted) {
            out.add(r)
        }
    }
    return out
}

/** 检索后未采用（单独标明）的关联 */
public func docRefsUnadoptedOf(items: ArrayList<DocRef>): ArrayList<DocRef> {
    let out = ArrayList<DocRef>()
    for (r in items) {
        if (!r.adopted) {
            out.add(r)
        }
    }
    return out
}

public func docRefsAdoptedCount(items: ArrayList<DocRef>): Int64 {
    return Int64(docRefsAdoptedOf(items).size)
}

public func docRefsUnadoptedCount(items: ArrayList<DocRef>): Int64 {
    return Int64(docRefsUnadoptedOf(items).size)
}

/** 给人看的文档名（标题优先，其次标识；都没有给占位，不编） */
func docRefLabelOf(r: DocRef): String {
    if (r.docTitle.size > 0) {
        return r.docTitle
    }
    if (r.docId.size > 0) {
        return r.docId
    }
    return "(未命名文档)"
}

/** 一句话摘要（空列表返回空串，不编数字） */
public func docRefsSummaryLine(items: ArrayList<DocRef>): String {
    if (items.size == 0) {
        return ""
    }
    let adopted = docRefsAdoptedOf(items)
    let unadopted = docRefsUnadoptedOf(items)
    var s = "鸿蒙文档↔补丁关联 ${items.size} 条（采用 ${adopted.size} / 检索未采用 ${unadopted.size}）"
    var names = ""
    var i: Int64 = 0
    for (r in adopted) {
        if (i >= 3) {
            break
        }
        if (i > 0) {
            names += "、"
        }
        names += docRefLabelOf(r)
        i += 1
    }
    if (names.size > 0) {
        s += "：${names}"
    }
    return s
}

/** 报告「做了什么」里的采用关联行（没有采用的返回空串，不写空标题） */
public func docRefsAdoptedLine(items: ArrayList<DocRef>): String {
    let adopted = docRefsAdoptedOf(items)
    if (adopted.size == 0) {
        return ""
    }
    var s = "鸿蒙文档↔补丁关联（采用 ${adopted.size} 条）"
    var names = ""
    var i: Int64 = 0
    for (r in adopted) {
        if (i >= 3) {
            break
        }
        if (i > 0) {
            names += "、"
        }
        names += docRefLabelOf(r)
        i += 1
    }
    if (names.size > 0) {
        s += "：${names}"
    }
    return s
}

/** 报告里「检索后未采用」的独立一行（单独标明，别混进采用） */
public func docRefsUnadoptedLine(items: ArrayList<DocRef>): String {
    let unadopted = docRefsUnadoptedOf(items)
    if (unadopted.size == 0) {
        return ""
    }
    var s = "检索后未采用的鸿蒙文档 ${unadopted.size} 条（单独标明，未用于补丁）"
    var names = ""
    var i: Int64 = 0
    for (r in unadopted) {
        if (i >= 3) {
            break
        }
        if (i > 0) {
            names += "、"
        }
        names += docRefLabelOf(r)
        i += 1
    }
    if (names.size > 0) {
        s += "：${names}"
    }
    return s
}

/** 读盘：该工程已有的关联（不存在给空表） */
public func loadDocRefs(projDir: String, projName: String): ArrayList<DocRef> {
    let p = resolveLqPath(projDir, "${REFS_SUBDIR}/${projName}.json")
    if (!exists(Path(p))) {
        return ArrayList<DocRef>()
    }
    return parseDocRefsJson(readTextOrEmpty(p))
}

/** 写盘：把 incoming 幂等并入 `.lingqu/refs/<工程>.json`（返回 saved:N 或 error:…） */
public func appendDocRefs(projDir: String, projName: String, incoming: ArrayList<DocRef>,
    stamp: String): String {
    if (incoming.size == 0) {
        return "error:没有任何文档关联条目（body 里没有可写的 item）"
    }
    let dir = lqDirOf(projDir) + cjhPathSep() + REFS_SUBDIR
    if (!exists(Path(dir))) {
        try {
            Directory.create(Path(dir), recursive: true)
        } catch (e: Exception) {
            return "error:建目录失败：${e}"
        }
    }
    for (r in incoming) {
        if (r.at.size == 0) {
            r.at = stamp
        }
    }
    let existing = loadDocRefs(projDir, projName)
    let merged = mergeDocRefs(existing, incoming)
    let p = refsPathOf(projDir, projName)
    try {
        File.writeTo(p, renderDocRefsJson(projName, merged).toArray())
    } catch (e: Exception) {
        return "error:写盘失败：${e}"
    }
    return "saved:${merged.size}"
}

/** 复查匹配：patch / files / api / docId / docTitle / note 任含关键字 */
public func docRefMatchesQueryOf(r: DocRef, query: String): Bool {
    let q = query.trimAscii()
    if (q.size == 0) {
        return false
    }
    if (r.patch.contains(q) || r.api.contains(q) || r.docId.contains(q) ||
        r.docTitle.contains(q) || r.note.contains(q)) {
        return true
    }
    for (f in r.files) {
        if (f.contains(q)) {
            return true
        }
    }
    return false
}

public func matchDocRefsOf(items: ArrayList<DocRef>, query: String): ArrayList<DocRef> {
    let out = ArrayList<DocRef>()
    for (r in items) {
        if (docRefMatchesQueryOf(r, query)) {
            out.add(r)
        }
    }
    return out
}

/** 取路径最后一段（verify 证据里可能只写文件名） */
func docRefBaseNameOf(path: String): String {
    let p = path.replace("\\", "/").trimAscii()
    match (p.lastIndexOf("/")) {
        case Some(i) => return p[(i + 1)..p.size]
        case None => return p
    }
}

/** 取 verify items 里某项的 evidence 文本（数组拼成「；」或单个字符串） */
func docRefEvidenceTextOf(v: JsonValue): String {
    match (v.kind()) {
        case JsonKind.JsObject =>
            match (v.asObject().get("evidence")) {
                case Some(ev) => match (ev.kind()) {
                    case JsonKind.JsArray =>
                        var s = ""
                        let arr = ev.asArray()
                        var i: Int64 = 0
                        while (i < arr.size()) {
                            let t = docRefJsonStringOf(arr[i]).trimAscii()
                            if (t.size > 0) {
                                if (s.size > 0) {
                                    s += "；"
                                }
                                s += t
                            }
                            i += 1
                        }
                        return s
                    case JsonKind.JsString => return ev.asString().getValue().trimAscii()
                    case _ => return ""
                }
                case None => return ""
            }
        case _ => return ""
    }
}

/**
 * 从 verify 落档里找与这些关联匹配的设备验证记录（纯函数）。
 *
 * 匹配口径：item 的 id/title/note/evidence 任含 query、api、受影响文件（全路径或文件名）。
 * 没找到就返回空表——报告里写「未验证 ≠ 通过」，不编假绿。
 */
public func verifyHitsForDocRefsOf(verifyRoot: JsonValue, refs: ArrayList<DocRef>,
    query: String): ArrayList<VerifyHit> {
    let out = ArrayList<VerifyHit>()
    let q = query.trimAscii()
    let itemsVal = objFieldOf(verifyRoot, "items")
    match (itemsVal.kind()) {
        case JsonKind.JsArray =>
            let arr = itemsVal.asArray()
            var i: Int64 = 0
            while (i < arr.size()) {
                let it = arr[i]
                let id = jsonStrField(it, "id")
                let title = jsonStrField(it, "title")
                let verdict = jsonStrField(it, "verdict")
                let note = jsonStrField(it, "note")
                let evidence = docRefEvidenceTextOf(it)
                let hay = id + " " + title + " " + note + " " + evidence
                var hit = false
                if (q.size > 0 && hay.contains(q)) {
                    hit = true
                }
                for (r in refs) {
                    if (r.api.size > 0 && hay.contains(r.api)) {
                        hit = true
                    }
                    for (f in r.files) {
                        if (f.size > 0 && hay.contains(f)) {
                            hit = true
                        }
                        let base = docRefBaseNameOf(f)
                        if (base.size > 0 && hay.contains(base)) {
                            hit = true
                        }
                    }
                }
                if (hit) {
                    out.add(VerifyHit(id, title, verdict, note, evidence))
                }
                i += 1
            }
        case _ => ()
    }
    return out
}

/** 复查输出里的一条关联（含原文摘录 → 无需再调模型） */
public func docRefReviewItemTextOf(r: DocRef): String {
    let tag = if (r.adopted) {
        "采用"
    } else {
        "检索未采用（单独标明）"
    }
    var s = "- [${tag}] ${docRefLabelOf(r)}\n"
    s += "  · 文档标识：${r.docId}\n"
    if (r.docTitle.size > 0) {
        s += "  · 文档标题：${r.docTitle}\n"
    }
    if (r.docUrl.size > 0) {
        s += "  · 原文链接：${r.docUrl}\n"
    }
    if (r.api.size > 0) {
        s += "  · 适用 API：${r.api}\n"
    }
    if (r.files.size > 0) {
        var fs = ""
        for (f in r.files) {
            if (fs.size > 0) {
                fs += "、"
            }
            fs += f
        }
        s += "  · 受影响文件：${fs}\n"
    }
    if (r.patch.size > 0) {
        s += "  · 补丁位置：${r.patch}\n"
    }
    if (r.excerpt.size > 0) {
        s += "  · 原文摘录：${r.excerpt}\n"
    }
    if (r.verifyRef.size > 0) {
        s += "  · 设备验证记录定位：${r.verifyRef}\n"
    }
    if (r.note.size > 0) {
        s += "  · 备注：${r.note}\n"
    }
    return s
}

/**
 * 复查一条补丁的完整文本（纯函数）：匹配的文档关联 + 原文摘录 + 后续设备验证记录。
 *
 * 没有匹配关联 / 没有验证记录都**如实写出来**（不编造），方便 agent 直接据此判断
 * 补丁还要不要保留。
 */
public func renderDocRefReviewText(projName: String, query: String, matches: ArrayList<DocRef>,
    hits: ArrayList<VerifyHit>): String {
    var s = "# ${projName} 文档↔补丁复查：${query}\n\n"
    if (matches.size == 0) {
        s += "没有匹配的文档关联记录（已查 .lingqu/refs/${projName}.json；不编造结论）。\n\n"
    } else {
        s += "## 关联的鸿蒙文档与补丁（${matches.size} 条）\n\n"
        for (r in matches) {
            s += docRefReviewItemTextOf(r) + "\n"
        }
    }
    s += "## 后续设备验证记录（${hits.size} 条）\n\n"
    if (hits.size == 0) {
        s += "没有匹配到设备验证记录（未验证 ≠ 通过；先跑 verify/probe 并落档）。\n"
    } else {
        for (h in hits) {
            var line = "- ${h.id}｜${h.title}｜判定=${h.verdict}"
            if (h.note.size > 0) {
                line += "｜${h.note}"
            }
            if (h.evidence.size > 0) {
                line += "｜证据：${h.evidence}"
            }
            s += line + "\n"
        }
    }
    return s
}
