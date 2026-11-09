#!/usr/bin/env python3
"""Decode the safety-relevant speaker protection values from extracted ACDB params.

Usage: sp_key_values.py <sp_params.json> [<other sp_params.json> ...]   (prints a comparison)

Layouts (legacy SPv5 PIDs mapped onto AudioReach sp_rx.h / sp_vi.h):
  VI 0x080011F6 static cfg: 11 x u32
  VI 0x08001535 TH_VI dynamic: num_ch, per ch 32 B (<iIihhhHHhHHHh), then per ch 20 B cali
  VI 0x08001510 max rated temp: num_ch, q6 temps
  RX 0x08001532 dynamic cfg: 120 B notch filter, 41 x i32 header, n x 40 B th_ctrl, n x 312 B ex_ctrl
"""
import json
import struct
import sys

RX, VI = 0x411A, 0x4121
DYN_HDR = ('link_all_channels_gain temp_control_mthd temp_nominal_q6 temp_min_q6 temp_max_q6 '
           'temp_max_chg_sec_q6 temp_smoothing_factor_q31 max_attenuation_db_q7 '
           'attack_gain_smoothing_factor release_gain_smoothing_factor temp_dead_zone_q6 '
           'dead_zone_scaling_q15 clip_time_out_ms vbat_time_out_ms link_all_channels_ex_gain '
           'max_release_time_ms dyn_proc_type dyn_proc_fc_q20 dyn_proc_Q_q24 dyn_proc_threshold_dBq23 '
           'dyn_proc_ratio_q24 dyn_proc_makeup_gain_q27 dyn_proc_attack_time_ms dyn_proc_release_time_ms '
           'dyn_proc_auto_release_flag lfsn_type lfsn_fc_q20 lfsn_Q_q24 lfsn_min_gain_q27 '
           'lfsn_attack_time_ms lfsn_release_time_ms lfsn_auto_release_flag exc_ctrl_attack_time_ms '
           'exc_ctrl_release_time_ms exc_ctrl_auto_release_flag exc_ctrl_min_gain_q27 '
           'pow_lim_enable_flag limiter_attack_time_ms limiter_release_time_ms '
           'limiter_auto_release_flag num_ch').split()
TH_CTRL = ('pi_scale_u16q18 rx_scale_u16q16 r_spk_coil_q8 v_full_scale_q10 thermal_resistance_q6 '
           'thermal_time_constant_low_q10 thermal_time_constant_high_q10 temp_tgt_q6 '
           'pi_ctrl_prop_value_q12 pi_ctrl_intg_value_q12').split()
EX_CTRL = ('amp_gain_q24 ptone_excursion_mm_q27 dc_excursion_mm_q27 max_excursion_mm_q27 '
           'max_amplitude_q27 max_power_W_q27 trace_resistance_rx_q24 exc_model_tuning_factor_q27 '
           'Re_ohm_q24 Bl_q24 Mms_gram_q24 Rms_KgSec_q24 Kms_Nmm_q24 Qms_q24 Fres_Hz_q20 '
           'dc_sensitivity_Vmm_q24').split()


def q(v, n):
    return v / float(1 << n)


def scale(name, v):
    for part in reversed(name.split('_')):
        for pre in ('u16q', 'dBq', 'q'):
            if part.startswith(pre) and part[len(pre):].isdigit():
                return q(v, int(part[len(pre):]))
    return v


def decode(path):
    p = {(e['iid'], e['pid']): bytes.fromhex(e['data']) for e in json.load(open(path))}
    out = {}
    # VI static
    vs = struct.unpack('<11I', p[(VI, 0x080011F6)])
    out['vi.num_speakers'], out['vi.sampling_rate'], out['vi.fpilot_Hz'] = vs[0], vs[1], vs[2]
    # TH VI dynamic (per speaker)
    b = p[(VI, 0x08001535)]
    n, = struct.unpack_from('<I', b, 0)
    o = 4
    for ch in range(n):
        f = struct.unpack_from('<iIihhhHHhHHHh', b, o); o += 32
        out[f'vi.r0_safe_ohm[{ch}]'] = q(f[0], 24)
        out[f'vi.r_coil_typ_ohm[{ch}]'] = q(f[3], 8)
        out[f'vi.v_full_scale_V[{ch}]'] = q(f[5], 10)
        out[f'vi.t0_safe_C[{ch}]'] = q(f[8], 6)
    b = p[(VI, 0x08001510)]
    n, = struct.unpack_from('<I', b, 0)
    for ch, t in enumerate(struct.unpack_from(f'<{n}i', b, 4)):
        out[f'vi.max_rated_temp_C[{ch}]'] = q(t, 6)
    # RX dynamic
    b = p[(RX, 0x08001532)]
    o = 120
    hdr = dict(zip(DYN_HDR, struct.unpack_from(f'<{len(DYN_HDR)}i', b, o))); o += 4 * len(DYN_HDR)
    out['rx.max_attenuation_dB'] = scale('max_attenuation_db_q7', hdr['max_attenuation_db_q7'])
    out['rx.link_all_channels_gain'] = hdr['link_all_channels_gain']
    out['rx.pow_lim_enable_flag'] = hdr['pow_lim_enable_flag']
    n = hdr['num_ch']
    out['rx.num_ch'] = n
    for ch in range(n):
        f = dict(zip(TH_CTRL, struct.unpack_from(f'<{len(TH_CTRL)}i', b, o)))
        out[f'rx.temp_tgt_C[{ch}] @off{o + 28}'] = scale('temp_tgt_q6', f['temp_tgt_q6'])
        out[f'rx.thermal_resistance_C_per_W[{ch}]'] = scale('thermal_resistance_q6', f['thermal_resistance_q6'])
        out[f'rx.th_tau_low_s[{ch}]'] = scale('x_q10', f['thermal_time_constant_low_q10'])
        out[f'rx.th_tau_high_s[{ch}]'] = scale('x_q10', f['thermal_time_constant_high_q10'])
        out[f'rx.r_spk_coil_ohm[{ch}]'] = scale('x_q8', f['r_spk_coil_q8'])
        out[f'rx.v_full_scale_V[{ch}]'] = scale('x_q10', f['v_full_scale_q10'])
        o += 40
    for ch in range(n):
        f = dict(zip(EX_CTRL, struct.unpack_from(f'<{len(EX_CTRL)}i', b, o)))
        out[f'rx.xmax_mm[{ch}] @off{o + 12}'] = scale('max_excursion_mm_q27', f['max_excursion_mm_q27'])
        out[f'rx.max_power_W[{ch}]'] = scale('max_power_W_q27', f['max_power_W_q27'])
        out[f'rx.Re_ohm[{ch}]'] = scale('Re_ohm_q24', f['Re_ohm_q24'])
        out[f'rx.Bl[{ch}]'] = scale('Bl_q24', f['Bl_q24'])
        out[f'rx.Fres_Hz[{ch}]'] = scale('Fres_Hz_q20', f['Fres_Hz_q20'])
        out[f'rx.amp_gain[{ch}]'] = scale('amp_gain_q24', f['amp_gain_q24'])
        o += 64 + 2 * 124
    assert o == len(b), (o, len(b))
    return out


def main():
    cols = [decode(a) for a in sys.argv[1:]]
    keys = list(cols[0])
    print(f"{'parameter':44s}" + ''.join(f'{"file" + str(i + 1):>14s}' for i in range(len(cols))))
    for k in keys:
        vals = [c.get(k) for c in cols]
        mark = '' if len(set(map(str, vals))) == 1 else '   <-- differs'
        print(f'{k:44s}' + ''.join(f'{v:14.4f}' if isinstance(v, float) else f'{str(v):>14s}' for v in vals) + mark)


if __name__ == '__main__':
    main()
