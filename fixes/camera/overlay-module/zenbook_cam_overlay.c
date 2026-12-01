// SPDX-License-Identifier: GPL-2.0-only
/*
 * ASUS Zenbook A14 (UX3407QA, X1P42100): add the front RGB camera (OV02C10 on CCI1/CSIPHY4)
 * to the live device tree: CCI1, CAMSS, PM8010/PM8550 camera LDOs and the sensor. The camera
 * clock controller comes from the base tree (7.3 and later). New nodes only, so the devices are
 * created when the overlay is applied and their drivers bind afterwards. Unloading the module
 * removes the overlay (and the devices) again.
 */
#include <linux/module.h>
#include <linux/of.h>

#include "camera_dtbo.h"

static int ovcs_id;

static int __init zenbook_cam_overlay_init(void)
{
	struct device_node *np;
	int ret;

	if (!of_machine_is_compatible("asus,zenbook-a14-ux3407qa")) {
		pr_info("zenbook_cam_overlay: not an ASUS Zenbook A14 UX3407QA\n");
		return -ENODEV;
	}

	/* the overlay uses the camera clock controller of the 7.3+ base tree (&camcc) */
	np = of_find_node_by_path("/soc@0/clock-controller@ade0000");
	if (!np) {
		pr_err("zenbook_cam_overlay: no camcc node in the device tree (needs kernel 7.3 or later)\n");
		return -ENODEV;
	}
	of_node_put(np);

	np = of_find_node_by_path("/soc@0/isp@acb7000");
	if (!np)
		np = of_find_node_by_path("/soc@0/cci@ac16000");
	if (np) {
		of_node_put(np);
		pr_err("zenbook_cam_overlay: camera nodes already present in the device tree\n");
		return -EEXIST;
	}

	ret = of_overlay_fdt_apply(camera_dtbo, sizeof(camera_dtbo), &ovcs_id, NULL);
	if (ret) {
		pr_err("zenbook_cam_overlay: applying the camera overlay failed (%d)\n", ret);
		return ret;
	}
	pr_info("zenbook_cam_overlay: camera overlay applied (changeset %d)\n", ovcs_id);
	return 0;
}
module_init(zenbook_cam_overlay_init);

static void __exit zenbook_cam_overlay_exit(void)
{
	int ret = of_overlay_remove(&ovcs_id);

	if (ret)
		pr_err("zenbook_cam_overlay: removing the camera overlay failed (%d)\n", ret);
	else
		pr_info("zenbook_cam_overlay: camera overlay removed\n");
}
module_exit(zenbook_cam_overlay_exit);

MODULE_DESCRIPTION("ASUS Zenbook A14 front camera device tree overlay");
MODULE_LICENSE("GPL");
