import plistlib
import unittest

from make_profile import build_profile, dumps


class ProfileTests(unittest.TestCase):
    def test_minimal_transparent_profile(self):
        p = plistlib.loads(dumps(build_profile("https://dns.ex.eu/dns-query/igabc", "dns.ex.eu", "IG")))
        self.assertEqual(p["PayloadType"], "Configuration")
        self.assertFalse(p["PayloadRemovalDisallowed"])
        self.assertEqual(len(p["PayloadContent"]), 1)
        inner = p["PayloadContent"][0]
        self.assertEqual(inner["PayloadType"], "com.apple.dnsSettings.managed")
        self.assertEqual(inner["DNSSettings"], {"DNSProtocol": "HTTPS", "ServerURL": "https://dns.ex.eu/dns-query/igabc"})
        text = dumps(build_profile("https://dns.ex.eu/q", "dns.ex.eu", "IG")).decode()
        for forbidden in ("com.apple.security.root", "com.apple.mdm", "pkcs12", "ProhibitDisablement"):
            self.assertNotIn(forbidden, text)

    def test_rejects_plain_http_and_mismatch(self):
        with self.assertRaises(ValueError):
            build_profile("http://dns.ex.eu/q", "dns.ex.eu", "IG")
        with self.assertRaises(ValueError):
            build_profile("https://dns.ex.eu/q", "other.eu", "IG")


if __name__ == "__main__":
    unittest.main()
