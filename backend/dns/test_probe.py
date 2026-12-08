import struct
import unittest

from probe import build_query, is_blocked, parse_response


def response(rcode=0, answers=()):
    q = build_query("deny.probe.example")
    hdr = struct.pack(">HHHHHH", 0, 0x8180 | rcode, 1, len(answers), 0, 0)
    body = q[12:]
    for a in answers:
        rdata = bytes(int(x) for x in a.split("."))
        body += b"\xc0\x0c" + struct.pack(">HHIH", 1, 1, 60, 4) + rdata
    return hdr + body


class ProbeTests(unittest.TestCase):
    def test_query_wire_format(self):
        q = build_query("a.bc")
        self.assertEqual(q[:4], b"\x00\x00\x01\x00")
        self.assertEqual(q[12:], b"\x01a\x02bc\x00\x00\x01\x00\x01")

    def test_blocked_variants(self):
        self.assertTrue(is_blocked(parse_response(response(3))))
        self.assertTrue(is_blocked(parse_response(response(5))))
        self.assertTrue(is_blocked(parse_response(response(0, ["0.0.0.0"]))))
        self.assertFalse(is_blocked(parse_response(response(0, ["93.184.216.34"]))))
        self.assertFalse(is_blocked(parse_response(response(0))))  # NOERROR/NODATA is not a block

    def test_truncated(self):
        with self.assertRaises(ValueError):
            parse_response(b"\x00" * 5)


if __name__ == "__main__":
    unittest.main()
