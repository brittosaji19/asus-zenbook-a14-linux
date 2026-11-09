#!/usr/bin/env python3
"""Backport X1P42100 (Purwa) CAMSS support onto Linux 7.2.15's qcom camss driver.

Based on "media: camss: add support for purwa platform" v5 (Wenmeng Liu, 2026-10-09), adapted:
  * v5 drives the CSIPHYs through the new PHY API (CAMSS_CSIPHY_RES_PHY_API), which 7.2 does not
    have. 7.2 drives the X1E CSIPHYs itself (legacy model), so Purwa gets legacy CSIPHY0 and
    CSIPHY4 entries copied verbatim from 7.2's csiphy_res_x1e80100 (same CSIPHY blocks/addresses).
    DT ports then map port@0 -> CSIPHY0, port@1 -> CSIPHY4.
  * the CSIPHY lane programming (camss-csiphy-3ph-1-0.c) treats Purwa like X1E.
  * instead of v5 2/3's VFE switch refactor, CAMSS_X1P42100 is added next to CAMSS_X1E80100.
CSID / VFE / ICC tables are v5's (Purwa: 3 CSID + 2 CSID-lite, IFE0 + 2 IFE-lite, no SF NoC).
usage: apply_camss_purwa.py <camss source dir>
"""
import os
import sys

D = sys.argv[1]


def edit(name, pairs):
    p = os.path.join(D, name)
    s = open(p).read()
    for old, new, count in pairs:
        n = s.count(old)
        assert n == count, f"{name}: expected {count}x {old[:60]!r}, found {n}"
        s = s.replace(old, new)
    open(p, "w").write(s)
    print("edited", name)


edit("camss.h", [("\tCAMSS_X1E80100,\n", "\tCAMSS_X1E80100,\n\tCAMSS_X1P42100,\n", 1)])
edit("camss-vfe.c", [("\tcase CAMSS_X1E80100:\n", "\tcase CAMSS_X1E80100:\n\tcase CAMSS_X1P42100:\n", 2)])
edit("camss-csiphy-3ph-1-0.c", [
    ("\tcase CAMSS_X1E80100:\n\t\tret = true;\n",
     "\tcase CAMSS_X1E80100:\n\tcase CAMSS_X1P42100:\n\t\tret = true;\n", 1),
    ("\tcase CAMSS_X1E80100:\n\t\tregs->lane_regs = &lane_regs_x1e80100[0];\n",
     "\tcase CAMSS_X1E80100:\n\tcase CAMSS_X1P42100:\n\t\tregs->lane_regs = &lane_regs_x1e80100[0];\n", 1),
])

CSID = """	/* {name} */
	{{
		.regulators = {{}},
		.clock = {{ "gcc_axi_hf", "cpas_ahb", "cpas_fast_ahb",
			   "csid", "csid_csiphy_rx" }},
		.clock_rate = {{ {{ 0 }},
				{{ 64000000, 80000000 }},
				{{ 80000000,  100000000, 200000000,
				  300000000, 400000000 }},
				{{ 300000000, 400000000, 480000000 }},
				{{ 300000000, 400000000, 480000000 }}, }},
		.reg = {{ "{reg}" }},
		.interrupt = {{ "{reg}" }},
		.csid = {{
{lite}			.hw_ops = &csid_ops_680,
			.parent_dev_ops = &vfe_parent_dev_ops,
			.formats = &csid_formats_gen2
		}},
	}},
"""
VFE_LITE = """	/* {name} */
	{{
		.regulators = {{}},
		.clock = {{ "camnoc_rt_axi", "cpas_ahb", "vfe_lite_ahb",
			   "cpas_vfe_lite", "vfe_lite", "vfe_lite_csid" }},
		.clock_rate = {{ {{ 400000000 }},
				{{ 0 }},
				{{ 0 }},
				{{ 0 }},
				{{ 266666667, 400000000, 480000000 }},
				{{ 266666667, 400000000, 480000000 }}, }},
		.reg = {{ "{reg}" }},
		.interrupt = {{ "{reg}" }},
		.vfe = {{
			.is_lite = true,
			.line_num = 4,
			.hw_ops = &vfe_ops_680,
			.formats_rdi = &vfe_formats_rdi_845,
			.formats_pix = &vfe_formats_pix_845
		}},
	}},
"""
CSIPHY = """	/* CSIPHY{n} (legacy model, as csiphy_res_x1e80100) */
	{{
		.regulators = {{
			{{ .supply = "vdd-csiphy-0p8", .init_load_uA = 105000 }},
			{{ .supply = "vdd-csiphy-1p2", .init_load_uA = 58900 }}
		}},
		.clock = {{ "csiphy{n}", "csiphy{n}_timer" }},
		.clock_rate = {{ {{ 300000000, 400000000, 480000000 }},
				{{ 266666667, 400000000 }} }},
		.reg = {{ "csiphy{n}" }},
		.interrupt = {{ "csiphy{n}" }},
		.csiphy = {{
			.id = {n},
			.hw_ops = &csiphy_ops_3ph_1_0,
			.formats = &csiphy_formats_sdm845
		}},
	}},
"""
block = ("\n/*\n * X1P42100 (Purwa): backport of \"media: camss: add support for purwa platform\" v5,\n"
         " * with legacy (driver-internal) CSIPHY0/CSIPHY4 instead of the PHY API.\n */\n"
         "static const struct camss_subdev_resources csiphy_res_x1p42100[] = {\n"
         + CSIPHY.format(n=0) + CSIPHY.format(n=4) + "};\n\n"
         "static const struct camss_subdev_resources csid_res_x1p42100[] = {\n"
         + CSID.format(name="CSID0", reg="csid0", lite="")
         + CSID.format(name="CSID1", reg="csid1", lite="")
         + CSID.format(name="CSID2", reg="csid2", lite="")
         + CSID.format(name="CSID_LITE0", reg="csid_lite0", lite="\t\t\t.is_lite = true,\n")
         + CSID.format(name="CSID_LITE1", reg="csid_lite1", lite="\t\t\t.is_lite = true,\n")
         + "};\n\n"
         "static const struct camss_subdev_resources vfe_res_x1p42100[] = {\n"
         """	/* IFE0 */
	{
		.regulators = {},
		.clock = { "camnoc_rt_axi", "cpas_ahb", "cpas_fast_ahb",
			   "cpas_vfe0", "vfe0_fast_ahb", "vfe0" },
		.clock_rate = { { 400000000 },
				{ 0 },
				{ 0 },
				{ 0 },
				{ 0 },
				{ 345600000, 432000000, 594000000, 675000000,
				  727000000 }, },
		.reg = { "vfe0" },
		.interrupt = { "vfe0" },
		.vfe = {
			.line_num = 3,
			.pd_name = "ife0",
			.hw_ops = &vfe_ops_680,
			.formats_rdi = &vfe_formats_rdi_845,
			.formats_pix = &vfe_formats_pix_845
		},
	},
"""
         + VFE_LITE.format(name="IFE_LITE_0", reg="vfe_lite0")
         + VFE_LITE.format(name="IFE_LITE_1", reg="vfe_lite1")
         + "};\n\n"
         """static const struct resources_icc icc_res_x1p42100[] = {
	{
		.name = "ahb",
		.icc_bw_tbl.avg = 150000,
		.icc_bw_tbl.peak = 300000,
	},
	{
		.name = "hf_mnoc",
		.icc_bw_tbl.avg = 2097152,
		.icc_bw_tbl.peak = 2097152,
	},
};

static const struct camss_resources x1p42100_resources = {
	.version = CAMSS_X1P42100,
	.pd_name = "top",
	.csiphy_res = csiphy_res_x1p42100,
	.tpg_res = tpg_res_x1e80100,
	.csid_res = csid_res_x1p42100,
	.vfe_res = vfe_res_x1p42100,
	.csid_wrapper_res = &csid_wrapper_res_x1e80100,
	.icc_res = icc_res_x1p42100,
	.icc_path_num = ARRAY_SIZE(icc_res_x1p42100),
	.csiphy_num = ARRAY_SIZE(csiphy_res_x1p42100),
	.tpg_num = ARRAY_SIZE(tpg_res_x1e80100),
	.csid_num = ARRAY_SIZE(csid_res_x1p42100),
	.vfe_num = ARRAY_SIZE(vfe_res_x1p42100),
};
""")
anchor_end = "\t.vfe_num = ARRAY_SIZE(vfe_res_x1e80100),\n};\n"
match = '\t{ .compatible = "qcom,x1e80100-camss", .data = &x1e80100_resources },\n'
edit("camss.c", [
    (anchor_end, anchor_end + block, 1),
    (match, match + '\t{ .compatible = "qcom,x1p42100-camss", .data = &x1p42100_resources },\n', 1),
])
