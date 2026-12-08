#!/bin/sh
# Read-only: print the msm DP link state (rate, lanes, bpp, mode) and the MDP core clock.
for f in /sys/kernel/debug/dri/*/*/dp_debug; do
	echo "== $f"
	cat "$f"
done
for c in disp_cc_mdss_mdp_clk disp_cc_mdss_mdp_clk_src; do
	[ -r /sys/kernel/debug/clk/$c/clk_rate ] && echo "$c: $(cat /sys/kernel/debug/clk/$c/clk_rate)"
done
