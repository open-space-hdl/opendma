# ---------------------------------------------------------------------------------------------------
# Copyright (c) 2026 by Julian Schneider
# Authors: Julian Schneider
# ---------------------------------------------------------------------------------------------------
"""VUnit configurations of odma_mm2s_tb (verification plan, section 2): the tests of phase a run in every
configuration, the tests of Scatter/Gather Mode in the configurations with the stream join (prefix j_); together
they simulate every memory and stream width, and every stream width with the join. The data buffer holds four
bursts, the default of the core; the read bursts in flight are the default of the core, except in w32_s32_r2 (the
minimum) and w256_s128_r8 (the maximum). The configurations with the control stream (prefix c_, phase c) have the
join as well and run every test; the tests of the control stream that need it run only there."""

# Name: (MemWidth_g, StreamWidth_g, BurstBeats_g, AddrWidth_g, LengthWidth_g[, ReadBursts_g])
CONFIGS = {
    "w32_s32": (32, 32, 16, 32, 26),
    "w32_s32_r2": (32, 32, 16, 32, 26, 2),
    "w64_s8": (64, 8, 16, 40, 26),
    "w128_s32": (128, 32, 256, 64, 26),
    "w128_s64": (128, 64, 32, 32, 16),
    "w256_s16": (256, 16, 8, 48, 20),
    "w256_s128": (256, 128, 4, 32, 18),
    "w256_s128_r8": (256, 128, 4, 32, 18, 8),
    "w512_s256": (512, 256, 8, 36, 22),
    "w512_s512": (512, 512, 2, 32, 14),
    "w1024_s8": (1024, 8, 2, 32, 8),
    "w1024_s1024": (1024, 1024, 256, 64, 12),
}

# Configurations that also run with the stream join: every stream width
JOIN = ("w64_s8", "w256_s16", "w32_s32", "w128_s64", "w256_s128", "w512_s256", "w512_s512", "w1024_s1024")

# Tests of Scatter/Gather Mode: only with the stream join
SG_TESTS = ("test_join", "test_join_results", "test_join_halt", "test_join_halt_sweep")

# Configurations with the control stream (phase c) and the tests that run only there
CONTROL = ("w32_s32", "w512_s256")
CONTROL_TESTS = ("test_control_full", "test_control_errors")


def configure(lib):
    tb = lib.test_bench("odma_mm2s_tb")
    # Every test runs in the configurations below; the names of the lists must be tests and configurations
    names = {test.name for test in tb.get_tests()}
    tests = set(SG_TESTS) | set(CONTROL_TESTS)
    assert tests <= names, f"odma_mm2s_tb: unknown tests {sorted(tests - names)}"
    configs = set(JOIN) | set(CONTROL)
    assert configs <= set(CONFIGS), f"odma_mm2s_tb: unknown configurations {sorted(configs - set(CONFIGS))}"
    for test in tb.get_tests():
        for name, (mem, stream, burst, addr, length, *reads) in CONFIGS.items():
            generics = {
                "MemWidth_g": mem,
                "StreamWidth_g": stream,
                "BurstBeats_g": burst,
                "AddrWidth_g": addr,
                "LengthWidth_g": length,
                "BufferBeats_g": 4 * burst * mem // stream,
                "ReadBursts_g": reads[0] if reads else 6,
            }
            for join, control in ((False, False), (True, False), (True, True)):
                if (join and not control and name not in JOIN) or (control and name not in CONTROL):
                    continue
                if (test.name in SG_TESTS and not join) or (test.name in CONTROL_TESTS and not control):
                    continue
                prefix = "c_" if control else "j_" if join else ""
                test.add_config(name=prefix + name, generics={**generics, "Join_g": join, "Control_g": control})
