//! Monte Carlo propagation of distributions (JCGM 101) to check the linear result.
//! See `docs/monte-carlo.md`.
#![expect(
    clippy::cast_precision_loss,
    clippy::indexing_slicing,
    clippy::needless_for_each,
    reason = "lint standard v1 baseline: refactory clears it"
)]
#![cfg_attr(
    test,
    expect(
        clippy::cognitive_complexity,
        clippy::too_many_lines,
        reason = "lint standard v1 baseline: refactory clears it"
    )
)]
use alloc::{vec, vec::Vec};

use crate::uncertain::{Uncertain, cholesky, covariance_matrix};

/// Summary of a Monte Carlo propagation of one output quantity.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct McResult {
    /// Number of output samples.
    pub samples: usize,
    /// Sample mean of the output.
    pub mean: f64,
    /// Sample standard deviation of the output (divisor `samples - 1`).
    pub std_dev: f64,
    /// The 2.5 % quantile of the output (sorted sample of rank `ceil(0.025 * samples)`).
    pub low: f64,
    /// The 97.5 % quantile of the output (sorted sample of rank `ceil(0.975 * samples)`).
    pub high: f64,
}

impl McResult {
    /// Returns whether the linear standard deviation of `linear` agrees with the
    /// Monte Carlo standard deviation: `|linear - mc| <= rel_tol * mc`.
    /// A NaN on either side gives `false`.
    ///
    /// # Usage
    /// Use this after [`monte_carlo`] to check the linear approximation for the
    /// same output quantity. `linear` and this result must use the same units.
    /// Choose a finite, nonnegative, dimensionless `rel_tol`; it is a fraction,
    /// not a percentage, and is relative to the Monte Carlo standard deviation.
    /// Zero tolerance requires exact agreement; a zero Monte Carlo standard
    /// deviation requires a zero linear standard deviation. NaN tolerance gives
    /// `false`. The nominal value must also lie within `rel_tol` times the Monte Carlo
    /// standard deviation of the Monte Carlo mean. Compare quantiles separately.
    ///
    /// # Examples
    /// ```
    /// use ricemath_uncertain::{McResult, Uncertain, monte_carlo};
    ///
    /// let length = Uncertain::new(2.0, 0.3).unwrap(); // metres
    /// let linear = 3.0 * &length;
    /// let mc: McResult = monte_carlo(&[length], |v| 3.0 * v[0], 200_000, 20261129);
    /// assert!(mc.agrees_with(&linear, 0.02));
    /// ```
    ///
    /// # See also
    /// - [`monte_carlo`]: generate the sampled output summary.
    /// - [`Uncertain::std_dev`]: obtain the linear standard deviation directly.
    #[must_use]
    pub fn agrees_with(&self, linear: &Uncertain, rel_tol: f64) -> bool {
        (linear.std_dev() - self.std_dev).abs() <= rel_tol * self.std_dev
            && (linear.nominal() - self.mean).abs() <= rel_tol * self.std_dev
    }
}

/// Propagates `inputs` through `f` with `samples` Monte Carlo draws.
///
/// The inputs are drawn as a multivariate normal with their nominal values as
/// mean and their covariance matrix, through its Cholesky factor. The generator
/// is xoshiro256** seeded by splitmix64 from `seed`, with Box-Muller normals
/// through `libm`: the same `seed` gives bit-identical results on every platform.
/// If the covariance matrix cannot be factored (for example a NaN or infinite
/// standard deviation) or `samples` is zero, all fields except `samples` are NaN.
///
/// # Usage
/// Enable feature `mc` to check linear propagation for a nonlinear `f`; use
/// [`Uncertain`] arithmetic alone when the linear approximation is sufficient.
/// `inputs` contain normal means and standard deviations in consistent units;
/// `f` receives `f64` draws in input order and returns the output in its own units.
/// Supply finite input values and a factorable covariance matrix. Use at least
/// two samples for a sample standard deviation; an empty input slice is allowed.
/// Any `u64` seed is valid. Normal draws are unbounded: ensure `f` handles their
/// domain, especially division near zero. This API has no `f32` variant.
///
/// # Errors
/// Returns a summary with NaN in every numeric field except `samples` if
/// `samples == 0` or the input covariance matrix cannot be factored (including
/// nonfinite entries or a matrix rejected as not positive semidefinite).
/// With one sample, `std_dev` is NaN because its divisor is zero. Nonfinite
/// outputs from `f` can also produce nonfinite summary fields; no error is returned.
///
/// # Examples
/// ```
/// use ricemath_uncertain::{Uncertain, monte_carlo};
///
/// let length = Uncertain::new(2.0, 0.3).unwrap(); // metres
/// let linear = 3.0 * &length;
/// let mc = monte_carlo(&[length], |v| 3.0 * v[0], 200_000, 20261129);
/// assert_eq!(mc.samples, 200_000);
/// assert!(mc.agrees_with(&linear, 0.02));
/// ```
///
/// # See also
/// - [`McResult::agrees_with`]: compare sampled and linear standard deviations.
/// - [`crate::correlated_values`]: construct inputs with a given covariance matrix.
/// - [`covariance_matrix`]: inspect the input covariances used for sampling.
pub fn monte_carlo(
    inputs: &[Uncertain],
    f: impl Fn(&[f64]) -> f64,
    samples: usize,
    seed: u64,
) -> McResult {
    let mut result = McResult {
        samples,
        mean: f64::NAN,
        std_dev: f64::NAN,
        low: f64::NAN,
        high: f64::NAN,
    };
    let Ok(lower) = cholesky(&covariance_matrix(inputs)) else {
        return result;
    };
    if samples == 0 {
        return result;
    }
    let mut rng = Rng::new(seed);
    let (mut z, mut x) = (vec![0.0; inputs.len()], vec![0.0; inputs.len()]);
    let mut ys = Vec::with_capacity(samples);
    for _ in 0..samples {
        z.iter_mut().for_each(|zi| *zi = rng.normal());
        for (i, xi) in x.iter_mut().enumerate() {
            let offset: f64 = lower[i][..=i].iter().zip(&z).map(|(l, z)| l * z).sum();
            *xi = inputs[i].nominal() + offset;
        }
        ys.push(f(&x));
    }
    let m = samples as f64;
    result.mean = ys.iter().sum::<f64>() / m;
    let squares: f64 = ys
        .iter()
        .map(|y| (y - result.mean) * (y - result.mean))
        .sum();
    result.std_dev = crate::math::sqrt(squares / (m - 1.0));
    ys.sort_unstable_by(f64::total_cmp);
    result.low = ys[rank(samples, 25)];
    result.high = ys[rank(samples, 975)];
    result
}

/// Zero-based index of the sample of rank `ceil(per_mille / 1000 * samples)`.
fn rank(samples: usize, per_mille: u128) -> usize {
    let rank = (samples as u128 * per_mille).div_ceil(1000);
    (rank as usize).clamp(1, samples) - 1
}

/// xoshiro256** generator state, seeded by splitmix64.
struct Rng {
    s: [u64; 4],
    spare: Option<f64>,
}

impl Rng {
    fn new(seed: u64) -> Self {
        let mut state = seed;
        let mut splitmix64 = || {
            state = state.wrapping_add(0x9E37_79B9_7F4A_7C15);
            let mut z = state;
            z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
            z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
            z ^ (z >> 31)
        };
        Self {
            s: [splitmix64(), splitmix64(), splitmix64(), splitmix64()],
            spare: None,
        }
    }

    fn next_u64(&mut self) -> u64 {
        let s = &mut self.s;
        let result = s[1].wrapping_mul(5).rotate_left(7).wrapping_mul(9);
        let t = s[1] << 17;
        s[2] ^= s[0];
        s[3] ^= s[1];
        s[1] ^= s[2];
        s[0] ^= s[3];
        s[2] ^= t;
        s[3] = s[3].rotate_left(45);
        result
    }

    /// Uniform in (0, 1], so the logarithm of Box-Muller is finite.
    fn uniform(&mut self) -> f64 {
        ((self.next_u64() >> 11) + 1) as f64 / (1u64 << 53) as f64
    }

    fn normal(&mut self) -> f64 {
        if let Some(z) = self.spare.take() {
            return z;
        }
        let (z0, z1) = crate::math::box_muller(self.uniform(), self.uniform());
        self.spare = Some(z1);
        z0
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use core::cell::Cell;

    #[test]
    fn sparse_state_has_exact_transition_and_output() {
        // Given bits 0, 1, 2, 3 in separate words, the xor operations
        // toggle disjoint bits; 2 * 5 rotated by seven then * 9 is 11520.
        for (initial, output, next) in [
            ([1, 2, 4, 8], 11_520, [11, 7, 262_149, 10_u64 << 45]),
            // Overlapping bits distinguish xor from or at each update.
            ([3, 6, 5, 10], 34_560, [15, 0, 786_438, 12_u64 << 45]),
            ([1, 2, 4, 3], 11_520, [0, 7, 262_149, 1_u64 << 45]),
            ([131_072, 1, 0, 0], 5760, [131_073, 131_073, 0, 1_u64 << 45]),
        ] {
            let mut rng = Rng {
                s: initial,
                spare: None,
            };
            assert_eq!(rng.next_u64(), output);
            assert_eq!(rng.s, next);
        }
    }

    #[test]
    fn uniform_lower_endpoint_and_first_bins_are_exact() {
        // A zero output maps to the smallest allowed uniform, 2^-53.
        let mut zero = Rng {
            s: [0; 4],
            spare: None,
        };
        assert_eq!(
            zero.uniform().to_bits(),
            (1.0 / 9_007_199_254_740_992.0_f64).to_bits()
        );
        // A word-one state outputs 5760, whose top 53 bits are two.
        let mut first = Rng {
            s: [0, 1, 0, 0],
            spare: None,
        };
        assert_eq!(
            first.uniform().to_bits(),
            (3.0 * (1.0 / 9_007_199_254_740_992.0_f64)).to_bits()
        );
    }

    #[test]
    fn normal_consumes_spare_without_advancing_state() {
        let mut rng = Rng {
            s: [1, 2, 4, 8],
            spare: Some(-2.5),
        };
        assert_eq!(rng.normal().to_bits(), (-2.5_f64).to_bits());
        assert_eq!(rng.s, [1, 2, 4, 8]);
        assert!(rng.spare.is_none());
        assert!(rng.normal().is_finite());
        assert!(rng.spare.is_some());
        assert_ne!(rng.s, [1, 2, 4, 8]);
    }

    // Pins of the present stream, captured once from the real code, not reference
    // values or an independent validation route. Exact cases below are separate.
    #[test]
    fn present_stream_bits() {
        {
            let seed = 0u64;
            let expected = [
                11_091_344_671_253_066_420,
                13_793_997_310_169_335_082,
                1_900_383_378_846_508_768,
                7_684_712_102_626_143_532,
                13_521_403_990_117_723_737,
                18_442_103_541_295_991_498,
                7_788_427_924_976_520_344,
                9_881_088_229_871_127_103,
                15_781_505_947_799_885_617,
                16_949_938_600_482_740_797,
                2_108_416_074_180_405_844,
                1_240_209_487_116_192_693,
                1_967_799_970_308_132_508,
                12_079_539_854_699_322_239,
                9_150_657_576_430_337_180,
                5_466_973_851_375_020_728,
            ];
            let mut rng = Rng::new(seed);
            for bits in expected {
                assert_eq!(rng.next_u64(), bits);
            }
            let expected = [
                4_603_590_915_185_536_703,
                4_604_910_569_794_382_537,
                4_592_087_793_236_784_104,
                4_601_176_221_580_626_764,
                4_604_777_467_587_326_086,
                4_607_180_152_915_049_850,
                4_601_277_506_563_390_804,
                4_602_999_969_657_518_178,
                4_605_881_032_996_350_579,
                4_606_451_556_752_543_380,
                4_592_900_420_952_932_144,
                4_589_508_988_972_212_560,
                4_592_351_139_297_181_072,
                4_604_073_432_364_953_820,
                4_602_607_808_957_388_672,
                4_599_010_461_569_639_340,
            ];
            let mut rng = Rng::new(seed);
            for bits in expected {
                assert_eq!(rng.uniform().to_bits(), bits);
            }
            let expected = [
                13_802_657_673_666_815_597,
                13_830_593_125_689_239_460,
                13_834_364_028_456_534_678,
                4_607_483_836_652_131_596,
                4_605_274_506_300_880_118,
                13_786_760_163_545_930_231,
                13_831_817_200_252_420_693,
                13_822_299_119_393_139_398,
                4_602_455_650_286_010_621,
                13_821_955_122_037_873_919,
                4_611_234_209_089_093_534,
                4_605_866_358_390_733_881,
                13_831_414_648_047_989_853,
                13_833_925_667_375_111_709,
                13_823_170_334_330_753_187,
                4_607_786_895_894_984_924,
            ];
            let mut rng = Rng::new(seed);
            for bits in expected {
                assert_eq!(rng.normal().to_bits(), bits);
            }
            // The eight pairs also pin Box-Muller independently of spare reuse.
            let mut rng = Rng::new(seed);
            for pair in expected.chunks_exact(2) {
                let (a, b) = crate::math::box_muller(rng.uniform(), rng.uniform());
                assert_eq!([a.to_bits(), b.to_bits()], [pair[0], pair[1]]);
            }
            let r = monte_carlo(
                &[Uncertain::new(3.0, 2.0).unwrap()],
                |v| 2.0 * v[0] - 1.0,
                16,
                seed,
            );
            assert_eq!(r.samples, 16);
            assert_eq!(
                [r.mean, r.std_dev, r.low, r.high].map(f64::to_bits),
                [
                    4_616_819_066_177_229_073,
                    4_616_652_582_634_672_326,
                    13_835_921_801_444_590_892,
                    4_623_282_062_780_088_271
                ],
            );
        }
        {
            let seed = 18_446_744_073_709_551_615_u64;
            let expected = [
                10_328_197_420_357_168_392,
                14_156_678_507_024_973_869,
                9_357_971_779_955_476_126,
                13_791_585_006_304_312_367,
                10_463_432_026_814_718_762,
                13_498_236_496_097_551_653,
                6_831_296_623_176_769_502,
                14_161_350_843_019_729_634,
                11_558_284_878_126_271_842,
                11_331_410_254_202_166_410,
                4_742_038_592_102_647_401,
                809_304_973_552_138_745,
                8_839_074_049_581_579_390,
                8_873_532_491_084_022_193,
                3_525_529_801_700_352_095,
                14_324_370_401_275_619_504,
            ];
            let mut rng = Rng::new(seed);
            for bits in expected {
                assert_eq!(rng.next_u64(), bits);
            }
            let expected = [
                4_603_218_284_691_935_190,
                4_605_087_660_222_534_705,
                4_602_744_541_703_457_801,
                4_604_909_391_911_635_944,
                4_603_284_317_214_619_541,
                4_604_766_155_334_386_549,
                4_600_342_808_026_476_984,
                4_605_089_941_636_594_644,
                4_603_818_913_333_424_010,
                4_603_708_134_708_461_068,
                4_598_302_516_980_506_162,
                4_586_483_516_141_670_528,
                4_602_303_528_169_450_432,
                4_602_337_178_991_230_162,
                4_596_053_820_684_481_428,
                4_605_169_541_030_274_278,
            ];
            let mut rng = Rng::new(seed);
            for bits in expected {
                assert_eq!(rng.uniform().to_bits(), bits);
            }
            let expected = [
                4_593_149_332_853_897_200,
                13_830_872_347_484_064_271,
                13_804_001_417_468_120_359,
                13_831_297_155_321_305_521,
                13_816_820_485_777_949_732,
                13_830_815_192_814_739_047,
                4_594_800_429_599_691_720,
                13_832_359_605_799_594_877,
                13_828_106_379_849_456_843,
                13_827_277_155_348_923_865,
                4_609_821_776_324_113_347,
                4_601_753_456_843_590_725,
                13_831_475_062_954_817_827,
                4_594_363_404_106_150_380,
                4_599_108_488_990_621_161,
                13_834_130_553_414_772_799,
            ];
            let mut rng = Rng::new(seed);
            for bits in expected {
                assert_eq!(rng.normal().to_bits(), bits);
            }
            // The eight pairs also pin Box-Muller independently of spare reuse.
            let mut rng = Rng::new(seed);
            for pair in expected.chunks_exact(2) {
                let (a, b) = crate::math::box_muller(rng.uniform(), rng.uniform());
                assert_eq!([a.to_bits(), b.to_bits()], [pair[0], pair[1]]);
            }
            let r = monte_carlo(
                &[Uncertain::new(3.0, 2.0).unwrap()],
                |v| 2.0 * v[0] - 1.0,
                16,
                seed,
            );
            assert_eq!(r.samples, 16);
            assert_eq!(
                [r.mean, r.std_dev, r.low, r.high].map(f64::to_bits),
                [
                    4_614_815_221_646_676_151,
                    4_615_061_456_412_364_048,
                    13_835_454_851_361_067_134,
                    4_622_575_846_397_598_178
                ],
            );
        }
    }

    #[test]
    fn agreement_at_and_around_exact_boundary() {
        let mc = McResult {
            samples: 3,
            mean: 0.0,
            std_dev: 2.0,
            low: -2.0,
            high: 2.0,
        };
        // Exact arithmetic: |1 - 2| = |3 - 2| = 0.5 * 2 = 1.
        let below = f64::from_bits(0.5f64.to_bits() - 1);
        for sd in [1.0, 3.0] {
            let linear = Uncertain::new(0.0, sd).unwrap();
            assert!(mc.agrees_with(&linear, 0.5));
            assert!(!mc.agrees_with(&linear, below));
        }
        let same = Uncertain::new(0.0, 2.0).unwrap();
        assert!(mc.agrees_with(&same, 0.0));
        assert!(!mc.agrees_with(&same, -0.5));
        assert!(!mc.agrees_with(&same, f64::NAN));
        let zero = McResult { std_dev: 0.0, ..mc };
        assert!(zero.agrees_with(&Uncertain::new(0.0, 0.0).unwrap(), 0.0));
        assert!(!zero.agrees_with(&same, 0.5));
        let nan = McResult {
            std_dev: f64::NAN,
            ..mc
        };
        assert!(!nan.agrees_with(&same, 0.5));
        let undefined = Uncertain::sqrt(&Uncertain::new(0.0, 1.0).unwrap());
        assert!(!mc.agrees_with(&undefined, 0.5));
    }

    #[test]
    fn exact_sample_summary_and_evaluation_count() {
        let calls = Cell::new(0);
        // The callback supplies {-1, 1, 3}: mean 1, sample variance 4.
        let r = monte_carlo(
            &[],
            |_| {
                let i = calls.get();
                calls.set(i + 1);
                [-1.0, 1.0, 3.0][i]
            },
            3,
            0,
        );
        assert_eq!(calls.get(), 3);
        assert_eq!(
            r,
            McResult {
                samples: 3,
                mean: 1.0,
                std_dev: 2.0,
                low: -1.0,
                high: 3.0
            }
        );
        // A zero-uncertainty linear input is an exact degenerate distribution.
        let r = monte_carlo(
            &[Uncertain::new(3.0, 0.0).unwrap()],
            |v| 2.0 * v[0] - 1.0,
            3,
            0,
        );
        assert_eq!(
            r,
            McResult {
                samples: 3,
                mean: 5.0,
                std_dev: 0.0,
                low: 5.0,
                high: 5.0
            }
        );
    }

    #[test]
    fn invalid_and_single_sample_boundaries() {
        let calls = Cell::new(0);
        let f = |_: &[f64]| {
            calls.set(calls.get() + 1);
            7.0
        };
        let infinite = Uncertain::new(0.0, f64::INFINITY).unwrap();
        for (inputs, samples) in [(&[][..], 0), (core::slice::from_ref(&infinite), 3)] {
            let r = monte_carlo(inputs, f, samples, 0);
            assert_eq!(r.samples, samples);
            assert!(
                [r.mean, r.std_dev, r.low, r.high]
                    .iter()
                    .all(|x| x.is_nan())
            );
            assert_eq!(calls.get(), 0);
        }
        let r = monte_carlo(&[], f, 1, 0);
        assert_eq!(calls.get(), 1);
        assert_eq!((r.samples, r.mean, r.low, r.high), (1, 7.0, 7.0, 7.0));
        assert!(r.std_dev.is_nan());
    }

    #[test]
    fn nearest_rank_boundaries_and_sorted_output() {
        // Hand-counted nearest ranks for 2.5% and 97.5%, including exact
        // integer ranks at 40, 80 and 1000 samples, and the adjacent counts.
        for (n, lo, hi) in [
            (1, 0, 0),
            (2, 0, 1),
            (39, 0, 38),
            (40, 0, 38),
            (41, 1, 39),
            (79, 1, 77),
            (80, 1, 77),
            (81, 2, 78),
            (1000, 24, 974),
        ] {
            assert_eq!(rank(n, 25), lo);
            assert_eq!(rank(n, 975), hi);
            let calls = Cell::new(0);
            let r = monte_carlo(
                &[],
                |_| {
                    let i = calls.get();
                    calls.set(i + 1);
                    (n - i - 1) as f64
                },
                n,
                0,
            );
            assert_eq!(calls.get(), n);
            assert_eq!((r.low, r.high), (lo as f64, hi as f64));
        }
    }

    #[test]
    fn shared_input_cancels_for_every_draw() {
        let x = Uncertain::new(3.0, 2.0).unwrap();
        let calls = Cell::new(0);
        let r = monte_carlo(
            &[x.clone(), x],
            |v| {
                calls.set(calls.get() + 1);
                assert_eq!(v[0].to_bits(), v[1].to_bits());
                v[1] - v[0]
            },
            17,
            7,
        );
        assert_eq!(calls.get(), 17);
        assert_eq!(
            r,
            McResult {
                samples: 17,
                mean: 0.0,
                std_dev: 0.0,
                low: 0.0,
                high: 0.0
            }
        );
    }
}
