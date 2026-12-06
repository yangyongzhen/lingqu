package lingqu.tests

import lingqu.port.*
import std.collection.*

/*
 * 0.39.190 单测：R2-PORT-021 的纯函数 `stripUiContextBeforeSuper`。
 *
 * 为什么需要它：鸿蒙上「`getUIContext()` 在 `onWindowStageCreate` 里、`super` 之前被调用」会让
 * 整窗黑屏且**不崩、无日志**（异常在 async 里被吞 ⇒ super 执行不到 ⇒ loadContent 不调用）。
 * 这条只在真机上才能看出来，所以纯函数这一层必须把「该改 / 不该改」钉死，
 * 免得规则改成误伤——`super` 之后再取 UIContext（做 toast 之类）是合法用法。
 */

let ABILITY_WITH_UICONTEXT: String = """
import { RustAbility } from '@ohos-rs/ability'
import window from '@ohos.window';

export default class EntryAbility extends RustAbility {
  private uiCtx: object | undefined = undefined;

  async onWindowStageCreate(windowStage: window.WindowStage): Promise<void> {
    const window = windowStage.getMainWindowSync();
    await window.setWindowLayoutFullScreen(false);
    this.uiCtx = window.getUIContext();
    super.onWindowStageCreate(windowStage);
  }
}
"""

/** 主路径：super 之前的 getUIContext() 被注掉，且带上幂等标记 */
@Test
public func testStripUiContextBeforeSuperCommentsOut(): Unit {
    let fix = stripUiContextBeforeSuper(ABILITY_WITH_UICONTEXT)
    @Expect(fix.changed)
    @Expect(fix.text.contains(ARKTS_UICONTEXT_MARKER))
    // 原文那一行被注释掉（前缀 //），不再是可执行语句
    @Expect(fix.text.contains("// this.uiCtx = window.getUIContext();"))
    // super 那一行必须原样保留
    @Expect(fix.text.contains("    super.onWindowStageCreate(windowStage);"))
}

/** 幂等：已经有标记就不动（二次运行不该反复加注释） */
@Test
public func testStripUiContextBeforeSuperIsIdempotent(): Unit {
    let once = stripUiContextBeforeSuper(ABILITY_WITH_UICONTEXT)
    let twice = stripUiContextBeforeSuper(once.text)
    @Expect(!twice.changed)
    @Expect(twice.text == once.text)
}

/** 不该误伤：super **之后**的 getUIContext() 是合法用法，必须原样保留 */
@Test
public func testStripUiContextAfterSuperUntouched(): Unit {
    let src = """
  async onWindowStageCreate(windowStage: window.WindowStage): Promise<void> {
    super.onWindowStageCreate(windowStage);
    const ctx = windowStage.getMainWindowSync().getUIContext();
    ctx.getPromptAction().showToast({ message: "hi" });
  }
"""
    let fix = stripUiContextBeforeSuper(src)
    @Expect(!fix.changed)
    @Expect(fix.text.contains("const ctx = windowStage.getMainWindowSync().getUIContext();"))
}

/** 边界：不是这类 ability 文件（没有 super 行）时不动，只给说明 */
@Test
public func testStripUiContextNoSuperLine(): Unit {
    let src = """
export default class X {
  foo(): void {
    const c = window.getUIContext();
  }
}
"""
    let fix = stripUiContextBeforeSuper(src)
    @Expect(!fix.changed)
    @Expect(fix.text == src)
    @Expect(fix.note.contains("跳过"))
}
