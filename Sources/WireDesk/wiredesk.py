#!/usr/bin/env python3
"""WireDesk Android session helper for macOS. See README.md before first use."""

from pathlib import Path
import ctypes as C
import getpass
import os
import re
import shutil
import subprocess as sp
import sys
import time

DEVICE_FILE = Path.home() / "Library/Application Support/WireDesk/device.local"
SERIAL = ""

SERVICE = "Pixel8Pro-PIN"
os.environ["PATH"] += ":/opt/homebrew/bin:/usr/local/bin"


def run(*args, timeout=6):
    p = sp.run(
        args,
        stdin=sp.DEVNULL,
        stdout=sp.PIPE,
        stderr=sp.DEVNULL,
        text=True,
        errors="replace",
        timeout=timeout,
    )
    return p.stdout.strip() if not p.returncode else ""


def shell(target, *args):
    return run("adb", "-s", target, "shell", *args)


def valid_serial(value):
    return bool(re.fullmatch(r"[A-Za-z0-9_-]{5,64}", value))


def bound_serial():
    try:
        value = DEVICE_FILE.read_text(encoding="ascii").strip()
    except (OSError, UnicodeError):
        value = ""
    if not valid_serial(value):
        raise RuntimeError(
            "请先通过 USB 连接 Pixel 8 Pro 并在仓库根目录运行 python3 Sources/WireDesk/wiredesk.py --bind。"
        )
    return value


def bind_pixel():
    # Bind only a single authorized physical Pixel. Do not accept an IP here.
    if not sys.stdin.isatty():
        raise RuntimeError("请在终端绑定设备。")
    candidates = []
    for line in run("adb", "devices", "-l").splitlines():
        cols = line.split()
        if len(cols) < 2 or cols[1] != "device" or not valid_serial(cols[0]):
            continue
        t = cols[0]
        if (
            shell(t, "getprop", "ro.product.model") == "Pixel 8 Pro"
            and shell(t, "getprop", "ro.serialno") == t
        ):
            candidates.append(t)
    if len(candidates) != 1:
        raise RuntimeError("需要恰好一台通过 USB 连接且已授权的 Pixel 8 Pro。")
    serial = candidates[0]
    if (
        input("绑定 Pixel 8 Pro（尾号 " + serial[-4:] + "）？输入 yes 确认 > ").strip()
        != "yes"
    ):
        raise RuntimeError("取消绑定。")
    DEVICE_FILE.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    import tempfile

    with tempfile.NamedTemporaryFile(
        mode="w", dir=DEVICE_FILE.parent, delete=False
    ) as f:
        f.write(serial + "\n")
    os.replace(f.name, DEVICE_FILE)
    print("已绑定。设备序列号只保存在本机。")


def verified(target):
    return valid_serial(SERIAL) and shell(target, "getprop", "ro.serialno") == SERIAL


def parse_devices(data):
    for line in data.splitlines():
        f = line.split()
        if len(f) < 2 or f[1] != "device":
            continue
        name = f[0]
        if name == SERIAL:
            yield "usb", name
        elif ("model:Pixel_8_Pro" in f or name.startswith("adb-" + SERIAL + "-")) and (
            "_adb-tls-connect._tcp" in name or re.search(r":\d+$", name)
        ):
            if not name.endswith(":5555"):
                yield "wifi", name


def endpoints(data):
    for line in data.splitlines():
        parts = line.split()
        if len(parts) < 3 or not parts[0].startswith("adb-" + SERIAL + "-"):
            continue
        if parts[1].rstrip(".") not in (
            "_adb-tls-connect._tcp",
            "_adb-tls-connect._tcp.local",
        ):
            continue
        if re.fullmatch(r"(?:[0-9.]+|\[[0-9a-fA-F:%._-]+\]):[0-9]{1,5}", parts[2]):
            if not parts[2].endswith(":5555"):
                yield parts[2]


def connect(mode):
    run("adb", "start-server")
    for i in range(5):
        devices = list(parse_devices(run("adb", "devices", "-l")))
        for kind in ("usb", "wifi"):
            if mode not in ("auto", kind):
                continue
            for k, t in devices:
                if k == kind and verified(t):
                    return t
        if mode == "usb":
            break
        for addr in dict.fromkeys(endpoints(run("adb", "mdns", "services"))):
            run("adb", "connect", addr, timeout=5)
            if verified(addr):
                return addr
        if i < 4:
            print("等待目标设备…", i + 1, "/ 5")
            time.sleep(1.5)
    raise RuntimeError(
        "未连接。检查 USB 授权，或确认同一可信 Wi-Fi、无线调试、配对和 mDNS。"
    )


def menu(prompt):
    import warnings, termios

    if sys.stdin.isatty():
        termios.tcflush(sys.stdin.fileno(), termios.TCIFLUSH)
    if not sys.stdin.isatty():
        raise RuntimeError("请使用交互式终端。")
    with warnings.catch_warnings():
        warnings.simplefilter("error", getpass.GetPassWarning)
        return getpass.getpass(prompt)


# Window policy fields may be cached separately. Cross-check with the current
# owner's TrustManager state. Never infer a lock solely from a dark screen.
PROBE = """getprop ro.serialno
am get-current-user
dumpsys window policy | grep -A 19 KeyguardServiceDelegate
dumpsys trust | grep 'deviceLocked='
echo __DISPLAY__
dumpsys window displays | grep -E 'Display: mDisplayId=|mCurrentFocus=|mTopFocusedDisplayId=' || true
"""


def focus_report(raw):
    # Only the primary display can be mirrored by this launcher.
    display = None
    candidates = []
    other = False
    for line in raw.splitlines():
        m = re.search(r"Display:\s*mDisplayId=(\d+)", line)
        if m:
            display = int(m[1])
        top = re.search(r"mTopFocusedDisplayId=(\d+)", line)
        if top and top[1] != "0":
            return False, "前台在其他显示器"
        m = re.search(r"\bmCurrentFocus=(.*)$", line)
        if m:
            if display not in (None, 0):
                other = True
            else:
                candidates.append((display, m[1].strip()))
    if not candidates:
        return False, "没有主屏焦点记录"
    if len(candidates) != 1 or (other and candidates[0][0] is None):
        return False, "多条焦点记录"
    name = candidates[0][1].split(" mFocusedApp=")[0].strip()
    if not name or name == "null":
        return False, "主屏无焦点，先唤醒"
    m = re.fullmatch(
        r"Window\{\S+\s+u0\s+(NotificationShade|Keyguard|Bouncer|StatusBar|KeyguardBouncer|KeyguardBouncerWindow|KeyguardBottomArea)\}",
        name,
    )
    if m:
        return True, m[1]
    hint = re.fullmatch(
        r"Window\{\S+\s+u0\s+([a-zA-Z]*(?:Bouncer|Keyguard|NotificationShade|StatusBar)[a-zA-Z]*)\}",
        name,
    )
    if hint:
        return False, "未匹配的系统窗口 " + hint[1]
    return False, "其他窗口（已隐藏名称）"


def inspect_state(target):
    raw = shell(target, PROBE)
    rows = raw.splitlines()
    if not valid_serial(SERIAL) or not rows or rows[0].strip() != SERIAL:
        return "未知", "未取得目标设备状态", False
    if len(rows) < 2 or rows[1].strip() != "0":
        return "未知", "未确认是机主用户", False
    section = raw.partition("KeyguardServiceDelegate")[2]
    vals = dict(
        re.findall(
            r"(?m)^[ \t]*(showing|inputRestricted|secure|occluded)=(true|false)[ \t]*\r?$",
            section,
        )
    )
    results = re.findall(
        r"(?mi)^\s*User .*?\(id=0[,)].*?\(current\).*?\bdeviceLocked=(true|false|1|0)\b",
        raw,
    )
    trusted = results[0].lower() if len(results) == 1 else "?"
    locked = trusted in ("1", "true")
    free = trusted in ("0", "false")
    displays = raw.partition("__DISPLAY__")[2]
    source = "displays"
    if "mCurrentFocus=" not in displays:
        source = "window"
        displays = shell(
            target,
            "dumpsys window | grep -E 'Display: mDisplayId=|mCurrentFocus=|mTopFocusedDisplayId='",
        )
    lockfocus, reason = focus_report(displays)
    detail = " · ".join(
        k + "=" + vals.get(k, "?")
        for k in ("showing", "inputRestricted", "secure", "occluded")
    )
    detail += (
        " · deviceLocked=" + trusted + " · 锁屏窗口=" + reason + " · 来源=" + source
    )
    if vals.get("showing") == "false":
        if locked:
            return "切换中", detail, False
        if free or vals.get("inputRestricted") == "false":
            return "已解锁", detail, False
    if free and vals.get("showing") == "true":
        return "切换中", detail, False
    if locked or vals.get("showing") == "true":
        if vals.get("secure") == "false" and not locked:
            return "锁屏待确认", detail, False
        if vals.get("occluded") == "true":
            return "锁屏被其他窗口遮挡", detail, False
        evidence = locked or (
            vals.get("secure") == "true" and vals.get("inputRestricted") == "true"
        )
        ok = (
            evidence
            and vals.get("showing") == "true"
            and vals.get("occluded") == "false"
            and lockfocus
            and not free
        )
        return ("安全锁屏" if ok else "锁屏待确认"), detail, ok
    return "未知", detail, False


def lock_state(target):
    return inspect_state(target)[0]


def require_lock(target, wait=False):
    for i in range(4 if wait else 1):
        if i:
            time.sleep(0.35)
        state, detail, ok = inspect_state(target)
        if ok:
            return
        if state == "已解锁":
            raise RuntimeError("手机已解锁，无需输入。")
    raise RuntimeError(
        state + "。停止发送。请勿在菜单输入密码。可切到 scrcpy 手动解锁。\n" + detail
    )


def request_pin():
    choice = menu("1 临时输入（不回显）  2 从 Mac 钥匙串读取  其他取消 > ").strip()
    if choice == "1":
        if not sys.stdin.isatty():
            raise RuntimeError("需要交互式终端。")
        pin = menu("Pixel 数字 PIN > ")
    elif choice == "2":
        pin = run(
            "/usr/bin/security",
            "find-generic-password",
            "-s",
            SERVICE,
            "-a",
            SERIAL,
            "-w",
            timeout=60,
        )
        if not pin:
            raise RuntimeError(
                "请在钥匙串访问中新建通用密码，名称 "
                + SERVICE
                + "，账户 "
                + SERIAL
                + "，保留访问确认。"
            )
    else:
        return None
    if not re.fullmatch(r"[0-9]{4,16}", pin):
        raise RuntimeError("仅接受 4 至 16 位数字 PIN。")
    return pin


class MacKeys:
    # Address the exact scrcpy PID. Never type into a global focus or clipboard.
    def __init__(self, proc):
        if sys.platform != "darwin":
            raise RuntimeError("按键注入仅支持 macOS。")
        self.proc = proc
        self.cg = g = C.CDLL(
            "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics"
        )
        self.cf = C.CDLL(
            "/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation"
        )
        self.cf.CFRelease.argtypes = [C.c_void_p]
        self.cf.CFRelease.restype = None
        g.CGPreflightPostEventAccess.restype = C.c_bool
        if not g.CGPreflightPostEventAccess():
            g.CGRequestPostEventAccess()
            raise RuntimeError(
                "请在 macOS 系统设置的「隱私權與安全性」中核对当前启动程序的控制权限。"
            )
        g.CGEventCreateKeyboardEvent.argtypes = [C.c_void_p, C.c_uint16, C.c_bool]
        g.CGEventCreateKeyboardEvent.restype = C.c_void_p
        g.CGEventPostToPid.argtypes = [C.c_int, C.c_void_p]
        g.CGEventPostToPid.restype = None
        g.CGEventSetFlags.argtypes = [C.c_void_p, C.c_uint64]
        g.CGEventSetFlags.restype = None

    def send(self, code):
        if self.proc.poll() is not None:
            raise RuntimeError("投屏已断开，停止。")
        for down in (True, False):
            event = self.cg.CGEventCreateKeyboardEvent(None, code, down)
            if not event:
                raise RuntimeError("无法创建键盘事件。")
            self.cg.CGEventSetFlags(event, 0)
            self.cg.CGEventPostToPid(self.proc.pid, event)
            self.cf.CFRelease(event)
            time.sleep(0.055)


def inject(target, proc):
    require_lock(target, wait=True)
    keys = MacKeys(proc)
    print("仅用于本人设备的主用户数字锁屏。请先在投屏中打开空白 PIN 输入框。")
    print(
        "锁屏保护可能让投屏变黑。脚本无法确认输入框是否为空，勿在 SIM PIN 或紧急拨号界面使用。"
    )
    pin = request_pin()
    if not pin:
        return
    confirm = (
        menu("确认已在正确输入框？输入 y 仅发送数字，ye 另按回车，其他取消 > ")
        .strip()
        .lower()
    )
    if confirm not in ("y", "ye"):
        return
    activate(proc)

    def focused():
        return run(
            "/usr/bin/osascript",
            "-l",
            "JavaScript",
            "-e",
            'ObjC.import("AppKit"); String($.NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier)',
        ) == str(proc.pid)

    until = time.monotonic() + 15
    while not focused():
        if proc.poll() is not None or time.monotonic() > until:
            raise RuntimeError("未检测到投屏前台，取消。")
        time.sleep(0.2)
    time.sleep(0.3)
    codes = (29, 18, 19, 20, 21, 23, 22, 26, 28, 25)
    for digit in pin:
        require_lock(target)
        if not focused():
            raise RuntimeError("投屏不在前台。已停止，请手动检查是否有残留数字。")
        keys.send(codes[int(digit)])
    del pin
    time.sleep(0.45)
    if confirm == "ye" and lock_state(target) == "安全锁屏":
        require_lock(target)
        if focused():
            keys.send(36)
    time.sleep(0.8)
    print(
        "Mac 已请求发送按键，无法确认手机是否接收。当前状态",
        lock_state(target),
        "。未自动重试。",
    )


def stop(proc):
    if proc and proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(timeout=3)
        except sp.TimeoutExpired:
            proc.kill()
            proc.wait()


def activity_time(t):
    data = shell(t, "dumpsys power | grep -m 1 'mLastUserActivityTime='")
    m = re.search(r"mLastUserActivityTime=(\d+)", data)
    return int(m[1]) if m else None


def is_front(proc):
    if proc.poll() is not None:
        return False
    value = run(
        "/usr/bin/osascript",
        "-l",
        "JavaScript",
        "-e",
        'ObjC.import("AppKit"); String($.NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier)',
    )
    return value == str(proc.pid)


def check_session():
    """Interactive local smoke test. No credentials, clipboard, recordings or PIN attempts."""
    if sys.platform != "darwin":
        raise RuntimeError("请在 Mac 的终端运行。")
    if not all(shutil.which(c) for c in ("adb", "scrcpy")):
        raise RuntimeError("当前终端找不到 adb 或 scrcpy。")
    t = connect("auto")
    print("A · 已核对 Pixel 8 Pro", "USB" if t == SERIAL else "无线")
    print("本次保持实体屏幕开启。不要在终端输入密码。")
    proc = sp.Popen(
        [
            "scrcpy",
            "-s",
            t,
            "-K",
            "--stay-awake",
            "--no-audio",
            "--window-title=Pixel 8 Pro · 本机检测",
        ],
        stdin=sp.DEVNULL,
        stdout=sp.DEVNULL,
        stderr=sp.DEVNULL,
    )
    try:
        time.sleep(2)
        if proc.poll() is not None:
            raise RuntimeError("B · scrcpy 已退出。请先关掉其他投屏窗口，然后重试。")
        if not verified(t):
            raise RuntimeError("设备连接中断。")
        shell(t, "input", "keyevent", "224")
        time.sleep(0.7)
        state, detail, ok = inspect_state(t)
        print("B ·", state, detail)
        print(
            "C · Android 枚举 scrcpy 键盘",
            (
                "已发现"
                if shell(
                    t,
                    "dumpsys input | grep -iE 'scrcpy.*keyboard|keyboard.*scrcpy' | head -1",
                )
                else "未确认"
            ),
        )
        if state == "已解锁":
            print("手机已解锁，保留投屏。若要检查锁屏，请在锁屏状态下再运行。")
        elif not ok:
            print("D · 无法确认锁屏窗口，未发送按键。")
        else:
            try:
                keys = MacKeys(proc)
                print("D · Mac 权限已通过。请点击 scrcpy 标题栏，等待一次空格测试。")
                until = time.monotonic() + 15
                while not is_front(proc):
                    if time.monotonic() > until or proc.poll() is not None:
                        raise RuntimeError("未确认投屏位于最前面。")
                    time.sleep(0.25)
                before = activity_time(t)
                require_lock(t)
                if not is_front(proc):
                    raise RuntimeError("投屏失去焦点。")
                keys.send(49)  # macOS Space, no digits or Enter
                time.sleep(0.6)
                after = activity_time(t)
                print(
                    "E · 已请求发送空格。手机活动时间",
                    (
                        "有更新（间接信号）"
                        if before is not None and after is not None and after > before
                        else "未确认变化。请对照实体屏幕。"
                    ),
                )
                state, detail, ok = inspect_state(t)
                print("F ·", state, detail)
            except (RuntimeError, OSError, sp.TimeoutExpired) as exc:
                print("D/E ·", exc)
        if state != "已解锁":
            print(
                "保留投屏。请确认手机显示空白的锁屏密码框，再直接在投屏窗口手动解锁。"
            )
            for _ in range(45):
                if proc.poll() is not None:
                    return
                time.sleep(1)
                if lock_state(t) == "已解锁":
                    print("G · 检测到系统已解锁。")
                    break
            else:
                print("G · 未观察到解锁。")
        print("关掉投屏窗口即可结束检测。")
        proc.wait()
    finally:
        stop(proc)


def main():
    if not all(shutil.which(c) for c in ("adb", "scrcpy")):
        print("请先安装 adb 和 scrcpy。")
        return
    proc = None
    target = None
    print(
        "WireDesk · 菜单输入已隐藏，输入选项后按回车。只有明确提示 PIN 时才输入密码。"
    )
    try:
        while True:
            try:
                if proc and proc.poll() is not None:
                    if proc.returncode:
                        print("投屏退出", *logs, sep="\n")
                    proc = None
                print(
                    "\nPixel 8 Pro ·", target or "尚未连接", "· 投屏中" if proc else ""
                )
                print("1 自动连接并投屏（USB 优先）  2 仅 USB  3 仅无线")
                print("4 按键注入菜单  5 只检测状态  6 停止投屏  0 退出")
                opt = menu("> ").strip()
                if opt == "0":
                    return
                if opt == "5" and (not target or not verified(target)):
                    target = connect("auto")
                if opt in ("1", "2", "3") or (
                    opt == "4"
                    and (
                        not proc
                        or proc.poll() is not None
                        or not target
                        or not verified(target)
                    )
                ):
                    t = connect(
                        {"1": "auto", "2": "usb", "3": "wifi", "4": "auto"}[opt]
                    )
                    off = (
                        opt == "4"
                        or menu("关闭手机实体屏幕？[Y/n] ").strip().lower() != "n"
                    )
                    stop(proc)
                    target = t
                    args = [
                        "scrcpy",
                        "-s",
                        t,
                        "-K",
                        "--stay-awake",
                        "--window-title=Pixel 8 Pro · " + t,
                    ]
                    if off:
                        args.append("--turn-screen-off")
                    proc = sp.Popen(
                        args, stdin=sp.DEVNULL, stdout=sp.DEVNULL, stderr=sp.PIPE
                    )
                    import threading, collections

                    logs = collections.deque(maxlen=6)

                    def drain(stream, tail):
                        for row in stream:
                            tail.append(row.decode(errors="replace").strip())

                    threading.Thread(
                        target=drain, args=(proc.stderr, logs), daemon=True
                    ).start()
                    time.sleep(0.7)
                    if proc.poll() is not None:
                        print("投屏启动失败", *logs, sep="\n")
                        proc = None
                        continue
                    print("已选择", t, "。需要注入时切回终端选 4。")
                if opt == "6":
                    stop(proc)
                    proc = None
                elif opt in ("4", "5"):
                    if not target or not verified(target):
                        print("请先选择 1、2 或 3 连接。")
                        continue
                    state, detail, _ = inspect_state(target)
                    print("设备已核对 ·", state)
                    if opt == "5":
                        print(detail)
                        continue
                    key = menu(
                        "1 唤醒  2 休眠  3 空格  4 回车  5 单次 PIN  其他返回 > "
                    ).strip()
                    if key in ("1", "2", "3", "4") and verified(target):
                        shell(
                            target,
                            "input",
                            "keyevent",
                            {"1": "224", "2": "223", "3": "62", "4": "66"}[key],
                        )
                    elif key == "5" and proc and proc.poll() is None:
                        inject(target, proc)
                    elif key == "5":
                        print("请先启动投屏。")
                elif opt not in ("1", "2", "3", ""):
                    print("无效菜单选项，已忽略。")
            except (
                RuntimeError,
                OSError,
                sp.TimeoutExpired,
                getpass.GetPassWarning,
            ) as e:
                print("操作停止。", e)
    except (KeyboardInterrupt, EOFError):
        print()
    finally:
        stop(proc)


def interactive():
    import termios

    if not sys.stdin.isatty():
        sys.exit("请在交互式终端运行。")
    fd = sys.stdin.fileno()
    saved = termios.tcgetattr(fd)
    quiet = termios.tcgetattr(fd)
    quiet[3] &= ~(termios.ECHO | termios.ECHONL)
    try:
        termios.tcsetattr(fd, termios.TCSAFLUSH, quiet)
        if "--check" in sys.argv:
            try:
                check_session()
            except (RuntimeError, OSError, sp.TimeoutExpired) as exc:
                print("检查停止。", exc)
            except KeyboardInterrupt:
                pass
        else:
            main()
    finally:
        termios.tcsetattr(fd, termios.TCSAFLUSH, saved)


def keychain_pin(update=False):
    # The macOS utility prompts on its own tty. Never place the secret in argv.
    base = ["-s", SERVICE, "-a", SERIAL]
    tool = "/usr/bin/security"
    status = sp.run(
        [tool, "find-generic-password", *base], stdout=sp.DEVNULL, stderr=sp.DEVNULL
    ).returncode
    if status not in (0, 44):
        raise RuntimeError("无法检查登录钥匙串。请确认 Mac 已解锁。")
    if not update and status == 44:
        raise RuntimeError(
            "请先关闭投屏，在终端执行 python3 Sources/WireDesk/wiredesk.py --setup。"
        )
    if update:
        if not sys.stdin.isatty():
            raise RuntimeError(
                "请在终端执行 python3 Sources/WireDesk/wiredesk.py --setup 初始化钥匙串。"
            )
        print(
            "在 Mac 登录钥匙串中保存本机 Pixel 的 4–16 位数字 PIN。请按系统提示输入。",
            flush=True,
        )
        if sp.run(
            [tool, "add-generic-password", *base, "-U", "-T", "", "-w"]
        ).returncode:
            raise RuntimeError("未保存钥匙串项目。")
    pin = run(tool, "find-generic-password", *base, "-w", timeout=90)
    if not re.fullmatch(r"[0-9]{4,16}", pin):
        raise RuntimeError("钥匙串访问被拒绝或内容非数字 PIN。用 --setup 重新配置。")
    return pin


def activate(proc):
    if proc.poll() is not None:
        raise RuntimeError("投屏进程已退出。")
    if is_front(proc):
        return
    script = (
        'ObjC.import("AppKit"); var app = $.NSRunningApplication.runningApplicationWithProcessIdentifier('
        + str(int(proc.pid))
        + "); app.activateWithOptions(3);"
    )
    run("/usr/bin/osascript", "-l", "JavaScript", "-e", script)
    for _ in range(12):
        if is_front(proc):
            return
        time.sleep(0.15)
    raise RuntimeError("macOS 未将投屏窗口切到前台，已停止。可直接点投屏窗口手动解锁。")


def settled(t):
    for _ in range(6):
        s, detail, ok = inspect_state(t)
        if ok or s == "已解锁":
            break
        time.sleep(0.25)
    return s, detail, ok


def auto_unlock(t, proc):
    s, detail, ok = settled(t)
    if s == "已解锁":
        print("已解锁，跳过所有按键。")
        return
    if not ok:
        raise RuntimeError("锁屏状态不确定。" + detail)
    keys = MacKeys(proc)
    pin = keychain_pin()
    # Recheck after any Keychain approval dialog. No global keyboard fallback.
    activate(proc)

    def guarded(code):
        require_lock(t)
        if not is_front(proc):
            raise RuntimeError("窗口失焦，已中止。请手动检查残留数字。")
        keys.send(code)

    print("已确认锁屏，正在打开输入框。请勿切换窗口。", flush=True)
    guarded(36)
    time.sleep(0.75)
    # NotificationShade is also visible before the PIN pad. Never retry.
    s, detail, ok = settled(t)
    if s == "已解锁":
        return
    if not ok:
        raise RuntimeError("焦点已变化，停止。" + detail)
    codes = (29, 18, 19, 20, 21, 23, 22, 26, 28, 25)
    for digit in pin:
        guarded(codes[int(digit)])
    del pin
    time.sleep(0.45)
    s, detail, ok = settled(t)
    if ok:
        guarded(36)
    for _ in range(8):
        time.sleep(0.3)
        if lock_state(t) == "已解锁":
            print("已确认解锁。", flush=True)
            return
    raise RuntimeError("系统仍未确认解锁。不会重试，请在投屏里手动检查。")


def launch(args):
    if not all(shutil.which(c) for c in ("adb", "scrcpy")):
        raise RuntimeError("找不到 adb 或 scrcpy。")
    t = connect(args.mode)
    print("Pixel 8 Pro · " + ("USB" if t == SERIAL else "Wi-Fi"), flush=True)
    if not verified(t):
        raise RuntimeError("目标已变更。")
    shell(t, "input", "keyevent", "224")
    cmd = ["scrcpy", "-s", t, "-K", "--stay-awake", "--window-title=Pixel 8 Pro"]
    if not args.screen_on:
        cmd.append("--turn-screen-off")
    proc = sp.Popen(cmd, stdin=sp.DEVNULL, stdout=sp.DEVNULL, stderr=sp.PIPE)
    import threading, collections

    tail = collections.deque(maxlen=5)

    def drain():
        for line in proc.stderr:
            tail.append(line.decode(errors="replace").strip())

    threading.Thread(target=drain, daemon=True).start()
    try:
        if not args.mirror:
            try:
                # Wait for scrcpy to create the display surface.
                for _ in range(60):
                    if proc.poll() is not None:
                        raise RuntimeError("scrcpy 启动失败。")
                    if any(
                        "Texture" in row or "Device display turned off" in row
                        for row in list(tail)
                    ):
                        break
                    time.sleep(0.12)
                time.sleep(0.35)
                auto_unlock(t, proc)
            except (RuntimeError, OSError, sp.TimeoutExpired) as error:
                print("保留投屏，停止自动输入。", error, flush=True)
        if proc.wait():
            print("投屏已结束。", *list(tail)[-2:], sep="\n")
    finally:
        stop(proc)


def entry():
    global SERIAL
    import argparse, fcntl, signal

    a = argparse.ArgumentParser(
        description="Pixel 8 Pro · 自动连接并尝试一次解锁。请从空白锁屏开始。"
    )
    m = a.add_mutually_exclusive_group()
    for flag, helptext in [
        ("bind", "通过 USB 绑定一台 Pixel 8 Pro"),
        ("menu", "旧版交互菜单"),
        ("check", "不含密码的空格检测"),
        ("mirror", "仅投屏"),
        ("setup", "保存或更新钥匙串 PIN"),
    ]:
        m.add_argument("--" + flag, action="store_true", help=helptext)
    a.add_argument("--mode", choices=["auto", "usb", "wifi"], default="auto")
    a.add_argument("--screen-on", action="store_true", help="保持实体屏开启")
    args = a.parse_args()
    if sys.platform != "darwin":
        sys.exit("请在 macOS 上运行。")
    if args.bind:
        return bind_pixel()
    SERIAL = bound_serial()
    if args.menu or args.check:
        return interactive()
    if args.setup:
        keychain_pin(True)
        print("钥匙串已配置。")
        return
    lockdir = os.path.expanduser("~/Library/Caches/Pixel8Pro")
    os.makedirs(lockdir, mode=0o700, exist_ok=True)
    with open(os.path.join(lockdir, "session.lock"), "a") as f:
        try:
            fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError("已有 Pixel 会话，请先关闭旧投屏。")

        def interrupt(*_):
            raise KeyboardInterrupt

        signal.signal(signal.SIGTERM, interrupt)
        launch(args)


if __name__ == "__main__":
    try:
        entry()
    except KeyboardInterrupt:
        pass
    except (RuntimeError, OSError, sp.TimeoutExpired) as error:
        sys.exit(str(error))
