#ifndef RT_MODEL_H
#define RT_MODEL_H

#include <string.h>
#include "rt_fixed.h"

/* The types of vehicle.
 *
 * A type is a row of numbers: its body, its engines, its air, what it survives,
 * what its guidance may use and where a seed starts it. Nothing else in the
 * engine has a vehicle's number in it, so another type is another row.
 *
 * Every one of them can hover: at its least throttle and with no fuel left it
 * weighs more than it pushes. The guidance burns all the way down and never
 * coasts, and one that could not hover would go up again. */

#define RT_ENGINES      9               /* at most */

typedef struct {
    const char *name, *says;

    /* the engines: how many, and where from the axis, across and away */
    int   engines;
    rt_fx place[RT_ENGINES][2];
    rt_fx thrust;                       /* N, of one, flat out */
    rt_fx exhaust;                      /* m/s */
    rt_fx throttle_least, throttle_slew;    /* of full thrust, and a second */
    rt_fx gimbal_most, gimbal_slew;

    /* the body: kg and m; the feet from the axis and below the engines */
    rt_fx dry, fuel_most;
    rt_fx length, radius, foot_out, foot_down;
    rt_fx com_dry, com_fuel;            /* above the engines */
    rt_fx inertia_dry, inertia_fuel;    /* about its own centre, and a kg of fuel */
    rt_fx inertia_roll, roll_most;      /* about the axis, and the roll thrusters */

    /* the air: half of drag coefficient x area along the axis; lift of a slender
     * body, by airspeed; drag of its side, by side speed; and the centre of
     * pressure above the mass */
    rt_fx along, across, broad, arm, damp;

    /* what it survives */
    rt_fx safe_down, safe_side, safe_tilt, safe_rate;

    /* what the plan is allowed, which leaves something to correct with */
    rt_fx plan_least, plan_most;        /* of full thrust */
    rt_fx plan_down, plan_above;        /* arriving at this speed, this far up */
    rt_fx tilt, tilt_extra;             /* and when it falls short of the pad */
    rt_fx tilt_end, tilt_wind;          /* at the end, and to lean on the wind with */
    rt_fx tilt_rate, tilt_rate_extra;

    /* how it answers: how far ahead the plan is read for the throttle and for
     * the attitude, the rate taken from the plan, the gains of the controller
     * (1/s, attitude to rate and rate to acceleration), the most rate, and the
     * least arm that is control at all, N m a radian */
    rt_fx lead_thrust, lead_turn, turn_most;
    rt_fx gain_turn, gain_rate, rate_most, arm_least;
    rt_fx feel_least;                   /* N a m/s; less says nothing of wind */

    /* the last of it: how long before the end it begins, m/s a metre, the gain on that, radians a m/s and a metre */
    rt_fx final_time, final_fall, final_lift, final_drift, final_offset;
    rt_fx final_lean, final_tilt;

    /* where a seed starts it: the height; the speed, and 1 m/s more for so many
     * metres over another height; the side, one over so much of the height; and
     * the rest */
    rt_fx height_least, height_most, speed_least, speed_from;
    int   speed_per, side;
    rt_fx drift, lean, fuel_least, fuel_likely, wind;
} rt_model;

static const rt_model rt_models[] = {
    {
        .name = "booster", .says = "a first stage coming home, three engines in a row",
        .engines = 3, .place = { { -RT_Q(105, 100), 0 }, { 0, 0 }, { RT_Q(105, 100), 0 } },
        .thrust = RT_I(240000), .exhaust = RT_I(2844),
        .throttle_least = RT_ONE / 4, .throttle_slew = RT_ONE,
        .gimbal_most = RT_DEG(10), .gimbal_slew = RT_DEG(30),
        .dry = RT_I(24000), .fuel_most = RT_I(8000),
        .length = RT_I(32), .radius = RT_Q(175, 100),
        .foot_out = RT_I(6), .foot_down = RT_Q(15, 10),
        .com_dry = RT_Q(115, 10), .com_fuel = RT_I(8),
        .inertia_dry = RT_I(1400000), .inertia_fuel = RT_I(3),
        .inertia_roll = RT_I(60000), .roll_most = RT_I(20000),
        .along = RT_Q(48, 10), .across = RT_I(8), .broad = RT_I(20),
        .arm = RT_I(2), .damp = RT_I(1300),
        .safe_down = RT_I(4), .safe_side = RT_I(2),
        .safe_tilt = RT_DEG(8), .safe_rate = RT_DEG(10),
        .plan_least = RT_Q(27, 100), .plan_most = RT_Q(92, 100),
        .plan_down = RT_Q(15, 10), .plan_above = RT_I(2),
        .tilt = RT_DEG(18), .tilt_extra = RT_DEG(6),
        .tilt_end = RT_Q(26180, 1000000), .tilt_wind = RT_DEG(4),
        .tilt_rate = RT_Q(22689, 1000000), .tilt_rate_extra = RT_DEG(2),
        .lead_thrust = RT_Q(40, 100), .lead_turn = RT_Q(50, 100), .turn_most = RT_DEG(6),
        .gain_turn = RT_Q(14, 10), .gain_rate = RT_I(4), .rate_most = RT_DEG(25),
        .arm_least = RT_I(100000), .feel_least = RT_I(160),
        .final_time = RT_ONE, .final_fall = RT_Q(6, 10), .final_lift = RT_I(2),
        .final_drift = RT_Q(5, 100), .final_offset = RT_Q(5, 1000),
        .final_lean = RT_DEG(4), .final_tilt = RT_DEG(7),
        .height_least = RT_I(1200), .height_most = RT_I(2600),
        .speed_least = RT_I(70), .speed_from = RT_I(600), .speed_per = 20, .side = 7,
        .drift = RT_I(20), .lean = RT_DEG(6),
        .fuel_least = RT_I(4500), .fuel_likely = RT_I(7500), .wind = RT_I(12)
    },
    {
        .name = "hopper", .says = "a test article, small and nimble, one engine",
        .engines = 1,
        .thrust = RT_I(32000), .exhaust = RT_I(2600),
        .throttle_least = RT_ONE / 5, .throttle_slew = 2 * RT_ONE,
        .gimbal_most = RT_DEG(12), .gimbal_slew = RT_DEG(60),
        .dry = RT_I(1200), .fuel_most = RT_I(600),
        .length = RT_I(9), .radius = RT_Q(6, 10),
        .foot_out = RT_Q(22, 10), .foot_down = RT_Q(6, 10),
        .com_dry = RT_Q(36, 10), .com_fuel = RT_Q(26, 10),
        .inertia_dry = RT_I(6000), .inertia_fuel = RT_Q(3, 10),
        .inertia_roll = RT_I(300), .roll_most = RT_I(400),
        .along = RT_Q(45, 100), .across = RT_Q(8, 10), .broad = RT_I(2),
        .arm = RT_Q(6, 10), .damp = RT_I(10),
        .safe_down = RT_I(3), .safe_side = RT_Q(15, 10),
        .safe_tilt = RT_DEG(10), .safe_rate = RT_DEG(15),
        .plan_least = RT_Q(22, 100), .plan_most = RT_Q(90, 100),
        .plan_down = RT_Q(12, 10), .plan_above = RT_ONE,
        .tilt = RT_DEG(20), .tilt_extra = RT_DEG(8),
        .tilt_end = RT_Q(34907, 1000000), .tilt_wind = RT_DEG(6),
        .tilt_rate = RT_DEG(3), .tilt_rate_extra = RT_DEG(3),
        .lead_thrust = RT_Q(25, 100), .lead_turn = RT_Q(25, 100), .turn_most = RT_DEG(12),
        .gain_turn = RT_Q(22, 10), .gain_rate = RT_I(6), .rate_most = RT_DEG(40),
        .arm_least = RT_I(1500), .feel_least = RT_I(10),
        .final_time = RT_Q(85, 100), .final_fall = RT_Q(6, 10), .final_lift = RT_Q(25, 10),
        .final_drift = RT_Q(12, 100), .final_offset = RT_Q(10, 1000),
        .final_lean = RT_DEG(7), .final_tilt = RT_DEG(9),
        .height_least = RT_I(400), .height_most = RT_I(1000),
        .speed_least = RT_I(30), .speed_from = RT_I(200), .speed_per = 25, .side = 6,
        .drift = RT_I(10), .lean = RT_DEG(6),
        .fuel_least = RT_I(250), .fuel_likely = RT_I(550), .wind = RT_I(8)
    },
    {
        .name = "heavy", .says = "the booster half as big again, five engines, slower to turn",
        .engines = 5, .place = { { -RT_Q(21, 10), 0 }, { 0, 0 }, { RT_Q(21, 10), 0 },
                                 { 0, -RT_Q(21, 10) }, { 0, RT_Q(21, 10) } },
        .thrust = RT_I(400000), .exhaust = RT_I(3100),
        .throttle_least = RT_ONE / 4, .throttle_slew = RT_ONE,
        .gimbal_most = RT_DEG(10), .gimbal_slew = RT_DEG(30),
        .dry = RT_I(65000), .fuel_most = RT_I(22000),
        .length = RT_I(44), .radius = RT_Q(32, 10),
        .foot_out = RT_Q(84, 10), .foot_down = RT_Q(21, 10),
        .com_dry = RT_I(16), .com_fuel = RT_Q(112, 10),
        .inertia_dry = RT_I(7500000), .inertia_fuel = RT_I(6),
        .inertia_roll = RT_I(330000), .roll_most = RT_I(77000),
        .along = RT_Q(94, 10), .across = RT_I(16), .broad = RT_I(40),
        .arm = RT_Q(28, 10), .damp = RT_I(5000),
        .safe_down = RT_I(4), .safe_side = RT_I(2),
        .safe_tilt = RT_DEG(8), .safe_rate = RT_DEG(9),
        .plan_least = RT_Q(27, 100), .plan_most = RT_Q(92, 100),
        .plan_down = RT_Q(16, 10), .plan_above = RT_I(3),
        .tilt = RT_DEG(15), .tilt_extra = RT_DEG(6),
        .tilt_end = RT_Q(26180, 1000000), .tilt_wind = RT_DEG(4),
        .tilt_rate = RT_Q(15708, 1000000), .tilt_rate_extra = RT_Q(29671, 1000000),
        .lead_thrust = RT_Q(47, 100), .lead_turn = RT_Q(50, 100), .turn_most = RT_DEG(5),
        .gain_turn = RT_Q(15, 10), .gain_rate = RT_I(4), .rate_most = RT_DEG(21),
        .arm_least = RT_I(384000), .feel_least = RT_I(370),
        .final_time = RT_Q(118, 100), .final_fall = RT_Q(5, 10), .final_lift = RT_Q(17, 10),
        .final_drift = RT_Q(5, 100), .final_offset = RT_Q(36, 10000),
        .final_lean = RT_DEG(5), .final_tilt = RT_DEG(7),
        .height_least = RT_I(1700), .height_most = RT_I(3400),
        .speed_least = RT_I(80), .speed_from = RT_I(840), .speed_per = 24, .side = 10,
        .drift = RT_I(20), .lean = RT_DEG(5),
        .fuel_least = RT_I(12500), .fuel_likely = RT_I(20500), .wind = RT_I(12)
    },
    {
        .name = "lander", .says = "squat, wide and draggy, four engines in a square",
        .engines = 4, .place = { { -RT_Q(65, 100), -RT_Q(65, 100) }, { RT_Q(65, 100), -RT_Q(65, 100) },
                                 { -RT_Q(65, 100), RT_Q(65, 100) }, { RT_Q(65, 100), RT_Q(65, 100) } },
        .thrust = RT_I(60000), .exhaust = RT_I(3000),
        .throttle_least = RT_ONE / 5, .throttle_slew = RT_Q(15, 10),
        .gimbal_most = RT_DEG(12), .gimbal_slew = RT_DEG(40),
        .dry = RT_I(9000), .fuel_most = RT_I(5000),
        .length = RT_I(7), .radius = RT_Q(26, 10),
        .foot_out = RT_I(5), .foot_down = RT_Q(12, 10),
        .com_dry = RT_Q(26, 10), .com_fuel = RT_Q(22, 10),
        .inertia_dry = RT_I(60000), .inertia_fuel = RT_I(2),
        .inertia_roll = RT_I(40000), .roll_most = RT_I(4000),
        .along = RT_I(13), .across = RT_Q(25, 10), .broad = RT_I(12),
        .arm = RT_Q(3, 10), .damp = RT_I(20),
        .safe_down = RT_Q(35, 10), .safe_side = RT_I(2),
        .safe_tilt = RT_DEG(10), .safe_rate = RT_DEG(12),
        .plan_least = RT_Q(22, 100), .plan_most = RT_Q(92, 100),
        .plan_down = RT_Q(15, 10), .plan_above = RT_Q(15, 10),
        .tilt = RT_DEG(20), .tilt_extra = RT_DEG(6),
        .tilt_end = RT_Q(34907, 1000000), .tilt_wind = RT_DEG(5),
        .tilt_rate = RT_DEG(2), .tilt_rate_extra = RT_DEG(2),
        .lead_thrust = RT_Q(30, 100), .lead_turn = RT_Q(33, 100), .turn_most = RT_DEG(9),
        .gain_turn = RT_Q(18, 10), .gain_rate = RT_I(5), .rate_most = RT_DEG(30),
        .arm_least = RT_I(10000), .feel_least = RT_I(40),
        .final_time = RT_ONE, .final_fall = RT_Q(6, 10), .final_lift = RT_Q(22, 10),
        .final_drift = RT_Q(6, 100), .final_offset = RT_Q(6, 1000),
        .final_lean = RT_DEG(4), .final_tilt = RT_DEG(8),
        .height_least = RT_I(600), .height_most = RT_I(1600),
        .speed_least = RT_I(40), .speed_from = RT_I(300), .speed_per = 25, .side = 6,
        .drift = RT_I(15), .lean = RT_DEG(8),
        .fuel_least = RT_I(2000), .fuel_likely = RT_I(4500), .wind = RT_I(10)
    },
};

#define RT_MODELS (int)(sizeof rt_models / sizeof *rt_models)

static const rt_model *rt_model_named(const char *name, size_t length) {
    int i;
    for (i = 0; i < RT_MODELS; i++)
        if (strlen(rt_models[i].name) == length && !memcmp(rt_models[i].name, name, length))
            return rt_models + i;
    return NULL;
}

#endif
