#ifndef RT_AIR_H
#define RT_AIR_H

#include "rt_fixed.h"

/* What the vehicle and the guidance both know about the world. */

#define RT_G            RT_Q(980665, 100000)

/* Air density, kg/m^3: 1.225 at the pad and below it, e-folding in 8500 m. */
static inline rt_fx rt_density(rt_fx z) {
    return rt_mul(RT_Q(1225, 1000), rt_exp(-rt_max(z, 0) / 8500));
}

#endif
