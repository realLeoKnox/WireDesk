import sys
import unittest as u
from pathlib import Path
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Sources" / "WireDesk"))
import wiredesk as p

p.SERIAL = "TEST_PIXEL_001"
from unittest.mock import patch, Mock

D = p.SERIAL + """
0
 KeyguardServiceDelegate
  showing=true
  occluded=false
  inputRestricted=false
  secure=false
 User "owner" (id=0, flags=0x2) (current): trustState=UNTRUSTED, deviceLocked=1, abc
__DISPLAY__
 Display: mDisplayId=0
 mCurrentFocus=Window{x u0 NotificationShade}
"""


class Tests(u.TestCase):
    def result(self, d):
        with patch.object(p, "shell", return_value=d):
            return p.inspect_state("test")

    def test_owner(self):
        self.assertTrue(self.result(D)[2])

    def test_conflict(self):
        self.assertFalse(self.result(D.replace("deviceLocked=1", "deviceLocked=0"))[2])

    def test_free(self):
        self.assertEqual(
            self.result(
                D.replace("deviceLocked=1", "deviceLocked=0").replace(
                    "showing=true", "showing=false"
                )
            )[0],
            "已解锁",
        )

    def test_wrong(self):
        for a, b in [
            ("occluded=false", "occluded=true"),
            ("NotificationShade", "com.android.chrome"),
            (p.SERIAL, "Redmi"),
            ("id=0", "id=10"),
            ("deviceLocked", "other"),
            ("showing=true", "showing=false"),
            ("\n0\n", "\n10\n"),
        ]:
            self.assertFalse(self.result(D.replace(a, b))[2])

    def test_switch(self):
        with patch.object(p, "shell", side_effect=["", D]), patch.object(
            p.time, "sleep"
        ):
            p.require_lock("test", True)

    def test_no_pin(self):
        with patch.object(p, "shell", return_value=""), patch.object(
            p.time, "sleep"
        ), patch.object(p, "request_pin") as m:
            self.assertRaises(RuntimeError, p.inject, "test", None)
            m.assert_not_called()

    def test_focus_lost(self):
        with patch.object(p, "shell", return_value=D), patch.object(
            p.time, "sleep"
        ), patch.object(p, "request_pin", return_value="0123"), patch.object(
            p, "menu", return_value="y"
        ), patch.object(
            p, "MacKeys"
        ) as k, patch.object(
            p, "run", side_effect=["42", "14"]
        ):
            self.assertRaises(RuntimeError, p.inject, "test", Mock(pid=42))
            k.return_value.send.assert_not_called()

    def test_mdns(self):
        self.assertEqual(
            list(
                p.endpoints(
                    f"adb-{p.SERIAL}-EXAMPLE _adb-tls-connect._tcp 192.0.2.10:40001"
                )
            ),
            ["192.0.2.10:40001"],
        )

    def test_priority(self):
        with patch.object(
            p,
            "run",
            return_value=f"Android.local:40001 device model:Pixel_8_Pro\n{p.SERIAL} device usb:2",
        ), patch.object(p, "verified", return_value=True):
            self.assertEqual(p.connect("auto"), p.SERIAL)

    def test_real(self):
        self.assertTrue(
            self.result(
                D.replace("secure=false", "")
                .replace("inputRestricted=false", "inputRestricted=true")
                .replace("NotificationShade}", "NotificationShade} mFocusedApp=other")
                .split(" mFocusedApp")[0]
            )[2]
        )

    def test_displays(self):
        self.assertTrue(
            self.result(D + "Display: mDisplayId=1\n mCurrentFocus=null")[2]
        )
        self.assertFalse(self.result(D.replace("mDisplayId=0", "mDisplayId=1"))[2])
        self.assertFalse(self.result(D + "mTopFocusedDisplayId=1")[2])

    def test_other(self):
        for w in [
            "null",
            "Window{d u0 com.fake/NotificationShade}",
            "Window{a u10 NotificationShade}",
        ]:
            self.assertFalse(
                self.result(D.replace("Window{x u0 NotificationShade}", w))[2]
            )

    def test_fallback(self):
        with patch.object(
            p,
            "shell",
            side_effect=[
                D.split("__DISPLAY__")[0] + "__DISPLAY__",
                "mCurrentFocus=Window{a u0 NotificationShade}",
            ],
        ):
            self.assertTrue(p.inspect_state("test")[2])

    def check_diag(self, ok, locked=True):
        with patch.object(p.sys, "platform", "darwin"), patch.object(
            p, "connect", return_value=p.SERIAL
        ), patch.object(p.shutil, "which", return_value=True), patch.object(
            p.sp, "Popen"
        ) as pop, patch.object(
            p, "verified", return_value=True
        ), patch.object(
            p, "shell", return_value=""
        ), patch.object(
            p,
            "inspect_state",
            return_value=("安全锁屏" if locked else "已解锁", "info", ok),
        ), patch.object(
            p, "is_front", return_value=True
        ), patch.object(
            p, "MacKeys"
        ) as k, patch.object(
            p.time, "sleep"
        ), patch.object(
            p, "request_pin"
        ) as pin:
            pop.return_value.poll.return_value = None
            p.check_session()
            pin.assert_not_called()
            self.assertEqual(
                [x.args for x in k.return_value.send.call_args_list],
                [(49,)] if locked and ok else [],
            )

    def test_space(self):
        self.check_diag(True)

    def test_uncertain(self):
        self.check_diag(False)

    def test_open(self):
        self.check_diag(False, False)

    def test_auto(self):
        with patch.object(
            p, "settled", return_value=("安全锁屏", "", True)
        ), patch.object(p, "MacKeys") as k, patch.object(
            p, "keychain_pin", return_value="0123"
        ), patch.object(
            p, "activate"
        ) as a, patch.object(
            p, "require_lock"
        ), patch.object(
            p, "is_front", return_value=True
        ), patch.object(
            p.time, "sleep"
        ), patch.object(
            p, "lock_state", return_value="已解锁"
        ):
            p.auto_unlock("test", Mock())
            a.assert_called_once()
            self.assertEqual(
                [i.args[0] for i in k.return_value.send.call_args_list],
                [36, 29, 18, 19, 20, 36],
            )

    def test_none(self):
        with patch.object(
            p, "settled", return_value=("已解锁", "", False)
        ), patch.object(p, "keychain_pin") as pin:
            p.auto_unlock("test", Mock())
            pin.assert_not_called()

    def test_abort(self):
        with patch.object(
            p, "settled", return_value=("安全锁屏", "", True)
        ), patch.object(p, "MacKeys") as k, patch.object(
            p, "keychain_pin", return_value="0123"
        ), patch.object(
            p, "activate"
        ), patch.object(
            p, "require_lock"
        ), patch.object(
            p, "is_front", side_effect=[True, False]
        ), patch.object(
            p.time, "sleep"
        ):
            self.assertRaises(RuntimeError, p.auto_unlock, "test", Mock())
            k.return_value.send.assert_called_once_with(36)

    def test_auto_confirm(self):
        with patch.object(
            p,
            "settled",
            side_effect=[("安全锁屏", "", True)] * 2 + [("已解锁", "", False)],
        ), patch.object(p, "MacKeys") as k, patch.object(
            p, "keychain_pin", return_value="0123"
        ), patch.object(
            p, "activate"
        ), patch.object(
            p, "require_lock"
        ), patch.object(
            p, "is_front", return_value=True
        ), patch.object(
            p.time, "sleep"
        ), patch.object(
            p, "lock_state", return_value="已解锁"
        ):
            p.auto_unlock("test", Mock())
            self.assertEqual(k.return_value.send.call_count, 5)

    def test_no_empty_identity(self):
        with patch.object(p, "SERIAL", ""), patch.object(p, "shell", return_value=""):
            self.assertFalse(p.verified("test"))

    def test_local_binding(self):
        with tempfile.TemporaryDirectory() as td, patch.object(
            p, "DEVICE_FILE", Path(td) / "device.local"
        ), patch.object(p.sys.stdin, "isatty", return_value=True), patch.object(
            p, "run", return_value="TEST_PIXEL_001 device usb:1"
        ), patch.object(
            p, "shell", side_effect=["Pixel 8 Pro", "TEST_PIXEL_001"]
        ), patch(
            "builtins.input", return_value="yes"
        ):
            self.assertRaises(RuntimeError, p.bound_serial)
            p.bind_pixel()
            self.assertEqual(p.bound_serial(), "TEST_PIXEL_001")
            self.assertEqual(p.DEVICE_FILE.stat().st_mode & 0o777, 0o600)

    def test_no_network_binding(self):
        with patch.object(p.sys.stdin, "isatty", return_value=True), patch.object(
            p, "run", return_value="192.0.2.10:40001 device model:Pixel_8_Pro"
        ):
            self.assertRaises(RuntimeError, p.bind_pixel)

    def test_other_tls_service_ignored(self):
        self.assertEqual(
            list(p.endpoints("adb-OTHER-ABC _adb-tls-connect._tcp 192.0.2.20:40005")),
            [],
        )


if __name__ == "__main__":
    u.main()
