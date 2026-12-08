"""Bloom prefilter for Apple's NEURLFilter.

Apple documents (NEURLFilterPrefilter) that the filter "must be built with the
32-bit FNV-1a and 32-bit MurmurHash3 hash functions, with double hashing" and
is described by (data, tag, bitCount, hashCount, murmurSeed).

The exact bit-index formula and bit order used by the OS are NOT published in
the pages we could read (the BloomFilterTool article returned 404 on
2026-12-07). This module implements the standard Kirsch-Mitzenmacher scheme
``index_i = (fnv1a(x) + i * murmur3(x, seed)) mod m`` with little-endian bit
order inside each byte. Treat it as UNVERIFIED until
``tests/test_bloom.py::test_apple_cross_check`` is run against a filter built by
Apple's BloomFilterTool on a Mac (see docs/DEPLOYMENT.md, step "Prefilter").
The production default is therefore to build the prefilter with Apple's tool
from ``url_filter_keys.txt``; this implementation is the fallback / test oracle.
"""
from __future__ import annotations

import hashlib
import math
import struct

FNV_OFFSET = 0x811C9DC5
FNV_PRIME = 0x01000193


def fnv1a_32(data: bytes) -> int:
    h = FNV_OFFSET
    for b in data:
        h ^= b
        h = (h * FNV_PRIME) & 0xFFFFFFFF
    return h


def _rotl32(x: int, r: int) -> int:
    return ((x << r) | (x >> (32 - r))) & 0xFFFFFFFF


def murmur3_32(data: bytes, seed: int = 0) -> int:
    c1, c2 = 0xCC9E2D51, 0x1B873593
    h = seed & 0xFFFFFFFF
    n = len(data)
    nblocks = n // 4
    for i in range(nblocks):
        (k,) = struct.unpack_from("<I", data, i * 4)
        k = (k * c1) & 0xFFFFFFFF
        k = _rotl32(k, 15)
        k = (k * c2) & 0xFFFFFFFF
        h ^= k
        h = _rotl32(h, 13)
        h = (h * 5 + 0xE6546B64) & 0xFFFFFFFF
    tail = data[nblocks * 4:]
    k = 0
    if len(tail) == 3:
        k ^= tail[2] << 16
    if len(tail) >= 2:
        k ^= tail[1] << 8
    if len(tail) >= 1:
        k ^= tail[0]
        k = (k * c1) & 0xFFFFFFFF
        k = _rotl32(k, 15)
        k = (k * c2) & 0xFFFFFFFF
        h ^= k
    h ^= n
    h ^= h >> 16
    h = (h * 0x85EBCA6B) & 0xFFFFFFFF
    h ^= h >> 13
    h = (h * 0xC2B2AE35) & 0xFFFFFFFF
    h ^= h >> 16
    return h


def optimal_parameters(n: int, fp_rate: float) -> tuple[int, int]:
    n = max(n, 1)
    m = math.ceil(-n * math.log(fp_rate) / (math.log(2) ** 2))
    m = ((m + 7) // 8) * 8
    k = max(1, round((m / n) * math.log(2)))
    return m, k


class BloomFilter:
    def __init__(self, bit_count: int, hash_count: int, murmur_seed: int):
        if bit_count <= 0 or bit_count % 8:
            raise ValueError("bit_count must be a positive multiple of 8")
        self.bit_count = bit_count
        self.hash_count = hash_count
        self.murmur_seed = murmur_seed & 0xFFFFFFFF
        self.bits = bytearray(bit_count // 8)

    def _indexes(self, key: str):
        data = key.encode("utf-8")
        h1 = fnv1a_32(data)
        h2 = murmur3_32(data, self.murmur_seed)
        for i in range(self.hash_count):
            yield (h1 + i * h2) % self.bit_count

    def add(self, key: str) -> None:
        for idx in self._indexes(key):
            self.bits[idx >> 3] |= 1 << (idx & 7)

    def __contains__(self, key: str) -> bool:
        return all(self.bits[idx >> 3] & (1 << (idx & 7)) for idx in self._indexes(key))

    @classmethod
    def build(cls, keys: list[str], fp_rate: float = 1e-4, murmur_seed: int = 0x1F0A_2D17):
        m, k = optimal_parameters(len(keys), fp_rate)
        bf = cls(m, k, murmur_seed)
        for key in keys:
            bf.add(key)
        return bf

    def to_bytes(self) -> bytes:
        return bytes(self.bits)

    def tag(self) -> str:
        """Apple's sample uses a SHA-256 of the data as the prefilter tag."""
        return hashlib.sha256(self.to_bytes()).hexdigest()
