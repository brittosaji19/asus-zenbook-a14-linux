// SPDX-License-Identifier: GPL-2.0-only
/*
 * ASUS Zenbook A14 (UX3407QA): apply the WSA884x V/I sense feedback device tree overlay at
 * runtime, before the SoundWire master and the sound card bind (loaded via modprobe softdep).
 *
 * On this Fedora setup the boot DTB is embedded in vmlinuz (systemd-stub .dtbauto), so the
 * boot DTB is not edited. The overlay:
 *  - gives both WSA884x amplifiers a second DAI (#sound-dai-cells = <1>, V/I capture),
 *  - sets per-port block packing for SoundWire master ports 10/11 (amplifier VISENSE),
 *  - adds the "WSA VI Capture" dai link (WSA_CODEC_DMA_TX_0 <- wsa_macro AIF_VI).
 *
 * All or nothing: the overlay is only applied while neither the SoundWire master
 * (soundwire@6b10000) nor the sound card is bound, with both device locks held, so a probe
 * cannot see a half-changed tree. Otherwise nothing is changed and the stock behaviour
 * (with the kernel's speaker volume limits) stays. The module always loads successfully so
 * it never blocks the audio drivers.
 */
#include <linux/device.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/of_platform.h>
#include <linux/platform_device.h>

#include "wsa_vi_dtbo.h"

#define SWR0_PATH	"/soc@0/soundwire@6b10000"
#define SOUND_PATH	"/sound"
#define VI_LINK_PATH	"/sound/wsa-vi-dai-link"

static struct platform_device *get_pdev(const char *path)
{
	struct device_node *np = of_find_node_by_path(path);
	struct platform_device *pdev;

	if (!np)
		return NULL;
	pdev = of_find_device_by_node(np);
	of_node_put(np);
	return pdev;
}

static int __init zenbook_sp_overlay_init(void)
{
	struct platform_device *swr0, *sound;
	struct device_node *np;
	int ovcs_id = 0, ret;

	if (!of_machine_is_compatible("asus,zenbook-a14-ux3407qa")) {
		pr_info("zenbook_sp_overlay: not an ASUS Zenbook A14 UX3407QA, nothing to do\n");
		return 0;
	}

	np = of_find_node_by_path(VI_LINK_PATH);
	if (np) {
		of_node_put(np);
		pr_info("zenbook_sp_overlay: V/I feedback overlay already present\n");
		return 0;
	}

	swr0 = get_pdev(SWR0_PATH);
	sound = get_pdev(SOUND_PATH);
	if (!swr0 || !sound) {
		pr_err("zenbook_sp_overlay: %s or %s device not found, not applying\n",
		       SWR0_PATH, SOUND_PATH);
		goto out_put;
	}

	device_lock(&swr0->dev);
	device_lock(&sound->dev);

	if (swr0->dev.driver || sound->dev.driver) {
		pr_err("zenbook_sp_overlay: too late (%s%s already bound), not applying: speaker volume limits stay\n",
		       swr0->dev.driver ? "SoundWire master " : "",
		       sound->dev.driver ? "sound card" : "");
	} else {
		ret = of_overlay_fdt_apply(wsa_vi_dtbo, sizeof(wsa_vi_dtbo), &ovcs_id, NULL);
		if (ret)
			pr_err("zenbook_sp_overlay: applying the V/I feedback overlay failed (%d)\n", ret);
		else
			pr_info("zenbook_sp_overlay: WSA V/I feedback overlay applied (changeset %d)\n",
				ovcs_id);
	}

	device_unlock(&sound->dev);
	device_unlock(&swr0->dev);

out_put:
	if (sound)
		put_device(&sound->dev);
	if (swr0)
		put_device(&swr0->dev);
	return 0;
}
module_init(zenbook_sp_overlay_init);
/* no module_exit: the overlay is permanent until reboot, the module cannot be unloaded */

MODULE_DESCRIPTION("ASUS Zenbook A14 WSA884x V/I feedback device tree overlay");
MODULE_LICENSE("GPL");
