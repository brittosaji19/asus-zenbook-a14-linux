// SPDX-License-Identifier: GPL-2.0
/*
 * zenbook_pdc_fix - put the X1P42100 PDC back into pass-through mode (7.3.5 and later 7.3.y)
 *
 * The Windows firmware leaves the PDC in secondary mode, where it latches GPIO interrupts. The
 * kernel must reset it to pass-through mode with a secure IO write, which qcom-pdc does at probe
 * for "qcom,x1e80100-pdc". Up to 7.3.4 Purwa's DT used that compatible, so it got the reset.
 *
 * Mainline split this in one series (both commits 2026-09-04):
 *   086eac130a94 irqchip/qcom-pdc: Add purwa compatible for PDC secondary mode
 *                (also does the pass-through reset for "qcom,x1p42100-pdc")
 *   13ca1c0b7d8a arm64: dts: qcom: purwa: Drop the Hamoa workaround for PDC
 *                (Purwa gets its own "qcom,x1p42100-pdc" compatible)
 * Only the DT commit has a Fixes: tag, so only it reached 7.3.y stable (7.3.5, 7.3.6, 7.3.7).
 * The result: the PDC stays in secondary mode while qcom-pdc handles it as pass-through and
 * never clears a latch. Every GPIO interrupt that fired once keeps firing (i2c-hid keyboard,
 * touchpad and 0B05:4543 at hundreds to ~1700 interrupts/s, an erratic keyboard).
 *
 * This module does 086eac130a94's write at load time:
 *   qcom_scm_io_writel(PDC_GPIO_INT_CTL_ENABLE, PDC_PASS_THROUGH_MODE)
 * qcom-pdc already programmed every line for pass-through mode (types, enables, no
 * register-bug remap), so this makes the hardware match what the driver assumes. It does
 * nothing on kernels whose DT still uses the X1E80100 compatible (they do the write
 * themselves). On a kernel that has 086eac130a94 the write is a harmless repeat.
 * Unloading the module does not change the mode back.
 */
#define pr_fmt(fmt) KBUILD_MODNAME ": " fmt

#include <linux/firmware/qcom/qcom_scm.h>
#include <linux/module.h>
#include <linux/of.h>

/* as drivers/irqchip/qcom-pdc.c */
#define PDC_GPIO_INT_CTL_ENABLE		0xb2045e8
#define PDC_PASS_THROUGH_MODE		0x0

static int __init zenbook_pdc_fix_init(void)
{
	struct device_node *np;
	int ret;

	if (!of_machine_is_compatible("qcom,x1p42100")) {
		pr_info("not an X1P42100\n");
		return -ENODEV;
	}

	np = of_find_compatible_node(NULL, NULL, "qcom,x1p42100-pdc");
	if (!np) {
		pr_info("PDC uses the X1E80100 compatible: the kernel sets pass-through mode itself\n");
		return -ENODEV;
	}
	of_node_put(np);

	if (!qcom_scm_is_available()) {
		pr_err("SCM not available\n");
		return -EAGAIN;
	}

	ret = qcom_scm_io_writel(PDC_GPIO_INT_CTL_ENABLE, PDC_PASS_THROUGH_MODE);
	if (ret) {
		pr_err("setting PDC pass-through mode failed (%d), nothing changed\n", ret);
		return ret;
	}
	pr_info("PDC set to pass-through mode (the write mainline 086eac130a94 does at probe)\n");
	return 0;
}
module_init(zenbook_pdc_fix_init);

static void __exit zenbook_pdc_fix_exit(void)
{
}
module_exit(zenbook_pdc_fix_exit);

MODULE_DESCRIPTION("X1P42100: reset the PDC to pass-through mode (stable 7.3.5+ regression)");
MODULE_LICENSE("GPL");
