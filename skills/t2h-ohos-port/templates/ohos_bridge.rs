// ============================================================================
// 能力桥模板 · Rust 侧（照抄 → 改 cmd → 注册）
//
// 放在哪：<工程>/src-tauri/src/ohos_bridge.rs（模块化，别塞进 lib.rs）
// 接进去：在 lib.rs 的 setup 里 `ohos_bridge::install(app.handle().clone());`
//
// 配套：templates/arkts_dispatch.ets（ArkTS 侧）。两边必须同时改：
//   Rust `call_arkts("x", ...)`  ⇔  ArkTS `if (cmd === 'x')`
//   只写半边 ⇒ 运行期回「未实现的命令」（这条踩过：R2-PORT-017 就是为它加的判据）。
//
// 占位符：__APP_TOKEN__（结果文件名前缀，避免多个桥互相踩）、__BIZ_CMD__
// ============================================================================

use napi_ohos::bindgen_prelude::JsObjectValue; // get_named_property 来自这个 trait
use std::path::PathBuf;
use std::sync::Arc;
use std::time::{Duration, Instant};

const POLL_STEP: Duration = Duration::from_millis(100);
const POLL_TIMEOUT: Duration = Duration::from_secs(120);
const RESULT_REL: &str = "dialog-result.json";
const BRIDGE_TAG: &str = "__APP_TOKEN__";

/// 同步调用 ArkTS 的 `(globalThis as ESObject).__ohos_dispatch(msg)`
///
/// 必须投递到主线程：`get_main_thread_env()` 是 thread_local，只有主线程有值；
/// 从 Tauri 命令线程直接调用拿不到 env（真机踩过）。
pub fn dispatch_on_main(app: &tauri::AppHandle, msg: String) -> Result<String, String> {
    let (tx, rx) = std::sync::mpsc::channel::<napi_ohos::Result<String>>();
    app.run_on_main_thread(move || {
        let _ = tx.send(call_arkts(&msg));
    })
    .map_err(|e| format!("投递主线程失败: {e}"))?;
    rx.recv()
        .map_err(|e| format!("主线程回调缺失: {e}"))?
        .map_err(|e| format!("ArkTS 调用失败: {e}"))
}

/// 真正调 ArkTS（这段是从 HuLa 真机验证过的实现抄来的，别自己重写）
///
/// 线程模型（§4-162 铁律）：`get_main_thread_env()` 是 thread_local，只有主线程有值；
/// Tauri 命令在 IPC 线程跑 ⇒ 必须先 `run_on_main_thread` 投递，否则拿不到 env。
fn call_arkts(msg: &str) -> napi_ohos::Result<String> {
    let guard = tauri::ohos::openharmony_ability::get_main_thread_env();
    let env_opt = guard.borrow();
    let env: &napi_ohos::Env = env_opt
        .as_ref()
        .ok_or_else(|| napi_ohos::Error::from_reason("main thread env not ready"))?;
    let global = env.get_global()?;
    let dispatch: napi_ohos::bindgen_prelude::Function<'_, String, String> =
        global.get_named_property("__ohos_dispatch")?;
    dispatch.call(msg.to_string())
}

/// 带运行唯一后缀的结果路径。
///
/// 固定文件名会读到**上一轮**的结果（真机踩过：hotkey 一直拿到 cam 的值）。
fn result_path_in(dir: &str, tag: &str) -> PathBuf {
    let name = if tag.trim().is_empty() {
        RESULT_REL.to_string()
    } else {
        format!("dialog-result-{tag}.json")
    };
    if dir.trim().is_empty() {
        PathBuf::from(name)
    } else {
        PathBuf::from(dir).join(name)
    }
}

/// 等**这一次运行**的结果。
///
/// ⚠️ 关键：**不要预删结果文件**。ArkTS 的同步分支（hotkey/mic/cam/share 这类）在 ack 返回
/// **之前**就把结果写好了；"先 remove 再等"会把唯一那份删掉 ⇒ 等一个永不再出现的文件 ⇒ 120s 超时。
/// tag 本身已保证唯一性，不需要靠删除来防旧文件。
fn wait_result_tagged(dir: &str, tag: &str) -> (Result<serde_json::Value, String>, String, bool) {
    let path = result_path_in(dir, tag);
    let pre = path.exists();
    let start = Instant::now();
    while start.elapsed() < POLL_TIMEOUT {
        if path.exists() {
            if let Ok(text) = std::fs::read_to_string(&path) {
                let _ = std::fs::remove_file(&path);
                if !text.trim().is_empty() {
                    return (
                        serde_json::from_str(&text).map_err(|e| format!("结果不是 JSON: {e}")),
                        path.display().to_string(),
                        pre,
                    );
                }
            }
        }
        std::thread::sleep(POLL_STEP);
    }
    (Err("等待 ArkTS 结果超时（120s）：看 hilog 里 dialog 分发器的日志".to_string()),
     path.display().to_string(), pre)
}

/// 探针日志：**边跑边写**。
///
/// 只在结尾一次性写的话，中途读到的永远是上一轮的内容 —— 会误判"改动没生效"（真机踩过）。
fn probe_log_append(dir: &str, text: &str) {
    let p = result_path_in(dir, "").with_file_name("dialog-probe.log");
    if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(&p) {
        use std::io::Write;
        let _ = f.write_all(text.as_bytes());
    }
}

/// 通用调用：发一条命令、等这一次的结果
pub fn invoke(app: &tauri::AppHandle, cmd: &str, payload: &str) -> Result<serde_json::Value, String> {
    let tag = format!(
        "{}",
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_millis())
            .unwrap_or(0)
    );
    let msg = format!(
        r#"{{"plugin":"__APP_TOKEN__","cmd":"{cmd}","save":false,"multiple":false,"payload":{payload},"tag":"{tag}"}}"#
    );
    let ack = dispatch_on_main(app, msg)?;
    let v: serde_json::Value = serde_json::from_str(&ack).map_err(|e| format!("ack 不是 JSON: {e}"))?;
    if v.get("ok").and_then(|x| x.as_bool()) != Some(true) {
        return Err(v.get("err").and_then(|x| x.as_str()).unwrap_or("ArkTS 拒绝执行").to_string());
    }
    let dir = v.get("dir").and_then(|x| x.as_str()).unwrap_or("").to_string();
    let ack_tag = v.get("tag").and_then(|x| x.as_str()).unwrap_or("").to_string();
    let use_tag = if ack_tag.trim().is_empty() { tag } else { ack_tag };
    let (res, path, pre) = wait_result_tagged(&dir, &use_tag);
    probe_log_append(&dir, &format!("cmd={cmd} tag={use_tag} path={path} pre_exists={pre}\n"));
    res
}

/// 启动时接一次：注册业务命令 + （可选）自检探针
pub fn install(app: tauri::AppHandle) {
    // 业务命令示例：Rust 侧想用一个能力，就这么调
    // let _ = invoke(&app, "__BIZ_CMD__", "{}");

    // 自检探针：只在编译时置 __APP_TOKEN___PROBE=1 才编进来（正常构建不含）
    if option_env!("__APP_TOKEN___PROBE") != Some("1") {
        return;
    }
    std::thread::spawn(move || {
        std::thread::sleep(Duration::from_secs(8));
        let _ = std::fs::remove_file(result_path_in("", "").with_file_name("dialog-probe.log"));
        probe_log_append("", "[probe] start\n");
        match invoke(&app, "echo", "{}") {
            Ok(v) => probe_log_append("", &format!("result={v}\n")),
            Err(e) => probe_log_append("", &format!("err={e}\n")),
        }
    });
}
