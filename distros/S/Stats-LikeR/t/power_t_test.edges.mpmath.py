#!/usr/bin/env python3
"""Reference values for t/power_t_test.edges.R.mpmath.t.

Run by hand; the test never calls it:

    python3 t/power_t_test.edges.mpmath.py

Needs mpmath (1.3.0 was used).  Takes well under a minute on 8 cores.

The power is computed from its definition, P((Z + ncp) / sqrt(V / nu) > t),
by conditioning on Z: V's part is then a regularized lower incomplete gamma.
LikeR.xs integrates over sqrt(V / nu) instead, except for |ncp| > 200, so for
every other row the two share no method.  The critical value is found by
bisection on log t over the incomplete beta form of the central tail, and the
inverse problems by the secant method on the power, both at mp.dps = 25.
"""
import multiprocessing
from mpmath import mp, mpf, quad, gammainc, betainc, sqrt, exp, log, pi, findroot, nstr

mp.dps = 25


def tcrit(nu, p):
	def tail(log_t):
		return betainc(nu / 2, mpf(1) / 2, 0, nu / (nu + exp(2 * log_t)), regularized=True) / 2
	lo, hi = mpf(-50), mpf(5000)
	for _ in range(110):
		mid = (lo + hi) / 2
		if tail(mid) > p:
			lo = mid
		else:
			hi = mid
	return exp((lo + hi) / 2)


def power(n, delta, sig, tsample, tside):
	n, delta, sig = mpf(n), mpf(delta), mpf(sig)
	nu = (n - 1) * tsample
	t = tcrit(nu, sig / tside)
	ncp = sqrt(n / tsample) * delta

	def f(x):  # x = Z + ncp
		return exp(-(x - ncp) ** 2 / 2) / sqrt(2 * pi) * gammainc(nu / 2, 0, nu * (x / t) ** 2 / 2, regularized=True)
	if ncp > 14:
		pts = [ncp - 14 + mpf(28) * k / 8 for k in range(9)]
	else:
		# x^nu is singular at 0, so split towards it; above 0.3 in steps under 1,
		# because one interval of 14 cost the seventh digit of a power of 2e-29
		top = ncp + 14
		pts = [mpf(0), mpf('1e-20'), mpf('1e-10'), mpf('1e-5'), mpf('0.01')]
		pts += [mpf('0.3') + (top - mpf('0.3')) * k / 40 for k in range(41)]
	return quad(f, pts)


# n, delta, sig_level, tsample, tside
POWER = [
	('1.003', '0', '0.05', 2, 2), ('1.003', '1', '0.05', 2, 2), ('1.003', '5', '0.05', 2, 2),
	('1.005', '1', '0.05', 2, 2), ('1.01', '1', '0.05', 2, 2), ('1.02', '5', '0.05', 2, 2),
	('1.003', '150', '0.05', 2, 2), ('1.03', '1', '0.05', 1, 1), ('1.05', '1', '0.05', 2, 2),
	('1.05', '1000', '0.05', 2, 2), ('1.05', '10000', '0.05', 2, 2), ('1.05', '1000000', '0.05', 2, 2),
	('2', '1000', '1e-9', 2, 2), ('2', '10000', '1e-9', 2, 2), ('2', '100000', '1e-9', 2, 2),
	('2', '1', '1e-12', 1, 1), ('2', '1', '1e-20', 1, 1), ('3', '2', '1e-30', 2, 2),
	('1.5', '1', '1e-15', 1, 2), ('8', '3', '1e-60', 1, 1),
]
# what is solved for, start, target power, then the fixed parameters
SOLVE = [
	('n', '1.13', '0.9', dict(delta='60000', sig='0.05', tsample=2, tside=2)),
	('n', '1.12', '0.99', dict(delta='200000000', sig='0.01', tsample=2, tside=2)),
	('n', '1.76', '0.9', dict(delta='10', sig='0.05', tsample=2, tside=2)),
	('n', '259', '0.9999', dict(delta='0.5', sig='0.05', tsample=2, tside=2)),
	('n', '4.5', '0.01', dict(delta='-0.5', sig='0.05', tsample=2, tside=1)),
	('delta', '1.84', '0.9999', dict(n='20', sig='0.05', tsample=2, tside=2)),
	('delta', '-0.22', '0.01', dict(n='20', sig='0.05', tsample=2, tside=1)),
	('log sig', '-61', '0.9', dict(n='100', delta='2', tsample=2, tside=2)),
	('log sig', '-150', '0.9', dict(n='100', delta='4', tsample=2, tside=2)),
	('log sig', '-492', '0.9', dict(n='100', delta='25', tsample=2, tside=2)),
	('log sig', '-28', '1e-9', dict(n='20', delta='0.5', tsample=2, tside=2)),
]


def do_power(c):
	return '%s %s' % (c, nstr(power(*c), 17))


def do_solve(c):
	what, start, target, fixed = c

	def f(x):
		a = dict(fixed)
		a['sig' if what == 'log sig' else what] = exp(x) if what == 'log sig' else x
		return log(power(a['n'], a['delta'], a['sig'], a['tsample'], a['tside']) / mpf(target))
	x0 = mpf(start)
	x = findroot(f, (x0, x0 * mpf('1.001')), solver='secant', tol=mpf('1e-34'))
	return '%s %s' % (c, nstr(exp(x) if what == 'log sig' else x, 17))


if __name__ == '__main__':
	with multiprocessing.Pool(8) as pool:
		a = pool.map_async(do_power, POWER, 1)
		b = pool.map_async(do_solve, SOLVE, 1)
		print('\n'.join(a.get() + b.get()))
