// SPDX-License-Identifier: GPL-2.0
/*
 * zenbook_psci_poweroff - TEST: power off with PSCI SYSTEM_OFF, skipping UEFI
 *
 * On arm64 with UEFI runtime services, efi_poweroff_required() is true, so
 * power-off first calls UEFI ResetSystem(EfiResetShutdown) (prio FIRMWARE+1)
 * and only falls back to PSCI SYSTEM_OFF (legacy pm_power_off) if that
 * returns.  On the ASUS Zenbook A14 (UX3407QA) that path restarts the laptop.
 *
 * This registers a handler above the UEFI one that calls PSCI SYSTEM_OFF
 * directly, to find out whether the firmware's PSCI path really powers off.
 * Hibernation is left alone.  If PSCI returns, the normal chain continues.
 */
#include <linux/module.h>
#include <linux/pm.h>
#include <linux/reboot.h>
#include <linux/suspend.h>
#include <linux/err.h>

static struct sys_off_handler *zb_off;

static int zb_psci_power_off(struct sys_off_data *data)
{
	if (system_entering_hibernation() || !pm_power_off)
		return NOTIFY_DONE;
	pr_emerg("zenbook_psci_poweroff: PSCI SYSTEM_OFF (skipping UEFI)\n");
	pm_power_off();
	pr_emerg("zenbook_psci_poweroff: PSCI returned, trying UEFI\n");
	return NOTIFY_DONE;
}

static int __init zb_init(void)
{
	if (!pm_power_off) {
		pr_err("zenbook_psci_poweroff: no PSCI pm_power_off\n");
		return -ENODEV;
	}
	/* FIRMWARE+1 = UEFI, FIRMWARE+2 = PSCI hibernate (if SYSTEM_OFF2) */
	zb_off = register_sys_off_handler(SYS_OFF_MODE_POWER_OFF,
					  SYS_OFF_PRIO_FIRMWARE + 3,
					  zb_psci_power_off, NULL);
	if (IS_ERR(zb_off)) {
		pr_err("zenbook_psci_poweroff: register failed: %ld\n", PTR_ERR(zb_off));
		return PTR_ERR(zb_off);
	}
	pr_info("zenbook_psci_poweroff: power-off now uses PSCI SYSTEM_OFF directly\n");
	return 0;
}

static void __exit zb_exit(void)
{
	unregister_sys_off_handler(zb_off);
	pr_info("zenbook_psci_poweroff: unloaded, power-off back to UEFI first\n");
}

module_init(zb_init);
module_exit(zb_exit);
MODULE_DESCRIPTION("Test: power off via PSCI SYSTEM_OFF, skipping UEFI ResetSystem (Zenbook A14)");
MODULE_LICENSE("GPL");
