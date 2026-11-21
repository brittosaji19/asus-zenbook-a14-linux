// SPDX-License-Identifier: GPL-2.0
/*
 * zenbook_lid_fix - runtime workaround for the X1E/X1P lid switch on 7.3+
 *
 * Since mainline 77fbc756d9cb ("enable PDC wake GPIOs" on x1e80100), TLMM
 * wake-capable GPIOs are routed through the PDC. On these machines the PDC
 * only delivers one edge of an IRQ_TYPE_EDGE_BOTH interrupt, so the
 * gpio-keys lid switch (TLMM 92, active low) only interrupts when the lid
 * OPENS. Lid-close is never reported while awake: no suspend on lid close,
 * and KWin never turns the internal panel off when docked.
 *
 * The candidate fix (omarchy-pkgs PR #1637, landed in #2342) is a one-liner
 * in pinctrl-x1e80100.c:  .wakeirq_dual_edge_errata = true
 * which makes pinctrl-msm emulate dual edge by re-arming the opposite edge
 * on the parent after every interrupt (same as sc7180 / Yoga C630 lid).
 *
 * pinctrl-x1e80100 is built in (CONFIG_PINCTRL_X1E80100=y), so this module
 * applies the same thing at runtime: it points the TLMM at a private copy
 * of its soc data with the errata flag set, then re-applies EDGE_BOTH to the
 * lid IRQ so msm_gpio_irq_set_type() takes the emulation path.
 *
 * struct msm_pinctrl / msm_pinctrl_soc_data are private; the layouts below
 * are copied from v7.3.3 drivers/pinctrl/qcom/pinctrl-msm.[ch]. Every field
 * used is cross-checked (and the soc data is read with
 * copy_from_kernel_nofault) before anything is written. If anything does
 * not match, the module refuses to load and changes nothing.
 */
#define pr_fmt(fmt) KBUILD_MODNAME ": " fmt

#include <linux/bitmap.h>
#include <linux/gpio/consumer.h>
#include <linux/gpio/driver.h>
#include <linux/interrupt.h>
#include <linux/irq.h>
#include <linux/module.h>
#include <linux/pinctrl/pinctrl.h>
#include <linux/slab.h>
#include <linux/uaccess.h>

#define TLMM_LABEL		"f100000.pinctrl"
#define LID_GPIO		92
#define LID_PDC_PIN		138
#define X1E_NGPIOS		239
#define X1E_NWAKEIRQ		93

/* ---- copied from v7.3.3 drivers/pinctrl/qcom/pinctrl-msm.h ---- */
struct msm_gpio_wakeirq_map {
	unsigned int gpio;
	unsigned int wakeirq;
};

struct msm_pinctrl_soc_data {
	const struct pinctrl_pin_desc *pins;
	unsigned npins;
	const struct pinfunction *functions;
	unsigned nfunctions;
	const void *groups;		/* const struct msm_pingroup * */
	unsigned ngroups;
	unsigned ngpios;
	bool pull_no_keeper;
	const char *const *tiles;
	unsigned int ntiles;
	const int *reserved_gpios;
	const struct msm_gpio_wakeirq_map *wakeirq_map;
	unsigned int nwakeirq_map;
	bool wakeirq_dual_edge_errata;
	unsigned int gpio_func;
	unsigned int egpio_func;
};

/* ---- copied from v7.3.3 drivers/pinctrl/qcom/pinctrl-msm.c ---- */
#define MAX_NR_GPIO 300
#define MAX_NR_TILES 4

struct msm_pinctrl {
	struct device *dev;
	struct pinctrl_dev *pctrl;
	struct gpio_chip chip;
	struct pinctrl_desc desc;

	int irq;

	bool intr_target_use_scm;

	raw_spinlock_t lock;

	DECLARE_BITMAP(dual_edge_irqs, MAX_NR_GPIO);
	DECLARE_BITMAP(enabled_irqs, MAX_NR_GPIO);
	DECLARE_BITMAP(skip_wake_irqs, MAX_NR_GPIO);
	DECLARE_BITMAP(disabled_for_mux, MAX_NR_GPIO);
	DECLARE_BITMAP(ever_gpio, MAX_NR_GPIO);

	const struct msm_pinctrl_soc_data *soc;
	void __iomem *regs[MAX_NR_TILES];
	u32 phys_base[MAX_NR_TILES];
};
/* ---------------------------------------------------------------- */

static struct msm_pinctrl *pctrl;
static const struct msm_pinctrl_soc_data *orig_soc;
static int lid_irq;

static int validate(struct gpio_chip *gc, struct msm_pinctrl_soc_data *soc)
{
	struct msm_gpio_wakeirq_map m;
	const struct msm_pinctrl_soc_data *sp;
	unsigned int i;
	bool found = false;

	pctrl = container_of(gc, struct msm_pinctrl, chip);
	if (gpiochip_get_data(gc) != pctrl) {
		pr_err("layout: gpiochip data %px != container_of %px\n",
		       gpiochip_get_data(gc), pctrl);
		return -EINVAL;
	}
	if (pctrl->dev != gc->parent) {
		pr_err("layout: pctrl->dev mismatch\n");
		return -EINVAL;
	}
	if (gc->ngpio != X1E_NGPIOS) {
		pr_err("unexpected ngpio %u\n", gc->ngpio);
		return -ENODEV;
	}

	sp = READ_ONCE(pctrl->soc);
	if (copy_from_kernel_nofault(soc, sp, sizeof(*soc))) {
		pr_err("layout: soc pointer %px not readable\n", sp);
		return -EINVAL;
	}
	if (soc->ngpios != X1E_NGPIOS || soc->nwakeirq_map != X1E_NWAKEIRQ) {
		pr_err("layout: soc ngpios=%u nwakeirq_map=%u (want %u/%u)\n",
		       soc->ngpios, soc->nwakeirq_map, X1E_NGPIOS, X1E_NWAKEIRQ);
		return -EINVAL;
	}
	if (soc->wakeirq_dual_edge_errata) {
		pr_info("kernel already sets wakeirq_dual_edge_errata - not needed\n");
		return -EALREADY;
	}
	for (i = 0; i < soc->nwakeirq_map; i++) {
		if (copy_from_kernel_nofault(&m, &soc->wakeirq_map[i], sizeof(m))) {
			pr_err("layout: wakeirq_map not readable\n");
			return -EINVAL;
		}
		if (m.gpio == LID_GPIO && m.wakeirq == LID_PDC_PIN)
			found = true;
	}
	if (!found) {
		pr_err("gpio%d -> pdc %d not in wakeirq_map\n", LID_GPIO, LID_PDC_PIN);
		return -ENODEV;
	}
	if (!test_bit(LID_GPIO, pctrl->skip_wake_irqs) ||
	    bitmap_weight(pctrl->skip_wake_irqs, MAX_NR_GPIO) != X1E_NWAKEIRQ ||
	    !bitmap_empty(pctrl->dual_edge_irqs, MAX_NR_GPIO)) {
		pr_err("layout: bitmaps unexpected (skip_wake w=%u bit92=%d, dual_edge w=%u)\n",
		       bitmap_weight(pctrl->skip_wake_irqs, MAX_NR_GPIO),
		       test_bit(LID_GPIO, pctrl->skip_wake_irqs),
		       bitmap_weight(pctrl->dual_edge_irqs, MAX_NR_GPIO));
		return -EINVAL;
	}
	orig_soc = sp;
	return 0;
}

static int __init zenbook_lid_fix_init(void)
{
	struct msm_pinctrl_soc_data tmp, *copy;
	struct gpio_device *gdev;
	struct gpio_desc *desc;
	struct gpio_chip *gc;
	struct irq_data *d;
	int ret, level;

	gdev = gpio_device_find_by_label(TLMM_LABEL);
	if (!gdev) {
		pr_err("gpio device %s not found\n", TLMM_LABEL);
		return -ENODEV;
	}
	gc = gpio_device_get_chip(gdev);
	desc = gpio_device_get_desc(gdev, LID_GPIO);
	if (!gc || IS_ERR_OR_NULL(desc)) {
		ret = -ENODEV;
		goto out_put;
	}

	ret = validate(gc, &tmp);
	if (ret)
		goto out_put;

	lid_irq = gpiod_to_irq(desc);
	d = lid_irq > 0 ? irq_get_irq_data(lid_irq) : NULL;
	if (!d || irq_data_get_irq_chip_data(d) != gc || d->hwirq != LID_GPIO ||
	    irqd_get_trigger_type(d) != IRQ_TYPE_EDGE_BOTH) {
		pr_err("lid irq %d unexpected (hwirq %lu, type %#x)\n", lid_irq,
		       d ? d->hwirq : 0, d ? irqd_get_trigger_type(d) : 0);
		ret = -ENODEV;
		goto out_put;
	}

	/* Leaked on purpose: readers may hold the pointer after unload. */
	copy = kmemdup(&tmp, sizeof(tmp), GFP_KERNEL);
	if (!copy) {
		ret = -ENOMEM;
		goto out_put;
	}
	copy->wakeirq_dual_edge_errata = true;
	WRITE_ONCE(pctrl->soc, copy);

	ret = irq_set_irq_type(lid_irq, IRQ_TYPE_EDGE_BOTH);
	if (ret || !test_bit(LID_GPIO, pctrl->dual_edge_irqs)) {
		pr_err("re-arming lid irq failed (ret %d, emulated %d) - reverting\n",
		       ret, test_bit(LID_GPIO, pctrl->dual_edge_irqs));
		WRITE_ONCE(pctrl->soc, orig_soc);
		irq_set_irq_type(lid_irq, IRQ_TYPE_EDGE_BOTH);
		ret = ret ?: -EIO;
		goto out_put;
	}

	level = gpiod_get_raw_value(desc);
	pr_info("lid gpio%d (irq %d): dual-edge emulation ON, pin %s (lid %s)\n",
		LID_GPIO, lid_irq, level ? "high" : "low",
		level ? "open" : "closed");
	ret = 0;
out_put:
	gpio_device_put(gdev);
	return ret;
}

static void __exit zenbook_lid_fix_exit(void)
{
	WRITE_ONCE(pctrl->soc, orig_soc);
	irq_set_irq_type(lid_irq, IRQ_TYPE_EDGE_BOTH);
	synchronize_irq(lid_irq);
	pr_info("lid dual-edge emulation OFF (stock 7.3 behaviour)\n");
}

module_init(zenbook_lid_fix_init);
module_exit(zenbook_lid_fix_exit);
MODULE_DESCRIPTION("X1E/X1P lid switch: enable TLMM dual-edge emulation for PDC wake GPIOs at runtime");
MODULE_LICENSE("GPL");
