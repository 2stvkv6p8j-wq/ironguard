import json
import random
import shutil
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from ironguard_pipeline import fetch as F
from ironguard_pipeline.bloom import BloomFilter, fnv1a_32, murmur3_32
from ironguard_pipeline.build import BuildError, build
from ironguard_pipeline.release import (DeltaGuardError, DeltaPolicy, activate, check_delta,
                                        current_version, list_versions, prune, rollback,
                                        verify_release, write_release)
from ironguard_pipeline.signing import (generate_keypair, key_id, load_private, load_public_set,
                                        sign_document, verify_document)


class HashVectorTests(unittest.TestCase):
    def test_fnv1a_vectors(self):
        self.assertEqual(fnv1a_32(b""), 0x811C9DC5)
        self.assertEqual(fnv1a_32(b"a"), 0xE40C292C)
        self.assertEqual(fnv1a_32(b"foobar"), 0xBF9CF968)

    def test_murmur3_vectors(self):
        self.assertEqual(murmur3_32(b"", 0), 0)
        self.assertEqual(murmur3_32(b"", 1), 0x514E28B7)
        self.assertEqual(murmur3_32(b"hello", 0), 0x248BFA47)
        self.assertEqual(murmur3_32(b"The quick brown fox jumps over the lazy dog", 0), 0x2E4FF723)


class BloomTests(unittest.TestCase):
    def test_no_false_negatives_and_bounded_fp(self):
        rng = random.Random(7)
        keys = [f"casino{i}.example{rng.randint(0, 999)}.com" for i in range(20000)]
        bf = BloomFilter.build(keys, fp_rate=1e-3)
        self.assertTrue(all(k in bf for k in keys))
        probes = [f"news{i}.org" for i in range(20000)]
        fp = sum(p in bf for p in probes) / len(probes)
        self.assertLess(fp, 3e-3)

    def test_tag_changes_with_content(self):
        a = BloomFilter.build(["a.com"])
        b = BloomFilter.build(["b.com"])
        self.assertNotEqual(a.tag(), b.tag())

    def test_invalid_bitcount(self):
        with self.assertRaises(ValueError):
            BloomFilter(7, 3, 0)

    @unittest.skip("Requires a filter produced by Apple's BloomFilterTool on macOS (docs/DEPLOYMENT.md)")
    def test_apple_cross_check(self):
        pass


class SigningTests(unittest.TestCase):
    def test_roundtrip_tamper_and_unknown_key(self):
        k = Ed25519PrivateKey.generate()
        trusted = {key_id(k.public_key()): k.public_key()}
        doc = sign_document({"version": "1", "files": {"a": 1}}, k)
        self.assertEqual(verify_document(doc, trusted), key_id(k.public_key()))
        tampered = dict(doc, version="2")
        with self.assertRaises(InvalidSignature):
            verify_document(tampered, trusted)
        other = Ed25519PrivateKey.generate()
        with self.assertRaises(InvalidSignature):
            verify_document(sign_document({"v": 1}, other), trusted)

    def test_key_rotation(self):
        old, new = Ed25519PrivateKey.generate(), Ed25519PrivateKey.generate()
        trusted = {key_id(old.public_key()): old.public_key(), key_id(new.public_key()): new.public_key()}
        self.assertEqual(verify_document(sign_document({"x": 1}, new), trusted), key_id(new.public_key()))

    def test_keygen_encrypted_and_no_overwrite(self):
        d = Path(tempfile.mkdtemp())
        try:
            kid = generate_keypair(d / "k.pem", d / "p.json", b"correct horse battery")
            self.assertIn(b"ENCRYPTED", (d / "k.pem").read_bytes())
            key = load_private(d / "k.pem", b"correct horse battery")
            self.assertIn(kid, load_public_set([d / "p.json"]))
            self.assertEqual(key_id(key.public_key()), kid)
            with self.assertRaises(FileExistsError):
                generate_keypair(d / "k.pem", d / "p.json", b"correct horse battery")
            with self.assertRaises(ValueError):
                generate_keypair(d / "k2.pem", d / "p2.json", b"short")
        finally:
            shutil.rmtree(d)


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp())
        self.key = Ed25519PrivateKey.generate()
        self.trusted = {key_id(self.key.public_key()): self.key.public_key()}

    def tearDown(self):
        shutil.rmtree(self.root)

    def _rel(self, v, domains=("a.com",)):
        write_release(self.root, v, {"domains.txt": ("\n".join(domains) + "\n").encode()}, {}, self.key)
        activate(self.root, v, self.trusted)

    def test_activate_verify_and_rollback(self):
        self._rel("2026.01.01.000000")
        self._rel("2026.01.02.000000")
        self.assertEqual(current_version(self.root), "2026.01.02.000000")
        self.assertEqual(rollback(self.root, self.trusted), "2026.01.01.000000")

    def test_truncated_artifact_detected(self):
        self._rel("v1")
        p = self.root / "v1" / "domains.txt"
        p.write_bytes(p.read_bytes()[:-1])
        with self.assertRaises(ValueError):
            verify_release(self.root / "v1", self.trusted)

    def test_replayed_manifest_in_other_dir_rejected(self):
        self._rel("v1")
        shutil.copytree(self.root / "v1", self.root / "v2")
        with self.assertRaises(ValueError):
            activate(self.root, "v2", self.trusted)
        self.assertEqual(current_version(self.root), "v1")

    def test_forged_signature_not_activated(self):
        self._rel("v1")
        evil = Ed25519PrivateKey.generate()
        write_release(self.root, "v2", {"domains.txt": b"x.com\n"}, {}, evil)
        with self.assertRaises(InvalidSignature):
            activate(self.root, "v2", self.trusted)
        self.assertEqual(current_version(self.root), "v1")

    def test_rollback_skips_corrupt(self):
        self._rel("v1"); self._rel("v2"); self._rel("v3")
        (self.root / "v2" / "domains.txt").write_bytes(b"poison.com\n")
        self.assertEqual(rollback(self.root, self.trusted), "v1")

    def test_illegal_artifact_name(self):
        with self.assertRaises(ValueError):
            write_release(self.root, "v9", {"../x": b""}, {}, self.key)

    def test_prune_keeps_current(self):
        for i in range(12):
            self._rel(f"v{i:02d}")
        removed = prune(self.root, keep=3)
        self.assertEqual(len(list_versions(self.root)), 3)
        self.assertIn("v11", list_versions(self.root))
        self.assertEqual(len(removed), 9)

    def test_delta_guard(self):
        prev = {f"d{i}.com" for i in range(10000)}
        with self.assertRaises(DeltaGuardError):
            check_delta(prev, set(list(prev)[:5000]), DeltaPolicy())
        with self.assertRaises(DeltaGuardError):
            check_delta(prev, prev | {f"n{i}.com" for i in range(6000)}, DeltaPolicy())
        d = check_delta(prev, prev | {"new.com"}, DeltaPolicy())
        self.assertEqual(d["added"], 1)


class FetchValidationTests(unittest.TestCase):
    def test_url_rules(self):
        allow = ["raw.githubusercontent.com"]
        F.validate_url("https://raw.githubusercontent.com/x", allow)
        for bad in ("http://raw.githubusercontent.com/x", "https://evil.com/x",
                    "https://u:p@raw.githubusercontent.com/x", "https://raw.githubusercontent.com:8443/x",
                    "file:///etc/passwd"):
            with self.assertRaises(F.FetchError, msg=bad):
                F.validate_url(bad, allow)

    def test_ssrf_private_resolution_refused(self):
        fake = [(2, 1, 6, "", ("10.0.0.5", 443))]
        with mock.patch("socket.getaddrinfo", return_value=fake):
            with self.assertRaises(F.FetchError):
                F._assert_public_host("raw.githubusercontent.com")

    def test_fetch_error_keeps_last_good_body(self):
        d = Path(tempfile.mkdtemp())
        try:
            (d / "s.body").write_text("old.com\n")
            src = {"id": "s", "url": "https://evil.example.org/x", "allowed_hosts": ["raw.githubusercontent.com"]}
            out = F.fetch_source(src, d, resolve_check=False)
            self.assertEqual(out.status, "error")
            self.assertEqual(out.path, d / "s.body")
        finally:
            shutil.rmtree(d)

    def test_size_limit_and_conditional_get(self):
        class Resp:
            def __init__(self, body, headers):
                self._b, self.headers = body, headers
            def read(self, n):
                b, self._b = self._b[:n], self._b[n:]
                return b
            def __enter__(self): return self
            def __exit__(self, *a): return False

        d = Path(tempfile.mkdtemp())
        seen = {}
        try:
            src = {"id": "s", "url": "https://raw.githubusercontent.com/x", "allowed_hosts": ["raw.githubusercontent.com"], "max_bytes": 100}

            class Opener:
                def __init__(self, body): self.body = body
                def open(self, req, timeout):
                    seen.update(dict(req.header_items()))
                    return Resp(self.body, {"ETag": '"e1"'})

            with mock.patch("urllib.request.build_opener", return_value=Opener(b"a.com\n")):
                self.assertEqual(F.fetch_source(src, d, resolve_check=False).status, "fetched")
            with mock.patch("urllib.request.build_opener", return_value=Opener(b"x" * 500)):
                out = F.fetch_source(src, d, resolve_check=False)
                self.assertEqual(out.status, "error")
                self.assertIn("If-none-match", seen)
            self.assertEqual((d / "s.body").read_bytes(), b"a.com\n")  # last good kept
        finally:
            shutil.rmtree(d)


class BuildEndToEndTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.cfg = self.tmp / "config"; self.cfg.mkdir()
        self.cache = self.tmp / "cache"; self.cache.mkdir()
        self.rel = self.tmp / "releases"
        self.key = Ed25519PrivateKey.generate()
        self.trusted = {key_id(self.key.public_key()): self.key.public_key()}
        sources = {"sources": [
            {"id": "s1", "name": "S1", "enabled": True, "format": "domains", "url": "https://h/x",
             "allowed_hosts": ["h"], "license": "Unlicense", "attribution": "x", "min_entries": 3},
            {"id": "s2", "name": "S2", "enabled": True, "format": "wildcard", "url": "https://h/y",
             "allowed_hosts": ["h"], "license": "GPL-3.0", "attribution": "y", "min_entries": 2},
        ]}
        (self.cfg / "sources.json").write_text(json.dumps(sources))
        (self.cfg / "pipeline.json").write_text(json.dumps({"probe_zone": "probe.ironguard.test"}))
        (self.cfg / "essential_domains.txt").write_text("strict:apple.com\n")
        (self.cfg / "exceptions.txt").write_text("")
        (self.cfg / "screen_time_priority.txt").write_text("casino-a.com\n")
        (self.cache / "s1.body").write_text("casino-a.com\nm.casino-a.com\nbet-b.net\nco.uk\nid.apple.com\n")
        (self.cache / "s2.body").write_text("*.poker-c.org\nbet-b.net\n")

    def tearDown(self):
        shutil.rmtree(self.tmp)

    def test_build_outputs(self):
        rel = build(self.cfg, self.cache, self.rel, self.key, self.trusted, now=1_765_000_000)
        m = verify_release(rel, self.trusted)
        domains = (rel / "domains.txt").read_text().split()
        self.assertEqual(domains, ["bet-b.net", "casino-a.com", "deny.probe.ironguard.test", "poker-c.org"])
        keys = (rel / "url_filter_keys.txt").read_text().split()
        self.assertIn("m.casino-a.com", keys)  # uncollapsed for URL filter
        self.assertIn("allow.probe.ironguard.test/ig-blocked-path", keys)
        self.assertNotIn("allow.probe.ironguard.test", domains)
        self.assertEqual(m["counts"]["unique_hosts"], 5)
        self.assertEqual(json.loads((rel / "screen_time_priority.json").read_text()), ["casino-a.com"])
        self.assertTrue(any(s["license"] == "GPL-3.0" for s in m["sources"]))
        self.assertIn("||casino-a.com^", (rel / "adguard.txt").read_text())

    def test_truncated_source_fails_build(self):
        (self.cache / "s1.body").write_text("casino-a.com\n")
        with self.assertRaises(BuildError):
            build(self.cfg, self.cache, self.rel, self.key, self.trusted, now=1_765_000_000)
        self.assertIsNone(current_version(self.rel))

    def test_second_build_records_delta(self):
        build(self.cfg, self.cache, self.rel, self.key, self.trusted, now=1_765_000_000)
        with (self.cache / "s2.body").open("a") as f:
            f.write("newbet.io\n")
        rel = build(self.cfg, self.cache, self.rel, self.key, self.trusted, now=1_765_000_100)
        delta = json.loads((rel / "delta.json").read_text())
        self.assertEqual(delta["added"], ["newbet.io"])
        self.assertEqual(delta["removed"], [])


if __name__ == "__main__":
    unittest.main()
