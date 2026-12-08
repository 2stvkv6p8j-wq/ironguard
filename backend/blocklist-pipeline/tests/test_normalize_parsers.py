import re
import unittest

from ironguard_pipeline import compile as C
from ironguard_pipeline.normalize import RejectReason, normalize_host, parent_domains
from ironguard_pipeline.parsers import parse
from ironguard_pipeline.psl import PublicSuffixList


class NormalizeTests(unittest.TestCase):
    def ok(self, raw, expected):
        r = normalize_host(raw)
        self.assertTrue(r.ok, f"{raw!r} rejected: {r.reason}")
        self.assertEqual(r.host, expected)

    def bad(self, raw, reason=None):
        r = normalize_host(raw)
        self.assertFalse(r.ok, f"{raw!r} unexpectedly accepted as {r.host}")
        if reason:
            self.assertEqual(r.reason, reason)

    def test_case_and_trailing_dot(self):
        self.ok("ExAmPle-Casino.COM.", "example-casino.com")

    def test_url_wrapper_port_path_stripped(self):
        self.ok("https://Bet.Example.com:8443/path?q=1#x", "bet.example.com")

    def test_idna_unicode_to_punycode(self):
        lv = normalize_host("Kazino-Ēzis.LV")
        self.assertTrue(lv.ok and lv.host.startswith("xn--") and lv.host.endswith(".lv"), lv)
        self.assertEqual(normalize_host(lv.host).host, lv.host)  # idempotent
        r = normalize_host("bücher.de")
        self.assertEqual(r.host, "xn--bcher-kva.de")

    def test_invalid_punycode_rejected(self):
        self.bad("xn--zz--.com")

    def test_ip_literals_rejected(self):
        self.bad("192.168.1.10", RejectReason.IP_LITERAL)
        self.bad("8.8.8.8", RejectReason.IP_LITERAL)
        self.bad("[2001:db8::1]", RejectReason.IP_LITERAL)
        self.bad("2001:db8::1", RejectReason.IP_LITERAL)

    def test_wildcards_and_userinfo_rejected(self):
        self.bad("*.casino.com", RejectReason.WILDCARD)
        self.bad("user@casino.com")

    def test_labels(self):
        self.bad("-bad.com", RejectReason.BAD_LABEL)
        self.bad("bad-.com", RejectReason.BAD_LABEL)
        self.bad("a..b.com", RejectReason.BAD_LABEL)
        self.bad("under_score.com", RejectReason.BAD_LABEL)
        self.bad("a" * 64 + ".com", RejectReason.TOO_LONG)
        self.bad(".".join(["a" * 60] * 5) + ".com", RejectReason.TOO_LONG)
        self.bad("localhost", RejectReason.SINGLE_LABEL)
        self.bad("casino", RejectReason.SINGLE_LABEL)
        self.bad("host.123")

    def test_reserved_namespaces(self):
        for h in ("printer.local", "router.lan", "x.home.arpa", "foo.test", "a.onion", "x.internal"):
            self.bad(h, RejectReason.RESERVED)
        self.assertTrue(normalize_host("deny.probe.test", allow_reserved=True).ok)

    def test_parent_domains(self):
        self.assertEqual(parent_domains("a.b.c.com"), ["b.c.com", "c.com", "com"])


class PSLTests(unittest.TestCase):
    def setUp(self):
        self.psl = PublicSuffixList.builtin()

    def test_basic(self):
        self.assertTrue(self.psl.is_public_suffix("co.uk"))
        self.assertTrue(self.psl.is_public_suffix("com.lv"))
        self.assertTrue(self.psl.is_public_suffix("github.io"))
        self.assertFalse(self.psl.is_public_suffix("casino.co.uk"))
        self.assertEqual(self.psl.registrable_domain("a.b.casino.co.uk"), "casino.co.uk")

    def test_wildcard_and_exception(self):
        self.assertTrue(self.psl.is_public_suffix("anything.ck"))
        self.assertFalse(self.psl.is_public_suffix("www.ck"))
        self.assertEqual(self.psl.registrable_domain("www.ck"), "www.ck")

    def test_unknown_tld_defaults_to_last_label(self):
        self.assertEqual(self.psl.public_suffix("x.y.unknowntld"), "unknowntld")


class ParserTests(unittest.TestCase):
    def test_domains(self):
        r = parse("domains", "# c\nCasino.example.com\n\nbad host\n192.168.0.1\nbet365-mirror.net # inline\n")
        self.assertEqual(r.hosts, {"casino.example.com", "bet365-mirror.net"})
        self.assertEqual(r.rejects["malformed"], 1)
        self.assertEqual(r.rejects[RejectReason.IP_LITERAL], 1)

    def test_wildcard(self):
        r = parse("wildcard", "*.slots.com\nodds.net\n*bad*.com\n")
        self.assertEqual(r.hosts, {"slots.com", "odds.net"})

    def test_hosts_rejects_non_sink_redirects(self):
        r = parse("hosts", "0.0.0.0 a-casino.com b-casino.com\n127.0.0.1 localhost\n203.0.113.9 evil-redirect.com\n")
        self.assertEqual(r.hosts, {"a-casino.com", "b-casino.com"})
        self.assertEqual(r.rejects["malformed"], 1)

    def test_adblock_only_network_rules(self):
        r = parse("adblock", "||poker.com^\n||sub.poker.com^$important\n@@||ok.com^\nexample.com##.ad\n/regex/\n")
        self.assertEqual(r.hosts, {"poker.com", "sub.poker.com"})
        self.assertEqual(r.rejects["exception_rule_ignored"], 1)
        self.assertEqual(r.rejects["unsupported_syntax"], 2)

    def test_dnsmasq(self):
        r = parse("dnsmasq", "address=/roulette.com/0.0.0.0\nserver=/bingo.org/\nnonsense\n")
        self.assertEqual(r.hosts, {"roulette.com", "bingo.org"})

    def test_overlong_lines(self):
        r = parse("domains", "a" * 5000 + ".com\n")
        self.assertEqual(r.hosts, set())

    def test_unknown_format(self):
        with self.assertRaises(ValueError):
            parse("yaml", "")


class MergeTests(unittest.TestCase):
    def setUp(self):
        self.psl = PublicSuffixList.builtin()
        self.ess = C.load_essentials("strict:apple.com\ngov.lv\ncloudfront.net\n")

    def test_precedence(self):
        src = {
            "a": {"casino.com", "co.uk", "github.io", "lv", "gov.lv", "evil.apple.com",
                  "betting.cloudfront.net", "fp.example-news.com"},
            "b": {"casino.com", "slots.net", "sub.fp.example-news.com"},
        }
        accepted, rep = C.merge(src, self.ess, {"fp.example-news.com"}, self.psl)
        self.assertEqual(accepted, {"casino.com", "slots.net", "betting.cloudfront.net"})
        self.assertEqual(rep.rejected["public_suffix"], 3)       # co.uk, github.io, lv
        self.assertEqual(rep.rejected["essential_conflict"], 1)   # gov.lv
        self.assertEqual(rep.rejected["essential_descendant"], 1)  # evil.apple.com
        self.assertEqual(rep.rejected["reviewed_exception"], 2)
        self.assertEqual(rep.per_source["b"]["unique_contribution"], 1)
        # reports are redacted - no directory of gambling sites
        for examples in rep.rejected_examples.values():
            for e in examples:
                self.assertIn("*", e)

    def test_collapse(self):
        self.assertEqual(C.collapse({"a.com", "x.a.com", "y.x.a.com", "b.org"}), ["a.com", "b.org"])

    def test_safari_regex_semantics(self):
        rep = C.CompileReport()
        rules = C.safari_rules(["bet-zone.com"], rep)
        pat = re.compile(rules[0]["trigger"]["url-filter"])
        for url in ("https://bet-zone.com/", "http://m.bet-zone.com:8080/x", "https://a.b.bet-zone.com/"):
            self.assertTrue(pat.search(url), url)
        for url in ("https://notbet-zone.com/", "https://bet-zone.com.evil.org/", "https://example.com/?u=bet-zone.com/"):
            self.assertFalse(pat.search(url), url)

    def test_safari_limit_reported(self):
        rep = C.CompileReport()
        rules = C.safari_rules([f"c{i}.com" for i in range(10)], rep, limit=4)
        self.assertEqual(len(rules), 4)
        self.assertEqual(rep.safari_truncated, 6)

    def test_prioritize_multi_source_first(self):
        src = {"a": {"x.com", "both.com"}, "b": {"both.com", "y.com"}}
        order = C.prioritize(["x.com", "y.com", "both.com"], src, {"a": "low", "b": "high"})
        self.assertEqual(order, ["both.com", "y.com", "x.com"])

    def test_url_filter_keys_strip_www(self):
        self.assertEqual(C.url_filter_keys({"www.casino.com", "www.com", "m.casino.com"}),
                         ["casino.com", "m.casino.com", "www.com"])

    def test_pir_textproto_escapes(self):
        out = C.pir_textproto(['a"b.com'])
        self.assertIn('keyword: "a\\"b.com"', out)

    def test_screen_time_priority_bounded(self):
        acc = {f"op{i}.com" for i in range(100)}
        pr = C.screen_time_priority([f"op{i}.com" for i in range(100)] + ["notlisted.com"], acc)
        self.assertEqual(len(pr), C.SCREEN_TIME_WEB_LIMIT)
        self.assertNotIn("notlisted.com", pr)

    def test_invalid_essential_config_fails_loudly(self):
        with self.assertRaises(ValueError):
            C.load_essentials("strict:not valid\n")


if __name__ == "__main__":
    unittest.main()
