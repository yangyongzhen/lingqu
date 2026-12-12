#!/usr/bin/env bash
# ============================================================================
# 单文件打包（Windows x64）· Linux 交叉版 —— 产出只有一个 main.exe
#
#   ./packaging/pack-win-single-full-linux.sh
#   产物：dist/lingqu-<版本>-win-x64-full/main.exe（+ README）
#
# 与 pack-win-single-full.sh（Git Bash 版）同流程，差异只在工具链形态：
#   · cjpm.exe → Linux cjpm + --target x86_64-w64-mingw32（cjc 交叉编已实测可行）
#   · gcc/windres/strip/objdump → x86_64-w64-mingw32-*（Ubuntu mingw-w64 包）
#   · stdx 静态树 → /opt/cangjie-stdx/stdx-windows-x64-1.2.0.1（本机已落位）
#   · WebView2 SDK → /opt/webview2sdk/sdk-1.0.2365.46（含 EventToken.h stub）
# 机制照原脚本：①a 静态 CLI（空资源表桥）→ ①b 应用侧静态桥+资源表 →
# ② 内嵌页面/能力 → ③ 改派生 toml（trap 还原）→ ④ 构建 → strip → 自检 → zip
# ============================================================================
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

die() { echo "[pack-full-linux] $*" >&2; exit 1; }

# ---------- 环境 ----------
: "${CANGJIE_HOME:=/opt/cangjie/cangjie}"
export CANGJIE_HOME
export LD_LIBRARY_PATH="$CANGJIE_HOME/runtime/lib/linux_x86_64_cjnative${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
export PATH="$CANGJIE_HOME/bin:$CANGJIE_HOME/tools/bin:$PATH"

# cli/cjpm.toml 与派生骨架里都引用 ${CJ_TAURI_ROOT}，cjpm 构建期要能展开
FRAMEWORK="${CJ_TAURI_ROOT:-/root/test/cj/cj-tauri}"
export CJ_TAURI_ROOT="$FRAMEWORK"

STDX_WIN_STATIC="$ROOT/dist/.stdx-win/windows_x86_64_cjnative/static/stdx"
if [ ! -d "$STDX_WIN_STATIC" ]; then
    # 版本必须与 SDK 配套（0.39.223 实测）：stdx 1.2.0.1 + SDK 1.2.1 时，预加载
    # libcrypto 成功但运行时 digest 仍解析不到 OpenSSL ⇒ 所有 SHA256 校验瘫
    # ⇒「没找到可用的 cjh」。所以 1.2.1.1 优先，1.2.0.1 只作兜底并告警。
    mkdir -p "$ROOT/dist/.stdx-win"
    if [ -d /root/.cangjie/stdx/cangjie-stdx-windows-x64-1.2.1.1/windows_x86_64_cjnative ]; then
        cp -r /root/.cangjie/stdx/cangjie-stdx-windows-x64-1.2.1.1/windows_x86_64_cjnative "$ROOT/dist/.stdx-win/"
    elif [ -d /opt/cangjie-stdx/stdx-windows-x64-1.2.1.1/windows_x86_64_cjnative ]; then
        cp -r /opt/cangjie-stdx/stdx-windows-x64-1.2.1.1/windows_x86_64_cjnative "$ROOT/dist/.stdx-win/"
    elif [ -d /opt/cangjie-stdx/stdx-windows-x64-1.2.0.1/windows_x86_64_cjnative ]; then
        echo "[warn] 只有 stdx 1.2.0.1 可用（与 SDK 1.2.1 不配套，digest 可能瘫）——建议补 1.2.1.1" >&2
        cp -r /opt/cangjie-stdx/stdx-windows-x64-1.2.0.1/windows_x86_64_cjnative "$ROOT/dist/.stdx-win/"
    else
        die "缺 Windows stdx 静态树（/opt 或 ~/.cangjie 均未找到）"
    fi
fi
[ -f "$STDX_WIN_STATIC/libstdx.a" ] || die "stdx 静态树不完整: $STDX_WIN_STATIC"

# ①a 的 CLI 交叉编也要 stdx 静态层：cli/cjpm.toml 的 bin-dependencies 引用 ${CANGJIE_STDX}
export CANGJIE_STDX="$STDX_WIN_STATIC"

WEBVIEW2_INCLUDE="${WEBVIEW2_SDK_ROOT:-/opt/webview2sdk/sdk-1.0.2365.46}/build/native/include"
[ -f "$WEBVIEW2_INCLUDE/WebView2.h" ] || die "缺 WebView2.h: $WEBVIEW2_INCLUDE（NuGet Microsoft.Web.WebView2 1.0.2365.46）"
# EventToken.h stub（mingw 不带，WebView2.h 只用 EventRegistrationToken）
[ -f "$WEBVIEW2_INCLUDE/EventToken.h" ] || cat > "$WEBVIEW2_INCLUDE/EventToken.h" <<'EOF'
#ifndef __EventToken_h__
#define __EventToken_h__
typedef struct EventRegistrationToken { long long value; } EventRegistrationToken;
#endif
EOF

NATIVE="$FRAMEWORK/native"
[ -f "$NATIVE/core/bridge_core.c" ] || die "缺框架 C 桥源码: $NATIVE/core/bridge_core.c"
LOADER_DLL="$NATIVE/webview2/WebView2Loader.dll"
[ -f "$LOADER_DLL" ] || die "缺 $LOADER_DLL"

GCC=x86_64-w64-mingw32-gcc
AR=x86_64-w64-mingw32-ar
WINDRES=x86_64-w64-mingw32-windres
STRIP=x86_64-w64-mingw32-strip
OBJDUMP=x86_64-w64-mingw32-objdump
CJPM=cjpm
for t in "$GCC" "$AR" "$WINDRES" "$STRIP" "$OBJDUMP" "$CJPM" sha256sum; do
    command -v "$t" >/dev/null 2>&1 || die "缺工具 $t"
done

VER="$(sed -n 's/^ *version *= *"\([^"]*\)".*/\1/p' cjpm.toml | head -1)"
[ -n "$VER" ] || die "读不到 cjpm.toml 的 version"
NAME="lingqu-$VER-win-x64-full"
OUT="dist/$NAME"
WORK="dist/.work-full-linux"
rm -rf "$WORK" "$OUT"
mkdir -p "$WORK/bridge" "$WORK/bridge-cli" "$OUT"

# ---------- ⓿ 备份与无条件还原 ----------
PA="src/packed_assets.cj"
TOML="targets/desktop/cjpm.toml"
PA_BAK="$WORK/packed_assets.cj.bak"
TOML_BAK="$WORK/desktop-cjpm.toml.bak"
cp "$PA" "$PA_BAK"
cp "$TOML" "$TOML_BAK"
restore() {
    cp "$PA_BAK" "$PA"
    cp "$TOML_BAK" "$TOML"
    echo "[i] 已还原 src/packed_assets.cj / targets/desktop/cjpm.toml"
}
trap restore EXIT

TARGET=x86_64-w64-mingw32

# ---------- ① 静态桥（WebView2Loader 字节内嵌）----------
echo "[1/6] 内嵌 WebView2Loader 字节 + 静态桥"
LOADER_BYTES="$(stat -c%s "$LOADER_DLL")"
{
    printf '#define CJ_WV2_LOADER_SIZE %su\n' "$LOADER_BYTES"
    printf 'static const unsigned char CJ_WV2_LOADER_BYTES[CJ_WV2_LOADER_SIZE] = {\n'
    od -An -v -tu1 "$LOADER_DLL" | awk '{for (i = 1; i <= NF; i++) printf "0x%02x,", $i; printf "\n"}'
    printf '};\n'
} > "$WORK/bridge/webview2_loader_embed.h"
cp "$WORK/bridge/webview2_loader_embed.h" "$WORK/bridge-cli/webview2_loader_embed.h"

# CLI 用桥的资源表存根（CLI 不释放任何随包资源）
cat > "$WORK/bridge-cli/pack_assets_map.h" <<'EOF'
/* CLI 专用桥的资源表存根：CLI 不释放任何随包资源，空表即可。 */
typedef struct {
    int id;
    const char *name;
} CjPackAsset;
static const CjPackAsset CJ_PACK_ASSETS[] = { { 0, "" } };
EOF

BRIDGE_FLAGS=(-c -O2 -fstack-protector-all
    -DCJ_EMBED_WEBVIEW2_LOADER -DCJ_PACK_ASSETS_EMBEDDED
    -I"$WORK/bridge-cli" -I"$NATIVE/core" -I"$WEBVIEW2_INCLUDE")

# ---------- ①a 静态编 lingqu-cli（Windows 目标）----------
echo "[1a/6] 静态交叉编 lingqu-cli"
cp cli/cjpm.toml "$WORK/cli-cjpm.toml.bak"
CLI_TOML_RESTORED=0
restore_cli() {
    if [ "$CLI_TOML_RESTORED" = "0" ]; then
        cp "$WORK/cli-cjpm.toml.bak" cli/cjpm.toml
        CLI_TOML_RESTORED=1
    fi
}
trap 'restore_cli; restore' EXIT

# 改 cli/cjpm.toml：静态 + Windows 链接行（CLI 用空资源表桥）。
# bin-dependencies 的 path-option 必须把 stdx 静态层加进去——原版只指框架 native，
# 而交叉编时 CANGJIE_STDX 不进搜索（cjpm --target 只用 bin-dependencies 解析 stdx 包）。
sed -i 's|^  compile-option = ""$|  compile-option = "--static --static-std"|' cli/cjpm.toml
sed -i 's|path-option = \["${CJ_TAURI_ROOT}/native"\]|path-option = ["${CANGJIE_STDX}", "${CJ_TAURI_ROOT}/native"]|' cli/cjpm.toml
sed -i "s|^  link-option = \"\"$|  link-option = \"-L/usr/x86_64-w64-mingw32/lib -L$ROOT/$WORK/bridge-cli -lcjtbridge -lole32 -loleaut32 -luuid -lcomdlg32 -lgdi32 -loleacc -lshlwapi -lshcore -lshell32 -ladvapi32 -lcrypt32 -lbcrypt -lws2_32 -liphlpapi -luserenv -lpsapi --subsystem=console\"|" cli/cjpm.toml
grep -q -- '--static --static-std' cli/cjpm.toml || die "没改上 cli compile-option"

rm -rf cli/target
( cd cli && "$CJPM" build --target $TARGET ) || die "静态交叉编 lingqu-cli 失败"
CLI_EXE="$ROOT/cli/target/$TARGET/release/bin/main.exe"
[ -f "$CLI_EXE" ] || die "静态 CLI 没产出: $CLI_EXE"
cp "$CLI_EXE" "$WORK/lingqu-cli.exe"
CLI_RAW="$(stat -c%s "$WORK/lingqu-cli.exe")"
if ! $STRIP "$WORK/lingqu-cli.exe" 2>/dev/null; then
    die "lingqu-cli strip 失败（仍 ${CLI_RAW} 字节）"
fi
echo "      CLI: ${CLI_RAW} → $(stat -c%s "$WORK/lingqu-cli.exe") 字节（strip 后）"
restore_cli

# ---------- ①b 应用侧桥 + 随包资源表（含 cjh 五件与 CLI）----------
echo "[1b/6] 应用侧静态桥 + 随包资源表"
RC_FILE="$WORK/bridge/pack_assets.rc"
MAP_HDR="$WORK/bridge/pack_assets_map.h"
: > "$RC_FILE"
{
    printf '/* 打包器生成：资源 ID -> 释放文件名。不要手改。 */\n'
    printf 'typedef struct {\n    int id;\n    const char *name;\n} CjPackAsset;\n'
    printf 'static const CjPackAsset CJ_PACK_ASSETS[] = {\n'
} > "$MAP_HDR"
ASSET_COUNT=0
ASSET_ID=1001
while IFS= read -r line; do
    line="$(printf '%s' "$line" | tr -d '\r' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    case "$line" in '' | '#'*) continue ;; esac
    [ -f "$ROOT/$line" ] || die "packaging/pack-assets.txt 指向的文件不存在: $line"
    printf '%d RCDATA "%s"\n' "$ASSET_ID" "$ROOT/$line" >> "$RC_FILE"
    printf '    { %d, "%s" },\n' "$ASSET_ID" "$(basename "$line")" >> "$MAP_HDR"
    ASSET_COUNT=$((ASSET_COUNT + 1))
    ASSET_ID=$((ASSET_ID + 1))
done < packaging/pack-assets.txt
[ -f "$WORK/lingqu-cli.exe" ] || die "①a 没产出静态 CLI"
printf '%d RCDATA "%s"\n' "$ASSET_ID" "$ROOT/$WORK/lingqu-cli.exe" >> "$RC_FILE"
printf '    { %d, "lingqu-cli.exe" },\n' "$ASSET_ID" >> "$MAP_HDR"
ASSET_COUNT=$((ASSET_COUNT + 1))
ASSET_ID=$((ASSET_ID + 1))
printf '};\n' >> "$MAP_HDR"
[ "$ASSET_COUNT" -gt 0 ] || die "pack-assets.txt 里没有有效条目"

# ---------- ①b-防呆：vendor 五件套必须与 CJH_VENDOR_FILES 逐项对齐 ----------
# 现场（0.39.222 单文件包不可用）：打包时 vendor 里还是旧版 cjh，而 src/cjh_host.cj 的
# CJH_VENDOR_FILES 已是新版哈希 ⇒ 运行期释放出来 SHA256 校验不过 ⇒「没找到可用的 cjh」。
# 判据（§4-33 同族）：随包清单与校验常量必须同源核对——打包期就对，别等用户装机才发现。
CJH_HOST_SRC="$ROOT/src/cjh_host.cj"
while IFS= read -r line; do
    line="$(printf '%s' "$line" | tr -d '\r' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
    case "$line" in '' | '#'*) continue ;; esac
    case "$line" in vendor/cjh/*)
        name="$(basename "$line")"
        want="$(sed -n "s/.*$name\", \"\([0-9a-f]\{64\}\)\").*/\1/p" "$CJH_HOST_SRC" | head -1)"
        [ -n "$want" ] || die "在 $CJH_HOST_SRC 的 CJH_VENDOR_FILES 里找不到「$name」——新加了文件就两处一起改（AGENTS §2.3 同一条纪律）"
        got="$(sha256sum "$ROOT/$line" | awk '{print $1}')"
        [ "$got" = "$want" ] || die "随包文件与校验常量不符：$line expected=$want got=$got ——多半是升了 cjh 版本只改了一边，先对齐 vendor 与 CJH_VENDOR_FILES 再打包"
        echo "      ✔ $name 哈希与 CJH_VENDOR_FILES 一致"
        ;;
esac
done < packaging/pack-assets.txt

echo "      随包资源 $ASSET_COUNT 个"

( cd "$WORK/bridge" && $WINDRES -O coff -i pack_assets.rc -o pack_assets.o ) || die "windres 编译资源失败"
$GCC -c -O2 -fstack-protector-all \
    -DCJ_EMBED_WEBVIEW2_LOADER -DCJ_PACK_ASSETS_EMBEDDED \
    -I"$WORK/bridge" -I"$NATIVE/core" -I"$WEBVIEW2_INCLUDE" \
    "$NATIVE/core/bridge_core.c" "$NATIVE/platforms/windows/bridge_win.c" || die "应用侧静态桥编译失败"
mv -f bridge_core.o bridge_win.o "$WORK/bridge/"
( cd "$WORK/bridge" && $AR rcs libcjtbridge.a bridge_core.o bridge_win.o )
[ -f "$WORK/bridge/libcjtbridge.a" ] || die "静态桥没产出"

# ---------- ② 内嵌页面与能力清单 ----------
echo "[2/6] 生成内嵌资产（base64）"
[ -f assets/ui/index.html ] || die "缺 assets/ui/index.html"
[ -d assets/capabilities ] || die "缺 assets/capabilities/"
UI_B64="$(base64 -w0 assets/ui/index.html)"
CAPS_B64=""
for f in assets/capabilities/*.json; do
    [ -f "$f" ] || continue
    one="$(base64 -w0 "$f")"
    if [ -z "$CAPS_B64" ]; then CAPS_B64="$one"; else CAPS_B64="$CAPS_B64,$one"; fi
done
[ -n "$CAPS_B64" ] || die "assets/capabilities/ 下没有 json"
SKILL_B64=""
[ -f skills/t2h-ohos-port/SKILL.md ] && SKILL_B64="$(base64 -w0 skills/t2h-ohos-port/SKILL.md)"
CLI_SHA="$(sha256sum "$WORK/lingqu-cli.exe" | awk '{print $1}')"
[ ${#CLI_SHA} -eq 64 ] || die "算 CLI 的 SHA256 失败"
{
    echo 'package lingqu'
    echo ''
    echo '/* 由 packaging/pack-win-single-full-linux.sh 在构建期整体覆盖（仓库里是空存根）。 */'
    echo ''
    printf 'public let PACKED_UI_B64: String = "%s"\n' "$UI_B64"
    printf 'public let PACKED_CAPS_B64: String = "%s"\n' "$CAPS_B64"
    printf 'public let PACKED_SKILL_B64: String = "%s"\n' "$SKILL_B64"
    printf 'public let PACKED_CLI_SHA256: String = "%s"\n' "$CLI_SHA"
} > "$PA"
echo "      页面 $((${#UI_B64} / 1024)) KB｜能力清单 $((${#CAPS_B64} / 1024)) KB｜CLI sha256 ${CLI_SHA:0:12}…"

# ---------- ③ 改派生 cjpm.toml ----------
echo "[3/6] 临时改 $TOML（静态 + 静态桥 + 资源对象）"
sed -i 's|^\(  compile-option = \)""$|\1"--static --static-std"|' "$TOML"
LINK_LINE="  link-option = \"-L/usr/x86_64-w64-mingw32/lib -L$ROOT/$WORK/bridge -lcjtbridge $ROOT/$WORK/bridge/pack_assets.o -lole32 -loleaut32 -luuid -lcomdlg32 -lgdi32 -loleacc -lshlwapi -lshcore -lshell32 -ladvapi32 -lcrypt32 -lbcrypt -lws2_32 -liphlpapi -luserenv -lpsapi --subsystem=windows\""
awk -v repl="$LINK_LINE" '
    /--subsystem=windows/ { print repl; next }
    { print }
' "$TOML" > "$TOML.new" && mv "$TOML.new" "$TOML"
grep -q -- '--static --static-std' "$TOML" || die "没改上 compile-option"
grep -q -- 'pack_assets.o' "$TOML" || die "没改上 link-option"

# ---------- ④ 构建（Windows 目标，全量重编）----------
echo "[4/6] 交叉构建（几分钟）"
export CANGJIE_STDX="$STDX_WIN_STATIC"
rm -rf targets/desktop/target
( cd targets/desktop && "$CJPM" build --target $TARGET ) || die "交叉构建失败"

EXE="targets/desktop/target/$TARGET/release/bin/main.exe"
[ -f "$EXE" ] || die "没有产出 $EXE"
SIZE_RAW="$(stat -c%s "$EXE")"
cp "$EXE" "$OUT/main.exe"
cp packaging/README-full.md "$OUT/README.md"

echo "[5/6] strip"
$STRIP "$OUT/main.exe" 2>/dev/null || echo "[strip] 警告：strip 失败，保留未裁剪的 exe（$SIZE_RAW 字节）" >&2
echo "      ${SIZE_RAW} → $(stat -c%s "$OUT/main.exe") 字节"

# ---------- ⑤ 自检：不许再依赖那些 DLL，且必须有资源节 ----------
echo "[6/6] 自检（导入表 / 资源节）"
IMPORTS="$($OBJDUMP -p "$OUT/main.exe" | sed -n 's/.*DLL Name: *//p' | tr -d '\r' | sort -u)"
for bad in libcjtbridge.dll WebView2Loader.dll libcangjie-runtime.dll libboundscheck.dll; do
    if echo "$IMPORTS" | grep -qi "^${bad}$"; then
        echo "[x] main.exe 仍导入 $bad —— 静态化没成功" >&2
        echo "$IMPORTS" | sed 's/^/      /' >&2
        exit 4
    fi
done
$OBJDUMP -h "$OUT/main.exe" | grep -qi '\.rsrc' || die "main.exe 没有 .rsrc 节 —— 随包资源（cjh）没嵌进去"
echo "      导入表：$(echo "$IMPORTS" | tr '\n' ' ')"
echo "      有 .rsrc 资源节 ✔"

# ---------- ⑥ 打 zip ----------
echo "[6/6] 打 zip"
if command -v zip >/dev/null 2>&1; then
    ( cd dist && rm -f "$NAME.zip" && zip -qr "$NAME.zip" "$NAME" )
else
    python3 -c "import shutil; shutil.make_archive('$ROOT/dist/$NAME', 'zip', '$ROOT/dist', '$NAME')"
fi
SIZE_MB=$(( $(stat -c%s "$OUT/main.exe") / 1024 / 1024 ))
echo "[ok] 版本 $VER（full single-file, Linux cross）｜main.exe ${SIZE_MB} MB｜包里只有 main.exe + README"
echo "     目录：$ROOT/$OUT"