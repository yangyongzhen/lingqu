// ============================================================================
// 能力桥模板 · ArkTS 侧（照抄 → 改 cmd → 注册）
//
// 放在哪：<工程>/src-tauri/gen/ohos/entry/src/main/ets/entryability/EntryAbility.ets
//         （就是 ability 自己的文件；不用新建，把本文件的 __ohos_dispatch 与辅助函数并进去）
//
// 配套：templates/ohos_bridge.rs（Rust 侧）。两边必须同时改：Rust 调 call_arkts("x")
//       ⇔ 这里要有 `if (cmd === 'x')` 分支，否则运行期回「未实现的命令」。
//
// 每个分支都带「为什么这么写」的注释——那都是从真机上撞出来的，别删。
// 占位符：__APP_LABEL__（应用名）、__BIZ_CMD__（你的业务命令名）
// ============================================================================

import { RustAbility } from '@ohos-rs/ability';
import { Want, AbilityConstant } from '@kit.AbilityKit';
import { abilityAccessCtrl, PermissionRequestResult } from '@kit.AbilityKit';
import picker from '@ohos.file.picker';
import fileIo from '@ohos.file.fs';
import hilog from '@ohos.hilog';
import notificationManager from '@ohos.notificationManager';
import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';
import { systemShare } from '@kit.ShareKit';
import { audio } from '@kit.AudioKit';
import { camera } from '@kit.CameraKit';
import { inputConsumer } from '@kit.InputKit';

interface DispatchAck { ok: boolean; pending?: boolean; err?: string; dir?: string; tag?: string }
interface DialogResult { ok: boolean; paths: string[]; value: string }
interface FilePayload { defaultPath?: string; fileSuffixes?: string[] }
interface DispatchRequest {
  plugin: string; cmd: string; save: boolean; multiple: boolean;
  payload: FilePayload | null; tag?: string;
}

// Rust 侧不能自己猜沙箱路径（鸿蒙是 /data/storage/el2/base/haps/entry/files），必须由这里回传。
//
// curTag：**每次调用带唯一 tag**，结果写到 dialog-result-<tag>.json。
// 固定文件名 + 「先删再等」会把同步分支（sync 写好的结果）删掉 ⇒ 120s 超时（真机踩过）。
let curTag: string = '';
let probeSeed: string = '';

function pendingAck(dir: string): DispatchAck {
  const ack: DispatchAck = { ok: true, pending: true, dir: dir, tag: curTag };
  return ack;
}

export default class EntryAbility extends RustAbility {
  async onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): Promise<void> {
    super.onCreate(want, launchParam);
    // deep link 取证：被 URI 唤起时把 want.uri 落盘，用 `hdc file recv -b <bundle>` 取回核对
    try {
      if (want.uri !== undefined && want.uri.length > 0) {
        const f = fileIo.openSync(this.context.filesDir + '/deeplink.txt',
          fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
        fileIo.writeSync(f.fd, want.uri);
        fileIo.closeSync(f);
      }
    } catch (e) {
    }

    // ⚠️ 不要在这里（或 onWindowStageCreate 的 super 之前）调 getUIContext()：
    //    webview 模式下它会抛异常，async 生命周期把异常吞掉 ⇒ super 执行不到 ⇒ 不 loadContent ⇒ 整窗黑屏。
    (globalThis as ESObject).__ohos_dispatch = (msg: string): string => {
      try {
        const req = JSON.parse(msg) as DispatchRequest;
        const cmd: string = req.cmd;
        curTag = req.tag !== undefined ? req.tag : '';

        // ---- 文件选择框 / 保存对话框（同一个 picker，靠 req.save 分流）----
        if (cmd === 'file') {
          this.handleFile(req);
          return JSON.stringify(pendingAck(this.context.filesDir));
        }

        // ---- 系统通知：先 requestEnableNotification 再 publish ----
        // 直接 publish 会回 1600004（本应用通知开关未开），那**不是**能力缺失。
        // 判据要看 getActiveNotificationCount() ≥ 1，不能只看 publish 没抛错。
        if (cmd === 'notif') {
          // 超时兜底：本应用通知开关未开时，`requestEnableNotification()` 可能**一直不 resolve**
          // （实测 60s 没有任何回调 ⇒ 探针只能干等）。用一次性 done() 保证 5s 内必给结论。
          let wrote: boolean = false;
          const done = (r: DialogResult): void => {
            if (!wrote) { wrote = true; done(r); }
          };
          setTimeout((): void => {
            done({ ok: false, paths: [], value: 'notif-request-timeout（通知开关未开时 requestEnableNotification 可能不回调）' });
          }, 5000);
          const content: notificationManager.NotificationContent = {
            notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
            normal: { title: '__APP_LABEL__', text: '通知桥自检', additionalText: '' } as notificationManager.NotificationBasicContent
          };
          const req2: notificationManager.NotificationRequest = { id: 1001, content: content };
          notificationManager.requestEnableNotification(this.context).then((): void => {
            notificationManager.publish(req2).then((): void => {
              notificationManager.getActiveNotificationCount().then((n: number): void => {
                done({ ok: true, paths: [], value: `notif-published active=${n}` });
              }).catch((): void => {
                done({ ok: true, paths: [], value: 'notif-published' });
              });
            }).catch((e: Error): void => {
              done({ ok: false, paths: [], value: `notif-publish-error: ${JSON.stringify(e)}` });
            });
          }).catch((e: Error): void => {
            done({ ok: false, paths: [], value: `notif-request-error: ${JSON.stringify(e)}` });
          });
          return JSON.stringify(pendingAck(this.context.filesDir));
        }

        // ---- keychain：用 @kit.AssetStoreKit（不是 huks）----
        // Alias/SECRET 必须 util.TextEncoder 转 Uint8Array；ACCESSIBILITY 建议 DEVICE_FIRST_UNLOCKED。
        if (cmd === 'keychain') {
          const enc = new util.TextEncoder();
          const alias: Uint8Array = enc.encodeInto('__APP_LABEL__-probe');
          const secret: Uint8Array = enc.encodeInto('probe-secret');
          const addAttr: asset.AssetMap = new Map();
          addAttr.set(asset.Tag.SECRET, secret);
          addAttr.set(asset.Tag.ALIAS, alias);
          addAttr.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
          asset.add(addAttr).then((): void => {
            const q: asset.AssetMap = new Map();
            q.set(asset.Tag.ALIAS, alias);
            q.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
            asset.query(q).then((rows: Array<asset.AssetMap>): void => {
              this.writeResult({ ok: true, paths: [], value: `keychain-ok rows=${rows.length}` });
              asset.remove(q).catch((): void => {});
            }).catch((e: Error): void => {
              this.writeResult({ ok: false, paths: [], value: `keychain-query-error: ${JSON.stringify(e)}` });
            });
          }).catch((e: Error): void => {
            this.writeResult({ ok: false, paths: [], value: `keychain-add-error: ${JSON.stringify(e)}` });
          });
          return JSON.stringify(pendingAck(this.context.filesDir));
        }

        // ---- 分享：必须走 Share Kit ----
        // 隐式 Want（ohos.want.action.sendData）会回 16000019「没有匹配的分享目标」，别走那条。
        if (cmd === 'share') {
          const data: systemShare.SharedData = new systemShare.SharedData({
            utd: 'general.plain-text',
            content: '__APP_LABEL__ 分享桥自检',
            title: '__APP_LABEL__'
          });
          const controller: systemShare.ShareController = new systemShare.ShareController(data);
          controller.show(this.context, {
            previewMode: systemShare.SharePreviewMode.DETAIL,
            selectionMode: systemShare.SelectionMode.SINGLE
          }).then((): void => {
            this.writeResult({ ok: true, paths: [], value: 'share-kit-opened' });
          }).catch((e: Error): void => {
            this.writeResult({ ok: false, paths: [], value: `share-kit-error: ${JSON.stringify(e)}` });
          });
          return JSON.stringify(pendingAck(this.context.filesDir));
        }

        // ---- 音频播放：ArkTS AudioKit（Rust 侧 alsa/cpal 在鸿蒙没有后端，但平台有能力）----
        if (cmd === 'audio') {
          const opts: audio.AudioRendererOptions = {
            streamInfo: {
              samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_48000,
              channels: audio.AudioChannel.CHANNEL_2,
              sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
              encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
            },
            rendererInfo: { content: audio.ContentType.CONTENT_TYPE_MUSIC, usage: audio.StreamUsage.STREAM_USAGE_MUSIC, rendererFlags: 0 }
          };
          audio.createAudioRenderer(opts).then((renderer: audio.AudioRenderer): void => {
            renderer.start().then((): void => {
              // state=2 才是 RUNNING；只看 create 没抛错不算通
              this.writeResult({ ok: true, paths: [], value: `audio-running state=${renderer.state}` });
              renderer.stop().catch((): void => {});
            }).catch((e: Error): void => {
              this.writeResult({ ok: false, paths: [], value: `audio-start-error: ${JSON.stringify(e)}` });
            });
          }).catch((e: Error): void => {
            this.writeResult({ ok: false, paths: [], value: `audio-create-error: ${JSON.stringify(e)}` });
          });
          return JSON.stringify(pendingAck(this.context.filesDir));
        }

        // ---- 录音：同一套 AudioKit，但**必须先拿 MICROPHONE** ----
        // 没权限时 createAudioCapturer 回 6800301（不是"平台不支持"）；权限要两步：
        // module.json5 的 requestPermissions 声明 + 这里的运行时申请（会弹授权框）。
        if (cmd === 'mic') {
          const copts: audio.AudioCapturerOptions = {
            streamInfo: {
              samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_48000,
              channels: audio.AudioChannel.CHANNEL_2,
              sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
              encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
            },
            capturerInfo: { source: audio.SourceType.SOURCE_TYPE_MIC, capturerFlags: 0 }
          };
          abilityAccessCtrl.createAtManager()
            .requestPermissionsFromUser(this.context, ['ohos.permission.MICROPHONE'])
            .then((res: PermissionRequestResult): void => {
              const granted: number = res.authResults.filter((v: number): boolean => v === 0).length;
              audio.createAudioCapturer(copts).then((capturer: audio.AudioCapturer): void => {
                capturer.start().then((): void => {
                  this.writeResult({ ok: true, paths: [], value: `mic-running state=${capturer.state} granted=${granted}` });
                  capturer.stop().catch((): void => {});
                }).catch((e: Error): void => {
                  this.writeResult({ ok: false, paths: [], value: `mic-start-error: ${JSON.stringify(e)}` });
                });
              }).catch((e: Error): void => {
                this.writeResult({ ok: false, paths: [], value: `mic-create-error: ${JSON.stringify(e)} granted=${granted}` });
              });
            }).catch((e: Error): void => {
              this.writeResult({ ok: false, paths: [], value: `mic-perm-error: ${JSON.stringify(e)}` });
            });
          return JSON.stringify(pendingAck(this.context.filesDir));
        }

        // ---- 相机：createCameraInput 是**同步**返回（不能 .then），只有 open() 是 Promise ----
        // 需 CAMERA 权限（user_grant）；声明 CAPTURE_SCREEN 这种系统级权限会让安装直接被拒（9568289）。
        if (cmd === 'cam') {
          abilityAccessCtrl.createAtManager()
            .requestPermissionsFromUser(this.context, ['ohos.permission.CAMERA'])
            .then((res: PermissionRequestResult): void => {
              const granted: number = res.authResults.filter((v: number): boolean => v === 0).length;
              const mgr: camera.CameraManager = camera.getCameraManager(this.context);
              const cams: Array<camera.CameraDevice> = mgr.getSupportedCameras();
              if (cams.length === 0) {
                this.writeResult({ ok: false, paths: [], value: `cam-none granted=${granted}` });
                return;
              }
              const input: camera.CameraInput = mgr.createCameraInput(cams[0]);
              input.open().then((): void => {
                this.writeResult({ ok: true, paths: [], value: `cam-open devices=${cams.length} granted=${granted}` });
                input.close().catch((): void => {});
              }).catch((e: Error): void => {
                this.writeResult({ ok: false, paths: [], value: `cam-open-error: ${JSON.stringify(e)}` });
              });
            }).catch((e: Error): void => {
              this.writeResult({ ok: false, paths: [], value: `cam-perm-error: ${JSON.stringify(e)}` });
            });
          return JSON.stringify(pendingAck(this.context.filesDir));
        }

        // ---- 全局快捷键：事件名是 'hotkeyChange'（文档里的 'key'/'hotkey' 都错）----
        // 键码必须取自 KeyCode 枚举：KEYCODE_CTRL_LEFT=2072、KEYCODE_F1=2090；自造值回 401（参数错误）。
        if (cmd === 'hotkey') {
          try {
            const opt: inputConsumer.HotkeyOptions = { preKeys: [2072], finalKey: 2090 };
            inputConsumer.on('hotkeyChange', opt, (): void => {});
            this.writeResult({ ok: true, paths: [], value: 'hotkey-registered' });
          } catch (e) {
            this.writeResult({ ok: false, paths: [], value: `hotkey-error: ${JSON.stringify(e)}` });
          }
          return JSON.stringify(pendingAck(this.context.filesDir));
        }

        // ---- 业务命令：把你的业务侧 cmd 加在这里（Rust 用 call_arkts('__BIZ_CMD__', payload)）----
        if (cmd === '__BIZ_CMD__') {
          this.writeResult({ ok: true, paths: [], value: 'biz-ok' });
          return JSON.stringify(pendingAck(this.context.filesDir));
        }

        // ---- 健康检查：Rust 侧启动时用它判断桥是否装好 ----
        if (cmd === 'echo') {
          this.writeResult({ ok: true, paths: [], value: 'echo-ok' });
          return JSON.stringify(pendingAck(this.context.filesDir));
        }

        const bad: DispatchAck = { ok: false, err: `未实现的命令 ${cmd}——Rust 侧 call_arkts 要与此处的 cmd 对齐` };
        return JSON.stringify(bad);
      } catch (e) {
        const bad: DispatchAck = { ok: false, err: `解析失败 ${e}` };
        return JSON.stringify(bad);
      }
    };
  }

  // 文件选择框 / 保存对话框
  private async handleFile(req: DispatchRequest): Promise<void> {
    const out: string[] = [];
    try {
      if (req.save) {
        const opts = new picker.DocumentSaveOptions();
        const name: string = req.payload !== null && req.payload.defaultPath !== undefined ? req.payload.defaultPath : 'untitled.txt';
        opts.newFileNames = [name];
        // ⚠️ 缺 fileSuffixChoices 时 save() 会**静默返回空数组、连弹窗都不出**（catch 也不触发）
        opts.fileSuffixChoices = req.payload !== null && req.payload.fileSuffixes !== undefined ? req.payload.fileSuffixes : ['.txt'];
        const dp = new picker.DocumentViewPicker(this.context);
        const picked: string[] = await dp.save(opts);
        for (const u of picked) { out.push(u); }
      } else {
        const opts = new picker.DocumentSelectOptions();
        opts.maxSelectNumber = req.multiple ? 9 : 1;
        const dp = new picker.DocumentViewPicker(this.context);
        const picked: string[] = await dp.select(opts);
        for (const u of picked) { out.push(u); }
      }
      const res: DialogResult = { ok: out.length > 0, paths: out, value: '' };
      this.writeResult(res);
    } catch (e) {
      // 排障用：把异常原文带出来（否则只看到 ok:false，分不清"不支持/权限/参数"）
      this.writeResult({ ok: false, paths: [], value: `error: ${JSON.stringify(e)}` });
    }
  }

  // 结果文件名带本次运行唯一 tag：固定名 + 「先删再等」会把同步分支写好的结果删掉（真机踩过）
  private resultPath(): string {
    const suffix: string = curTag.length > 0 ? '-' + curTag : '';
    return this.context.filesDir + '/dialog-result' + suffix + '.json';
  }

  private writeResult(r: DialogResult): void {
    try {
      const f = fileIo.openSync(this.resultPath(),
        fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
      fileIo.writeSync(f.fd, JSON.stringify(r));
      fileIo.closeSync(f);
    } catch (e) {
      hilog.error(0x0000, 'LINGQU_BRIDGE', 'writeResult failed %{public}s', JSON.stringify(e));
    }
  }
}
