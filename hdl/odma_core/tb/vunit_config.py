# ---------------------------------------------------------------------------------------------------
# Copyright (c) 2026 by Julian Schneider
# Authors: Julian Schneider
# ---------------------------------------------------------------------------------------------------
"""VUnit configurations of odma_core_tb (verification plan, section 2). Each test runs in the configurations its
function needs; the pre_config of a test writes the files of its model scenarios (tb/model/odma_model.py) for the
generics of the configuration into the output path of the test."""

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "tb" / "model"))

import odma_model  # noqa: E402  (after the path insertion)

# Generics of the testbench (the defaults of the core)
DEFAULTS = {
    "IncludeMm2s_g": True, "IncludeS2mm_g": True, "LengthWidth_g": 14, "AddrWidth_g": 32,
    "Mm2sMemWidth_g": 32, "S2mmMemWidth_g": 32, "Mm2sStreamWidth_g": 32, "S2mmStreamWidth_g": 32,
    "Mm2sBurstBeats_g": 16, "S2mmBurstBeats_g": 16, "Mm2sBufferBeats_g": 64, "S2mmBufferBeats_g": 64,
    "ExtRegs_g": True, "IncludeSg_g": False, "StsCntrlStrm_g": False, "UseRxLength_g": False, "MicroDma_g": False,
}


def channel(prefix, mem, stream, burst):
    """Generics of one channel with a data buffer of four bursts."""
    return {f"{prefix}MemWidth_g": mem, f"{prefix}StreamWidth_g": stream, f"{prefix}BurstBeats_g": burst,
            f"{prefix}BufferBeats_g": 4 * burst * mem // stream}


# Stream widths stay at or below 256 bits, the limit of the AXI4-Stream VVC; the unit benches of the channels
# simulate the wider streams
CONFIGS = {
    "default": {},
    "aw40": {"AddrWidth_g": 40, "LengthWidth_g": 26, **channel("Mm2s", 64, 32, 16), **channel("S2mm", 128, 64, 32)},
    "aw64": {"AddrWidth_g": 64, "LengthWidth_g": 20, **channel("Mm2s", 256, 64, 8), **channel("S2mm", 512, 256, 4)},
    "lw8": {"LengthWidth_g": 8, **channel("Mm2s", 128, 8, 4), **channel("S2mm", 64, 8, 2)},
    "no_ext": {"ExtRegs_g": False},
    "mm2s_only": {"IncludeS2mm_g": False},
    "s2mm_only": {"IncludeMm2s_g": False},
    "sg": {"IncludeSg_g": True},
    "sg_aw64": {"IncludeSg_g": True, "AddrWidth_g": 64, "LengthWidth_g": 20, **channel("Mm2s", 256, 64, 8),
                **channel("S2mm", 512, 256, 4)},
    "sg_lw8": {"IncludeSg_g": True, "LengthWidth_g": 8, **channel("Mm2s", 128, 8, 4), **channel("S2mm", 64, 8, 2)},
    "sg_mm2s_only": {"IncludeSg_g": True, "IncludeS2mm_g": False},
    "sg_s2mm_only": {"IncludeSg_g": True, "IncludeMm2s_g": False},
    # Phase c: the control and status streams, the receive length, the micro DMA configuration
    "sg_sts": {"IncludeSg_g": True, "StsCntrlStrm_g": True},
    "sg_sts_rx_aw64": {"IncludeSg_g": True, "StsCntrlStrm_g": True, "UseRxLength_g": True, "AddrWidth_g": 64,
                       "LengthWidth_g": 26, **channel("Mm2s", 256, 64, 8), **channel("S2mm", 512, 256, 4)},
    "sg_sts_mm2s_only": {"IncludeSg_g": True, "StsCntrlStrm_g": True, "UseRxLength_g": True, "IncludeS2mm_g": False},
    "sg_sts_s2mm_only": {"IncludeSg_g": True, "StsCntrlStrm_g": True, "UseRxLength_g": True, "IncludeMm2s_g": False},
    "dr_sts": {"StsCntrlStrm_g": True, "UseRxLength_g": True, "MicroDma_g": True},
    # Every function of phase c: the tests of phases a and b run here as well
        # LengthWidth_g 20: every packet of the tests of phases a and b (up to 16 KB) fits into the receive length
    "sg_sts_all": {"IncludeSg_g": True, "StsCntrlStrm_g": True, "UseRxLength_g": True, "MicroDma_g": True,
                   "LengthWidth_g": 20},
    "micro": {"MicroDma_g": True, **channel("Mm2s", 64, 32, 16), **channel("S2mm", 64, 32, 16)},
    "sg_micro": {"IncludeSg_g": True, "MicroDma_g": True, **channel("Mm2s", 64, 32, 16), **channel("S2mm", 64, 32, 16)},
}


def phase_c(g):
    """A configuration of phase c: the tests of phases a and b run in the others."""
    return g["StsCntrlStrm_g"] or g["UseRxLength_g"] or g["MicroDma_g"]


def streams(g):
    return g["IncludeSg_g"] and g["StsCntrlStrm_g"]


def all_c(g):
    """The configuration with every function of phase c, in which the tests of phases a and b run as well."""
    return streams(g) and g["UseRxLength_g"] and g["MicroDma_g"]


def both(g):
    return g["IncludeMm2s_g"] and g["IncludeS2mm_g"] and not g["IncludeSg_g"] and not phase_c(g)


def dr(g):
    return not g["IncludeSg_g"] and not phase_c(g)


def sg(g):
    return g["IncludeSg_g"] and (not phase_c(g) or all_c(g))


def channels(g):
    return tuple(ch for ch, key in (("MM2S", "IncludeMm2s_g"), ("S2MM", "IncludeS2mm_g")) if g[key])


def files_reference(g, path):
    odma_model.dr_reference().write(path)


def files_random(g, path):
    odma_model.dr_random(g["AddrWidth_g"], g["LengthWidth_g"]).write(path)


def files_concurrent(g, path):
    odma_model.dr_concurrent(g["AddrWidth_g"], g["LengthWidth_g"]).write(path)


def files_errors(g, path):
    odma_model.dr_errors(g["AddrWidth_g"], g["LengthWidth_g"]).write(path)


def files_after_reset(g, path):
    odma_model.dr_random(g["AddrWidth_g"], g["LengthWidth_g"], seed=5, count=4, name="after_reset").write(path)


def files_ecc(g, path):
    for ch in channels(g):
        odma_model.dr_single(ch, g["AddrWidth_g"], g["LengthWidth_g"], name=f"ecc_{ch.lower()}").write(
            Path(path) / f"ecc_{ch.lower()}")


def files_sg_reference(g, path):
    odma_model.sg_reference(g["AddrWidth_g"], g["LengthWidth_g"], channels(g)).write(path)


def files_sg_tail_moves(g, path):
    odma_model.sg_tail_moves(g["AddrWidth_g"], g["LengthWidth_g"], channels(g)).write(path)


def files_sg_cyclic(g, path):
    odma_model.sg_cyclic(g["AddrWidth_g"], g["LengthWidth_g"], channels(g)).write(path)


def files_sg_errors(g, path):
    odma_model.sg_errors(g["AddrWidth_g"], g["LengthWidth_g"], channels(g)).write(path)


def files_sg_delay(g, path):
    odma_model.sg_delay(g["AddrWidth_g"], g["LengthWidth_g"], channels(g)).write(Path(path) / "hold")
    beats = {"MM2S": g["Mm2sStreamWidth_g"] // 8, "S2MM": g["S2mmStreamWidth_g"] // 8}
    odma_model.sg_delay_overlap(g["AddrWidth_g"], g["LengthWidth_g"], channels(g), beats).write(
        Path(path) / "overlap")


def files_sg_soft_reset(g, path):
    odma_model.sg_reset_load(g["AddrWidth_g"], g["LengthWidth_g"], channels(g)).write(Path(path) / "start")
    odma_model.sg_reference(g["AddrWidth_g"], g["LengthWidth_g"], channels(g)).write(Path(path) / "after")


def chunk_bytes(g, prefix):
    """Bytes of an S2MM chunk: one burst of at most 4 KB (odma_s2mm S2-ST-03)."""
    mem = g[f"{prefix}MemWidth_g"] // 8
    return min(g[f"{prefix}BurstBeats_g"], 4096 // mem) * mem


def keyhole_configs(g):
    """The SG configurations and the DR configurations default, aw64 and s2mm_only (verification plan, section 2)."""
    key = (g["AddrWidth_g"], g["LengthWidth_g"], g["IncludeMm2s_g"], g["IncludeS2mm_g"], g["ExtRegs_g"])
    return sg(g) or (not phase_c(g) and key in ((32, 14, True, True, True), (64, 20, True, True, True),
                                                 (32, 14, False, True, True)))


def files_sg_multi(g, path):
    odma_model.sg_multi_buffer(g["AddrWidth_g"], g["LengthWidth_g"], channels(g)).write(Path(path) / "multi")
    if g["IncludeS2mm_g"]:
        odma_model.sg_empty(g["AddrWidth_g"], g["LengthWidth_g"]).write(Path(path) / "empty")


def files_sg_overlap(g, path):
    odma_model.sg_write_overlap(g["AddrWidth_g"], g["LengthWidth_g"], chunk_bytes(g, "S2mm")).write(path)


def files_keyhole(g, path):
    mem = {"MM2S": g["Mm2sMemWidth_g"] // 8, "S2MM": g["S2mmMemWidth_g"] // 8}
    odma_model.keyhole(g["AddrWidth_g"], g["LengthWidth_g"], channels(g), mem, sg=g["IncludeSg_g"]).write(path)


def files_sg_rate(g, path):
    for name, buf, aligned in (("r1k", 1024, True), ("r4k", 4096, True), ("u4k", 4096, False)):
        odma_model.sg_boundary_rate(g["AddrWidth_g"], g["LengthWidth_g"], buf, aligned).write(Path(path) / name)


def files_sg_ecc(g, path):
    if streams(g):
        odma_model.sg_streams(g["AddrWidth_g"], g["LengthWidth_g"], channels(g), rx=rx(g), reset=False).write(path)
    else:
        odma_model.sg_reference(g["AddrWidth_g"], g["LengthWidth_g"], channels(g), reset=False).write(path)


def rx(g):
    return streams(g) and g["UseRxLength_g"] and g["IncludeS2mm_g"]


def files_sg_streams(g, path):
    odma_model.sg_streams(g["AddrWidth_g"], g["LengthWidth_g"], channels(g), rx=rx(g)).write(path)


def files_sg_rxlength(g, path):
    odma_model.sg_rxlength(g["AddrWidth_g"], g["LengthWidth_g"]).write(path)


def files_sg_status_halt(g, path):
    odma_model.sg_status_halt(g["AddrWidth_g"], g["LengthWidth_g"]).write(path)


def files_micro(g, path):
    burst = g["Mm2sMemWidth_g"] // 8 * g["Mm2sBurstBeats_g"]
    odma_model.micro(g["AddrWidth_g"], g["LengthWidth_g"], sg=g["IncludeSg_g"], burst_bytes=burst).write(path)


def files_excluded(g, path):
    odma_model.dr_random(g["AddrWidth_g"], g["LengthWidth_g"], channels=channels(g), seed=6, count=6,
                         name="single_channel").write(path)


# Test: (configurations it runs in, writer of its scenario files or None)
TESTS = {
    "test_dr_reference": (lambda g: both(g) and g["AddrWidth_g"] > 32, files_reference),
    "test_dr_random": (both, files_random),
    "test_concurrent": (both, files_concurrent),
    "test_errors": (both, files_errors),
    "test_soft_reset_load": (both, files_after_reset),
    "test_ecc_index": (dr, files_ecc),
    "test_ecc_data": (lambda g: dr(g) and g["ExtRegs_g"] and min(g["Mm2sStreamWidth_g"], g["S2mmStreamWidth_g"]) >= 16,
                      None),
    "test_configuration": (lambda g: True, None),
    "test_sg_streams": (streams, files_sg_streams),
    "test_sg_rxlength": (rx, files_sg_rxlength),
    "test_sg_status_halt": (lambda g: streams(g) and g["IncludeS2mm_g"], files_sg_status_halt),
    "test_micro": (lambda g: g["MicroDma_g"] and not g["StsCntrlStrm_g"], files_micro),
    "test_excluded_channel": (lambda g: dr(g) and not (g["IncludeMm2s_g"] and g["IncludeS2mm_g"]), files_excluded),
    "test_sg_reference": (sg, files_sg_reference),
    "test_sg_tail_moves": (sg, files_sg_tail_moves),
    "test_sg_cyclic": (sg, files_sg_cyclic),
    "test_sg_errors": (sg, files_sg_errors),
    "test_sg_delay": (sg, files_sg_delay),
    "test_sg_soft_reset": (sg, files_sg_soft_reset),
    "test_sg_ecc_index": (lambda g: sg(g) or streams(g), files_sg_ecc),
    "test_sg_multi_buffer": (sg, files_sg_multi),
    "test_keyhole": (keyhole_configs, files_keyhole),
    "test_sg_boundary_rate": (lambda g: sg(g) and g["IncludeS2mm_g"], files_sg_rate),
    "test_sg_write_overlap": (lambda g: sg(g) and g["IncludeS2mm_g"], files_sg_overlap),
}


def pre_config(writer, generics):
    def write(output_path):
        writer(generics, output_path)
        return True
    return write


def configure(lib):
    tb = lib.test_bench("odma_core_tb")
    # Every test of the testbench has an entry and every entry a test: a test without an entry would run once with
    # the generic defaults only
    names = {test.name for test in tb.get_tests()}
    assert names == set(TESTS), (f"odma_core_tb: tests without an entry {sorted(names - set(TESTS))}, "
                                 f"entries without a test {sorted(set(TESTS) - names)}")
    for name, (selected, writer) in TESTS.items():
        test = tb.test(name)
        for cfg, generics in CONFIGS.items():
            full = {**DEFAULTS, **generics}
            if selected(full):
                test.add_config(name=cfg, generics=generics,
                                pre_config=pre_config(writer, full) if writer else None)
