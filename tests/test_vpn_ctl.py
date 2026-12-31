import json
import os
import subprocess
import sys
import unittest

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import vpn_ctl


class TestVpnCtlSafety(unittest.TestCase):
    def test_parse_subnets_valid(self):
        self.assertEqual(
            vpn_ctl.parse_subnets("192.168.0.0/24, 10.0.0.0/8;172.16.1.5/16"),
            ["192.168.0.0/24", "10.0.0.0/8", "172.16.0.0/16"],
        )

    def test_parse_subnets_rejects_shell_and_markup(self):
        for bad in ["192.168.0.0/24; rm -rf /", "$(id)", "<img src=x>", "10.0.0.0/33"]:
            with self.assertRaises(ValueError):
                vpn_ctl.parse_subnets(bad)

    def test_validate_server(self):
        self.assertEqual(vpn_ctl.validate_server("203.0.113.10"), "203.0.113.10")
        self.assertEqual(vpn_ctl.validate_server("vpn1.example.com"), "vpn1.example.com")
        for bad in ["", "vpn host", "host,name", "<script>", "vpn;id"]:
            with self.assertRaises(ValueError):
                vpn_ctl.validate_server(bad)

    def test_validate_user_and_name(self):
        self.assertEqual(vpn_ctl.validate_user("test.user"), "test.user")
        with self.assertRaises(ValueError):
            vpn_ctl.validate_user("user,name")
        with self.assertRaises(ValueError):
            vpn_ctl.validate_profile_name("a=b")

    def test_sanitize_markup(self):
        dirty = '<img src="https://example.invalid/tracker"><b>x</b>'
        clean = vpn_ctl.sanitize_text(dirty)
        self.assertNotIn("<", clean)
        self.assertNotIn(">", clean)

    def test_errors_never_echo_secret(self):
        secret = "SuperSecret123!"
        for args in (
            ["set-password", "00000000-0000-0000-0000-000000000000", secret],
            ["update-profile", "00000000-0000-0000-0000-000000000000", "user1", "192.168.0.0/24", secret],
        ):
            out = subprocess.run(
                [sys.executable, os.path.join(HERE, "vpn_ctl.py"), *args],
                capture_output=True, text=True, timeout=15,
            )
            self.assertNotIn(secret, out.stdout)
            self.assertTrue(json.loads(out.stdout)["ok"] is False)


if __name__ == "__main__":
    unittest.main()
